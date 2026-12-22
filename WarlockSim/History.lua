-- The History page's data: the last 10 raid bosses you killed (world bosses too, no dungeon bosses), and how you did next
-- to what the sim does in the same time.
--
-- Recording: while an encounter runs (and 15 s before it) the game's reports of your own casts are noted, nothing else;
-- they are looked at once, after the kill, and only the sums are kept (never the list of casts). A wipe is thrown away.
-- Your damage comes from the game's own damage meter, which addons can read out of combat only. Anything the game hides
-- ("secret values") counts as unknown.
-- With each kill go your character, the Raid setup and your choices as they were then, so the sim of it stays the same
-- whatever you change later. The sim itself runs when the History page asks for it (HI.start), never by itself.
--
-- A kill (WarlockSimDB.chars[you].history[i], newest first, at most MAX_KILLS):
--   v, name, zone, at, seconds   the boss, when, how long
--   dps, total, petDmg, boss     from the meter (nil without it); boss = your damage on the boss alone, when readable
--   loose    the meter's fight was clearly longer than the boss (its damage is not this fight's alone)
--   waiting  your character is still to be read without the procs of the fight; not simmed until then
--   spells = { { id, name, key, pet, dmg }, ... }   the meter's rows; key = the sim's name for it
--   casts = { [key] = n }, busy, dead, stopped = { n, s }, cut = { [key] = { n, ticks } }, up = { [key] = seconds },
--   hidden, onBoss, offBoss, bosses, endMana, maxMana, notes, noSim = why it is never simmed
--   snap = { ch, set, o, tpl }   your character, settings, choices, a loaded build's code (a kill of v0.19.0 also: cons, now in ch)
--   oldRead  a kill in a raid, with your character as it was read before the raid
--   sim = { dps, err, sd, min, max, n, dur, busy, taps, minMana, endMana, maxMana, up, spells, pet, build }, simDps, pct, better
--   had = { buffs = { [key] = true }, cons = { key, ... } }   what was on you right after the kill; or { why = not known: the reason }
--   real = the second number, the same sim with only that (realConfig): { dps, err, pct, missing, extra, open, other = lists of
--          names, world = the world buff was left out }, or { same = true, open, other }, or { why }. The advice uses the first one (sim).
local ADDON, WL = ...
if WL.notWarlock then return end   -- not a Warlock: nothing of the addon loads (Class.lua)

local HI = {}
WL.history = HI
HI.onChange = nil                                           -- the page's function: the list or a kill has changed

local floor, max, min, huge = math.floor, math.max, math.min, math.huge
local copy = WL.copy
local MAX_KILLS = 10
local BEFORE = 15                  -- seconds of casts kept from before the pull
local MAX_EVENTS = 20000           -- a fight never has more; a stop for the unforeseen
local FIRST_LOOK, RETRY, GIVE_UP = 2, 2, 60   -- seconds after combat: the first look at the meter, between looks, the last
local LAST = 1800                  -- seconds after the kill at which a kill is kept without the meter at the latest
local CALM, CALM_LAST = 30, 300    -- seconds out of combat before your numbers are read once more (without the procs of the
                                   -- fight); seconds after the kill at which the first reading counts
local SOON = 30                    -- seconds after the kill up to which what is on you counts as what was on you in the fight
local SHORT, LONG = 15, 1800       -- a shorter fight is not judged; a longer one is simmed this long
local SIM_FIGHTS = 200

local function isSecret(v) return issecretvalue ~= nil and issecretvalue(v) == true end
local function plain(v, kind) if v == nil or isSecret(v) or type(v) ~= kind then return nil end; return v end
-- A call's first results with everything hidden taken out (nil when it fails).
local function seen(v) if isSecret(v) then return nil end; return v end
local function pass(ok, a, b, c, d) if not ok then return nil end; return seen(a), seen(b), seen(c), seen(d) end
local function call(fn, ...) if type(fn) ~= 'function' then return nil end; return pass(pcall(fn, ...)) end
local function num(v) local n = plain(v, 'number'); if n and n == n and n ~= huge and n ~= -huge then return n end; return nil end
local function inCombat() return InCombatLockdown ~= nil and InCombatLockdown() and true or false end
local function spellName(id) return plain(call(C_Spell and C_Spell.GetSpellName, id), 'string') end
-- Where you are: 'raid', 'none' (not in an instance), ... and which instance (nil: the game does not say).
local function place()
  local _, kind = call(IsInInstance)
  local id
  if type(GetInstanceInfo) == 'function' then id = num(select(9, pcall(GetInstanceInfo))) end
  return { kind = plain(kind, 'string'), id = id }
end
local function samePlace(a, b)
  if a.kind and b.kind and a.kind ~= b.kind then return false end
  return a.kind == 'none' or not (a.id and b.id) or a.id == b.id   -- a world boss: anywhere outside
end
local function changed() if HI.onChange then pcall(HI.onChange) end end

-- ---------------------------------------------------------------------------------------------------------------------
-- the character and the settings of a kill -> what the sim and the judging need
-- ---------------------------------------------------------------------------------------------------------------------
local PET_BY_NPC = { ['416'] = 'imp', ['1863'] = 'succubus', ['417'] = 'felhunter', ['1860'] = 'voidwalker' }
local NO_CHARACTER = 'Read your character first (open the window): without it this kill cannot be simmed.'
local MELEE = { Melee = true, Attack = true, ['Auto Attack'] = true }

local function petNow()
  local guid = plain(call(UnitGUID, 'pet'), 'string')
  local npc = guid and guid:match('^%a+%-%d+%-%d+%-%d+%-%d+%-(%d+)')
  return npc and PET_BY_NPC[npc] or nil
end

-- What is kept of a character that was read (Reader.lua): only what the sim needs.
local function keepCharacter(ch)
  if type(ch) ~= 'table' or type(ch.sheet) ~= 'table' or type(ch.state) ~= 'table' or type(ch.talents) ~= 'table' then return nil end
  local state = {}
  for k, v in pairs(ch.state) do if k ~= 'talents' then state[k] = v end end
  return copy({ talents = ch.talents, pet = ch.pet, sacrifice = ch.sacrifice, sheet = ch.sheet, state = state, worn = ch.worn, level = ch.level, raceKey = ch.raceKey, cons = ch.cons,
               spellRanks = ch.spellRanks })                      -- sim v238: the spell ranks you knew
end

-- Everything that decides the sim of a kill, as it is right now. fight = { pet = the demon seen in the fight, died }.
-- Returns the snapshot (nil: no character) and a note, and whether you were read now.
local function snapshot(fight)
  local mine, note = WL.char, nil
  local read = not inCombat() and call(UnitIsDeadOrGhost, 'player') ~= true and call(WL.readCharacter) or nil
  local ch = keepCharacter(read)
  if ch then
    -- died in the fight: the sacrificed demon's buff is gone, so it is taken from the last time you were read
    if fight.died and not ch.sacrifice and mine and mine.sacrifice and mine.sacrifice ~= fight.pet then ch.sacrifice = mine.sacrifice end
    -- the demon you fought with, unless it was sacrificed in the fight
    if fight.pet and not (not ch.pet and ch.sacrifice == fight.pet) then ch.pet = fight.pet end
  else
    ch = keepCharacter(mine)
    if not ch then return nil, NO_CHARACTER end
    if fight.pet and ch.sacrifice ~= fight.pet then ch.pet = fight.pet end
    note = 'Your character could not be read after the fight: the sim uses it as it was last read.'
  end
  local o = WL.db.options
  local snap = { ch = ch, set = copy(WL.settingsSnapshot(WL.cfg)),
                 o = { pet = o.pet, sacrifice = o.sacrifice, stone = o.stone, race = o.race } }
  local full = copy(ch)
  full.state.talents = full.talents
  local _, _, tpl = WL.characterBuildNow(full, o)
  if tpl then
    snap.o.template = tpl.key
    if tpl.imported then snap.tpl = WL.encodeBuild(tpl) end  -- a loaded build can be removed later: its code goes along
  end
  return snap, note, read ~= nil
end

-- What was on you right after the kill (w): { buffs, cons }, or { why }. ch: the character as read then (fresh), else nil.
local function buffsShown()                                  -- can every buff on you be read?
  if not (C_UnitAuras and C_UnitAuras.GetAuraDataByIndex) then return false end
  for i = 1, 80 do
    local ok, a = pcall(C_UnitAuras.GetAuraDataByIndex, 'player', i, 'HELPFUL')
    if not ok or isSecret(a) then return false end
    if type(a) ~= 'table' then break end
    if isSecret(a.name) or isSecret(a.spellId) then return false end
  end
  return true
end
local function onYou(w, ch, diedAfter)
  if w.died or diedAfter then return { why = 'you died, so the buffs you had were gone when you were read.' } end
  if not ch then return { why = 'your character could not be read after the fight.' } end
  if GetTime() - w.over > SOON then return { why = 'you were read too long after the kill to know what was on you in the fight.' } end
  if type(ch.state.buffs) ~= 'table' or type(ch.cons) ~= 'table' or not buffsShown() then return { why = 'the game did not show the buffs on you after the fight.' } end
  local had = { buffs = {}, cons = {} }
  for k, v in pairs(ch.state.buffs) do if v == true then had.buffs[k] = true end end
  for i = 1, #ch.cons do had.cons[i] = ch.cons[i] end
  return had
end

-- The snapshot of a kill as the sim plays it, or nil and why not. Not inside a fight of the sim: nothing here yields.
local contexts = setmetatable({}, { __mode = 'k' })
local function buildContext(snap)
  local ch, o = copy(snap.ch), copy(snap.o)
  if ch.cons == nil then ch.cons = snap.cons end
  ch.state.talents = ch.talents
  ch.gear = WL.gearFromSheet(ch.sheet, ch.state, ch.worn)
  local base = WL.newConfig()
  WL.applySettings(base, copy(snap.set))
  -- a kill saved before Count item summons (sim v257): the addon's own settings then had no say in it, so the default (as Core.lua)
  if type(snap.set) == 'table' and type(snap.set.itemSummons) ~= 'boolean' then base.itemSummons = WL.DEFAULT_CONFIG.itemSummons end
  local given
  if snap.tpl then given = WL.decodeBuild(snap.tpl); if given then given.key = o.template or 'import' end end
  local build, notes, tpl = WL.characterBuildNow(ch, o, given, base)
  local cfg = WL.characterConfig(ch, base, o)
  cfg.fight.targets, cfg.fight.multiDot, cfg.fight.durationVarPct, cfg.fight.durationVarSec = 1, false, 0, 0   -- one fight as long as the kill: no variation (in % or in seconds)
  local race = ch.raceKey or o.race or 'human'
  local stats = WL.computeStats(build, race, cfg)
  local _, _, _, other = WL.consumablesRead(ch, base)          -- ticked, but another of its kind was on you: cfg has the one you had
  return { build = build, notes = notes, cfg = cfg, race = race, stats = stats, other = other, tbl = WL.buildSpellTable(build, stats, cfg), SPELLS = WL.spellsFor(cfg, build),   -- at the build's ranks
           title = tpl and (tpl.short or tpl.name or tpl.key) or 'My character' }
end
local function contextOf(e)
  if type(e.snap) ~= 'table' then return nil, 'no character' end
  local c = contexts[e.snap]
  if c then return c end
  local ok, r = pcall(buildContext, e.snap)
  if not ok then return nil, tostring(r) end
  contexts[e.snap] = r
  return r
end

