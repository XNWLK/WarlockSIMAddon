-- The fight itself, carried over from the sim's engine/sim.js function by function (same names, same order).
-- One call of WL.simulateOnce = one fight; WL.simulate = many fights averaged.
-- Event order at equal timestamps: periodic ticks (0) -> cast completions (1) -> player decisions (2).
-- Left out on purpose (nothing here changes a fight): the event log, the aura intervals / uptimes for the timeline,
-- the vulnerable-hit counters and the notes about skipped DoTs. tools/check-engine.js compares damage, mana and health.
local ADDON, WL = ...
if WL.notWarlock then return end   -- not a Warlock: nothing of the addon loads (Class.lua)

local floor, min, max, huge = math.floor, math.min, math.max, math.huge
local sub = string.sub
local makeRng, xorSeed, indexOf, copy, racialOf = WL.makeRng, WL.xorSeed, WL.indexOf, WL.copy, WL.racialOf
local NIGHTFALL, SIPHON_SET, WRACK_SET = WL.NIGHTFALL_SET, WL.SOUL_SIPHON_SET, WL.WRACK_SPEED_SET
local SIPHON_LIST = WL.SOUL_SIPHON_EFFECTS
local EPS = 1e-9
local TWO32 = 4294967296

local function round(x) return floor(x + 0.5) end

-- Event order in the heap, "x before y": x.t earlier (by more than 1e-9), or the same time and a lower order number o,
-- or the same order and pushed earlier (seq). Written out inside push and pop below: it is the most called piece of a fight.

-- caches over all fights: is this damage row a pet's; a row's spell without its "x2:" target prefix
local ISPET, BASEK, XKEY = {}, {}, { [2] = {}, [3] = {} }
local function xkey(ti, key)
  local t = XKEY[ti]
  local v = t[key]
  if not v then v = 'x' .. ti .. ':' .. key; t[key] = v end
  return v
end

local NOT_ALT = { bane = 1, baneOfAgony = 1, corruption = 1, siphonLife = 1, immolate = 1, multiDot = 1, curseOfElements = 1, curseOfExhaustion = 1, lifeTapPet = 1, lifeTapBelow = 1, lifeTapNeed = 1, healthFunnel = 1,
                  swapToImp = 1, swapToSuccubus = 1, shadowBoltSpread = 1, isbUpkeep = 1, deathCoilFinisher = 1 }
local FEL_CONC = { drainLife = 1, drainSoul = 1, wrack = 1 }

-- Custom cooldown timeline (options.activesTimeline) as { slot = { sorted times } }.
function WL.cdTime(x, cfg, dur)
  if x == 'exec' then return (dur or cfg.fight.duration) * (1 - cfg.fight.executePct / 100) end
  if x == 'doom' then return 60 end
  return x
