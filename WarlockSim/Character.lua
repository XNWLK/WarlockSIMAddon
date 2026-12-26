-- From a character as the game shows it to something the sim can play. No game API in this file (Reader.lua does the
-- reading); tools/check-character.js runs it outside the game.
--   WL.gearFromSheet    the character sheet's totals -> the sim's "gear" numbers (what is left when the sim's own additions
--                       are taken off again: race, talents, the pet, the raid buffs that were on you while reading, some elixirs)
--   WL.bestTemplate     the ready build whose talents are closest to yours
--   WL.characterBuild   your talents and pet + a build's priority list = a build the sim can play
local ADDON, WL = ...
if WL.notWarlock then return end   -- not a Warlock: nothing of the addon loads (Class.lua)
local copy, indexOf = WL.copy, WL.indexOf

local function round4(x) return math.floor(x * 10000 + 0.5) / 10000 end

-- World buffs (Xn, 2026-12-22: "take rallying cry off ... do it with all world buffs"): what one on you adds is taken off
-- your numbers and never added by itself. Values and spell ids from the client's data: `outer` = the buff you see, whose
-- text says "No effect while in a raid instance"; `inner` = the hidden aura beside it that carries the stats (both have the
-- same name). anywhere: its text names no raid, so it counts there too. byId: only told apart by its id (another version of
-- the same buff). all = flat, to all stats; pct = share of a stat; damage = damage done, which no number on the sheet shows.
-- Warchief's Blessing / Might of Stormwind is not here: the sim has it as a consumable (worldBuff, Reader.lua).
WL.WORLD_BUFFS = {
  { key = 'rallyingCry', name = 'Rallying Cry of the Dragonslayer', outer = 22888, inner = 1304452, sp = 80, critPct = 10 },
  { key = 'rallyingCryCrit', name = 'Rallying Cry of the Dragonslayer', outer = 355363, anywhere = true, byId = true, critPct = 10 },
  { key = 'fengus', name = "Fengus' Ferocity", outer = 22817, inner = 1304759, sp = 115 },
  { key = 'songflower', name = 'Songflower Serenade', outer = 15366, inner = 1304690, critPct = 5, all = 15 },
  { key = 'slipkik', name = "Slip'kik's Savvy", outer = 22820, inner = 1304751, critPct = 3 },
  { key = 'moldar', name = "Mol'dar's Moxie", outer = 22818, inner = 1304753, pct = { sta = 15 } },
  { key = 'zandalar', name = 'Spirit of Zandalar', outer = 24425, outer2 = 355365, anywhere = true, pct = { int = 15, spi = 15, sta = 15 } },
  { key = 'saygeInt', name = "Sayge's Dark Fortune of Intelligence", outer = 23766, inner = 1304772, pct = { int = 10 } },
  { key = 'saygeSpi', name = "Sayge's Dark Fortune of Spirit", outer = 23738, inner = 1304775, pct = { spi = 10 } },
  { key = 'saygeSta', name = "Sayge's Dark Fortune of Stamina", outer = 23737, inner = 1304778, pct = { sta = 10 } },
  { key = 'saygeDamage', name = "Sayge's Dark Fortune of Damage", outer = 23768, inner = 1304769, damage = 10 },
}
-- What the world buffs of `list` (their keys: state.world) add together: flat sp, critPct and all stats added up, the
-- shares of a stat multiplied ({ int = 1.15 * 1.1, ... }). nil when nothing of it is on the sheet.
function WL.worldBuffStats(list)
  local on, any = {}, false
  for _, k in ipairs(type(list) == 'table' and list or {}) do if type(k) == 'string' then on[k] = true end end
  local s = { sp = 0, critPct = 0, all = 0, mult = { int = 1, spi = 1, sta = 1 } }
  for _, w in ipairs(WL.WORLD_BUFFS) do
    if on[w.key] then
      s.sp, s.critPct, s.all = s.sp + (w.sp or 0), s.critPct + (w.critPct or 0), s.all + (w.all or 0)
      for k, v in pairs(w.pct or {}) do s.mult[k] = s.mult[k] * (1 + v / 100) end
      if w.sp or w.critPct or w.all or w.pct then any = true end
    end
  end
  return any and s or nil
end