-- The raid buffs that are looked for on you (Reader.lua's BUFF_NAMES). The others are no buff of yours that lasts (Innervate,
-- Power Infusion, totems...): they stay as ticked.
local LOOKED = { 'arcaneIntellect', 'markOfTheWild', 'fortitude', 'divineSpirit', 'blessingOfKings', 'blessingOfWisdom', 'concentrationAura', 'manaSpring',
                 'moonkinAura', 'atieshWarlock', 'atieshMage', 'atieshDruid', 'headmastersCharge' }
-- Used in the fight, not a buff you come with: known from your own casts.
local function isUsed(c) return c.manaRestore or c.spPotion or c.explosive or c.guardian or c.group == 'sapper' end
-- The settings of a kill's sim (cfg, C.cfg) with only what was really on you: a new cfg, and what is different:
-- { missing, extra, open, other = names; world }: ticked but not on you; on you but not ticked; ticked and not to be seen;
-- ticked with another of its kind on you (other: C.other - no number is with it); the world buff left out.
local function realConfig(e, cfg, other)
  local out, d, had = copy(cfg), { missing = {}, extra = {}, open = {}, other = {} }, {}
  local B, K = out.buffs or {}, out.consumables or {}
  for _, k in ipairs(e.had.cons) do had[k] = true end
  local open = {}
  -- raid buffs: your numbers are without them (Reader.lua), so each counts once
  local looked = {}
  for _, k in ipairs(LOOKED) do looked[k] = true; if B[k] then B[k].on = e.had.buffs[k] == true end end
  for k, b in pairs(B) do if b.on and not looked[k] then open[#open + 1] = b.name or k end end
  -- consumables. inNumbers: one of its kind is on you in the final reading, so WL.characterConfig has settled it already
  local inNumbers, taken = {}, {}
  for _, k in ipairs(e.snap.ch.cons or {}) do local c = K[k]; if c and c.group then inNumbers[c.group] = true end end
  for pass = 1, 2 do                                         -- the ticked ones first: one of a kind counts
    for _, k in ipairs(WL.CONSUMABLE_ORDER) do
      local c, was = K[k], cfg.consumables[k]
      if c and (was.on and true or false) == (pass == 1) then
        if c.group == 'stone' then                           -- its own choice
        elseif k == 'worldBuff' then if c.on then c.on, d.world = false, true end
        elseif isUsed(c) then
          local _, sid = call(C_Item and C_Item.GetItemSpell, c.id)
          local n = num(sid) and e.casts['id:' .. sid]
          if n and (n > 0 or c.spPotion) then c.on = not taken[c.group]; taken[c.group] = true
          elseif c.on then
            if not num(sid) or e.hidden > 0 then open[#open + 1] = c.name or k; taken[c.group] = true else c.on = false end
          end
        elseif c.vs then if c.on then open[#open + 1] = c.name or k end   -- against some bosses only: no number of yours shows it
        elseif not inNumbers[c.group] then
          c.on = had[k] == true and not taken[c.group]
          if c.on then taken[c.group] = true end
        end
      end
    end
  end
  -- what is different, as the fight counts it (one of a kind)
  local function active(x)
    local on = {}
    for _, c in ipairs(WL.activeConsumables(x)) do on[c.key] = c.group == 'food' and 'Food' or c.name or c.key end
    on.worldBuff = nil
    for k, b in pairs(x.buffs or {}) do if b.on then on['buff:' .. k] = b.name or k end end
    return on
  end
  local a, b = active(cfg), active(out)
  for k, n in pairs(a) do if not b[k] then d.missing[#d.missing + 1] = n end end
  for k, n in pairs(b) do if not a[k] then d.extra[#d.extra + 1] = n end end
  d.open = open
  local seenName = {}
  for _, k in ipairs(other or {}) do
    local c = K[k]
    local n = c and (c.group == 'food' and 'Food' or c.name) or k
    if not seenName[n] then seenName[n] = true; d.other[#d.other + 1] = n end
  end
  table.sort(d.missing); table.sort(d.extra); table.sort(d.open); table.sort(d.other)
  return out, d
end

-- The game's spell ids (and names, for other ranks) -> the sim's keys.
local index
local function keyOf(id, name)
  if not index then
    index = { id = {}, name = {} }
    for _, list in ipairs({ WL.BOOK_SPELLS or {}, WL.SPELLS }) do
      for k, s in pairs(list) do
        if k == 'shadowBoltMax' then                            -- every Shadow Bolt is one row here, whatever its rank (sim v289)
        elseif s.id then index.id[s.id] = k; local n = spellName(s.id); if n then index.name[n] = k end end
        if s.name then index.name[s.name] = k end
      end
    end
    for k, list in pairs(WL.SPELL_RANKS or {}) do                -- every rank of a spell (sim v238: a build can cast lower ranks)
      for i = 1, #list do if list[i].id and not index.id[list[i].id] then index.id[list[i].id] = k end end
    end
    index.id[1260201] = 'touchOfTheGrave'; index.name['Touch of the Grave'] = 'touchOfTheGrave'
    index.name['Demonic Brand'] = 'pet:brand'
  end
  local k = index.id[id]
  if k then return k end
  name = name or (id and id > 0 and spellName(id)) or nil
  return name and index.name[name] or nil
end
local function petKeyOf(id, name)
  for _, p in pairs(WL.DEFAULT_CONFIG.pets) do
    if p.spell and (p.spell.id == id or p.spell.name == name) then return 'pet:' .. p.spell.key end
  end
  if id == 6603 or id == 1 or MELEE[name or ''] then return 'pet:melee' end
  return keyOf(id, name) == 'pet:brand' and 'pet:brand' or nil
end

-- ---------------------------------------------------------------------------------------------------------------------
-- recording
-- ---------------------------------------------------------------------------------------------------------------------
-- A record: { t, code, spell id (0 = hidden), cast id or nil, on the boss: 1 / 0 / nil = not known, the target's name or nil }
-- Codes: b cast bar starts, s cast done, x / f / i cast bar stops / fails / is interrupted, c / e channel starts / ends,
-- d you died, a you are alive again.
local pre, Rs = {}, {}             -- the casts of the last seconds; the encounters being recorded, by encounter id
local queue, laters = {}, {}       -- kills waiting for the meter; stored kills whose character is read once more
local calmFrom, lastTick           -- since when you are out of combat (nil: in combat); when the waiting ones were looked at
local sent                         -- the last cast the game says you sent: { id, guid, boss, name }
local frame = CreateFrame('Frame')
frame:Hide()

-- Is this target the boss? 1 / 0 / nil = cannot be known; and its name. A boss can have another name than its encounter, and an
-- encounter several bosses: the names of all bosses seen in it are kept (R.names). Once one is known, a cast at any other enemy
-- that is not your target (a mouseover, your focus) is not on the boss.
local function bossUnit(u) return plain(call(UnitClassification, u), 'string') == 'worldboss' or call(UnitIsBossMob, u) == true end
local function known(name) for _, R in pairs(Rs) do R.bossSeen = true; if name then R.names[name] = true end end end
local function friend(name)
  return name == plain(call(UnitName, 'player'), 'string') or name == plain(call(UnitName, 'pet'), 'string') or call(UnitExists, name) == true   -- a name is a unit for your group only
end
local function onBoss(target)
  local name = plain(target, 'string')
  if name == '' then name = nil end
  if next(Rs) == nil then return nil, name end
  local any = false
  for _, R in pairs(Rs) do
    if name and R.names[name] then R.bossSeen = true; return 1, name end
    any = any or R.bossSeen
  end
  for i = 1, 5 do
    local u = 'boss' .. i
    if call(UnitExists, u) == true then
      any = true
      local un = plain(call(UnitName, u), 'string')
      if un then known(un) end
      if name and un == name then return 1, name end
      if not name and call(UnitIsUnit, 'target', u) == true then return 1, un end
    end
  end
  local tn = plain(call(UnitName, 'target'), 'string')
  if name and tn ~= name then                                 -- cast at something that is not your target
    for _, u in ipairs({ 'mouseover', 'focus' }) do
      if plain(call(UnitName, u), 'string') == name and bossUnit(u) then known(name); return 1, name end
    end
    if any and not friend(name) then return 0, name end
    return nil, name
  end
  local cls = plain(call(UnitClassification, 'target'), 'string')
  if bossUnit('target') then known(name or tn); return 1, name or tn end
  if any and cls and (name or tn) and call(UnitExists, 'target') == true then return 0, name or tn end
  return nil, name
end

local function note(code, id, guid, boss, name)
  local r = { GetTime(), code, id, guid, boss, name }
  for _, R in pairs(Rs) do if #R.rec < MAX_EVENTS then R.rec[#R.rec + 1] = r end end
  while pre[1] and (pre[1][1] < r[1] - BEFORE or #pre > 100) do table.remove(pre, 1) end
  pre[#pre + 1] = r
end
local CODES = { UNIT_SPELLCAST_START = 'b', UNIT_SPELLCAST_STOP = 'x', UNIT_SPELLCAST_FAILED = 'f', UNIT_SPELLCAST_INTERRUPTED = 'i',
                UNIT_SPELLCAST_SUCCEEDED = 's', UNIT_SPELLCAST_CHANNEL_START = 'c', UNIT_SPELLCAST_CHANNEL_STOP = 'e' }
local function onCast(event, unit, a, b, c)
  if unit ~= 'player' then return end
  if event == 'UNIT_SPELLCAST_SENT' then                    -- unit, target, cast id, spell id
    local boss, name = onBoss(a)
    sent = { num(c) or 0, plain(b, 'string'), boss, name }
    return
  end
  local code = CODES[event]
  local guid, id = plain(a, 'string'), num(b) or 0
  local boss, name
  if code == 'b' or code == 's' or code == 'c' then
    if sent and ((guid and sent[2] and guid == sent[2]) or (not (guid and sent[2]) and (sent[1] == id or sent[1] == 0 or id == 0))) then boss, name = sent[3], sent[4]
    elseif not sent then boss, name = onBoss(nil) end
  end
  note(code, id, guid, boss, name)
end

-- The meter's fights as they are now: { [id] = seconds (or true) }, and the newest id.
local function meterOn()
  if type(C_DamageMeter) ~= 'table' then return false end
  return call(C_DamageMeter.IsDamageMeterAvailable) ~= false
end
local function sessions()
  local ok, list = pcall(function() return C_DamageMeter.GetAvailableCombatSessions() end)
  if not ok or isSecret(list) or type(list) ~= 'table' then return nil end
  return list
end
local function sessionsNow()
  local out = {}
  if not meterOn() then return out end
  local list = sessions()
  for i = 1, #(list or {}) do
    local s = list[i]
    local ok, id, sec = pcall(function() return s.sessionID, s.durationSeconds end)
    if ok and num(id) then out[num(id)] = num(sec) or true end
  end
  return out
end

-- ---------------------------------------------------------------------------------------------------------------------
-- the damage meter (out of combat)
-- ---------------------------------------------------------------------------------------------------------------------
local function meterType(name, n)
  local t = Enum and Enum.DamageMeterType and Enum.DamageMeterType[name]
  return t or n
end
-- The meter's fight of this kill: the one with the boss's name, else the one that was running at the kill (or the first
-- after it) and is about as long. Never an older one, never one of a later fight.
local function pickSession(w)
  local list, at, named = sessions(), {}, nil
  local function better(a, b)                                -- which of two with the boss's name
    if not b then return true end
    if a.id > w.endId and b.id > w.endId then return a.id < b.id end
    if a.id <= w.endId and b.id <= w.endId then return a.id > b.id end
    return a.id > w.endId and b.id ~= w.only
  end
  local after
  for i = 1, #(list or {}) do
    local s = list[i]
    local id, name, sec = num(s.sessionID), plain(s.name, 'string'), num(s.durationSeconds)
    if id then
      w.anySession = true
      local was = w.sessions[id]
      if not (was ~= nil and was ~= true and sec ~= nil and was == sec) then   -- else: over before the pull
        local x = { id = id, sec = sec }
        at[id] = x
        if name == w.name and not (sec and sec < 0.5 * w.seconds) and (id == w.only or better(x, named)) then
          if not (named and named.id == w.only) then named = x end
        end
        if id > w.endId and (not after or id < after.id) then after = x end
      end
    end
  end
  if named then return named end
  local x
  if w.only then x = at[w.only] else x = at[w.endId] or after end
  if x and (not x.sec or x.sec >= 0.7 * w.seconds) then return x end
  return nil
end
-- Reads your damage. Returns the numbers; or nil and true when it is worth another try.
local function readMeterRaw(w)
  local pick = pickSession(w)
  if not pick then return nil, true end
  local session = C_DamageMeter.GetCombatSessionFromID(pick.id, meterType('DamageDone', 0))
  if isSecret(session) or type(session) ~= 'table' or isSecret(session.combatSources) or type(session.combatSources) ~= 'table' then return nil, true end
  local me
  for i = 1, #session.combatSources do
    local s = session.combatSources[i]
    if not isSecret(s.isLocalPlayer) and s.isLocalPlayer == true then me = s end
  end
  if not me then return nil, true end
  local total = num(me.totalAmount)
  if not total or total <= 0 then return nil, true end
  local guid = plain(me.sourceGUID, 'string') or plain(call(UnitGUID, 'player'), 'string')
  local m = { total = total, sec = pick.sec or num(session.durationSeconds), spells = {} }
  local src = guid and C_DamageMeter.GetCombatSessionSourceFromID(pick.id, meterType('DamageDone', 0), guid) or nil
  if isSecret(src) or type(src) ~= 'table' or isSecret(src.combatSpells) or type(src.combatSpells) ~= 'table' then return nil, true end
  local rows, at = m.spells, {}
  for i = 1, #src.combatSpells do
    local x = src.combatSpells[i]
    local id, dmg = num(x.spellID), num(x.totalAmount)
    if not id or not dmg then return nil, true end           -- still hidden
    local pet = plain(x.creatureName, 'string')
    if pet == '' then pet = nil end
    local name = spellName(id)
    local key
    if pet then key = petKeyOf(id, name) else key = keyOf(id, name) end
    local tag = (key or id) .. '|' .. (key and '' or pet or '')
    local r = at[tag]
    if r then r.dmg = r.dmg + dmg
    elseif dmg > 0 then
      r = { id = id, name = name, key = key, pet = pet, dmg = dmg }
      at[tag] = r; rows[#rows + 1] = r
    end
  end
  -- your damage on the boss alone: only when the meter gives it out
  pcall(function()
    local kind, sum = meterType('EnemyDamageTaken', 10), nil
    local taken = C_DamageMeter.GetCombatSessionFromID(pick.id, kind)
    local mine = plain(call(UnitName, 'player'), 'string')
    for i = 1, #taken.combatSources do
      local s = taken.combatSources[i]
      if mine and plain(s.name, 'string') == w.name then
        local boss = C_DamageMeter.GetCombatSessionSourceFromID(pick.id, kind, plain(s.sourceGUID, 'string'), num(s.sourceCreatureID))
        for j = 1, #boss.combatSpells do
          local d = boss.combatSpells[j].combatSpellDetails
          local who, amount = plain(d.unitName, 'string'), num(d.amount)
          if who and amount and (who == mine or who:match('^([^%-]+)%-') == mine) then sum = (sum or 0) + amount end
        end
      end
    end
    if sum and sum > 0 and sum <= 1.02 * total then m.boss = sum end
  end)
  return m
end
local function readMeter(w)
  if not meterOn() then return nil, false end
  local ok, m, again = pcall(readMeterRaw, w)
  if not ok then return nil, true end
  return m, again
end

-- ---------------------------------------------------------------------------------------------------------------------
-- from the record to sums
-- ---------------------------------------------------------------------------------------------------------------------
local function unionOf(list, T)
  table.sort(list, function(a, b) return a[1] < b[1] end)
  local sum, at = 0, 0
  for i = 1, #list do
    local a, b = max(at, list[i][1]), min(T, list[i][2])
    if b > a then sum = sum + (b - a); at = b end
  end
  return sum
end
-- Is this spell on the global cooldown? One that is not the sim's only when the game says so (procs report themselves as casts).
local gcdKnown = {}
local function onGcd(id, key)
  if (key and WL.SPELLS[key]) or id == 0 then return true end
  if gcdKnown[id] == nil then
    local _, g = call(GetSpellBaseCooldown, id)
    gcdKnown[id] = type(g) == 'number' and g > 0
  end
  return gcdKnown[id]
end
local BANE = { baneOfAgony = true, baneOfDoom = true }

-- rec: the record, t0: the pull, T: seconds of the fight, C: context of the character (or nil).
local function analyse(rec, t0, T, C)
  local SPELLS, tbl = C and C.SPELLS or WL.SPELLS, C and C.tbl or {}
  local cb = WL.DEFAULT_CONFIG.combat
  local gcd = max(cb.minGcd, cb.gcd / (C and (1 + C.stats.hastePct / 100) * (C.stats.speedMult or 1) or 1))   -- x the world buff (sim v268)
  local snf = C and WL.talentValue(C.build, 'shadowAndFlame', 'procPct') or 0
  local o = { casts = {}, busy = 0, dead = 0, stopped = { n = 0, s = 0 }, cut = {}, up = {}, hidden = 0, onBoss = 0, offBoss = 0, bosses = 0 }
  local bossNames = {}
  local iv, dots, ups = {}, {}, {}
  local open, pend, chan, chanWas, missed, deadAt, last
  local function busy(a, b) iv[#iv + 1] = { a, b } end
  local function endDot(k, d, t) ups[k] = ups[k] or {}; ups[k][#ups[k] + 1] = { d.t, min(d.exp, t) } end
  local function dotCast(k, t)
    local s = SPELLS[k]
    local at = k
    if BANE[k] then at = 'bane' end
    local d = dots[at]
    if d then
      local used = k == 'immolate' and d.conf or nil         -- Conflagrate took this Immolate
      if used then endDot(d.key, d, used)
      else
        endDot(d.key, d, t)
        local e, n = tbl[d.key], t - d.t
        -- cast again within a few seconds: the first one was resisted (a resisted cast cannot be seen from here)
        if k ~= 'curseOfElements' and d.key == k and e and e.ticks and t < d.exp and n >= min(4, 0.5 * (d.exp - d.t)) then
          local left = e.ticks - floor((n + 0.35) / SPELLS[k].tickEvery)
          if left > 0 then
            local c = o.cut[k] or { n = 0, ticks = 0 }
            o.cut[k] = c
            c.n, c.ticks = c.n + 1, c.ticks + left
          end
        end
      end
    end
    dots[at] = { key = k, t = t, exp = t + s.duration }
  end
  -- a cast is done at t (seconds of the fight)
  local function done(id, k, t, boss, name)
    if t > T + 0.2 or t < -3 then return end
    local s = k and SPELLS[k]
    if t < 0 and not (s and s.kind ~= 'utility' and k ~= 'lifeTap') then return end   -- the opener counts, a Life Tap before the pull does not
    -- before the pull a DoT on something unknown may have been the trash in front of the boss
    if t < -1 and boss ~= 1 and (s.kind == 'dot' or s.kind == 'hybrid') then return end
    if id == 0 then o.hidden = o.hidden + 1; return end
    if boss == 1 and name and not bossNames[name] then bossNames[name] = true; o.bosses = o.bosses + 1 end
    if boss == 1 then o.onBoss = o.onBoss + 1 elseif boss == 0 then o.offBoss = o.offBoss + 1 end
    k = k or ('id:' .. id)
    o.casts[k] = (o.casts[k] or 0) + 1
    if not s or boss == 0 then return end
    if (s.kind == 'dot' or s.kind == 'hybrid' or k == 'curseOfElements') and s.duration then dotCast(k, t)
    elseif k == 'conflagrate' and dots.immolate and t < dots.immolate.exp then
      dots.immolate.conf = dots.immolate.conf or t
      if snf == 0 then endDot('immolate', dots.immolate, t); dots.immolate = nil end
    end
  end
  local function same(x, r)
    if x.g and r[4] then return x.g == r[4] end
    if x.id ~= 0 and r[3] ~= 0 then return x.id == r[3] end
    return true
  end
  local function settle()                                    -- a cast bar that ended without being done: it was stopped
    local p = pend
    pend = nil
    if not p then return end
    local a, b = max(0, p.t), min(T, p.stop)
    if b > a then busy(a, b) end
    if b - a > 0.05 and p.stop < T - 1 then o.stopped.n = o.stopped.n + 1; o.stopped.s = o.stopped.s + (b - a) end
  end
  local function stopOpen(t) settle(); pend = open; pend.stop = t; open = nil end
  local function wake(t)                                     -- you cast again: you are not dead any more
    if deadAt and t > deadAt + 1 then o.dead = o.dead + max(0, min(T, t) - deadAt); deadAt = nil end
  end
  local function endChan(t)
    if chan then busy(chan.t, max(t, chan.t + gcd)); chanWas = chan; chan = nil end
  end
  for i = 1, #rec do
    local r = rec[i]
    local t, code, id = r[1] - t0, r[2], r[3]
    local k = id ~= 0 and keyOf(id) or nil
    if pend and t > pend.stop + 0.5 then settle() end
    if code == 'd' then
      if not deadAt then deadAt = max(0, t) end
      if open then busy(open.t, t); open = nil end
      endChan(t)
    elseif code == 'a' then
      if deadAt then o.dead = o.dead + max(0, min(T, t) - deadAt); deadAt = nil end
    elseif code == 'b' then
      endChan(t)
      if open then stopOpen(t) end
      open = { t = t, id = id, g = r[4], boss = r[5], name = r[6] }
    elseif code == 'c' then
      if open then stopOpen(t) end
      endChan(t)
      chan = { t = t, id = id, key = k }
      if not (missed and missed.id == id and t - missed.t < 0.5) then done(id, k, t, r[5], r[6]) end
      if k and SPELLS[k] then wake(t) end
      missed = nil
    elseif code == 'e' then
      if chan and not (chanWas and t - chan.t < 0.05) then endChan(t) end
    elseif code == 'x' or code == 'i' then
      if open and same(open, r) then stopOpen(t) end
    elseif code == 'f' then                                  -- also sent for other presses during a cast: only this very cast
      if open and open.g and r[4] == open.g then stopOpen(t) end
    elseif code == 's' then
      local c = open and same(open, r) and open or nil
      if not c and pend and same(pend, r) then c = pend; pend = nil end
      if c then
        busy(c.t, max(t, c.t + gcd))
        if c == open then open = nil end
        wake(c.t)
        done(id ~= 0 and id or c.id, k or (c.id ~= 0 and keyOf(c.id) or nil), t, c.boss, c.name)
      elseif chan and (id == chan.id or (k and k == chan.key) or id == 0) then
        missed = nil                                          -- the channel itself, or a tick of it
      elseif open and id ~= 0 and not k and not onGcd(id, k) then   -- an item used (or a proc) during a cast bar
        o.casts['id:' .. id] = (o.casts['id:' .. id] or 0) + ((t >= 0 and t <= T) and 1 or 0)
      elseif k and SPELLS[k] and SPELLS[k].kind == 'channel' then
        missed = { id = id, t = t }
        busy(t, t + gcd)
        wake(t)
        done(id, k, t, r[5], r[6])
      elseif not open and not (last and last.id == id and t - last.t < 0.3) and not (last and k and last.key == k and t - last.t < 0.3) then
        if onGcd(id, k) then
          last = { id = id, key = k, t = t }
          busy(t, t + gcd)
          if k and SPELLS[k] then wake(t) end
          done(id, k, t, r[5], r[6])
        elseif id ~= 0 then o.casts['id:' .. id] = (o.casts['id:' .. id] or 0) + ((t >= 0 and t <= T) and 1 or 0) end
      end
    end
  end
  settle()
  if open then busy(open.t, T) end
  endChan(T)
  if deadAt then o.dead = o.dead + max(0, T - deadAt) end
  for _, d in pairs(dots) do endDot(d.key, d, T) end
  for k, list in pairs(ups) do o.up[k] = unionOf(list, T) end
  o.busy = unionOf(iv, T)
  return o
end

-- ---------------------------------------------------------------------------------------------------------------------
-- storing a kill
-- ---------------------------------------------------------------------------------------------------------------------
local function tableOr(v) if type(v) == 'table' then return v end; return {} end
-- A saved kill that can be used (the parts that cannot are taken out); false: dropped.
local function usable(e)
  if type(e) ~= 'table' or e.v ~= 1 or type(e.name) ~= 'string' or not num(e.at) or not num(e.seconds) or e.seconds <= 0 then return false end
  e.zone, e.dps, e.total, e.petDmg, e.boss = plain(e.zone, 'string'), num(e.dps), num(e.total), num(e.petDmg), num(e.boss)
  e.busy, e.dead, e.hidden, e.onBoss, e.offBoss = num(e.busy) or 0, num(e.dead) or 0, num(e.hidden) or 0, num(e.onBoss) or 0, num(e.offBoss) or 0
  e.bosses, e.loose = num(e.bosses) or 0, e.loose == true or nil
  e.waiting = nil                                            -- after a reload the first reading of your character counts
  e.endMana, e.maxMana, e.noSim = num(e.endMana), num(e.maxMana), plain(e.noSim, 'string')
  e.spells, e.casts, e.cut, e.up, e.notes = tableOr(e.spells), tableOr(e.casts), tableOr(e.cut), tableOr(e.up), tableOr(e.notes)
  e.oldRead = e.oldRead == true or nil
  e.stopped = tableOr(e.stopped)
  e.stopped.n, e.stopped.s = num(e.stopped.n) or 0, num(e.stopped.s) or 0
  local had, real = e.had, e.real                            -- (an older kill has neither: no second number)
  if type(had) ~= 'table' or not (type(had.why) == 'string' or type(had.buffs) == 'table' and type(had.cons) == 'table') then e.had, had = nil, nil end
  if type(real) ~= 'table' or not had or not (type(real.why) == 'string' or real.same == true or num(real.dps) and real.dps > 0) then e.real = nil
  else
    real.missing, real.extra, real.open, real.other = tableOr(real.missing), tableOr(real.extra), tableOr(real.open), tableOr(real.other)
    real.err, real.pct = num(real.err), num(real.dps) and e.dps and 100 * e.dps / real.dps or nil
  end
  for i = #e.spells, 1, -1 do local r = e.spells[i]; if type(r) ~= 'table' or not num(r.dmg) or not num(r.id) then table.remove(e.spells, i) end end
  for i = #e.notes, 1, -1 do if type(e.notes[i]) ~= 'string' then table.remove(e.notes, i) end end
  for k, v in pairs(e.casts) do if type(k) ~= 'string' or not num(v) then e.casts[k] = nil end end
  for k, v in pairs(e.up) do if type(k) ~= 'string' or not num(v) then e.up[k] = nil end end
  for k, v in pairs(e.cut) do if type(v) ~= 'table' or not num(v.n) or not num(v.ticks) then e.cut[k] = nil end end
  local s = e.snap
  if type(s) ~= 'table' or type(s.ch) ~= 'table' or type(s.ch.sheet) ~= 'table' or type(s.ch.state) ~= 'table' or type(s.ch.talents) ~= 'table'
    or type(s.set) ~= 'table' or type(s.o) ~= 'table' then e.snap = nil; e.noSim = e.noSim or NO_CHARACTER end
  local m = e.sim
  if type(m) ~= 'table' or not num(m.dps) or m.dps <= 0 or type(m.spells) ~= 'table' or type(m.up) ~= 'table' or not num(m.busy) or not num(m.dur) or m.dur <= 0 then
    e.sim, e.simDps, e.pct, e.better = nil, nil, nil, nil
  else
    for k, r in pairs(m.spells) do if type(r) ~= 'table' or not num(r.c) or not num(r.d) then m.spells[k] = nil end end
    for k, v in pairs(m.up) do if not num(v) then m.up[k] = nil end end
    e.simDps, e.pct, e.better = m.dps, e.dps and 100 * e.dps / m.dps or nil, num(e.better)
  end
  return true
end

-- ---------------------------------------------------------------------------------------------------------------------
-- progress: of every kill with your DPS and its sim a few numbers stay, also when the kill itself has dropped out. Not of a
-- fight too short to judge (SHORT): luck alone decides its percentage, and it would stay the best for good.
-- ---------------------------------------------------------------------------------------------------------------------
-- WarlockSimDB.chars[you].progress[i], oldest first: { name, at, sec, dps, sim, real, commit }
--   dps = yours, sim = the sim's with your Raid setup, real = the sim's with only the buffs you really had (the same as sim:
--   everything ticked was on you; nil: no second number), commit = the sim's rules it was simmed with. A kill is known by its boss and its time.
local PER_BOSS, ALL_BOSSES = 30, 1000
local TREND_KILLS, TREND_POINTS = 5, 3   -- the latest kill against up to 5 before it; less than 3 points is no change (luck)

local function upTo(v, most) v = num(v); if v and v > 0 and v <= most then return v end; return nil end
local function hundredths(v) v = num(v); return v and floor(v * 100 + 0.5) / 100 end
local function goodRecord(r)                                 -- a clean copy, or nil
  if type(r) ~= 'table' then return nil end
  local x = { name = plain(r.name, 'string'), at = upTo(r.at, 4e9), sec = upTo(r.sec, 1e6), dps = upTo(r.dps, 1e7), sim = upTo(r.sim, 1e7), real = upTo(r.real, 1e7), commit = plain(r.commit, 'string') }
  if x.name and x.name ~= '' and x.at and x.dps and x.sim and not (x.sec and x.sec < SHORT) then return x end
  return nil
end
local function tooShort(e) local s = num(e.seconds); return s ~= nil and s < SHORT end
-- The record of a kill, also of one nobody has looked through yet; nil without your DPS or its sim, or when it was too short.
function HI.recordOf(e)
  if type(e) ~= 'table' or e.v ~= 1 or type(e.sim) ~= 'table' or tooShort(e) then return nil end
  local real = type(e.real) == 'table' and (e.real.same == true and e.sim.dps or e.real.dps) or nil
  return goodRecord({ name = e.name, at = e.at, sec = hundredths(e.seconds), dps = hundredths(e.dps), sim = hundredths(e.sim.dps),
                      real = hundredths(real), commit = e.sim.commit })
end
local function share(r) return 100 * r.dps / r.sim end
-- Oldest first, and not too many: the oldest go, but never the best percentage or the most DPS on a boss.
local function thin(list)
  table.sort(list, function(a, b) if a.at ~= b.at then return a.at < b.at end; return a.name < b.name end)
  if #list <= PER_BOSS then return list end
  local bosses, by, total = {}, {}, #list
  for i = 1, #list do
    local r = list[i]
    local b = by[r.name]
    if not b then b = {}; by[r.name] = b; bosses[#bosses + 1] = b end
    b[#b + 1] = r
  end
  local function drop(b)
    local p, d, at = 1, 1, 1
    for i = 2, #b do
      if share(b[i]) > share(b[p]) then p = i end
      if b[i].dps > b[d].dps then d = i end
    end
    while at < #b and (at == p or at == d) do at = at + 1 end
    table.remove(b, at)
    total = total - 1
  end
  for i = 1, #bosses do while #bosses[i] > PER_BOSS do drop(bosses[i]) end end
  while total > ALL_BOSSES do                                -- from the boss with the most kills
    local most = bosses[1]
    for i = 2, #bosses do if #bosses[i] > #most then most = bosses[i] end end
    drop(most)
  end
  local out = {}
  for i = 1, #bosses do for j = 1, #bosses[i] do out[#out + 1] = bosses[i][j] end end
  table.sort(out, function(a, b) if a.at ~= b.at then return a.at < b.at end; return a.name < b.name end)
  return out
end
-- Records from anywhere made into one good list: broken ones out, each kill once (the one with a second number, else the first).
function HI.tidyRecords(raw)
  local list, at = {}, {}
  for _, x in pairs(raw) do
    local r = goodRecord(x)
    if r then
      local id = r.at .. '|' .. r.name
      local n = at[id]
      if not n then n = #list + 1; at[id] = n; list[n] = r
      elseif r.real and not list[n].real then list[n] = r end
    end
  end
  return thin(list)
end
-- The records of your character. Looked through once after each start, with the kills that are saved (each is known by its
-- time, so none comes twice). The very first time also the kills of the entries that became this one (WarlockSimDB.charsOld).
local checkedRecords
local function records(again)
  local s = WL.charStore and WL.charStore(true)
  if not s then return nil end
  if again or type(s.progress) ~= 'table' or s.progress ~= checkedRecords then
    local all = {}
    local function kills(list) for _, e in pairs(tableOr(list)) do all[#all + 1] = HI.recordOf(e) end end
    for _, r in pairs(tableOr(s.progress)) do all[#all + 1] = r end
    kills(s.history)
    if type(s.progress) ~= 'table' then
      local me = WL.charKey()
      for key, old in pairs(tableOr(WL.db.charsOld)) do
        if type(key) == 'string' and key:match('^[^%- ]*') == me and type(old) == 'table' then kills(old.history) end
      end
    end
    s.progress = HI.tidyRecords(all)
    checkedRecords = s.progress
  end
  return s
end
-- A kill was simmed (again, or its second number has come): its own record, new or brought up to date.
local function record(e)
  local s, r = records(), HI.recordOf(e)
  if not (s and r) then return end
  local list = s.progress
  for i = 1, #list do if list[i].at == r.at and list[i].name == r.name then list[i] = r; return end end
  list[#list + 1] = r
  s.progress = thin(list)
  checkedRecords = s.progress
end
-- What the page shows, the boss killed last first: { name, kills = oldest first { at, seconds, dps, simDps, pct, secondPct,
-- secondDps }, latest, best, most (the kills with the best percentage and the most DPS), and with two kills or more:
-- before (the average percentage of the up to 5 kills before the latest), count (how many these are), change, trend }.
function HI.progress()
  HI.list()
  local s, out, by = records(), {}, {}
  for _, r in ipairs(s and s.progress or {}) do
    local b = by[r.name]
    if not b then b = { name = r.name, kills = {} }; by[r.name] = b; out[#out + 1] = b end
    local k = { at = r.at, seconds = r.sec, dps = r.dps, simDps = r.sim, pct = share(r), secondPct = r.real and 100 * r.dps / r.real, secondDps = r.real }
    b.kills[#b.kills + 1] = k
    b.latest = k
    if not b.best or k.pct > b.best.pct then b.best = k end
    if not b.most or k.dps > b.most.dps then b.most = k end
  end
  for i = 1, #out do
    local b = out[i]
    local n = #b.kills
    if n > 1 then
      local sum = 0
      b.count = min(TREND_KILLS, n - 1)
      for j = n - b.count, n - 1 do sum = sum + b.kills[j].pct end
      b.before = sum / b.count
      b.change = floor(b.latest.pct - b.before + 0.5)
      b.trend = b.change >= TREND_POINTS and 'better' or b.change <= -TREND_POINTS and 'worse' or 'steady'
    end
  end
  table.sort(out, function(a, b) if a.latest.at ~= b.latest.at then return a.latest.at > b.latest.at end; return a.name < b.name end)
  return out
end

-- ---------------------------------------------------------------------------------------------------------------------
-- unsimmed: kills that dropped out of the last 10 before they were simmed. They are not shown, only simmed (after the shown
-- ones, HI.start) for their record, and are then gone. WarlockSimDB.chars[you].unsimmed[i], newest first: a kill with only
-- what its sim needs, about 4 KB in the saved file.
-- ---------------------------------------------------------------------------------------------------------------------
local MAX_UNSIMMED = 25
local NEEDED = { v = true, name = true, at = true, seconds = true, dps = true, hidden = true, casts = true, snap = true, had = true, sim = true, waiting = true }
local function wantsReal(e) return e.had ~= nil and not e.had.why and not e.real end
local function waits(e) return (not e.sim or wantsReal(e)) and e.snap ~= nil and not e.noSim and not e.waiting end
local function isRecorded(e) return e.sim ~= nil and not wantsReal(e) end
-- The same table, as its character may still be read once more (laters) or its sim be running.
local function slim(e)
  for k in pairs(e) do if not NEEDED[k] then e[k] = nil end end
  local casts = {}
  for k, n in pairs(e.casts) do if k:sub(1, 3) == 'id:' then casts[k] = n end end   -- the items you used (realConfig)
  e.casts = casts
  if e.sim then e.sim = { dps = e.sim.dps, commit = e.sim.commit, dur = e.sim.dur, busy = e.sim.busy, spells = {}, up = {} } end
  return e
end
local function newestFirst(list)
  table.sort(list, function(a, b) if a.at ~= b.at then return a.at > b.at end; return a.name < b.name end)
  for i = #list, MAX_UNSIMMED + 1, -1 do list[i] = nil end
  return list
end
-- Saved ones (raw, from anywhere) made into a good list: broken ones out, each once, none that is among the shown kills or
-- has its record already.
function HI.tidyUnsimmed(raw, shown, done)
  local list, had = {}, {}
  local function id(e) return e.at .. '|' .. e.name end
  for i = 1, #shown do had[id(shown[i])] = true end
  local recorded = {}
  for i = 1, #done do recorded[id(done[i])] = done[i] end
  for _, e in pairs(raw) do
    local ok, use = pcall(usable, e)
    if ok and use and e.dps and e.dps > 0 and not tooShort(e) and not e.noSim and e.snap and not isRecorded(e) and not had[id(e)] then
      local r = recorded[id(e)]
      if not r or (e.sim and not r.real) then had[id(e)] = true; list[#list + 1] = slim(e) end
    end
  end
  return newestFirst(list)
end
local checkedUnsimmed
local function unsimmed()
  local s = WL.charStore and WL.charStore(true)
  if not s then return {} end
  local shown = HI.list()
  if type(s.unsimmed) ~= 'table' or s.unsimmed ~= checkedUnsimmed then
    local r = records()
    s.unsimmed = HI.tidyUnsimmed(tableOr(s.unsimmed), shown, r.progress)
    checkedUnsimmed = s.unsimmed
  end
  return s.unsimmed
end
-- A kill drops out of the last 10: kept when it has your DPS, was long enough for a record and its sim is still to come.
local function dropped(e)
  if not (e.dps and e.dps > 0 and e.snap) or tooShort(e) or e.noSim or isRecorded(e) then return end
  local list = unsimmed()
  list[#list + 1] = slim(e)
  newestFirst(list)
end
-- It has its record now, or it can never get one.
local function forget(e)
  local list = unsimmed()
  for i = #list, 1, -1 do
    if list[i] == e then table.remove(list, i); contexts[e.snap] = nil end
  end
end

local checkedList
function HI.list()
  local s = WL.charStore and WL.charStore(true)
  if not s then return {} end
  if type(s.history) ~= 'table' then s.history = {} end
  if checkedList ~= s.history then                           -- once after each start: what was saved may be broken
    local good = {}
    for i = 1, 100 do
      local e = s.history[i]
      if e ~= nil and #good < MAX_KILLS then
        local ok, use = pcall(usable, e)
        if ok and use then good[#good + 1] = e end
      end
    end
    s.history = good
    checkedList = good
    local ok, err = pcall(records, true)                     -- before a kill can drop out: each that is simmed has its record
    if not ok then HI.lastError = tostring(err) end
  end
  return s.history
end

-- Your character right after the fight, once: the snapshot, its note, and what was on you. Dead, with no character read
-- before (just after an update of the addon): w.unread, and it is looked for again until you live.
local function firstLook(w)
  if w.snap or w.snapNote then return end
  local ok, snap, said, fresh = pcall(snapshot, { pet = w.pet, died = w.died })
  w.unread = ok and not snap and call(UnitIsDeadOrGhost, 'player') == true or nil
  if not ok or w.unread then return end
  w.snap, w.snapNote = snap, said
  local after = false
  for i = 1, #pre do if pre[i][2] == 'd' and pre[i][1] >= w.over then after = true end end
  local good, had = pcall(onYou, w, fresh and snap and snap.ch or nil, after)
  w.had = good and had or nil
end

local function clock(sec) sec = floor(sec + 0.5); return string.format('%d:%02d', floor(sec / 60), sec % 60) end

local METER_OFF = 'The game\'s damage meter was off, so your damage is not known. Turn it on in the game\'s options.'
local METER_LATE = 'The game did not give out the damage meter\'s numbers in time, so your damage is not known.'
local METER_NONE = METER_LATE .. ' It may be turned off in the game\'s options.'

-- w: the encounter that ended in a kill; meter: what the damage meter said (or nil); why: a note when it said nothing.
local function store(w, meter, why)
  local T = w.seconds
  local e = { v = 1, name = w.name, zone = w.zone, at = w.at, seconds = T, notes = {} }
  firstLook(w)
  e.snap, e.had = w.snap, w.had
  local C = contextOf(e)
  local a = analyse(w.rec, w.t0, T, C)
  for k, v in pairs(a) do e[k] = v end
  e.endMana, e.maxMana = w.endMana, w.maxMana
  if meter then
    e.total, e.dps, e.spells, e.boss, e.petDmg = meter.total, meter.total / T, meter.spells, meter.boss, 0
    for i = 1, #meter.spells do local r = meter.spells[i]; if r.pet or (r.key and r.key:sub(1, 4) == 'pet:') then e.petDmg = e.petDmg + r.dmg end end
    if meter.sec and meter.sec > 1.25 * T + 10 then
      e.loose = true
      e.dps = meter.boss and meter.boss / T or nil
      e.notes[#e.notes + 1] = 'The damage meter counted a longer fight (' .. clock(meter.sec) .. ') than the boss took. ' ..
        (meter.boss and 'Your DPS is your damage on the boss alone; the spells hold the rest too.' or 'So your DPS on the boss is not known; the spells hold the rest too.')
    end
  else
    e.spells = {}
    e.notes[#e.notes + 1] = why or METER_LATE
  end
  if not e.total then
    local any = a.hidden > 0
    for _ in pairs(a.casts) do any = true end
    if not any then return nil end                           -- no cast of yours and no damage: you were not in it
  end
  if w.snapNote and w.place and w.place.kind == 'raid' then e.oldRead = true end   -- read before the raid: the world buffs of then
  if not e.snap then e.noSim = w.snapNote or NO_CHARACTER
  elseif w.snapNote then e.notes[#e.notes + 1] = w.snapNote
  else
    e.waiting = true
    laters[#laters + 1] = { e = e, w = w, till = w.over + CALM_LAST }
  end
  local list, at = HI.list(), 1
  while list[at] and list[at].at > e.at do at = at + 1 end   -- newest first, also when an earlier one had to wait longer
  table.insert(list, at, e)
  while #list > MAX_KILLS do dropped(table.remove(list)) end
  changed()
  return e
end

-- Your numbers once more when the procs of the fight have run out. Returns true when the kill has its final character. Only
-- where the boss died: outside the raid the raid's buffs and auras are gone and other ones may be on you, so once you have left
-- the first reading stays.
local function sameWorn(a, b)
  local x, y = a.worn or {}, b.worn or {}
  for inv = 1, 18 do if (x.items or {})[inv] ~= (y.items or {})[inv] then return false end end
  if x.mainEnchant ~= y.mainEnchant or a.level ~= b.level then return false end
  for k, v in pairs(a.talents) do if b.talents[k] ~= v then return false end end
  for k, v in pairs(b.talents) do if a.talents[k] ~= v then return false end end
  return true
end
local function readAgain(l)
  local e = l.e
  if e.sim or e.snap ~= l.w.snap then return true end
  if call(UnitIsDeadOrGhost, 'player') == true then return false end
  if l.w.place and not samePlace(l.w.place, place()) then return true end
  local snap, why = snapshot({ pet = l.w.pet, died = l.w.died })
  if not snap or why then return false end
  if sameWorn(e.snap.ch, snap.ch) then
    snap.set, snap.o, snap.tpl = e.snap.set, e.snap.o, e.snap.tpl   -- the settings stay those of the kill
    snap.ch.sacrifice = e.snap.ch.sacrifice or snap.ch.sacrifice
    snap.ch.pet = e.snap.ch.pet
    e.snap = snap
  end
  return true
end

local function look(w)                                       -- one look at the meter; true: the kill is stored
  firstLook(w)
  local again, why
  local timeLeft = w.out < FIRST_LOOK + GIVE_UP and GetTime() < w.over + LAST
  if not w.meter then w.meter, again = readMeter(w) end
  if timeLeft and (w.unread or not w.meter and again) then return false end
  if not w.meter then why = not again and METER_OFF or (w.anySession and METER_LATE or METER_NONE) end
  local ok, err = pcall(store, w, w.meter, why)
  if not ok then HI.lastError = tostring(err) end
  return true
end
-- Out of combat only: the kills that wait for the meter, then the ones whose character is read once more.
frame:SetScript('OnUpdate', function()
  local now = GetTime()
  local dt = min(1, now - (lastTick or now))
  lastTick = now
  if inCombat() then calmFrom = nil
  else
    calmFrom = calmFrom or now
    local i = 1
    while queue[i] do
      local w, gone = queue[i], false
      w.out = w.out + dt
      if w.out >= w.nextLook then
        w.nextLook = w.out + RETRY
        gone = look(w)
      end
      if gone then table.remove(queue, i) else i = i + 1 end
    end
  end
  for i = #laters, 1, -1 do
    local l = laters[i]
    local done = now >= l.till                               -- too long ago: the first reading counts
    if not done and calmFrom and now - calmFrom >= CALM and now >= (l.next or 0) then
      l.next = now + RETRY
      local ok, r = pcall(readAgain, l)
      done = not ok or r
    end
    if done then
      table.remove(laters, i)
      l.e.waiting = nil
      changed()
    end
  end
  if #queue == 0 and #laters == 0 then frame:Hide(); lastTick = nil end
end)

-- Is this encounter one to keep? Raids and world bosses (outside of any instance) only. When the game does not say where
-- you are: by the size of the group, or by the kind of group it is made for; kept when that is not known either.
local KEEP = { raid = true, none = true, party = false, scenario = false, pvp = false, arena = false }
local function isRaidBoss(difficulty, size)
  local _, kind = call(IsInInstance)
  local keep = KEEP[plain(kind, 'string') or '']
  if keep == nil then
    _, kind = call(GetInstanceInfo)
    keep = KEEP[plain(kind, 'string') or '']
  end
  if keep ~= nil then return keep end
  size, difficulty = num(size), num(difficulty)
  if size and size >= 1 then return size > 5 end
  if difficulty then
    _, kind = call(GetDifficultyInfo, difficulty)
    keep = KEEP[plain(kind, 'string') or '']
  end
  return keep ~= false
end

local function encounterStart(eid, name, difficulty, size)
  local now = GetTime()
  calmFrom = nil
  for k, r in pairs(Rs) do if now - r.t0 > 3600 then Rs[k] = nil end end   -- one whose end was never told
  if not isRaidBoss(difficulty, size) then                   -- not recorded; its end only clears the casts before the next pull
    Rs[num(eid) or plain(name, 'string') or 'Boss'] = nil
    return
  end
  local R = { name = plain(name, 'string') or 'Boss', t0 = now, rec = {}, sessions = sessionsNow(), pet = petNow(), names = {} }
  R.names[R.name] = true
  local inst = call(GetInstanceInfo)
  R.zone = plain(inst, 'string') or plain(call(GetRealZoneText), 'string')
  for i = 1, #pre do
    local r = pre[i]
    if r[1] >= now - BEFORE then
      if r[5] == nil and r[6] ~= nil and r[6] == R.name then r = { r[1], r[2], r[3], r[4], 1, r[6] } end
      R.rec[#R.rec + 1] = r
    end
  end
  if call(UnitIsDeadOrGhost, 'player') == true then R.rec[#R.rec + 1] = { now, 'd', 0 } end
  Rs[num(eid) or R.name] = R
end
local function encounterEnd(eid, name, success)
  local key = num(eid) or plain(name, 'string') or 'Boss'
  local r = Rs[key]
  Rs[key] = nil
  pre = {}                                                   -- its casts are no opener of the next boss
  if not r or isSecret(success) or not (success == 1 or success == true) then return end   -- a wipe: nothing is kept
  r.over = GetTime()
  r.place = place()
  r.seconds, r.at = r.over - r.t0, (time and time()) or 0
  if not (r.seconds > 1) then return end
  r.endMana, r.maxMana = num(call(UnitPower, 'player', 0)), num(call(UnitPowerMax, 'player', 0))
  r.pet = r.pet or petNow()
  for i = 1, #r.rec do if r.rec[i][2] == 'd' and r.rec[i][1] >= r.t0 then r.died = true end end
  r.endId = 0                                                -- the meter's newest fight at this moment
  for id in pairs(sessionsNow()) do if id > r.endId then r.endId = id end end
  if r.endId > 0 and r.sessions[r.endId] == nil then r.only = r.endId end   -- it came up in this fight: it is this fight
  r.out, r.nextLook = 0, FIRST_LOOK
  queue[#queue + 1] = r
  calmFrom = nil
  frame:Show()
end

frame:SetScript('OnEvent', function(_, event, a, b, c, d, e)
  if event == 'ENCOUNTER_START' then pcall(encounterStart, a, b, c, d)
  elseif event == 'ENCOUNTER_END' then pcall(encounterEnd, a, b, e)
  elseif event == 'PLAYER_DEAD' then note('d', 0)
  elseif event == 'PLAYER_ALIVE' then if call(UnitIsDeadOrGhost, 'player') ~= true then note('a', 0) end   -- also sent when you release
  elseif event == 'PLAYER_UNGHOST' then note('a', 0)
  elseif event == 'PLAYER_REGEN_DISABLED' then calmFrom = nil
  else pcall(onCast, event, a, b, c, d) end
end)
frame:RegisterEvent('ENCOUNTER_START')
frame:RegisterEvent('ENCOUNTER_END')
frame:RegisterEvent('PLAYER_DEAD')
frame:RegisterEvent('PLAYER_ALIVE')
frame:RegisterEvent('PLAYER_UNGHOST')
frame:RegisterEvent('PLAYER_REGEN_DISABLED')
for _, ev in ipairs({ 'UNIT_SPELLCAST_SENT', 'UNIT_SPELLCAST_START', 'UNIT_SPELLCAST_STOP', 'UNIT_SPELLCAST_FAILED', 'UNIT_SPELLCAST_INTERRUPTED',
                      'UNIT_SPELLCAST_SUCCEEDED', 'UNIT_SPELLCAST_CHANNEL_START', 'UNIT_SPELLCAST_CHANNEL_STOP' }) do
  if frame.RegisterUnitEvent then frame:RegisterUnitEvent(ev, 'player') else frame:RegisterEvent(ev) end
end
WL.perfWatch('history', frame)                               -- /wsim perf
WL.logoutHooks[#WL.logoutHooks + 1] = function()             -- a reload while kills wait for the meter: kept without it
  for i = 1, #queue do pcall(store, queue[i], queue[i].meter, METER_LATE) end
  queue = {}
end

-- ---------------------------------------------------------------------------------------------------------------------
-- the sim of the kills
-- ---------------------------------------------------------------------------------------------------------------------
-- How many kills wait for their sim, and how many of these are not among the last 10 any more.
function HI.pending()
  local n, more, list = 0, 0, HI.list()
  for i = 1, #list do if waits(list[i]) then n = n + 1 end end
  list = unsimmed()
  for i = 1, #list do if waits(list[i]) then more = more + 1 end end
  return n + more, more
end
local function simFights() return max(10, min(SIM_FIGHTS, floor(tonumber(WL.db.options.fights) or SIM_FIGHTS))) end

-- WL.simulate in a coroutine of its own: its pauses are passed on, its error is caught (a pcall could not be paused in).
local function simSafe(...)
  local co, args, n = coroutine.create(WL.simulate), { ... }, select('#', ...)
  local ok, r = coroutine.resume(co, unpack(args, 1, n))
  while ok and coroutine.status(co) ~= 'dead' do
    coroutine.yield()
    ok, r = coroutine.resume(co)
  end
  if ok then return r end
  HI.lastError = tostring(r)
  return nil, tostring(r)
end
-- wait: a function, true while the sim is to wait (the History page: while you fight or the page is not shown); it then
-- keeps its place, and gives way to any sim you start (the kills simmed so far are kept, the one it was on is simmed again
-- later). Without it the sim runs to the end.
function HI.start(wait)
  if not WL.db then return false, 'Not ready yet.' end
  if inCombat() then return false, 'You are in combat: your kills are simmed after the fight.' end
  if WL.jobRunning() then return false, 'A sim is running: wait for it or press Stop.' end
  if HI.pending() == 0 then return false, 'No kill waits for its sim.' end
  local list, runs = HI.list(), {}
  -- each kill: the sim with your Raid setup, then the one with only what was on you - unless both are the same
  local function prepare(e)
    local C, err = contextOf(e)
    if C then
      local errs = WL.validateBuild(C.build, true)
      if #errs > 0 then C, err = nil, errs[1] end
    end
    if not C then e.noSim = 'This kill could not be simmed: ' .. tostring(err); return end
    if not e.sim then runs[#runs + 1] = { e = e } end
    if wantsReal(e) then
      local ok, cfg, d = pcall(realConfig, e, C.cfg, C.other)
      if not ok then HI.lastError = tostring(cfg); e.real = { why = 'what was on you could not be worked out.' }
      elseif #d.missing == 0 and #d.extra == 0 and not d.world then
        e.real = { same = true, open = d.open, other = d.other }
        if e.sim then record(e) end                          -- simmed before: only its record is brought up to date
      else runs[#runs + 1] = { e = e, cfg = cfg, d = d } end
    end
  end
  for i = 1, #list do if waits(list[i]) then prepare(list[i]) end end
  -- then the kills that are not shown any more, each made ready when its turn comes: first the next one, and how many runs
  -- all of them take at most
  local tried = {}
  local function more()
    local first, count = nil, 0
    for _, e in ipairs(unsimmed()) do
      if waits(e) and not tried[e] then first = first or e; count = count + (e.sim and 0 or 1) + (wantsReal(e) and 1 or 0) end
    end
    return first, count
  end
  local function prepareMore()                               -- until there is something to sim, or none is left
    local at = #runs
    while #runs == at do
      local e = more()
      if not e then return end
      tried[e] = true
      prepare(e)
      if not waits(e) and #runs == at then forget(e) end
    end
  end
  if #runs == 0 then prepareMore() end
  if #runs == 0 then changed(); return false, 'No kill waits for its sim.' end
  local n = simFights()
  local ok = WL.startJob('History: ' .. runs[1].e.name, n * (#runs + select(2, more())), function(j)
    j.result.kind, j.result.count, j.result.ended = 'history', 0, 0   -- ended: runs after which a kill waited no more
    local i = 0
    while true do
      if i == #runs then prepareMore(); j.total = n * (#runs + select(2, more())) end
      if i == #runs then break end
      i = i + 1
      local e, second = runs[i].e, runs[i].cfg
      local C = contextOf(e)
      j.label = 'History: ' .. e.name
      if C and second then
        if e.sim then
          local cfg, d = copy(second), runs[i].d
          cfg.fight.duration = min(LONG, e.seconds)
          local res = simSafe(C.build, C.race, cfg, { iterations = n, onFight = function() j.done = j.done + 1 end, stop = WL.singleStop() })
          if res then
            e.real = { dps = res.dps, err = res.dpsErr, n = res.iterations, pct = e.dps and 100 * e.dps / res.dps or nil, missing = d.missing, extra = d.extra, open = d.open, other = d.other, world = d.world }
          else e.real = { why = 'that sim stopped with an error.' } end
        end
      elseif C then
        local cfg = copy(C.cfg)
        cfg.fight.duration = min(LONG, e.seconds)
        local K = { up = {}, busy = 0, fights = 0, endMana = 0 }
        local res = simSafe(C.build, C.race, cfg, { iterations = n, onFight = function() j.done = j.done + 1 end, stop = WL.singleStop(), track = K })
        if res then
          local m = { dps = res.dps, err = res.dpsErr, sd = res.dpsSd, min = res.dpsMin, max = res.dpsMax, n = res.iterations, dur = cfg.fight.duration,
                      busy = K.busy / K.fights, taps = res.lifeTaps, minMana = res.minMana, endMana = K.endMana / K.fights, maxMana = res.stats.maxMana,
                      up = {}, spells = {}, pet = 0, build = C.title, commit = WL.SIM_COMMIT }
          for k, v in pairs(K.up) do m.up[k] = v / K.fights end
          for k, r in pairs(res.bySpell) do
            local at, c, d = k == 'shadowBoltMax' and 'shadowBolt' or k, r.casts, r.dmg   -- both ranks of a build in one row (the meter's rows by name too)
            local other = res.bySpell[k == 'shadowBolt' and 'shadowBoltMax' or k == 'shadowBoltMax' and 'shadowBolt' or '']
            if other then c, d = c + other.casts, d + other.dmg end
            m.spells[at] = { c = floor(c * 100 + 0.5) / 100, d = floor(d + 0.5) }
            if k:sub(1, 4) == 'pet:' then m.pet = m.pet + r.dmg end
          end
          e.sim, e.simDps = m, m.dps
          if e.dps then
            local below = 0
            for f = 1, #res.dpsList do if res.dpsList[f] < e.dps then below = below + 1 end end
            e.pct, e.better = 100 * e.dps / m.dps, 100 * below / #res.dpsList
          end
        else e.noSim = 'This kill could not be simmed (the sim stopped with an error).' end
      end
      j.done = n * i                                         -- a run that stopped early moves the bar on to the next one
      if not second then j.result.count = j.result.count + 1 end
      record(e)
      if not waits(e) then forget(e); j.result.ended = j.result.ended + 1 end   -- one that is not shown any more (it may have dropped out just now)
      changed()
    end
  end, false, wait)
  if not ok then return false, 'A sim is running: wait for it or press Stop.' end
  return true
end

-- ---------------------------------------------------------------------------------------------------------------------
-- what the page shows of a kill
-- ---------------------------------------------------------------------------------------------------------------------
local function whole(n)
  local s = tostring(floor(n + 0.5))
  local neg = s:sub(1, 1) == '-' and '-' or ''
  s = s:gsub('^%-', ''):gsub('%..*$', '')
  while true do
    local t, k = s:gsub('^(%d+)(%d%d%d)', '%1,%2')
    s = t
    if k == 0 then break end
  end
  return neg .. s
end
local function sec(x) return string.format('%.1f s', x) end
local function times(n, one, many) return n == 1 and one or (n .. ' ' .. many) end
local function pctOf(x, T) return floor(100 * x / T + 0.5) .. '%' end

-- The name (and a spell id for its picture) of one of the sim's damage rows.
local function rowName(key)
  local s = WL.SPELLS[key]
  if s then return s.name, s.id end
  if key == 'touchOfTheGrave' then return 'Touch of the Grave', 1260201 end
  if key == 'pet:melee' then return 'Demon melee' end
  if key == 'pet:brand' then return 'Demonic Brand' end
  if key:sub(1, 4) == 'pet:' then
    for _, p in pairs(WL.DEFAULT_CONFIG.pets) do if p.spell and p.spell.key == key:sub(5) then return p.spell.name .. ' (' .. p.name .. ')', p.spell.id end end
  elseif key:sub(1, 5) == 'item:' then
    -- the Arcanite Dragonling's rows: item:<key> (its melee) and item:<key>:<spell> (Flame Buffet, Flame Breath)
    local ck, gk = key:match('^item:([^:]+):(.+)$')
    local c = WL.DEFAULT_CONFIG.consumables[ck or key:sub(6)]
    local gs = gk and c and c.guardian and c.guardian[gk]
    if gs then return gs.name .. ' (' .. c.name .. ')', gs.id end
    return c and (c.name .. (c.guardian and ' (melee)' or '')) or key
  elseif key:sub(1, 11) == 'trinket:set' then
    local f = WL.SET_FX and WL.SET_FX[tonumber(key:sub(12))]
    return f and (f.name .. ' (set bonus)') or key, nil, f and f.name
  elseif key:sub(1, 8) == 'trinket:' then
    local id = tonumber(key:sub(9))
    local f = (WL.TRINKET_FX and WL.TRINKET_FX[id]) or (WL.ITEM_FX and WL.ITEM_FX[id]) or (WL.ENCHANT_FX and WL.ENCHANT_FX[id])
    return f and f.name or key
  end
  return key
end
-- The sim's row of an item (trinket, potion, explosive) the meter's spell belongs to, or nil.
local function itemRow(r, sim)
  for k in pairs(sim) do
    local item
    local _, gid = rowName(k)
    if gid and r.id and gid == r.id and k:sub(1, 5) == 'item:' then return k end   -- the Arcanite Dragonling's Flame Buffet / Flame Breath
    if k:sub(1, 5) == 'item:' then local c = WL.DEFAULT_CONFIG.consumables[k:sub(6)]; item = c and c.id
    elseif k:sub(1, 8) == 'trinket:' then item = tonumber(k:sub(9)) or 0 end
    if item then
      local name, _, set = rowName(k)
      if r.name and (r.name == name or r.name == set) then return k end
      local use, sid
      if item > 0 then use, sid = call(C_Item and C_Item.GetItemSpell, item) end
      if (sid and sid == r.id) or (use and use == r.name) then return k end
    end
  end
  return nil
end

-- Damage rows: yours and the sim's side by side, biggest first.
local function spellRows(e, sim, scale)
  local rows, at = {}, {}
  local function get(key, name, id)
    local x = at[key]
    if not x then x = { key = key, name = name, spellId = id }; at[key] = x; rows[#rows + 1] = x end
    return x
  end
  for i = 1, #e.spells do
    local r = e.spells[i]
    local key = type(r.key) == 'string' and r.key or nil
    if not key and sim and not r.pet then key = itemRow(r, sim.spells) end
    local x
    if key then local n, id = rowName(key); x = get(key, n, id or r.id)
    else
      local n = plain(r.name, 'string') or spellName(r.id) or ('Spell ' .. r.id)
      local pet = plain(r.pet, 'string')
      x = get('id:' .. r.id .. (pet or ''), pet and (n .. ' (' .. pet .. ')') or n, r.id)
    end
    x.dmg = (x.dmg or 0) + r.dmg
    x.casts = x.casts or e.casts['id:' .. r.id]
  end
  if sim then
    for k, s in pairs(sim.spells) do
      if s.c * scale >= 0.05 or s.d * scale >= 0.5 then
        local n, id = rowName(k)
        local x = get(k, n, id)
        if s.c > 0 and k:sub(1, 4) ~= 'pet:' then x.simCasts = floor(s.c * scale * 10 + 0.5) / 10 end
        if s.d > 0 then x.simDmg = s.d * scale end
      end
    end
  end
  for k, n in pairs(e.casts) do
    if WL.SPELLS[k] and k:sub(1, 3) ~= 'id:' then
      local name, id = rowName(k)
      local x = get(k, name, id)
      x.casts = n
    end
  end
  for i = 1, #rows do
    local x = rows[i]
    if e.total and not e.loose and x.simDmg and not x.dmg then x.dmg = 0 end
    if sim and not x.casts and x.simCasts and WL.SPELLS[x.key] then x.casts = 0 end
    if e.loose then x.diff = nil                              -- the rows hold more than the boss
    elseif sim and x.dmg then
      x.diff = x.dmg - (x.simDmg or 0)
      if x.simDmg and x.dmg < 0.9 * x.simDmg and -x.diff > 0.01 * e.total then x.behind = true end
    elseif sim and x.simCasts and x.casts and x.casts < 0.8 * x.simCasts and x.simCasts - x.casts >= 2 and x.key ~= 'lifeTap' then x.behind = true end
  end
  table.sort(rows, function(a, b)
    local x, y = a.dmg or a.simDmg or 0, b.dmg or b.simDmg or 0
    if x ~= y then return x > y end
    local p, q = a.simCasts or a.casts or 0, b.simCasts or b.casts or 0
    if p ~= q then return p > q end
    return a.key < b.key
  end)
  return rows
end

-- The DoTs and the curse to judge: { key, name, you (seconds), sim (seconds), span }; the two Banes are one.
local function uptimes(e, sim, scale, C)
  local out, SPELLS = {}, C and C.SPELLS or WL.SPELLS
  local function one(key, name, mine, theirs)
    if mine >= 0.05 * e.seconds or (theirs or 0) >= 0.05 * e.seconds then out[#out + 1] = { key = key, name = name, you = mine, sim = theirs } end
  end
  local su = sim and sim.up or {}
  one('bane', 'Bane', (e.up.baneOfAgony or 0) + (e.up.baneOfDoom or 0), sim and scale * ((su.baneOfAgony or 0) + (su.baneOfDoom or 0)))
  for i = 1, #WL.SPELL_ORDER do
    local k = WL.SPELL_ORDER[i]
    local s = SPELLS[k]
    if s and (s.kind == 'dot' or s.kind == 'hybrid') and not BANE[k] then one(k, s.name, e.up[k] or 0, sim and scale * (su[k] or 0)) end
  end
  local other = C and C.cfg.debuffs.coeOther and C.cfg.debuffs.coeOther.on
  if not other then one('curseOfElements', 'Curse of the Elements', e.up.curseOfElements or 0, sim and scale * (su.coe or 0)) end
  return out
end
local function fewHidden(e)
  local n = 0
  for _, v in pairs(e.casts) do n = n + v end
  return e.hidden <= 0.05 * (n + e.hidden)
end
local function mostlyBoss(e) return e.offBoss <= 0.4 * (e.onBoss + e.offBoss) or e.offBoss == 0 end
local function dotsJudged(e) return fewHidden(e) and mostlyBoss(e) and (e.bosses or 0) <= 1 end
local function noCurse(e, sim, scale) return sim ~= nil and (e.up.curseOfElements or 0) < 0.05 * e.seconds and scale * (sim.up.coe or 0) >= 0.05 * e.seconds end

-- What went wrong, each as the DPS it took, biggest first (a simpler copy of Forever Warlocking's "What it cost you").
--   a second you did not cast: what a second of your own casting did in this fight;
--   a second a DoT was down: its ticks per second, less the casting it saves; a tick cut off: one tick.
local function costs(e, sim, scale, C, ups)
  local T, rows = e.seconds, {}
  local cb = C.cfg.combat
  local gcd = max(cb.minGcd, cb.gcd / ((1 + C.stats.hastePct / 100) * (C.stats.speedMult or 1)))   -- x the world buff (sim v268)
  local pet = e.petDmg or 0
  local rate = e.busy > 1 and (e.total - pet) / e.busy or 0
  local SPELLS, tbl = C.SPELLS, C.tbl
  local function add(what, detail, lost) if lost > 0 then rows[#rows + 1] = { what = what, detail = detail, dps = lost / T } end end
  local alive = max(0, T - e.dead)

  local idle, simIdle = max(0, alive - e.busy), max(0, (sim.dur - sim.busy) * scale) * alive / T
  if idle - simIdle > 0.3 then
    add('Time not casting', sec(idle) .. ' with no cast and no global cooldown running; the sim: ' .. sec(simIdle), (idle - simIdle) * rate)
  end
  if e.dead > 0.5 then add('Dead', 'You were dead for ' .. sec(e.dead), e.dead * rate) end
  if e.stopped.s > 0.3 then
    add('Casts you stopped', times(e.stopped.n, 'One cast', 'casts') .. ' stopped (by moving, by hand or by an enemy) after ' .. sec(e.stopped.s) .. ' of casting in all', e.stopped.s * rate)
  end
  if fewHidden(e) then
    if dotsJudged(e) then
      for i = 1, #ups do
        local u = ups[i]
        local theirs = u.sim * alive / T
        local missing = theirs - u.you
        local key = u.key == 'bane' and 'baneOfAgony' or u.key
        if missing >= 1 and 100 * missing / T >= 2 and not (key == 'curseOfElements' and noCurse(e, sim, scale)) then
          local said = 'On the boss for ' .. pctOf(u.you, T) .. ' of the fight; the sim: ' .. pctOf(u.sim, T)
          if key == 'curseOfElements' then
            local p = SPELLS.curseOfElements.dmgTakenPct or 0
            add('Curse of the Elements down', said .. '. Your own damage only; at least this much, as the curse also takes away resistance', missing * e.total / T * p / 100)
          elseif tbl[key] and tbl[key].tickDmg and SPELLS[key].duration then
            local span = SPELLS[key].duration
            local perSecond = tbl[key].tickDmg * tbl[key].ticks / span
            add(u.key == 'bane' and 'No Bane on the boss' or (u.name .. ' down'), said, missing * (perSecond - rate * max(gcd, tbl[key].cast or 0) / span))
          end
        end
      end
      for k, c in pairs(e.cut) do
        if tbl[k] and tbl[k].tickDmg and SPELLS[k] then
          add(SPELLS[k].name .. ' cast again too early', (c.n == 1 and 'Once' or c.n .. ' times') .. ', cutting off ' .. times(c.ticks, '1 tick', 'ticks') .. ' that were still to come', c.ticks * tbl[k].tickDmg)
        end
      end
    end
    local gain = ((SPELLS.lifeTap.manaBase or 0) + C.stats.spi) * (1 + (WL.talentValue(C.build, 'improvedLifeTap', 'manaPct') + WL.gearTapPct(C.cfg)) / 100)   -- + Demonheart Raiment 5
    local spare = 0
    if e.endMana and gain > 0 then spare = min(floor((e.casts.lifeTap or 0) - (sim.taps or 0) * scale), floor(e.endMana / gain)) end
    if spare >= 1 then
      add('Life Taps you did not need', 'You ended with ' .. whole(e.endMana) .. ' mana: about ' .. times(spare, 'one tap', 'taps') .. ' more than the sim, a global cooldown each', spare * gcd * rate)
    end
  end
  -- your demon: only when the meter shows its damage and it did not go down with you
  local simPet = (sim.pet or 0) * scale
  if pet > 0 and simPet > 0 and e.dead < 5 and pet < 0.7 * simPet then
    add('Your demon did less', whole(pet) .. ' damage; the sim: ' .. whole(simPet) .. '. It stood about, was out of range or dead', simPet - pet)
  end
  local least, kept, sum, gap, scaled = max(1, 0.002 * e.dps), {}, 0, sim.dps - e.dps, false
  local function keep()
    for i = #rows, 1, -1 do if rows[i].dps < least then table.remove(rows, i) end end
    table.sort(rows, function(a, b) if a.dps ~= b.dps then return a.dps > b.dps end; return a.what < b.what end)
    for i = #rows, 7, -1 do rows[i] = nil end
  end
  keep()
  for i = 1, #rows do sum = sum + rows[i].dps end
  if gap > 0 and sum > gap then                              -- the mistakes cannot have cost more than you are behind
    for i = 1, #rows do rows[i].dps = rows[i].dps * gap / sum end
    scaled = true
    keep()
  end
  for i = 1, #rows do rows[i].dps = floor(rows[i].dps * 10 + 0.5) / 10; kept[i] = rows[i] end
  return kept, scaled
end

local function factRows(e, sim, scale, ups)
  local T, f = e.seconds, {}
  local alive = max(0, T - e.dead)
  local function add(label, you, theirs, behind) f[#f + 1] = { label = label, you = you, sim = theirs, behind = behind and true or nil } end
  local function time2(x) return sec(x) .. ' (' .. pctOf(x, T) .. ')' end
  local idle, simIdle = max(0, alive - e.busy), sim and max(0, (sim.dur - sim.busy) * scale) or nil
  add('Not casting', time2(idle), simIdle and time2(simIdle), simIdle and idle - simIdle > max(1, 0.02 * T))
  if e.dead > 0.5 then add('Dead', time2(e.dead), sim and '-', true) end
  if e.stopped.n > 0 then add('Casts stopped', e.stopped.n .. ' (' .. sec(e.stopped.s) .. ')', sim and '0', e.stopped.s > 0.02 * T) end
  for i = 1, #ups do
    local u = ups[i]
    add(u.name .. ' on the boss', pctOf(u.you, T), u.sim and pctOf(u.sim, T), u.sim and u.sim - u.you >= 1 and 100 * (u.sim - u.you) / T >= 5 and dotsJudged(e) and not (u.key == 'curseOfElements' and noCurse(e, sim, scale)))
  end
  local taps = e.casts.lifeTap or 0
  if taps > 0 or (sim and (sim.taps or 0) >= 0.5) then add('Life Taps', tostring(taps), sim and string.format('%.1f', (sim.taps or 0) * scale)) end
  if e.endMana then add('Mana left', whole(e.endMana), sim and num(sim.endMana) and whole(sim.endMana)) end
  if e.boss and e.total then add('Your damage on the boss', whole(e.boss) .. ' (' .. pctOf(e.boss, e.total) .. ')', nil) end
  return f
end

-- The world buffs that were on you and that no number of the sim counts: your real damage has them. C: the kill's context.
-- (In a raid most of them do nothing: the ones read there are those that worked; of an older reading only those that work anywhere.)
local function worldNames(e, C)
  local names, on, had = {}, {}, {}
  local ch = e.snap and e.snap.ch or {}
  for _, k in ipairs(type(ch.state) == 'table' and tableOr(ch.state.world) or {}) do on[k] = true end
  for _, w in ipairs(WL.WORLD_BUFFS) do
    if on[w.key] and (w.anywhere or not e.oldRead) and not had[w.name] then had[w.name] = true; names[#names + 1] = w.name end
  end
  local blessing = C and C.cfg.consumables.worldBuff
  if blessing and not blessing.on and not e.oldRead then     -- ticked: the first number has it
    for _, k in ipairs(e.had and e.had.cons or tableOr(ch.cons)) do if k == 'worldBuff' then names[#names + 1] = blessing.name or k; break end end
  end
  return names
end
-- The second number in words: a line for under the first one, and the rest of what is to be said (sentences for the notes).
local NO_SECOND = 'No second number (the reason is below)'
local function second(e, C)
  local had, r = e.had, e.real
  if not e.sim then return nil end
  local says = {}
  local function list(text, names) if #names > 0 then says[#says + 1] = text .. table.concat(names, ', ') .. '.' end end
  list('World buffs on you that the sim\'s numbers do not count, while your DPS has them: ', worldNames(e, C))
  local function none(why) table.insert(says, 1, 'No second number: ' .. why); return NO_SECOND, says end
  if not had then return none('this kill was saved before the addon noted what was on you.') end
  if had.why then return none(had.why) end
  if not r then return 'With only the buffs you really had: not simmed yet.', says end
  if r.why then return none(r.why) end
  list('Ticked, but another of its kind was on you, which counts instead: ', tableOr(r.other))
  if not r.same then
    list('Ticked in your Raid setup but not on you or not used: ', r.missing)
    list('On you or used, but not ticked: ', r.extra)
    if r.world then says[#says + 1] = 'The world buff is ticked; the second number leaves it out.' end
  end
  list('This cannot be seen and counts as ticked: ', r.open)
  says[#says + 1] = 'Boss debuffs of others count as ticked, a weapon stone as chosen.'
  if r.same and #tableOr(r.other) > 0 then return 'With only the buffs you really had: the same number.', says end
  if r.same then return #r.open > 0 and 'All that can be seen of your Raid setup was on you.' or 'Everything ticked in your Raid setup was on you.', says end
  says[#says + 1] = 'What it cost you and the numbers of the sim below are from the sim with your Raid setup.'
  return 'with only the buffs you really had:  the sim ' .. whole(r.dps), says
end

local function when(e)
  local parts = {}
  if e.zone and e.zone ~= '' then parts[#parts + 1] = e.zone end
  local day = date and call(date, '%d %b %H:%M', e.at)
  if type(day) == 'string' then parts[#parts + 1] = (day:gsub('^0', '')) end
  parts[#parts + 1] = clock(e.seconds)
  return table.concat(parts, ', ')
end
local function view(e)
  local sim, T = e.sim, e.seconds
  local C = contextOf(e)
  local scale = sim and T / sim.dur or 1
  local ups = uptimes(e, sim, scale, C)
  local v = { title = e.name, sub = when(e), dps = e.dps, simDps = sim and sim.dps, simErr = sim and num(sim.err), pct = e.pct, better = e.better and floor(e.better + 0.5),
              build = (sim and plain(sim.build, 'string')) or (C and C.title) or nil, notes = {} }
  local line, says = second(e, C)
  v.second, v.secondPct, v.secondDps, v.secondErr = line, e.real and num(e.real.pct), e.real and num(e.real.dps), e.real and num(e.real.err)
  v.secondSays = says
  v.facts = factRows(e, sim, scale, ups)
  v.spells = spellRows(e, sim, scale)
  if e.noSim and not sim then v.costNote = e.noSim
  elseif e.waiting and not sim then
    v.costNote = 'Your character is read once more half a minute after the fight, without the procs of the fight; then the kill is simmed.'
  elseif sim then
    local why = {}
    if not C then why[#why + 1] = 'What this kill was simmed with cannot be read any more, so nothing is judged.' end
    if T < SHORT then why[#why + 1] = 'Too short a fight to judge.' end
    if not e.total then why[#why + 1] = 'Without your damage nothing can be put into numbers; compare the rows below.'
    elseif e.loose then why[#why + 1] = 'The damage meter\'s numbers are not this fight\'s alone, so nothing can be put into numbers.' end
    if #why > 0 then v.costNote = table.concat(why, ' ')
    else
      local scaled
      v.costs, scaled = costs(e, sim, scale, C, ups)
      v.costNote = #v.costs == 0 and 'What is left is luck (crits, misses, procs) and the order of your casts.'
        or scaled and 'Estimates. They overlap, so together they are scaled down to what you were behind the sim.'
        or 'Estimates. The rest of the difference is luck (crits, misses, procs), the order of your casts and what the boss made you do.'
    end
  end
  local n = v.notes
  for i = 1, #e.notes do n[#n + 1] = e.notes[i] end
  if sim then n[#n + 1] = 'The sim plays your talents and gear with your Raid setup on one boss for the same time' .. (e.total and not e.loose and '; your damage includes hits on adds.' or '.') end
  for i = 1, #(says or {}) do n[#n + 1] = says[i] end
  if sim and sim.dur < T then n[#n + 1] = 'A very long fight: the sim played ' .. clock(sim.dur) .. ' of it, its numbers are scaled up.' end
  if not fewHidden(e) then n[#n + 1] = 'The game hid ' .. times(e.hidden, 'one of your casts', 'of your casts') .. ': DoTs and Life Taps are not judged.'
  elseif (e.bosses or 0) > 1 then n[#n + 1] = 'Your casts went on ' .. e.bosses .. ' different bosses: DoTs are not judged.'
  elseif not mostlyBoss(e) then n[#n + 1] = 'Many of your casts were not on the boss: DoTs are not judged.'
  else n[#n + 1] = 'How long a DoT was up comes from your casts: a resisted one is not seen.' end
  if dotsJudged(e) and noCurse(e, sim, scale) and not (C and C.cfg.debuffs.coeOther and C.cfg.debuffs.coeOther.on) then
    n[#n + 1] = 'You did not keep Curse of the Elements up (the sim does): fine if another Warlock did or you had another curse.'
  end
  if e.total and sim and (sim.pet or 0) > 0 and (e.petDmg or 0) == 0 then n[#n + 1] = 'The damage meter shows no damage of your demon.' end
  return v
end
function HI.view(e)
  if type(e) ~= 'table' then return nil end
  local ok, v = pcall(view, e)
  if ok then return v end
  HI.lastError = tostring(v)
  return { title = tostring(e.name or '?'), sub = '', dps = num(e.dps), simDps = num(e.simDps), pct = num(e.pct), facts = {}, spells = {}, notes = { 'This kill could not be worked out.' } }
end