end
function WL.activesTimelineOf(cfg)
  local src, C, out = (cfg.options and cfg.options.activesTimeline) or {}, cfg.consumables or {}, {}
  local function first(test, fallback)
    for i = 1, #WL.CONSUMABLE_ORDER do
      local k = WL.CONSUMABLE_ORDER[i]
      if C[k] and C[k].on and test(C[k]) then return k end
    end
    return fallback
  end
  local legacy = { potion = first(function(c) return c.cdGroup == 'potion' end, 'majorSpellblasting'), rune = 'demonicRune', sapper = 'goblinSapper',
                   explosive = first(function(c) return c.explosive and c.explosive.cdGroup ~= 'sapper' end, 'denseDynamite') }
  local function put(k, v)
    local a = {}
    if type(v) == 'table' then
      for i = 1, #v do
        local x = v[i]
        if x ~= 'exec' and x ~= 'doom' then x = tonumber(x) end
        if x ~= nil and (type(x) == 'string' or (x == x and x ~= huge and x >= 0)) and not indexOf(a, x) then a[#a + 1] = x end
      end
    end
    for i = 2, #a do                                   -- stable insertion sort by the second an entry stands for
      local x, j = a[i], i - 1
      while j >= 1 and WL.cdTime(a[j], cfg) > WL.cdTime(x, cfg) do a[j + 1] = a[j]; j = j - 1 end
      a[j + 1] = x
    end
    if #a > 0 then out[k] = a end
  end
  local keys = {}
  for k in pairs(src) do keys[#keys + 1] = k end
  table.sort(keys)
  for i = 1, #keys do if legacy[keys[i]] then put(legacy[keys[i]], src[keys[i]]) end end
  for i = 1, #keys do if not legacy[keys[i]] then put(keys[i], src[keys[i]]) end end
  return out
end

-- Sim v238 [A83]: health regeneration in combat - { tick = s, amt = health a tick, hp5, troll } or nil when nothing
-- regenerates. A tick every combat.healthRegen.tickS (2.02 s) from the pull credits HP5 x tickS / 5 (0.404 x HP5; HP5 =
-- the worn items', WL.gearHp5); no Spirit health regeneration in combat, except a Troll's share of its own out-of-combat
-- tick (Regeneration). Sim v248: + your Demon Armor's HP5 (WL.demonArmorOf: 15, x 1.15 / 1.30 with the build's Demonic
-- Aegis) when fight.demonArmor is on - da = that HP5 (0 when off); hp5 stays the items'.
function WL.healthRegenTick(cfg, raceKey, stats, build)
  local hr = cfg and cfg.combat and cfg.combat.healthRegen
  if not hr or not (type(hr.tickS) == 'number' and hr.tickS > 0) then return nil end
  local hp5, spi, troll = WL.gearHp5 and WL.gearHp5(cfg) or 0, (stats and stats.spi) or 0, 0
  local dArm = WL.demonArmorOf and WL.demonArmorOf(cfg, build) or nil
  local da = dArm and dArm.hp5 or 0
  if raceKey == 'troll' then troll = hr.trollInCombat * hr.trollRegen * hr.spiritK * (hr.perSpi50 * min(spi, 50) + hr.perSpiAbove * max(spi - 50, 0)) end
  local amt = (hp5 + da) * hr.tickS / 5 + troll
  return amt > 0 and { tick = hr.tickS, amt = amt, hp5 = hp5, da = da, troll = troll } or nil
end
-- Sim v248: a demon's maximum health at level 60: (base + perOwnerSta x your Stamina) x (1 + Fel Vitality's health %). 0 = not known.
function WL.petMaxHealth(cfg, pet, stats, build)
  local h = cfg and cfg.petHealth
  local b = h and h.base and h.base[pet]
  if not b then return 0 end
  return (b + (h.perOwnerSta or 0) * ((stats and stats.sta) or 0)) * (1 + WL.talentValue(build, 'felVitality', 'healthPct') / 100)
end

-- What a fight needs that depends on the build and the settings only (never on the race, the seed or the length): worked out
-- at the first fight of a run and kept in the run's own table (opt.pre of WL.simulateOnce: a new {} for every WL.simulate and
-- for each side of WL.pairedRun, never kept on the settings or the build; without it every fight works it out itself). A
-- fight only reads it: what it changes (uses left, cooldowns, stacks) is in its own tables.
local function runSetup(pre, build, cfg)
  pre = pre or {}
  if pre.buffs then return pre end
  local trk, sf = WL.equippedTrinkets(cfg), WL.equippedSetFx(cfg)
  for i = 1, #sf do trk[#trk + 1] = sf[i] end              -- set bonuses with an effect, shaped like trinkets
  -- Sim v250 [A149]: x.pslot = the slot whose proc state (trs[..].procUntil) holds this proc's buff - the first worn copy of a
  -- oneBuff item (two Draconic Infused Emblems roll on their own but share one buff that a proc of either renews), else its own.
  for i = 1, #trk do
    local x = trk[i]
    local p = x.fx.proc
    x.pslot = x.slot
    if p and p.oneBuff then for j = 1, #trk do if trk[j].id == x.id and trk[j].fx.proc then x.pslot = trk[j].slot; break end end end
  end
  local ifx, all = {}, WL.equippedItemFx(cfg)              -- sim v224: only items with a proc (Book of the Dead's use is with the trinkets)
  for i = 1, #all do if all[i].fx.proc then ifx[#ifx + 1] = all[i] end end
  local rot, acts = WL.effectiveRotation(build, cfg), { hasFill = false }   -- hasFill: has the priority a filler (the opener rule, sim v212)?
  for i = 1, #rot do
    local a = WL.actionOf(rot[i], build)
    acts[i] = a
    if a and (a.filler or a.preFiller) then acts.hasFill = true end
  end
  pre.trk, pre.epr, pre.ifx, pre.rot, pre.acts = trk, WL.equippedEnchantFx(cfg), ifx, rot, acts
  pre.cons, pre.tap, pre.trEq = WL.activeConsumables(cfg), WL.tapMult(cfg, build), WL.trinketEquipFx(cfg)
  pre.buffs = WL.activeBuffs(cfg)                          -- last: it says that the table is complete
  return pre
end

function WL.simulateOnce(build, raceKey, cfg, opt)
  opt = opt or {}
  local stats = opt.stats or WL.computeStats(build, raceKey, cfg)
  local tbl = opt.table or WL.buildSpellTable(build, stats, cfg)
  local SPELLS = WL.spellsFor(cfg, build)                -- trainer ranks, or the AQ20 book ranks; the build's ranks (sim v238)
  local seed0 = opt.seed
  if seed0 == nil then seed0 = floor((opt.rng or makeRng(cfg.fight.seed))() * TWO32) end
  -- Independent random streams per roll type (common random numbers for stat weights).
  local Rhit, Rcrit, Rproc = makeRng(xorSeed(seed0, 0x1B873593)), makeRng(xorSeed(seed0, 0x85EBCA6B)), makeRng(xorSeed(seed0, 0xC2B2AE35))
  local Rvuln, Rpet, Rjow = makeRng(xorSeed(seed0, 0x27D4EB2F)), makeRng(xorSeed(seed0, 0x165667B1)), makeRng(xorSeed(seed0, 0x3C6EF372))
  local Rpush = makeRng(xorSeed(seed0, 0x61C88647))
  local dur, cb, fight = opt.duration or cfg.fight.duration, cfg.combat, cfg.fight
  local executePct = fight.executePct
  local race = WL.RACES[raceKey]
  local racialCd, racialProc = racialOf(race, 'cooldown'), racialOf(race, 'proc')
  local talentValue = WL.talentValue
  local TVC = {}
  local function tv(k, f)
    local c = TVC[k]
    if not c then c = {}; TVC[k] = c end
    local q = f or ''
    local v = c[q]
    if v == nil then v = talentValue(build, k, f); c[q] = v end
    return v
  end
  local tick = WL.onTick                                 -- the game's frame budget (nil outside the game)
  local evCount = 0

  -- ---------- tiny binary heap ----------
  local HA, HN, HSEQ = {}, 0, 0
  local function push(ev)
    local seq = HSEQ
    HSEQ = seq + 1
    ev.seq = seq
    local i = HN + 1
    HN = i
    local t, o = ev.t, ev.o
    while i > 1 do                                         -- the new event moves up while it comes before its parent
      local p = (i - i % 2) / 2
      local y = HA[p]
      local d = t - y.t
      if d < -1e-9 or (d <= 1e-9 and (o < y.o or (o == y.o and seq < y.seq))) then HA[i] = y; i = p else break end
    end
    HA[i] = ev
  end
  local function pop()
    local top = HA[1]
    local at, k = top.t, top.nx
    local last, n
    if k then top.i = k; k = k + 1 end
    if k and k < top.n then                                -- a row of ticks: the same event moves on to its next tick
      top.nx = k; top.t = top.t0 + (k + 1) * top.every; top.seq = top.seq + 1
      last, n = top, HN
    else
      last, n = HA[HN], HN - 1
      HA[HN] = nil
      HN = n
    end
    if n > 0 then                                          -- the last event moves down from the top: below the earlier of its children
      local i = 1
      local lt, lo, lseq = last.t, last.o, last.seq
      while true do
        local l = 2 * i
        if l > n then break end
        local m
        local c = HA[l]
        local mt, mo, mseq = lt, lo, lseq
        local d = c.t - lt
        if d < -1e-9 or (d <= 1e-9 and (c.o < lo or (c.o == lo and c.seq < lseq))) then m = l; mt, mo, mseq = c.t, c.o, c.seq end
        if l < n then
          local e = HA[l + 1]
          d = e.t - mt
          if d < -1e-9 or (d <= 1e-9 and (e.o < mo or (e.o == mo and e.seq < mseq))) then m = l + 1 end
        end
        if not m then break end
        HA[i] = HA[m]; i = m
      end
      HA[i] = last
    end
    return top, at
  end

  -- ---------- state ----------
  local cds, dots, buffs = {}, {}, {}
  local S = {
    t = 0, remaining = dur, cfg = cfg, build = build,
    mana = stats.maxMana, health = stats.maxHealth, shards = huge,
    busyUntil = 0, gcdReady = 0, lastRegen = 0,
    lastSpend = -huge, spendAt = nil, innervateUntil = 0,
    wrackRate = 1, wrackOn = false, wrackTime = 0, wrackOnAt = 0,
    cds = cds, dots = dots, buffs = buffs, channel = nil, ampUp = false,
    targetHpPct = 100, spells = SPELLS,                 -- spells: at the build's ranks (sim v238, engine/rotation.js)
    pre = runSetup(opt.pre, build, cfg),                -- the run's shared part (above): read only
  }
  -- Addon only: n ticks, one every `every` s from now, as one event that moves on by itself (pop): the same times and order
  -- numbers (seq), and so the same order, as n events pushed here, without n - 1 of the tables and with a smaller heap. The
  -- time of such an event has moved on when it is handled: use S.t, not ev.t. (In S: the fight function's local limit.)
  S.pushRow = function(ev, n)
    if n < 1 then return end
    push(ev)
    ev.n = n; HSEQ = HSEQ + n - 1
  end
  local inst, decideToken = 0, 0
  local bySpell = {}
  local res = { bySpell = bySpell, lifeTaps = 0, manaFromTaps = 0, manaFromSpirit = 0, fsrOutTime = 0, manaFromSac = 0, threat = 0,
    health = { min = stats.maxHealth, tap = 0, self = 0, healed = 0, leech = 0, sac = 0, blocked = 0, regen = 0, funnel = 0 }, minMana = stats.maxMana,
    total = 0, oom = 0, clipped = 0, idle = 0, pushbacks = 0, pushbackTime = 0, pushResisted = 0, petOomTime = 0, exDmg = 0 }
  local resHealth = res.health

  local function row(key)
    local r = bySpell[key]
    if not r then
      r = { casts = 0, landed = 0, misses = 0, crits = 0, hits = 0, ticks = 0, tickCrits = 0, dmg = 0, castTime = 0, glances = 0, threat = 0 }
      bySpell[key] = r
    end
    return r
  end
  -- Cheat mode: a ticked spell always hits / always crits. The dice are still thrown, so every other roll stays where it was.
  -- Keys: spell keys, 'pet:firebolt', 'pet:lashOfPain', 'pet:melee'.
  local CH = (cfg.options and cfg.options.cheat) or {}
  local CHH, CHC = type(CH.hit) == 'table' and CH.hit or {}, type(CH.crit) == 'table' and CH.crit or {}
  -- Wrack (patch of 2026-11-10): while you channel it, the DoTs in dotSpeedSpells tick dotSpeedPct faster on the boss without
  -- getting shorter. The sim's default model (wrackMode 'halfway'): each DoT keeps its normal ticks and gets one extra tick
  -- at every half-way point between two of its normal ticks that falls inside a Wrack channel; nothing is left over when
  -- it ends. (The sim's other models, internal options the website never sets, are not carried over.)
  -- WK.ord: the order the DoTs came into the dot list (the sim walks it in that order when Wrack starts or stops).
  local WK = { gain = 1 + ((SPELLS.wrack and SPELLS.wrack.dotSpeedPct) or 0) / 100, xs = {}, any = false, ord = 0 }
  if WK.gain > 1 and tbl.wrack and SPELLS.wrack.dotSpeedSpells then
    for _, k in ipairs(SPELLS.wrack.dotSpeedSpells) do WK.xs[k] = true; WK.any = true end
  end

  -- ---------- helpers exposed to rotation conditions ----------
  local function has(k) return tbl[k] ~= nil end
  local function ready(k) local c = cds[k]; return not c or c <= S.t + EPS end
  local function buff(n) local e = buffs[n]; return e ~= nil and e > S.t + EPS end
  local function dotLeft(k) local d = dots[k]; return (d and d.expires > S.t + EPS) and d.expires - S.t or 0 end
  -- Sim v268: x stats.speedMult, the world buff's 15% (1 without it), a factor of its own like Berserking's.
  local hasteBase = (1 + stats.hastePct / 100) * (stats.speedMult or 1)
  local BERSERK = racialCd and racialCd.hastePct                -- Berserking's haste %, nil for every race but the Troll
  local function hasteFactor()
    if not BERSERK then return hasteBase end
    return hasteBase * (buff('berserking') and 1 + BERSERK / 100 or 1)
  end
  local function castTime(k)
    local c = tbl[k].cast
    if k == 'soulFire' then
      if buff('decimation') then c = c * (1 - tv('decimation', 'sfCastRedPct') / 100) end
    elseif k == 'shadowBolt' or k == 'shadowBoltMax' then
      local e = buffs.shadowTrance
      if e ~= nil and e > S.t + EPS then c = 0 end
    end
    return c / (BERSERK and hasteFactor() or hasteBase)
  end
  local function gcd() return max(cb.minGcd, cb.gcd / (BERSERK and hasteFactor() or hasteBase)) end
  S.has, S.ready, S.buff, S.dotLeft, S.hasteFactor, S.castTime, S.gcd = has, ready, buff, dotLeft, hasteFactor, castTime, gcd
  S.table = tbl                                                -- sim v288: the build's own spells (a rule's cast time, Engine.lua ruleCast)

  -- Spirit regeneration per second outside the 5-second rule: WL.spiritRegen2s per 2 s (sim v250: 6.25 + Spirit / 8 a second
  -- above 50 Spirit, Spirit / 4 up to 50), accrued continuously.
  local FSR = (cb.fsrSeconds or 0) > 0 and cb.fsrSeconds or 0
  local SPI_REGEN = FSR ~= 0 and WL.spiritRegen2s(cb, stats.spi) / 2 or 0
  -- Sim v248: what came with "every talent simulated" in one table (the fight function's local limit): Soul Harvesting
  -- (DM.SH), the Imp's Fire Shield (DM.FS), curses / stuns / dazes (DM.CC_*), demon health and abilities (DM.ph, DM.P*).
  local DM = {}
  -- Sim v268 (a public combat-log study, Forever 2026-12-15): your demon casts and swings at your speed from your Berserking
  -- (10%) and the world buff (15%); since sim v302 your haste too: its cast takes all of it (your own
  -- haste factor), its swings the part that is attack speed (stats.attackHastePct: not the Spellstone's). A cast or the
  -- next swing is timed by the factor at the moment it is scheduled. In DM (the fight function's local limit).
  DM.PF0 = (1 + stats.attackHastePct / 100) * (stats.speedMult or 1); DM.PF1 = DM.PF0 * (BERSERK and 1 + BERSERK / 100 or 1)
  function DM.petSwingSpeed() if buff('berserking') then return DM.PF1 end return DM.PF0 end
  -- ---------- your distance to the boss (sim v249) ----------
  -- fight.distance (yards; every enemy of the fight stands there, your demon goes to the boss). A spell is cast only when its
  -- reach (spell table e.reach: range with Grim Reach / Destructive Reach, Hellfire's radius, Rain of Fire's range + radius) is
  -- at least that: DM.inRange in canCastNow, so the priority falls through to the next action as it does for movement. 0 = off.
  DM.DIST = WL.fightDistance(cfg)
  -- Life Tap's mana factor (sim v307: Improved Life Tap x the sets' tapAt, Demonheart Raiment 5); Bane of Havoc's by the enemy's level
  DM.TAP, DM.LEVEL_F = S.pre.tap, WL.levelCopyFactor(cfg)
  DM.inRange = function(k)
    if DM.DIST == 0 then return true end
    local e = tbl[k]
    if not e then return true end                          -- not a spell (pet swap, trinket action)
    return (e.reach ~= nil and e.reach or WL.reachOf(e.range, e.radius)) >= DM.DIST - EPS
  end
  -- ---------- Soul Harvesting (sim v248) ----------
  -- With the talent and fight.soulHarvestEvery = N s (0 = off), an add dies under your Drain Soul every N s (N, 2N, ...; no
  -- dice). When one is due you put Drain Soul on it at your next decision (decide -> DM.harvestCast): one global cooldown and
  -- Drain Soul's mana (a channel: it spends when it starts), no damage, no hit roll, no procs; not while moving. The add dies
  -- as that global cooldown ends (event 'soulHarvest') -> Soul Harvest for durSec (10 s; a new kill restarts the 10 s).
  -- While it is up: castRegenPct (50 / 100%) of your Spirit regeneration also runs inside the 5-second rule (adds to Violet
  -- Meditation, at most 100%), and all of your Spirit regeneration is raised by regenPct (50 / 100%). Only Spirit regeneration.
  -- No Spirit regeneration while you channel, so none then either.
  DM.SH = (tv('soulHarvesting') > 0 and (fight.soulHarvestEvery or 0) > 0 and tbl.drainSoul and SPI_REGEN > 0)
    and { every = tonumber(fight.soulHarvestEvery), cast = tv('soulHarvesting', 'castRegenPct'), mult = 1 + tv('soulHarvesting', 'regenPct') / 100,
          dur = tv('soulHarvesting', 'durSec'), next = tonumber(fight.soulHarvestEvery) } or nil
  if DM.SH then res.harvestCasts = 0; res.harvests = 0; res.manaFromHarvest = 0 end   -- Drain Soul casts on adds, kills, mana of the Soul Harvest part
  -- Spirit regeneration over [a, b] (all of it inside Soul Harvest), from = when the 5-second rule ends (or Innervate).
  DM.shRegen = function(a, b, from)
    local lo, to, bc, base, full = max(a, S.innervateUntil), min(b, from), S.mana, 0, 0
    if to > lo then                                        -- inside the rule: Violet Meditation + Soul Harvest
      local vm = S.castRegen and S.castRegen() or 0
      local cr = min(100, vm + DM.SH.cast)
      base = base + SPI_REGEN * vm / 100 * (to - lo); full = full + SPI_REGEN * DM.SH.mult * cr / 100 * (to - lo)
    end
    if b > from then base = base + SPI_REGEN * (b - from); full = full + SPI_REGEN * DM.SH.mult * (b - from); res.fsrOutTime = res.fsrOutTime + (b - from) end
    if not (full > 0) then return end
    S.mana = min(stats.maxMana, S.mana + full)
    local got = S.mana - bc
    res.manaFromSpirit = res.manaFromSpirit + got; res.manaFromHarvest = res.manaFromHarvest + got * (1 - base / full)   -- the Soul Harvest part
  end
  local function spiritRegen(a, b)
    if S.lastSpend == -huge then return end
    if S.channel then return end
    local from = max(a, S.lastSpend + FSR, S.innervateUntil)
    if DM.SH then local u = buffs.soulHarvest; if u ~= nil and u > a + EPS then DM.shRegen(a, b, from); return end end   -- sim v248: under Soul Harvest
    if S.castRegen and from > a then                     -- Violet Sorcerer's Vestments: a part of it also while casting
      local cr, to, lo = S.castRegen(), min(b, from), max(a, S.innervateUntil)
      if cr > 0 and to > lo then local bc = S.mana; S.mana = min(stats.maxMana, S.mana + SPI_REGEN * cr / 100 * (to - lo)); res.manaFromSpirit = res.manaFromSpirit + (S.mana - bc) end
    end
    if b <= from then return end
    local before = S.mana
    S.mana = min(stats.maxMana, S.mana + SPI_REGEN * (b - from))
    res.manaFromSpirit = res.manaFromSpirit + (S.mana - before); res.fsrOutTime = res.fsrOutTime + (b - from)
  end
  -- spiritRegen over [a, b], split where Soul Harvest ends (it only starts at an event, so never inside [a, b]) (sim v248).
  DM.spiritRegenS = function(a, b)
    local u = DM.SH and buffs.soulHarvest or nil
    if u ~= nil and u > a + EPS and u < b - EPS then spiritRegen(a, u); spiritRegen(u, b) else spiritRegen(a, b) end
  end
  -- Health settings and state in one table (the fight function's local limit; filled in under "health" below): HL.heal =
  -- the healing setting { amt, every } or nil, HL.tapHp = Life Tap's health cost, HL.leechF = the leech factor, HL.rgn =
  -- health regeneration ticks (WL.healthRegenTick) or nil, HL.n = regeneration ticks credited so far, HL.regenTo.
  local HL = { n = 0, next = huge }
  local function updateTime(t)
    local rem = dur - t
    S.t = t; S.remaining = rem > 0 and rem or 0
    S.targetHpPct = 100 * (1 - t / dur)
    if t >= HL.next then HL.regenTo(t) end                -- sim v238: health regeneration ticks (HL.next: just before the next one)
    if stats.mp5 ~= 0 then
      local m, mx = S.mana + stats.mp5 / 5 * (t - S.lastRegen), stats.maxMana
      S.mana = m < mx and m or mx
    end
    if SPI_REGEN > 0 then
      if S.spendAt ~= nil and S.spendAt <= t + EPS then
        local mid = min(t, max(S.lastRegen, S.spendAt))
        DM.spiritRegenS(S.lastRegen, mid); S.lastSpend = S.spendAt; S.spendAt = nil; DM.spiritRegenS(mid, t)   -- spiritRegenS: sim v248
      elseif S.lastSpend ~= -huge and not S.channel and (S.castRegen or t > S.lastSpend + FSR or (DM.SH and buffs.soulHarvest ~= nil and buffs.soulHarvest > S.lastRegen + EPS)) then
        DM.spiritRegenS(S.lastRegen, t)
      end
    end
    S.lastRegen = t
  end

  -- ---------- damage ----------
  -- Eureka! (Gnome): an 8 s buff (buffs.eureka = when it ends). +10% damage and -10% mana cost for every damaging spell
  -- that FINISHES while it is up: a cast-time spell when its cast completes (pushback can push it out), an instant when
  -- it is cast (a projectile keeps it after travel). A channel: its cost when it starts inside the buff, each tick that
  -- comes while the buff is up. DoTs never. The +10% multiplies with everything (sim v295, combat logs).
  local EUREKA = (racialCd and racialCd.dmgPct) and racialCd or nil   -- nil for every race but the Gnome
  local function eurekaAt(key, t)
    if not EUREKA or not buffs.eureka then return false end
    local k = SPELLS[key].kind
    if k == 'utility' or k == 'dot' then return false end
    local e = buffs.eureka
    return e ~= nil and e > t + EPS
  end
  local function eurekaTick(key, periodic)
    if periodic and SPELLS[key].kind == 'channel' and eurekaAt(key, S.t) then return 1 + EUREKA.dmgPct / 100 end
    return 1
  end
  -- When a cast of `key` started now would finish: a channel counts from its start (its cost is paid then).
  local function finishesAt(key) return S.t + (SPELLS[key].kind == 'channel' and 0 or castTime(key)) end
  -- Decimation (Shadow Bolt, Searing Pain) and Eureka! on a direct hit: Decimation adds to the spell's talent group (op0), Eureka!
  -- multiplies (sim v295). HL.decPct: Decimation's %, nil without it.
  HL.decPct = tv('decimation') ~= 0 and tv('decimation', 'dmgPct') or nil
  local function op0Now(key, eureka)
    local m = eureka and 1 + EUREKA.dmgPct / 100 or 1
    if HL.decPct and (key == 'shadowBolt' or key == 'shadowBoltMax' or key == 'searingPain') then
      local g = (tbl[key] and tbl[key].op0) or 0
      m = (1 + g + HL.decPct / 100) / (1 + g) * m
    end
    return m
  end
  local PI
  local manaBuffs = {}
  for i = 1, #S.pre.buffs do
    local b = S.pre.buffs[i]
    if not PI and b.spellDmgPct and b.spellDmgPct ~= 0 then PI = b end
    if b.tide or b.innervate then manaBuffs[#manaBuffs + 1] = { b = b, left = max(1, floor((b.count or 1) + 0.5)), upTo = 0 } end   -- count: several Druids
  end
  local coePct = SPELLS.curseOfElements.dmgTakenPct
  -- Addon only: the talents asked at every hit and tick, looked up once a fight (a pet swap changes no talent).
  HL.isbK, HL.snfK = 1 + tv('improvedShadowBolt', 'debuffPct') / 100, 1 + tv('shadowAndFlame', 'schoolPct') / 100
  HL.nfPct = tv('nightfall') ~= 0 and tv('nightfall', 'procPct') or nil
  local function liveMult(key, periodic)
    local s = SPELLS[key]
    local m = EUREKA and buffs.eureka and eurekaTick(key, periodic) or 1
    local now = S.t + EPS
    local e = buffs.coe
    if e ~= nil and e > now then m = m * (1 + coePct / 100) end
    if PI and buff('powerInfusion') then m = m * (1 + PI.spellDmgPct / 100) end
    if s.school == 'shadow' then
      e = buffs.isb
      if e ~= nil and e > now then m = m * HL.isbK end
      e = buffs.snfShadow
      if e ~= nil and e > now then m = m * HL.snfK end
    elseif s.school == 'fire' then
      e = buffs.snfFire
      if e ~= nil and e > now then m = m * HL.snfK end
    end
    if s.drain and tv('soulSiphon') ~= 0 then
      local n = 0
      for i = 1, #SIPHON_LIST do
        local e = SIPHON_LIST[i]
        if e == 'curseOfElements' then if buff('coe') then n = n + 1 end elseif dotLeft(e) > 0 then n = n + 1 end
      end
      m = m * (1 + min(n * tv('soulSiphon', 'perEffectPct'), tv('soulSiphon', 'maxPct')) / 100)
    end
    return m
  end
  local armorRed = WL.armorReduction(cfg)

  -- ---------- health ----------
  HL.heal = ((fight.healAmount or 0) > 0 and (fight.healEvery or 0) > 0) and { amt = fight.healAmount, every = fight.healEvery } or nil
  -- Sim v274: Life Tap costs (rank value + Spirit) health, the Spirit its mana uses (gear, buffs, trinket Spirit); set below
  -- once the trinkets are known (HL.tapHp()). Improved Life Tap raises only the mana. Before: a flat 424.
  HL.tapBase = SPELLS.lifeTap.healthCost or 0
  -- Sim v283 (lowCrit in engine/sim.js): crit while the boss is below a share of its health (Blackthorne Boots: 6% below 25%);
  -- extra targets follow the boss's health line. nil without such an item: nothing changes.
  if stats.lowCrit and stats.lowCrit[1] then
    HL.lowCrit = function()
      local c, l = 0, stats.lowCrit
      for i = 1, #l do if S.targetHpPct < l[i].belowPct then c = c + l[i].pct end end
      return c
    end
  end
  -- Sim v238 [A83]: a leech (Drain Life, Siphon Life, Death Coil, Touch of the Grave) heals its damage x the factor the
  -- target sets (fight.leechFactor, default 1; a crit's heal follows the crit's damage).
  do
    local lf = fight.leechFactor
    if type(lf) == 'string' then lf = tonumber(lf) end
    HL.leechF = (type(lf) == 'number' and lf == lf and lf ~= huge and lf ~= -huge and lf >= 0) and lf or WL.DEFAULT_CONFIG.fight.leechFactor
  end
  -- Sim v238 [A83]: health regeneration ticks - a tick at every multiple of HL.rgn.tick from the pull, credited when time
  -- reaches it (updateTime); health only changes at events, so ticks between two events add up (capped at the maximum).
  HL.rgn = WL.healthRegenTick(cfg, raceKey, stats, build)   -- sim v248: + Demon Armor
  if HL.rgn then HL.next = 0 end
  local function gainHealth(amt, src)
    local before = S.health
    S.health = min(stats.maxHealth, S.health + amt)
    resHealth[src] = resHealth[src] + (S.health - before)
  end
  HL.regenTo = function(t)
    local n = floor((min(t, dur) + EPS) / HL.rgn.tick) - HL.n
    if n > 0 then HL.n = HL.n + n; gainHealth(n * HL.rgn.amt, 'regen') end
    HL.next = (HL.n + 1) * HL.rgn.tick - 1e-6
  end
  local function loseHealth(amt, src)
    if DM.SHIELD and src == 'self' then amt = DM.shieldAbsorb(amt) end   -- sim v248: the Voidwalker's Sacrifice shield
    S.health = S.health - amt
    resHealth[src] = resHealth[src] + amt
    if S.health < resHealth.min then resHealth.min = S.health end
  end
  local function canTap() return S.health > HL.tapHp() end
  local function selfTakenMult() return (1 - tv('moltenSkin', 'dmgTakenPct') / 100) * (stats.petActive and 1 - tv('soulLink', 'toPetPct') / 100 or 1) end
  local spNow                                            -- defined below
  local function selfTick(key)
    local s = SPELLS[key]
    return s.selfDamage and round((s.tickBase + s.tickCoef * spNow(tbl[key])) * selfTakenMult()) or 0
  end
  local function healsDue(untilT)
    local H, R = HL.heal, HL.rgn
    return (H and H.amt * (floor((untilT + EPS) / H.every) - floor((S.t + EPS) / H.every)) or 0) +
      (R and R.amt * (floor((min(untilT, dur) + EPS) / R.tick) - HL.n) or 0)   -- sim v238: and the regeneration ticks due
  end
  local function healthOk(k)
    local s = SPELLS[k]
    return not s or not s.selfDamage or S.health + healsDue(S.t + s.duration) > selfTick(k) * tbl[k].ticks
  end
  -- ---------- threat ----------
  local THREAT_ALL
  do
    local m, best, groups = 1, {}, {}
    for i = 1, #S.pre.buffs do
      local b = S.pre.buffs[i]
      if b.threatPct and b.threatPct ~= 0 then
        if b.group then
          if best[b.group] == nil then groups[#groups + 1] = b.group end
          best[b.group] = max(best[b.group] or 0, b.threatPct)
        else m = m * (1 - b.threatPct / 100) end
      end
    end
    for i = 1, #groups do m = m * (1 - best[groups[i]] / 100) end
    THREAT_ALL = (1 - tv('suppression', 'threatPct') / 100) * m
  end
  local THREAT = {}                                            -- per spell, worked out at its first hit of the fight
  local function threatMult(bk)
    local s = SPELLS[bk]
    local m = THREAT_ALL * ((s and s.threatMult) or 1)
    if bk == 'searingPain' then m = m * (1 - tv('demonicBrand', 'threatRedPct') / 100) end
    THREAT[bk] = m
    return m
  end
  local function manaBuffCheck()
    if #manaBuffs == 0 or S.mana >= 0.5 * stats.maxMana then return end
    for i = 1, #manaBuffs do
      local mb = manaBuffs[i]
      if not (mb.left <= 0 or S.t < mb.upTo - EPS) then             -- the next one when the last one is over
        mb.left = mb.left - 1
        mb.upTo = S.t + (mb.b.innervate and mb.b.innervate.duration or mb.b.tide.ticks * mb.b.tide.every)
        if mb.b.tide then
          for j = 0, mb.b.tide.ticks - 1 do push({ seq = 0, t = S.t + j * mb.b.tide.every, o = 0, type = 'mana', amount = mb.b.tide.amount }) end
        end
        if mb.b.innervate then
          -- per 2 s: mult x Spirit regeneration, and mult x your MP5 less the MP5 that runs anyway as periodic energize
          -- ticks (stats.mp5Tick: Blessing of Wisdom, Mana Spring; sim v209)
          local mp5Scaled = max(0, (stats.mp5 or 0) - (stats.mp5Tick or 0))
          local perTick = WL.spiritRegen2s(cb, stats.spi) * mb.b.innervate.mult + mp5Scaled * 2 / 5 * (mb.b.innervate.mult - 1)
          for j = 1, floor(mb.b.innervate.duration / 2) do push({ seq = 0, t = S.t + j * 2, o = 0, type = 'mana', amount = perTick }) end
          S.innervateUntil = S.t + mb.b.innervate.duration
        end
      end
    end
  end
  -- Consumables used during the fight.
  local spPot
  local manaItems, explosives = {}, {}
  for i = 1, #S.pre.cons do
    local c = S.pre.cons[i]
    if not spPot and c.spPotion and WL.consumableHolds(cfg, c) then spPot = c end   -- Elemental Purging only vs Elementals (sim v203)
    if c.manaRestore then manaItems[#manaItems + 1] = c end
    -- sim v249: only explosives that reach the boss at your distance: the Sapper within its radius around you, Dense Dynamite /
    -- Thorium Grenade within their range to the aimed spot + radius
    if c.explosive and WL.inReach(cfg, WL.reachOf(c.explosive.range or 0, c.explosive.radius or 0)) then explosives[#explosives + 1] = c end
  end
  local function potSp() return (spPot and buff('spPotion')) and spPot.spPotion.sp or 0 end

  -- When the short cooldowns are popped for the first time (options.activesPolicy): 'pull', 'doom', 'execute', 'custom'.
  local ACT_POL = (cfg.options and cfg.options.activesPolicy) or 'pull'
  local actOpen, doomSeen = ACT_POL == 'pull', false
  local ACT_DOOM = nil
  local ACT_TL = nil
  local ROT, TL                                           -- set below
  if ACT_POL == 'custom' then
    ACT_TL = {}
    local tlSrc = WL.activesTimelineOf(cfg)
    for k, list in pairs(tlSrc) do
      local t = {}
      for i = 1, #list do t[i] = list[i] == 'exec' and WL.cdTime(list[i], cfg, dur) or list[i] end
      ACT_TL[k] = { t = t, i = 1 }
    end
  end
  local RSLOT = (cfg.options and cfg.options.activesRacialSplit) and ('racial_' .. raceKey) or 'racial'
  local gateKey = nil
  local popFill = nil                                     -- the cast about to start is a filler (decide sets it); nil: not known (sim v212)
  local function castsDoom()
    if ACT_DOOM == nil then
      ACT_DOOM = indexOf(ROT, 'bane') ~= nil
      if not ACT_DOOM and build.timeline then
        for i = 1, #build.timeline do if build.timeline[i].k == 'baneOfDoom' then ACT_DOOM = true end end
      end
    end
    return ACT_DOOM
  end
  local function doomDue()
    castsDoom()
    local d = dots.baneOfDoom
    if d then doomSeen = true end
    if not d or d.expires <= S.t + EPS then return doomSeen or not ACT_DOOM or dotLeft('baneOfAgony') > 0 end
    local toBoom = d.expires - S.t
    if toBoom > S.remaining then return true end
    if not gateKey then return false end
    local sp = SPELLS[gateKey]
    local len = sp.kind == 'channel' and sp.duration or max(castTime(gateKey), gcd())
    return toBoom <= len + EPS
  end
  local function slotDue(x)
    if x == 'doom' then return doomDue() end
    return S.t >= x - EPS
  end
  local function slotGate(k)
    local sl = ACT_TL and ACT_TL[k]
    if not sl or sl.i > #sl.t then return 2 end
    return slotDue(sl.t[sl.i]) and 1 or 0
  end
  local function slotUsed(k)
    local sl = ACT_TL and ACT_TL[k]
    if sl and sl.i <= #sl.t and slotDue(sl.t[sl.i]) then sl.i = sl.i + 1 end
  end
  -- count = how many Priests give you their Power Infusion; each has its own cooldown, and the next one comes when the
  -- last one has run out (it does not stack with itself).
  local piCd = {}
  local function usePowerInfusion()
    if not PI or buff('powerInfusion') then return false end
    local n, i = max(1, floor((PI.count or 1) + 0.5)), nil
    for q = 1, n do if (piCd[q] or 0) <= S.t + EPS then i = q; break end end
    if not i then return false end
    piCd[i] = S.t + PI.cd
    local lo = n > #piCd and 0 or huge
    for q = 1, #piCd do if piCd[q] < lo then lo = piCd[q] end end
    cds.powerInfusion = lo; buffs.powerInfusion = S.t + PI.duration
    return true
  end
  local function useSpPotion()
    if not spPot or not ready('cd:' .. spPot.cdGroup) then return false end
    cds['cd:' .. spPot.cdGroup] = S.t + spPot.cd; buffs.spPotion = S.t + spPot.spPotion.duration
    return true
  end
  local function eurekaPopOk(key)
    local s = SPELLS[key]
    local len = s.kind == 'channel' and s.duration or castTime(key)
    return (s.kind == 'direct' or s.kind == 'channel') and len >= 1.4
  end
  local function useRacials(key)
    local cd = racialCd
    if not cd or not ready('racial') then return false end
    if cd == EUREKA and key and not eurekaPopOk(key) then return false end
    cds.racial = S.t + cd.cd
    if cd.spPct then buffs.bloodFury = S.t + cd.duration end
    if cd.hastePct then buffs.berserking = S.t + cd.duration end
    if cd == EUREKA then buffs.eureka = S.t + cd.duration end   -- 8 s
    return true
  end
  -- Trinkets and weapon enchants (WL.TRINKET_FX / WL.ENCHANT_FX): TR holds their functions (filled in after deal below).
  local TRK, EPR, IFX = S.pre.trk, S.pre.epr, S.pre.ifx     -- IFX: other gear with an effect (sim v202: Blade of Eternal Darkness)
  local NTRK, TRX, TR = #TRK, #TRK > 0 or #EPR > 0, {}
  HL.tapHp = function() return HL.tapBase + stats.spi + (TRX and TR.spi() or 0) end   -- sim v274 (tapHp in engine/sim.js)
  TR.apl = false   -- "Activate trinket" in the priority: it uses the on-use trinkets, not options.trinketUse (set once ROT is built)
  -- May a cooldown be used right before this cast (u = its { cd, duration }, trinkets: fx.use)? By the policy (activesOpen),
  -- or, waiting for the Doom explosion, when the wait costs it too much (waitLoses, sim v234).
  local activesOk
  do
    local function activesOpen(key)
      if actOpen then return true end
      if ACT_POL == 'execute' then actOpen = S.targetHpPct < executePct; return actOpen end
      castsDoom()
      local d = dots.baneOfDoom
      if d then doomSeen = true end
      if not d or d.expires <= S.t + EPS then               -- no Doom: after the opener (popFill, sim v212)
        if doomSeen then actOpen = true elseif ACT_DOOM then actOpen = dotLeft('baneOfAgony') > 0 else actOpen = popFill ~= false end
        return actOpen
      end
      local toBoom, sp = d.expires - S.t, SPELLS[key]
      local len = sp.kind == 'channel' and sp.duration or max(castTime(key), gcd())
      actOpen = toBoom > S.remaining or toBoom <= len + EPS
      return actOpen
    end
    local function fillCast(key)                            -- a cast of the fight timeline (decide did not set popFill): a filler of the priority?
      if popFill ~= nil or not TR.acts.hasFill then return true end
      for i = 1, #ROT do
        local a = TR.acts[i]
        if a and (a.filler or a.preFiller) and a.pick(S) == key then return true end
      end
      return false
    end
    local function upTime(t, cd, w, E)                      -- seconds of use from t to E, used whenever ready
      local s = 0
      while t < E do s = s + min(w, E - t); t = t + cd end
      return s
    end
    -- Sim v234: wait for the Doom explosion unless waiting costs that cooldown more than a quarter of a use before the
    -- expected end of the fight (fight.duration, not this fight's own length; no duration: one use counts as 1 s). Then its
    -- first use is right before the first filler cast, the opening DoTs up. Builds without Doom, 'pull', 'execute' and
    -- placed uses of a custom timeline are not touched.
    local function waitLoses(key, u)
      if not ACT_DOOM or popFill == false then return false end   -- nil: no filler in the list, or a forced cast (checked in fillCast)
      local cd, w, E = u.cd, u.duration, cfg.fight.duration
      if not cd or cd <= 0 then return false end
      if not w or w == 0 then w = 1 end
      local d = dots.baneOfDoom
      return upTime(S.t, cd, w, E) - upTime((d and d.expires > S.t) and d.expires or S.t + SPELLS.baneOfDoom.duration, cd, w, E) > w / 4 + EPS and fillCast(key)
    end
    activesOk = function(key, u) return activesOpen(key) or waitLoses(key, u) end
  end
  -- Racial cooldown, Spellblasting potion and Power Infusion, right before a damaging cast.
  -- Sim v212: under 'doom' (and a custom timeline's unplaced rows) a build that never casts Bane of Doom pops them right
  -- before its first filler cast (popFill); Blood Fury and Power Infusion also wait for an Amplify Curse Bane of Agony
  -- until it has options.activesAmpLeft s or less left (ampHold). Berserking stays on the pull.
  -- Sim v234: Eureka! under 'doom' / 'custom' always goes right before a filler, not at the Doom explosion.
  local popActives
  do
    local potUse, NONE = spPot and { cd = spPot.cd, duration = spPot.spPotion.duration }, {}
    local ACT_AMP = (cfg.options and cfg.options.activesAmpLeft ~= nil) and (tonumber(cfg.options.activesAmpLeft) or 0) or 17
    local function ampHold()                              -- hold Blood Fury / Power Infusion for the Amplify Curse Bane?
      if not (ACT_AMP > 0) or ACT_DOOM ~= false or (ACT_POL ~= 'doom' and ACT_POL ~= 'custom') or tv('amplifyCurse') == 0 or not tbl.baneOfAgony then return false end
      if S.ampUp then return true end                     -- taken, its Bane of Agony has not landed yet
      local d = dots.baneOfAgony
      if d and d.expires > S.t + EPS and d.snap and (d.snap.castMult or 1) > 1 then return d.expires - S.t > ACT_AMP + EPS end
      return ready('amplifyCurse') and slotGate('amplifyCurse') ~= 0 and S.remaining > SPELLS.baneOfAgony.duration   -- the next Bane of Agony takes it
    end
    local function racialOk(key)                          -- the racial by the automatic rule
      local cd = racialCd
      if cd and cd == EUREKA and (ACT_POL == 'doom' or ACT_POL == 'custom') then return popFill ~= false end   -- Eureka!: before a filler
      if activesOk(key, cd or NONE) then return not (cd and cd.spPct and ampHold()) end   -- Blood Fury: also the Amplify Curse Bane
      return (cd and cd.hastePct and ACT_DOOM == false) and true or false     -- Berserking: still on the pull
    end
    popActives = function(key)
      if NTRK > 0 then gateKey = key; TR.useTrinkets(key); gateKey = nil end   -- each trinket follows its own use setting
      if not ACT_TL then
        if racialOk(key) then useRacials(key) end
        if spPot and activesOk(key, potUse) then useSpPotion() end
        if PI and activesOk(key, PI) and not ampHold() then usePowerInfusion() end
        return
      end
      gateKey = key
      local g = slotGate(RSLOT)
      if g == 1 or (g == 2 and (ACT_TL[RSLOT] or racialOk(key))) then if useRacials(key) then slotUsed(RSLOT) end end
      if spPot then
        g = slotGate(spPot.key)
        if g == 1 or (g == 2 and (ACT_TL[spPot.key] or activesOk(key, potUse))) then if useSpPotion() then slotUsed(spPot.key) end end
      end
      g = slotGate('pi')
      if g == 1 or (g == 2 and (ACT_TL.pi or (activesOk(key, PI or NONE) and not ampHold()))) then if usePowerInfusion() then slotUsed('pi') end end
      gateKey = nil
    end
    -- Sim v237 (the sim's popForBoom): under 'doom' the explosion can fall inside the GCD of a Life Tap or a curse, where
    -- nothing is popped (only before damaging casts), and the first use came after it. Then the cooldowns go right before
    -- that Life Tap / curse. popFill false: not a filler (Eureka! waits for one).
    TR.popForBoom = function(key)
      if ACT_POL ~= 'doom' or ACT_TL or actOpen then return end
      local d = dots.baneOfDoom
      if not d or d.expires <= S.t + EPS then return end
      local toBoom = d.expires - S.t
      if toBoom > S.remaining or toBoom > gcd() + EPS then return end
      popFill = false; popActives(key); popFill = nil
    end
  end
  -- Mana potion / rune: when at least their amount of mana is missing.
  local function useManaItems()
    for i = 1, #manaItems do
      local c = manaItems[i]
      local amt = c.manaRestore.amount or stats.maxMana * c.manaRestore.pct / 100
      local miss = stats.maxMana - S.mana
      local slot = c.key
      local g = slotGate(slot)
      local skip = g == 0 or not ready('cd:' .. c.cdGroup)
      if not skip then if g == 1 then skip = miss <= EPS else skip = miss < amt end end
      if not skip and c.healthCost then
        local hc = round(c.healthCost * selfTakenMult())
        if S.health <= hc then skip = true else loseHealth(hc, 'self'); DM.petLink(hc) end   -- sim v248: Soul Link's share to the demon
      end
      if not skip then
        if amt > miss then amt = miss end
        cds['cd:' .. c.cdGroup] = S.t + c.cd; S.mana = S.mana + amt
        res.manaFromConsumables = (res.manaFromConsumables or 0) + amt
        slotUsed(slot)
      end
    end
  end
  -- Your spell power right now for this spell: sheet + school + Spellblasting potion, x Blood Fury.
  local FURY = racialCd and racialCd.spPct                      -- Blood Fury's spell power %, nil for every race but the Orc
  spNow = function(e)
    local sp = e.sp + ((spPot and buff('spPotion')) and spPot.spPotion.sp or 0)
    if TRX then sp = sp + TR.sp(e) end                          -- + trinkets / weapon enchants
    if FURY and buff('bloodFury') then return sp * (1 + FURY / 100) end
    return sp
  end

  -- Resistance / Spell Pierce roll for one Warlock damage event. ti > 1 = an extra target with its own curse.
  -- sk: the spell, for its resist rule (WL.RESIST_RULES: binary / hit / tick; sim v205).
  local RULES = WL.RESIST_RULES
  local resCache, resCacheT = {}, {}                      -- [rule group][curse up?][school]; T: ticks
  local RGROUP = {}                                       -- spell -> its rule group ('s': ticks at a tenth, Rain of Fire, sim v207)
  for k, rl in pairs(RULES) do RGROUP[k] = rl.binary and ('b' .. (rl.noBonus and 'n' or '')) or ((rl.noBonus and 'n' or '') .. (rl.tickShare and 's' or '')) end   -- 'bn': Engulfing Shadows (sim v230)
  resCache[''] = { [true] = {}, [false] = {} }; resCacheT[''] = { [true] = {}, [false] = {} }
  for _, g in pairs(RGROUP) do resCache[g] = { [true] = {}, [false] = {} }; resCacheT[g] = { [true] = {}, [false] = {} } end
  local xDotLeft, xDebLeft                                -- defined below
  local function resProfile(school, ti, periodic, sk)
    local g = sk and RGROUP[sk] or ''
    local coe
    if (ti or 0) > 1 then coe = xDebLeft(ti, 'coe') > 0
    else
      local e = buffs.coe
      coe = e ~= nil and e > S.t + EPS
    end
    local tp = NTRK > 0 and TR.pierce() or 0                   -- Eye of Moam: -100 resistances while up
    if tp ~= 0 then
      local k = school .. (coe and '1' or '0') .. 'p' .. tp .. (periodic and 't' or '') .. g
      local pr = resCache[k]
      if not pr then pr = WL.spellResist(cfg, stats.pierce, school, coe, stats.spellPen + tp, sk, periodic); resCache[k] = pr end
      return pr
    end
    local c = (periodic and resCacheT or resCache)[g][coe]
    local pr = c[school]
    if not pr then pr = WL.spellResist(cfg, stats.pierce, school, coe, stats.spellPen, sk, periodic); c[school] = pr end
    return pr
  end
  -- Sim v268 (a public combat-log study, Forever 2026-12-15): a binary spell (WL.RESIST_RULES binary) hits 1/6% more per
  -- point of Spell Pierce beyond the target's resistance (its R below 0, the same R its resist rolls use: target ti's own
  -- Curse of the Elements, Eye of Moam), up to combat.maxHitPct. Other spells, item procs and demons: none. No Spell Pierce:
  -- R never goes below 0, nothing to do. In DM (the fight function's local limit).
  function DM.binHit(k, ti, h)
    if not (stats.pierce > 0) then return h end
    local rl = RULES[k]; if not rl or not rl.binary or not SPELLS[k] then return h end
    local ex = WL.binaryPierceHit(resProfile(SPELLS[k].school, ti or 0, false, k).R)
    if ex > 0 then return min(cb.maxHitPct, h + ex) end
    return h
  end
  -- A binary spell that hit: fully resisted while the target has resistance left (sim v205).
  local function binResisted(key, ti)
    local rl = RULES[key]
    if not rl or not rl.binary or CHH[key] then return false end
    local pr = resProfile(SPELLS[key].school, ti, false, key)
    return pr.landP < 1 and Rvuln() >= pr.landP
  end
  local function vulnMult(school, ti, periodic, sk)            -- periodic: a DoT / channel tick; sk: the spell (its resist rule)
    local pr = resProfile(school, ti, periodic, sk)
    local m, dist = pr.flat, pr.dist
    local n = #dist
    if n > 1 or dist[1].pct ~= 0 then                          -- one step left: all 75% when the share is 90%+ (the cap)
      local x, acc = Rvuln(), 0
      for i = 1, n do
        acc = acc + dist[i].p
        if x < acc or i == n then m = m * (1 + dist[i].pct / 100); break end
      end
    end
    return m
  end

  local HAV = ((fight.targets and fight.targets ~= 0) and fight.targets or 1) >= 2 and tv('baneOfHavoc') > 0 and tbl.baneOfHavoc and SPELLS.baneOfHavoc.havocPct / 100 or 0
  local NT = max(1, min(3, (fight.targets and fight.targets ~= 0) and fight.targets or 1))
  local HAV_T = HAV ~= 0 and 2 or 0
  ROT = S.pre.rot
  local ACTS = S.pre.acts                                 -- the action of each entry: built-in, or one of the build's rules
  TR.acts = ACTS                                         -- for fillCast (above)
  TR.apl = WL.indexOf(ROT, 'activateTrinket') ~= nil
  -- Fight timeline: an optional list of spells at fixed start times on top of the priority.
  if build.timeline and #build.timeline > 0 then
    local list = {}
    for i = 1, #build.timeline do list[i] = build.timeline[i] end
    for i = 2, #list do                                  -- stable sort by time
      local x, j = list[i], i - 1
      while j >= 1 and list[j].t > x.t do list[j + 1] = list[j]; j = j - 1 end
      list[j + 1] = x
    end
    TL = { list = list, i = 1, turn = false, wake = nil, hold = 0 }
  end
  local xdots, xdeb = {}, {}
  for ti0 = 2, NT do xdots[ti0] = {}; xdeb[ti0] = {} end
  S.xdots, S.xdeb = xdots, xdeb
  S.multiTargets = NT; S.havocTarget = HAV_T; S.nextTarget = 0
  xDotLeft = function(ti, key)
    local d = xdots[ti] and xdots[ti][key]
    return (d and d.expires > S.t + EPS) and d.expires - S.t or 0
  end
  xDebLeft = function(ti, name)
    local e = xdeb[ti] and xdeb[ti][name]
    return (e and e > S.t + EPS) and e - S.t or 0
  end
  S.xDotLeft, S.xDebLeft = xDotLeft, xDebLeft

  -- ---------- curses, stuns and dazes (sim v248) ----------
  -- Curses: one curse of yours per target. Curse of the Elements and Curse of Exhaustion replace each other where they land
  -- (a missed curse leaves the old one); Banes are not curses. Another Warlock's Curse of the Elements (debuffs.coeOther)
  -- is not yours: your Curse of Exhaustion leaves it, and your own Curse of the Elements is never cast over it.
  do
  local COE_OTHER = (cfg.debuffs and cfg.debuffs.coeOther and cfg.debuffs.coeOther.on) and true or false
  S.ownCoe = function() return not COE_OTHER and buff('coe') end   -- your own Curse of the Elements on the boss (rotation)
  DM.curseOn = function(ti, key)                         -- a curse of yours landed on target ti (0 / 1 = the boss): take your other curse off
    local other = key == 'curseOfElements' and 'curseOfExhaustion' or 'curseOfElements'
    local ob = other == 'curseOfElements' and 'coe' or 'coex'
    if ti > 1 then if xDebLeft(ti, ob) > 0 then xdeb[ti][ob] = S.t end; return end
    if (ob == 'coe' and S.ownCoe()) or (ob == 'coex' and buff('coex')) then buffs[ob] = S.t end
  end
  DM.coexLand = function(ti, key)                        -- Curse of Exhaustion landed: the 12 s slow (nothing in the sim depends on it)
    local s = SPELLS.curseOfExhaustion
    if S.ampUp then S.ampUp = false end                  -- an Amplify Curse a missed Bane of Agony left up goes to this curse
    DM.curseOn(ti, key)
    if ti > 1 then xdeb[ti].coex = S.t + s.duration else buffs.coex = S.t + s.duration end
  end
  -- Aftermath's daze (a landed Conflagrate: dazePct %, for dazeS s) and Pyroclasm's stun (a landed Soul Fire: stunPct %; each
  -- Rain of Fire / Hellfire tick that damages a target: the share of stunPct that makes stunPct over the spell's full duration,
  -- 1 - (1 - stunPct)^(1 / ticks)). Rolled on a dice stream of their own (Rcc), so no other roll moves. The boss is immune to
  -- stuns (counted); extra targets are stunned for 3 s. Nothing in the sim depends on a dazed or stunned target. res.cc counts them.
  DM.CC_DAZE, DM.CC_STUN = tv('aftermath', 'dazePct') or 0, tv('pyroclasm', 'stunPct') or 0
  if DM.CC_DAZE ~= 0 or DM.CC_STUN ~= 0 then DM.Rcc = makeRng(xorSeed(seed0, 0x2545F491)); res.cc = { dazes = 0, stuns = 0, stunImmune = 0 } end
  local CC_TICK = {}                                     -- per-tick stun chance of an area channel, by spell
  DM.ccStunTick = function(key)
    local c = CC_TICK[key]
    if c == nil then c = 100 * (1 - math.pow(1 - DM.CC_STUN / 100, 1 / tbl[key].ticks)); CC_TICK[key] = c end
    return c
  end
  DM.ccDaze = function(ti)
    if DM.Rcc() * 100 >= DM.CC_DAZE then return end
    local untilT = S.t + tv('aftermath', 'dazeS')
    res.cc.dazes = res.cc.dazes + 1
    if ti > 1 then xdeb[ti].daze = untilT else buffs.daze = untilT end
  end
  DM.ccStun = function(ti, pct)
    if DM.Rcc() * 100 >= pct then return end
    if not (ti > 1) then res.cc.stunImmune = res.cc.stunImmune + 1; return end   -- the boss: immune to stuns
    res.cc.stuns = res.cc.stuns + 1; xdeb[ti].stun = S.t + tv('pyroclasm', 'stunS')
  end
  end

  local function deal(key, amount, crit, isTick, target)
    local r = bySpell[key] or row(key)
    if DM.GRD and DM.GRD[key] and DM.DRG.ownDamage == false then return end   -- sim v267: the BiS page's tools count the dragonling without its own hits (its stacks still count) [A147]
    r.dmg = r.dmg + amount; res.total = res.total + amount
    if isTick then
      r.ticks = r.ticks + 1
      if crit then r.tickCrits = r.tickCrits + 1 end
    else
      r.hits = r.hits + 1
      if crit then r.crits = r.crits + 1 end
    end
    local copied = 0
    local pet = ISPET[key]
    if pet == nil then pet = sub(key, 1, 4) == 'pet:'; ISPET[key] = pet end
    local grd = DM.GRD and DM.GRD[key]                     -- sim v250: the Arcanite Dragonling's damage (a guardian)
    if HAV ~= 0 and not pet and not grd and target ~= HAV_T and buff('havoc') then
      local h = row('baneOfHavoc')
      copied = amount * HAV * DM.LEVEL_F; h.dmg = h.dmg + copied; h.hits = h.hits + 1; res.total = res.total + copied
    end
    if S.targetHpPct < executePct then res.exDmg = res.exDmg + (amount + copied) end
    if TR.onDamage and not pet and not grd and sub(key, 1, 8) ~= 'trinket:' then TR.onDamage() end
    if grd then return end                                 -- its own threat, not yours; no leech
    if not pet then
      local bk = BASEK[key]
      if not bk then
        bk = (sub(key, 1, 1) == 'x' and sub(key, 3, 3) == ':') and sub(key, 4) or key
        BASEK[key] = bk
      end
      local th = (amount + copied) * (THREAT[bk] or threatMult(bk))
      r.threat = r.threat + th; res.threat = res.threat + th
      -- sim v247 (patch 2026-12-08): Touch of the Grave heals its hit x healMult (1.25) x the leech factor
      local lz = bk == 'touchOfTheGrave' and ((racialProc and racialProc.healMult) or 1) or ((SPELLS[bk] and SPELLS[bk].leech) or 0)
      if lz ~= 0 then gainHealth(amount * lz * HL.leechF, 'leech') end   -- sim v238: x the target's leech factor (Touch of the Grave too)
      if DM.PEN > 0 then DM.energies(amount) end                      -- sim v248: Demonic Energies heals the demon
    else DM.ph.threat = DM.ph.threat + amount end                   -- sim v248: the demon's own threat
  end

  -- ---------- trinkets and weapon enchants ----------
  -- Use effects follow options.trinketUse[slot]: 'cds' (default) with your other cooldowns, 'ready' whenever ready,
  -- 'execute' once the boss is below the execute line, 'never'. Mana trinkets: when their amount is missing. Off the global
  -- cooldown; a trinket's own hit has no spell power, rolls your spell hit and crit (x1.5) and takes Curse of the Elements.
  do
  local TRU = (cfg.options and cfg.options.trinketUse) or {}
  local trs, eps = {}, {}
  for i = 1, NTRK do trs[TRK[i].slot] = { upTo = -1, n = 0, pending = 0, procUntil = -1, icdUntil = -1, intUntil = -1 } end
  -- x.pslot (runSetup): the slot whose proc state holds this proc's buff
  local TRD = {}                                                -- procs on any damage of yours (Bolt's Charged Eyeball)
  for i = 1, NTRK do local p = TRK[i].fx.proc; if p and p.onDamage then TRD[#TRD + 1] = TRK[i] end end
  local REV
  for i = 1, #EPR do eps[EPR[i].id] = { upTo = -1, cdUntil = -1 }; if not REV and EPR[i].fx.proc.kind == 'crit' then REV = EPR[i] end end
  TR.REV = REV
  local function epUp(x) return eps[x.id].upTo > S.t + EPS end
  local function trUp(x) return trs[x.slot].upTo > S.t + EPS end
  -- The fight's boss type / zone multiply an effect (WL.fxMult); the kinds hit, stats, costRed, dmgOver; the Intellect a
  -- trinket adds or takes (crit); procs that deal damage.
  -- Addon only: the worn effects by what they can change, in the order worn - what is asked at every hit only looks at those.
  local LHIT, LINT, LSP, LCRIT, LPET, LSPI, LPIERCE, ESP, ESPI = {}, {}, {}, {}, {}, {}, {}, {}, {}
  for i = 1, NTRK do
    local x = TRK[i]
    local u, p = x.fx.use, x.fx.proc
    local uk, pk = u and u.kind, p and p.kind
    if uk == 'hit' then LHIT[#LHIT + 1] = x end
    if uk == 'stats' or (u and u.int) then LINT[#LINT + 1] = x end
    if uk == 'sp' or uk == 'spDecay' or uk == 'spStack' or pk == 'sp' then LSP[#LSP + 1] = x end
    if uk == 'crit' then LCRIT[#LCRIT + 1] = x end
    if uk == 'petDmg' then LPET[#LPET + 1] = x end
    if uk == 'spi' or uk == 'stats' or pk == 'spi' then LSPI[#LSPI + 1] = x end
    if u and u.pierce then LPIERCE[#LPIERCE + 1] = x end
  end
  for i = 1, #EPR do
    local k = EPR[i].fx.proc.kind
    if k == 'sp' then ESP[#ESP + 1] = EPR[i] elseif k == 'spiPct' then ESPI[#ESPI + 1] = EPR[i] end
  end
  local KM = 0                                                  -- Kings on a trinket's attributes
  for i = 1, #S.pre.buffs do KM = KM + (S.pre.buffs[i].statPct or 0) end
  KM = 1 + KM / 100
  local COE_SCHOOLS = { shadow = true, fire = true, arcane = true, frost = true, shadowflame = true }   -- the schools Curse of the Elements raises
  local function trMult(o) return WL.fxMult(cfg, o) end
  TR.hitPct = function()                                        -- temporary spell hit now (your demon's melee gets 8/17 of it, sim v294)
    local h = 0
    for i = 1, #LHIT do local x = LHIT[i]; local u = x.fx.use; if u and u.kind == 'hit' and trUp(x) then h = h + u.pct end end
    return h
  end
  local function hitNow()
    if #LHIT == 0 then return stats.hitPct end
    local h = TR.hitPct()
    if h ~= 0 then return min(cb.maxHitPct, stats.hitPctUncapped + h) end
    return stats.hitPct
  end
  TR.hitNow = hitNow
  local function trIntNow()                                     -- Intellect from trinkets now: Golden Banana +, Mindtap -
    local n = 0
    for i = 1, #LINT do
      local x = LINT[i]
      local u = x.fx.use
      if u then
        if u.kind == 'stats' and trUp(x) then n = n + u.stat * trMult(u) end
        if u.int and trs[x.slot].intUntil > S.t + EPS then n = n - u.int end
      end
    end
    return n * KM
  end
  TR.costRed = function()                                       -- Burst of Knowledge
    local c = 0
    for i = 1, NTRK do local x = TRK[i]; local u = x.fx.use; if u and u.kind == 'costRed' and trUp(x) then c = c + u.amount end end
    return c
  end
  local function trAmt(u) return u.amount * trMult(u) end      -- a mana trinket's amount (Second Wind: doubled in Mountainous areas)
  TR.sp = function(e)
    local v = 0
    for i = 1, #LSP do
      local x = LSP[i]
      local u, p = x.fx.use, x.fx.proc
      if p and p.kind == 'sp' and trs[x.slot].procUntil > S.t + EPS then v = v + p.sp * trMult(p) end   -- Draconic Infused Emblem
      if u and trUp(x) then
        if u.kind == 'sp' and (not u.school or (e and e.school == u.school)) then v = v + u.sp * trMult(u)
        elseif u.kind == 'spDecay' then v = v + max(0, u.sp - u.per * trs[x.slot].n)
        elseif u.kind == 'spStack' then v = v + u.per * min(u.max, trs[x.slot].n) end
      end
    end
    for i = 1, #ESP do local x = ESP[i]; local p = x.fx.proc; if p.kind == 'sp' and epUp(x) then v = v + p.sp end end   -- Grand Sorcerer / Arcanist
    return v
  end
  TR.pierce = function()
    local p = 0
    for i = 1, #LPIERCE do local x = LPIERCE[i]; local u = x.fx.use; if u and u.pierce and trUp(x) then p = p + u.pierce end end
    return p
  end
  -- x the fight's boss type / zone (Blackhand's Breadth: doubled against Orcs and Ogres); target: a debuff on your target,
  -- not on extra targets (ti > 1) (sim v207)
  TR.crit = function(k, ti)
    local c, sp = #LINT > 0 and trIntNow() * cb.critPerInt or 0, k and SPELLS[k]
    for i = 1, #LCRIT do
      local x = LCRIT[i]
      local u = x.fx.use
      if u and u.kind == 'crit' and trUp(x) and (not u.tree or (sp and sp.tree == u.tree)) and not (u.target and (ti or 0) > 1) then c = c + u.pct * trMult(u) end
    end
    return c
  end
  -- The crit chance of an item's own hit (a trinket's, a weapon's proc): your spell crit now, with the temporary crit that
  -- counts for every spell (sim v294; before: the sheet's crit only).
  TR.itemCrit = function(ti) return stats.critPct + (TRX and TR.crit(nil, ti) or 0) + (HL.lowCrit and HL.lowCrit() or 0) end
  TR.pet = function()
    local m = 1
    for i = 1, #LPET do local x = LPET[i]; local u = x.fx.use; if u and u.kind == 'petDmg' and trUp(x) then m = m * (1 + u.pct / 100) end end
    return m
  end
  TR.spi = function()
    local v = 0
    for i = 1, #LSPI do
      local x = LSPI[i]
      local u, p = x.fx.use, x.fx.proc
      if u and u.kind == 'spi' and trUp(x) then v = v + u.spi * KM end   -- x Blessing of Kings (sim v294), as the attributes of 'stats'
      if u and u.kind == 'stats' and trUp(x) then v = v + u.stat * trMult(u) * KM end
      if p and p.kind == 'spi' and trs[x.slot].procUntil > S.t + EPS then v = v + p.spi * KM end
    end
    for i = 1, #ESPI do local x = ESPI[i]; local p = x.fx.proc; if p.kind == 'spiPct' and epUp(x) then v = v + stats.spi * p.pct / 100 end end   -- Insight
    return v
  end
  local function trHit(x, u, ti)                                -- a trinket's own hit (ti > 1: on that extra target, sim v209)
    local key = 'trinket:' .. x.id
    local r = row(key)
    if Rhit() * 100 >= hitNow() then r.misses = r.misses + 1; return end
    r.landed = r.landed + 1
    local amt = (u.min + (u.max - u.min) * Rproc()) * trMult(u)  -- x boss type / zone
    local sc = u.school
    if type(sc) == 'table' then sc = WL.pickSchool(sc, Rproc()) end   -- sim v251: Prism of Duality - Nature or Arcane at random
    local xt = (ti or 0) > 1
    local coe
    if xt then coe = xDebLeft(ti, 'coe') > 0 else coe = buff('coe') end
    if coe and COE_SCHOOLS[sc or 'fire'] then amt = amt * (1 + coePct / 100) end   -- not on Holy / Nature
    if u.sacBonus then amt = amt * (1 + stats.sacPct / 100) end   -- sim v303: Left Tusk of Umbrinoth - Shadow and Fire at once, Demonic Sacrifice counts once
    if sc == 'physical' then amt = amt * (1 - armorRed) end   -- Everlook Pathcarver: the boss's armor after debuffs
    local crit = Rcrit() * 100 < TR.itemCrit(ti)
    if crit then amt = amt * cb.critMultiplier end
    deal(key, amt, crit, false, xt and ti or nil)
    if u.rollsRev and TR.revRoll then TR.revRoll(crit) end    -- sim v292: an item's hit of about your level rolls Revelation too
  end
  -- Sim v294: an area effect (aoe: the mortars, Shard of the Fallen Star ...) hits every enemy of the fight, each with its own rolls.
  local function trHitAll(x, u) trHit(x, u); if u.aoe then for ti = 2, NT do trHit(x, u, ti) end end end
  -- A proc's chance in % on a landing of spell key (sim v209, WL.procChancePct): chancePct, or ppm on the cast time of the
  -- cast that launched it (TR.landCT); nil: no chance
  local function procChancePct(p, key) return WL.procChancePct(p, key and SPELLS[key] or nil, TR.landCT) end
  -- Other gear with an effect (sim v202, Blade of Eternal Darkness): 'ppmCast' rolls on each landed spell you cast at an
  -- enemy (curses, DoT / channel casts included, once per target; never ticks), at procsPerMin x max(minCast, the cast
  -- time of the cast that launched it) / 60. TR.landCT: that cast time, set right before each landing (the sim's landCT).
  local ifs = {}
  for i = 1, #IFX do ifs[IFX[i].id] = { icdUntil = -1 } end
  TR.landCT = 0
  -- Does it proc: chancePct (sim v294, Searing Dagger: always, no roll), else procsPerMin on the cast time.
  TR.itemRoll = function(p, castT, aoe)
    if p.chancePct then return p.chancePct >= 100 or Rproc() * 100 < p.chancePct end
    return Rproc() < p.procsPerMin * (aoe and WL.AREA_CAST_S or max(p.minCast, castT or 0)) / 60
  end
  -- A leech (p.ticks, sim v294: Spire of Hakkar, Farraki Kris): how many ticks this proc adds - those before the end of the
  -- fight, less the ones a leech still running on that target had left (a new one restarts it).
  TR.leechTicks = function(p, st, ti)
    local k, fit = 'l' .. (ti or 0), floor((dur - S.t) / p.every + 1e-6)
    local left = st[k] and st[k] > S.t and -floor(-((st[k] - S.t) / p.every - 1e-6)) or 0
    st[k] = S.t + p.ticks * p.every
    return min(p.ticks, fit) - min(left, fit)
  end
  -- areaCast (sim v224): an extra target of an area channel's cast; only an item with areaCastPerTarget rolls on it.
  -- aoe (sim v237): Rain of Fire's cast, on the boss and on each enemy in its area, priced on WL.AREA_CAST_S (1 s, below
  -- minCast; before: max(minCast, 0) = 1.5 s).
  -- noDmg (sim v307): a curse without damage; an item with dmgOnly (Spire of Hakkar) rolls on neither that nor Rain of Fire's cast.
  TR.itemOnLand = function(ti, castT, areaCast, aoe, noDmg)
    for i = 1, #IFX do
      local x = IFX[i]
      local p, st = x.fx.proc, ifs[x.id]
      if p.kind == 'ppmCast' and not (p.dmgOnly and (aoe or noDmg)) and not (S.t < st.icdUntil - EPS) and not (areaCast and not p.areaCastPerTarget)
        and TR.itemRoll(p, castT, aoe) then
        st.icdUntil = S.t + p.icd
        if p.mana and p.mana ~= 0 then                       -- also when its hit is resisted (sim v224: Kindling Stave has none)
          local g = min(p.mana, stats.maxMana - S.mana)
          S.mana = S.mana + g; res.manaFromItems = (res.manaFromItems or 0) + g
        end
        local key = 'trinket:' .. x.id
        local r = row(key)                                   -- one row for every target (it hits target ti)
        r.casts = r.casts + 1
        if Rhit() * 100 >= hitNow() then r.misses = r.misses + 1
        else
          local bp = p.binary and resProfile(p.school, ti, false, p.binary)   -- sim v230: Engulfing Shadows is binary (fully resisted at the share while R > 0, no Spell Pierce bonus)
          if bp and bp.landP < 1 and Rvuln() >= bp.landP then r.misses = r.misses + 1; r.resisted = (r.resisted or 0) + 1
          else
            r.landed = r.landed + 1
            local tk = p.ticks and TR.leechTicks(p, st, ti) or 1
            local amt = tk * (p.min + (p.max - p.min) * Rproc()) * trMult(p)   -- sim v224: x boss type (Kindling Stave: x3 against Plants)
            local coe
            if ti > 1 then coe = xDebLeft(ti, 'coe') > 0 else coe = buff('coe') end
            if coe and COE_SCHOOLS[p.school] then amt = amt * (1 + coePct / 100) end
            local crit = not p.ticks and Rcrit() * 100 < TR.itemCrit(ti)
            if crit then amt = amt * cb.critMultiplier end
            deal(key, amt, crit, false, ti > 1 and ti or nil)
            if p.rollsRev and TR.revRoll then TR.revRoll(crit) end   -- sim v292, as in trHit
          end
        end
      end
    end
  end
  TR.onCast = function(key)                                     -- each landed damaging cast of key (the Touch of the Grave hook)
    for i = 1, NTRK do
      local x = TRK[i]
      local u, p, st = x.fx.use, x.fx.proc, trs[x.slot]
      if u and trUp(x) and (u.kind == 'spDecay' or u.kind == 'spStack') then
        st.n = st.n + 1
        if u.kind == 'spStack' and st.n >= u.casts then st.upTo = -1 end
      end
      if u and u.kind == 'dmgAfter' and st.pending > 0 then st.pending = st.pending - 1; if st.pending == 0 then trHit(x, u) end end
      -- onManaCast (sim v237: Magister's / Devout 5) rolls in TR.onManaCast instead
      if p and not p.onDamage and not p.onManaCast and not (p.icd and S.t < st.icdUntil - EPS) and WL.fxOn(cfg, p) and not (p.noRoll and p.noRoll[key]) and Rproc() * 100 < (procChancePct(p, key) or -1) then   -- sim v270: noRoll (Prism of Duality: Bane of Doom); onlyVs: Scented Runewood Brooch, Furbolg only
        if p.icd then st.icdUntil = S.t + p.icd end             -- Draconic Infused Emblem: 60 s internal cooldown
        if p.kind == 'dmg' then trHit(x, p)                     -- Cursed Murloc Eye, Necropile Raiment: a hit
        elseif p.kind == 'mana' then                            -- Magister's / Devout 5
          local mg = min(p.amount * trMult(p), stats.maxMana - S.mana)
          S.mana = S.mana + mg; res.manaFromConsumables = (res.manaFromConsumables or 0) + mg
        elseif p.kind ~= 'lowMana' then trs[x.pslot].procUntil = S.t + p.duration end   -- oneBuff: the first copy's state (sim v250)
      end
    end
    for i = 1, #EPR do                                          -- weapon enchants
      local x = EPR[i]
      local p = x.fx.proc
      if p.kind == 'dmg' then                                   -- Dismantle: against Mechanical only, a guessed chance (sim v207)
        if WL.fxOn(cfg, p) and Rproc() * 100 < (cb.dismantleChancePct ~= nil and cb.dismantleChancePct or p.chancePct) then trHit({ id = 'ench' .. x.id, fx = x.fx }, p) end
      elseif p.kind == 'sp' or p.kind == 'spiPct' then TR.epRoll(x) end
    end
  end
  -- A buff enchant's roll (Grand Sorcerer / Arcanist, Insight; the sim's epRoll). Sim v237: cd - no roll for cd s after a
  -- gain (Insight: 35%, 45 s; before: 5.4%, no cooldown).
  TR.epRoll = function(x)
    local p, st = x.fx.proc, eps[x.id]
    if p.cd and S.t < st.cdUntil - EPS then return end
    if Rproc() * 100 < p.chancePct * (p.lowRank and WL.spellLevelShare(TR.landS) or 1) then   -- sim v292: less or nothing on a low rank (TR.landS: the spell landing now, at its rank)
      st.upTo = S.t + p.duration; if p.cd then st.cdUntil = S.t + p.cd end
      if p.mana then local g = min(p.mana, stats.maxMana - S.mana); S.mana = S.mana + g; res.manaFromConsumables = (res.manaFromConsumables or 0) + g end
    end
  end
  -- Sim v237 (the sim's trOnManaCast): onManaCast set procs (Magister's / Devout 5) roll on every cast of yours that costs
  -- mana, when it is made - landed, missed, damaging or not (curses, Hellfire, summons, Bane of Havoc) - never on Life Tap.
  -- TR.MCL: those effects (that count in this fight), in the order worn; nil: none.
  for i = 1, NTRK do
    local p = TRK[i].fx.proc
    if p and p.onManaCast and WL.fxOn(cfg, p) then TR.MCL = TR.MCL or {}; TR.MCL[#TR.MCL + 1] = TRK[i] end
  end
  TR.onManaCast = function()
    local l = TR.MCL
    for i = 1, #l do
      local p = l[i].fx.proc
      if not (Rproc() * 100 >= p.chancePct) then
        local mg = min(p.amount * trMult(p), stats.maxMana - S.mana)
        S.mana = S.mana + mg; res.manaFromConsumables = (res.manaFromConsumables or 0) + mg
      end
    end
  end
  -- A landing on an extra target (ti > 1) rolls only the set procs that roll once per target (perTarget: Necropile
  -- Raiment 3, Violet Sorcerer's Vestments 4; sim v209); trinkets and enchants count your casts on the boss only.
  -- Sim v237: Draconic Infused Emblem (perTarget, kind 'sp') rolls here too; Insight (an enchant with a cd) rolls on a cast
  -- at an extra target as on one at the boss - one roll per cast.
  TR.onLandX = function(ti, key)
    for i = 1, NTRK do
      local x = TRK[i]
      local p = x.fx.proc
      if p and p.perTarget and WL.fxOn(cfg, p) and not (p.noRoll and p.noRoll[key]) and Rproc() * 100 < (procChancePct(p, key) or -1) then   -- sim v270: noRoll (Prism of Duality never rolls on Bane of Doom)
        if p.kind == 'dmg' then trHit(x, p, ti)
        elseif p.kind == 'castRegen' or p.kind == 'sp' then trs[x.pslot].procUntil = S.t + p.duration end
      end
    end
    for i = 1, #EPR do if EPR[i].fx.proc.cd then TR.epRoll(EPR[i]) end end
  end
  -- Sim v229 (sim trOnCurse): a proc with onCurse also rolls on a landed curse that deals no damage (Curse of the Elements,
  -- on any target; Bane of Havoc's cast): "on harmful spellcast". Buff procs (kind 'sp') and, since sim v238, hits (kind 'dmg': Scented Runewood Brooch, on that target) use it. TR.C: any such proc.
  -- Sim v230 (sim trOnAreaCast): a buff proc with areaCastPerTarget rolls once more for each extra enemy in an area cast's
  -- area (Rain of Fire; the boss's roll is the usual TR.onCast): Draconic Infused Emblem, 1 - 0.92^n a cast. TR.A: any such proc.
  TR.C, TR.A = false, false
  for i = 1, NTRK do
    local p = TRK[i].fx.proc
    if p and p.onCurse then TR.C = true end
    if p and p.areaCastPerTarget and p.kind == 'sp' then TR.A = true end
  end
  TR.onCurse = function(key, ti)                                -- ti (sim v238): the target the curse landed on (nil: the boss)
    for i = 1, NTRK do
      local x = TRK[i]
      local p = x.fx.proc
      if p and p.onCurse and WL.fxOn(cfg, p) and Rproc() * 100 < (procChancePct(p, key) or -1) then
        if p.kind == 'dmg' then trHit(x, p, ti)                 -- sim v238: a hit (Scented Runewood Brooch: a debuff applied rolls it)
        else trs[x.pslot].procUntil = S.t + p.duration end
      end
    end
  end
  -- Sim v294 (the sim's trOnAreaHits): Rain of Fire's cast on an extra enemy in its area rolls the damage procs that roll once
  -- per enemy (Prism of Duality, Scented Runewood Brooch, Left Tusk of Umbrinoth, Necropile Raiment 3). TR.H: any such proc.
  for i = 1, NTRK do local p = TRK[i].fx.proc; if p and p.perTarget and p.kind == 'dmg' and WL.fxOn(cfg, p) then TR.H = true end end
  TR.onAreaHits = function(key, ti)
    for i = 1, NTRK do
      local x = TRK[i]
      local p, st = x.fx.proc, trs[x.slot]
      if p and p.perTarget and p.kind == 'dmg' and WL.fxOn(cfg, p) and not (p.noRoll and p.noRoll[key])
        and not (p.icd and S.t < st.icdUntil - EPS) and Rproc() * 100 < (procChancePct(p, key) or -1) then   -- icd: Prism's 100 ms, one proc a cast
        if p.icd then st.icdUntil = S.t + p.icd end
        trHit(x, p, ti)
      end
    end
  end
  TR.onAreaCast = function(key)
    for i = 1, NTRK do
      local x = TRK[i]
      local p = x.fx.proc
      if p and p.areaCastPerTarget and p.kind == 'sp' and WL.fxOn(cfg, p) and Rproc() * 100 < (procChancePct(p, key) or -1) then trs[x.pslot].procUntil = S.t + p.duration end
    end
  end
  if #TRD > 0 then
    TR.onDamage = function()                                    -- per damage event of yours, with an internal cooldown
      for i = 1, #TRD do
        local x = TRD[i]
        local p, st = x.fx.proc, trs[x.slot]
        if not (S.t < st.icdUntil - EPS or Rproc() * 100 >= p.chancePct) then
          st.icdUntil = S.t + p.icd
          if Rproc() * 100 < (p.selfPct or 0) then loseHealth(p.min + (p.max - p.min) * Rproc(), 'self')   -- it hits you instead
          else trHit(x, p) end
        end
      end
    end
  end
  TR.lowMana = function()                                       -- Rotmender's Raiment 4: below belowPct % mana, + amount, once per cd
    for i = 1, NTRK do
      local x = TRK[i]
      local p, st = x.fx.proc, trs[x.slot]
      if p and p.kind == 'lowMana' and not (S.t < st.icdUntil - EPS) and S.mana < stats.maxMana * p.belowPct / 100 then
        st.icdUntil = S.t + p.cd
        local g = min(p.amount * trMult(p), stats.maxMana - S.mana)
        S.mana = S.mana + g; res.manaFromConsumables = (res.manaFromConsumables or 0) + g
      end
    end
  end
  for i = 1, NTRK do                                            -- Violet Sorcerer's Vestments 4: Spirit regeneration % while casting
    local p = TRK[i].fx.proc
    if p and p.kind == 'castRegen' then
      S.castRegen = function()
        local c = 0
        for j = 1, NTRK do local x = TRK[j]; local q = x.fx.proc; if q and q.kind == 'castRegen' and trs[x.slot].procUntil > S.t + EPS then c = c + q.pct * trMult(q) end end
        return min(100, c)
      end
      break
    end
  end
  TR.shot = function(slot)                                      -- one shot of a summoned helper (Cannonball Runner)
    for i = 1, NTRK do local x = TRK[i]; if x.slot == slot then trHitAll(x, x.fx.use); return end end
  end
  -- Sim v224 (the sim's trSwing): one swing of a summoned fighter (Book of the Dead's Summoned Skeleton) - its own one-roll
  -- table (miss -> dodge -> glancing -> hit, never a crit), not your spell hit or crit; Physical, the boss's armor after
  -- debuffs; no spell power, no demon buffs, no Demonic Brand. Booked on the item's row (swings in landed / misses).
  TR.swing = function(slot)
    for i = 1, NTRK do
      local x = TRK[i]
      if x.slot == slot then
        local u = x.fx.use
        local key = 'trinket:' .. x.id
        local r, roll = row(key), Rproc() * 100
        if roll < u.missPct + u.dodgePct then r.misses = r.misses + 1; return end
        r.landed = r.landed + 1
        local amt = (u.min + (u.max - u.min) * Rproc()) * trMult(u) * (1 - armorRed)
        if roll < u.missPct + u.dodgePct + u.glancePct then amt = amt * (u.glanceDmgPct / 100); r.glances = r.glances + 1 end
        deal(key, amt, false, false)
        return
      end
    end
  end
  -- Revelation (sim v209): + pct % crit for 15 s (a new trigger while it is up resets the 15 s).
  --  * Trigger: a landed direct hit that does not crit (any target), and each Hellfire / Rain of Fire tick whose first
  --    landed hit did not crit, once per tick (sim v217; v214-v216: any landed hit that did not crit) (WL.revelationChancePct at your sheet crit). Never: DoT ticks,
  --    drain / Wrack ticks, your demon, trinket and item hits without rollsRev (sim v292).
  --  * Spent at the cast: a direct spell (or Immolate's direct part) takes it when its cast completes (instants: when
  --    cast) and crits when it lands, even after travel time - or not at all if it misses.
  --  * Channels (sim v214, a live hotfix): a channel tick that comes while it is up takes it and spends it (TR.revTick):
  --    that one tick crits (an area tick on every target it hits), the rest of the channel does not. No channel holds it.
  if REV then
    local rv, revPct, revCh = eps[REV.id], REV.fx.proc.pct, WL.revelationChancePct(cb, stats.critPct)
    local function revUp() return rv.upTo > S.t + EPS end      -- is it up now
    TR.revRoll = function(crit, s)                              -- a landed direct hit / an area tick of spell s (nil: an item's hit); sim v292: less or nothing on a low rank
      if crit or Rproc() * 100 >= revCh * WL.spellLevelShare(s) then return end
      rv.upTo = S.t + REV.fx.proc.duration
    end
    TR.revTake = function(key)                                  -- the cast of key completes now: does it use (and spend) it?
      local k = SPELLS[key].kind
      if (k ~= 'direct' and k ~= 'hybrid') or not revUp() then return false end
      rv.upTo = -1
      return true
    end
    TR.revTick = function()                                     -- a channel tick now: + pct and spent, while it is up (sim v214)
      if not revUp() then return 0 end
      rv.upTo = -1
      return revPct
    end
    TR.revPct = revPct
  end
  TR.critDone = function()                                      -- Weakness Analyzer ends on a direct crit
    for i = 1, NTRK do local x = TRK[i]; local u = x.fx.use; if u and u.endsOnCrit and trUp(x) then trs[x.slot].upTo = -1 end end
  end
  local function trUse(x)
    local u, st = x.fx.use, trs[x.slot]
    if not u or not ready('tr:' .. x.slot) or S.t >= dur - EPS or not WL.fxOn(cfg, u) then return false end   -- an onlyVs effect is not used where it does nothing
    if u.range and not WL.inReach(cfg, u.range) then return false end   -- sim v249: the Everlook Pathcarver's 8 yd at your distance
    if WL.itemSummonOff(cfg, u) then return false end          -- sim v257: a summon (Book of the Dead's Skeleton ...) only with cfg.itemSummons on
    cds['tr:' .. x.slot] = S.t + u.cd
    if u.duration then st.upTo = S.t + u.duration * (u.durZones and trMult({ zones = u.durZones }) or 1); st.n = 0 end   -- Golden Banana: longer in Forest areas
    local r = row('trinket:' .. x.id)
    if u.kind == 'dmg' then r.casts = r.casts + 1; trHitAll(x, u) end
    if u.kind == 'dmgOver' then                                 -- Cannonball Runner: shots, one every u.every s
      r.casts = r.casts + 1                                     -- u.first (sim v222): when the first shot lands (default u.every)
      local f0 = u.first ~= nil and u.first or u.every
      for si = 0, u.shots - 1 do push({ seq = 0, t = S.t + f0 + si * u.every, o = 0, type = 'trShot', slot = x.slot }) end
    end
    if u.kind == 'melee' then                                   -- Book of the Dead (sim v224): swings from u.first s after the use,
      r.casts = r.casts + 1                                     -- one every u.every s while it lasts (a running sum, as the sim)
      local mt = u.first
      while mt < u.duration - EPS do push({ seq = 0, t = S.t + mt, o = 0, type = 'trSwing', slot = x.slot }); mt = mt + u.every end
    end
    if u.kind == 'dmgAfter' then
      r.casts = r.casts + 1; st.pending = u.casts
      if u.castsZones then                                      -- Everlook Delivery Bot in Snowy areas: 3 or 4
        local cn = u.casts * trMult({ zones = u.castsZones })
        if cn ~= u.casts then st.pending = floor(cn) + (Rproc() < cn % 1 and 1 or 0) end
      end
    end
    if u.int then st.intUntil = S.t + u.intDuration end         -- Mindtap Talisman: - Intellect for 2 min
    if u.kind == 'mana' then
      local amt = min(trAmt(u), stats.maxMana - S.mana)
      S.mana = S.mana + amt; res.manaFromConsumables = (res.manaFromConsumables or 0) + amt
    end
    return true
  end
  local function trWhen(x, key)                                 -- may this trinket be used now (right before a damaging cast)?
    local pol = TRU[x.slot] or 'cds'
    if pol == 'never' then return false end
    if pol == 'ready' then return true end
    if pol == 'execute' then return S.targetHpPct < cfg.fight.executePct end
    if not ACT_TL then return activesOk(key, x.fx.use) end
    local g = slotGate(x.slot)
    return g == 1 or (g == 2 and (ACT_TL[x.slot] ~= nil or activesOk(key, x.fx.use)))
  end
  TR.useTrinkets = function(key)
    if TR.apl then return end
    for i = 1, NTRK do
      local x = TRK[i]
      local u = x.fx.use
      if u and u.kind ~= 'mana' and trWhen(x, key) and trUse(x) then slotUsed(x.slot) end
    end
  end
  -- "Activate trinket": every on-use trinket that is ready (off the global cooldown)
  local function trAplOk(x)
    local u = x.fx.use
    return u ~= nil and u.kind ~= 'mana' and (TRU[x.slot] or 'cds') ~= 'never' and ready('tr:' .. x.slot) and S.t < dur - EPS and WL.fxOn(cfg, u)
      and (u.range == nil or WL.inReach(cfg, u.range))             -- sim v249: out of its range at your distance: never used
      and not WL.itemSummonOff(cfg, u)                             -- sim v257: a summon only with cfg.itemSummons on
  end
  S.trinketReady = function()
    for i = 1, NTRK do if trAplOk(TRK[i]) then return true end end
    return false
  end
  TR.useApl = function()
    for i = 1, NTRK do if trAplOk(TRK[i]) then trUse(TRK[i]) end end
  end
  TR.useMana = function()
    for i = 1, NTRK do
      local x = TRK[i]
      local u = x.fx.use
      if u and u.kind == 'mana' and (TRU[x.slot] or 'cds') ~= 'never' and stats.maxMana - S.mana >= trAmt(u) and trUse(x) then slotUsed(x.slot) end
    end
  end
  -- The mana level at which free mana that is ready comes by itself (Innervate / Mana Tide below 50%, a mana potion or rune
  -- and a mana trinket once their amount is missing), or 0. Used by "Life Tap by need".
  S.freeManaLevel = function()
    local lv, mx = 0, stats.maxMana
    for i = 1, #manaBuffs do local mb = manaBuffs[i]; if mb.left > 0 and S.t >= mb.upTo - EPS then lv = max(lv, 0.5 * mx) end end
    for i = 1, #manaItems do local c = manaItems[i]; if ready('cd:' .. c.cdGroup) then lv = max(lv, mx - (c.manaRestore.amount or mx * c.manaRestore.pct / 100)) end end
    for i = 1, NTRK do
      local x = TRK[i]
      local u = x.fx.use
      if u and u.kind == 'mana' and (TRU[x.slot] or 'cds') ~= 'never' and ready('tr:' .. x.slot) then lv = max(lv, mx - trAmt(u)) end
    end
    return lv
  end
  end

  -- ---------- scheduling ----------
  local LAT = max(0, (fight.latencyMs or 0) / 1000)
  local TRAVEL = max(0, (fight.travelMs or 0) / 1000)
  local function scheduleDecide(t)
    decideToken = decideToken + 1
    push({ seq = 0, t = t > EPS and t + LAT or t, o = 2, type = 'decide', token = decideToken })
  end
  -- Channel-end reaction delay (sim v233, in TR): TR.CED = after a channel that ran to its natural end, or to the end a
  -- pushback cut it to, the next decision is at max(end + CED, gcdReady) (+ latency); never after a clip or a missed channel.
  -- TR.CLD = the clip reaction: a channel is cut for a higher action CED (+ latency) after the tick that found it (event
  -- chanClip; the channel runs on until then), -1 = on the tick (fight.clipReaction off). TR.RCD, TR.RECAST[i] = the tick
  -- after which entry i of the priority casts its channel again on itself (event chanRecast; the Wrack filler's number, a
  -- rule's recastTick; 0 = never).
  do
  TR.CED = max(0, (fight.channelEndDelayMs or 0) / 1000)
  res.chanEnds = 0; res.chanDelay = 0; res.chanPushEnds = 0; res.chanRecasts = 0
  TR.noteChanEnd = function(finish)
    res.chanEnds = res.chanEnds + 1
    res.chanDelay = res.chanDelay + max(0, min(dur, finish + TR.CED) - max(finish, S.gcdReady))
  end
  TR.RCD = TR.CED
  if fight.clipReaction == false then TR.CLD = -1 else TR.CLD = TR.CED end
  TR.RECAST = {}
  for i = 1, #ROT do
    if ROT[i] == 'wrack' then
      local p = build.params and build.params.wrack
      TR.RECAST[i] = p and tonumber(p.tick) or 0
    else
      local a = ACTS[i]
      TR.RECAST[i] = a and a.rule and tonumber(a.rule.recastTick) or 0
    end
  end
  end
  local MV = ((fight.moveEvery or 0) > 0 and (fight.moveDuration or 0) > 0) and { every = fight.moveEvery, dur = fight.moveDuration } or nil
  local function isMoving(t)
    if not MV then return false end
    local k = floor((t + EPS) / MV.every)
    return k >= 1 and t + EPS - k * MV.every < MV.dur
  end
  local function canCastNow(k)
    if DM.DIST ~= 0 and not DM.inRange(k) then return false end   -- sim v249: out of range: never
    if not MV then return true end
    local s = SPELLS[k]
    local len = (s and s.kind == 'channel') and s.duration or castTime(k)
    if len <= EPS then return true end
    if isMoving(S.t) then return false end
    local nxt = (floor((S.t + EPS) / MV.every) + 1) * MV.every
    return S.t + len <= nxt + EPS
  end
  S.isMoving = function() return isMoving(S.t) end

  -- Damage taken -> pushback.
  local HIT = (fight.hitEvery or 0) > 0 and fight.hitEvery or 0
  local AURA_PUSH = 0
  for i = 1, #WL.BUFF_ORDER do
    local b = cfg.buffs and cfg.buffs[WL.BUFF_ORDER[i]]
    if b and b.on and b.pushbackResistPct and b.pushbackResistPct ~= 0 then AURA_PUSH = AURA_PUSH + b.pushbackResistPct end
  end
  S.cast = nil
  local function pushResistPct(key)
    local s, p = SPELLS[key], AURA_PUSH
    if s.tree == 'destruction' then p = p + tv('intensity', 'resistPct') end
    if FEL_CONC[key] then p = p + tv('felConcentration', 'resistPct') end
    return min(100, p)
  end
  local function takeHit()
    local c = S.channel
    local k
    if c then k = c.key elseif S.cast and S.t < S.cast.finish - EPS then k = S.cast.key end
    if not k then return end
    if DM.SHIELD and DM.shieldUp() then DM.ph.pushShielded = DM.ph.pushShielded + 1; return end   -- sim v248: Sacrifice's shield holds
    local pr = pushResistPct(k)
    if pr > 0 and Rpush() * 100 < pr then res.pushResisted = res.pushResisted + 1; return end
    local lost
    if c then
      local newEnd = max(S.t, c.finish - 0.25 * SPELLS[k].duration)
      lost = c.finish - newEnd; c.finish = newEnd
      local r = row(k); r.castTime = r.castTime - lost
      push({ seq = 0, t = c.finish, o = 1, type = 'chanEnd', inst = c.inst })
    else
      local cs = S.cast
      local step = max(0.2, 1 - 0.2 * cs.n)
      local finish = min(cs.finish + step, S.t + cs.full)
      lost = finish - cs.finish; cs.n = cs.n + 1
      if lost <= EPS then return end
      cs.finish = finish; cs.ev.dead = true
      if tbl[cs.key] and tbl[cs.key].cd ~= 0 and cds[cs.key] and cds[cs.key] ~= 0 then cds[cs.key] = cds[cs.key] + lost end
      if S.spendAt ~= nil then S.spendAt = S.spendAt + lost end
      local old, ne = cs.ev, {}
      for kk, vv in pairs(old) do ne[kk] = vv end
      ne.t = old.t + lost; ne.dead = false
      cs.ev = ne
      push(ne)
      local r = row(cs.rk); r.castTime = r.castTime + lost
    end
    res.pushbacks = res.pushbacks + 1; res.pushbackTime = res.pushbackTime + lost
    S.busyUntil = c and c.finish or S.cast.finish
    if c then scheduleDecide(max(S.busyUntil + TR.CED, S.gcdReady))   -- a channel cut short ends on its own (not a clip)
    else scheduleDecide(max(S.busyUntil, S.gcdReady)) end
  end

  -- The next extra tick of DoT d while Wrack channels: the next half-way point between two of its normal ticks (strict:
  -- right after one came), while the DoT lasts. d.xg = its generation (a new one each time Wrack starts or stops).
  -- d.xLast = when its last extra tick came: a point that already ticked (Wrack started again at that moment) ticks once.
  local function xSched(key, d, strict)
    local te = SPELLS[key].tickEvery
    local t = d.applied + (math.ceil((S.t - d.applied) / te - 0.5 + (strict and 1e-6 or -1e-6)) + 0.5) * te
    if d.xLast ~= nil and t <= d.xLast + 1e-6 then t = t + te end
    if t < d.expires - 1e-6 then push({ seq = 0, t = t, o = 0, type = 'wrackX', key = key, inst = d.inst, gen = d.xg }) end
  end

  local function applyDot(key, snap)
    local s, e = SPELLS[key], tbl[key]
    inst = inst + 1
    local id = inst
    if s.bane then dots.baneOfAgony = nil; dots.baneOfDoom = nil end
    local prev = dots[key]
    local d = { inst = id, applied = S.t, expires = S.t + s.duration, tick = 0, ticks = e.ticks, snap = snap }
    dots[key] = d
    if WK.xs[key] then                                     -- extra ticks under Wrack
      if prev then d.ord = prev.ord else WK.ord = WK.ord + 1; d.ord = WK.ord end   -- a refresh keeps its place in the list
      d.xg = 0
      if S.wrackOn then xSched(key, d, false) end
    end
    S.pushRow({ seq = 0, t = S.t + s.tickEvery, o = 0, type = 'dotTick', key = key, inst = id, i = 0, nx = 0, n = 0, t0 = S.t, every = s.tickEvery }, e.ticks)
  end

  -- ---------- extra targets (multi-DoT; per-target Curse of the Elements / Improved Shadow Bolt) ----------
  local function liveMultX(key, ti, periodic)
    local s = SPELLS[key]
    local m = EUREKA and eurekaTick(key, periodic) or 1
    if xDebLeft(ti, 'coe') > 0 then m = m * (1 + coePct / 100) end
    if s.school == 'shadow' and xDebLeft(ti, 'isb') > 0 then m = m * HL.isbK end
    if PI and buff('powerInfusion') then m = m * (1 + PI.spellDmgPct / 100) end
    if s.school == 'shadow' and buff('snfShadow') then m = m * HL.snfK end
    if s.school == 'fire' and buff('snfFire') then m = m * HL.snfK end
    return m
  end
  local function applyDotX(ti, key, snap)
    local s, e = SPELLS[key], tbl[key]
    inst = inst + 1
    local id = inst
    xdots[ti][key] = { inst = id, applied = S.t, expires = S.t + s.duration, ticks = e.ticks, snap = snap }
    S.pushRow({ seq = 0, t = S.t + s.tickEvery, o = 0, type = 'dotTickX', ti = ti, key = key, inst = id, i = 0, nx = 0, n = 0, t0 = S.t, every = s.tickEvery }, e.ticks)
  end
  local function nightfallRoll(key)
    if NIGHTFALL[key] and HL.nfPct and Rproc() * 100 < HL.nfPct then buffs.shadowTrance = S.t + 10 end
  end
  local function periodicTickX(ti, key, snap, i)
    local s, e, rk = SPELLS[key], tbl[key], xkey(ti, key)
    local amt = ((s.ramp and s.tickBase * s.ramp[i + 1] or s.tickBase) + s.tickCoef * spNow(e)) * e.periodicMult * liveMultX(key, ti, true) * (snap.castMult or 1)   -- the ramp: base damage only (sim v295)
    amt = amt * vulnMult(s.school, ti, true, key)
    local cx = Rcrit() * 100
    local crit = CHC[key] or cx < e.critPct + (TRX and TR.crit(key, ti) or 0) + (HL.lowCrit and HL.lowCrit() or 0)
    if crit then amt = amt * e.critMult end
    deal(rk, amt, crit, true, ti)
    nightfallRoll(key)
  end
  local makeSnap, touchOfTheGrave, jowProc               -- defined below
  local P = nil                                          -- the pet
  local function landExtra(key, eureka, castMult, ti, rev, nf) -- rev, nf: as for land (sim v209, v238)
    local s, e, rk = SPELLS[key], tbl[key], xkey(ti, key)
    local r = row(rk)
    if nf and e.nf ~= nil then e = e.nf; s = e.spell end
    TR.landS = s
    if Rhit() * 100 >= DM.binHit(key, ti, TRX and TR.hitNow() or stats.hitPct) and not CHH[key] then r.misses = r.misses + 1; return false end   -- sim v268: + a binary spell's Spell Pierce hit
    if binResisted(key, ti) then r.misses = r.misses + 1; r.resisted = (r.resisted or 0) + 1; return false end   -- a binary spell fully resisted
    r.landed = r.landed + 1
    if #IFX > 0 then TR.itemOnLand(ti, TR.landCT, false, false, s.kind == 'utility') end    -- Blade of Eternal Darkness (sim v202)
    if key == 'baneOfAgony' then S.ampUp = false end    -- Amplify Curse spent on a landed Bane
    if s.kind == 'utility' then
      if key == 'curseOfElements' then
        if xDebLeft(ti, 'coex') > 0 then DM.curseOn(ti, key) end      -- sim v248: one curse of yours per target
        xdeb[ti].coe = S.t + s.duration; if TR.C then TR.onCurse(key, ti) end   -- sim v229; sim v238: on that target
      elseif key == 'curseOfExhaustion' then DM.coexLand(ti, key); if TR.C then TR.onCurse(key, ti) end end   -- sim v248
      return true
    end
    if s.kind == 'hybrid' or s.kind == 'direct' then
      local amt = (s.base + s.coef * spNow(e)) * e.directMult * liveMultX(key, ti, false) * op0Now(key, eureka)
      local execute = S.targetHpPct < executePct
      -- Sim v230: Decimation's +3 / 6% damage at any boss health (op0Now above); only the Soul Fire buff needs the execute phase.
      if execute and (key == 'shadowBolt' or key == 'shadowBoltMax' or key == 'searingPain') and tv('decimation') ~= 0 then buffs.decimation = S.t + 10 end
      amt = amt * vulnMult(s.school, ti, false, key)
      local cx = Rcrit() * 100
      local crit = CHC[key] or cx < e.critPct + (rev and TR.revPct or 0) + (TRX and TR.crit(key, ti) or 0) + (HL.lowCrit and HL.lowCrit() or 0)   -- Revelation on an extra target too
      if TR.revRoll and not rev then TR.revRoll(crit, s) end
      if crit then amt = amt * e.critMult end
      deal(rk, amt, crit, false, ti)
      if (key == 'shadowBolt' or key == 'shadowBoltMax') and crit and tv('improvedShadowBolt') ~= 0 then xdeb[ti].isb = S.t + 12 end
      if DM.CC_STUN ~= 0 and key == 'soulFire' then DM.ccStun(ti, DM.CC_STUN) end   -- sim v248: Pyroclasm
      if DM.CC_DAZE ~= 0 and key == 'conflagrate' then DM.ccDaze(ti) end           -- sim v248: Aftermath's daze
    end
    if s.kind ~= 'direct' then applyDotX(ti, key, makeSnap(castMult)) end
    touchOfTheGrave(ti, key)
    return true
  end

  -- castMult multiplies every tick of this cast as a whole (Amplify Curse).
  makeSnap = function(castMult) return { castMult = castMult or 1 } end

  local function periodicTick(key, snap, i, isChannel)
    local s, e = SPELLS[key], tbl[key]
    local amt = ((s.ramp and s.tickBase * s.ramp[i + 1] or s.tickBase) + s.tickCoef * spNow(e)) * e.periodicMult * liveMult(key, true) * (snap.castMult or 1)   -- the ramp: base damage only (sim v295)
    if DM.DRG and s.school == 'fire' then amt = amt + DM.fbAdd(s.tickCoef) end   -- sim v250: Flame Buffet's stacks, read at each tick
    amt = amt * vulnMult(s.school, nil, true, key)
    local rvc = (isChannel and TR.revTick) and TR.revTick() or 0   -- a channel tick takes Revelation (crits) and spends it (sim v214)
    local cx = Rcrit() * 100
    local crit = CHC[key] or cx < e.critPct + rvc + (TRX and TR.crit(key) or 0) + (HL.lowCrit and HL.lowCrit() or 0)
    if crit then amt = amt * e.critMult end
    deal(key, amt, crit, true)
    nightfallRoll(key)
  end

  -- Wrack started or stopped: every DoT it speeds up drops its queued extra tick and, when Wrack starts, queues the next
  -- one. In the order the DoTs came into the list (as the sim does), so two extra ticks at the same moment come in its order.
  local function syncWrack()
    local on = S.channel ~= nil and S.channel.key == 'wrack'
    if on == S.wrackOn then return end
    if S.wrackOn then S.wrackTime = S.wrackTime + (S.t - S.wrackOnAt) else S.wrackOnAt = S.t end
    S.wrackOn = on; S.wrackRate = on and WK.gain or 1
    local list = {}
    for k, d in pairs(dots) do if d.xg then list[#list + 1] = d; d.xkey = k end end
    if #list > 1 then table.sort(list, function(a, b) return a.ord < b.ord end) end
    for i = 1, #list do
      local d = list[i]
      d.xg = d.xg + 1
      if on then xSched(d.xkey, d, false) end
    end
  end

  -- A tick of an area channel (Hellfire, Rain of Fire): every target takes its own damage event.
  local function aoeTick(key, i)
    local s, e = SPELLS[key], tbl[key]
    local rvc, first = TR.revTick and TR.revTick() or 0, nil    -- sim v214: checked once per tick; first = the crit of its first landed hit (v217)
    for ti = 1, NT do
      local rk = ti > 1 and xkey(ti, key) or key
      local r = row(rk)
      if Rhit() * 100 >= DM.binHit(key, nil, TRX and TR.hitNow() or stats.hitPct) and not CHH[key] then r.misses = r.misses + 1   -- sim v268 (not binary: unchanged)
      else
        local amt = (s.tickBase + s.tickCoef * spNow(e)) * e.periodicMult * (ti > 1 and liveMultX(key, ti, true) or liveMult(key, true))
        if DM.DRG and ti == 1 and s.school == 'fire' then amt = amt + DM.fbAdd(s.tickCoef) end   -- sim v250: on the boss only
        amt = amt * vulnMult(s.school, ti, false, key)
        local cx = Rcrit() * 100
        local crit = CHC[key] or cx < e.critPct + rvc + (TRX and TR.crit(key, ti) or 0) + (HL.lowCrit and HL.lowCrit() or 0)
        if first == nil then first = crit and true or false end
        if crit then amt = amt * e.critMult end
        deal(rk, amt, crit, true, ti)
        if DM.CC_STUN ~= 0 then DM.ccStun(ti, DM.ccStunTick(key)) end   -- sim v248: Pyroclasm, on each target the tick damages
      end
    end
    if TR.revRoll and rvc == 0 and first == false then TR.revRoll(false, s) end   -- one roll per tick, only if its first landing did not crit (sim v217)
    if s.selfDamage then loseHealth(selfTick(key), 'self'); DM.petLink(selfTick(key)) end   -- sim v248: Soul Link's share to the demon
  end

  -- Direct-damage landing (cast finished or instant). Returns true if it hit.
  -- rev (sim v209): this cast took Revelation when it was cast (TR.revTake).
  -- nf (sim v238): a Shadow Bolt cast under Shadow Trance at the build's Nightfall rank - that rank's damage and coefficient.
  local function land(key, eureka, castMult, target, rev, nf)
    if (target or 0) > 1 then return landExtra(key, eureka, castMult, target, rev, nf) end
    local s, e, r = SPELLS[key], tbl[key], bySpell[key] or row(key)
    if nf and e.nf ~= nil then e = e.nf; s = e.spell end
    TR.landS = s
    if Rhit() * 100 >= DM.binHit(key, nil, TRX and TR.hitNow() or stats.hitPct) and not CHH[key] then r.misses = r.misses + 1; return false end   -- sim v268: + a binary spell's Spell Pierce hit
    if binResisted(key, nil) then r.misses = r.misses + 1; r.resisted = (r.resisted or 0) + 1; return false end   -- a binary spell fully resisted
    r.landed = r.landed + 1
    if #IFX > 0 then TR.itemOnLand(0, TR.landCT, false, false, s.kind == 'utility') end     -- Blade of Eternal Darkness (sim v202)
    if key == 'baneOfAgony' then S.ampUp = false end    -- Amplify Curse spent on a landed Bane
    if s.kind == 'utility' then
      if key == 'curseOfElements' then
        if buff('coex') then DM.curseOn(0, key) end                     -- sim v248: one curse of yours per target
        buffs.coe = S.t + s.duration; if TR.C then TR.onCurse(key) end   -- sim v229
      elseif key == 'curseOfExhaustion' then DM.coexLand(0, key); if TR.C then TR.onCurse(key) end end   -- sim v248
      jowProc(false)
      return true
    end
    if s.kind == 'dot' then applyDot(key, makeSnap(castMult)); touchOfTheGrave(0, key); jowProc(false); return true end
    -- direct or hybrid
    local sp = spNow(e)
    local amt = (s.base + s.coef * sp) * e.directMult * liveMult(key, false) * op0Now(key, eureka)
    if key == 'incinerate' and dotLeft('immolate') > 0 then amt = amt * (1 + s.immolateBonusPct / 100) end
    local execute = S.targetHpPct < executePct
    if execute and (key == 'shadowBolt' or key == 'shadowBoltMax' or key == 'searingPain') and tv('decimation') ~= 0 then buffs.decimation = S.t + 10 end   -- sim v230: its damage (op0Now above) at any boss health, the Soul Fire buff only below the execute line
    if DM.DRG and s.school == 'fire' then amt = amt + DM.fbAdd(s.coef) end   -- sim v250: Flame Buffet's stacks on the boss
    amt = amt * vulnMult(s.school, nil, false, key)
    local cx = Rcrit() * 100
    local crit = CHC[key] or cx < e.critPct + (rev and TR.revPct or 0) + (TRX and TR.crit(key) or 0) + (HL.lowCrit and HL.lowCrit() or 0)   -- Revelation: taken at the cast
    if TR.revRoll and not rev then TR.revRoll(crit, s) end
    if crit then amt = amt * e.critMult end
    deal(key, amt, crit, false)
    if crit and NTRK > 0 then TR.critDone() end                 -- Weakness Analyzer ends on a direct crit
    if (key == 'shadowBolt' or key == 'shadowBoltMax') and crit and tv('improvedShadowBolt') ~= 0 then buffs.isb = S.t + 12 end
    if key == 'searingPain' and tv('demonicBrand') ~= 0 and P then
      buffs.brand = S.t + cfg.demonicBrand.duration; S.brandCharges = tv('demonicBrand', 'charges')
    end
    if key == 'conflagrate' then
      if tv('shadowAndFlame') ~= 0 then buffs.snfShadow = S.t + 20 end
      if not (tv('shadowAndFlame') ~= 0 and Rproc() * 100 < tv('shadowAndFlame', 'procPct')) then dots.immolate = nil end
    end
    if key == 'shadowburn' and tv('shadowAndFlame') ~= 0 then
      buffs.snfFire = S.t + 20
      if Rproc() * 100 < tv('shadowAndFlame', 'procPct') then S.shards = S.shards + 1 end
    end
    if DM.CC_STUN ~= 0 and key == 'soulFire' then DM.ccStun(0, DM.CC_STUN) end   -- sim v248: Pyroclasm - the boss is immune
    if DM.CC_DAZE ~= 0 and key == 'conflagrate' then DM.ccDaze(0) end           -- sim v248: Aftermath's daze
    if s.kind == 'hybrid' then applyDot(key, makeSnap(castMult)) end
    touchOfTheGrave(0, key)
    jowProc(false)
    return true
  end
  -- Judgement of Wisdom on the boss: each landed spell you cast at it and each landed pet attack may restore mana.
  local JOW = (cfg.debuffs and cfg.debuffs.judgementOfWisdom and cfg.debuffs.judgementOfWisdom.on) and cfg.debuffs.judgementOfWisdom.jow or nil
  local petRegen                                         -- defined below
  jowProc = function(pet)
    if not JOW or Rjow() * 100 >= JOW.chancePct then return end
    if pet then
      if not P then return end
      petRegen()
      local pb = P.mana
      P.mana = min(P.maxMana, P.mana + JOW.mana)
      res.petManaFromJow = (res.petManaFromJow or 0) + (P.mana - pb)
      DM.petWake()
      return
    end
    local before = S.mana
    S.mana = min(stats.maxMana, S.mana + JOW.mana)
    res.manaFromJow = (res.manaFromJow or 0) + (S.mana - before)
  end
  -- Touch of the Grave (Undead): rolls once per landed cast of a spell with a damage component. 4% of your maximum (5% before the patch of 8 December; it heals that x 1.25)
  -- health; nothing multiplies it. 30% chance, then an internal cooldown (race data: 15 s since 2026-10-27; no roll while it runs).
  -- key (sim v209): the landing spell - Rain of Fire's cast never procs it (castNoTog); the per-target set procs
  -- (Necropile, Violet Sorcerer's) also roll on an extra target.
  touchOfTheGrave = function(ti, key)
    if TRX then                                                 -- trinkets count your landed damaging casts
      if (ti or 0) > 1 then TR.onLandX(ti, key) else TR.onCast(key) end
    end
    if key and SPELLS[key].castNoTog then return end
    local tog = racialProc
    if tog and not (S.togReady and S.togReady > S.t + EPS) and Rproc() * 100 < tog.chancePct then
      S.togReady = S.t + (tog.icd or 0)
      local td = stats.maxHealth * tog.maxHealthPct / 100
      deal('touchOfTheGrave', td, false, false, ((ti or 0) > 1) and ti or nil)
      local r = row('touchOfTheGrave'); r.casts = r.casts + 1
    end
  end

  -- Engineering explosives: thrown on cooldown; instant, 1 s item GCD (the Goblin Sapper Charge: none, sim v248 - the decision
  -- goes on at the same moment); fixed damage, spell hit roll, crit at the sheet crit.
  local function useExplosive()
    if S.t >= dur - EPS then return false end
    for i = 1, #explosives do
      local c = explosives[i]
      local x, key = c.explosive, 'item:' .. c.key
      local r = row(key)
      local ok = ready('cd:' .. x.cdGroup) and slotGate(c.key) ~= 0
      if ok and x.selfMax then
        local sm = selfTakenMult()
        if S.health <= x.selfMax * sm then ok = false
        else loseHealth(round((x.selfMin + x.selfMax) / 2 * sm), 'self'); DM.petLink(round((x.selfMin + x.selfMax) / 2 * sm)) end   -- sim v248: Soul Link's share
      end
      if ok then
        cds['cd:' .. x.cdGroup] = S.t + x.cd; slotUsed(c.key)
        local xg = x.noGcd and 0 or cb.minGcd                       -- sim v248: the Sapper is off the GCD
        r.casts = r.casts + 1; r.castTime = r.castTime + xg
        if xg ~= 0 then S.busyUntil = S.t; S.gcdReady = S.t + xg end
        for ti = 1, NT do                                           -- sim v294: every enemy of the fight, each with its own rolls (before: the boss only)
          if Rhit() * 100 >= stats.hitPct then r.misses = r.misses + 1
          else
            r.landed = r.landed + 1
            local amt, coe = x.min + (x.max - x.min) * Rproc(), nil
            if ti > 1 then coe = xDebLeft(ti, 'coe') > 0 else coe = buff('coe') end
            if coe then amt = amt * (1 + coePct / 100) end
            local crit = Rcrit() * 100 < cfg.gear.critPct
            if crit then amt = amt * cb.critMultiplier end
            deal(key, amt, crit, false, ti > 1 and ti or nil)
          end
        end
        if xg ~= 0 then                                             -- no GCD: the decision goes on at the same moment
          scheduleDecide(S.gcdReady)
          return true
        end
      end
    end
    return false
  end

  -- ---------- Arcanite Dragonling (sim v250) [A147] ----------
  -- The Engineering consumable with a `guardian` (DM.DRG): used once a fight at the first decision (a placed time on the
  -- custom timeline holds it), 1 s item global cooldown. The guardian (DM.DG) swings, casts Flame Buffet and Flame Breath at
  -- the boss on its own timers and dice (DM.Rdrg) and is gone after `duration` s. Its rows: item:<key> (melee) and
  -- item:<key>:flameBuffet / :flameBreath; not your demon's, not copied by Bane of Havoc, no threat of yours (DM.GRD in deal).
  -- Flame Buffet's stacks on the boss (up to 5, 45 s from the last one, outliving the dragonling) add perStack x the spell's
  -- coefficient a stack to every Fire hit and tick on the boss (DM.fbAdd), after its own amount and before Curse of the
  -- Elements' roll, resists and the crit; the Imp's Fire Demonic Brand counts it as spell power (brandProc).
  for i = 1, #S.pre.cons do if not DM.DRG and S.pre.cons[i].guardian then DM.DRG = S.pre.cons[i] end end
  if DM.DRG then
    DM.DRK = 'item:' .. DM.DRG.key; DM.FBK = DM.DRG.guardian.flameBuffet.perStack
    DM.GRD = { [DM.DRK] = true, [DM.DRK .. ':flameBuffet'] = true, [DM.DRK .. ':flameBreath'] = true }
    DM.Rdrg = makeRng(xorSeed(seed0, 0x7FEB352D))          -- its own dice: the rest of the fight keeps its rolls
    DM.drgRes = {}                                         -- [curse up?]: the boss's Fire resistance against it
    DM.drgU = function(a, b) return a + (b - a) * DM.Rdrg() end
    DM.drgStacks = function()
      local G = DM.DG
      return (G and G.stacks > 0 and G.stackUntil > S.t + EPS) and G.stacks or 0
    end
    DM.fbAdd = function(coef)                              -- a Fire hit / tick on the boss
      local n = DM.drgStacks()
      if n == 0 then return 0 end
      return n * DM.FBK * coef * (buff('coe') and 1 + coePct / 100 or 1)
    end
    DM.drgSwingAt = function(t) if t < DM.DG.untilT - EPS then push({ seq = 0, t = t, o = 0, type = 'drgSwing', gen = DM.DG.sg }) end end
    -- The next cast: Flame Buffet first when both are due; Flame Breath right after a Flame Buffet waits `afterBuffet` s.
    DM.drgNextCast = function(afterFb)
      local g, G = DM.DRG.guardian, DM.DG
      local t = min(max(S.t, G.fbDue), max(S.t + (afterFb and g.flameBreath.afterBuffet or 0), G.brDue))
      if t < G.untilT - EPS then push({ seq = 0, t = t, o = 0, type = 'drgCast' }) end
    end
    DM.useDragonling = function()
      if DM.DG or S.t >= dur - EPS or slotGate(DM.DRG.key) == 0 then return false end
      local g, xg, r = DM.DRG.guardian, cb.minGcd, row(DM.DRK)
      slotUsed(DM.DRG.key)
      local fbDue = S.t + DM.drgU(g.flameBuffet.firstMin, g.flameBuffet.firstMax)
      DM.DG = { untilT = S.t + g.duration, sg = 0, casting = nil, stacks = 0, stackUntil = -1,
                fbDue = fbDue, brDue = S.t + DM.drgU(g.flameBreath.firstMin, g.flameBreath.firstMax) }
      r.casts = r.casts + 1; r.castTime = r.castTime + xg
      S.busyUntil = S.t; S.gcdReady = S.t + xg
      DM.drgSwingAt(S.t + g.first)                         -- it walks in: the first swing `first` s after the use (assumed)
      DM.drgNextCast(false)
      scheduleDecide(S.gcdReady)
      return true
    end
    DM.drgCast = function()                                -- a cast starts: its swings stop until it ends
      local G = DM.DG
      if G.casting or S.t >= G.untilT - EPS then return end
      local fb = G.fbDue <= S.t + EPS
      if not fb and G.brDue > S.t + EPS then DM.drgNextCast(false); return end
      local sp = fb and DM.DRG.guardian.flameBuffet or DM.DRG.guardian.flameBreath
      G.casting = fb and 'fb' or 'br'; G.sg = G.sg + 1
      if S.t + sp.cast <= G.untilT + EPS then push({ seq = 0, t = S.t + sp.cast, o = 0, type = 'drgLand' }) end   -- else it is gone before the cast ends
    end
    DM.drgResRoll = function(pr)                           -- petResRoll on its own dice
      local d = pr.dist
      local n = #d
      if n < 2 and d[1].pct == 0 then return 1 end
      local x, acc = DM.Rdrg(), 0
      for i = 1, n do acc = acc + d[i].p; if x < acc or i == n then return 1 + d[i].pct / 100 end end
      return 1
    end
    DM.drgLand = function()                                -- the cast ends: its hit, then the swing timer starts again
      local g, G = DM.DRG.guardian, DM.DG
      local fb = G.casting == 'fb'
      local sp = fb and g.flameBuffet or g.flameBreath
      local key = DM.DRK .. (fb and ':flameBuffet' or ':flameBreath')
      local r = row(key)
      G.casting = nil; r.casts = r.casts + 1
      if DM.Rdrg() * 100 >= cb.baseHitPct then r.misses = r.misses + 1   -- a level-60 creature's spell hit against the boss
      else
        r.landed = r.landed + 1
        local st = DM.drgStacks()
        local amt = (fb and DM.drgU(sp.min, sp.max) or sp.dmg) + st * DM.FBK   -- coefficient 1: + perStack a stack, priced on the stacks before it
        local coe = buff('coe')
        if coe then amt = amt * (1 + coePct / 100) end
        local pr = DM.drgRes[coe]
        if not pr then pr = WL.petResist(cfg, 'fire', coe, 'dragonling'); DM.drgRes[coe] = pr end
        amt = amt * DM.drgResRoll(pr)                      -- the boss's resistance after Curse of the Elements, partial resists
        local sc = DM.Rdrg() * 100 < (g.spellCritPct or 0)   -- sim v267: its spells crit (5%, ASSUMED) for 1.5 x [A147]
        if sc then amt = amt * g.spellCritMult end
        deal(key, amt, sc, false)
        if fb then G.stacks = min(sp.maxStacks, st + 1); G.stackUntil = S.t + sp.stackS end
      end
      if fb then G.fbDue = S.t + DM.drgU(sp.waitMin, sp.waitMax) else G.brDue = S.t + DM.drgU(sp.waitMin, sp.waitMax) end
      DM.drgSwingAt(S.t + g.swing.every)
      DM.drgNextCast(fb)
    end
    DM.drgSwing = function(gen)                            -- one swing: its own one-roll table, Physical, the boss's armor
      local G = DM.DG
      if gen ~= G.sg or G.casting or S.t >= G.untilT - EPS then return end
      local w, r = DM.DRG.guardian.swing, row(DM.DRK)
      local roll = DM.Rdrg() * 100
      if roll < w.missPct + w.dodgePct then r.misses = r.misses + 1
      else
        r.landed = r.landed + 1
        local amt, glance = w.dmg * (1 - armorRed), roll < w.missPct + w.dodgePct + w.glancePct
        local crit = not glance and roll < w.missPct + w.dodgePct + w.glancePct + (w.critPct or 0)   -- sim v267: a crit row after the glancing blows (5%, ASSUMED) [A147]
        if glance then amt = amt * w.glanceDmgPct / 100; r.glances = r.glances + 1 end
        if crit then amt = amt * w.critMult end
        deal(DM.DRK, amt, crit, false)
      end
      DM.drgSwingAt(S.t + w.every)
    end
  end

  -- ---------- casting ----------
  -- Sim v238 (the sim's ent): the table entry a cast of key started now uses - the Nightfall rank's for a Shadow Bolt under
  -- Shadow Trance (when the build picked another rank for it), else the spell's own. Written out in both costs below.
  local function effectiveCost(key)
    local e = tbl[key]
    if e.nf ~= nil then local x = buffs.shadowTrance; if x ~= nil and x > S.t + EPS then e = e.nf end end
    local c = e.cost
    if EUREKA and eurekaAt(key, finishesAt(key)) then local red = e.costRed or 0; c = c * ((1 - red - EUREKA.costRedPct / 100) / (1 - red)) end   -- sim v294: Eureka!'s and Cataclysm's cuts add (0.80 x the base cost)
    if TRX and c > 0 then c = max(0, c - TR.costRed()) end      -- Burst of Knowledge
    return c
  end
  -- Cost if Eureka! were popped now (used to decide whether popping racials is worthwhile before this cast).
  local function discountedCost(key)
    local cd, e = racialCd, tbl[key]
    if e.nf ~= nil then local x = buffs.shadowTrance; if x ~= nil and x > S.t + EPS then e = e.nf end end
    local c = e.cost
    if cd and cd.costRedPct and (buff('eureka') or ready('racial')) then local red = e.costRed or 0; c = c * ((1 - red - cd.costRedPct / 100) / (1 - red)) end
    if TRX and c > 0 then c = max(0, c - TR.costRed()) end      -- sim v294: as effectiveCost
    return c
  end
  local function minManaCheck() if S.mana < res.minMana then res.minMana = S.mana end end

  local function startCast(key, target, fromTL, actIdx)
    local s, e = SPELLS[key], tbl[key]
    local rk = (target or 0) > 1 and xkey(target, key) or key
    local castT, gcdT = castTime(key), gcd()
    local instantTrance = (key == 'shadowBolt' or key == 'shadowBoltMax') and buff('shadowTrance')
    local nfc = instantTrance and e.nf ~= nil                   -- sim v238: cast at the build's Nightfall rank
    if nfc then e = e.nf; s = e.spell end
    local paid = effectiveCost(key)
    S.mana = S.mana - paid
    if TR.MCL and e.cost > 0 then TR.onManaCast() end   -- sim v237: a cast that costs mana (its spell's cost)
    if paid > 0 then
      if castT > EPS and s.kind ~= 'channel' then S.spendAt = S.t + castT else S.lastSpend = S.t end
    end
    -- Amplify Curse: off the GCD, next Bane of Agony +50% (its final tick value after all calculations x 1.5); 3 min cooldown.
    local castMult = 1
    -- Using it starts the 3 min cooldown; the bonus stays up (S.ampUp) until a Bane of Agony LANDS (land / landExtra clear
    -- it), so a missed Bane passes it to the next (Xn checked it in the game).
    if key == 'baneOfAgony' and tv('amplifyCurse') ~= 0 then
      if not S.ampUp and ready('amplifyCurse') and slotGate('amplifyCurse') ~= 0 then
        S.ampUp = true; cds.amplifyCurse = S.t + 180; slotUsed('amplifyCurse')
      end
      if S.ampUp then castMult = 1 + tv('amplifyCurse', 'boaPct') / 100 end
    end
    if s.shards and not (key == 'soulFire' and buff('decimation')) then S.shards = S.shards - s.shards end
    if key == 'soulFire' and buff('decimation') then buffs.decimation = nil end
    if instantTrance then buffs.shadowTrance = nil end
    -- A cooldown starts when the cast is COMPLETE, not when it begins.
    if e.cd ~= 0 then cds[key] = S.t + castT + e.cd end
    local rr = bySpell[rk] or row(rk); rr.casts = rr.casts + 1
    minManaCheck()

    S.cast = nil
    if s.kind == 'channel' then
      local r = row(key)
      local chMiss = not s.aoe and Rhit() * 100 >= DM.binHit(key, nil, TRX and TR.hitNow() or stats.hitPct) and not CHH[key]   -- sim v268: Drain Soul's Spell Pierce hit
      local chRes = not s.aoe and not chMiss and binResisted(key, nil)   -- Drain Soul is binary
      if chMiss or chRes then
        r.misses = r.misses + 1
        if chRes then r.resisted = (r.resisted or 0) + 1 end
        if fromTL then TL.turn = true end
        S.busyUntil = S.t; S.gcdReady = S.t + gcdT; r.castTime = r.castTime + gcdT; scheduleDecide(S.gcdReady)   -- sim v294: the miss costs its global cooldown
        return
      end
      r.landed = r.landed + 1
      TR.landS, TR.landCT = s, 0                          -- a channel prices as an instant (sim v209: never a stale cast time)
      -- Hellfire's cast targets you and rolls nothing (castOnSelf, sim v209): no item, set, trinket or enchant procs, no
      -- Touch of the Grave, no Judgement of Wisdom. Its ticks never did.
      if not s.castOnSelf then
        if #IFX > 0 then TR.itemOnLand(0, 0, false, s.aoe) end   -- on cast (a channel prices as an instant; sim v237: Rain of Fire's on 1 s), not on its ticks
        if #IFX > 0 and s.aoe then for ati = 2, S.multiTargets do TR.itemOnLand(ati, 0, true, true) end end   -- sim v224: Rain of Fire's cast on each enemy in its area (Kindling Stave)
        if TR.H and s.aoe then for ati = 2, S.multiTargets do TR.onAreaHits(key, ati) end end   -- sim v294: a damage proc that rolls on each enemy (Prism of Duality)
        if TR.A and s.aoe then for ati = 2, S.multiTargets do TR.onAreaCast(key) end end   -- sim v230: Draconic Infused Emblem once more per extra enemy
        touchOfTheGrave(0, key)
        jowProc(false)
      end
      inst = inst + 1
      local id = inst
      local nCh, chDur = e.ticks, s.duration
      S.channel = { key = key, inst = id, snap = makeSnap(), start = S.t, finish = S.t + chDur, ticks = nCh, tl = fromTL and true or false, idx = actIdx }
      S.pushRow({ seq = 0, t = S.t + s.tickEvery, o = 0, type = 'chanTick', key = key, inst = id, i = 0, nx = 0, n = 0, t0 = S.t, every = s.tickEvery }, nCh)
      S.busyUntil = S.t + chDur; S.gcdReady = S.t + gcdT
      r.castTime = r.castTime + chDur
      scheduleDecide(max(S.busyUntil + TR.CED, S.gcdReady))   -- the decision after its natural end
    elseif castT > EPS then
      S.busyUntil = S.t + castT; S.gcdReady = S.t + gcdT
      rr.castTime = rr.castTime + castT
      local ce = { t = S.busyUntil + (s.projectile and TRAVEL or 0), o = 1, type = 'castEnd', key = key, castMult = castMult, target = target, tl = fromTL, castT = castT, nf = nfc }
      push(ce)
      S.cast = { key = key, rk = rk, full = castT, finish = S.busyUntil, ev = ce, n = 0 }
      -- a projectile in flight took Revelation when its cast completed - checked then (revCast, sim v209)
      if TR.revTake and s.projectile and TRAVEL > EPS then push({ seq = 0, t = S.busyUntil, o = 0, type = 'revCast', cs = S.cast }) end
      scheduleDecide(max(S.busyUntil, S.gcdReady))
    else
      S.busyUntil = S.t; S.gcdReady = S.t + gcdT
      rr.castTime = rr.castTime + gcdT
      local rvt = TR.revTake and TR.revTake(key) or false   -- an instant takes Revelation when cast (sim v209)
      if s.projectile and TRAVEL > EPS then
        push({ seq = 0, t = S.t + TRAVEL, o = 1, type = 'castEnd', key = key, castMult = castMult, target = target, tl = fromTL, castT = castT, rev = rvt, nf = nfc })
      else
        TR.landCT = castT
        if not land(key, eurekaAt(key, S.t), castMult, target, rvt, nfc) and fromTL then TL.turn = true end
      end
      scheduleDecide(S.gcdReady)
    end
  end

  local function lifeTap(moving)
    if not canTap() then resHealth.blocked = resHealth.blocked + 0.1; res.idle = res.idle + 0.1; scheduleDecide(S.t + 0.1); return end
    loseHealth(HL.tapHp(), 'tap')
    local gain = (SPELLS.lifeTap.manaBase + stats.spi + (TRX and TR.spi() or 0)) * DM.TAP
    local before = S.mana
    S.mana = min(stats.maxMana, S.mana + gain)
    res.lifeTaps = res.lifeTaps + 1; res.manaFromTaps = res.manaFromTaps + (S.mana - before)
    S.tapMana = S.tapMana + (S.mana - before)
    local r = row('lifeTap'); r.casts = r.casts + 1
    S.busyUntil = S.t; S.gcdReady = S.t + gcd()
    res.tapTime = (res.tapTime or 0) + gcd()
    if moving then res.movingTaps = (res.movingTaps or 0) + 1 end
    if P and tv('demonicEnergies') ~= 0 then             -- sim v307: its share of the whole tap, also of what your full mana bar wasted
      petRegen(); P.mana = min(P.maxMana, P.mana + gain * tv('demonicEnergies', 'tapPct') / 100)
      DM.petWake()
    end
    scheduleDecide(S.gcdReady)
  end
  -- Sim v248 (Soul Harvesting): Drain Soul on the dying add - true = the decision is taken.
  if DM.SH then
    DM.harvestCast = function()
      local cost = effectiveCost('drainSoul')
      if S.mana < cost then
        if stats.maxMana < cost then DM.SH.next = huge; return false end
        lifeTap(); return true                           -- Life Tap first, the add waits
      end
      repeat DM.SH.next = DM.SH.next + DM.SH.every until not (DM.SH.next <= S.t + EPS)   -- adds that died while you were busy are not caught up
      local g = gcd()
      S.mana = S.mana - cost
      if TR.MCL and tbl.drainSoul.cost > 0 then TR.onManaCast() end   -- a cast that costs mana
      if cost > 0 then S.lastSpend = S.t end             -- 5-second rule: a channel spends when it starts
      local r = row('drainSoul'); r.casts = r.casts + 1; r.castTime = r.castTime + g; res.harvestCasts = res.harvestCasts + 1
      minManaCheck()
      S.busyUntil = S.t + g; S.gcdReady = S.t + g
      push({ seq = 0, t = S.t + g, o = 0, type = 'soulHarvest' })  -- the add dies (before the next decision)
      scheduleDecide(S.gcdReady)
      return true
    end
  end

  -- ---------- pet actor ----------
  local petGen = 0
  local function makePet(key)
    if not key or not cfg.options.includePetDamage then return nil end
    local pc = cfg.pets[key]
    petGen = petGen + 1
    local p = { key = key, c = pc, maxMana = pc.mana * (1 + tv('felVitality', 'manaPct') / 100), lastRegen = S.t, lashReady = 0, gen = petGen }
    local ra, te = 0, S.pre.trEq                                -- Pimgib's Collar: mana per 5 s for the imp
    for i = 1, #te do local q = te[i]; ra = ra + ((q.petMp5 ~= 0 and (not q.pet or q.pet == key)) and q.petMp5 / 5 or 0) end
    p.regenAdd = ra
    -- mana a second (sim v209): mp5PerOwnerInt x your Intellect as MP5, all the time; the Felhunter keeps manaRegen
    p.regen = (pc.mp5PerOwnerInt ~= nil and pc.mp5PerOwnerInt * stats.int / 5 or (pc.manaRegen or 0)) + p.regenAdd
    res.petRegen = p.regen                                      -- of the last demon summoned (checks)
    p.mana = p.maxMana
    p.fsUntil = 0                                               -- sim v248: Fire Shield on the tank until (DM.FS)
    return p
  end
  P = makePet(build.pet)
  petRegen = function() P.mana = min(P.maxMana, P.mana + P.regen * (S.t - P.lastRegen)); P.lastRegen = S.t end
  S.petManaPct = function() if not P then return 100 end; petRegen(); return 100 * P.mana / P.maxMana end
  S.petSpellCost = function() return (P and P.c.spell) and P.c.spell.cost or huge end
  S.petMana = function() if not P then return huge end; petRegen(); return P.mana end
  -- The mana the rest of the fight needs at the rate it has gone down so far (Life Tap's own mana left out); the first
  -- 6 s have no rate yet (the opening DoTs): everything counts as needed.
  S.manaStart = stats.maxMana; S.tapMana = 0
  S.manaNeedLeft = function() if S.t < 6 then return huge end; return max(0, (S.manaStart - S.mana + S.tapMana) / S.t) * S.remaining end
  S.tapGain = function() return (SPELLS.lifeTap.manaBase + stats.spi + (TRX and TR.spi() or 0)) * DM.TAP end
  S.maxMana = stats.maxMana
  local petAct, petSpellHit, petSwing
  do
  local UNHOLY, MASTER = 1 + tv('unholyPower', 'petDmgPct') / 100, 1 + tv('masterDemonologist', 'schoolPct') / 100
  local CMD = racialOf(race, 'petDmgPct')                       -- Command (Orc): the demon deals 5% more, all of it
  CMD = CMD and 1 + CMD.value / 100
  local function petMult(school)
    local m = UNHOLY * stats.mult.all
    if CMD then m = m * CMD end
    if NTRK > 0 then m = m * TR.pet() end                       -- The Black Book
    if (build.pet == 'succubus' and school == 'shadow') or (build.pet == 'imp' and school == 'fire') then m = m * MASTER end
    if school ~= 'physical' then
      local e = buffs.coe
      if e ~= nil and e > S.t + EPS then m = m * (1 + coePct / 100) end
    end
    return m
  end
  local function warlockSpNow()
    local sp = stats.sp + ((spPot and buff('spPotion')) and spPot.spPotion.sp or 0)
    if TRX then sp = sp + TR.sp(nil) end
    if FURY and buff('bloodFury') then return sp * (1 + FURY / 100) end
    return sp
  end
  -- What a demon takes its tenth (and its attack power) from (sim v209): your school total - generic + the better of your
  -- Shadow / Fire spell power (cfg.petSchoolSp; false: generic only), live.
  local SC_SHADOW, SC_FIRE = { school = 'shadow' }, { school = 'fire' }
  local function petOwnerSp()
    if cfg.petSchoolSp == false then return warlockSpNow() end
    local trs0 = TRX and TR.sp(nil) or 0
    local best = max(0, (stats.schoolSp.shadow or 0) + (TRX and TR.sp(SC_SHADOW) - trs0 or 0))
    best = max(best, (stats.schoolSp.fire or 0) + (TRX and TR.sp(SC_FIRE) - trs0 or 0))
    local v = stats.sp + best + potSp() + trs0
    if FURY and buff('bloodFury') then return v * (1 + FURY / 100) end
    return v
  end
  local function petSp() return petOwnerSp() * (cfg.petSpPct ~= nil and cfg.petSpPct or 100) / 100 + (stats.dkSp or 0) end
  -- The demon's crit (sim v209, cfg.petCrit): fromOwner false (live) = its own + your gear's crit (stats.gearCritPct);
  -- true = your spell crit. melee: its own melee crit.
  local PCRIT = cfg.petCrit or { fromOwner = true, ownMeleePct = 0, ownSpellPct = 0 }
  local function petCritPct(melee)
    -- Sim v294: your temporary crit reaches it too - not a debuff for your spells on the target (ti 2), nor crit of one kind of spell.
    if PCRIT.fromOwner then return stats.critPct + (TRX and TR.crit(nil, 2) or 0) end
    return (melee and PCRIT.ownMeleePct or PCRIT.ownSpellPct) + (stats.gearCritPct or 0)
  end
  -- A demon's spell against the boss's resistance after Curse of the Elements (no Spell Pierce / Penetration of yours;
  -- sim v205). Rpet rolls only while resistance is left, so the dice stay as they were when it is 0.
  local petResCache = { [true] = {}, [false] = {} }              -- [curse up?][spell] (a spell's school is the same all fight)
  local function petRes(school, pk)
    local coe = buff('coe')
    if pk == 'brand' then pk = school end                    -- Fire with the Imp, Shadow with the others: a pet swap changes it
    local pr = petResCache[coe][pk]
    if not pr then pr = WL.petResist(cfg, school, coe, pk); petResCache[coe][pk] = pr end
    return pr
  end
  local function petResRoll(pr)
    local d = pr.dist
    local n = #d
    if n < 2 and d[1].pct == 0 then return 1 end              -- a single 75% step still counts (sim v207)
    local x, acc = Rpet(), 0
    for i = 1, n do acc = acc + d[i].p; if x < acc or i == n then return 1 + d[i].pct / 100 end end
    return 1
  end
  -- Demonic Brand: a landed pet attack on a branded target spends a charge and adds bonus damage.
  local function brandProc()
    if not buff('brand') or not ((S.brandCharges or 0) > 0) then return end
    S.brandCharges = S.brandCharges - 1
    local db, school = cfg.demonicBrand, build.pet == 'imp' and 'fire' or 'shadow'
    local m = petMult(school)
    -- Sim v237: Blood Fury multiplies the Shadow-only part as well (before: warlockSpNow() + Shadow spell power unscaled)
    local bsp = stats.sp + (stats.schoolSp.shadow or 0) + potSp() + (TRX and TR.sp(SC_SHADOW) or 0)   -- sim v294: a trinket's Shadow-only spell power too
    if FURY and buff('bloodFury') then bsp = bsp * (1 + FURY / 100) end
    if DM.DRG and school == 'fire' then bsp = bsp + DM.drgStacks() * DM.FBK end   -- sim v250: Flame Buffet's stacks count as spell power of its school
    local amt = ((db.baseMin + db.baseMax) / 2 + db.shadowSpCoef * bsp) * m
    amt = amt * petResRoll(petRes(school, 'brand'))            -- partial resists
    deal('pet:brand', amt, false, false)
    local r = row('pet:brand'); r.casts = r.casts + 1
  end
  petSpellHit = function(sp)
    local key = sp.rowKey
    if not key then key = 'pet:' .. sp.key; sp.rowKey = key end
    local r = bySpell[key] or row(key)
    r.casts = r.casts + 1
    if Rpet() * 100 >= (TRX and TR.hitNow() or stats.hitPct) and not CHH[key] then r.misses = r.misses + 1; return end
    local ppr = petRes(sp.school, sp.key)                       -- the boss's resistance, none of your Pierce
    if ppr.landP < 1 and not CHH[key] and Rpet() >= ppr.landP then r.misses = r.misses + 1; r.resisted = (r.resisted or 0) + 1; return end   -- Firebolt is binary
    r.landed = r.landed + 1
    jowProc(true)
    local base = sp.base * (sp.key == 'lashOfPain' and 1 + tv('improvedSayaad', 'lashPct') / 100 or 1)
    local amt = (base + sp.coef * petSp()) * petMult(sp.school)
    if sp.key == 'firebolt' then amt = amt * (1 + tv('improvedImp', 'firebolt') / 100) end
    if DM.DRG and sp.school == 'fire' then amt = amt + DM.fbAdd(sp.coef) end   -- sim v250: Flame Buffet's stacks at the spell's coefficient
    amt = amt * petResRoll(ppr)                                 -- Lash of Pain: partial resists
    local cx = Rpet() * 100
    local crit = CHC[key] or cx < petCritPct(false)             -- the demon's spell crit (sim v209, cfg.petCrit)
    if crit then amt = amt * cb.critMultiplier end
    deal(key, amt, crit, false)
    brandProc()
  end
  -- Sim v294: a demon out of mana waits for its regeneration, and mana that comes meanwhile (your Life Tap with Demonic Energies,
  -- Judgement of Wisdom) shortens the wait.
  DM.petSleep = function(cost, wait)
    res.petOomTime = res.petOomTime + min(wait, dur - S.t)
    P.oomEv = { seq = 0, t = S.t + wait, o = 2, type = 'petAct', gen = P.gen }; P.oomCost = cost; push(P.oomEv)
  end
  DM.petWake = function()
    local o = P.oomEv
    if not o or o.gen ~= P.gen or not (o.t > S.t + EPS) then return end
    local wait = P.mana + 1e-6 >= P.oomCost and 0 or P.regen > 0 and (P.oomCost - P.mana) / P.regen or dur
    if not (S.t + wait < o.t - EPS) then return end
    res.petOomTime = res.petOomTime - (min(o.t, dur) - min(S.t, dur))
    o.gen = -1; DM.petSleep(P.oomCost, wait)                    -- gen -1: the old event does nothing
  end
  petAct = function()
    if not P or not P.c.spell or S.t >= dur - EPS then return end
    local step = WL.petStepAt(S.t)                        -- sim v307: only on a step of 0.81 s
    if step > S.t + 1e-6 then push({ seq = 0, t = step, o = 2, type = 'petAct', gen = P.gen }); return end
    petRegen()
    if DM.FS and P.key == 'imp' and P.fsUntil <= S.t + EPS and DM.fireShieldCast() then return end   -- sim v248
    local sp = P.c.spell
    local hasCd = sp.cd and sp.cd ~= 0
    if hasCd and P.lashReady > S.t + EPS then push({ seq = 0, t = P.lashReady, o = 2, type = 'petAct', gen = P.gen }); return end
    if P.mana + 1e-6 < sp.cost then
      local wait = P.regen > 0 and max(0.1, (sp.cost - P.mana) / P.regen) or dur   -- its own regen (with Pimgib's Collar)
      DM.petSleep(sp.cost, wait); return
    end
    P.mana = P.mana - sp.cost
    if hasCd then P.lashReady = S.t + sp.cd end
    if sp.cast and sp.cast ~= 0 then                   -- sim v268, v302: / your haste factor (haste, Berserking, world buff)
      local pct = sp.cast / S.hasteFactor()
      push({ seq = 0, t = S.t + pct + (sp.projectile and TRAVEL or 0), o = 1, type = 'petLand', gen = P.gen })
      push({ seq = 0, t = S.t + pct, o = 2, type = 'petAct', gen = P.gen })
    else
      petSpellHit(sp)
      push({ seq = 0, t = (P.lashReady ~= 0 and P.lashReady) or (S.t + 1.5), o = 2, type = 'petAct', gen = P.gen })
    end
  end
  local function petMeleeAttack(rk, roll)       -- one swing; true if it landed
    local m, r, tb = P.c.melee, bySpell[rk] or row(rk), cb.petMelee
    r.casts = r.casts + 1
    local hitBonus = WL.petMeleeHit(stats, cb) + (TRX and TR.hitPct() * (tb.hitFromSpell ~= nil and tb.hitFromSpell or 1) or 0)   -- sim v294: + temporary hit; her melee hit: 8/17 of your spell hit, all of it counts
    local miss, dodge = max(0, tb.missPct - hitBonus), tb.dodgePct
    local critCh = max(0, (m.critPct or 0) + (m.inheritSpellCrit and petCritPct(true) or 0) - tb.critSuppressionPct)   -- the demon's crit (cfg.petCrit)
    if CHH[rk] then miss = 0; dodge = 0 end                   -- cheat mode: every swing lands (glancing blows stay)
    if CHC[rk] then critCh = 100 end                            -- ... and every one that is not a glancing blow crits
    if roll >= miss + dodge then
      r.landed = r.landed + 1
      jowProc(true)
      local dps = m.baseDps + m.apPerSp * petOwnerSp() / m.apPerDps   -- your school total (sim v209)
      local amt = dps * m.swing * (1 - armorRed) * petMult('physical') * (m.dmgPct ~= nil and m.dmgPct / 100 or 1)   -- the Voidwalker's melee halved
      local glance = roll < miss + dodge + tb.glancePct
      local crit = not glance and (CHC[rk] or roll < miss + dodge + tb.glancePct + critCh)
      if glance then amt = amt * (tb.glanceDmgPct / 100); r.glances = r.glances + 1 end
      if crit then amt = amt * 2 end
      deal(rk, amt, crit, false)
      brandProc()
      return true
    end
    r.misses = r.misses + 1
    return false
  end
  petSwing = function()
    if S.t >= dur - EPS then return end
    petMeleeAttack('pet:melee', Rpet() * 100)
    push({ seq = 0, t = S.t + P.c.melee.swing / DM.petSwingSpeed(), o = 0, type = 'petSwing', gen = P.gen })   -- sim v268, v302: / your attack haste, Berserking and world buff
  end
  -- ---------- the Imp's Fire Shield on the tank (sim v248) ----------
  -- With fight.fireShield on, the tank (in your group) wears your Imp's Fire Shield while the Imp is out. The boss lands a
  -- melee hit on the tank every fight.tankHitEvery s (the first at a random moment of the first interval; own random stream
  -- DM.Rtank), and each hit while the shield is up deals its Fire damage to the boss: cfg.pets.imp.fireShield.dmg x (1 +
  -- Improved Imp) x the demon's multipliers (petMult), partially resisted like Demonic Brand. No spell power, no hit roll, no
  -- crit; not copied by Bane of Havoc, spends no Demonic Brand charge. Up from the pull (cast before it) for its duration;
  -- then the Imp casts it again before its next Firebolt (its mana, one GCD). An Imp summoned mid-fight casts it first.
  local FS = (fight.fireShield and (fight.tankHitEvery or 0) > 0 and cfg.pets.imp and cfg.pets.imp.fireShield) and cfg.pets.imp.fireShield or nil
  DM.FS = FS
  if FS then
    DM.FS_EVERY = tonumber(fight.tankHitEvery); DM.Rtank = makeRng(xorSeed(seed0, 0x5BD1E995))
    local FS_K = 1 + tv('improvedImp', 'fireShield') / 100
    if P and P.key == 'imp' then P.fsUntil = FS.duration end    -- cast before the pull
    DM.fireShieldCast = function()                               -- true if the Imp's next action is taken care of
      petRegen()
      if P.mana < FS.cost then                                    -- waits for the mana, as for a Firebolt
        local w = P.regen > 0 and max(0.1, (FS.cost - P.mana) / P.regen) or dur
        DM.petSleep(FS.cost, w); return true
      end
      P.mana = P.mana - FS.cost; P.fsUntil = S.t + FS.duration
      res.fireShieldCasts = (res.fireShieldCasts or 0) + 1        -- casts in the fight (the one before the pull not counted)
      push({ seq = 0, t = S.t + FS.gcd, o = 2, type = 'petAct', gen = P.gen })
      return true
    end
    local function fsResRoll(pr)                                  -- petResRoll on the shield's own stream
      local d = pr.dist
      local n = #d
      if n < 2 and d[1].pct == 0 then return 1 end
      local x, acc = DM.Rtank(), 0
      for i = 1, n do acc = acc + d[i].p; if x < acc or i == n then return 1 + d[i].pct / 100 end end
      return 1
    end
    DM.tankHit = function()
      if not P or P.key ~= 'imp' or not (P.fsUntil > S.t + EPS) then return end
      local amt = FS.dmg * FS_K * petMult(FS.school)
      local fm = fsResRoll(petRes(FS.school, 'fireShield')); amt = amt * fm
      local r = row('pet:fireShield'); r.casts = r.casts + 1; r.landed = r.landed + 1
      deal('pet:fireShield', amt, false, false)
    end
  end
  end

  -- ---------- mid-fight pet swap ----------
  local PS = cfg.petSwap or nil
  S.swapped = false
  S.canSwap = function(to)
    local gs = slotGate('petSwap')
    return PS ~= nil and not S.swapped and build.pet ~= nil and build.pet ~= to
      and (gs == 1 or (gs == 2 and not (ACT_TL and ACT_TL.petSwap) and S.targetHpPct < executePct))
      and tv('felDomination') > 0 and tv('demonicSacrifice') > 0 and tv('demonicPact') > 0 and ready('felDomination')
  end
  local finishSummon, doSwap
  do
  local function summonCost(to)
    local ms = tv('masterSummoner')
    local red = PS.felDom.costRedPct + (ms ~= 0 and PS.masterSummoner.costRedPct[ms] or 0)
    return WL.WARLOCK_BASE_60.mana * PS.summonCostPctBase[to] / 100 * max(0, 1 - red / 100)
  end
  local function summonCast()
    local ms = tv('masterSummoner')
    return max(0, PS.summonCast - PS.felDom.castRed - (ms ~= 0 and PS.masterSummoner.castRed[ms] or 0))
  end
  local function rebuild(b)
    build = b; S.build = b
    stats = WL.computeStats(b, raceKey, cfg); tbl = WL.buildSpellTable(b, stats, cfg)
    hasteBase = (1 + stats.hastePct / 100) * (stats.speedMult or 1)   -- sim v268: x speedMult
    DM.PF0 = (1 + stats.attackHastePct / 100) * (stats.speedMult or 1); DM.PF1 = DM.PF0 * (BERSERK and 1 + BERSERK / 100 or 1)
    S.maxMana = stats.maxMana; S.mana = min(S.mana, stats.maxMana)
  end
  finishSummon = function(to)
    local nb = copy(build); nb.pet = to; rebuild(nb)
    P = makePet(to)
    if P and P.c.spell then push({ seq = 0, t = S.t, o = 2, type = 'petAct', gen = P.gen }) end
    if P and P.c.melee then push({ seq = 0, t = S.t, o = 0, type = 'petSwing', gen = P.gen }) end
    DM.petBack()                                         -- sim v248: full health, its utility spells
  end
  DM.rebuild = rebuild
  doSwap = function(to)
    local cost = summonCost(to)
    if S.mana < cost then lifeTap(); return end
    local from, nb = build.pet, copy(build)
    S.swapped = true; res.swapAt = S.t; slotUsed('petSwap')
    nb.sacrifice = from; nb.pet = nil; P = nil; rebuild(nb)
    cds.felDomination = S.t + PS.felDom.cd
    S.mana = S.mana - cost; minManaCheck()
    if TR.MCL and cost > 0 then TR.onManaCast() end        -- sim v237: a summon costs mana
    if cost > 0 then S.lastSpend = S.t end
    local castT, gcdT = summonCast() / hasteFactor(), gcd()
    S.busyUntil = S.t + castT; S.gcdReady = S.t + gcdT
    if castT > EPS then push({ seq = 0, t = S.busyUntil, o = 1, type = 'summonEnd', to = to })
    else finishSummon(to) end
    scheduleDecide(max(S.busyUntil, S.gcdReady))
  end
  end

  -- ---------- demon health and demon abilities (sim v248) ----------
  -- Health: a demon starts with WL.petMaxHealth ((base + perOwnerSta x your Stamina) x (1 + Fel Vitality)). It loses health
  -- to fight.petDmgTaken a second (one hit a second from 1 s; Master Demonologist's Voidwalker part lowers it) and to Soul
  -- Link's share of the damage you take (your Hellfire, Demonic Rune and Goblin Sapper, before Molten Skin; the Felhunter's
  -- Master Demonologist part lowers it). Demonic Energies heals it for 8 / 15% of all damage you deal (not the demon's own,
  -- not Bane of Havoc's copy), Health Funnel and Devour Magic heal it too. At 0 health it dies: its attacks end and the build
  -- is rebuilt without a demon (as at a pet swap's sacrifice). fight.petResummon: it is summoned again at your next decision -
  -- the summon of the mid-fight pet swap (10 s cast, - 5.5 s and half the mana with Fel Domination when it is ready, - Master
  -- Summoner), only if that cast ends at least 1 s before the boss dies. A summoned demon comes with full health and mana.
  -- Utility spells on autocast (each off unless its setting is on): Voidwalker Torment / Suffering (threat for the demon),
  -- Sacrifice below fight.petSacrificeBelow % health (a shield on you; the Voidwalker dies), Felhunter Tainted Blood / Spell
  -- Lock (counted) and Devour Magic (fight.petDevourPerMin effects to devour), Succubus Soothing Kiss (lowers her threat).
  -- Each costs the demon's mana; none changes the demon's damage. Cast as soon as ready and affordable, besides its attacks.
  -- (A function of its own, called once: its names do not count against the fight function's 200 locals.)
  DM.initDemon = function()
  local PH, PA, FT = cfg.petHealth, cfg.petAbilities or {}, fight
  local PDT = (PH and (FT.petDmgTaken or 0) > 0) and tonumber(FT.petDmgTaken) or 0
  DM.PDT = PDT
  local RESUMMON = FT.petResummon ~= false and PS ~= nil and WL.WARLOCK_BASE_60 ~= nil
  local PEN = tv('demonicEnergies', 'healPct') / 100                -- Demonic Energies' heal share
  DM.PEN = PEN
  local SAC_BELOW = (FT.petSacrificeBelow or 0) > 0 and min(100, tonumber(FT.petSacrificeBelow)) or 0
  local DEVOUR = (FT.petDevourPerMin or 0) > 0 and 60 / FT.petDevourPerMin or 0   -- seconds between two effects to devour
  DM.DEVOUR = DEVOUR
  local IVW, IFH, IKISS = 1 + tv('improvedVoidwalker', 'effectPct') / 100, 1 + tv('improvedFelhunter', 'effectPct') / 100, 1 + tv('improvedSayaad', 'kissPct') / 100
  local HFN = SPELLS.healthFunnel
  local IHF = { heal = 1 + tv('improvedHealthFunnel', 'healPct') / 100, cost = 1 - tv('improvedHealthFunnel', 'costRedPct') / 100,
    threat = 1 - tv('improvedHealthFunnel', 'threatRedPct') / 100, any = tv('improvedHealthFunnel') > 0 }
  local PDEAD_AT = nil
  DM.PDOWN = nil; DM.SHIELD = nil; DM.devourDue = 0
  local ph = { max = 0, min = huge, finish = 0, taken = 0, link = 0, energies = 0, funnel = 0, devour = 0, deaths = 0, sacrifices = 0, firstDeath = nil,
    resummons = 0, deadTime = 0, absorbed = 0, pushShielded = 0, threat = 0 }
  res.petHealth = ph; DM.ph = ph
  local UT = { imp = {}, succubus = {}, felhunter = {}, voidwalker = {} }
  if FT.petTaunt and PA.torment then UT.voidwalker[#UT.voidwalker + 1] = { k = 'torment', a = PA.torment } end
  if FT.petTaunt and PA.suffering then UT.voidwalker[#UT.voidwalker + 1] = { k = 'suffering', a = PA.suffering } end
  if FT.petTaintedBlood and PA.taintedBlood then UT.felhunter[#UT.felhunter + 1] = { k = 'taintedBlood', a = PA.taintedBlood, cd = PA.taintedBlood.duration } end   -- kept up
  if DEVOUR ~= 0 and PA.devourMagic then UT.felhunter[#UT.felhunter + 1] = { k = 'devourMagic', a = PA.devourMagic, need = function() return DM.devourDue > 0 end } end
  if FT.petSpellLock and PA.spellLock then UT.felhunter[#UT.felhunter + 1] = { k = 'spellLock', a = PA.spellLock, cd = max(0, PA.spellLock.cd - tv('improvedFelhunter', 'spellLockCdRed')) } end
  if FT.petSoothingKiss and PA.soothingKiss then UT.succubus[#UT.succubus + 1] = { k = 'soothingKiss', a = PA.soothingKiss } end
  -- Exposed to rotation conditions: the demon's health in % of its maximum (0 without a demon).
  S.petHpPct = function() return (P and P.maxHp > 0) and 100 * P.hp / P.maxHp or 0 end
  local function petHpInit(p) p.maxHp = WL.petMaxHealth(cfg, p.key, stats, build); p.hp = p.maxHp; p.hurt = false; p.ucd = {}; p.utok = 0; if ph.max == 0 then ph.max = p.maxHp end end
  local function petUtilAt(t)
    if not P or not UT[P.key] or #UT[P.key] == 0 or t >= dur - EPS then return end
    P.utok = P.utok + 1
    push({ seq = 0, t = t, o = 2, type = 'petUtil', inst = P.utok, gen = P.gen })
  end
  DM.petUtilAt = petUtilAt
  DM.petStart = function()                               -- before the first event
    if P then petHpInit(P) end
    if PDT ~= 0 then push({ seq = 0, t = 1, o = 0, type = 'petHurt' }) end
    if DEVOUR ~= 0 then push({ seq = 0, t = DEVOUR, o = 0, type = 'petMagic' }) end
    petUtilAt(0)
  end
  DM.petBack = function()                                -- a demon was summoned (pet swap or resummon)
    if PDEAD_AT ~= nil then ph.deadTime = ph.deadTime + (S.t - PDEAD_AT); PDEAD_AT = nil end
    if P then petHpInit(P); petUtilAt(S.t) end
  end
  local function petHeal(amt, src)
    if not P or not (P.hp < P.maxHp) or not (amt > 0) then return 0 end
    local b = P.hp
    P.hp = min(P.maxHp, P.hp + amt); ph[src] = ph[src] + (P.hp - b)
    return P.hp - b
  end
  DM.energies = function(amount) if P ~= nil and P.hp < P.maxHp then petHeal(amount * PEN, 'energies') end end
  local funnelStop
  local function petDie(sac)
    local from = P.key
    P.hp = 0
    if sac then ph.sacrifices = ph.sacrifices + 1 else ph.deaths = ph.deaths + 1; if ph.firstDeath == nil then ph.firstDeath = S.t end end
    if S.channel and S.channel.key == 'healthFunnel' then funnelStop('dead') end
    P = nil; PDEAD_AT = S.t
    local nb = copy(build); nb.pet = nil; DM.rebuild(nb)   -- Soul Link, Demonic Knowledge, Master Demonologist end
    if RESUMMON then DM.PDOWN = from end
  end
  -- Voidwalker Sacrifice: the shield absorbs damage you take (loseHealth 'self') and stops pushback while it holds.
  local function petSacrifice()
    local a = PA.sacrifice
    DM.SHIELD = { left = a.absorb * IVW, untilT = S.t + a.duration }
    local r = row('pet:sacrifice'); r.casts = r.casts + 1
    petDie(true)
  end
  local function shieldUp() local s = DM.SHIELD; return s ~= nil and s.left > EPS and s.untilT > S.t + EPS end
  DM.shieldUp = shieldUp
  DM.shieldAbsorb = function(amt)
    if not shieldUp() then return amt end
    local x = min(amt, DM.SHIELD.left)
    DM.SHIELD.left = DM.SHIELD.left - x; ph.absorbed = ph.absorbed + x
    return amt - x
  end
  local function petHurt(amt, src)                       -- src: 'taken' (fight setting) | 'link' (Soul Link)
    if not P or not (P.maxHp > 0) or not (amt > 0) then return end
    P.hp = P.hp - amt; ph[src] = ph[src] + amt; P.hurt = true
    if P.hp < ph.min then ph.min = max(0, P.hp) end
    if P.hp <= 0 then petDie(false); return end
    if SAC_BELOW ~= 0 and P.key == 'voidwalker' and PA.sacrifice and P.hp < P.maxHp * SAC_BELOW / 100 then petSacrifice() end
  end
  DM.petHurt = petHurt
  -- Soul Link: "30% of all damage taken by the caster is taken by your ... Demon instead" - `taken` is what you took after
  -- Molten Skin and Soul Link (selfTakenMult); the demon takes the raw damage x 30%.
  DM.petLink = function(taken)
    if not P or not stats.petActive or not (tv('soulLink') > 0) or not (taken > 0) then return end
    local amt = taken / selfTakenMult() * tv('soulLink', 'toPetPct') / 100
    if P.key == 'felhunter' then amt = amt * (1 - tv('masterDemonologist', 'schoolPct') / 100) end   -- Magic damage taken -2 ... 10%
    petHurt(amt, 'link')
  end
  -- Resummon (decide): true when it acted (the summon, or a Life Tap for its mana).
  DM.resummonStep = function()
    if not DM.PDOWN or S.t >= dur - EPS then return false end
    local to, fd, ms = DM.PDOWN, tv('felDomination') > 0 and ready('felDomination'), tv('masterSummoner')
    local red = (fd and PS.felDom.costRedPct or 0) + (ms ~= 0 and PS.masterSummoner.costRedPct[ms] or 0)
    local cost = WL.WARLOCK_BASE_60.mana * (PS.summonCostPctBase[to] or 100) / 100 * max(0, 1 - red / 100)
    local castT = max(0, PS.summonCast - (fd and PS.felDom.castRed or 0) - (ms ~= 0 and PS.masterSummoner.castRed[ms] or 0)) / hasteFactor()
    if S.t + castT > dur - 1 then DM.PDOWN = nil; return false end   -- the boss dies first: no summon
    if MV and castT > EPS and (isMoving(S.t) or S.t + castT > (floor((S.t + EPS) / MV.every) + 1) * MV.every + EPS) then return false end   -- moving: later
    if S.mana < cost then if not canTap() then return false end; lifeTap(); return true end
    DM.PDOWN = nil; ph.resummons = ph.resummons + 1
    if fd then cds.felDomination = S.t + PS.felDom.cd end
    S.mana = S.mana - cost; minManaCheck()
    if TR.MCL and cost > 0 then TR.onManaCast() end
    if cost > 0 then S.lastSpend = S.t end
    local gcdT = gcd()
    S.busyUntil = S.t + castT; S.gcdReady = S.t + gcdT
    if castT > EPS then push({ seq = 0, t = S.busyUntil, o = 1, type = 'summonEnd', to = to })
    else finishSummon(to) end
    scheduleDecide(max(S.busyUntil, S.gcdReady))
    return true
  end
  -- Health Funnel: a channel that heals the demon every tick and costs you health - healthCost when it starts, healthPerTick
  -- at every tick (both x (1 - Improved Health Funnel's cut)); the heal x (1 + its bonus). Without Improved Health Funnel it
  -- cannot be cast on a demon at full health. Started only when the whole channel is affordable (counting the heals due
  -- during it); it stops at a tick when the demon is full, when you could not pay the next tick, or when the demon dies.
  -- A channel: no Spirit regeneration while it runs, hits push it back; not cut for spells higher in the priority.
  -- Threat: healing threat (half the health healed) x threatPct x (1 - Improved Health Funnel's threat cut) x your threat factors.
  DM.funnelOk = function()
    if not P or not (P.maxHp > 0) or not HFN or not tbl.healthFunnel then return false end
    if not IHF.any and P.hp >= P.maxHp - EPS then return false end
    if not canCastNow('healthFunnel') then return false end
    local n = round(HFN.duration / HFN.tickEvery)
    return S.health + healsDue(S.t + HFN.duration) > (HFN.healthCost + HFN.healthPerTick * n) * IHF.cost
  end
  DM.startFunnel = function(idx)
    local up, gcdT = HFN.healthCost * IHF.cost, gcd()
    inst = inst + 1
    local id, n, r = inst, round(HFN.duration / HFN.tickEvery), row('healthFunnel')
    loseHealth(up, 'funnel')
    r.casts = r.casts + 1; r.landed = r.landed + 1; r.castTime = r.castTime + HFN.duration
    S.cast = nil
    S.channel = { key = 'healthFunnel', inst = id, start = S.t, finish = S.t + HFN.duration, ticks = n, tl = false, idx = idx, funnel = true }
    for i = 1, n do push({ seq = 0, t = S.t + i * HFN.tickEvery, o = 0, type = 'funnelTick', key = 'healthFunnel', inst = id, i = i - 1 }) end
    S.busyUntil = S.t + HFN.duration; S.gcdReady = S.t + gcdT
    scheduleDecide(max(S.busyUntil + TR.CED, S.gcdReady))
  end
  DM.funnelTick = function(ev)
    local c = S.channel
    if not c or c.inst ~= ev.inst or ev.t > c.finish + EPS then return end   -- stopped, or cut by pushback
    local per = HFN.healthPerTick * IHF.cost
    if not P then funnelStop('dead'); return end
    if S.health <= per then funnelStop('health'); return end
    loseHealth(per, 'funnel')
    local got = petHeal(HFN.healTick * IHF.heal, 'funnel')
    local th, r = got * 0.5 * HFN.threatPct / 100 * IHF.threat * THREAT_ALL, row('healthFunnel')
    r.ticks = r.ticks + 1; r.threat = r.threat + th; res.threat = res.threat + th
    if ev.i == c.ticks - 1 then TR.noteChanEnd(S.t); S.channel = nil; return end
    if P.hp >= P.maxHp - EPS then funnelStop('full') end
  end
  funnelStop = function(why)
    local c = S.channel
    S.channel = nil
    local r = row('healthFunnel'); r.castTime = r.castTime - max(0, c.finish - S.t)
    S.busyUntil = S.t
    scheduleDecide(max(S.t, S.gcdReady))
  end
  -- Utility autocasts: one pending check per demon (utok), at the next moment one of them is ready / affordable.
  local function utilEffect(k, a)
    local r = row('pet:' .. k)
    r.casts = r.casts + 1; r.landed = r.landed + 1
    if k == 'torment' or k == 'suffering' then ph.threat = ph.threat + a.threat * IVW
    elseif k == 'soothingKiss' then ph.threat = max(0, ph.threat + a.threat * IKISS)
    elseif k == 'devourMagic' then DM.devourDue = DM.devourDue - 1; petHeal(a.heal * IFH, 'devour') end
  end
  DM.petUtil = function()
    if not P or S.t >= dur - EPS then return end
    local list, nxt = UT[P.key], huge
    petRegen()
    for i = 1, #list do
      local u = list[i]
      local a, rdy = u.a, P.ucd[u.k] or 0
      if rdy > S.t + EPS then nxt = min(nxt, rdy)
      elseif not (u.need and not u.need()) then          -- Devour Magic: woken by the next effect
        if P.mana < (a.cost or 0) then nxt = min(nxt, S.t + (P.regen > 0 and max(0.1, ((a.cost or 0) - P.mana) / P.regen) or dur))
        else
          P.mana = P.mana - (a.cost or 0); P.ucd[u.k] = S.t + (u.cd ~= nil and u.cd or a.cd or 0)
          utilEffect(u.k, a)
          nxt = min(nxt, max(P.ucd[u.k], S.t + 0.1))
        end
      end
    end
    if nxt < dur - EPS then petUtilAt(nxt) end
  end
  DM.petHealthEnd = function()                           -- after the last event
    if P and P.maxHp and P.maxHp > 0 then ph.finish = P.hp end
    if ph.min == huge then ph.min = P and P.maxHp or 0 end
    if PDEAD_AT ~= nil then ph.deadTime = ph.deadTime + max(0, dur - PDEAD_AT) end
  end
  end
  DM.initDemon()

  -- ---------- end-of-fight DoT check ----------
  do                                                     -- (a block: these names are only needed in here)
  local DOT_END = not (cfg.options and cfg.options.dotEndCheck == false)
  local function expVuln(school, ti, periodic, sk)             -- with the spell's resist rule (a binary spell's land chance)
    local pr = resProfile(school, ti, periodic, sk)
    local a = 0
    for i = 1, #pr.dist do a = a + pr.dist[i].p * (1 + pr.dist[i].pct / 100) end
    return pr.landP * pr.flat * a
  end
  local function expCrit(critPct, critMult) return 1 + max(0, min(100, critPct + (HL.lowCrit and HL.lowCrit() or 0))) / 100 * (critMult - 1) end
  local function lmult(key, ti, periodic)
    if (ti or 0) > 1 then return liveMultX(key, ti, periodic) end
    return liveMult(key, periodic)
  end
  local function hitChance(k, ti)                      -- k, ti: sim v268, a binary spell's Spell Pierce hit
    local h = min(100, stats.hitPct)
    return (k and DM.binHit(k, ti, h) or h) / 100
  end
  local function occupies(key) return SPELLS[key].kind == 'channel' and SPELLS[key].duration or max(castTime(key), gcd()) end
  -- Expected damage of one cast of a direct spell or a full channel right now.
  -- nf (sim v238): true / false = the Shadow Bolt at the build's Nightfall rank / its filler rank; nil = the one a cast now
  -- would be (the Nightfall rank while Shadow Trance is up).
  local function expCast(key, ti, noImmolate, nf)
    local s, e = SPELLS[key], tbl[key]
    if e.nf ~= nil then
      local use = nf
      if use == nil then use = buff('shadowTrance') end
      if use then e = e.nf; s = e.spell end
    end
    local amt
    if s.aoe then
      local sum = 0
      for tj = 1, NT do sum = sum + e.ticks * (s.tickBase + s.tickCoef * spNow(e)) * e.periodicMult * lmult(key, tj, true) * expVuln(s.school, tj, false, key) end
      return hitChance(key, 0) * sum * expCrit(e.critPct, e.critMult)
    end
    if s.kind == 'channel' then
      amt = 0                                              -- Health Funnel (a rule of the build's own) has no damage ticks: 0
      for i = 1, e.ticks or 0 do amt = amt + (s.tickBase + s.tickCoef * spNow(e)) * e.periodicMult * lmult(key, ti, true) end
    else
      amt = (s.base + s.coef * spNow(e)) * e.directMult * lmult(key, ti, false)
      if key == 'incinerate' and not noImmolate and dotLeft('immolate') > 0 then amt = amt * (1 + s.immolateBonusPct / 100) end
      amt = amt * op0Now(key, false)                       -- Decimation, at any health (sim v230)
    end
    return hitChance(key, ti) * amt * expVuln(s.school, ti, s.kind == 'channel', key) * expCrit(e.critPct, e.critMult)
  end
  -- What the rotation would cast instead of the DoT: the first action below it that picks a damaging direct spell or channel.
  local function altBelow(idx)
    for i = (idx or 0) + 1, #ROT do
      local a = ACTS[i]
      local rs = a and a.rule and SPELLS[a.rule.spell]
      if a and not NOT_ALT[ROT[i]] and not a.deep                  -- deep: its condition runs this DoT check itself
        and not (a.rule and not (rs and (rs.kind == 'direct' or rs.kind == 'channel'))) then   -- a rule for a DoT, curse or Life Tap
        local k = a.pick(S)
        local s = k and SPELLS[k]
        if s and tbl[k] and (s.kind == 'direct' or s.kind == 'channel') then return k end
      end
    end
    return tbl.shadowBolt and 'shadowBolt' or nil
  end
  -- Is recasting DoT `key` on target `ti` now worth more than the filler in the same time?
  local function dotValueWorth(key, ti)
    local s, e = SPELLS[key], tbl[key]
    local castT = castTime(key)
    local tL = S.t + castT
    local f = altBelow(S.actionIndex)
    local fRate = f and expCast(f, 0, key == 'immolate') / (occupies(f) + LAT) or 0
    local cost = (occupies(key) + LAT) * fRate
    local finish, g, value = min(dur, tL + s.duration), gcd(), 0
    local castMult = (key == 'baneOfAgony' and tv('amplifyCurse') ~= 0 and (S.ampUp or (ready('amplifyCurse') and slotGate('amplifyCurse') ~= 0))) and 1 + tv('amplifyCurse', 'boaPct') / 100 or 1
    local tickSp = s.tickCoef * spNow(e)
    local tickAmt = (s.tickBase + tickSp) * castMult * e.periodicMult * lmult(key, ti, true) * expVuln(s.school, ti, true, key) * expCrit(e.critPct, e.critMult)
    -- Wrack as the filler (patch of 2026-11-10): this DoT ticks faster. Its tick times: the normal pace until Wrack can start
    -- after this cast, then faster by Wrack's share of the fight so far (80% until 20 s have passed).
    local times = nil
    if f == 'wrack' and ti <= 1 and tv('wrack') ~= 0 and WRACK_SET[key] then
      times = {}
      local wOn = S.wrackTime + (S.wrackOn and S.t - S.wrackOnAt or 0)
      local share = S.t >= 20 and wOn / S.t or 0.8
      local wg = 1 + (WK.gain - 1) * share
      local tW, tEnd, tc = max(tL, S.t + occupies(key) + LAT), tL + s.duration, tL
      while true do
        local nt = tc < tW - EPS and min(tc + s.tickEvery, tW) or tc
        if nt < tc + s.tickEvery - EPS then nt = nt + (s.tickEvery - (nt - tc)) / wg end   -- part of the way at the normal pace, the rest faster
        if nt > tEnd + 1e-6 then break end
        times[#times + 1] = nt; tc = nt
      end
    end
    local hit, tConf, keep = hitChance(key, ti), huge, 1   -- the DoT's land chance (sim v268: + a binary DoT's Spell Pierce hit)
    local cfx = indexOf(ROT, 'conflagrateExpire') ~= nil and indexOf(ROT, 'conflagrate') == nil
    if key == 'immolate' and ti <= 1 and (indexOf(ROT, 'conflagrate') or indexOf(ROT, 'conflagrateSnF') or cfx) and has('conflagrate') then
      tConf = max(cfx and tL + s.duration - WL.CONFLAG_EXPIRE_S or tL, cds.conflagrate or 0)
      if tConf < finish - 1e-6 and tConf <= dur - g + EPS then
        keep = tv('shadowAndFlame') ~= 0 and tv('shadowAndFlame', 'procPct') / 100 or 0
        value = value + hit * (expCast('conflagrate', 0) - g * fRate)
      else tConf = huge end
    end
    local nTicks, ticks = 0, 0
    local nTimes = times and #times or e.ticks
    for i = 1, nTimes do
      local tt = times and times[i] or tL + i * s.tickEvery
      if tt > dur + EPS then break end
      nTicks = nTicks + 1
      local ri = min(e.ticks - 1, max(0, math.ceil((tt - tL) / s.tickEvery - 1e-6) - 1))   -- the ramp by time since the cast
      ticks = ticks + tickAmt * (s.ramp and (s.tickBase * s.ramp[ri + 1] + tickSp) / (s.tickBase + tickSp) or 1) * (tt > tConf + EPS and keep or 1)
    end
    value = value + hit * ticks
    if s.kind == 'hybrid' then value = value + expCast(key, ti) end
    local up = max(0, finish - (S.t + occupies(key)))
    if key == 'immolate' and ti <= 1 and f == 'incinerate' then
      value = value + hit * up / occupies('incinerate') * expCast('incinerate', 0, true) * SPELLS.incinerate.immolateBonusPct / 100
    end
    local sbKey = (tbl.shadowBolt and (indexOf(ROT, 'shadowTrance') or f == 'shadowBolt' or f == 'shadowBoltMax')) and 'shadowBolt' or nil
    if NIGHTFALL[key] and tv('nightfall') ~= 0 and sbKey then
      local procTicks = 0
      for j = 1, nTicks do if (times and times[j] or tL + j * s.tickEvery) <= dur - g + EPS then procTicks = procTicks + 1 end end
      -- sim v238: the proc bolt at the build's Nightfall rank, the filler bolt it replaces at its own rank
      local sbNow, sbCast = expCast(sbKey, 0, false, true), tbl[sbKey].cast / hasteFactor()
      local sbFill = sbNow
      if tbl[sbKey].nf ~= nil then sbFill = expCast(sbKey, 0, false, false) end
      value = value + hit * procTicks * tv('nightfall', 'procPct') / 100 * max(0, sbNow - g * (sbKey == f and sbFill / max(sbCast, g) or fRate))
    end
    if f and SPELLS[f].drain and tv('soulSiphon') ~= 0 and ti <= 1 and SIPHON_SET[key] then
      local others, per, cap = 0, tv('soulSiphon', 'perEffectPct'), tv('soulSiphon', 'maxPct')
      for i = 1, #SIPHON_LIST do
        local x = SIPHON_LIST[i]
        if x ~= key then
          if x == 'curseOfElements' then if buff('coe') then others = others + 1 end elseif dotLeft(x) > 0 then others = others + 1 end
        end
      end
      local now = 1 + min((others + (dotLeft(key) > 0 and 1 or 0)) * per, cap) / 100
      local gain = (min((others + 1) * per, cap) - min(others * per, cap)) / 100
      value = value + hit * up * fRate / now * gain
    end
    return value >= cost, f
  end
  -- Used by the rotation (dotNeeded, bane, multiDot): true = recast, nil = check off (the rotation uses the old rule).
  S.dotWorth = function(key, ti)
    if not DOT_END then return nil end
    local s = SPELLS[key]
    if not tbl[key] or S.t + castTime(key) + s.duration <= dur + EPS then return true end
    return (dotValueWorth(key, ti or 0))
  end
  -- Sim v304: WL.simulate's look at this check near the end (opt.pay); it only reads.
  if opt.payProbe and DOT_END then
    S.payProbe = opt.payProbe
    S.dotValueWorth = function(key, ti)                    -- as S.dotWorth: a DoT that still runs its full time is always recast
      local worth, f = dotValueWorth(key, ti)
      return worth or S.t + castTime(key) + SPELLS[key].duration <= dur + EPS, f
    end
  end
  end

  -- Time a priority spell takes before the next decision (cast or GCD, whichever is longer).
  local function tlOccupies(k)
    if k == 'lifeTap' or not SPELLS[k] or sub(k, 1, 5) == 'swap:' then return gcd() end
    return max(castTime(k), gcd())
  end
  local function pickAction(excludeFrom, fitBy)
    if S.payProbe and dur - S.t < WL.PAY_WINDOW_S then S.payProbe(S, dur - S.t) end
    for i = 1, #ROT do
      if excludeFrom ~= nil and i >= excludeFrom then return nil end
      local a = ACTS[i]
      if not a then error('Unknown priority action: ' .. tostring(ROT[i])) end
      S.nextTarget = 0
      S.actionIndex = i
      local k = a.pick(S)
      if k == 'trinket:use' then TR.useApl()                 -- Activate trinket: off the GCD, the priority goes on
      elseif k then
        if sub(k, 1, 5) == 'swap:' then return k, i, 0 end
        local skip = fitBy ~= nil and tbl[k] and SPELLS[k].kind ~= 'channel' and S.t + tlOccupies(k) > fitBy + EPS
        if not skip and k == 'lifeTap' and not canTap() then skip = true end
        if not skip and k == 'healthFunnel' and not DM.funnelOk() then skip = true end   -- sim v248: a demon to heal, your health for the whole channel
        if not skip and tbl[k] and canCastNow(k) and healthOk(k) then return k, i, S.nextTarget or 0 end
      end
    end
    return nil
  end

  -- ---------- fight timeline ----------
  local timelineStep
  do
  local function tlUsable(k)
    if k == 'conflagrate' then return dotLeft('immolate') > 0 end
    if k == 'shadowburn' then return S.shards > 0 end
    if k == 'soulFire' then return buff('decimation') or S.shards > 0 end
    return true
  end
  -- Casts the next due timeline entry (true = handled). Sets TL.wake = when the timeline needs the caster next.
  timelineStep = function()
    TL.wake = nil; TL.hold = 0                             -- hold = 1: the due entry waits for health (sim v289)
    while TL.i <= #TL.list do
      local e = TL.list[TL.i]
      local k = e.k
      if e.t > dur - EPS then TL.i = #TL.list + 1; break end
      if S.t + EPS < e.t then TL.wake = e.t; return false end
      -- Sim v289: a Life Tap or Hellfire you do not have the health for waits (the priority goes on) until the next entry is due; then it is skipped.
      local short
      if k == 'lifeTap' then short = not canTap() else short = tbl[k] and DM.inRange(k) and ready(k) and not healthOk(k) end
      if short then
        local nx = TL.list[TL.i + 1]
        if not (nx and nx.t <= S.t + EPS) then TL.hold = 1; TL.wake = nx and nx.t or nil; return false end
        TL.i = TL.i + 1
      elseif k == 'lifeTap' then TL.i = TL.i + 1; lifeTap(); return true
      elseif not tbl[k] or not has(k) or (SPELLS[k].talent and tv(SPELLS[k].talent) == 0) or not tlUsable(k) then
        TL.i = TL.i + 1
      elseif not DM.inRange(k) then TL.i = TL.i + 1                 -- sim v249: out of range: skipped
      elseif not ready(k) then TL.wake = cds[k]; return false
      elseif not canCastNow(k) then TL.wake = S.t + 0.1; return false
      elseif S.mana < effectiveCost(k) then
        if stats.maxMana < effectiveCost(k) then TL.i = TL.i + 1
        else lifeTap(); return true end
      else
        TL.i = TL.i + 1
        if SPELLS[k].kind ~= 'utility' and S.mana >= discountedCost(k) then popActives(k) end
        startCast(k, 0, true)
        return true
      end
    end
    return false
  end
  end

  local function decide()
    if S.t >= dur - EPS then return end
    -- 2 targets: Bane of Havoc on the second one (sim v249: in range; sim v289: only with the mana for it, Life Tap first; without the health
    -- for that the priority goes on)
    if HAV ~= 0 and not buff('havoc') and DM.inRange('baneOfHavoc') and (S.mana >= tbl.baneOfHavoc.cost or canTap()) then
      if S.mana < tbl.baneOfHavoc.cost then TR.popForBoom('lifeTap'); lifeTap(); return end
      -- Patch of 2026-11-10: it takes a global cooldown (before: off the GCD, the in-game bug the patch fixed).
      local hg = gcd()
      S.mana = S.mana - tbl.baneOfHavoc.cost; buffs.havoc = S.t + SPELLS.baneOfHavoc.duration
      if TR.MCL and tbl.baneOfHavoc.cost > 0 then TR.onManaCast() end   -- sim v237
      if tbl.baneOfHavoc.cost > 0 then S.lastSpend = S.t end
      local r = row('baneOfHavoc'); r.casts = r.casts + 1; r.castTime = r.castTime + hg
      if #IFX > 0 then TR.itemOnLand(HAV_T, 0, false, false, true) end         -- a curse on target 2 (sim v202)
      if TR.C then TR.landCT = 0; TR.onCurse('baneOfHavoc', HAV_T) end   -- sim v229: a harmful cast (Draconic Infused Emblem); sim v238: an instant on target 2
      S.busyUntil = S.t; S.gcdReady = S.t + hg; scheduleDecide(S.gcdReady); return
    end
    manaBuffCheck()
    useManaItems()
    if NTRK > 0 then TR.useMana(); TR.lowMana() end            -- and a set bonus below some mana
    if DM.SH and S.t >= DM.SH.next - EPS and not isMoving(S.t) and DM.inRange('drainSoul') and DM.harvestCast() then return end   -- sim v248: Drain Soul on a dying add (Soul Harvesting)
    if DM.DRG and not DM.DG and DM.useDragonling() then return end   -- sim v250: the Arcanite Dragonling at the pull
    if #explosives > 0 and useExplosive() then return end
    if TL and not TL.turn and timelineStep() then return end
    if DM.PDOWN and DM.resummonStep() then return end      -- sim v248: summon a dead demon again
    local fit = (TL and not TL.turn and TL.wake ~= nil) and TL.wake or nil
    local key, index, target = pickAction(nil, fit)
    if TL and TL.turn then TL.turn = false end
    if not key and TL and TL.hold == 0 and TL.wake ~= nil and TL.wake > S.t + EPS then res.idle = res.idle + (TL.wake - S.t); scheduleDecide(TL.wake); return end
    if not key and MV and fight.lifeTapWhileMoving and S.mana < stats.maxMana - EPS and canTap() then lifeTap(true); return end
    if not key then res.idle = res.idle + 0.1; scheduleDecide(S.t + 0.1); return end
    if key == 'lifeTap' then TR.popForBoom('lifeTap'); lifeTap(); return end   -- popForBoom: sim v237
    if sub(key, 1, 5) == 'swap:' then doSwap(sub(key, 6)); return end
    if key == 'healthFunnel' then DM.startFunnel(index); return end   -- sim v248: Health Funnel, its own channel
    -- Racial cooldowns fire only right before an actual damaging cast (never before a curse or a Life Tap).
    local damaging = SPELLS[key].kind ~= 'utility'
    if not damaging then TR.popForBoom(key) end             -- sim v237: the Doom explosion in a curse's GCD
    if damaging and S.mana >= discountedCost(key) then
      if ACTS.hasFill then                                 -- the opener rule (sim v212)
        local a = ACTS[index]
        popFill = (a and (a.filler or a.preFiller)) and true or false
      else popFill = nil end
      popActives(key); popFill = nil
    end
    if S.mana < effectiveCost(key) then
      if stats.maxMana < effectiveCost(key) then res.oom = res.oom + 1; scheduleDecide(S.t + 1); return end
      TR.popForBoom('lifeTap'); lifeTap(); return          -- popForBoom: sim v237
    end
    startCast(key, target, false, index)
  end

  local function chanTick(ev)
    local c = S.channel
    if not c or c.inst ~= ev.inst then return end          -- clipped
    if S.t > c.finish + EPS then return end                -- cut off by pushback; chanEnd closes the channel
    if SPELLS[ev.key].aoe then aoeTick(ev.key, ev.i) else periodicTick(ev.key, c.snap, ev.i, true) end
    local last = ev.i == (c.ticks or tbl[ev.key].ticks) - 1
    if last then
      TR.noteChanEnd(S.t); S.channel = nil; return
    end
    if SPELLS[ev.key].selfDamage and S.health <= selfTick(ev.key) then   -- the next Hellfire tick would kill you
      S.channel = nil; res.clipped = res.clipped + 1
      local r = row(ev.key); r.castTime = r.castTime - (c.finish - S.t)
      S.busyUntil = S.t; scheduleDecide(max(S.t, S.gcdReady)); return
    end
    -- A priority channel in a timeline gap ends when the next timeline entry is due.
    if TL and not c.tl and TL.i + TL.hold <= #TL.list and TL.list[TL.i + TL.hold].t <= S.t + EPS then   -- + hold: sim v289
      S.channel = nil; res.clipped = res.clipped + 1
      local r = row(ev.key); r.castTime = r.castTime - (c.finish - S.t)
      S.busyUntil = S.t; scheduleDecide(max(S.t, S.gcdReady)); return   -- sim v294: not before the channel's own global cooldown is over
    end
    -- Clip the channel when something higher in the priority list is ready (and the GCD allows it).
    if c.clipAt ~= nil then return end                     -- the clip is already on its way (chanClip)
    if S.t >= S.gcdReady - EPS and not c.tl then
      local idx = c.idx ~= nil and c.idx or indexOf(ROT, ev.key)
      local higher = pickAction(idx or (#ROT + 1))
      -- its own action casts it again after tick RECAST[idx] (the channel is cut RCD later, chanRecast)
      local rt = not higher and idx and TR.RECAST[idx] or 0
      if rt > 0 and ev.i == rt - 1 and ACTS[idx] and ACTS[idx].pick(S) == ev.key and canCastNow(ev.key) and healthOk(ev.key) then
        push({ seq = 0, t = S.t + TR.RCD + LAT, o = 1, type = 'chanRecast', inst = c.inst }); return
      end
      -- Wrack cast over a running Wrack is clipped like any channel: the new one runs its own ticks (sim v176).
      if higher and TR.CLD >= 0 then                       -- the clip reaction (chanClip)
        c.clipAt = S.t + TR.CLD + LAT; push({ seq = 0, t = c.clipAt, o = 1, type = 'chanClip', inst = c.inst })
      elseif higher then
        S.channel = nil; res.clipped = res.clipped + 1
        local r = row(ev.key); r.castTime = r.castTime - (c.finish - S.t)
        S.busyUntil = S.t
        scheduleDecide(S.t)
      end
    end
  end

  -- ---------- main loop ----------
  if cfg.debuffs and cfg.debuffs.coeOther and cfg.debuffs.coeOther.on then buffs.coe = dur + 1 end
  -- Precast: a spell with a cast bar that completes exactly as the fight timer starts.
  local PRE = WL.precastOf(build, cfg, tbl)
  if PRE then
    local preCast, preCost = castTime(PRE), tbl[PRE].cost
    local preGcd = max(0, gcd() - preCast)
    S.mana = S.mana - preCost
    if preCost > 0 then S.lastSpend = 0 end
    if TR.MCL and preCost > 0 then TR.onManaCast() end     -- sim v237
    if tbl[PRE].cd ~= 0 then cds[PRE] = tbl[PRE].cd end
    if SPELLS[PRE].shards then S.shards = S.shards - SPELLS[PRE].shards end
    S.gcdReady = preGcd
    local r = row(PRE); r.casts = r.casts + 1; r.castTime = r.castTime + preGcd
    minManaCheck()
    push({ seq = 0, t = SPELLS[PRE].projectile and TRAVEL or 0, o = -1, type = 'castEnd', key = PRE, castMult = 1, target = 0, castT = preCast })
    decideToken = decideToken + 1
    push({ seq = 0, t = preGcd + LAT, o = 2, type = 'decide', token = decideToken })
  else scheduleDecide(0) end
  if HL.heal then
    local ht = HL.heal.every
    while ht < dur - EPS do push({ seq = 0, t = ht, o = 0, type = 'heal' }); ht = ht + HL.heal.every end
  end
  local SAC = cfg.demonicSacrifice
  if SAC and (build.sacrifice == 'voidwalker' or build.sacrifice == 'felhunter') then
    local st = SAC.every
    while st < dur - EPS do push({ seq = 0, t = st, o = 0, type = 'sacTick' }); st = st + SAC.every end
  end
  if HIT ~= 0 then push({ seq = 0, t = Rpush() * HIT, o = 1, type = 'dmgTaken' }) end
  if DM.FS then push({ seq = 0, t = DM.Rtank() * DM.FS_EVERY, o = 1, type = 'tankHit' }) end   -- sim v248: the boss's first hit on the tank
  if P then
    if P.c.spell then push({ seq = 0, t = 0, o = 2, type = 'petAct', gen = P.gen }) end
    if P.c.melee then push({ seq = 0, t = 0, o = 0, type = 'petSwing', gen = P.gen }) end
  end
  DM.petStart()                                          -- sim v248: demon health, its autocasts
  -- Addon only (the History page): opt.track = { up = {}, busy = 0, fights = 0, endMana = 0 } adds up how long each DoT and
  -- Curse of the Elements was on the boss and how long a cast, a channel or the global cooldown ran. It only looks: the
  -- state between two events. Without opt.track nothing of it runs.
  if opt.track then
    local K, last = opt.track, 0
    TR.track = function(t)
      if K.see then K.see(last, S, bySpell) end          -- the checks look over its shoulder
      if t > dur then t = dur end
      if t <= last then return end
      local b = min(t, max(S.busyUntil, S.gcdReady))
      if b > last then K.busy = K.busy + (b - last) end
      for k, d in pairs(dots) do
        local e = min(d.expires, t)
        if e > last then K.up[k] = (K.up[k] or 0) + (e - last) end
      end
      local c = min(buffs.coe or 0, t)
      if c > last then K.up.coe = (K.up.coe or 0) + (c - last) end
      last = t
    end
  end
  while HN > 0 do
    if WK.any and (S.channel ~= nil and S.channel.key == 'wrack') ~= S.wrackOn then syncWrack() end   -- Wrack started or stopped since the last event
    local ev, at = pop()
    if TR.track then TR.track(at) end
    if at > dur + EPS then break end
    updateTime(at)
    local ty = ev.type
    if ty == 'decide' then
      if ev.token == decideToken then decide() end
    elseif ty == 'trShot' then TR.shot(ev.slot)                -- a summoned helper's shot (Cannonball Runner)
    elseif ty == 'trSwing' then TR.swing(ev.slot)              -- a summoned fighter's swing (Book of the Dead, sim v224)
    elseif ty == 'drgSwing' then DM.drgSwing(ev.gen)           -- sim v250: the Arcanite Dragonling
    elseif ty == 'drgCast' then DM.drgCast()
    elseif ty == 'drgLand' then DM.drgLand()
    elseif ty == 'dotTick' then
      local d = dots[ev.key]
      if d and d.inst == ev.inst then                      -- else: refreshed or consumed
        periodicTick(ev.key, d.snap, ev.i)
        if ev.i == d.ticks - 1 then dots[ev.key] = nil end
      end
    elseif ty == 'wrackX' then                             -- an extra DoT tick under Wrack
      local d = dots[ev.key]
      if d and d.inst == ev.inst and ev.gen == d.xg and S.wrackOn then
        local s = SPELLS[ev.key]
        -- Bane of Agony: the ramp of the 2-second slot it falls in
        local ri = s.ramp and min(#s.ramp - 1, max(0, math.ceil((S.t - d.applied) / s.tickEvery - 1e-6) - 1)) or 0
        periodicTick(ev.key, d.snap, ri)
        d.xLast = S.t
        xSched(ev.key, d, true)
      end
    elseif ty == 'castEnd' then
      if not ev.dead then                                  -- pushed back: a later copy of this event lands it
        local fin = ev.t - ((SPELLS[ev.key].projectile and TRAVEL > EPS) and TRAVEL or 0)   -- when the cast finished (a projectile flies on)
        TR.landCT = ev.castT or 0                         -- the cast time of this cast (Blade of Eternal Darkness, sim v202)
        -- Revelation is taken when the cast completes - now, unless it flew (then at revCast / the instant's cast; sim v209)
        local rvl = ev.rev
        if rvl == nil then rvl = TR.revTake and not (SPELLS[ev.key].projectile and TRAVEL > EPS) and TR.revTake(ev.key) or false end
        if not land(ev.key, eurekaAt(ev.key, fin), ev.castMult, ev.target, rvl, ev.nf) and ev.tl and TL then TL.turn = true end
      end
    elseif ty == 'revCast' then                            -- a projectile's cast completes: it may take Revelation (sim v209)
      local rcs = ev.cs
      if S.cast == rcs then
        if rcs.finish > S.t + EPS then push({ seq = 0, t = rcs.finish, o = 0, type = 'revCast', cs = rcs })   -- pushed back: check at the new end
        else rcs.ev.rev = TR.revTake(rcs.key) end
      end
    elseif ty == 'chanTick' then
      chanTick(ev)
    elseif ty == 'petAct' then
      if P and ev.gen == P.gen then petAct() end
    elseif ty == 'petLand' then
      if P and ev.gen == P.gen then petSpellHit(P.c.spell) end
    elseif ty == 'petSwing' then
      if P and ev.gen == P.gen then petSwing() end
    elseif ty == 'dotTickX' then
      local dx = xdots[ev.ti][ev.key]
      if dx and dx.inst == ev.inst then
        periodicTickX(ev.ti, ev.key, dx.snap, ev.i)
        if ev.i == dx.ticks - 1 then xdots[ev.ti][ev.key] = nil end
      end
    elseif ty == 'heal' then
      gainHealth(HL.heal.amt, 'healed')
    elseif ty == 'mana' then
      local before = S.mana
      S.mana = min(stats.maxMana, S.mana + ev.amount); res.manaFromBuffs = (res.manaFromBuffs or 0) + (S.mana - before)
    elseif ty == 'summonEnd' then
      finishSummon(ev.to)
    elseif ty == 'sacTick' then
      if stats.sacrificeActive then
        if build.sacrifice == 'voidwalker' then
          local vb = S.mana
          S.mana = min(stats.maxMana, S.mana + stats.maxMana * SAC.voidwalker.manaPct / 100); res.manaFromSac = res.manaFromSac + (S.mana - vb)
        elseif build.sacrifice == 'felhunter' then gainHealth(stats.maxHealth * SAC.felhunter.healthPct / 100, 'sac') end
      end
    elseif ty == 'dmgTaken' then
      takeHit()
      push({ seq = 0, t = S.t + HIT, o = 1, type = 'dmgTaken' })
    elseif ty == 'tankHit' then                            -- sim v248: the boss hits the tank (Fire Shield)
      DM.tankHit()
      push({ seq = 0, t = S.t + DM.FS_EVERY, o = 1, type = 'tankHit' })
    elseif ty == 'petHurt' then                            -- sim v248: the damage your demon takes (fight.petDmgTaken)
      if P then DM.petHurt(DM.PDT * (P.key == 'voidwalker' and 1 - tv('masterDemonologist', 'schoolPct') / 100 or 1), 'taken') end
      push({ seq = 0, t = S.t + 1, o = 0, type = 'petHurt' })
    elseif ty == 'funnelTick' then                         -- sim v248: Health Funnel
      DM.funnelTick(ev)
    elseif ty == 'petUtil' then                            -- sim v248: the demon's utility autocasts
      if P and ev.gen == P.gen and ev.inst == P.utok then DM.petUtil() end
    elseif ty == 'petMagic' then                           -- sim v248: a magic effect for Devour Magic
      DM.devourDue = min(3, DM.devourDue + 1); if P and P.key == 'felhunter' then DM.petUtilAt(S.t) end
      push({ seq = 0, t = S.t + DM.DEVOUR, o = 0, type = 'petMagic' })
    elseif ty == 'soulHarvest' then                        -- sim v248: the add dies under your Drain Soul
      buffs.soulHarvest = S.t + DM.SH.dur; res.harvests = res.harvests + 1
    elseif ty == 'chanEnd' then
      local ch = S.channel
      if ch and ch.inst == ev.inst and not (ch.finish > S.t + EPS) then
        TR.noteChanEnd(S.t); res.chanPushEnds = res.chanPushEnds + 1; S.channel = nil
      end
    elseif ty == 'chanRecast' or ty == 'chanClip' then     -- the channel is cast again on itself / cut for a higher action (sim v233)
      local ch = S.channel
      if ch and ch.inst == ev.inst and not (ch.finish <= S.t + EPS) then   -- else: ended or cut in the meantime
        if ty == 'chanRecast' then res.chanRecasts = res.chanRecasts + 1 end
        S.channel = nil; res.clipped = res.clipped + 1
        local r = row(ch.key); r.castTime = r.castTime - (ch.finish - S.t)
        S.busyUntil = S.t
        decideToken = decideToken + 1
        push({ seq = 0, t = S.t, o = 2, type = 'decide', token = decideToken })   -- now: the reaction time is already in its time
      end
    end
    if tick then
      evCount = evCount + 1
      if evCount >= 100 then evCount = 0; tick() end
    end
  end

  if TR.track then TR.track(dur); opt.track.fights = opt.track.fights + 1; opt.track.endMana = opt.track.endMana + S.mana end
  DM.petHealthEnd()                                      -- sim v248

  local petDmg = 0
  for k, r in pairs(bySpell) do if sub(k, 1, 4) == 'pet:' then petDmg = petDmg + r.dmg end end
  res.petDmg = petDmg
  res.dps = res.total / dur
  res.duration = dur
  res.exTime = dur * executePct / 100; res.preTime = dur - res.exTime; res.preDmg = res.total - res.exDmg
  res.endMana = S.mana
  resHealth.finish = S.health
  return res
end

-- Seed and length of fight i (0-based) of a run. Fight length varies per fight (uniform +-durationVarPct).
-- Sim v237: durationVarMode 'sec' = +- durationVarSec seconds instead of +- durationVarPct % (the same draw; the % way keeps
-- its exact arithmetic).
function WL.fightParams(cfg, i)
  local F = cfg.fight
  local fseed = (F.seed * 7919 + i) % TWO32
  local u = 2 * makeRng(xorSeed(fseed, 0x5bd1e995))() - 1
  if F.durationVarMode == 'sec' then return fseed, max(1, F.duration + (F.durationVarSec or 0) * u) end
  return fseed, F.duration * (1 + (F.durationVarPct or 0) / 100 * u)
end
-- +- how many seconds a fight's length may vary, and its label ("+-10%" / "+-15 s"; '' for none) (sim v237; the sim's
-- WL.durVarSec / WL.durVarText, with "±" as there)
function WL.durVarSec(F)
  if F.durationVarMode == 'sec' then return min(F.durationVarSec or 0, max(0, F.duration - 1)) end
  return F.duration * (F.durationVarPct or 0) / 100
end
function WL.durVarText(F)
  local function n(x) return x == floor(x) and string.format('%d', x) or tostring(x) end
  if F.durationVarMode == 'sec' then return ((F.durationVarSec or 0) ~= 0) and '\194\177' .. n(F.durationVarSec) .. ' s' or '' end
  return ((F.durationVarPct or 0) ~= 0) and '\194\177' .. n(F.durationVarPct) .. '%' or ''
end

local ROW_FIELDS = { 'casts', 'landed', 'misses', 'crits', 'hits', 'ticks', 'tickCrits', 'dmg', 'castTime', 'glances', 'threat' }
local HP_FIELDS = { 'tap', 'self', 'healed', 'leech', 'sac', 'blocked', 'regen', 'funnel' }   -- regen: sim v238; funnel: sim v248
-- Sim v248: averages of the fights' res.petHealth (demon health): per fight, except min (the lowest in any fight), max (fight
-- #1's first demon), deathFightsPct (fights with a death), firstDeathAvg (over the fights with one), tps (the demon's threat a
-- second). finish = the sim's `end` (its health at the end of the fight; endAvg in the average).
local PH_SUM = { 'finish', 'taken', 'link', 'energies', 'funnel', 'devour', 'deaths', 'sacrifices', 'resummons', 'deadTime', 'absorbed', 'pushShielded' }
local function petAggNew() return { n = 0, max = 0, min = huge, finish = 0, taken = 0, link = 0, energies = 0, funnel = 0, devour = 0, deaths = 0, sacrifices = 0, deathFights = 0, firstDeath = 0, resummons = 0, deadTime = 0, absorbed = 0, pushShielded = 0, tps = 0 } end
local function petAggAdd(a, r)
  local p = r.petHealth
  if not p then return end
  if a.n == 0 then a.max = p.max end
  a.n = a.n + 1; a.min = min(a.min, p.min); a.tps = a.tps + p.threat / r.duration
  for j = 1, #PH_SUM do local k = PH_SUM[j]; a[k] = a[k] + (p[k] or 0) end
  if p.firstDeath ~= nil then a.deathFights = a.deathFights + 1; a.firstDeath = a.firstDeath + p.firstDeath end
end
local function petAggDone(a, n)
  local o = { max = a.max, min = a.min == huge and 0 or a.min, deathFightsPct = 100 * a.deathFights / n, firstDeathAvg = a.deathFights > 0 and a.firstDeath / a.deathFights or nil }
  for j = 1, #PH_SUM do local k = PH_SUM[j]; o[(k == 'finish' and 'end' or k) .. 'Avg'] = a[k] / n end
  o.tpsAvg = a.tps / n
  return o
end

-- Sim v304 (its WL.dotEndTimes): from how much fight time left recasting a DoT is worth it, in seconds, for this build with these
-- settings. The end-of-fight check compares damage, not seconds, so the seconds are read from it: over the last PAY_WINDOW_S of
-- the first fights of a run, at every decision, "would a recast of this DoT pay off now?" from its own line of the priority. It
-- only reads: the fights roll the same. A DoT that still runs its full time counts as worth it, as the rotation always recasts it
-- (sim v305). The sim plays fights of their own for it; here the run's own are used (the same ones: the
-- first 30 to 120, fewer when the run ends early).
-- Rows { spell, trance, lo, hi }: below lo it (nearly) never pays off, from hi on it (nearly) always does; in between it depends
-- on what is ready. trance: a Shadow Trance (Nightfall) bolt is waiting. nil: the check is off, or no DoT is kept up.
WL.PAY_WINDOW_S = 40
local function payCollector(cfg, pre, tbl)
  local order, at, got = nil, {}, {}
  local o = { fights = max(30, min(120, floor(21600 / cfg.fight.duration + 0.5))) }
  local function dots()                                    -- a DoT's first line in the priority
    order = {}
    for i = 1, #pre.rot do
      local a = pre.acts[i]
      local k = WL.DOT_ACTIONS[pre.rot[i]]
      if not k and a and a.rule and a.rule.spell ~= 'baneOfDoom' and indexOf(WL.RULE_DOTS, a.rule.spell) then k = a.rule.spell end
      if k and tbl[k] and not at[k] then at[k] = i; order[#order + 1] = k end
    end
  end
  function o.probe(S, left)
    if not order then dots() end
    local idx, trance = S.actionIndex, S.buff('shadowTrance')
    for q = 1, #order do
      local k = order[q]
      S.actionIndex = at[k]
      local worth, filler = S.dotValueWorth(k, 0)
      local id = (trance and filler and WL.isShadowBolt(filler)) and k .. '+' or k
      local g = got[id]
      if not g then g = { left = {}, worth = {} }; got[id] = g end
      g.left[#g.left + 1] = left; g.worth[#g.worth + 1] = worth and 1 or 0
    end
    S.actionIndex = idx
  end
  -- the share "worth it" by time left, made to only go up (pool adjacent violators): lo = first at 15%, hi = first at 85%
  local function ends(g)
    local idx, left = {}, g.left
    for i = 1, #left do idx[i] = i end
    table.sort(idx, function(a, b) if left[a] ~= left[b] then return left[a] < left[b] end return a < b end)
    local x, y, w, n = {}, {}, {}, 0                       -- blocks: first time left, how many worth it, how many
    for i = 1, #idx do
      n = n + 1; x[n], y[n], w[n] = left[idx[i]], g.worth[idx[i]], 1
      while n > 1 and y[n - 1] / w[n - 1] >= y[n] / w[n] do y[n - 1] = y[n - 1] + y[n]; w[n - 1] = w[n - 1] + w[n]; n = n - 1 end
    end
    local function first(p) for i = 1, n do if y[i] / w[i] >= p then return x[i] end end return nil end
    return first(0.15), first(0.85)
  end
  function o.rows()
    local rows = {}
    for q = 1, #(order or {}) do
      for t = 1, 2 do
        local g = got[t == 2 and order[q] .. '+' or order[q]]
        if g and #g.left >= 20 then
          local lo, hi = ends(g)
          if hi then rows[#rows + 1] = { spell = order[q], trance = t == 2, lo = lo, hi = hi } end
          if WL.onTick then WL.onTick() end
        end
      end
    end
    return #rows > 0 and rows or nil
  end
  return o
end

-- Monte-Carlo wrapper: averages `iterations` fights. opt.onFight(i, n) is called after each fight (progress).
-- Addon only (not in the sim's engine): opt.stop(i, dps of fight i) -> true ends the run after fight i ("exact
-- enough"); every average is then over the fights played. Without opt.stop the run is exactly the sim's.
-- opt.track (addon only too): handed to every fight, see there. opt.pay (addon only too): the result gets dotEnd (payCollector).
function WL.simulate(build, raceKey, cfg, opt)
  opt = opt or {}
  local n = opt.iterations or cfg.fight.iterations
  local stats = WL.computeStats(build, raceKey, cfg)
  local tbl = WL.buildSpellTable(build, stats, cfg)
  local dpsList, agg, rowOrder = {}, {}, {}
  local lifeTaps, movingTaps, minMana, clipped, durSum = 0, 0, huge, 0, 0
  local tapPct, petOomFights, petOomSec, idleSec, spiRegen, sacMana, oom = 0, 0, 0, 0, 0, 0, 0
  local tpsSum, hp = 0, { min = huge, tap = 0, self = 0, healed = 0, leech = 0, sac = 0, blocked = 0, regen = 0, funnel = 0 }
  local pha, shAgg, ccAgg = petAggNew(), nil, nil        -- sim v248: demon health, Soul Harvesting, dazes / stuns
  local exDmg, exTime, preDmg, preTime = 0, 0, 0, 0
  local onFight, stop, planned = opt.onFight, opt.stop, n
  local pre = {}                                         -- what all fights of this run share (runSetup): new for every run
  local pay = opt.pay and not (cfg.options and cfg.options.dotEndCheck == false) and payCollector(cfg, pre, tbl) or nil
  for i = 0, planned - 1 do
    local fseed, fdur = WL.fightParams(cfg, i)
    local r = WL.simulateOnce(build, raceKey, cfg, { stats = stats, table = tbl, seed = fseed, duration = fdur, track = opt.track, pre = pre, payProbe = pay and i < pay.fights and pay.probe or nil })
    dpsList[i + 1] = r.dps; durSum = durSum + r.duration; lifeTaps = lifeTaps + r.lifeTaps; movingTaps = movingTaps + (r.movingTaps or 0)
    clipped = clipped + r.clipped; minMana = min(minMana, r.minMana); oom = oom + r.oom
    tapPct = tapPct + 100 * (r.tapTime or 0) / r.duration; idleSec = idleSec + r.idle; spiRegen = spiRegen + (r.manaFromSpirit or 0); sacMana = sacMana + (r.manaFromSac or 0)
    tpsSum = tpsSum + r.threat / r.duration; hp.min = min(hp.min, r.health.min)
    for j = 1, #HP_FIELDS do local k = HP_FIELDS[j]; hp[k] = hp[k] + (r.health[k] or 0) end
    exDmg = exDmg + r.exDmg; exTime = exTime + r.exTime; preDmg = preDmg + r.preDmg; preTime = preTime + r.preTime
    if r.petOomTime > 1e-9 then petOomFights = petOomFights + 1; petOomSec = petOomSec + r.petOomTime end
    if r.harvestCasts ~= nil then
      shAgg = shAgg or { casts = 0, kills = 0, mana = 0 }
      shAgg.casts = shAgg.casts + r.harvestCasts; shAgg.kills = shAgg.kills + r.harvests; shAgg.mana = shAgg.mana + r.manaFromHarvest
    end
    petAggAdd(pha, r)
    if r.cc then
      ccAgg = ccAgg or { dazes = 0, stuns = 0, stunImmune = 0 }
      ccAgg.dazes = ccAgg.dazes + r.cc.dazes; ccAgg.stuns = ccAgg.stuns + r.cc.stuns; ccAgg.stunImmune = ccAgg.stunImmune + r.cc.stunImmune
    end
    for k, b in pairs(r.bySpell) do
      local a = agg[k]
      if not a then
        a = { casts = 0, landed = 0, misses = 0, crits = 0, hits = 0, ticks = 0, tickCrits = 0, dmg = 0, castTime = 0, glances = 0, threat = 0 }
        agg[k] = a; rowOrder[#rowOrder + 1] = k
      end
      for j = 1, #ROW_FIELDS do local f = ROW_FIELDS[j]; a[f] = a[f] + (b[f] or 0) end
    end
    if onFight then onFight(i + 1, planned) end
    if WL.onTick then WL.onTick() end                    -- a short fight ends before the clock inside it is asked: once per fight as well
    if stop and i + 1 < planned and stop(i + 1, r.dps) then n = i + 1; break end
  end
  for _, a in pairs(agg) do for j = 1, #ROW_FIELDS do local f = ROW_FIELDS[j]; a[f] = a[f] / n end end
  for j = 1, #HP_FIELDS do local k = HP_FIELDS[j]; hp[k] = hp[k] / n end
  local sum = 0
  for i = 1, n do sum = sum + dpsList[i] end
  local mean = sum / n
  local sorted = {}
  for i = 1, n do sorted[i] = dpsList[i] end
  table.sort(sorted)
  local median = n % 2 == 1 and sorted[(n + 1) / 2] or (sorted[n / 2] + sorted[n / 2 + 1]) / 2
  local sq = 0
  for i = 1, n do sq = sq + (dpsList[i] - mean) * (dpsList[i] - mean) end
  local sd = math.sqrt(sq / max(1, n - 1))
  return {
    tps = tpsSum / n,
    health = { max = stats.maxHealth, min = hp.min, tapAvg = hp.tap, selfAvg = hp.self, healedAvg = hp.healed, leechAvg = hp.leech, sacAvg = hp.sac, blockedSecAvg = hp.blocked, regenAvg = hp.regen,
               funnelAvg = hp.funnel, demonArmor = WL.demonArmorOf and WL.demonArmorOf(cfg, build) or nil },   -- sim v248: Health Funnel, your Demon Armor (nil = off)
    petHealth = petAggDone(pha, n),                     -- sim v248: demon health
    cc = ccAgg and { dazes = ccAgg.dazes / n, stuns = ccAgg.stuns / n, stunImmune = ccAgg.stunImmune / n } or nil,   -- sim v248: per fight
    mana = { max = stats.maxMana, sacAvg = sacMana / n, spiritRegenAvg = spiRegen / n, tapTimePct = tapPct / n, petOomFightsPct = 100 * petOomFights / n,
             petOomSecAvg = petOomFights > 0 and petOomSec / petOomFights or 0, idleSecAvg = idleSec / n, oomAvg = oom / n,
             -- sim v248 (Soul Harvesting): per fight, Drain Soul casts on dying adds, kills, the Soul Harvest part of the Spirit regeneration
             harvest = shAgg and { castsAvg = shAgg.casts / n, killsAvg = shAgg.kills / n, manaAvg = shAgg.mana / n } or nil },
    build = build, race = raceKey, stats = stats, table = tbl, iterations = n,
    dps = mean, dpsMedian = median, dpsSd = sd, dpsMin = sorted[1], dpsMax = sorted[n],
    dpsList = dpsList,                                  -- every fight's DPS in order (item comparisons pair them up)
    dpsErr = 1.96 * sd / math.sqrt(n),
    dotEnd = pay and pay.rows() or nil,                 -- sim v304: the seconds behind the end-of-fight DoT check
    dpsPre = preTime ~= 0 and preDmg / preTime or nil, dpsExec = exTime ~= 0 and exDmg / exTime or nil,
    execPct = cfg.fight.executePct,
    bySpell = agg, avgDuration = durSum / n, lifeTaps = lifeTaps / n, movingTaps = movingTaps / n, minMana = minMana, clipped = clipped / n,
  }
end

-- Stat weights: DPS gained per 1 SP, per 1% hit, per 1% crit, per 1% haste, per 1 Int, per 1 Spell Pierce.
-- Common random numbers: the baseline and every +stat run use the same seeds, so most of the noise cancels.
-- Sim v288: how much of stat k the run adds. Hit only counts up to the cap (combat.maxHitPct): with less room than the step the run adds
-- exactly the room, so that the weight is per 1% you can still use; with under 0.5% of room, too small a step to measure, it
-- takes 2% away instead. At or over the cap the step stays (more hit: no gain).
function WL.weightStep(build, raceKey, cfg, k)
  local d = cfg.weightDeltas[k]
  if k ~= 'hitPct' or not build then return d end
  local room = cfg.combat.maxHitPct - WL.computeStats(build, raceKey, cfg).hitPctUncapped
  if not (room > 1e-6) or room >= d then return d end
  return room < 0.5 and -d or room
end
function WL.statWeightRun(build, raceKey, cfg, n, k, onFight)
  local c = cfg
  if k then
    c = copy(cfg); c.extra = c.extra or {}
    c.extra[k] = (c.extra[k] or 0) + WL.weightStep(build, raceKey, cfg, k)
  end
  return WL.simulate(build, raceKey, c, { iterations = n, onFight = onFight }).dps
end
-- Pet melee hit: 8/17 of your spell hit above the base, from the hit stat itself (not capped). Her spells keep your hit.
function WL.petMeleeHit(stats, cb)
  local t = cb.petMelee
  return max(0, stats.hitPctUncapped - cb.baseHitPct) * (t.hitFromSpell ~= nil and t.hitFromSpell or 1)
end
-- Sim v281: a race whose fights deal damage by its maximum health (Undead: Touch of the Grave) gets the Stamina weight too.
function WL.raceHealthDps(raceKey)
  local r = WL.RACES and WL.RACES[raceKey]
  for _, x in ipairs(r and r.racials or {}) do if (x.maxHealthPct or 0) > 0 then return true end end
  return false
end
function WL.weightKeysFor(keys, raceKey)
  for i = 1, #keys do if keys[i] == 'sta' then return keys end end
  if not WL.raceHealthDps(raceKey) then return keys end
  local out = {}
  for i = 1, #keys do out[i] = keys[i] end
  out[#out + 1] = 'sta'
  return out
end
-- build, raceKey: whose weights these are (for the step of hit, WL.weightStep).
function WL.combineWeights(cfg, base, dpsByKey, build, raceKey)
  local out = { base = base }
  for k, d in pairs(dpsByKey) do out[k] = (d - base) / WL.weightStep(build, raceKey, cfg, k) end
  return out
end