-- sheet: { int, spi, sta, sp, spShadow, spFire, hit, crit, haste, mp5, pierce, spellPen } - totals read off the character
-- (spellPen: added up from the items worn; spellHaste: the share of haste that is spell haste only, the Spellstone's).
-- state: { situSp (sim v283: spell power of worn items' bonuses that hold only in one kind of area, at night or while standing
-- still and that were on you while reading: the fight adds them itself where they hold), situPierce, situMp5 (the same of the zone
-- trinkets), world = { key, ... } (the world buffs that were on you: WL.WORLD_BUFFS, taken off and not added by the sim),
-- raceKey, talents, pet, sacrifice, buffs = { buffKey = true }, consumables = { key = true } (those the sim adds itself, or
-- for the world buff when it is ticked; any other that was on you stays in the numbers), prepull = true (an item's buff put
-- up before the pull was on you), hitHasSuppression } - as it was while reading.
-- worn: what you wore while reading (WL.wornGearBuilder below). The buff of a worn item that is used before the pull is taken
-- off too when it was on you: the sim adds it itself for whoever wears the item. Not worn: a party member's; since sim v263
-- the reader puts it in buffs as Headmaster's Charge (party member) (taken off here, Raid setup decides); a state read before
-- that has prepull = true without the item, and the buff stays in the numbers, as any buff the sim does not know.
function WL.gearFromSheet(sheet, state, worn)
  local cfg = copy(WL.DEFAULT_CONFIG)
  for k, b in pairs(cfg.buffs) do b.on = state.buffs and state.buffs[k] and true or false end
  local cons = type(state.consumables) == 'table' and state.consumables or {}
  for k, c in pairs(cfg.consumables) do c.on = cons[k] == true end
  local g = { name = 'From your character', sp = 0, shadowSp = 0, fireSp = 0, hitPct = 0, critPct = 0, critIncludesAll = false, hastePct = 0,
              pierce = 0, spellPen = 0, int = 0, spi = 0, sta = 0, mp5 = 0 }
  cfg.gear = g
  cfg.extra = {}
  local pp = state.prepull == true and WL.prepullWorn(worn) or nil
  if pp then cfg.gearBuilder = { on = true, slots = { [pp.slot] = { id = pp.id } }, enchants = {} } end
  local build = { talents = state.talents or {}, pet = state.pet, sacrifice = state.sacrifice, oil = 'none', rotation = {} }
  local race = WL.RACES[state.raceKey] and state.raceKey or WL.BASELINE_RACE
  local function solve(field, get, target)
    g[field] = 0
    local a = get(WL.computeStats(build, race, cfg))
    g[field] = 100
    local b = get(WL.computeStats(build, race, cfg))
    local slope = (b - a) / 100
    g[field] = slope ~= 0 and round4((target - a) / slope) or 0
  end
  solve('int', function(s) return s.int end, sheet.int or 0)
  solve('spi', function(s) return s.spi end, sheet.spi or 0)
  solve('sta', function(s) return s.sta end, sheet.sta or 0)
  solve('sp', function(s) return s.sp end, (sheet.sp or 0) - (state.situSp or 0))
  -- Shadow / Fire spell power that the sim adds itself is taken off too: of an elixir (Shadow Power, Fire Power) named in
  -- state.consumables. The reader leaves those in your numbers; the list of Raid setup names them (worthCharacter in Core.lua).
  local own = WL.computeStats(build, race, cfg).schoolSp
  g.shadowSp = math.max(0, round4((sheet.spShadow or sheet.sp or 0) - (sheet.sp or 0) - (own.shadow or 0)))
  g.fireSp = math.max(0, round4((sheet.spFire or sheet.sp or 0) - (sheet.sp or 0) - (own.fire or 0)))
  local supp = WL.talentValue(build, 'suppression', 'hitPct')
  solve('hitPct', function(s) return s.hitPctUncapped end, cfg.combat.baseHitPct + (sheet.hit or 0) + (state.hitHasSuppression and 0 or supp))
  -- Sim v268: the world buff's cast speed is a factor of its own (speedMult, not in hastePct); when it was on you
  -- the sheet's haste is taken as your haste times it: (1 + haste) / speed - 1.
  local sm = WL.computeStats(build, race, cfg).speedMult or 1
  solve('hastePct', function(s) return s.hastePct end, sm ~= 1 and ((1 + (sheet.haste or 0) / 100) / sm - 1) * 100 or (sheet.haste or 0))
  -- Sim v302: the Spellstone's 2% speeds up your spells and your demon's, not its swings: WL.computeStats leaves it out of those.
  local stoneHaste = math.min(tonumber(sheet.spellHaste) or 0, g.hastePct)
  if stoneHaste > 0 then g.spellHastePct = round4(stoneHaste) end
  -- Blessing of Wisdom and Mana Spring give their mana as ticks (the sim's mp5Tick): the game's sheet MP5 (GetManaRegen)
  -- does not count them, so they are not taken off it (a player's sheet: MP5 10 with Blessing of Wisdom's 40 on, 2026-12-18).
  solve('mp5', function(s) return s.mp5 - (s.mp5Tick or 0) end, (sheet.mp5 or 0) - (tonumber(state.situMp5) or 0))
  solve('pierce', function(s) return s.pierce end, (sheet.pierce or 0) - (tonumber(state.situPierce) or 0))
  solve('spellPen', function(s) return s.spellPen end, sheet.spellPen or 0)
  solve('critPct', function(s) return s.critPct end, sheet.crit or 0)     -- it depends on the Intellect found above
  -- World buffs, last: everything above was found with the sheet as it was. The stats once more without their shares; what
  -- they add flat goes off where your gear's stats are (Blessing of Kings raises it as well); with the Intellect goes the
  -- crit it gave on the sheet, once.
  local wb = WL.worldBuffStats(state.world)
  if wb then
    local int = g.int
    for _, k in ipairs({ 'int', 'spi', 'sta' }) do
      if wb.mult[k] ~= 1 then solve(k, function(s) return s[k] end, (sheet[k] or 0) / wb.mult[k]) end
      g[k] = round4(g[k] - wb.all)
    end
    g.sp = round4(g.sp - wb.sp)
    g.critPct = round4(g.critPct - wb.critPct - (int - g.int) * cfg.combat.critPerInt)
  end
  return g
end

-- The build (of `builds`, a list) that shares the most talent points with `talents`; its key, or nil.
function WL.bestTemplate(talents, builds, pet)
  local best, bestScore
  for i = 1, #builds do
    local b, score = builds[i], 0
    for k, pts in pairs(talents or {}) do score = score + math.min(pts, b.talents[k] or 0) end
    if pet and b.pet == pet then score = score + 0.5 end                -- a tie goes to the build with your demon
    if not bestScore or score > bestScore then best, bestScore = b, score end
  end
  return best and best.key or nil
end

local NEEDS_PET = { searingPainBrand = true, lifeTapPet = true, swapToImp = true, swapToSuccubus = true }
local SWAP_TALENTS = { 'demonicSacrifice', 'demonicPact', 'felDomination' }
-- char: { talents, pet, sacrifice, oil }; template: a build whose priority list is used.
-- The build's own rules ('rule:N'), groups ('group:Name') and variables go with the list, as copies.
-- Returns the build and a list of plain sentences about what had to be changed.
function WL.characterBuild(char, template)
  local t, notes = char.talents or {}, {}
  local function has(k) return (t[k] or 0) > 0 end
  local b = { key = 'character', short = 'My character', name = 'My character', talents = copy(t), pet = char.pet, sacrifice = char.sacrifice,
              oil = WL.OILS[char.oil or 'none'] and (char.oil or 'none') or 'none', rotation = {}, params = copy(template.params) }
  if b.sacrifice and not has('demonicSacrifice') then
    notes[#notes + 1] = 'No sacrifice: you do not have the Demonic Sacrifice talent.'; b.sacrifice = nil
  end
  if b.sacrifice and b.pet and not has('demonicPact') then
    notes[#notes + 1] = 'A demon is out, so the sacrifice was dropped: keeping both needs Demonic Pact.'; b.sacrifice = nil
  end
  if b.sacrifice and b.pet and b.sacrifice == b.pet then
    notes[#notes + 1] = 'The sacrificed demon cannot be the one that is out: the sacrifice was dropped.'; b.sacrifice = nil
  end
  -- The build's variables that can be read (a build saved by an older version of the addon can have lost numbers of its
  -- conditions). What refers to one that cannot is not readable either, so this goes on until nothing more falls out.
  local good = { vars = type(template.vars) == 'table' and copy(template.vars) or {} }
  local function readable(cond) return #WL.condErrors(cond, good, '') == 0 end   -- the test of WL.validateBuild
  local again = true
  while again do
    again = false
    for k, v in pairs(good.vars) do
      local ok = type(v) == 'table' and type(k) == 'string' and #k <= 30 and k:match('^%a[%w_ %-]*$') ~= nil
      if ok and v.cond ~= nil then ok = readable(v.cond)
      elseif ok then ok = type(v.num) == 'number' and v.num == v.num and math.abs(v.num) ~= math.huge end
      if not ok then good.vars[k] = nil; again = true end
    end
  end
  local actWhen = type(template.actWhen) == 'table' and template.actWhen or {}
  local ready = WL.BUILD_BY_KEY[template.key] == template      -- one of the sim's own builds
  local dropped, broken = {}, {}                               -- names of what is left out: talent or demon missing; condition not readable
  local function leaveOut(a, list)
    if list[a] then return end
    list[a] = true
    local n = a:match('^rule:(%d+)$')
    local r = n and template.rules[tonumber(n) + 1]
    if r and ready and not r.name then                         -- a ready build's early recast of a spell that has its own line: that line is named
      if not indexOf(template.rotation, r.spell) then list[#list + 1] = WL.SPELLS[r.spell].name end
    elseif r and not readable(r.when) then list[#list + 1] = (r.name and (r.name .. ': ') or '') .. WL.SPELLS[r.spell].name   -- its condition has no words
    elseif not r and not readable(actWhen[a]) then list[#list + 1] = WL.actionLabel({ params = template.params }, a)
    else list[#list + 1] = WL.actionLabel(template, a) end
  end
  -- The build's own rules: those whose spell you know (the talent it needs, if any). They move up over the ones left out,
  -- so 'rule:N' in the list and in the groups gets its new number.
  local rules, newKey = {}, {}
  local from = type(template.rules) == 'table' and template.rules or {}
  for i = 1, #from do
    local r = from[i]
    if type(r) == 'table' and indexOf(WL.RULE_SPELLS, r.spell) then
      local need = WL.SPELLS[r.spell].talent
      if need and not has(need) then newKey[i - 1] = dropped       -- left out: the list it is named in
      elseif not readable(r.when) then newKey[i - 1] = broken
      else rules[#rules + 1] = copy(r); newKey[i - 1] = string.format('rule:%d', #rules - 1) end
    end
  end
  -- An entry of the list as it is kept, or nil.
  local function kept(a)
    local n = type(a) == 'string' and a:match('^rule:(%d+)$')
    if n then
      local k = newKey[tonumber(n)]
      if type(k) == 'table' then leaveOut(a, k); return nil end
      return k
    end
    local A = WL.ACTIONS[a]
    local ok = A ~= nil
    local g = WL.GATED_ACTIONS[a]
    if ok and g and not has(g) then ok = false end
    if ok and a == 'shadowburnSnF' and not has('shadowburn') then ok = false end
    if ok and a == 'conflagrateSnF' and not has('conflagrate') then ok = false end
    if ok and NEEDS_PET[a] and not b.pet then ok = false end
    if ok and (a == 'swapToImp' or a == 'swapToSuccubus') then
      for j = 1, 3 do if not has(SWAP_TALENTS[j]) then ok = false end end
      if b.pet == (a == 'swapToImp' and 'imp' or 'succubus') then ok = false end
    end
    if not A then return nil end
    if not ok then leaveOut(a, dropped); return nil end
    if not readable(actWhen[a]) then leaveOut(a, broken); return nil end   -- cast without its condition it would be wrong
    return a
  end
  local groups = {}                                            -- [name] = its kept entries (one level: a group holds no group)
  local function group(name)
    local g = type(template.groups) == 'table' and template.groups[name]
    if type(g) ~= 'table' then return nil end
    if not groups[name] then
      local l = {}
      for i = 1, #g do l[#l + 1] = kept(g[i]) end
      groups[name] = l
    end
    return #groups[name] > 0 and groups[name] or nil
  end
  for i = 1, #template.rotation do
    local a = template.rotation[i]
    local name = type(a) == 'string' and a:match('^group:(.+)$')
    local k
    if name then k = group(name) and a or nil else k = kept(a) end   -- a group with nothing left goes too
    if k and not indexOf(b.rotation, k) then b.rotation[#b.rotation + 1] = k end
  end
  for name, l in pairs(groups) do if #l == 0 then groups[name] = nil end end
  if next(groups) ~= nil then b.groups = groups end            -- the groups the list uses
  if #rules > 0 then b.rules = rules end
  if next(good.vars) ~= nil then b.vars = good.vars end        -- named conditions and numbers
  local all = WL.expandGroups(b)
  for k, w in pairs(actWhen) do                                -- conditions on the actions that were kept (Wrack waits for its DoTs)
    if indexOf(all, k) then b.actWhen = b.actWhen or {}; b.actWhen[k] = copy(w) end
  end
  -- The filler: a built-in one or a rule without a condition, also inside a group. A filler with a condition is no filler:
  -- the one below it is.
  local filler
  for i = 1, #b.rotation do
    local name = b.rotation[i]:match('^group:(.+)$')
    local l = name and b.groups[name] or { b.rotation[i] }
    for j = 1, #l do
      local A = WL.actionOf(l[j], b)
      if A and A.filler then
        filler = i
        if name then for x = #l, j + 1, -1 do table.remove(l, x) end end   -- nothing below the filler is ever cast
        break
      end
    end
    if filler then break end
  end
  if not filler then
    if b.actWhen and b.actWhen.shadowBolt then                 -- Shadow Bolt is in the list with a condition: the filler is a line of its own
      b.rules = b.rules or {}
      b.rules[#b.rules + 1] = { spell = 'shadowBolt' }
      b.rotation[#b.rotation + 1] = string.format('rule:%d', #b.rules - 1)
    else b.rotation[#b.rotation + 1] = 'shadowBolt' end
    notes[#notes + 1] = 'Shadow Bolt is the filler: you do not have the talent for the filler of "' .. (template.short or template.key or '?') .. '".'
  elseif filler < #b.rotation then
    for i = #b.rotation, filler + 1, -1 do table.remove(b.rotation, i) end
  end
  if #dropped > 0 then notes[#notes + 1] = 'Left out of the priority list (talent or demon missing): ' .. table.concat(dropped, '; ') .. '.' end
  if #broken > 0 then
    notes[#notes + 1] = 'Left out of the priority list, because ' .. (#broken == 1 and 'this line of the loaded build is' or 'these lines of the loaded build are') ..
      ' incomplete (the condition cannot be read): ' .. table.concat(broken, '; ') .. '. Load the build code again on the Codes page to bring ' .. (#broken == 1 and 'it' or 'them') .. ' back.'
  end
  if template.timeline then
    b.timeline = {}
    for i = 1, #template.timeline do
      local e = template.timeline[i]
      local s = WL.SPELLS[e.k]
      if s and not (s.talent and not has(s.talent)) then b.timeline[#b.timeline + 1] = { t = e.t, k = e.k } end
    end
    if #b.timeline == 0 then b.timeline = nil end
  end
  b.params = WL.cleanParams(b.params, WL.actionsInUse(b))
  b.ranks = WL.cleanRanks and WL.cleanRanks(template.ranks) or nil   -- sim v238: the spell ranks of the build the list comes from
  return b, notes
end

-- ---------- spell ranks (sim v238: build.ranks; WL.SPELL_RANKS) ----------
-- The spells of build b whose rank can be picked: those its priority, rules, groups and timeline can cast (and Life Tap,
-- which every build casts), in the sim's order, each with more than one rank; plus 'nightfall' when the build has the
-- Nightfall talent and casts Shadow Bolt. (custom-builds.js rankableSpells; kept if the engine has it already.)
WL.ACTION_CASTS = WL.ACTION_CASTS or { bane = { 'baneOfDoom', 'baneOfAgony' }, shadowTrance = { 'shadowBolt' }, lifeTapPet = { 'lifeTap' }, lifeTapBelow = { 'lifeTap' },
  lifeTapNeed = { 'lifeTap' }, wrackDots = { 'wrack' }, shadowBoltMax = {}, multiDot = { 'curseOfElements', 'corruption', 'baneOfAgony', 'immolate', 'siphonLife' }, shadowburnSnF = { 'shadowburn' },
  conflagrateSnF = { 'conflagrate' }, conflagrateExpire = { 'conflagrate' }, shadowBoltSpread = { 'shadowBolt' }, isbUpkeep = { 'shadowBolt' }, deathCoilFinisher = { 'deathCoil' },
  searingPainBrand = { 'searingPain' }, soulFireShards = { 'soulFire' }, searingPainExecute = { 'searingPain' }, searingPainDecimation = { 'searingPain' },
  activateTrinket = {}, swapToImp = {}, swapToSuccubus = {} }
if not WL.rankableSpells then
  function WL.rankableSpells(b)
    local used, t = { lifeTap = true }, (b and type(b.talents) == 'table') and b.talents or {}
    local inUse = WL.expandGroups(b or {}, (b and b.rotation) or {})
    for _, g in pairs((b and type(b.groups) == 'table') and b.groups or {}) do for i = 1, #g do inUse[#inUse + 1] = g[i] end end
    for _, a in ipairs(inUse) do
      local n = type(a) == 'string' and a:match('^rule:(%d+)$')
      local r = n and type(b.rules) == 'table' and b.rules[tonumber(n) + 1]
      if r then used[r.spell] = true
      else
        local list = WL.ACTION_CASTS[a] or (WL.SPELLS[a] and { a } or {})
        for i = 1, #list do used[list[i]] = true end
      end
    end
    for _, e in ipairs((b and type(b.timeline) == 'table') and b.timeline or {}) do if type(e) == 'table' and WL.SPELLS[e.k] then used[e.k] = true end end
    local out = {}
    for _, k in ipairs(WL.SPELL_ORDER) do
      local s = WL.SPELLS[k]
      if used[k] and WL.ranksOf and WL.ranksOf(k) and not (s.talent and not t[s.talent]) then out[#out + 1] = k end
    end
    if t.nightfall and used.shadowBolt and WL.ranksOf and WL.ranksOf('shadowBolt') then out[#out + 1] = 'nightfall' end
    return out
  end
end
-- A build's own spell ranks in words ("Shadow Bolt Rank 8, Shadow Bolt on Shadow Trance Rank 4"), in the sim's order; ''
-- when it has none.
function WL.ranksText(ranks)
  local r = WL.cleanRanks and WL.cleanRanks(ranks)
  if not r then return '' end
  local out = {}
  for _, k in ipairs(WL.SPELL_ORDER) do if r[k] then out[#out + 1] = WL.SPELLS[k].name .. ' Rank ' .. r[k] end end
  if r.nightfall then out[#out + 1] = WL.SPELLS.shadowBolt.name .. ' on Shadow Trance Rank ' .. r.nightfall end
  return table.concat(out, ', ')
end
-- Your character casts no rank you do not know (Xn has not decided this: my choice, sim v238). known = { spell key = the
-- highest rank you know } (Reader.lua, from your spell book); a spell the build would cast at a higher rank ("Highest", or
-- the rank its build code picked) is cast at the highest one you know, and so is Shadow Bolt under Shadow Trance. Only at
-- level 60: below it the sim plays a level 60 Warlock with level 60 spells (as before). Changes b.ranks; returns the
-- sentences for the notes (only the spells the build casts are named).
function WL.characterRanks(b, known, cfg, level)
  local notes = {}
  if type(known) ~= 'table' or type(WL.SPELL_RANKS) ~= 'table' or not WL.highestRank or not WL.rankEntry then return notes end
  if (tonumber(level) or 60) < 60 then return notes end
  local casts = {}
  for _, k in ipairs(WL.rankableSpells(b)) do casts[k] = true end
  local lower = {}
  local function cap(key, spell)
    local kn = tonumber(known[spell])
    local hi = WL.highestRank(spell, cfg)
    if not (kn and hi and WL.rankEntry(spell, kn)) then return end
    local want = (type(b.ranks) == 'table' and b.ranks[key] and WL.rankEntry(spell, b.ranks[key])) and b.ranks[key] or hi.rank
    if want > kn then
      b.ranks = type(b.ranks) == 'table' and b.ranks or {}
      b.ranks[key] = kn
      if key ~= 'nightfall' and casts[key] then lower[#lower + 1] = string.format('%s Rank %d (not Rank %d)', WL.SPELLS[spell].name, kn, want) end
    end
  end
  for _, k in ipairs(WL.SPELL_ORDER) do if WL.SPELL_RANKS[k] then cap(k, k) end end
  cap('nightfall', 'shadowBolt')
  casts.shadowBoltMax = WL.castsBoltMax(b)                      -- sim v289: "Shadow Bolt (highest rank)" beside a low-rank one
  if casts.shadowBoltMax then cap('shadowBoltMax', 'shadowBolt') end
  if #lower > 0 then
    notes[1] = 'Cast at the highest rank you know (your spell book): ' .. table.concat(lower, ', ') .. '. Learn the higher rank and press Sim again to see it.'
  end
  return notes
end

-- ---------- the hit and crit your talents add (My DPS page, Xn 2026-12-09: "ye build it") ----------
-- The sim adds these itself: Suppression's hit (the game's sheet hit has it already: As gear has it taken out), and the crit
-- talents for the spells they work on (not in the sheet's crit, which is the lowest spell school's). Returns the short line,
-- the tooltip, and the chance to hit a level 63 boss with your gear and these talents.
WL.TALENT_HIT_CRIT = {
  { key = 'suppression', field = 'hitPct', short = '%s hit', long = '%s hit with all your spells' },
  { key = 'malevolence', field = 'shadowCritPct', short = '%s Shadow crit', long = '%s crit with your Shadow spells' },
  { key = 'agonizingFlames', field = 'spCritPct', short = '%s Searing Pain crit', long = '%s crit with Searing Pain' },
  { key = 'fireAndBrimstone', field = 'conflagCritPct', short = '%s Conflagrate crit', long = '%s crit with Conflagrate' },
}
function WL.talentHitCrit(talents, gearHitPct, cfg)
  local b = { talents = type(talents) == 'table' and talents or {} }
  local cb = ((cfg and cfg.combat) and cfg or WL.DEFAULT_CONFIG).combat
  local function pct(x) return '+' .. ((x == math.floor(x)) and string.format('%d', x) or string.format('%.1f', x)) .. '%' end
  local short, long, supp = {}, {}, 0
  for _, e in ipairs(WL.TALENT_HIT_CRIT) do
    local t = WL.TALENT_BY_KEY[e.key]
    local pts = tonumber(b.talents[e.key]) or 0
    if t and t.v and t.v[e.field] and pts > 0 then
      local v = WL.talentValue(b, e.key, e.field) or 0
      if v ~= 0 then
        if e.key == 'suppression' then supp = v end
        short[#short + 1] = string.format(e.short, pct(v))
        long[#long + 1] = string.format('%s %d/%d: %s', t.name, pts, t.ranks or pts, string.format(e.long, pct(v)))
      end
    end
  end
  local raw = cb.baseHitPct + (tonumber(gearHitPct) or 0) + supp
  local chance = math.min(cb.maxHitPct, raw)
  local over = raw - cb.maxHitPct
  local line = (#short > 0 and ('Talents: ' .. table.concat(short, ', ')) or 'Talents: no hit or crit')
    .. string.format('   Boss hit chance: %s%%', (chance == math.floor(chance)) and string.format('%d', chance) or string.format('%.1f', chance))
    .. (over > 0.05 and string.format(' (%.1f%% over the cap)', over) or '')
  local tipText = (#long > 0 and (table.concat(long, '\n') .. '\n\n') or 'None of your talents adds hit or crit.\n\n')
    .. 'Hit: the hit on your character sheet already has Suppression in it. "As gear" shows it without, and the sim adds the hit of the talents it plays.\n\n'
    .. 'Crit: the crit on your character sheet is that of your lowest spell school, without these talents. The sim adds them for the spells they work on.\n\n'
    .. string.format('Boss hit chance: %d%% against a level 63 boss, plus your hit (gear and talents), at most %d%%.', cb.baseHitPct, cb.maxHitPct)
  return line, tipText, chance
end

-- ---------- the trinkets and main-hand enchant you wear, for the fight (WL.TRINKET_FX / WL.ENCHANT_FX) ----------
-- worn = { trinket1 = item id, trinket2 = item id, mainHand = item id, offHand = item id, mainEnchant = enchant id,
--          items = { [inventory slot] = item id } (every worn item: the pieces of sets with a bonus the fight plays) } (Reader.lua).
WL.FX_SLOTS = { [13] = 'trinket1', [14] = 'trinket2', [16] = 'mainHand', [17] = 'offHand' }   -- inventory slot -> the fight's slot name (off hand: Book of the Dead)
-- The other inventory slots by the website's gear-builder names (sim v251: WL.ITEM_FX items worn there, Gharalis' Nightmare on
-- the neck, Footwraps of the Fallen Watch on the feet, are found by that name).
WL.INV_SLOT_KEYS = { [1] = 'head', [2] = 'neck', [3] = 'shoulder', [4] = 'shirt', [5] = 'chest', [6] = 'waist', [7] = 'legs', [8] = 'feet', [9] = 'wrist',
  [10] = 'hands', [11] = 'finger1', [12] = 'finger2', [15] = 'back', [18] = 'ranged', [19] = 'tabard' }
-- The inventory slot of a worn on-use item the fight plays (its slot name), and the choice when to use them (options.trinketUse) for every
-- slot that can hold one: the trinkets, an off hand (Book of the Dead), since sim v294 a head, chest, back and main hand.
local USE_INV = { trinket1 = 13, trinket2 = 14, offHand = 17, mainHand = 16, head = 1, chest = 5, back = 15 }
function WL.useSlotInv(slot) return USE_INV[slot] end
function WL.setTrinketUse(cfg, v)
  local t = {}
  for k in pairs(USE_INV) do t[k] = v end
  cfg.options.trinketUse = t
end
-- The pieces of a set are counted from gearBuilder.sets (slots like gearBuilder.slots) when it is there: an item sim plays
-- the new item with its own effect and your sets as they were (ItemUI.lua, "Item" beside "Set bonus").
local function setsFrom(cfg)
  local gb = type(cfg) == 'table' and cfg.gearBuilder
  if type(gb) == 'table' and type(gb.sets) == 'table' then return { gearBuilder = { on = gb.on, slots = gb.sets } } end
  return cfg
end
do
  local setFx, pieces = WL.equippedSetFx, WL.setPiecesWorn
  function WL.equippedSetFx(cfg) return setFx(setsFrom(cfg)) end
  function WL.setPiecesWorn(cfg) return pieces(setsFrom(cfg)) end
end
-- The fight's cfg.gearBuilder for what you wear, or nil when nothing of it has an effect the sim knows. sets (optional):
-- what the set bonuses are counted from instead ({ items = ... } as worn).
function WL.wornGearBuilder(worn, sets)
  if type(worn) ~= 'table' then return nil end
  local gb = { on = true, slots = {}, enchants = {} }
  if type(sets) == 'table' and type(sets.items) == 'table' then
    gb.sets = {}
    for inv, id in pairs(sets.items) do gb.sets['inv' .. inv] = { id = id } end
  end
  for _, k in ipairs({ 'trinket1', 'trinket2', 'mainHand', 'offHand' }) do if worn[k] then gb.slots[k] = { id = worn[k] } end end
  if not worn.offHand and type(worn.items) == 'table' and worn.items[17] then gb.slots.offHand = { id = worn.items[17] } end   -- read before the off hand was kept on its own
  if worn.mainEnchant then gb.enchants.mainHand = { id = worn.mainEnchant } end
  if type(worn.items) == 'table' then for inv, id in pairs(worn.items) do if not WL.FX_SLOTS[inv] then gb.slots[WL.INV_SLOT_KEYS[inv] or ('inv' .. inv)] = { id = id } end end end
  local c = { gearBuilder = gb }
  if #WL.equippedTrinkets(c) == 0 and #WL.equippedEnchantFx(c) == 0 and #WL.equippedSetFx(c) == 0 and #WL.equippedItemFx(c) == 0
    and #WL.setEquipFx(c) == 0 and WL.gearTapPct(c) == 0                       -- sim v251: set bonuses against a kind of enemy, Life Tap's mana
    and WL.gearCastRed(c, 'immolate') == 0                                        -- sim v285: the PvP sets' faster Immolate
    and not (WL.gearHp5 and WL.gearHp5(c) > 0) then return nil end                -- sim v238: health per 5 sec. of worn items regenerates in the fight
  return gb
end
-- What you wear with the item in inventory slot `inv` changed to `id` (nil = the slot empty). The enchant stays on the
-- main hand, as the stats of your enchants do in an item sim; an empty main hand has no enchant.
function WL.wornSwap(worn, inv, id)
  local w = copy(worn or {})
  local k = WL.FX_SLOTS[inv]
  if k then w[k] = id end
  if type(w.items) == 'table' then w.items = copy(w.items); w.items[inv] = id end
  return w
end
-- Items whose use you put up before the pull and that lasts the whole fight (WL.ITEM_FX prepull: Headmaster's Charge, +20
-- Intellect for the party), in the slot the sim counts it from. { slot, id, fx } of the one you wear, or nil.
function WL.prepullWorn(worn)
  if type(worn) ~= 'table' then return nil end
  for id, fx in pairs(WL.ITEM_FX or {}) do
    if fx.prepull and fx.slot and tonumber(worn[fx.slot]) == tonumber(id) then return { slot = fx.slot, id = tonumber(id), fx = fx } end
  end
  return nil
end
-- What an item like that gives, as item stats ({ int = 20 }), and in words.
function WL.prepullStats(fx)
  local p, s = fx and fx.prepull or {}, {}
  for _, k in ipairs({ 'int', 'spi', 'sta' }) do if (p[k] or 0) ~= 0 then s[k] = p[k] end end
  return s
end
function WL.prepullText(fx)
  return WL.describeStats(WL.prepullStats(fx), true) .. ', used before the pull'
end
-- An item sim of such an item while its buff is in your numbers already (it was on you while you were read, without the item
-- worn: somebody else's, or yours before you swapped): its stats, to be left out of the new item so that they count once; else nil.
function WL.prepullTwice(ch, after)
  if type(ch) ~= 'table' or type(ch.state) ~= 'table' or ch.state.prepull ~= true or WL.prepullWorn(ch.worn) then return nil end
  local pp = WL.prepullWorn(after)
  return pp and WL.prepullStats(pp.fx) or nil
end
-- What an item's effect (WL.TRINKET_FX / WL.ITEM_FX entry) counts as, in words for the item panel; nil for none. An effect
-- that works against some bosses only (Scented Runewood Brooch: Furbolg) says so, and whether the fight's boss type
-- (Raid setup, cfg) is one of them.
function WL.fxCountedText(fx, cfg)
  if type(fx) ~= 'table' then return nil end
  if fx.prepull then                                           -- sim v263: the same buff from a party member ticked: it adds nothing
    local rep
    for id, x in pairs(WL.ITEM_FX or {}) do if x == fx then rep = WL.prepullReplaced(cfg)[tonumber(id)] end end
    return WL.prepullText(fx) .. (rep and (', but not with the same buff from ' .. rep.name .. ', which is on (Raid setup): your own Use adds nothing') or '')
  end
  if not (fx.proc or fx.use or fx.equip) then return nil end
  local p = fx.proc or fx.use or fx.equip
  local u = fx.use
  if u and u.summon and not fx.proc and not fx.equip then         -- sim v257: a summon counts only with Count item summons on
    if WL.itemSummonOff(cfg, u) then
      local d = WL.ITEM_SUMMON_DPS and WL.ITEM_SUMMON_DPS[fx.name]
      return 'its stats only. Its ' .. u.summon .. ' is not counted (Count item summons is off, Raid setup)' ..
        (d and ('; it would add about ' .. d .. ' DPS in a 3 minute fight') or '')
    end
    return 'what it does is played in the fight (its ' .. u.summon .. ': Count item summons is on, Raid setup)'
  end
  if u and u.range and not fx.proc and not fx.equip and cfg and not WL.inReach(cfg, u.range) then   -- Cloak of Fire, Everlook Pathcarver
    return 'its stats only: its use reaches ' .. u.range .. ' yd, and you stand farther away (Distance to the boss, Raid setup)'
  end
  local t = 'what it does is played in the fight'
  if (p.onlyVs or p == fx.equip) and type(p.vs) == 'table' then   -- sim v251: an equip bonus with vs counts only against those too
    local names = {}
    for _, bt in ipairs(WL.BOSS_TYPES or {}) do if bt.key ~= '' and p.vs[bt.key] then names[#names + 1] = bt.name end end
    t = t .. ', only against ' .. table.concat(names, ' or ') .. ' (Boss type in Raid setup)'
    if cfg and not WL.fxHolds(cfg, p) then t = t .. ': none of the boss types set now is that, so it adds nothing' end
  elseif p == fx.equip then                                      -- sim v283: where, when or while what it holds
    if p.critPct and p.belowPct then t = string.format('+%s%% crit with your spells while the boss is below %s%% health', p.critPct, p.belowPct) end
    if type(p.zones) == 'table' then
      local names = {}
      for _, z in ipairs(WL.ZONE_TYPES or {}) do if z.key ~= '' and p.zones[z.key] then names[#names + 1] = z.name end end
      t = t .. ', its bonus only in ' .. table.concat(names, ' or ') .. ' areas (Zone in Raid setup)'
      if cfg and not WL.fxHolds(cfg, p) then t = t .. ': none of the zones set now is that, so it adds nothing' end
    end
    if p.night then t = t .. ', its bonus only at night (Time of day in Raid setup)' .. ((cfg and not WL.isNight(cfg)) and ': it is set to Day, so it adds nothing' or '') end
    if p.still then t = t .. ', its bonus while you have not moved for ' .. p.still .. ' s (always, unless you set movement in Raid setup)' end
  end
  return t
end
-- The names of what counts in the fight beyond plain stats, e.g. { 'The Black Book', 'Revelation' }. inFight: without the
-- items that are used before the pull only, and without an item whose only effect is a summon while Count item summons is
-- off in cfg (default: your settings; sim v257) - those come as a second list, e.g. { "Book of the Dead's Summoned Skeleton" }.
function WL.wornEffectNames(worn, inFight, cfg)
  local gb, out, off = WL.wornGearBuilder(worn), {}, {}
  if not gb then return out, off end
  local c = { gearBuilder = gb }
  local t, e = WL.equippedTrinkets(c), WL.equippedEnchantFx(c)
  for i = 1, #t do
    local fx = t[i].fx
    if inFight and not fx.proc and not fx.equip and WL.itemSummonOff(cfg or WL.cfg, fx.use) then off[#off + 1] = fx.name .. "'s " .. fx.use.summon
    else out[#out + 1] = fx.name end
  end
  for i = 1, #e do out[#out + 1] = e[i].fx.name end
  local it = WL.equippedItemFx(c)
  for i = 1, #it do if not it[i].fx.use and not (inFight and it[i].fx.prepull) then out[#out + 1] = it[i].fx.name end end   -- an on-use one (Book of the Dead) is in t already
  local s = WL.equippedSetFx(c)
  for i = 1, #s do out[#out + 1] = s[i].fx.name .. ' (set bonus)' end
  -- sim v251: set bonuses against a kind of enemy (Demonheart Raiment 4, Scale of the Gods 2) and Life Tap's mana (Demonheart
  -- Raiment 5), sim v285: a faster Immolate (the PvP sets): the set's name once
  local n, had = WL.setPiecesWorn(c), {}
  for i = 1, #s do had[s[i].fx.name] = true end
  for sid, cnt in pairs(n) do
    local sf = WL.SET_FX[sid]
    for _, t in ipairs({ sf.equipAt or {}, sf.tapAt or {}, sf.castAt or {} }) do
      for k in pairs(t) do if cnt >= tonumber(k) and not had[sf.name] then had[sf.name] = true; out[#out + 1] = sf.name .. ' (set bonus)' end end
    end
  end
  return out, off
end
-- A short text of the effects in a config, for cache keys (the settings snapshot leaves them out).
function WL.fxKey(cfg)
  local lv = '|lv' .. tostring(cfg and cfg.combat and cfg.combat.casterLevel or '')   -- your level (resistances)
  local gb = cfg and cfg.gearBuilder
  if not gb then return lv end
  local s = gb.slots or {}
  local function id(x) return x and tostring(x.id) or '-' end
  local sets = WL.equippedSetFx(cfg)
  local sk = ''
  for i = 1, #sets do sk = sk .. ',' .. sets[i].slot end
  local se, it = WL.setEquipFx(cfg), WL.equippedItemFx(cfg)    -- sim v251: set bonuses against a kind of enemy, Life Tap's mana, other gear's effects
  for i = 1, #se do sk = sk .. ',' .. se[i].name end
  for i = 1, #it do sk = sk .. ',i' .. it[i].id end
  sk = sk .. ',tap' .. WL.gearTapPct(cfg) .. ',immo' .. WL.gearCastRed(cfg, 'immolate')
  return lv .. '|fx:' .. id(s.trinket1) .. ',' .. id(s.trinket2) .. ',' .. id(s.mainHand) .. ',' .. id(gb.enchants and gb.enchants.mainHand) .. ',' .. id(s.offHand) .. sk ..
    (WL.gearHp5 and ('|hp5:' .. WL.gearHp5(cfg)) or '')                       -- sim v238: health regeneration of worn items
end

-- Talent points per tree as "21/30/0", and their sum.
function WL.talentSplit(talents)
  local per, total = {}, 0
  for k, pts in pairs(talents or {}) do
    local t = WL.TALENT_BY_KEY[k]
    if t then per[t.tree] = (per[t.tree] or 0) + pts; total = total + pts end
  end
  local parts = {}
  for i = 1, #WL.TREE_ORDER do parts[i] = tostring(per[WL.TREE_ORDER[i]] or 0) end
  return table.concat(parts, '/'), total
end
