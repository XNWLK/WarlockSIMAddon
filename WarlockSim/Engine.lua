-- The DPS sim's rules outside the fight loop, carried over from the sim's engine/*.js function by function:
-- rng.js, stats.js, spelltable.js, resist.js, rotation.js, custom-builds.js and settings-code.js.
-- Same formulas, same order of additions, same random numbers: tools/check-engine.js compares both engines fight by fight.
-- No game API in this file (it also runs outside the game in the check).
local ADDON, WL = ...
if WL.notWarlock then return end   -- not a Warlock: nothing of the addon loads (Class.lua)

local floor, ceil, min, max, abs, huge = math.floor, math.ceil, math.min, math.max, math.abs, math.huge
local bxor, bor = bit.bxor, bit.bor
local TWO32 = 4294967296

-- ---------------------------------------------------------------------------------------------------------------------
-- small helpers
-- ---------------------------------------------------------------------------------------------------------------------
local function copy(v)
  if type(v) ~= 'table' then return v end
  local o = {}
  for k, x in pairs(v) do o[k] = copy(x) end
  return setmetatable(o, getmetatable(v))
end
WL.copy = copy

local function indexOf(list, v)
  if list then for i = 1, #list do if list[i] == v then return i end end end
  return nil
end
WL.indexOf = indexOf

local function round(x) return floor(x + 0.5) end           -- Math.round
local function roundTo(x, d) return floor(x * d + 0.5) / d end -- +x.toFixed(n) for the values used here
WL.round = round

-- ---------------------------------------------------------------------------------------------------------------------
-- rng.js: seeded PRNG (mulberry32). All values are kept as unsigned 32-bit numbers.
-- ---------------------------------------------------------------------------------------------------------------------
local function imul(a, b)
  local ah, al = floor(a / 65536), a % 65536
  local bh, bl = floor(b / 65536), b % 65536
  return (((ah * bl + al * bh) % 65536) * 65536 + al * bl) % TWO32
end
-- Written out in full (the two 32-bit multiplications, see imul above, and the shifts as divisions): it is called a few
-- hundred times a fight and every function call counts.
function WL.makeRng(seed)
  local a = floor(seed) % TWO32
  return function()
    a = (a + 0x6D2B79F5) % TWO32
    local x = bxor(a, (a - a % 32768) / 32768) % TWO32
    local y = bor(a, 1) % TWO32
    local xl, yl = x % 65536, y % 65536
    local t = ((((x - xl) / 65536 * yl + xl * ((y - yl) / 65536)) % 65536) * 65536 + xl * yl) % TWO32
    x = bxor(t, (t - t % 128) / 128) % TWO32
    y = bor(t, 61) % TWO32
    xl, yl = x % 65536, y % 65536
    t = bxor(t, (t + ((((x - xl) / 65536 * yl + xl * ((y - yl) / 65536)) % 65536) * 65536 + xl * yl) % TWO32) % TWO32) % TWO32
    return (bxor(t, (t - t % 16384) / 16384) % TWO32) / TWO32
  end
end
function WL.xorSeed(a, b) return bxor(a % TWO32, b) % TWO32 end

-- ---------------------------------------------------------------------------------------------------------------------
-- data set-up
-- ---------------------------------------------------------------------------------------------------------------------
WL.TALENT_BY_KEY = {}
for i = 1, #WL.TALENTS do WL.TALENT_BY_KEY[WL.TALENTS[i].key] = WL.TALENTS[i] end
WL.BUILD_BY_KEY = {}
for i = 1, #WL.BUILDS do WL.BUILD_BY_KEY[WL.BUILDS[i].key] = WL.BUILDS[i] end

local function setOf(list) local s = {}; for i = 1, #list do s[list[i]] = true end; return s end
local PANDEMIC, NIGHTFALL = setOf(WL.PANDEMIC_SPELLS), setOf(WL.NIGHTFALL_SPELLS)
WL.NIGHTFALL_SET = NIGHTFALL
WL.SOUL_SIPHON_SET = setOf(WL.SOUL_SIPHON_EFFECTS)
WL.WRACK_SPEED_SET = setOf(WL.SPELLS.wrack.dotSpeedSpells or {})   -- the DoTs that tick faster while you channel Wrack

-- Sim v238 (data/spells.js): spell ranks per build. WL.SPELL_RANKS (Data.lua) = every rank of a spell, lowest first; a
-- build picks them in build.ranks = { <spell key> = <rank number>, nightfall = <Shadow Bolt rank under Shadow Trance> };
-- a spell it does not name casts "Highest" (the highest trainer rank, or the AQ20 book rank with options.bookRanks).
-- The ranks of a spell that can be picked (nil: none, or only one).
function WL.ranksOf(k)
  local l = WL.SPELL_RANKS and WL.SPELL_RANKS[k]
  return (l and #l > 1) and l or nil
end
-- The rank entry of spell k with this rank number, or nil.
function WL.rankEntry(k, n)
  local l = (WL.SPELL_RANKS and WL.SPELL_RANKS[k]) or {}
  for i = 1, #l do if l[i].rank == n then return l[i] end end
  return nil
end
-- The rank "Highest" stands for: the highest trainer rank (not a book), or with the book option the highest book rank.
function WL.highestRank(k, cfg)
  local l = (WL.SPELL_RANKS and WL.SPELL_RANKS[k]) or {}
  local book, best, bestBook = (cfg and cfg.options and cfg.options.bookRanks) and true or false, nil, nil
  for i = 1, #l do
    local r = l[i]
    if r.book then if not bestBook or r.rank > bestBook.rank then bestBook = r end
    elseif not best or r.rank > best.rank then best = r end
  end
  return (book and bestBook) or best or bestBook
end
-- WL.SPELLS[k] with rank r's fields (a new table). The per-level value lvl of the max rank is dropped for another rank.
function WL.spellAtRank(k, r)
  local a, o = WL.SPELLS[k], {}
  for f, v in pairs(a) do o[f] = v end
  if r.id ~= a.id then o.lvl = nil; if k == 'shadowBoltMax' then o.name = WL.SPELLS.shadowBolt.name end end   -- "Shadow Bolt (Rank 8)"
  local F = WL.RANK_FIELDS
  for i = 1, #F do if r[F[i]] ~= nil then o[F[i]] = r[F[i]] end end
  if r.book then o.book = r.book else o.book = nil end
  o.level = r.level                                         -- sim v292: the rank's spell level (WL.spellLevelShare)
  return o
end
-- Sim v292: a spell far under your level rolls Revelation and Insight at a smaller share of their chance: all of it from spell
-- level 48 up, none at 28 and below (Rank 2 Shadow Bolt: never). WL.SPELLS hold no level: a highest rank has the whole chance.
function WL.spellLevelShare(s)
  local l = s and s.level
  return l and max(0, min(1, (l + 32 - 60) / 20)) or 1
end
-- The ranks of build b that change something under cfg: { key = rank entry } (a spell at its "Highest" rank is left out)
-- and nf = the Nightfall rank entry when it is another rank than the Shadow Bolt the build casts otherwise. nil = none.
function WL.pickedRanks(cfg, b)
  local R, out = b and b.ranks, nil
  if type(R) ~= 'table' then return nil end
  for k, n in pairs(R) do
    if k ~= 'nightfall' and WL.SPELLS[k] and WL.ranksOf(k) then
      local r, hi = WL.rankEntry(k, n), WL.highestRank(k, cfg)
      if r and hi and r.id ~= hi.id then out = out or {}; out[k] = r end
    end
  end
  -- addon only (WL.characterRanks; no build or code has it): the "highest rank" bolt of sim v289 at the highest one you know
  if R.shadowBoltMax ~= nil then
    local r, hi = WL.rankEntry('shadowBolt', R.shadowBoltMax), WL.highestRank('shadowBolt', cfg)
    if r and hi and r.id ~= hi.id then out = out or {}; out.shadowBoltMax = r end
  end
  local nf = R.nightfall ~= nil and WL.rankEntry('shadowBolt', R.nightfall) or nil
  if WL.ranksOf('shadowBolt') then
    local sbHi = WL.highestRank('shadowBolt', cfg)
    local nfR, sbR = nf or sbHi, (out and out.shadowBolt) or sbHi
    if nfR and sbR and nfR.id ~= sbR.id then out = out or {}; out.nf = nfR end   -- "Highest" Nightfall under a lower filler rank too
  end
  return out
end
-- The spell table a fight uses: WL.SPELLS, or WL.SPELLS with the book ranks merged in, and (sim v238) the ranks build b
-- picked (cached per set of ranks; never changes WL.SPELLS). A spell cast at a rank other than "Highest" has rankPicked;
-- with another Nightfall rank, shadowBolt.nf is the Shadow Bolt cast under Shadow Trance. Without b or b.ranks: as before.
function WL.spellsFor(cfg, b)
  local book = (cfg and cfg.options and cfg.options.bookRanks) and true or false
  local base
  if not book then base = WL.SPELLS
  else
    if not WL._bookSpells then
      local s = {}
      for k, v in pairs(WL.SPELLS) do s[k] = v end
      for k, v in pairs(WL.BOOK_SPELLS) do s[k] = v end
      WL._bookSpells = s
    end
    base = WL._bookSpells
  end
  local P = (b and b.ranks) and WL.pickedRanks(cfg, b) or nil
  if not P then return base end
  local keys = {}
  for k in pairs(P) do keys[#keys + 1] = k end
  table.sort(keys)
  for i = 1, #keys do keys[i] = keys[i] .. ':' .. P[keys[i]].id end
  local id = (book and 'B' or 'T') .. table.concat(keys, ',')
  local C = WL._rankSpells
  if not C then C = {}; WL._rankSpells = C end
  if C[id] then return C[id] end
  local t = {}
  for k, v in pairs(base) do t[k] = v end
  for k, r in pairs(P) do if k ~= 'nf' then t[k] = WL.spellAtRank(k, r); t[k].rankPicked = true end end
  if P.nf then
    local sb, nf, hi = {}, WL.spellAtRank('shadowBolt', P.nf), WL.highestRank('shadowBolt', cfg)
    for f, v in pairs(t.shadowBolt) do sb[f] = v end
    if not hi or nf.id ~= hi.id then nf.rankPicked = true end
    sb.nf = nf; t.shadowBolt = sb
  end
  C[id] = t
  return t
end
-- "Rank N" of the spell a fight casts, when it is not the "Highest" one: '' otherwise.
function WL.rankTag(s) return (s and s.rankPicked and s.rank ~= nil) and (' (Rank ' .. s.rank .. ')') or '' end
function WL.isShadowBolt(k) return k == 'shadowBolt' or k == 'shadowBoltMax' end   -- shadowBoltMax: sim v289, always at the highest rank

-- ---------------------------------------------------------------------------------------------------------------------
-- stats.js
-- ---------------------------------------------------------------------------------------------------------------------
function WL.talentValue(build, key, field)
  local pts = build.talents[key] or 0
  if pts == 0 then return 0 end
  if not field then return pts end
  return WL.TALENT_BY_KEY[key].v[field][pts]
end

function WL.buffExcl(b)
  if not b or not b.excl then return {} end
  if type(b.excl) == 'table' then return b.excl end
  return { b.excl }
end
function WL.buffsClash(a, b)
  if a == b then return false end
  local x, y = WL.buffExcl(a), WL.buffExcl(b)
  for i = 1, #y do if indexOf(x, y[i]) then return true end end
  return false
end
function WL.activeBuffs(cfg)
  local B, seen, out = cfg.buffs or {}, {}, {}
  for i = 1, #WL.BUFF_ORDER do
    local b = B[WL.BUFF_ORDER[i]]
    if b and b.on and not (b.requires and not (B[b.requires] and B[b.requires].on)) then
      local x, clash = WL.buffExcl(b), false
      for j = 1, #x do if seen[x[j]] then clash = true end end
      if not clash then
        for j = 1, #x do seen[x[j]] = true end
        out[#out + 1] = b
      end
    end
  end
  return out
end

function WL.activeConsumables(cfg)
  local C, seen, prof, out = cfg.consumables or {}, {}, cfg.professions or {}, {}
  for i = 1, #WL.CONSUMABLE_ORDER do
    local k = WL.CONSUMABLE_ORDER[i]
    local c = C[k]
    if c and c.on and not seen[c.group] and not (c.requires and not prof[c.requires]) then
      seen[c.group] = true
      local o = {}                                          -- a copy: the settings stay as they were (sim v264)
      for f, v in pairs(c) do o[f] = v end
      o.key = k
      out[#out + 1] = o
    end
  end
  return out
end

-- A consumable that works only against a boss type (vs: Blessed Wizard Oil, Potion of Elemental Purging; sim v203) -
-- does it hold in this fight (fight.bossType)? Without the boss-type check (WL.fxHolds) it does not.
function WL.consumableHolds(cfg, c) return not c.vs or (WL.fxHolds and WL.fxHolds(cfg, c) or false) end

-- The WL.OILS key of the stone this build carries in these settings (sim v228): auto (buildOil) = the build's own
-- (build.oil); Major Spellstone / Major Firestone (`stone`) = that one for every build; no stone chosen = 'none'.
function WL.stoneKey(build, cfg)
  local act, stone = WL.activeConsumables(cfg), nil
  for i = 1, #act do if not stone and act[i].group == 'stone' then stone = act[i] end end
  if not cfg.consumables or next(cfg.consumables) == nil then stone = { buildOil = true } end   -- configs without consumables
  local k = 'none'
  if stone then
    if stone.stone then k = stone.stone elseif stone.buildOil then k = build and build.oil end
  end
  return (k and WL.OILS[k]) and k or 'none'
end
function WL.weaponEffects(build, cfg)
  local act, out, sk = WL.activeConsumables(cfg), {}, WL.stoneKey(build, cfg)
  local w
  for i = 1, #act do
    if not w and act[i].group == 'weapon' then w = act[i] end
  end
  if sk ~= 'none' then out[#out + 1] = WL.OILS[sk] end
  if w and w.oil and WL.consumableHolds(cfg, w) then out[#out + 1] = { name = w.name, sp = w.oil.sp or 0, critPct = w.oil.critPct or 0, mp5 = w.oil.mp5 or 0, hastePct = 0 } end
  return out
end

function WL.bossArmor(cfg)
  local D, byGroup, groups, loose = cfg.debuffs or {}, {}, {}, 0
  for i = 1, #WL.DEBUFF_ORDER do
    local d = D[WL.DEBUFF_ORDER[i]]
    if d and d.on and d.armor and d.armor ~= 0 then
      if d.group then
        if byGroup[d.group] == nil then groups[#groups + 1] = d.group end
        byGroup[d.group] = max(byGroup[d.group] or 0, d.armor)
      else loose = loose + d.armor end
    end
  end
  local grouped = 0
  for i = 1, #groups do grouped = grouped + byGroup[groups[i]] end
  return max(0, cfg.combat.bossArmor - grouped - loose)
end
function WL.armorReduction(cfg)
  local a = WL.bossArmor(cfg)
  return a / (a + 400 + 85 * 60)
end

local function racialOf(race, effect)
  local r = race.racials
  for i = 1, #r do if r[i].effect == effect then return r[i] end end
  return nil
end
WL.racialOf = racialOf

-- Mana from Spirit per 2 s (sim v250, engine/stats.js) [A148]: Spirit x lowPerSpi up to lowSpi Spirit (Spirit / 4 a second),
-- base + perSpi x Spirit above (6.25 + Spirit / 8 a second); both 25 per 2 s at 50 Spirit. A combat config without
-- spiritRegenLowSpi: base + perSpi x Spirit at any Spirit (the one-line formula before v250).
function WL.spiritRegen2s(cb, spi)
  local low = cb.spiritRegenLowSpi
  if low and low > 0 and spi <= low then return cb.spiritRegenLowPerSpi * spi end
  return cb.spiritRegenBase + cb.spiritRegenPerSpi * spi
end

function WL.computeStats(build, raceKey, cfg)
  local race, base, gear, cb = WL.RACES[raceKey], WL.WARLOCK_BASE_60, cfg.gear, cfg.combat
  local function tv(k, f) return WL.talentValue(build, k, f) end
  local oils = WL.weaponEffects(build, cfg)
  local bd = {}
  local function add(stat, source, value)
    if value and value ~= 0 then bd[#bd + 1] = { stat = stat, source = source, value = value } end
    return value
  end
  local function oilStat(stat, f)
    local sum = 0
    for i = 1, #oils do sum = sum + add(stat, oils[i].name, oils[i][f or stat] or 0) end
    return sum
  end
  local function racial(effect) return racialOf(race, effect) end

  -- Primary stats. Buffs that share a `group` do not stack: only the biggest value of a stat counts.
  local act = WL.activeBuffs(cfg)
  local cons = {}
  do
    local all = WL.activeConsumables(cfg)
    for i = 1, #all do if all[i].group ~= 'weapon' and all[i].group ~= 'stone' then cons[#cons + 1] = all[i] end end
  end
  -- Elixir stats (sim v213, public in-game checks, Forever 2026-11-23): of the active elixirs marked elixirStats only the
  -- largest amount of each stat counts (Elixir of the Owl, Elixir of Sages), and a raid buff with overwritesElixir (Arcane
  -- Intellect, Divine Spirit, Power Word: Fortitude) replaces that stat of the elixirs while it is up. Spirit of Zanza and
  -- food are not marked and still add up. Sim v238: Cerebral Cortex Compound (and the other Blasted Lands items, group
  -- 'blastedLands') is not marked any more and always adds (data only: its elixirStats flag is gone in Data.lua).
  local function elixirsOf(s)
    local out = {}
    for i = 1, #cons do local c = cons[i]; if c.elixirStats and c[s] and c[s] > 0 then out[#out + 1] = c end end
    return out
  end
  local function overwriter(s)
    for i = 1, #act do
      local ow = act[i].overwritesElixir
      if ow then
        if type(ow) == 'table' then for j = 1, #ow do if ow[j] == s then return act[i] end end
        elseif ow == s then return act[i] end
      end
    end
    return nil
  end
  local function names(list, skip)
    local t = {}
    for i = 1, #list do if list[i] ~= skip then t[#t + 1] = list[i].name end end
    return table.concat(t, ', ')
  end
  -- Sim v263: a buff that is the same as a worn item's pre-pull Use (Headmaster's Charge (party member)) says so: the item's
  -- own Use then adds nothing (WL.prepullFx leaves it out).
  local wornFx = WL.equippedItemFx(cfg)
  local function sameNote(b)
    if b.samePrepull == nil then return '' end
    local id = tonumber(b.samePrepull)
    for i = 1, #wornFx do
      if wornFx[i].id == id then return ' (your own ' .. wornFx[i].fx.name .. ' Use does not stack with it: adds nothing)' end
    end
    return ''
  end
  local function buffStat(s)
    local sum, best, ow = 0, {}, overwriter(s)
    local gone = ow and names(elixirsOf(s)) or ''
    for i = 1, #act do
      local b = act[i]
      if b[s] and b[s] ~= 0 and b.group and (not best[b.group] or b[s] > best[b.group][s]) then best[b.group] = b end
    end
    for i = 1, #act do
      local b = act[i]
      if b[s] and b[s] ~= 0 and (not b.group or best[b.group] == b) then
        sum = sum + add(s, b.name .. ((b == ow and gone ~= '') and (' (replaces ' .. gone .. ')') or '') .. sameNote(b), b[s])
      end
    end
    return sum
  end
  local function conStat(s)
    local sum, el = 0, elixirsOf(s)
    local isEl = {}
    for i = 1, #el do isEl[el[i]] = true end
    for i = 1, #cons do local c = cons[i]; if c[s] and c[s] ~= 0 and not isEl[c] then sum = sum + add(s, c.name, c[s]) end end
    if #el > 0 and not overwriter(s) then                                  -- the strongest elixir alone
      local top = el[1]
      for i = 2, #el do if el[i][s] > top[s] then top = el[i] end end
      local rest = names(el, top)
      sum = sum + add(s, top.name .. (rest ~= '' and (' (does not add to ' .. rest .. ')') or ''), top[s])
    end
    return sum
  end
  -- Crit from consumables: items that share a critGroup do not stack their crit.
  local function conCrit()
    local sum, best = 0, {}
    for i = 1, #cons do
      local c = cons[i]
      if c.critPct and c.critPct ~= 0 and c.critGroup and (not best[c.critGroup] or c.critPct > best[c.critGroup].critPct) then best[c.critGroup] = c end
    end
    for i = 1, #cons do
      local c = cons[i]
      if c.critPct and c.critPct ~= 0 then
        if not c.critGroup then sum = sum + add('critPct', c.name, c.critPct)
        elseif best[c.critGroup] == c then sum = sum + add('critPct', c.name, c.critPct) end
      end
    end
    return sum
  end
  -- A worn item's buff put up before the pull (sim v234, Headmaster's Charge: +20 Intellect): a buff like Arcane Intellect
  -- (Blessing of Kings, crit and mana from Intellect); it stacks with the raid buffs and elixirs.
  local ppFx = WL.prepullFx(cfg)
  local function ppStat(s)
    local sum = 0
    for i = 1, #ppFx do sum = sum + add(s, ppFx[i].name .. ' (used before the pull)', ppFx[i][s]) end
    return sum
  end
  local kingsPct = 0
  for i = 1, #act do kingsPct = kingsPct + (act[i].statPct or 0) end
  local ex = cfg.extra or {}
  local intFlat = add('int', 'Base (level 60 Warlock)', base.int) + add('int', race.name, race.offset.int)
          + add('int', 'Gear', gear.int) + buffStat('int') + conStat('int') + ppStat('int') + add('int', 'Stat-weight test', ex.int or 0)
  local int = intFlat * (1 + kingsPct / 100)
  if kingsPct ~= 0 then add('int', 'Blessing of Kings', int - intFlat) end
  local spiFlat = add('spi', 'Base (level 60 Warlock)', base.spi) + add('spi', race.name, race.offset.spi)
          + add('spi', 'Gear', gear.spi) + buffStat('spi') + conStat('spi') + ppStat('spi') + add('spi', 'Stat-weight test', ex.spi or 0)
  local spiPct = racial('spiritPct') and racial('spiritPct').value or 0
  local diPct = 0                                             -- Dark Inspiration (+15% Spirit)
  for i = 1, #act do diPct = diPct + (act[i].spiPct or 0) end
  local spi = spiFlat * (1 + spiPct / 100) * (1 + kingsPct / 100) * (1 + diPct / 100)
  if spiPct ~= 0 then add('spi', 'The Human Spirit', spiFlat * spiPct / 100) end
  if kingsPct ~= 0 then add('spi', 'Blessing of Kings', spiFlat * (1 + spiPct / 100) * kingsPct / 100) end
  if diPct ~= 0 then add('spi', 'Dark Inspiration', spi - spiFlat * (1 + spiPct / 100) * (1 + kingsPct / 100)) end
  local staFlat = add('sta', 'Base (level 60 Warlock)', base.sta) + add('sta', race.name, race.offset.sta)
          + add('sta', 'Gear', gear.sta) + buffStat('sta') + conStat('sta') + ppStat('sta') + add('sta', 'Stat-weight test', ex.sta or 0)   -- sim v281
  local staPct = tv('demonicEmbrace', 'staPct')
  local sta = staFlat * (1 + staPct / 100) * (1 + kingsPct / 100)
  if staPct ~= 0 then add('sta', 'Demonic Embrace', staFlat * staPct / 100) end
  if kingsPct ~= 0 then add('sta', 'Blessing of Kings', sta - staFlat * (1 + staPct / 100)) end

  -- Agility: none (demons crit with your spell crit only, so it does nothing).

  -- Pools
  local manaFlat = base.mana + 20 + cb.manaPerInt * (int - 20)
  -- Fel Vitality and Expansive Mind (Gnome) multiply (sim v234, an official armory sheet; before: added up).
  local fvPct, raceMana = tv('felVitality', 'manaPct'), racial('manaPct')
  local raceManaPct = raceMana and raceMana.value or 0
  local maxMana = manaFlat * (1 + fvPct / 100) * (1 + raceManaPct / 100)
  if fvPct ~= 0 then add('maxMana', 'Fel Vitality', manaFlat * fvPct / 100) end
  if raceManaPct ~= 0 then add('maxMana', raceMana.name, maxMana - manaFlat * (1 + fvPct / 100)) end
  maxMana = maxMana + conStat('maxMana')
  local maxHealth = base.health + 20 + 15 * (sta - 20)        -- patch of 2026-12-01 (sim v237): 15 health per point above 20 (was 10)
  maxHealth = maxHealth + conStat('maxHealth')                  -- sim v268: flat health (the world buff's +300)

  -- Pet state
  local petActive = build.pet ~= nil and build.pet ~= false
  local sacrificeActive = (build.sacrifice ~= nil and build.sacrifice ~= false) and (not petActive or tv('demonicPact') > 0)

  -- Spell power
  local sp = add('sp', 'Gear', gear.sp) + add('sp', 'Stat-weight test', ex.sp or 0) + conStat('sp') + oilStat('sp') + buffStat('sp')   -- buffStat: Atiesh
  -- a worn trinket's bonus that holds against this boss type / in this zone (Mark of the Champion, Briarwood Reed ...)
  local trEq = WL.trinketEquipFx(cfg)
  for i = 1, #trEq do sp = sp + add('sp', trEq[i].name, trEq[i].sp) end
  local dkSp = 0
  if petActive and tv('demonicKnowledge') ~= 0 then
    dkSp = round(60 * tv('demonicKnowledge', 'levelPct') / 100)
    sp = sp + add('sp', 'Demonic Knowledge', dkSp)
  end
  local schoolSp = { shadow = add('shadowSp', 'Gear', gear.shadowSp or 0), fire = add('fireSp', 'Gear', gear.fireSp or 0) }
  for i = 1, #oils do
    local o = oils[i]
    if o.schoolSp then for s, v in pairs(o.schoolSp) do schoolSp[s] = (schoolSp[s] or 0) + add(s .. 'Sp', o.name, v) end end
  end
  for i = 1, #cons do
    local c = cons[i]
    if c.schoolSp then for s, v in pairs(c.schoolSp) do schoolSp[s] = (schoolSp[s] or 0) + add(s .. 'Sp', c.name, v) end end
  end

  -- Hit
  local hitRaw = add('hitPct', 'Base against a level 63 boss', cb.baseHitPct)
             + add('hitPct', 'Suppression', tv('suppression', 'hitPct'))
             + add('hitPct', 'Gear', gear.hitPct or 0)
             + add('hitPct', 'Stat-weight test', ex.hitPct or 0) + conStat('hitPct')
  local hitPct = min(cb.maxHitPct, hitRaw)

  -- Crit: gear.critPct is the character-sheet total (base + Int + gear); extra Int from buffs adds crit on top.
  local intAboveSheet = int - (base.int + race.offset.int + gear.int)
  local critPct = add('critPct', 'Character sheet', gear.critPct or 0)
              + add('critPct', 'Extra Intellect', intAboveSheet * cb.critPerInt)
              + add('critPct', 'Stat-weight test', ex.critPct or 0)
  critPct = critPct + (buffStat('critPct') + conCrit())
  if not gear.critIncludesAll then
    -- The sheet crit counts the Human's Intellect for every race: a race's Intellect offset gives or takes its crit here (sim v234).
    critPct = critPct + add('critPct', race.name .. ' Intellect', race.offset.int * cb.critPerInt)
    critPct = critPct + oilStat('critPct')
    local rc = racial('critPct')                                         -- Ruthless (Human); Orc Savage removed 2026-10-26
    if rc then critPct = critPct + add('critPct', rc.name, rc.value) end
  end

  -- Haste, Spell Pierce, MP5
  local hastePct = add('hastePct', 'Gear', gear.hastePct or 0)
               + add('hastePct', 'Stat-weight test', ex.hastePct or 0)
               + oilStat('hastePct') + conStat('hastePct')
  -- Sim v302 (a public study of combat logs, 2026-12): the part of it that is attack speed too (items, enchants, flask), not the
  -- Spellstone's spell haste: your demon casts with all of hastePct and swings with this. The addon's own: gear.spellHastePct = the
  -- Spellstone's share inside your sheet's haste (Reader.lua).
  local attackHastePct = hastePct - (gear.spellHastePct or 0)
  do local o = 0; for i = 1, #oils do o = o + (oils[i].hastePct or 0) end; attackHastePct = attackHastePct - o end
  -- Sim v268: cast speed as a factor of its own (the world buff's 15%), not in hastePct: Sim.lua multiplies your haste
  -- factor by it (as Berserking's) and your demon's cast and swing speed. 1 = none.
  local speedMult = 1
  for i = 1, #cons do local c = cons[i]; if c.speedPct and c.speedPct ~= 0 then speedMult = speedMult * (1 + add('speedPct', c.name, c.speedPct) / 100) end end
  local pierce = add('pierce', 'Gear', gear.pierce or 0) + add('pierce', 'Stat-weight test', ex.pierce or 0)
  do local a = 0; for i = 1, #trEq do a = a + add('pierce', trEq[i].name, trEq[i].pierce or 0) end; pierce = pierce + a end   -- Rune of Perfection in its zone
  local spellPen = add('spellPen', 'Gear', gear.spellPen or 0) + add('spellPen', 'Stat-weight test', ex.spellPen or 0)   -- lowers resistance down to 0 (Spell Pierce goes below)
  local mp5 = add('mp5', 'Gear', gear.mp5 or 0) + buffStat('mp5') + conStat('mp5') + oilStat('mp5') + add('mp5', 'Stat-weight test', ex.mp5 or 0)
  do
    local a, b = 0, 0
    for i = 1, #trEq do a = a + add('spellPen', trEq[i].name, trEq[i].spellPen); b = b + add('mp5', trEq[i].name, trEq[i].mp5) end
    spellPen = spellPen + a; mp5 = mp5 + b
  end
  -- The part of mp5 that comes as periodic energize ticks (buffs with tick: Blessing of Wisdom, Mana Spring, Restorative
  -- Totems): Innervate does not scale it (sim v209).
  local mp5Tick = 0
  for i = 1, #act do local b = act[i]; mp5Tick = mp5Tick + ((b.tick and b.mp5 and b.mp5 ~= 0) and b.mp5 or 0) end
  -- Your gear's "+X% critical strike": the sheet crit less its base and your Intellect's share (sim v209), what a demon
  -- takes from you while cfg.petCrit.fromOwner is false.
  local gearCritPct = max(0, (gear.critPct or 0) - cb.baseCritPct - (base.int + (gear.int or 0)) * cb.critPerInt)

  -- Static caster damage auras per school (they multiply with each other and with the talent spell modifiers).
  local mult = { shadow = 1, fire = 1, all = 1 }
  local function mul(school, source, pct)
    if pct and pct ~= 0 then mult[school] = mult[school] * (1 + pct / 100); add(school .. 'DmgPct', source, pct) end
  end
  -- Sim v303: the bonus for an item's hit that is Shadow and Fire at once (Left Tusk of Umbrinoth, trHit in Sim.lua)
  local sacPct = sacrificeActive and (build.sacrifice == 'imp' or build.sacrifice == 'succubus') and 15 or 0
  if sacrificeActive and build.sacrifice == 'imp' then mul('shadow', 'Demonic Sacrifice (Imp)', 15) end
  if sacrificeActive and build.sacrifice == 'succubus' then mul('fire', 'Demonic Sacrifice (Succubus)', 15) end
  if petActive and build.pet == 'succubus' then mul('shadow', 'Master Demonologist (Succubus)', tv('masterDemonologist', 'schoolPct')) end
  if petActive and build.pet == 'imp' then mul('fire', 'Master Demonologist (Imp)', tv('masterDemonologist', 'schoolPct')) end
  if petActive then mul('all', 'Soul Link', tv('soulLink', 'dmgPct')) end

  -- Sim v283: crit that counts only while the boss is below a share of its health (Blackthorne Boots); the fight adds it
  -- (HL.lowCrit in Sim.lua), the sheet and your demon's crit leave it out.
  local lowCrit = {}
  for i = 1, #trEq do local q = trEq[i]; if q.critPct ~= 0 and q.belowPct ~= 0 then lowCrit[#lowCrit + 1] = { name = q.name, pct = q.critPct, belowPct = q.belowPct } end end

  local oilNames = {}
  for i = 1, #oils do oilNames[i] = oils[i].name end
  return {
    lowCrit = lowCrit, race = raceKey, int = int, spi = spi, sta = sta, maxMana = maxMana, maxHealth = maxHealth,
    sp = sp, dkSp = dkSp, schoolSp = schoolSp, hitPct = hitPct, hitPctUncapped = hitRaw, critPct = critPct, hastePct = hastePct, attackHastePct = attackHastePct, speedMult = speedMult, mp5 = mp5, mp5Tick = mp5Tick, gearCritPct = gearCritPct, pierce = pierce, spellPen = spellPen,
    mult = mult, petActive = petActive, sacrificeActive = sacrificeActive, sacPct = sacPct,
    oilName = #oils > 0 and table.concat(oilNames, ' + ') or WL.OILS.none.name, breakdown = bd,
  }
end

-- ---------------------------------------------------------------------------------------------------------------------
-- spelltable.js: per-spell static values for one build + race
-- ---------------------------------------------------------------------------------------------------------------------
-- Sim v249: how far away (yards) a target may stand for a spell or item to hit it.
--   range > 0 with a radius   aimed at a spot up to `range` away, hits everything within `radius` of it (Rain of Fire, Dense
--                             Dynamite, Thorium Grenade): range + radius
--   range 0 with a radius     around you (Hellfire, Goblin Sapper Charge): radius
--   range > 0 without one     on the target: range;  range 0 without one: on yourself (Life Tap): any distance (huge)
function WL.reachOf(range, radius)
  range, radius = range or 0, radius or 0
  if range > 0 then return range + (radius > 0 and radius or 0) end
  return radius > 0 and radius or huge
end
-- Your distance to the boss (fight.distance, yards; 0 = right at it). Every enemy of the fight stands there.
function WL.fightDistance(cfg)
  local d = tonumber(cfg and cfg.fight and cfg.fight.distance)
  return (d and d == d and d < huge and d > 0) and d or 0
end
-- true = something with this reach hits a target at the fight's distance
function WL.inReach(cfg, reach)
  local d = WL.fightDistance(cfg)
  return d == 0 or reach >= d - 1e-9
end

function WL.buildSpellTable(build, stats, cfg)
  local function tv(k, f) return WL.talentValue(build, k, f) end
  local tbl, SPELLS = {}, WL.spellsFor(cfg, build)          -- sim v238: with the build's own spell ranks
  local immoRed = WL.gearCastRed(cfg, 'immolate')           -- sim v285: the PvP sets' bonus
  local function entryOf(key, s)
      local e = { key = key, spell = s }

      local cast = s.cast or 0
      if WL.isShadowBolt(key) or key == 'immolate' or key == 'incinerate' then cast = cast - tv('bane', 'castRed') end
      if key == 'immolate' and immoRed ~= 0 then cast = cast - immoRed end
      if key == 'soulFire' then cast = cast - tv('bane', 'sfCastRed') end
      if key == 'corruption' then cast = cast - tv('improvedCorruption', 'castRed') end
      e.cast = max(0, roundTo(cast, 1000))

      e.cd = s.cd or 0
      if key == 'soulFire' and tv('decimation') ~= 0 then e.cd = s.cd * (1 - tv('decimation', 'sfCdRedPct') / 100) end

      -- Destructive Reach: Destruction spells, Grim Reach: Affliction spells (never both on one spell).
      local reach = s.tree == 'destruction' and tv('destructiveReach', 'rangePct') or s.tree == 'affliction' and tv('grimReach', 'rangePct') or 0
      e.range = (s.range and s.range ~= 0) and roundTo(s.range * (1 + reach / 100), 100) or 0
      if s.radius then e.radius = s.radius end
      e.reach = WL.reachOf(e.range, e.radius)               -- sim v249: with fight.distance set, a spell that does not reach is not cast

      e.cost = s.cost or 0
      if s.tree == 'destruction' and tv('cataclysm') ~= 0 then e.costRed = tv('cataclysm', 'costRedPct') / 100; e.cost = e.cost * (1 - e.costRed) end   -- costRed: Eureka!'s 10% adds to it (sim v294)

      e.sp = stats.sp + (stats.schoolSp[s.school] or 0)
      e.school = s.school                                     -- school-only trinket spell power (Frozen Heart)

      e.critPct = stats.critPct
      if s.school == 'shadow' and not cfg.gear.critIncludesAll then e.critPct = e.critPct + tv('malevolence', 'shadowCritPct') end
      if key == 'searingPain' then e.critPct = e.critPct + tv('agonizingFlames', 'spCritPct') end
      if key == 'conflagrate' then e.critPct = e.critPct + tv('fireAndBrimstone', 'conflagCritPct') end

      local bonus, bonusPct = cfg.combat.critMultiplier - 1, 0
      if s.tree == 'destruction' then bonusPct = bonusPct + tv('ruin', 'critBonusPct') end
      if PANDEMIC[key] then bonusPct = bonusPct + tv('pandemic', 'critBonusPct') end
      e.critMult = 1 + bonus * (1 + bonusPct / 100)

      local aura = (stats.mult[s.school] or 1) * stats.mult.all
      local sm = s.school == 'shadow' and tv('shadowMastery', 'shadowPct') or 0
      local agf = (s.tree == 'destruction' and not s.noAgonizingFlames) and tv('agonizingFlames', 'dmgPct') or 0
      local op0 = sm + agf
      local op22 = sm + agf
        + ((s.drain and not s.noImprovedDrains) and tv('improvedDrains', 'dmgPct') or 0)   -- not Wrack (2026-11-03 patch)
      e.op0 = op0 / 100; e.op22 = op22 / 100
      -- sim v295 (combat logs): Improved Corruption, Improved Bane of Agony and Aftermath (Immolate's hit) multiply with that group
      e.ownDot = (key == 'corruption' and tv('improvedCorruption', 'dmgPct') or key == 'baneOfAgony' and tv('improvedBaneOfAgony', 'dmgPct') or 0) / 100
      e.ownHit = (key == 'immolate' and tv('aftermath', 'immoInitPct') or 0) / 100
      e.directMult = aura * (1 + e.op0) * (1 + e.ownHit)
      e.periodicMult = aura * (1 + e.op22) * (1 + e.ownDot)

      if s.base ~= nil then e.directDmg = (s.base + s.coef * e.sp) * e.directMult end
      if s.tickBase ~= nil then
        e.ticks = round(s.duration / s.tickEvery)
        e.tickDmg = (s.tickBase + s.tickCoef * e.sp) * e.periodicMult
      end
      return e
  end
  for i = 1, #WL.SPELL_ORDER do
    local key = WL.SPELL_ORDER[i]
    local s = SPELLS[key]
    if not (s.talent and (build.talents[s.talent] or 0) == 0) then
      tbl[key] = entryOf(key, s)
      if s.nf then tbl[key].nf = entryOf(key, s.nf) end       -- sim v238: the Shadow Bolt rank cast under Shadow Trance (Nightfall)
    end
  end
  return tbl
end

-- ---------------------------------------------------------------------------------------------------------------------
-- resist.js: resistance and Spell Pierce
-- ---------------------------------------------------------------------------------------------------------------------
function WL.levelResist(cfg)
  local lr = cfg.combat.levelResist
  return (lr and lr.on) and lr.perLevel * lr.levelDiff or 0
end
-- R = max(0, resistance - Curse of the Elements - Spell Penetration) - Spell Pierce: only Spell Pierce goes below 0.
function WL.effectiveResist(cfg, pierce, school, coeActive, pen)
  local cb = cfg.combat
  local base = ((cb.targetResist and cb.targetResist[school]) or 0) + WL.levelResist(cfg)
  return max(0, base - (coeActive and cb.coeResistReduction or 0) - (pen or 0)) - (pierce or 0)
end

-- weights over the steps k = 0 .. maxK (list index k + 1) of a triangle around c
local function triWeights(c, maxK, step, spread)
  local w, sum = {}, 0
  for k = 0, maxK do local x = max(0, spread - abs(k * step - c)); w[k + 1] = x; sum = sum + x end
  for k = 1, maxK + 1 do w[k] = w[k] / sum end
  return w
end
local function triMean(c, maxK, step, spread)
  local w, a = triWeights(c, maxK, step, spread), 0
  for k = 0, maxK do a = a + w[k + 1] * k * step end
  return a
end
function WL.vulnerableDist(m, step, spread)
  if not (m > 1e-12) then return { { pct = 0, p = 1 } } end
  local maxK = ceil((m + 2 * spread) / step) + 1
  local lo, hi = -spread + 1e-9, m + spread
  for _ = 1, 80 do local mid = (lo + hi) / 2; if triMean(mid, maxK, step, spread) < m then lo = mid else hi = mid end end
  local w, out = triWeights((lo + hi) / 2, maxK, step, spread), {}
  for k = 0, maxK do
    if w[k + 1] > 1e-12 then out[#out + 1] = { pct = roundTo(k * step * 100, 1000000), p = w[k + 1] } end
  end
  return out
end
function WL.partialResistDist(m)
  m = min(0.75, max(0, m))
  if not (m > 1e-12) then return { { pct = 0, p = 1 } } end
  local step, half = 0.25, 0.5
  local lo, hi = -half + 1e-9, 1 + half
  for _ = 1, 100 do local mid = (lo + hi) / 2; if triMean(mid, 4, step, half) < m then lo = mid else hi = mid end end
  local w, out = triWeights((lo + hi) / 2, 4, step, half), {}
  for k = 0, 4 do
    if w[k + 1] > 1e-12 then out[#out + 1] = { pct = -k * 25, p = w[k + 1] } end
  end
  return out
end
-- combat.resistModel 'fitted' (fitted to Forever combat logs): the average share a = R / (|R| + 8 x your level + 19)
-- (a > 0 resisted, a < 0 bonus damage from Spell Pierce); each hit rolls whole tenths: up to a = 10%: 0 / 1 / 2 tenths at
-- 1 - 7.5a, 5a, 2.5a; past it every tenth within 20% of a at 0.5 - 2.5 x its distance (mirrored from 90%); a DoT tick
-- (periodic) rolls a tenth of a. Sim v307 (measured): resistance LEFT (R > 0) resists along a line, a = 0.75 x R / (5 x your level);
-- the curve above is only for the Spell Pierce bonus (R < 0). 'classic': the mean 0.75 x R / 300, 25% resist chunks / 10% bonus steps around it.
function WL.fittedShare(R, level)
  local lv = (level and level ~= 0) and level or 60
  if R > 0 then return min(1, 0.75 * R / (5 * lv)) end
  return R / (abs(R) + 8 * lv + 19)
end
function WL.tenthsDist(a)                                      -- a >= 0 -> { { tenths, p } }
  if not (a > 1e-12) then return { { tenths = 0, p = 1 } } end
  if a <= 0.1 then return { { tenths = 0, p = 1 - 7.5 * a }, { tenths = 1, p = 5 * a }, { tenths = 2, p = 2.5 * a } } end
  if a >= 0.9 then local b = 1 - a; return { { tenths = 8, p = 2.5 * b }, { tenths = 9, p = 5 * b }, { tenths = 10, p = 1 - 7.5 * b } } end
  local out = {}
  for k = 0, 10 do local p = 0.5 - 2.5 * abs(k / 10 - a); if p > 1e-12 then out[#out + 1] = { tenths = k, p = p } end end
  return out
end
-- Returns { R, flat, dist, mean, share }: share = the average share before the 75% cap (resisted > 0, bonus < 0), a binary
-- spell's full-resist chance. No partial resist above 75% (sim v207): an 80 / 90 / 100% step is a 75% partial (only the
-- resisted side; Spell Pierce bonus steps are not capped).
WL.PARTIAL_CAP_PCT = 75
function WL.resistProfile(cfg, pierce, school, coeActive, pen, periodic)
  local cb, R = cfg.combat, WL.effectiveResist(cfg, pierce, school, coeActive, pen)
  if cb.resistModel == 'fitted' then
    local a = WL.fittedShare(R, (cb.casterLevel and cb.casterLevel ~= 0) and cb.casterLevel or 60) / (periodic and 10 or 1)
    local sg, t, d, mean, cap = a > 0 and -1 or 1, nil, {}, -a, WL.PARTIAL_CAP_PCT
    t = WL.tenthsDist(abs(a))
    for i = 1, #t do
      local pct = t[i].tenths ~= 0 and sg * t[i].tenths * 10 or 0
      if pct < -cap then mean = mean + t[i].p * (-pct - cap) / 100; pct = -cap end
      local o
      for j = 1, #d do if d[j].pct == pct then o = d[j]; break end end
      if o then o.p = o.p + t[i].p else d[#d + 1] = { pct = pct, p = t[i].p } end
    end
    return { R = R, flat = 1, dist = d, mean = mean, share = a }
  end
  if R > 0 then
    local mr = min(0.75, cb.pierceAvgPerPoint * R)
    return { R = R, flat = 1, dist = WL.partialResistDist(mr), mean = -mr, share = mr }
  end
  if R == 0 then return { R = 0, flat = 1, dist = { { pct = 0, p = 1 } }, mean = 0, share = 0 } end
  local m = cb.pierceAvgPerPoint * -R
  return { R = R, flat = 1, dist = WL.vulnerableDist(m, cb.vulnerableStepPct / 100, cb.vulnerableSpread), mean = m, share = -m }
end

-- Each spell's resist rule (sim v205):
--   binary: the whole cast lands or is resisted. While resistance is left (R > 0) it is fully resisted with the chance of
--           the average share; its hit and ticks then roll no partial resists. Immolate (hit and ticks), Bane of Agony,
--           Drain Soul, Death Coil, Shadowburn, Incinerate.
--   hit:    a direct hit: partial resists, and Spell Pierce bonus damage once R < 0 (the binary direct hits get the bonus
--           too). Rain of Fire rolls as a hit but gets no bonus.
--   tick:   DoT and channel ticks: partial resists at a tenth of the average, never bonus damage.
WL.RESIST_RULES = {
  immolate = { binary = 1 }, incinerate = { binary = 1 }, shadowburn = { binary = 1 }, deathCoil = { binary = 1 },
  baneOfAgony = { binary = 1 }, drainSoul = { binary = 1 },
  rainOfFire = { noBonus = 1, tickShare = 1 },   -- its ticks roll at a tenth of the share, like DoT ticks (sim v207)
  -- Blade of Eternal Darkness's Engulfing Shadows (sim v230, live-realm combat logs): binary, and the one binary hit seen to
  -- take no Spell Pierce bonus (Sim.lua TR.itemOnLand, proc.binary)
  engulfingShadows = { binary = 1, noBonus = 1 },
}
-- { R, flat, dist, mean, landP } for one damage event of spell `key` (tick: a periodic tick). landP = chance a binary
-- spell is not resisted (1 for the others).
function WL.spellResist(cfg, pierce, school, coeActive, pen, key, tick)
  local rule = WL.RESIST_RULES[key] or {}
  local R, none = WL.effectiveResist(cfg, pierce, school, coeActive, pen), { { pct = 0, p = 1 } }
  if R > 0 then
    if rule.binary then
      local h = WL.resistProfile(cfg, pierce, school, coeActive, pen, false)
      return { R = R, flat = 1, dist = none, mean = 0, landP = max(0, 1 - h.share) }   -- a full resist is not capped
    end
    local p = WL.resistProfile(cfg, pierce, school, coeActive, pen, tick or not not rule.tickShare); p.landP = 1; return p
  end
  if R < 0 and not tick and not rule.noBonus and WL.pierceBonusOn(cfg, R) then
    local b = WL.resistProfile(cfg, pierce, school, coeActive, pen, false); b.landP = 1; return b
  end
  return { R = R, flat = 1, dist = none, mean = 0, landP = 1 }
end
-- Spell Pierce 1% cut (sim v213, a public log study, Forever 2026-11-23): Spell Pierce beyond the resistance gives no
-- bonus while its share |R| / (|R| + 8 x your level + 19) is under 1% (level 60: 5 points = 0.992% none, 6 = 1.19% a bonus).
WL.PIERCE_MIN_SHARE = 0.01
function WL.pierceBonusOn(cfg, R)
  local lv = cfg.combat.casterLevel
  return R < 0 and -WL.fittedShare(R, (lv and lv ~= 0) and lv or 60) >= WL.PIERCE_MIN_SHARE
end
-- Sim v268 (a public combat-log study, Forever 2026-12-15): each point of Spell Pierce beyond the target's resistance (-R,
-- R from WL.effectiveResist) gives a BINARY spell (WL.RESIST_RULES binary) +1/6% hit, at every target level, the Pierce
-- under the 1% cut included; the hit still stops at combat.maxHitPct. Spells that are not binary and demons: none.
WL.PIERCE_HIT_PER_POINT = 1 / 6
function WL.binaryPierceHit(R) if R < 0 then return -R * WL.PIERCE_HIT_PER_POINT end return 0 end   -- extra hit % for a binary spell
-- Demons: resisted by the boss's resistance (after Curse of the Elements), none of your Spell Pierce or Penetration.
-- Imp Firebolt is binary; Lash of Pain and Demonic Brand are partially resisted.
WL.PET_BINARY = { firebolt = 1 }
function WL.petResist(cfg, school, coeActive, petKey)
  local R, none = WL.effectiveResist(cfg, 0, school, coeActive, 0), { { pct = 0, p = 1 } }
  if not (R > 0) then return { R = R, flat = 1, dist = none, mean = 0, landP = 1 } end
  local h = WL.resistProfile(cfg, 0, school, coeActive, 0, false)
  if WL.PET_BINARY[petKey] then return { R = R, flat = 1, dist = none, mean = 0, landP = max(0, 1 - h.share) } end
  h.landP = 1; return h
end

-- ---------------------------------------------------------------------------------------------------------------------
-- rotation.js: priority actions. Conditions read the fight state S (see Sim.lua).
-- ---------------------------------------------------------------------------------------------------------------------
local function dotWorthOr(S, key, ti, oldRule)
  local w = S.dotWorth and S.dotWorth(key, ti)
  if w == nil then return oldRule end
  return w
end
local function dotNeeded(S, key, minTicks)
  local s = (S.spells or WL.SPELLS)[key]                 -- sim v238: at the build's rank
  if not S.has(key) then return false end
  if S.dotLeft(key) > S.castTime(key) then return false end
  return dotWorthOr(S, key, 0, S.remaining - S.castTime(key) >= s.tickEvery * (minTicks or 2))
end

function WL.minDotLeft(S)
  local rot, m = WL.expandGroups(S.build), huge
  for i = 1, #rot do
    local d = WL.DOT_ACTIONS[rot[i]]
    if d then
      local left = S.dotLeft(d)
      if left > 0 and left < m then m = left end
    end
  end
  return m
end

-- sim v237: Curse of the Elements is recast with this much (or less) left (the sim's rotation.js; not in the generated data)
if WL.COE_REFRESH_S == nil then WL.COE_REFRESH_S = 3 end
-- sim v237 (its data/trinkets.js, not in the generated data): the cast time an area channel's cast (Rain of Fire) is priced
-- on, on each enemy, for 'ppmCast' items (Sim.lua TR.itemOnLand)
if WL.AREA_CAST_S == nil then WL.AREA_CAST_S = 1 end
local MULTI_ORDER = { 'curseOfElements', 'corruption', 'siphonLife', 'baneOfAgony', 'immolate' }
local SPREAD_DOTS = { 'corruption', 'siphonLife', 'baneOfAgony', 'immolate' }
local PICK = {
  -- sim v237: also with WL.COE_REFRESH_S (3 s) or less left (before: once it had fallen off)
  curseOfElements = function(S) return (S.cfg.options.useCurseOfElements and (S.buff('coe') and S.buffs.coe - S.t or 0) <= WL.COE_REFRESH_S and S.remaining > 10) and 'curseOfElements' or nil end,
  -- sim v248: Curse of Exhaustion (talent) on the boss - missing, or WL.COE_REFRESH_S (3 s) or less left; never over your own
  -- Curse of the Elements (one curse of yours per target; another Warlock's does not count). No end-of-fight cut-off.
  curseOfExhaustion = function(S)
    return (S.has('curseOfExhaustion') and (S.buff('coex') and S.buffs.coex - S.t or 0) <= WL.COE_REFRESH_S and not (S.ownCoe and S.ownCoe())) and 'curseOfExhaustion' or nil
  end,
  -- every on-use trinket you wear (not the mana ones) that is ready, off the global cooldown: the priority goes on to the
  -- next action at once. With it in the priority, the trinkets' own "Use" settings are not read (except "never").
  activateTrinket = function(S) return (S.trinketReady and S.trinketReady()) and 'trinket:use' or nil end,
  shadowTrance = function(S) return S.buff('shadowTrance') and 'shadowBolt' or nil end,
  bane = function(S)
    if S.dotLeft('baneOfDoom') > 0 or S.dotLeft('baneOfAgony') > 0 then return nil end
    if S.ready('baneOfDoom') and S.remaining >= 60 then return 'baneOfDoom' end
    if S.has('baneOfAgony') and dotWorthOr(S, 'baneOfAgony', 0, S.remaining >= 12) then return 'baneOfAgony' end
    return nil
  end,
  baneOfAgony = function(S)
    if S.dotLeft('baneOfDoom') > 0 or S.dotLeft('baneOfAgony') > 0 then return nil end
    return (S.has('baneOfAgony') and dotWorthOr(S, 'baneOfAgony', 0, S.remaining >= 12)) and 'baneOfAgony' or nil
  end,
  corruption = function(S) return dotNeeded(S, 'corruption') and 'corruption' or nil end,
  siphonLife = function(S) return dotNeeded(S, 'siphonLife') and 'siphonLife' or nil end,
  immolate = function(S)
    if indexOf(S.build.rotation, 'conflagrateExpire') and S.has('conflagrate') and S.ready('conflagrate') and S.dotLeft('immolate') > 0 then return nil end
    return dotNeeded(S, 'immolate') and 'immolate' or nil
  end,
  conflagrate = function(S) return (S.has('conflagrate') and S.ready('conflagrate') and S.dotLeft('immolate') > 0) and 'conflagrate' or nil end,
  conflagrateExpire = function(S)
    if not S.has('conflagrate') or not S.ready('conflagrate') then return nil end
    local left = S.dotLeft('immolate')
    return (left > 0 and left <= WL.CONFLAG_EXPIRE_S) and 'conflagrate' or nil
  end,
  shadowburn = function(S) return (S.has('shadowburn') and S.ready('shadowburn') and S.shards > 0) and 'shadowburn' or nil end,
  shadowburnSnF = function(S)
    if not S.has('shadowburn') or (S.build.talents.shadowAndFlame or 0) == 0 or not S.ready('shadowburn') or not (S.shards > 0) then return nil end
    local left = S.buff('snfFire') and S.buffs.snfFire - S.t or 0
    return left <= 3 and 'shadowburn' or nil
  end,
  conflagrateSnF = function(S)
    if not S.has('conflagrate') or (S.build.talents.shadowAndFlame or 0) == 0 or not S.ready('conflagrate') or not (S.dotLeft('immolate') > 0) then return nil end
    local left = S.buff('snfShadow') and S.buffs.snfShadow - S.t or 0
    return left <= 3 and 'conflagrate' or nil
  end,
  multiDot = function(S)
    for ti = 2, (S.multiTargets or 1) do
      for j = 1, #MULTI_ORDER do
        local k = MULTI_ORDER[j]
        if k == 'curseOfElements' then
          if S.cfg.options.useCurseOfElements and S.xDebLeft(ti, 'coe') <= WL.COE_REFRESH_S and S.remaining > 10 then S.nextTarget = ti; return k end
        elseif not (not S.has(k) or (k == 'baneOfAgony' and ti == S.havocTarget)) then
          if not (S.xDotLeft(ti, k) > S.castTime(k)) then
            if dotWorthOr(S, k, ti, S.remaining - S.castTime(k) >= (S.spells or WL.SPELLS)[k].tickEvery * 2) then S.nextTarget = ti; return k end
          end
        end
      end
    end
    return nil
  end,
  shadowBoltSpread = function(S)
    if (S.build.talents.improvedShadowBolt or 0) == 0 then return nil end
    for ti = 2, (S.multiTargets or 1) do
      if not (S.xDebLeft(ti, 'isb') > S.castTime('shadowBolt')) then
        local any = false
        for j = 1, #SPREAD_DOTS do if S.xDotLeft(ti, SPREAD_DOTS[j]) > 0 then any = true; break end end
        if any then S.nextTarget = ti; return 'shadowBolt' end
      end
    end
    return nil
  end,
  isbUpkeep = function(S)
    if (S.build.talents.improvedShadowBolt or 0) == 0 then return nil end
    local left = S.buff('isb') and S.buffs.isb - S.t or 0
    return left <= S.castTime('shadowBolt') and 'shadowBolt' or nil
  end,
  deathCoil = function(S) return S.ready('deathCoil') and 'deathCoil' or nil end,
  deathCoilFinisher = function(S)
    if not S.ready('deathCoil') or S.inFinisher then return nil end   -- sim v288: a filler whose own condition asks for this check (it would never end): no
    -- addon-only speedup: the build's fillers (WL.actionOf of each entry) are made once per fight and again whenever
    -- S.build is replaced (Sim.lua rebuild: pet swap, demon death); the sim makes them at every call. Same actions, same order.
    local fl = S.fillActs
    if not fl or S.fillActsOf ~= S.build then
      fl = {}
      local rot = WL.expandGroups(S.build)
      for i = 1, #rot do local A = WL.actionOf(rot[i], S.build); if A and (A.filler or A.preFiller) then fl[#fl + 1] = A end end
      S.fillActs, S.fillActsOf = fl, S.build
    end
    local f
    S.inFinisher = true
    for i = 1, #fl do f = fl[i].pick(S); if f then break end end
    S.inFinisher = false
    local sf = f and (S.spells or WL.SPELLS)[f]
    local need
    if not f then need = S.gcd() elseif sf.kind == 'channel' then need = sf.tickEvery else need = max(S.castTime(f), 0.001) end
    local travel = max(0, (S.cfg.fight.travelMs or 0) / 1000)
    return (S.remaining < need - 1e-6 and S.remaining > travel + 1e-6) and 'deathCoil' or nil
  end,
  swapToImp = function(S) return (S.canSwap and S.canSwap('imp')) and 'swap:imp' or nil end,
  swapToSuccubus = function(S) return (S.canSwap and S.canSwap('succubus')) and 'swap:succubus' or nil end,
  searingPainExecute = function(S) return S.targetHpPct < S.cfg.fight.executePct and 'searingPain' or nil end,
  searingPainDecimation = function(S)
    local rank, rot = S.build.talents.decimation or 0, S.build.rotation
    if rank == 0 or not (S.targetHpPct < S.cfg.fight.executePct) then return nil end
    if not indexOf(rot, 'soulFire') and not indexOf(rot, 'soulFireShards') then return nil end
    local cd = max(0, (S.cds.soulFire or 0) - S.t)
    local up = S.buff('decimation') and S.buffs.decimation - S.t or 0
    if up > cd then return nil end
    local sp = S.castTime('searingPain')
    if cd > sp then return nil end
    local sf = S.castTime('soulFire') * (S.buff('decimation') and 1 or 1 - WL.TALENT_BY_KEY.decimation.v.sfCastRedPct[rank] / 100)
    return S.remaining >= max(sp, S.gcd()) + sf and 'searingPain' or nil
  end,
  soulFire = function(S) return (S.buff('decimation') and S.ready('soulFire')) and 'soulFire' or nil end,
  lifeTapPet = function(S)
    if (S.build.talents.demonicEnergies or 0) == 0 or not S.build.pet then return nil end
    if S.petMana() >= 2 * S.petSpellCost() then return nil end
    return S.maxMana - S.mana >= S.tapGain() and 'lifeTap' or nil
  end,
  -- sim v248: Health Funnel when the demon is below _% of its maximum health (build.params.healthFunnel.pct, default 50).
  -- Sim.lua also needs a demon that can be healed and your health for the whole channel (funnelOk).
  healthFunnel = function(S)
    if not S.build.pet or not S.petHpPct then return nil end
    local p = S.build.params and S.build.params.healthFunnel
    local pct = (p and p.pct ~= nil) and p.pct or 50
    return S.petHpPct() < pct and 'healthFunnel' or nil
  end,
  lifeTapBelow = function(S)
    local p = S.build.params and S.build.params.lifeTapBelow
    local pct = (p and p.pct ~= nil) and p.pct or 40
    local sec = (p and p.sec ~= nil) and p.sec or 25
    return (S.mana < S.maxMana * pct / 100 and S.remaining > sec) and 'lifeTap' or nil
  end,
  -- Life Tap only when the rest of the fight needs more mana than you have and no free mana is ready.
  lifeTapNeed = function(S)
    local p = S.build.params and S.build.params.lifeTapNeed
    local pct = (p and p.pct ~= nil) and p.pct or 90
    local sec = (p and p.sec ~= nil) and p.sec or 10
    if not (S.mana < S.maxMana * pct / 100) or not (S.remaining > sec) then return nil end
    if S.freeManaLevel and S.mana >= S.freeManaLevel() and S.freeManaLevel() > 0 then return nil end
    return S.mana < S.manaNeedLeft() and 'lifeTap' or nil
  end,
  searingPainBrand = function(S)
    if (S.build.talents.demonicBrand or 0) == 0 or not S.build.pet then return nil end
    if not S.buff('brand') or not ((S.brandCharges or 0) > 0) then return 'searingPain' end
    -- sim v232: also when the brand has less than `sec` s left (build.params.searingPainBrand.sec; default 0 = as before)
    local p = S.build.params and S.build.params.searingPainBrand
    local sec = (p and p.sec ~= nil) and p.sec or 0
    return (S.buffs.brand - S.t < sec) and 'searingPain' or nil
  end,
  soulFireShards = function(S) return (S.ready('soulFire') and (S.buff('decimation') or S.shards > 0)) and 'soulFire' or nil end,
  wrackDots = function(S)
    if not S.has('wrack') then return nil end
    local p = S.build.params and S.build.params.wrackDots
    local sec = (p and p.sec ~= nil) and p.sec or 6
    return WL.minDotLeft(S) > sec and 'wrack' or nil
  end,
  -- sim v289: the highest rank above a low-rank Shadow Bolt filler: while there is mana for it, and near the end of the fight; only
  -- when that bolt still lands (else the shorter low rank gets its turn).
  shadowBoltMax = function(S)
    local p = S.build.params and S.build.params.shadowBoltMax
    local pct, sec = (p and p.pct ~= nil) and p.pct or 50, (p and p.sec ~= nil) and p.sec or 12
    if not (S.mana >= S.maxMana * pct / 100 or S.remaining <= sec) then return nil end
    return S.remaining > S.castTime('shadowBoltMax') and 'shadowBoltMax' or nil
  end,
  wrack = function(S) return S.has('wrack') and 'wrack' or nil end,
  shadowBolt = function() return 'shadowBolt' end,
  incinerate = function(S) return S.has('incinerate') and 'incinerate' or nil end,
  drainLife = function() return 'drainLife' end,
  hellfire = function() return 'hellfire' end,
  rainOfFire = function() return 'rainOfFire' end,
  searingPain = function() return 'searingPain' end,
}
WL.ACTIONS, WL.ACTION_ORDER, WL.ACTIONS_MISSING = {}, {}, {}
for i = 1, #WL.ACTION_META do
  local m = WL.ACTION_META[i]
  WL.ACTION_ORDER[i] = m.key
  if PICK[m.key] then
    m.pick = PICK[m.key]
    WL.ACTIONS[m.key] = m
  else
    WL.ACTIONS_MISSING[#WL.ACTIONS_MISSING + 1] = m.key   -- a priority action of the sim that this addon does not know yet
  end
end

-- ---------- trinkets and weapon enchants with an effect of their own (data: WL.TRINKET_FX, WL.ENCHANT_FX) ----------
-- cfg.gearBuilder = { on, slots = { trinket1 = { id }, trinket2 = { id }, mainHand = { id } }, enchants = { mainHand = { id } } }:
-- on the website its gear builder; in the addon the items you wear (Core.lua).
local function fxOf(t, id) return t and id ~= nil and (t[tonumber(id)] or t[tostring(id)]) or nil end
-- The weapon enchant with an effect: { { slot, id, fx } } (main hand only).
function WL.equippedEnchantFx(cfg)
  local gb = cfg and cfg.gearBuilder
  if type(gb) ~= 'table' or not gb.on or type(gb.enchants) ~= 'table' then return {} end
  local out = {}
  local e = gb.enchants.mainHand
  local id = type(e) == 'table' and e.id or nil
  local fx = fxOf(WL.ENCHANT_FX, id)
  if id ~= nil and fx and type(gb.slots) == 'table' and gb.slots.mainHand then out[1] = { slot = 'mainHand', id = tonumber(id), fx = fx } end
  return out
end
-- Revelation's trigger chance in % for a hit that does not crit, at your crit chance critPct (sim v209):
-- combat.revelationChancePct x max(0, 1 - revelationCritFactor x crit). Without revelationCritFactor: 1.
function WL.revelationChancePct(cb, critPct)
  local f = (cb and cb.revelationCritFactor ~= nil) and cb.revelationCritFactor or 1
  return ((cb and cb.revelationChancePct) or 0) * max(0, 1 - f * (critPct or 0) / 100)
end
-- A set proc's chance in % on a landing of spell s (a WL.SPELLS entry; nil = unknown) whose cast took castT s (sim v209):
-- chancePct, or ppm x max(minCast, castT) / 60 x 100; a single-target channel's cast prices as an instant, an area
-- channel's cast rolls aoeCastPct (sim v238: without aoeCastPct - Scented Runewood Brooch - priced on WL.AREA_CAST_S, as
-- for ppmCast items). nil when the effect has no chance (it never procs).
function WL.procChancePct(p, s, castT)
  if not p.ppm or p.ppm == 0 then return p.chancePct end
  if s and s.kind == 'channel' then
    if s.aoe then if p.aoeCastPct ~= nil then return p.aoeCastPct end; return p.ppm * WL.AREA_CAST_S / 60 * 100 end
    return p.ppm * p.minCast / 60 * 100
  end
  return p.ppm * max(p.minCast, castT or 0) / 60 * 100
end
-- The trinkets in the two trinket slots that have an effect: { { slot, id, fx } }. Sim v224: then the other worn items
-- with an on-use effect (WL.ITEM_FX use: Book of the Dead, since v294 also a head, chest, back and main hand), slot = their slot (options.trinketUse[slot]).
function WL.equippedTrinkets(cfg)
  local gb = cfg and cfg.gearBuilder
  if type(gb) ~= 'table' or not gb.on or type(gb.slots) ~= 'table' then return {} end
  local out = {}
  for _, slot in ipairs({ 'trinket1', 'trinket2' }) do
    local e = gb.slots[slot]
    local id = type(e) == 'table' and (e.id ~= nil and e.id or (type(e.custom) == 'table' and e.custom.id)) or nil
    local fx = id and fxOf(WL.TRINKET_FX, id)
    if fx then out[#out + 1] = { slot = slot, id = tonumber(id), fx = fx } end
  end
  local it = WL.equippedItemFx(cfg)
  for i = 1, #it do if it[i].fx.use then out[#out + 1] = it[i] end end
  return out
end
-- Sim v257 (data/trinkets.js): an on-use that summons a creature (use.summon: Book of the Dead's and Ancient Cornerstone
-- Grimoire's Summoned Skeleton, Zarla's Snack Pouch's Black Dragon Whelp, Cannonball Runner's Scarlet Cannon) is only used
-- with cfg.itemSummons on. Off (the default; a config without the setting too): the item brings its stats, never its creature.
function WL.itemSummonsOn(cfg) return (cfg and cfg.itemSummons) and true or false end
function WL.itemSummonOff(cfg, u) return (u and u.summon) and not WL.itemSummonsOn(cfg) or false end
-- The item in a gear-builder slot entry, or nil: a custom item ({ custom = { slot, ... } }), else WL.ITEMS[id] when the
-- item list is loaded (the website's WL.gearItem; the addon has no item list, so an entry by id alone is unknown here).
function WL.gearItem(entry)
  if type(entry) ~= 'table' then return nil end
  if type(entry.custom) == 'table' then return entry.custom end
  return entry.id ~= nil and WL.ITEMS and WL.ITEMS[entry.id] or nil
end
-- A two-handed weapon in the main hand leaves the off hand empty (the website's WL.gearOffHandBlocked). In the game you
-- cannot wear both; the item sims take the off hand off with a two-hander (ItemUI.lua).
function WL.gearOffHandBlocked(gb)
  local mh = WL.gearItem(type(gb) == 'table' and type(gb.slots) == 'table' and gb.slots.mainHand or nil)
  return (mh and mh.slot == 'twoHand') and true or false
end
-- Other gear with an effect in the fight (WL.ITEM_FX, sim v202: Blade of Eternal Darkness), worn in its slot: { { slot, id, fx } }.
-- Sim v224: an off hand counts only while the main hand is not a two-hander.
function WL.equippedItemFx(cfg)
  local gb = cfg and cfg.gearBuilder
  if type(gb) ~= 'table' or not gb.on or type(gb.slots) ~= 'table' then return {} end
  local out, ids = {}, {}
  local ohBlocked = WL.gearOffHandBlocked(gb)
  for id in pairs(WL.ITEM_FX or {}) do ids[#ids + 1] = tonumber(id) end
  table.sort(ids)                                               -- the order of the website's Object.keys (numbers: ascending)
  for _, id in ipairs(ids) do
    local fx = fxOf(WL.ITEM_FX, id)
    if not (fx.slot == 'offHand' and ohBlocked) then
      -- Sim v280: a ring (slot 'finger') counts in either ring slot, and twice when both wear it (as in the game).
      local slots = fx.slot == 'finger' and { 'finger1', 'finger2' } or { fx.slot }
      for _, s in ipairs(slots) do
        local e = gb.slots[s]
        local wid = type(e) == 'table' and (e.id ~= nil and e.id or (type(e.custom) == 'table' and e.custom.id)) or nil
        if wid ~= nil and tonumber(wid) == id then out[#out + 1] = { slot = s, id = id, fx = fx } end
      end
    end
  end
  return out
end
-- Sim v238 (data/trinkets.js WL.gearHp5): the HP5 of the worn items (WL.ITEM_HP5, "Equip: Restores +N health per 5 sec."),
-- for health regeneration in combat. Only worn items count (gearBuilder on); an off hand only while the main hand is not
-- a two-hander.
function WL.gearHp5(cfg)
  local gb = cfg and cfg.gearBuilder
  if type(gb) ~= 'table' or not gb.on or type(gb.slots) ~= 'table' then return 0 end
  local ohBlocked, n, H = WL.gearOffHandBlocked(gb), 0, WL.ITEM_HP5 or {}
  for k, e in pairs(gb.slots) do
    local id = type(e) == 'table' and (e.id ~= nil and e.id or (type(e.custom) == 'table' and e.custom.id)) or nil
    local v = id ~= nil and H[tonumber(id)] or nil
    if v and not (k == 'offHand' and ohBlocked) then n = n + v end
  end
  return n
end
-- Sim v248 (data/trinkets.js WL.demonArmorOf): your Demon Armor with this build's Demonic Aegis - { mult, aegis (rank),
-- hp5, armor, shadowRes } - or nil when fight.demonArmor is off. Kept up all fight; only its HP5 does something (health
-- regeneration in combat, WL.healthRegenTick).
function WL.demonArmorOf(cfg, build)
  if cfg and cfg.fight and cfg.fight.demonArmor == false then return nil end
  local D = WL.DEMON_ARMOR
  if not D then return nil end
  local rk = (build and build.talents and build.talents.demonicAegis) or 0
  local mult = 1 + (rk ~= 0 and WL.talentValue(build, 'demonicAegis', 'effectPct') or 0) / 100
  return { mult = mult, aegis = rk, hp5 = D.hp5 * mult, armor = D.armor * mult, shadowRes = D.shadowRes * mult }
end
-- The pre-pull buffs of the worn items (sim v234, WL.ITEM_FX prepull: Headmaster's Charge): { { name, int, spi, sta } }, only
-- while the worn items count (gearBuilder.on). WL.computeStats adds them with your buffs.
-- Sim v263: a raid buff with samePrepull (Headmaster's Charge (party member)) is the same buff as that item's own Use; while
-- it is on, the worn item's Use adds nothing (the staff counts its stats only). -> { [item id] = the buff } of the active
-- ones (cfg: settings with .buffs; none without).
function WL.prepullReplaced(cfg)
  local B, o = cfg and cfg.buffs, {}
  if type(B) ~= 'table' then return o end
  local act = WL.activeBuffs(cfg)
  for i = 1, #act do local b = act[i]; if b.samePrepull ~= nil then o[tonumber(b.samePrepull)] = b end end
  return o
end
function WL.prepullFx(cfg)
  local out, it, rep = {}, WL.equippedItemFx(cfg), WL.prepullReplaced(cfg)
  for i = 1, #it do
    local p = it[i].fx.prepull
    if p and not rep[it[i].id] then out[#out + 1] = { name = it[i].fx.name, int = p.int or 0, spi = p.spi or 0, sta = p.sta or 0 } end
  end
  return out
end
-- Set bonuses with an effect in the fight (WL.SET_FX): the pieces worn anywhere in cfg.gearBuilder.slots ->
-- { { slot, id, fx = { name, proc } } }, shaped like trinkets (sets in id order, bonuses by pieces needed).
local SET_IDS
function WL.equippedSetFx(cfg)
  local gb = cfg and cfg.gearBuilder
  if type(gb) ~= 'table' or not gb.on or type(gb.slots) ~= 'table' then return {} end
  local worn = {}
  for _, e in pairs(gb.slots) do
    local id = type(e) == 'table' and (e.id ~= nil and e.id or (type(e.custom) == 'table' and e.custom.id)) or nil
    if id then worn[tonumber(id) or id] = true end
  end
  if not SET_IDS then
    SET_IDS = {}
    for k in pairs(WL.SET_FX or {}) do SET_IDS[#SET_IDS + 1] = k end
    table.sort(SET_IDS)
  end
  local out = {}
  for _, sid in ipairs(SET_IDS) do
    local s, n = WL.SET_FX[sid], 0
    for _, id in ipairs(s.pieces) do if worn[id] then n = n + 1 end end
    local needs = {}
    for k in pairs(s.at) do needs[#needs + 1] = k end
    table.sort(needs, function(a, b) return tonumber(a) < tonumber(b) end)
    for _, k in ipairs(needs) do
      if n >= tonumber(k) then out[#out + 1] = { slot = 'set' .. sid .. '_' .. k, id = 'set' .. sid, fx = { name = s.name, proc = s.at[k] } } end
    end
  end
  return out
end
-- The fight's boss type and zone (cfg.fight.bossType / zone, '' = not set): only item effects depend on them. Sim v296: any number
-- of keys, comma-separated ('demon,undead').
local KIND_LISTS, NO_KINDS = {}, {}                        -- each text is taken apart once (the fights ask at every proc)
function WL.kindList(v)
  if type(v) ~= 'string' or v == '' then return NO_KINDS end
  local l = KIND_LISTS[v]
  if not l then l = {}; for k in v:gmatch('[^,]+') do l[#l + 1] = k end; KIND_LISTS[v] = l end
  return l
end
-- One key of a list (WL.BOSS_TYPES / WL.ZONE_TYPES) ticked or unticked in v ('' = all off): the keys in the list's order, as the sim stores them.
function WL.kindToggle(list, v, key)
  if key == '' then return '' end
  local on, out = {}, {}
  for _, k in ipairs(WL.kindList(v)) do on[k] = true end
  on[key] = not on[key]
  for i = 1, #list do local k = list[i].key; if k ~= '' and on[k] then out[#out + 1] = k end end
  return table.concat(out, ',')
end
function WL.kindNames(list, v)
  local on, out = {}, {}
  for _, k in ipairs(WL.kindList(v)) do on[k] = true end
  for i = 1, #list do if list[i].key ~= '' and on[list[i].key] then out[#out + 1] = list[i].name end end
  return out
end
-- Is the boss of this type? A kind of enemy counts as its creature type too (WL.BOSS_TYPES[].is: a satyr is a demon).
local BOSS_IS
function WL.bossIs(cfg, typ)
  local l = WL.kindList(cfg and cfg.fight and cfg.fight.bossType)
  if not BOSS_IS then
    BOSS_IS = {}
    for _, b in ipairs(WL.BOSS_TYPES or {}) do if b.is then BOSS_IS[b.key] = b.is end end
  end
  for i = 1, #l do if l[i] == typ or (typ and BOSS_IS[l[i]] == typ) then return true end end
  return false
end
function WL.inZone(cfg, zone)
  local l = WL.kindList(cfg and cfg.fight and cfg.fight.zone)
  for i = 1, #l do if l[i] == zone then return true end end
  return false
end
-- Does a use / proc effect count in this fight (onlyVs, sim v207: only against one of its vs types; anything else always)?
function WL.fxOn(cfg, o)
  if not (o and o.onlyVs and o.vs) then return true end
  for k in pairs(o.vs) do if WL.bossIs(cfg, k) then return true end end
  return false
end
-- The multiplier of an effect's vs / zones conditions in this fight (1 = none apply; 0 = an onlyVs effect that does not count).
function WL.fxMult(cfg, o)
  if not WL.fxOn(cfg, o) then return 0 end
  local m, up, down = 1, 1, 1
  if o and o.vs then for k, v in pairs(o.vs) do if WL.bossIs(cfg, k) then m = math.max(m, v) end end end
  -- several areas (sim v296): doubled in two of them is doubled once, and halved in a third is halved too
  if o and o.zones then for k, v in pairs(o.zones) do if WL.inZone(cfg, k) then up, down = math.max(up, v), math.min(down, v) end end end
  return m * up * down
end
-- Does an equip effect's condition hold (no condition = always)?
function WL.fxHolds(cfg, o)
  if o.vs then
    local any = false
    for k in pairs(o.vs) do if WL.bossIs(cfg, k) then any = true end end
    if not any then return false end
  end
  if o.zones then
    local any = false
    for k, v in pairs(o.zones) do if v and v ~= 0 and WL.inZone(cfg, k) then any = true end end
    if not any then return false end
  end
  if o.night and not WL.isNight(cfg) then return false end
  if o.still and not (WL.stillShare(cfg, o.still) > 0) then return false end
  return true
end
-- Sim v283: fight.timeOfDay - an equip effect with night = 1 counts only at night (Moonwoven Leggings). Anything but 'night'
-- is day (settings and codes from before have none).
function WL.isNight(cfg) return (cfg and cfg.fight and cfg.fight.timeOfDay == 'night') and true or false end
-- Sim v283: the share of the fight in which you have not moved for `secs` s (Legwraps of Gathering Flame): 1 without movement
-- (the default); with it the time in each interval after the move and those seconds.
function WL.stillShare(cfg, secs)
  local f = cfg and cfg.fight or {}
  local ev, du = tonumber(f.moveEvery) or 0, tonumber(f.moveDuration) or 0
  return ev > 0 and du > 0 and max(0, (ev - du - secs) / ev) or 1
end
-- Sim v251 (data/trinkets.js): how many pieces of each set in WL.SET_FX the gear builder wears (on): { [set id] = n }.
function WL.setPiecesWorn(cfg)
  local gb, out = cfg and cfg.gearBuilder, {}
  if type(gb) ~= 'table' or not gb.on or type(gb.slots) ~= 'table' then return out end
  local worn = {}
  for _, e in pairs(gb.slots) do
    local id = type(e) == 'table' and (e.id ~= nil and e.id or (type(e.custom) == 'table' and e.custom.id)) or nil
    if id ~= nil then worn[tonumber(id) or id] = true end
  end
  for sid, s in pairs(WL.SET_FX or {}) do
    local n = 0
    for _, id in ipairs(s.pieces) do if worn[id] then n = n + 1 end end
    out[sid] = n
  end
  return out
end
local function setIds()                                         -- the sets in id order (the website's Object.keys)
  if not SET_IDS then
    SET_IDS = {}
    for k in pairs(WL.SET_FX or {}) do SET_IDS[#SET_IDS + 1] = k end
    table.sort(SET_IDS)
  end
  return SET_IDS
end
local function needsOf(t)                                       -- a bonus table's piece counts, lowest first
  local needs = {}
  for k in pairs(t or {}) do needs[#needs + 1] = k end
  table.sort(needs, function(a, b) return tonumber(a) < tonumber(b) end)
  return needs
end
-- The set bonuses' spell power against a kind of enemy that you wear (WL.SET_FX equipAt: Demonheart Raiment 4, Scale of the
-- Gods 2): { { name = 'Set (4)', equip = { sp, vs } } }.
function WL.setEquipFx(cfg)
  local n, out = WL.setPiecesWorn(cfg), {}
  if next(n) == nil then return out end
  for _, sid in ipairs(setIds()) do
    local s = WL.SET_FX[sid]
    for _, k in ipairs(needsOf(s.equipAt)) do
      if (n[sid] or 0) >= tonumber(k) then out[#out + 1] = { name = s.name .. ' (' .. k .. ')', equip = s.equipAt[k] } end
    end
  end
  return out
end
-- Life Tap's extra mana in % from the sets you wear (WL.SET_FX tapAt, Demonheart Raiment 5: 20).
function WL.gearTapPct(cfg)
  local n, pct = WL.setPiecesWorn(cfg), 0
  if next(n) == nil then return 0 end
  for _, sid in ipairs(setIds()) do
    local t = WL.SET_FX[sid].tapAt
    for _, k in ipairs(needsOf(t)) do if (n[sid] or 0) >= tonumber(k) then pct = pct + t[k] end end
  end
  return pct
end
-- Life Tap's mana factor: Improved Life Tap x the sets' (sim v307, measured: both = 1.44; before: added, 1.40).
function WL.tapMult(cfg, build)
  return (1 + WL.talentValue(build, 'improvedLifeTap', 'manaPct') / 100) * (1 + WL.gearTapPct(cfg) / 100)
end
-- Sim v307 (measured): Bane of Havoc's copy of a hit loses the health the enemy's level adds, by the levels it is above you.
WL.LEVEL_COPY = { [0] = 1, 0.971, 0.943, 0.916 }
function WL.levelCopyFactor(cfg)
  local lr = cfg.combat.levelResist
  return WL.LEVEL_COPY[max(0, min(3, floor((lr and lr.levelDiff or 0) + 0.5)))]
end
-- Sim v307 (measured: about 78,000 Firebolts): a demon picks its next spell only every 0.81 s, counted from the pull. A Firebolt
-- of more than 1.62 s goes out every 2.43 s, a shorter one every 1.62 s; Lash of Pain every 12.15 s. petStepAt: the first step at
-- or after t.
WL.PET_STEP_S = 0.81
function WL.petStepAt(t) return WL.PET_STEP_S > 0 and math.ceil(t / WL.PET_STEP_S - 1e-6) * WL.PET_STEP_S or t end
-- Sim v285: the seconds the sets you wear take off a spell's cast time, before haste and on top of Bane (WL.SET_FX castAt, the
-- PvP sets: Immolate 0.2 with 3 epic or 4 blue pieces).
function WL.gearCastRed(cfg, key)
  local n, red = WL.setPiecesWorn(cfg), 0
  if next(n) == nil then return 0 end
  for _, sid in ipairs(setIds()) do
    local t = WL.SET_FX[sid].castAt
    for _, k in ipairs(needsOf(t)) do if (n[sid] or 0) >= tonumber(k) then red = red + (t[k][key] or 0) end end
  end
  return red
end
-- A school list = one of them at random each time (sim v251, Prism of Duality: Nature or Arcane); r in [0, 1).
function WL.pickSchool(s, r)
  if type(s) ~= 'table' then return s end
  return s[math.min(#s, math.floor(r * #s) + 1)]
end
-- The worn trinkets' equip effects that hold in this fight: { { name, sp, critPct, belowPct, pierce, spellPen, mp5, petMp5, pet } }.
-- Sim v251: then other worn gear's equip effects (WL.ITEM_FX equip: Eventide Blade, Footwraps of the Fallen Watch, Gharalis'
-- Nightmare), then the set bonuses' (WL.SET_FX equipAt: Demonheart Raiment 4, Scale of the Gods 2).
function WL.trinketEquipFx(cfg)
  local all, t, it, se = {}, WL.equippedTrinkets(cfg), WL.equippedItemFx(cfg), WL.setEquipFx(cfg)
  for i = 1, #t do all[#all + 1] = { name = t[i].fx.name, equip = t[i].fx.equip } end
  for i = 1, #it do local fx = it[i].fx; if fx.equip and not fx.use then all[#all + 1] = { name = fx.name, equip = fx.equip } end end   -- one with a use is in equippedTrinkets already
  for i = 1, #se do all[#all + 1] = se[i] end
  local out = {}
  for i = 1, #all do
    local e = all[i].equip
    if e and WL.fxHolds(cfg, e) then
      out[#out + 1] = { name = all[i].name, sp = (e.sp or 0) * (e.still and WL.stillShare(cfg, e.still) or 1), critPct = e.critPct or 0, belowPct = e.belowPct or 0, pierce = e.pierce or 0, spellPen = e.spellPen or 0, mp5 = e.mp5 or 0, petMp5 = e.petMp5 or 0, pet = e.pet }
    end
  end
  return out
end

-- ---------- rules, groups and variables of a build's own (they come in build codes from the website) ----------
-- Besides the actions above, a build's priority can hold
--   'rule:N'     build.rules[N + 1] = { spell, when, name }: cast `spell` when the condition `when` holds (no condition =
--                always); the spell must be talented and off cooldown. N counts from 0, as on the website.
--   'group:Name' build.groups[Name] = { action keys }: the group's actions are put in its place (one level).
-- Conditions: { t = 'all' | 'any', c = { ... } }, { t = 'not', c = node }, { t = 'dot', spell, op, v }, { t = 'aura', aura, op, v },
-- { t = 'cd', spell, op, v }, { t = 'fight', what = 'remaining' | 'elapsed' | 'bossHp', op, v }, { t = 'mana' | 'shards' | 'brand' | 'petHp', op, v },
-- { t = 'var', name } (a named condition of build.vars). v = a number, or { var = name } (a named number: build.vars[name] = { num }).
-- The built-in actions' own checks as conditions (sim v154): { t = 'refresh', spell } (the DoT needs a recast), { t = 'paysOff', spell }
-- (it still pays off before the end), { t = 'known', spell }, { t = 'talent', talent, op, v }, { t = 'pet' }, { t = 'setting', key = 'coe' },
-- { t = 'manaNeed' }, { t = 'freeMana' }, { t = 'minDot', op, v } (the shortest DoT this priority keeps up),
-- { t = 'fsr', op, v } (seconds since you last spent mana; a cast being cast counts as spending now - sim v161), { t = 'check', act }
-- (the whole check of a built-in action, WL.APL_CHECKS). More numbers: { cast = spell } (its cast time now), { exec = 1 } (execute %).
WL.RULE_SPELLS = {}
for i = 1, #WL.SPELL_ORDER do local k = WL.SPELL_ORDER[i]; if k ~= 'drainSoul' and k ~= 'baneOfHavoc' then WL.RULE_SPELLS[#WL.RULE_SPELLS + 1] = k end end
WL.RULE_DOTS = { 'corruption', 'immolate', 'siphonLife', 'baneOfAgony', 'baneOfDoom' }
WL.RULE_AURAS = { { 'shadowTrance', 'Shadow Trance (Nightfall)' }, { 'decimation', 'Decimation' }, { 'isb', 'Improved Shadow Bolt on the boss' },
  { 'coe', 'Curse of the Elements on the boss' }, { 'coex', 'Curse of Exhaustion on the boss' }, { 'brand', 'Demonic Brand on the boss' }, { 'snfFire', 'Shadow and Flame (Fire)' }, { 'snfShadow', 'Shadow and Flame (Shadow)' },
  { 'bloodFury', 'Blood Fury' }, { 'berserking', 'Berserking' }, { 'eureka', 'Eureka!' }, { 'powerInfusion', 'Power Infusion' }, { 'spPotion', 'Spellblasting potion' } }
WL.RULE_OPS = { '<', '<=', '>', '>=', '=' }
WL.APL_CHECKS = { deathCoilFinisher = 'the filler would not land before the boss dies', searingPainDecimation = 'the next Soul Fire needs Decimation',
  lifeTapPet = 'the pet is nearly out of mana and a whole Life Tap fits',
  curseOfExhaustion = 'Curse of Exhaustion is missing or has 3 s or less left, and your Curse of the Elements is not on the boss' }   -- sim v248
WL.APL_SETTINGS = { coe = '"Keep Curse of the Elements up" is on' }
local function auraName(k) for i = 1, #WL.RULE_AURAS do if WL.RULE_AURAS[i][1] == k then return WL.RULE_AURAS[i][2] end end end
-- exact, like the built-in actions (sim v154); '=' keeps a tolerance
local function ruleCmp(a, op, b)
  if op == '<' then return a < b elseif op == '<=' then return a <= b elseif op == '>' then return a > b
  elseif op == '>=' then return a >= b end
  return abs(a - b) < 1e-6
end
-- Seconds left on a cooldown; 0 as soon as the spell is ready (sim v289: rounding could leave 1e-14 s).
local function ruleCd(S, k) local x = (S.cds[k] or 0) - S.t; return x > 1e-9 and x or 0 end
local function vars(b) return (b and type(b.vars) == 'table') and b.vars or {} end
-- Sim v288: the cast time a condition asks for; a spell this build does not have: its plain cast time (it stopped the fight).
local function ruleCast(S, k)
  if S.table and not S.table[k] then return WL.SPELLS[k].cast or 0 end
  return S.castTime(k)
end
function WL.ruleNum(v, build, S)
  if type(v) == 'number' then return v end                   -- addon-only speedup: what tonumber(v) at the end gives
  if type(v) == 'table' and v.var ~= nil then local x = vars(build)[v.var]; return (type(x) == 'table' and type(x.num) == 'number') and x.num or 0 / 0 end
  if type(v) == 'table' and v.cast ~= nil then if not WL.SPELLS[v.cast] then return 0 / 0 end; return S and ruleCast(S, v.cast) or 1 end   -- S: in a fight; without it a stand-in for the checks
  if type(v) == 'table' and v.exec then return S and S.cfg.fight.executePct or 1 end
  if type(v) == 'table' then return 0 / 0 end
  return tonumber(v) or 0 / 0
end
local function list(c) return type(c) == 'table' and c or {} end
function WL.ruleCond(n, S, build, depth)
  if type(n) ~= 'table' then return true end
  depth = depth or 0
  if depth > 12 then return false end                         -- a variable that refers to itself
  local b = build or S.build
  local t = n.t
  if t == 'all' then local c = list(n.c); for i = 1, #c do if not WL.ruleCond(c[i], S, b, depth + 1) then return false end end; return true end
  if t == 'any' then local c = list(n.c); for i = 1, #c do if WL.ruleCond(c[i], S, b, depth + 1) then return true end end; return false end
  if t == 'not' then return not WL.ruleCond(n.c, S, b, depth + 1) end
  if t == 'var' then local x = vars(b)[n.name]; return (type(x) == 'table' and x.cond ~= nil) and WL.ruleCond(x.cond, S, b, depth + 1) or false end
  local v = WL.ruleNum(n.v, b, S)
  if t == 'dot' then return ruleCmp(max(0, S.dotLeft(n.spell)), n.op, v) end
  if t == 'aura' then return ruleCmp(S.buff(n.aura) and S.buffs[n.aura] - S.t or 0, n.op, v) end
  if t == 'cd' then return ruleCmp(ruleCd(S, n.spell), n.op, v) end
  if t == 'fight' then return ruleCmp(n.what == 'elapsed' and S.t or n.what == 'bossHp' and S.targetHpPct or S.remaining, n.op, v) end
  if t == 'mana' then return ruleCmp(S.mana, n.op, S.maxMana * v / 100) end   -- the same sum as the Life Tap actions
  if t == 'shards' then return ruleCmp(S.shards, n.op, v) end
  if t == 'brand' then return ruleCmp(S.buff('brand') and (S.brandCharges or 0) or 0, n.op, v) end
  if t == 'petHp' then return ruleCmp(S.petHpPct and S.petHpPct() or 0, n.op, v) end   -- sim v248: your demon's health % (0 without one)
  -- the built-in actions' own checks (each exactly as the action makes it)
  if t == 'known' then return S.has(n.spell) and true or false end
  if t == 'talent' then return ruleCmp(((b and type(b.talents) == 'table') and b.talents[n.talent] or 0) or 0, n.op, v) end
  if t == 'pet' then return (b and b.pet) and true or false end
  if t == 'setting' then return (n.key == 'coe' and S.cfg.options.useCurseOfElements) and true or false end
  if t == 'refresh' then return (WL.SPELLS[n.spell] and dotNeeded(S, n.spell)) and true or false end
  if t == 'paysOff' then
    if not WL.SPELLS[n.spell] or not S.has(n.spell) then return false end
    local k = n.spell
    return dotWorthOr(S, k, 0, k == 'baneOfAgony' and S.remaining >= 12 or k ~= 'baneOfAgony' and S.remaining - S.castTime(k) >= (S.spells or WL.SPELLS)[k].tickEvery * 2) and true or false
  end
  if t == 'manaNeed' then return (S.manaNeedLeft and S.mana < S.manaNeedLeft()) and true or false end
  if t == 'freeMana' then return (S.freeManaLevel and S.mana >= S.freeManaLevel() and S.freeManaLevel() > 0) and true or false end
  if t == 'minDot' then return ruleCmp(WL.minDotLeft(S), n.op, v) end
  if t == 'fsr' then return ruleCmp(S.spendAt ~= nil and 0 or S.t - S.lastSpend, n.op, v) end   -- nothing spent yet: infinity
  if t == 'check' then return (WL.APL_CHECKS[n.act] and WL.ACTIONS[n.act].pick(S) ~= nil) and true or false end
  return false
end
-- The action of a priority key for this build (a built-in one, or one of the build's rules); nil when unknown.
function WL.actionOf(key, build)
  -- build.actWhen = { actionKey = condition }: the built-in action only fires when its own check AND that condition hold.
  if WL.ACTIONS[key] then
    local base = WL.ACTIONS[key]
    local w = build and type(build.actWhen) == 'table' and build.actWhen[key]
    if not w then return base end
    local o = setmetatable({}, { __index = base })
    o.when = w; o.baseLabel = base.label; o.label = base.label .. ' — only when ' .. WL.condText(w, build)
    o.deep = WL.condDeep(w, build)                                    -- see WL.condDeep
    if base.filler then o.filler = false; o.preFiller = true end   -- a filler with a condition can pass: the next filler below it is cast then
    o.pick = function(S) if WL.ruleCond(w, S, build) then return base.pick(S) end return nil end
    return o
  end
  local m = type(key) == 'string' and key:match('^rule:(%d+)$')
  local r = m and build and type(build.rules) == 'table' and build.rules[tonumber(m) + 1]
  if type(r) ~= 'table' or not indexOf(WL.RULE_SPELLS, r.spell) then return nil end
  local spell = r.spell
  return { rule = r, label = WL.ruleText(r, build), filler = not r.when, deep = WL.condDeep(r.when, build), pick = function(S)
    if not S.has(spell) or not S.ready(spell) then return nil end
    return WL.ruleCond(r.when, S, build) and spell or nil
  end }
end
-- Does a condition run the end-of-fight DoT check or a whole built-in check (refresh, paysOff, check)? The sim asks the
-- actions below a DoT what they would cast instead (to value the DoT); such a condition is not asked there - it would
-- start that DoT check again, without end.
function WL.condDeep(n, build, depth)
  depth = depth or 0
  if type(n) ~= 'table' or depth > 12 then return false end
  local t = n.t
  if t == 'refresh' or t == 'paysOff' or t == 'check' then return true end
  if t == 'all' or t == 'any' then local c = list(n.c); for i = 1, #c do if WL.condDeep(c[i], build, depth + 1) then return true end end; return false end
  if t == 'not' then return WL.condDeep(n.c, build, depth + 1) end
  if t == 'var' then local x = vars(build)[n.name]; return (type(x) == 'table' and x.cond ~= nil) and WL.condDeep(x.cond, build, depth + 1) or false end
  return false
end
local function numText(x)
  if x == floor(x) and abs(x) < 1e15 then return string.format('%d', x) end
  for p = 1, 17 do local t = string.format('%.' .. p .. 'g', x); if tonumber(t) == x then return t end end
  return tostring(x)
end
-- A condition / rule in words.
function WL.condText(n, build)
  if type(n) ~= 'table' then return 'always' end
  local function sn(k) return (WL.SPELLS[k] or {}).name or tostring(k) end
  local function v() return WL.valText(n.v) end
  local function u() if type(n.v) == 'table' and n.v.var == nil then return '' end; return ' s' end
  local t, op = n.t, tostring(n.op)
  if t == 'all' or t == 'any' then
    local c, parts = list(n.c), {}
    if #c == 0 then return t == 'all' and 'always' or 'never' end
    for i = 1, #c do parts[i] = WL.condText(c[i], build) end
    return '(' .. table.concat(parts, t == 'all' and ' and ' or ' or ') .. ')'
  end
  if t == 'not' then return 'not ' .. WL.condText(n.c, build) end
  if t == 'dot' then return sn(n.spell) .. ' time left ' .. op .. ' ' .. v() .. u() end
  if t == 'aura' then return (auraName(n.aura) or tostring(n.aura)) .. ' time left ' .. op .. ' ' .. v() .. u() end
  if t == 'cd' then return sn(n.spell) .. ' cooldown ' .. op .. ' ' .. v() .. u() end
  if t == 'fight' then
    return (n.what == 'elapsed' and 'fight time gone' or n.what == 'bossHp' and 'boss health %' or 'fight time left') .. ' ' .. op .. ' ' .. v() .. (n.what == 'bossHp' and '' or ' s')
  end
  if t == 'mana' then return 'mana % ' .. op .. ' ' .. v() end
  if t == 'shards' then return 'Soul Shards ' .. op .. ' ' .. v() end
  if t == 'brand' then return 'Demonic Brand charges ' .. op .. ' ' .. v() end
  if t == 'petHp' then return 'demon health % ' .. op .. ' ' .. v() end
  if t == 'var' then return tostring(n.name) end
  if t == 'known' then return 'you know ' .. sn(n.spell) end
  if t == 'talent' then return ((WL.TALENT_BY_KEY[n.talent] or {}).name or tostring(n.talent)) .. ' points ' .. op .. ' ' .. v() end
  if t == 'pet' then return 'a demon is out' end
  if t == 'setting' then return WL.APL_SETTINGS[n.key] or tostring(n.key) end
  if t == 'refresh' then return sn(n.spell) .. ' needs a recast' end
  if t == 'paysOff' then return sn(n.spell) .. ' still pays off' end
  if t == 'manaNeed' then return 'the rest of the fight needs more mana than you have' end
  if t == 'freeMana' then return 'free mana is ready' end
  if t == 'minDot' then return 'shortest DoT time left ' .. op .. ' ' .. v() .. u() end
  if t == 'fsr' then return 'time since you last spent mana ' .. op .. ' ' .. v() .. u() end
  if t == 'check' then return WL.APL_CHECKS[n.act] or tostring(n.act) end
  return '?'
end
-- A number of a condition in words (also a cast time, the execute threshold, and "_" for a number you fill in).
function WL.valText(x)
  if type(x) == 'table' then
    if x.var ~= nil then return tostring(x.var) end
    if x.cast ~= nil then return ((WL.SPELLS[x.cast] or {}).name or tostring(x.cast)) .. ' cast time' end
    if x.exec then return 'the execute %' end
    if x.param ~= nil then return '_' end
  end
  return type(x) == 'number' and numText(x) or tostring(x)
end
-- A Wrack line that casts Wrack again on itself after its tick N (the Wrack filler's number, sim v233) says so.
function WL.recastText(r)
  local n = r and tonumber(r.recastTick)
  return (n and n > 0) and (', cast again on itself after its tick ' .. numText(n)) or ''
end
function WL.ruleText(r, build)
  return (r.name and (r.name .. ': ') or '') .. ((WL.SPELLS[r.spell] or {}).name or tostring(r.spell)) .. (r.when and (' if ' .. WL.condText(r.when, build)) or '') .. WL.recastText(r)
end
-- Faults in a rule's condition (unknown spell, aura, operator, variable, a number that is not one).
function WL.condErrors(n, build, where, depth, out)
  out = out or {}
  local b = build or {}
  depth = depth or 0
  if type(n) ~= 'table' then return out end
  if depth > 12 then out[#out + 1] = where .. ': the condition is nested too deep'; return out end
  local function num()
    local x = WL.ruleNum(n.v, b)
    if not (x == x and x ~= huge and x ~= -huge) then
      out[#out + 1] = where .. ': ' .. ((type(n.v) == 'table' and n.v.var ~= nil) and ('no number named "' .. tostring(n.v.var) .. '"')
        or (type(n.v) == 'table' and n.v.cast ~= nil) and ('unknown spell "' .. tostring(n.v.cast) .. '"') or 'a number is missing')
    end
    if not indexOf(WL.RULE_OPS, n.op) then out[#out + 1] = where .. ': unknown comparison "' .. tostring(n.op) .. '"' end
  end
  local t = n.t
  if t == 'all' or t == 'any' then local c = list(n.c); for i = 1, #c do WL.condErrors(c[i], b, where, depth + 1, out) end
  elseif t == 'not' then WL.condErrors(n.c, b, where, depth + 1, out)
  elseif t == 'dot' then if not indexOf(WL.RULE_DOTS, n.spell) then out[#out + 1] = where .. ': "' .. tostring(n.spell) .. '" is not a DoT' end; num()
  elseif t == 'aura' then if not auraName(n.aura) then out[#out + 1] = where .. ': unknown buff "' .. tostring(n.aura) .. '"' end; num()
  elseif t == 'cd' then if not WL.SPELLS[n.spell] then out[#out + 1] = where .. ': unknown spell "' .. tostring(n.spell) .. '"' end; num()
  elseif t == 'fight' then if n.what ~= 'remaining' and n.what ~= 'elapsed' and n.what ~= 'bossHp' then out[#out + 1] = where .. ': unknown fight value' end; num()
  elseif t == 'mana' or t == 'shards' or t == 'brand' or t == 'petHp' then num()
  elseif t == 'var' then local x = vars(b)[n.name]; if type(x) ~= 'table' or x.cond == nil then out[#out + 1] = where .. ': no condition named "' .. tostring(n.name) .. '"' end
  elseif t == 'known' then if not WL.SPELLS[n.spell] then out[#out + 1] = where .. ': unknown spell "' .. tostring(n.spell) .. '"' end
  elseif t == 'refresh' or t == 'paysOff' then if not indexOf(WL.RULE_DOTS, n.spell) then out[#out + 1] = where .. ': "' .. tostring(n.spell) .. '" is not a DoT' end
  elseif t == 'talent' then if not WL.TALENT_BY_KEY[n.talent] then out[#out + 1] = where .. ': unknown talent "' .. tostring(n.talent) .. '"' end; num()
  elseif t == 'setting' then if not WL.APL_SETTINGS[n.key] then out[#out + 1] = where .. ': unknown setting "' .. tostring(n.key) .. '"' end
  elseif t == 'check' then if not WL.APL_CHECKS[n.act] then out[#out + 1] = where .. ': unknown check "' .. tostring(n.act) .. '"' end
  elseif t == 'pet' or t == 'manaNeed' or t == 'freeMana' then -- nothing to check
  elseif t == 'minDot' or t == 'fsr' then num()
  else out[#out + 1] = where .. ': unknown condition' end
  return out
end
-- The priority with its groups put in place (one level; a group inside a group is left out).
function WL.expandGroups(build, rot)
  local g, out = (build and type(build.groups) == 'table') and build.groups or {}, {}
  rot = rot or build.rotation
  for i = 1, #rot do
    local a = rot[i]
    local m = type(a) == 'string' and a:match('^group:(.+)$')
    if not m then out[#out + 1] = a
    else
      local list = type(g[m]) == 'table' and g[m] or {}
      for j = 1, #list do if not tostring(list[j]):match('^group:') then out[#out + 1] = list[j] end end
    end
  end
  return out
end

function WL.effectiveRotation(build, cfg)
  local rot, f = WL.expandGroups(build), (cfg and cfg.fight) or {}
  if f.multiDot and ((f.targets and f.targets ~= 0) and f.targets or 1) >= 2 and not indexOf(rot, 'multiDot') then
    local fi
    for i = 1, #rot do
      local a = WL.actionOf(rot[i], build)
      if a and (a.filler or a.preFiller) then fi = i; break end
    end
    local si = indexOf(rot, 'shadowBoltSpread')
    if si and (not fi or si < fi) then fi = si end
    if not fi then fi = #rot + 1 end
    -- sim v208: right above "Life Tap when needed" when that comes first (only lifeTapNeed; other Life Tap actions keep
    -- their place)
    local ti = indexOf(rot, 'lifeTapNeed')
    if ti and ti < fi then fi = ti end
    table.insert(rot, fi, 'multiDot')
  end
  return rot
end

WL.PRECAST_SPELLS = {}
for i = 1, #WL.SPELL_ORDER do
  local k = WL.SPELL_ORDER[i]
  local s = WL.SPELLS[k]
  if k ~= 'shadowBoltMax' and (s.cast or 0) > 0 and s.kind ~= 'channel' and s.kind ~= 'utility' then WL.PRECAST_SPELLS[#WL.PRECAST_SPELLS + 1] = k end
end
-- Does build b cast the highest-rank Shadow Bolt next to its own (the action, or a rule)? (sim v289)
function WL.castsBoltMax(b)
  local rot = WL.expandGroups(b)
  for i = 1, #rot do
    local A = WL.actionOf(rot[i], b)
    if rot[i] == 'shadowBoltMax' or (A and A.rule and A.rule.spell == 'shadowBoltMax') then return true end
  end
  return false
end
function WL.precastOf(build, cfg, tbl)
  local k = cfg and cfg.fight and cfg.fight.precast
  if k == 'shadowBolt' and WL.castsBoltMax(build) then k = 'shadowBoltMax' end   -- sim v289: that one is precast then
  if not k or k == '' or not (k == 'shadowBoltMax' or indexOf(WL.PRECAST_SPELLS, k)) or not tbl or not tbl[k] or not (tbl[k].cast > 0) then return nil end
  local e = tbl[k]                                         -- sim v249: not when it does not reach the boss at your distance
  if not WL.inReach(cfg, e.reach ~= nil and e.reach or WL.reachOf(e.range, e.radius)) then return nil end
  return k
end

-- ---------------------------------------------------------------------------------------------------------------------
-- custom-builds.js: validation and the numbers of priority actions
-- ---------------------------------------------------------------------------------------------------------------------
function WL.actionParams(b, key)
  local A, out = WL.ACTIONS[key], {}
  local own = (b and b.params and b.params[key]) or {}
  if A and A.params then
    for i = 1, #A.params do local p = A.params[i]; out[p.key] = own[p.key] ~= nil and own[p.key] or p.def end
  end
  return out
end
function WL.actionLabel(b, key)
  local g = type(key) == 'string' and key:match('^group:(.+)$')
  if g then
    local n = b and type(b.groups) == 'table' and b.groups[g]
    return 'Group "' .. g .. '"' .. (type(n) == 'table' and (' (' .. #n .. ' action' .. (#n == 1 and '' or 's') .. ')') or '')
  end
  local A = WL.actionOf(key, b)
  if not A then return key end
  if A.rule or not A.params then return A.label end
  local v, i = WL.actionParams(b, key), 0
  return (A.label:gsub('_', function() i = i + 1; local p = A.params[i]; return p and tostring(v[p.key]) or '_' end))
end
-- Every action a build uses: its list, and what is in its groups (also in a group the list does not name).
function WL.actionsInUse(b)
  local out = WL.expandGroups(b, b.rotation or {})
  for _, g in pairs(type(b.groups) == 'table' and b.groups or {}) do
    if type(g) == 'table' then for i = 1, #g do out[#out + 1] = g[i] end end
  end
  return out
end
-- rotation: the actions the build uses, those in groups too (WL.actionsInUse; sim v288: a group's action lost its numbers).
function WL.cleanParams(params, rotation)
  local out, any = {}, false
  for a, own in pairs(params or {}) do
    local A = WL.ACTIONS[a]
    if A and A.params and not (rotation and not indexOf(rotation, a)) and type(own) == 'table' then
      for i = 1, #A.params do
        local p = A.params[i]
        local v = own[p.key]
        if type(v) == 'number' and v == v and v ~= huge and v ~= -huge then out[a] = out[a] or {}; out[a][p.key] = v; any = true end
      end
    end
  end
  return any and out or nil
end

local R2_ACTIONS = { shadowBoltR2 = 'shadowBolt', isbUpkeepR2 = 'isbUpkeep', shadowBoltR2LowMana = false }
function WL.migrateRotation(rot)
  local out = {}
  for i = 1, #rot do
    local a = rot[i]
    local m = a
    if R2_ACTIONS[a] ~= nil then m = R2_ACTIONS[a] end
    if m and not indexOf(out, m) then out[#out + 1] = m end
  end
  return out
end

-- Talents a Forever patch removed: old build codes still load. Malediction became Grim Reach in the same place of the
-- tree: its points move there as far as they fit, the rest are left unspent. Returns the talents and what was moved.
function WL.migrateTalents(t)
  local out, notes, R = {}, {}, WL.RETIRED_TALENTS or {}
  for k, v in pairs(t or {}) do if not R[k] and type(v) == 'number' and v ~= 0 then out[k] = v end end
  for k, v in pairs(t or {}) do
    local r, n = R[k], type(v) == 'number' and v or 0
    if r and n ~= 0 then
      local to = WL.TALENT_BY_KEY[r.to]
      local m = math.min(n, to.ranks - (out[r.to] or 0))
      if m > 0 then out[r.to] = (out[r.to] or 0) + m end
      local pts = n > 1 and 's' or ''
      notes[#notes + 1] = r.name .. ' no longer exists: ' .. (m > 0 and (m .. ' of its ' .. n .. ' point' .. pts .. ' moved to ' .. to.name)
        or ('its ' .. n .. ' point' .. (n > 1 and 's are' or ' is') .. ' unspent')) .. ((m > 0 and n > m) and (', ' .. (n - m) .. ' unspent') or '')
    end
  end
  return out, notes
end

local GATED = { conflagrate = 'conflagrate', conflagrateExpire = 'conflagrate', shadowburn = 'shadowburn', incinerate = 'incinerate', wrack = 'wrack', wrackDots = 'wrack', siphonLife = 'siphonLife',
  searingPainBrand = 'demonicBrand', searingPainDecimation = 'decimation', lifeTapPet = 'demonicEnergies', shadowburnSnF = 'shadowAndFlame', conflagrateSnF = 'shadowAndFlame', shadowBoltSpread = 'improvedShadowBolt', isbUpkeep = 'improvedShadowBolt',
  curseOfExhaustion = 'curseOfExhaustion' }   -- sim v248
WL.GATED_ACTIONS = GATED

-- Returns a list of problems (empty = legal and simulatable). `loose` = a character read from the game: its talent
-- points need not add up to 51 and the row rules are the game's business.
function WL.validateBuild(b, loose)
  local errs, total, t = {}, 0, b.talents or {}
  local function err(s) errs[#errs + 1] = s end
  for k, pts in pairs(t) do
    local tal = WL.TALENT_BY_KEY[k]
    if not tal then err('Unknown talent "' .. tostring(k) .. '"')
    else
      total = total + pts
      if not (pts >= 1 and pts <= tal.ranks) then err(tal.name .. ': ' .. pts .. ' points (max ' .. tal.ranks .. ')') end
      if not loose then
        if tal.req and (t[tal.req] or 0) < tal.reqQty then err(tal.name .. ' needs ' .. tal.reqQty .. ' point(s) in ' .. WL.TALENT_BY_KEY[tal.req].name) end
        local below = 0
        for k2, p2 in pairs(t) do local t2 = WL.TALENT_BY_KEY[k2]; if t2 and t2.tree == tal.tree and t2.row < tal.row then below = below + p2 end end
        if below < tal.row * 5 then err(tal.name .. ' (row ' .. (tal.row + 1) .. ') needs ' .. tal.row * 5 .. ' points in ' .. WL.TREES[tal.tree].name .. ' above it (has ' .. below .. ')') end
      end
    end
  end
  if not loose and total ~= 51 then err('Spend exactly 51 points (now ' .. total .. ')') end
  if b.pet and not indexOf(WL.PET_KEYS, b.pet) then err('Unknown pet "' .. tostring(b.pet) .. '"') end
  if b.sacrifice and not indexOf(WL.SACRIFICE_KEYS, b.sacrifice) then err('Unknown sacrifice "' .. tostring(b.sacrifice) .. '"') end
  if b.sacrifice and (t.demonicSacrifice or 0) == 0 then err('A sacrifice needs the Demonic Sacrifice talent') end
  if b.sacrifice and b.pet and (t.demonicPact or 0) == 0 then err('Keeping a pet out after a sacrifice needs Demonic Pact') end
  if b.sacrifice and b.pet and b.pet == b.sacrifice then err('Demonic Pact: the sacrificed demon cannot be the one you keep out') end
  if not WL.OILS[b.oil] then err('Unknown weapon stone "' .. tostring(b.oil) .. '"') end
  if type(b.ranks) == 'table' then                            -- sim v238: spell ranks of the build's own
    local keys = {}
    for k in pairs(b.ranks) do keys[#keys + 1] = tostring(k) end
    table.sort(keys)
    for _, k in ipairs(keys) do
      local sk = (k == 'nightfall' or k == 'shadowBoltMax') and 'shadowBolt' or k   -- shadowBoltMax: only from WL.characterRanks
      local s = WL.SPELLS[sk]
      local what = k == 'nightfall' and 'Nightfall (Shadow Trance) Shadow Bolt' or (s and s.name or k)
      if not s then err('A rank for an unknown spell "' .. k .. '"')
      elseif not WL.rankEntry(sk, b.ranks[k]) then err(what .. ': there is no Rank ' .. tostring(b.ranks[k]) .. ' in the sim') end
    end
  end
  -- Rules ('rule:N'), groups ('group:Name', put in place) and variables of the build's own.
  local rot0 = b.rotation or {}
  for i = 1, #rot0 do
    local m = type(rot0[i]) == 'string' and rot0[i]:match('^group:(.+)$')
    if m then
      local g = type(b.groups) == 'table' and b.groups[m]
      if type(g) ~= 'table' then err('No group named "' .. m .. '"')
      elseif #g == 0 then err('Group "' .. m .. '" is empty')
      else for j = 1, #g do if tostring(g[j]):match('^group:') then err('Group "' .. m .. '": a group cannot hold another group') end end end
    end
  end
  -- A rule's talent is asked for only when the rule is in the priority or a group (sim v234): one that is not does nothing.
  local function ruleUsed(id)
    if indexOf(rot0, id) then return true end
    if type(b.groups) == 'table' then
      for _, g in pairs(b.groups) do if type(g) == 'table' and indexOf(g, id) then return true end end
    end
    return false
  end
  for i, r in ipairs(type(b.rules) == 'table' and b.rules or {}) do
    local where = 'Rule ' .. i .. ((type(r) == 'table' and r.name) and (' (' .. tostring(r.name) .. ')') or '')
    local sp = type(r) == 'table' and WL.SPELLS[r.spell]
    if not sp or not indexOf(WL.RULE_SPELLS, r.spell) then err(where .. ': unknown spell "' .. tostring(type(r) == 'table' and r.spell) .. '"')
    else
      if sp.talent and (t[sp.talent] or 0) == 0 and ruleUsed('rule:' .. (i - 1)) then err(where .. ': ' .. sp.name .. ' needs the ' .. WL.TALENT_BY_KEY[sp.talent].name .. ' talent') end
      WL.condErrors(r.when, b, where, 0, errs)
    end
  end
  if type(b.actWhen) == 'table' then                          -- conditions on built-in actions
    local keys = {}
    for k in pairs(b.actWhen) do keys[#keys + 1] = tostring(k) end
    table.sort(keys)
    for _, k in ipairs(keys) do
      if not WL.ACTIONS[k] then err('A condition for an unknown action "' .. k .. '"')
      else WL.condErrors(b.actWhen[k], b, '"' .. WL.ACTIONS[k].label .. '"', 0, errs) end
    end
  end
  if type(b.vars) == 'table' then
    local names = {}
    for k in pairs(b.vars) do names[#names + 1] = k end
    table.sort(names)
    for _, k in ipairs(names) do
      local v = b.vars[k]
      if not (type(k) == 'string' and #k <= 30 and k:match('^%a[%w_ %-]*$')) then err('Variable "' .. tostring(k) .. '": a name of letters, digits and spaces (up to 30)') end
      if type(v) ~= 'table' or (v.cond == nil and not (type(v.num) == 'number' and v.num == v.num and v.num ~= huge and v.num ~= -huge)) then err('Variable "' .. tostring(k) .. '" is empty')
      elseif v.cond ~= nil then WL.condErrors(v.cond, b, 'Variable "' .. k .. '"', 0, errs) end
    end
  end
  local rot = WL.expandGroups(b, rot0)
  if #rot == 0 then err('The priority list is empty') end
  for i = 1, #rot do
    if not WL.actionOf(rot[i], b) then
      err(tostring(rot[i]):match('^rule:') and ('The priority list names a rule that does not exist (' .. rot[i] .. ')') or ('Unknown priority action "' .. tostring(rot[i]) .. '"'))
    end
  end
  local fi
  for i = 1, #rot do local A = WL.actionOf(rot[i], b); if A and A.filler then fi = i; break end end
  if not fi and #rot > 0 then err('The priority list needs a filler (Shadow Bolt, Searing Pain, Incinerate, ... or a rule without a condition) at the end')
  elseif fi and fi < #rot then err('Everything after the first filler (' .. WL.actionOf(rot[fi], b).label .. ') is never cast - move the filler to the end') end
  if indexOf(rot, 'shadowburnSnF') and (t.shadowburn or 0) == 0 then err('"' .. WL.ACTIONS.shadowburnSnF.label .. '" needs the Shadowburn talent') end
  if indexOf(rot, 'conflagrateSnF') and (t.conflagrate or 0) == 0 then err('"' .. WL.ACTIONS.conflagrateSnF.label .. '" needs the Conflagrate talent') end
  for i = 1, #rot do
    local a = rot[i]
    if GATED[a] and (t[GATED[a]] or 0) == 0 and WL.ACTIONS[a] then err('"' .. WL.ACTIONS[a].label .. '" needs the ' .. WL.TALENT_BY_KEY[GATED[a]].name .. ' talent') end
  end
  for i = 1, #rot do
    local A = WL.ACTIONS[rot[i]]
    if A and A.params then
      local v = WL.actionParams(b, rot[i])
      for j = 1, #A.params do
        local p = A.params[j]
        if not (type(v[p.key]) == 'number' and v[p.key] >= p.min and v[p.key] <= p.max) then
          err('"' .. A.label:gsub('_', '...') .. '": ' .. p.name .. ' must be a number from ' .. p.min .. ' to ' .. p.max)
        end
      end
    end
  end
  if (indexOf(rot, 'searingPainBrand') or indexOf(rot, 'lifeTapPet')) and not b.pet then err('Demonic Brand upkeep / Life Tap for the pet need a pet out') end
  if indexOf(rot, 'healthFunnel') and not b.pet then err('"' .. WL.ACTIONS.healthFunnel.label:gsub('_', '\226\128\166') .. '" needs a demon out') end   -- sim v248
  local swaps = { { 'swapToImp', 'imp' }, { 'swapToSuccubus', 'succubus' } }
  for i = 1, 2 do
    local s = swaps[i]
    if indexOf(rot, s[1]) then
      local lab = '"' .. WL.ACTIONS[s[1]].label .. '"'
      local need = { 'demonicSacrifice', 'demonicPact', 'felDomination' }
      for j = 1, 3 do if (t[need[j]] or 0) == 0 then err(lab .. ' needs the ' .. WL.TALENT_BY_KEY[need[j]].name .. ' talent') end end
      if not b.pet then err(lab .. ' needs a pet out at the start (it is the one that gets sacrificed)')
      elseif b.pet == s[2] then err(lab .. ': that demon is already out - pick the other swap') end
    end
  end
  if indexOf(rot, 'swapToImp') and indexOf(rot, 'swapToSuccubus') then err('Only one pet swap per fight - keep one of the two swap actions') end
  if indexOf(rot, 'bane') and indexOf(rot, 'baneOfAgony') then err('Keep one Bane action: "' .. WL.ACTIONS.bane.label .. '" or "' .. WL.ACTIONS.baneOfAgony.label .. '"') end
  if b.timeline then
    if type(b.timeline) ~= 'table' then err('The fight timeline is damaged')
    else
      for i = 1, #b.timeline do
        local e = b.timeline[i]
        local s = e and WL.SPELLS[e.k]
        if not s or not indexOf(WL.TIMELINE_SPELLS, e.k) then err('Timeline entry ' .. i .. ': unknown spell "' .. tostring(e and e.k) .. '"')
        elseif s.talent and (t[s.talent] or 0) == 0 then err('Timeline: ' .. s.name .. ' needs the ' .. WL.TALENT_BY_KEY[s.talent].name .. ' talent') end
        if not (e and type(e.t) == 'number' and e.t >= 0 and e.t ~= huge) then err('Timeline entry ' .. i .. ': bad start time') end
      end
    end
  end
  return errs
end
