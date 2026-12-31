-- What ties the parts together inside the game: saved settings, the jobs that run fights a little every frame so the
-- game never freezes, the slash commands, the self-test and the diagnostic dump.
local ADDON, WL = ...
if WL.notWarlock then return end   -- not a Warlock: nothing of the addon loads (Class.lua)

WL.VERSION = '0.23.1'
local copy = WL.copy
local function now() return debugprofilestop and debugprofilestop() or (GetTime() * 1000) end
function WL.print(msg)
  local text = "|cff9482c9Xn's Warlock Sim:|r " .. tostring(msg)
  if DEFAULT_CHAT_FRAME and DEFAULT_CHAT_FRAME.AddMessage then DEFAULT_CHAT_FRAME:AddMessage(text) else print(text) end
end

-- ---------------------------------------------------------------------------------------------------------------------
-- state
-- ---------------------------------------------------------------------------------------------------------------------
-- WL.db        saved between sessions (WarlockSimDB): settings snapshot, options, imported builds, the last character read
-- WL.cfg       the settings the sim runs with (the sim's defaults + what you changed)
-- WL.char      the character read from the game (nil until it is read: opening the window, Sim, /wsim read)
local DEFAULT_OPTIONS = { fights = 300, weights = true, speed = 'auto', speedDefault = 2, template = nil, stone = 'sheet', race = nil, pet = 'auto', sacrifice = 'auto', minimapHint = true,
                          itemClick = 'shift-right', itemClickDefault = 2, itemFights = 150, sheetNumbers = true, sheetItems = true, minimapButton = true, minimapAngle = 200, rollSim = true, stopEarly = true, gearBags = false, helper = false, helperWhere = 'all', whatifOwn = true }
-- The click that sims an item (options.itemClick). 'off' also hides the button under the item link window.
WL.ITEM_CLICKS = {
  { value = 'shift-right', label = 'Shift + right-click' }, { value = 'alt-right', label = 'Alt + right-click' }, { value = 'alt-left', label = 'Alt + left-click' },
  { value = 'ctrl-alt-right', label = 'Ctrl + Alt + right-click' }, { value = 'shift-alt-right', label = 'Shift + Alt + right-click' },
  { value = 'off', label = 'Off' },
}
function WL.itemClickText()
  local v = WL.db and WL.db.options.itemClick
  for i = 1, #WL.ITEM_CLICKS do if WL.ITEM_CLICKS[i].value == v and v ~= 'off' then return WL.ITEM_CLICKS[i].label end end
  return nil
end

function WL.newConfig()
  local cfg = copy(WL.DEFAULT_CONFIG)
  cfg.options.showWithinPct = 0
  return cfg
end

-- What you pick on My DPS (the rotation, the demon, the sacrificed demon, the stone) is kept for each character
-- (chars[you].choice); options holds the one of the character you play. template nil: automatic, the closest build.
local CHOICE = { template = false, pet = 'auto', sacrifice = 'auto', stone = 'sheet' }
local function choiceOf(t)
  local c = {}
  for k, v in pairs(CHOICE) do c[k] = type(t[k]) == 'string' and t[k] or v or nil end
  return c
end
local openChars, openName                                 -- the character whose saved things are in use (WL.charStore)

local function initDB()
  local new = type(WarlockSimDB) ~= 'table' or next(WarlockSimDB) == nil   -- the addon was never loaded before
  WarlockSimDB = type(WarlockSimDB) == 'table' and WarlockSimDB or {}
  local db = WarlockSimDB
  db.options = type(db.options) == 'table' and db.options or {}
  if db.options.itemButton == false and db.options.itemClick == nil then db.options.itemClick = 'off' end   -- the check box of v0.2 / v0.3
  db.options.itemButton = nil
  -- v0.4.0's default click was Alt + right-click; the default is Shift + right-click now. Moved over once; a click picked by hand afterwards stays.
  if db.options.itemClick == 'alt-right' and db.options.itemClickDefault ~= 2 then db.options.itemClick = 'shift-right' end
  db.options.itemClickDefault = 2
  -- The speed's default was "stay smooth"; it is "automatic" now. Moved over once; a speed picked by hand afterwards stays.
  if db.options.speed == 'smooth' and db.options.speedDefault ~= 2 then db.options.speed = 'auto' end
  db.options.speedDefault = 2
  for k, v in pairs(DEFAULT_OPTIONS) do if db.options[k] == nil then db.options[k] = v end end
  db.builds = type(db.builds) == 'table' and db.builds or {}        -- imported build codes: { { code = 'WFB1:...' }, ... }
  db.chars = type(db.chars) == 'table' and db.chars or {}
  if type(db.choiceShared) ~= 'table' then db.choiceShared = choiceOf(db.options) end   -- up to v0.19.27 one choice for all your Warlocks: each takes it over once
  -- The first steps on My DPS (UI.lua): a table while they are to be shown ({ raid = true }: Raid setup was looked at), false once
  -- they are done. Only someone new gets them: saved settings of any version without the table never do.
  if new then db.firstSteps = {} elseif type(db.firstSteps) ~= 'table' then db.firstSteps = false end
  if type(db.errorKept) ~= 'table' or db.errorKept.version ~= WL.VERSION or db.errorKept.clean ~= true then db.errorKept = nil end   -- for the bug report (WL.keepError); without `clean` it may hold names
  openChars, openName = nil, nil
  WL.db = db
  WL.cfg = WL.newConfig()
  if type(db.settings) == 'table' then pcall(WL.applySettings, WL.cfg, copy(db.settings)) end
  -- One choice for every worn on-use item (sim v294: a head, chest, back and main hand too): settings saved before hold only the
  -- trinkets (and the off hand). Moved over once; a website code opened afterwards stays as it is.
  local tu = WL.cfg.options.trinketUse
  if db.options.useSlots ~= 1 and type(tu) == 'table' and tu.trinket1 and tu.trinket1 == tu.trinket2 and (tu.offHand or tu.trinket1) == tu.trinket1 
    and not (tu.head or tu.chest or tu.back or tu.mainHand) and tu.trinket1 ~= 'cds' then
    WL.setTrinketUse(WL.cfg, tu.trinket1)
  end
  db.options.useSlots = 1
  -- Count item summons (sim v257) is off by default. A website code from before it opens with it on (it counted the summons
  -- then), but settings saved here before it had no say in it: they get the default. Saved again, they hold it.
  if type(db.settings) == 'table' and type(db.settings.itemSummons) ~= 'boolean' then WL.cfg.itemSummons = WL.DEFAULT_CONFIG.itemSummons end
  -- The default fight was 120 s (v0.6 to v0.9.6); it is 180 s now. Saved settings always hold the length, so a saved 120 is
  -- moved over once; a length set by hand afterwards stays.
  if WL.cfg.fight.duration == 120 and db.options.fightDefault ~= 180 then WL.cfg.fight.duration = WL.DEFAULT_CONFIG.fight.duration end
  db.options.fightDefault = 180
  -- The boss's level resistance was on by default (sim v118 to v252) and is off since sim v253. The addon has no control for
  -- it, so saved settings hold the old default: moved over once; one set afterwards by a website code stays.
  if db.options.levelResistDefault ~= 2 and WL.cfg.combat.levelResist then WL.cfg.combat.levelResist.on = WL.DEFAULT_CONFIG.combat.levelResist.on end
  db.options.levelResistDefault = 2
  -- Settings saved before the length variation in seconds (sim v237) count as a code made before it (+-%). The addon had
  -- no control for the variation then, so a saved +-10% is the old default: moved over once to the new one (+-5 s).
  -- Another % came from a website code and stays. Saved again, the settings hold the mode and this is not done again.
  local sf = type(db.settings) == 'table' and type(db.settings.fight) == 'table' and db.settings.fight
  if sf and sf.durationVarMode == nil and (sf.durationVarPct == nil or sf.durationVarPct == 10) then
    WL.cfg.fight.durationVarMode, WL.cfg.fight.durationVarSec = WL.DEFAULT_CONFIG.fight.durationVarMode, WL.DEFAULT_CONFIG.fight.durationVarSec
  end
  WL.loadImported()
end
function WL.loadImported()
  WL.imported = {}
  for i = 1, #WL.db.builds do
    local b = type(WL.db.builds[i]) == 'table' and WL.decodeBuild(WL.db.builds[i].code)
    if b then b.key = 'import' .. i; b.imported = true; b.slot = i; WL.imported[#WL.imported + 1] = b end
  end
end
function WL.saveSettings()
  if not WL.db then return end
  WL.db.settings = copy(WL.settingsSnapshot(WL.cfg))
  local e = WL.charStore(true)
  if e then e.choice = choiceOf(WL.db.options) end
end

-- Every build a priority list can be taken from: the sim's ready builds, then the imported ones.
function WL.templates()
  local list = {}
  for i = 1, #WL.BUILDS do list[#list + 1] = WL.BUILDS[i] end
  for i = 1, #(WL.imported or {}) do list[#list + 1] = WL.imported[i] end
  return list
end
function WL.findTemplate(key)
  local list = WL.templates()
  for i = 1, #list do if list[i].key == key then return list[i] end end
  return nil
end
function WL.addImportedBuild(code)
  local b, err = WL.decodeBuild(code)
  if not b then return nil, err end
  local clean = WL.encodeBuild(b)
  for i = 1, #WL.db.builds do if WL.db.builds[i].code == clean then return WL.imported[i], nil, true end end
  WL.db.builds[#WL.db.builds + 1] = { code = clean }
  b.key = 'import' .. #WL.db.builds; b.imported = true; b.slot = #WL.db.builds
  WL.imported[#WL.imported + 1] = b
  return b
end

-- Removes one loaded build (its place in WarlockSimDB.builds). The builds after it move up one place, and so does the
-- rotation picked from one of them (by any of your characters); the removed one, if picked, goes back to automatic.
function WL.removeImportedBuild(slot)
  if not WL.db.builds[slot] then return nil end
  table.remove(WL.db.builds, slot)
  WL.loadImported()
  local function move(c)
    local n = type(c) == 'table' and type(c.template) == 'string' and tonumber(c.template:match('^import(%d+)$'))
    if n == slot then c.template = nil elseif n and n > slot then c.template = 'import' .. (n - 1) end
  end
  move(WL.db.options); move(WL.db.choiceShared)
  for _, e in pairs(WL.db.chars) do if type(e) == 'table' then move(e.choice) end end
  return true
end

-- The website's presets for buffs, boss debuffs and consumables (WL.BUFF_PRESETS, from its page code): tick exactly
-- what the preset lists. Your gear, the fight and the counts of Innervate / Power Infusion stay.
local PRESET_GROUPS = { 'buffs', 'debuffs', 'consumables' }
-- "None" (Xn, 2026-12-18: "i will add a 'none' button for buffs and cons"): nothing ticked at all, the addon's own preset
-- next to the website's (not in WL.BUFF_PRESETS, which is generated).
WL.PRESET_NONE = { key = 'none', name = 'None', buffs = {}, debuffs = {}, consumables = {},
  tip = 'No raid buffs, no boss debuffs, no consumables: only your character as it is. A flask, food or oil that was on you when you were read stays in your numbers; raid buffs and world buffs are taken off.' }
local function presetList()
  local list = { WL.PRESET_NONE }
  for _, p in ipairs(WL.BUFF_PRESETS or {}) do list[#list + 1] = p end
  return list
end
WL.presetList = presetList
function WL.applyPreset(key)
  for _, p in ipairs(presetList()) do
    if p.key == key then
      for _, g in ipairs(PRESET_GROUPS) do
        local on = {}
        for _, k in ipairs(p[g]) do on[k] = true end
        for k, x in pairs(WL.cfg[g]) do x.on = on[k] or false end
      end
      return p
    end
  end
  return nil
end
-- The preset that is ticked right now, or nil (your own choice).
function WL.presetNow()
  for _, p in ipairs(presetList()) do
    local same = true
    for _, g in ipairs(PRESET_GROUPS) do
      local on = {}
      for _, k in ipairs(p[g]) do on[k] = true end
      for k, x in pairs(WL.cfg[g]) do if (x.on and true or false) ~= (on[k] or false) then same = false end end
    end
    if same then return p end
  end
  return nil
end
-- Is ticked right now what the sim starts with (no preset: a new user has not chosen anything yet)?
function WL.startingSetup()
  for _, g in ipairs(PRESET_GROUPS) do
    for k, x in pairs(WL.cfg[g]) do
      local d = WL.DEFAULT_CONFIG[g][k]
      if (x.on and true or false) ~= (d and d.on and true or false) then return false end
    end
  end
  return true
end
-- The Raid setup in a few words, with the fight's length: shown with every result.
function WL.setupWords()
  local p = WL.presetNow()
  local name = p and (p.key == 'none' and 'No buffs' or p.key == 'default' and 'Default buffs' or p.name) or WL.startingSetup() and 'Starting setup' or 'Own setup'
  return string.format('%s, %d s', name, math.floor((WL.cfg.fight.duration or 0) + 0.5))
end

-- ---------------------------------------------------------------------------------------------------------------------
-- the character as the sim plays it
-- ---------------------------------------------------------------------------------------------------------------------
function WL.raceKey() return (WL.char and WL.char.raceKey) or WL.db.options.race or 'human' end

-- What the consumables that were on you when you were read (ch.cons; they are in your numbers) mean for the ones ticked in
-- `base`. Returns on = { key = true }: to switch on (your numbers are without them: ch.state.consumables); not the world
-- buff: it is taken off your numbers as well, but counts only when it is ticked (Xn, 2026-12-22); off = { key = true }: to
-- switch off, as one of its kind is in your numbers; and of those the ticked ones, as lists of keys: the same one was on
-- you; another of its kind was.
function WL.consumablesRead(ch, base)
  local on, off, same, other = {}, {}, {}, {}
  local C = type(base) == 'table' and base.consumables
  if not (type(ch) == 'table' and ch.gear and type(ch.cons) == 'table' and type(C) == 'table') then return on, off, same, other end
  local st = type(ch.state) == 'table' and type(ch.state.consumables) == 'table' and ch.state.consumables or {}
  local mine, groups = {}, {}
  for _, k in ipairs(ch.cons) do
    local c = type(k) == 'string' and C[k]
    if c and c.group and c.group ~= 'stone' then mine[k] = true; groups[c.group] = true end
  end
  for _, k in ipairs(WL.CONSUMABLE_ORDER) do
    local c = C[k]
    if c and mine[k] and st[k] == true then
      if c.cat ~= 'World buff' then on[k] = true end
    elseif c and groups[c.group or ''] then
      off[k] = true
      if c.on then local list = mine[k] and same or other; list[#list + 1] = k end
    end
  end
  return on, off, same, other
end
-- The settings for a sim with your character's numbers: your settings, with the gear found from the character sheet.
-- For another character, settings or options than the ones of now (a kill of the History page) they are handed in.
function WL.characterConfig(ch, base, o)
  ch, o = ch or WL.char, o or WL.db.options
  local cfg = copy(base or WL.cfg)
  if ch and ch.gear then
    cfg.gear = copy(ch.gear)
    if o.stone == 'sheet' then                                         -- the stone is in your numbers already: no stone added
      for _, c in pairs(cfg.consumables or {}) do if c.group == 'stone' then c.on = false end end
    end
    local on, off = WL.consumablesRead(ch, cfg)                        -- a flask etc. that was on you counts once
    for k in pairs(off) do cfg.consumables[k].on = false end
    for k in pairs(on) do cfg.consumables[k].on = true end
  end
  if ch and ch.worn then cfg.gearBuilder = WL.wornGearBuilder(ch.worn) end   -- trinkets / main-hand enchant with an effect
  if ch and (tonumber(ch.level) or 0) > 0 then cfg.combat.casterLevel = ch.level end   -- resistances: your level
  return cfg
end
local function consumableNames(list)
  local out = {}
  for i = 1, #list do local c = WL.DEFAULT_CONFIG.consumables[list[i]]; out[i] = c and (c.group == 'food' and 'food' or c.name) or list[i] end   -- which food it was cannot be seen
  return table.concat(out, ', ')
end
-- Your character as a build: talents and demon from the game, the priority list from the chosen ready build.
-- (ch, o, base: as above; given: the build the list is taken from, when it is already known.)
function WL.characterBuildNow(ch, o, given, base)
  ch, o = ch or WL.char, o or WL.db.options
  if not ch then return nil, { 'Your character is read when you press Sim, out of combat.' } end
  local templates = WL.templates()
  local tpl = given or WL.findTemplate(o.template) or WL.findTemplate(WL.bestTemplate(ch.talents, templates, ch.pet)) or templates[1]
  local pet, sac = ch.pet, ch.sacrifice
  if o.pet ~= 'auto' then pet = o.pet ~= 'none' and o.pet or nil end
  if o.sacrifice ~= 'auto' then sac = o.sacrifice ~= 'none' and o.sacrifice or nil end
  local stone = o.stone == 'sheet' and 'none' or o.stone
  local b, notes = WL.characterBuild({ talents = ch.talents, pet = pet, sacrifice = sac, oil = stone }, tpl)
  b.template = tpl.key
  local rn = WL.characterRanks(b, ch.spellRanks, base or WL.cfg, ch.level)   -- no spell rank above the ones you know
  for i = 1, #rn do notes[#notes + 1] = rn[i] end
  local _, _, same, other = WL.consumablesRead(ch, base or WL.cfg)
  if #same > 0 then notes[#notes + 1] = 'Already on you when you were read, so not added again: ' .. consumableNames(same) .. '.' end
  if #other > 0 then notes[#notes + 1] = 'Not added, because another one of its kind was on you when you were read: ' .. consumableNames(other) .. '.' end
  local w = WL.sacrificeWarning(b, tpl)
  if w then notes[#notes + 1] = w end
  return b, notes, tpl
end
-- Your numbers in the fight (Xn, 2026-12-18: "a total stats bar in my dps that includes the raid setup stuff"): the
-- sim's own totals for your character with the Raid setup ticked now (WL.computeStats, as a fight starts), or nil.
function WL.fightStats(ch)
  ch = ch or WL.char
  if not (ch and ch.gear) then return nil end
  local b = WL.characterBuildNow(ch)
  if not b then return nil end
  local ok, st = pcall(WL.computeStats, b, WL.raceKey(), WL.characterConfig(ch))
  return ok and st or nil
end
-- Its tooltip lines: what is added on top of your gear, base stats and race, by source (raid buffs, boss debuffs do not
-- add stats, consumables, a stone, talents), from the sim's own breakdown.
local FIGHT_WORDS = { int = 'int', spi = 'spi', sta = 'sta', sp = 'sp', shadowSp = 'shadowSp', fireSp = 'fireSp', hitPct = 'hit',
                      critPct = 'crit', hastePct = 'haste', mp5 = 'mp5', pierce = 'pierce', spellPen = 'spellPen' }
function WL.fightStatsTip(st)
  if not (st and st.breakdown) then return nil end
  local race = WL.RACES[st.race]
  local skip = { ['Gear'] = true, ['Base (level 60 Warlock)'] = true, ['Character sheet'] = true, ['Base against a level 63 boss'] = true,
                 ['Stat-weight test'] = true, [race and race.name or '?'] = true }
  local order, by = {}, {}
  for i = 1, #st.breakdown do
    local e = st.breakdown[i]
    local k = FIGHT_WORDS[e.stat]
    if (k or e.stat == 'speedPct') and not skip[e.source] then
      if not by[e.source] then by[e.source] = {}; order[#order + 1] = e.source end
      local d = by[e.source]
      if k then d[k] = (d[k] or 0) + e.value else d.speed = (d.speed or 0) + e.value end
    end
  end
  local lines = {}
  for i = 1, #order do
    local d = by[order[i]]
    local speed = d.speed; d.speed = nil
    for k, v in pairs(d) do   -- whole points (Blessing of Kings' 10% of 417.8 Intellect), percentages to a tenth
      local pct = k == 'hit' or k == 'crit' or k == 'haste'
      d[k] = pct and math.floor(v * 10 + 0.5) / 10 or math.floor(v + 0.5)
    end
    local words = next(d) and WL.describeStats(d, true) or ''
    if words == 'nothing the sim counts' then words = '' end
    if speed then words = (words ~= '' and (words .. ', ') or '') .. string.format('+%g%% cast speed', math.floor(speed * 10 + 0.5) / 10) end
    if words ~= '' then lines[#lines + 1] = order[i] .. ': ' .. words end
  end
  return #lines > 0 and table.concat(lines, '\n') or 'Nothing: no raid buff, consumable or talent adds to these numbers.'
end
-- Demonic Sacrifice talented but nothing sacrificed (the buff was not on you when you were read), or another demon
-- sacrificed than your rotation's build is made for: the words for it, or nil (Xn, 2026-11-19: a Wrack DS character read
-- without its Imp sacrificed ranked below Wrack DS).
function WL.sacrificeWarning(b, tpl)
  local function name(k) local p = WL.DEFAULT_CONFIG.pets[k]; return p and p.name or k end
  if (b.talents.demonicSacrifice or 0) > 0 and not b.sacrifice then
    return 'You have Demonic Sacrifice, but no sacrificed demon was found on you, so you are simmed without its bonus' ..
      (tpl and tpl.sacrifice and (' (' .. (tpl.short or tpl.key) .. ' sacrifices the ' .. name(tpl.sacrifice) .. ')') or '') ..
      '. Sacrifice a demon and press Sim, or pick one under More choices.'
  end
  if b.sacrifice and tpl and tpl.sacrifice and b.sacrifice ~= tpl.sacrifice then
    return 'You sacrificed the ' .. name(b.sacrifice) .. '; ' .. (tpl.short or tpl.key) .. ' is made for the ' .. name(tpl.sacrifice) .. ' sacrificed, so the ready build can rank above you.'
  end
  return nil
end
-- What is kept per character between sessions (WarlockSimDB.chars["Name"]): the character as last read, the numbers on
-- the character sheet, the item sims, the boss kills and the choices on My DPS, so all are there after a /reload or a login.
-- By the name alone: there is one realm, and what Forever gives as its name is the server you are on just now (another one
-- at the next login, often nothing yet at login). nil while the game does not know your name yet.
function WL.charKey()
  local ok, name = pcall(UnitName, 'player')
  if not ok or type(name) ~= 'string' or (issecretvalue and issecretvalue(name)) or name == '' or name == _G['UNKNOWNOBJECT'] then return nil end
  return name
end
local MAX_KEPT = 10                                        -- boss kills and item sims (as History.lua and ItemUI.lua keep them)
local function goodNumber(v) return type(v) == 'number' and v == v and v or nil end
-- Up to v0.19.27 the key was "Name-Realm", so a character could have several entries. They become one: the kills by their
-- time and the item sims without doubles, everything else from the entry whose character was read last. The entries as
-- they were stay in WarlockSimDB.charsOld (a later version can drop it).
local function joinCharacter(db, name)
  local list, old = {}, false
  for key, e in pairs(db.chars) do
    if type(key) == 'string' and key:match('^[^%-]*') == name then   -- a name has no "-"
      list[#list + 1] = { key = key, e = e, at = type(e) == 'table' and type(e.char) == 'table' and goodNumber(e.char.readAt) or 0 }
      old = old or key ~= name
    end
  end
  if not old then return end
  table.sort(list, function(a, b) if a.at ~= b.at then return a.at > b.at end; return a.key < b.key end)
  local new, kills, killAt, items, itemSeen = {}, {}, {}, {}, {}
  local late = {}                                          -- kills beyond the 10 that wait for their sim (History.lua, unsimmed)
  local progress                                           -- the records of all kills (History.lua); nil: none yet, it fills them itself
  for i = 1, #list do
    local e = type(list[i].e) == 'table' and copy(list[i].e) or {}
    for _, h in pairs(type(e.history) == 'table' and e.history or {}) do
      if type(h) == 'table' and h.v == 1 and type(h.name) == 'string' and goodNumber(h.at) and goodNumber(h.seconds) then
        local id = h.at .. h.name
        local n = killAt[id]
        if not n then n = #kills + 1; killAt[id] = n; kills[n] = h
        elseif h.sim and not kills[n].sim then kills[n] = h end   -- the same kill: the one that is simmed already
      end
    end
    for _, h in pairs(type(e.unsimmed) == 'table' and e.unsimmed or {}) do late[#late + 1] = h end
    if type(e.progress) == 'table' then
      progress = progress or {}
      for _, r in pairs(e.progress) do progress[#progress + 1] = r end
    end
    for _, x in ipairs(type(e.items) == 'table' and e.items or {}) do
      if type(x) == 'table' and type(x.link) == 'string' then
        local id = x.link .. (x.worn and '|worn' or '')
        if not itemSeen[id] and #items < MAX_KEPT then itemSeen[id] = true; items[#items + 1] = x end
      end
    end
    for k, v in pairs(e) do if new[k] == nil or (type(v) == 'table' and type(new[k]) ~= 'table') then new[k] = v end end
  end
  table.sort(kills, function(a, b) if a.at ~= b.at then return a.at > b.at end; return a.name < b.name end)
  if progress and WL.history then                          -- also of the kills that are over the 10
    for i = 1, #kills do progress[#progress + 1] = WL.history.recordOf(kills[i]) end
    progress = WL.history.tidyRecords(progress)
  end
  new.progress = progress
  for i = #late, 1, -1 do                                  -- among the kills as well: that one counts
    local h = late[i]
    if type(h) ~= 'table' or not goodNumber(h.at) or type(h.name) ~= 'string' or killAt[h.at .. h.name] then table.remove(late, i) end
  end
  for i = #kills, MAX_KEPT + 1, -1 do late[#late + 1] = copy(kills[i]); kills[i] = nil end
  new.unsimmed = WL.history and WL.history.tidyUnsimmed(late, kills, progress or {}) or nil
  new.history, new.items = kills, items
  -- all is ready: only now are the saved entries changed
  db.charsOld = type(db.charsOld) == 'table' and db.charsOld or {}
  for i = 1, #list do
    local key, n = list[i].key, 1
    while db.charsOld[key] ~= nil do n = n + 1; key = list[i].key .. ' (' .. n .. ')' end
    db.charsOld[key] = list[i].e
    db.chars[list[i].key] = nil
  end
  db.chars[name] = new
end
-- The choice of a character that was used before each had its own: the one for all, but without its rotation when that is
-- the closest build anyway (automatic does the same), or another Warlock's (yours has other talents).
local function sharedChoice(db, name, e)
  local c = choiceOf(db.choiceShared)
  local ch, tpl = type(e.char) == 'table' and e.char, WL.findTemplate(c.template)
  if not (tpl and ch and type(ch.talents) == 'table') then return c end
  local others = false
  for key in pairs(db.chars) do if tostring(key):match('^[^%-]*') ~= name then others = true end end
  if WL.bestTemplate(ch.talents, WL.templates(), ch.pet) == c.template or (others and not WL.helper.match(ch.talents, tpl)) then c.template = nil end
  return c
end
-- Once after each start, as soon as the game knows your name: before anything of your character is used.
local function openCharacter(db, name)
  openChars, openName = db.chars, name
  local ok, err = pcall(joinCharacter, db, name)
  if not ok then WL.lastError = 'saved characters: ' .. tostring(err) end
  local e, c = db.chars[name], nil
  if type(e) == 'table' then
    if type(e.choice) == 'table' then c = e.choice
    else ok, c = pcall(sharedChoice, db, name, e); if not ok then c = db.choiceShared end end
  end
  c = choiceOf(c or {})
  for k in pairs(CHOICE) do db.options[k] = c[k] end
end
function WL.charStore(create)
  local key = WL.db and WL.charKey()
  if not key then return nil end
  if openChars ~= WL.db.chars or openName ~= key then openCharacter(WL.db, key) end
  local e = WL.db.chars[key]
  if type(e) ~= 'table' then
    if not create then return nil end
    e = {}; WL.db.chars[key] = e
  end
  return e
end
local function saveCharacter(ch)
  local e = WL.charStore(true)
  if not e then return end
  local keep = {}
  for k, v in pairs(ch) do if k ~= 'raw' and k ~= 'restored' then keep[k] = v end end   -- `raw` (what the game returned) only goes into /wsim dump
  keep.simCommit, keep.version = WL.SIM_COMMIT, WL.VERSION              -- the rules it was read under (a new version can read it differently: world buffs)
  e.char, e.outdated = copy(keep), nil
end
-- The consumables of a saved character, made safe: keys the sim has, and as "the sim adds it" only what was on you. One saved
-- before they were kept: worked out from the names of the buffs that were on you (all of them stay in the numbers).
local function restoreConsumables(ch)
  local had, C = type(ch.cons) == 'table' and ch.cons or nil, WL.DEFAULT_CONFIG.consumables
  local st = had and type(ch.state.consumables) == 'table' and ch.state.consumables or nil
  if not had then
    local auras = {}
    for _, name in ipairs(type(ch.otherAuras) == 'table' and ch.otherAuras or {}) do auras[#auras + 1] = { name = name } end
    had = WL.consumablesOnYou(auras, ch.weaponEffect and true or false)
  end
  ch.cons, ch.state.consumables = {}, st and {} or nil
  for _, k in ipairs(had) do
    if type(k) == 'string' and C[k] then
      ch.cons[#ch.cons + 1] = k
      if st and st[k] == true then ch.state.consumables[k] = true end
    end
  end
end
-- The character as last read, put back after a /reload or a login. Its gear numbers are worked out again from the saved
-- sheet numbers (so a newer version of the addon uses its own rules); anything that does not fit any more is dropped.
-- A character read under other game rules (a Forever patch the sim follows since) is dropped too: the sheet itself may
-- have changed with that patch, so it is read again - by itself, a few seconds after the login (e.outdated: readAfterUpdate).
local function restoreCharacter()
  local e = WL.charStore(false)
  if not (e and type(e.char) == 'table' and e.char.class == 'WARLOCK' and type(e.char.sheet) == 'table' and type(e.char.state) == 'table') then return end
  if e.char.simCommit ~= WL.SIM_COMMIT or e.char.version ~= WL.VERSION then e.char, e.outdated = nil, true; return end
  local ch = copy(e.char)
  ch.raw, ch.notes, ch.restored = {}, type(ch.notes) == 'table' and ch.notes or {}, true
  local ok = pcall(function()
    restoreConsumables(ch)
    ch.gear = WL.gearFromSheet(ch.sheet, ch.state, ch.worn)
    WL.char = ch
    local b = WL.characterBuildNow()
    if not b then error('no build') end
  end)
  if not ok then WL.char = nil; e.char = nil end
end
-- A reading nobody asked for (the helper's, the one after an update) must not make a good character worse. With the same
-- talents: nothing out and nothing sacrificed is a demon that is away for a moment (you ride, you fly, you died), so the
-- demon and the sacrifice stay those of before; with Demonic Pact also the demon beside the one you just sacrificed.
local function keepDemon(ch, old)
  if not old or ch.pet then return end
  for k, v in pairs(ch.talents) do if (old.talents[k] or 0) ~= v then return end end
  for k, v in pairs(old.talents) do if (ch.talents[k] or 0) ~= v then return end end
  if not ch.sacrifice then ch.pet, ch.sacrifice, ch.sacrificeAura = old.pet, old.sacrifice, old.sacrificeAura
  elseif (ch.talents.demonicPact or 0) > 0 and old.pet ~= ch.sacrifice then ch.pet = old.pet end
end
local function deadNow()
  local ok, v = pcall(UnitIsDeadOrGhost or function() end, 'player')
  return ok and not (issecretvalue and issecretvalue(v)) and v == true
end
-- How many seconds such a reading had better wait (0: read now): while a buff on you ends within a minute (a trinket,
-- Berserking, Power Infusion) its spell power would count as your gear's. When the game hides the buffs: until 30 s after
-- the fight. out: seconds out of combat; waited: seconds it has waited out of combat - after two minutes it is read anyway.
local SHORT_BUFF, HIDDEN_WAIT, PATIENCE = 60, 30, 120
function WL.waitToRead(out, waited)
  if waited >= PATIENCE then return 0 end
  local left = WL.shortBuffs(SHORT_BUFF)
  if not left then return math.max(0, HIDDEN_WAIT - out) end
  return math.min(left, PATIENCE - waited)
end
-- Only which demon is out or sacrificed, taken over into the character as it was read (its numbers were worked out with the
-- demon of then: ch.state). Returns true when it is another one.
function WL.readDemon()
  local old = WL.char
  if not old or deadNow() then return false end
  local now = WL.readCharacter()
  if not now then return false end
  keepDemon(now, old)
  if now.pet == old.pet and now.sacrifice == old.sacrifice then return false end
  local ch = {}
  for k, v in pairs(old) do ch[k] = v end
  ch.pet, ch.sacrifice, ch.sacrificeAura = now.pet, now.sacrifice, now.sacrificeAura
  WL.char = ch
  saveCharacter(ch)
  return true
end
-- byItself: nobody asked for it (above); never while you are dead, as your buffs and the sacrifice are gone then.
function WL.doReadCharacter(byItself)
  if byItself and deadNow() then return nil, 'dead' end
  local ch, err = WL.readCharacter()
  if not ch then return nil, err end
  if byItself then keepDemon(ch, WL.char) end
  ch.gear = WL.gearFromSheet(ch.sheet, ch.state, ch.worn)
  local ok, info = pcall(WL.wornInfo, WL.char and WL.char.wornInfo)      -- only kept, never simmed with: an error here must not stop the reading
  ch.wornInfo = ok and info or nil
  WL.char = ch
  saveCharacter(ch)
  return ch
end
-- After an update the character of before is not used any more (restoreCharacter): you are read once by itself, silently,
-- 5 s after the login - alive, out of combat, no sim running; else a few more tries, each a little later. With a short buff
-- on you the numbers are better than none, but are read once more without it (ch.short). Never when none was saved before.
local LOOKS, AGAIN = { 5, 5, 10, 20, 40, 60 }, 10
local function readAfterUpdate()
  local e = WL.charStore(false)
  if not (C_Timer and C_Timer.After) or not (e and e.outdated and not WL.char or WL.char and WL.char.short) then return end
  local n, again, from = 1, 0, GetTime()
  local look
  local function later(sec) C_Timer.After(sec, look) end
  function look()
    if WL.char and not WL.char.short then return end         -- read meanwhile
    local wait = 15
    local fighting = InCombatLockdown and InCombatLockdown()
    if fighting then from = GetTime() end
    if not (fighting or deadNow() or WL.jobRunning()) then
      local out = GetTime() - from
      wait = WL.waitToRead(out, out)
      if wait <= 0 or not WL.char then
        local ch = WL.doReadCharacter(true)
        if ch and wait <= 0 then return end
        if ch then ch.short = true; saveCharacter(ch) end
      end
    end
    if WL.char then again = again + 1; if again <= AGAIN then later(math.max(5, wait + 1)) end
    else n = n + 1; if LOOKS[n] then later(LOOKS[n]) end end
  end
  later(LOOKS[1])
end

-- ---------------------------------------------------------------------------------------------------------------------
-- jobs: fights are played inside a coroutine that hands the game back every few milliseconds
-- ---------------------------------------------------------------------------------------------------------------------
-- milliseconds of simulating per frame; background: the numbers on the character sheet (half the gentle speed)
local BUDGET = { smooth = 8, fast = 30, fastest = 100, background = 4 }
-- 'auto' follows the game's own share of a frame (the time from one frame to the next, less what the sim took of it;
-- the average of the last PACE_FRAMES frames, so it does not swing from frame to frame):
--   out of combat (you are waiting for the result) the sim takes what is left of a frame of 33 ms, 4 to 30 ms: the game
--   stays at about 30 frames a second or more;
--   in combat a quarter of the game's own share, 2 to 8 ms: next to nothing while you fight.
-- Only the timing changes: the fights and their results are the same at every speed.
local PACE_FRAMES, PACE_MAX = 4, 200                        -- a loading screen or a long hitch counts as a 200 ms frame
local pace = { game = {}, at = 0, lastSim = 0, budget = nil }
local function clamp(v, lo, hi) if v < lo then return lo elseif v > hi then return hi end; return v end
function WL.autoBudget(gameMs, combat)
  if combat then return clamp(0.25 * gameMs, 2, 8) end
  return clamp(33 - gameMs, 4, 30)
end
local function noteFrame(elapsed)                          -- elapsed: seconds since the last frame (the driver's OnUpdate)
  local ms = clamp((tonumber(elapsed) or 0) * 1000 - pace.lastSim, 0, PACE_MAX)
  pace.at = pace.at % PACE_FRAMES + 1
  pace.game[pace.at] = ms
end
local function gameMs()
  local s, n = 0, 0
  for i = 1, PACE_FRAMES do local v = pace.game[i]; if v then s, n = s + v, n + 1 end end
  return n > 0 and s / n or 0
end
local function budget()
  local s = WL.db.options.speed
  if s == 'auto' or not BUDGET[s] then return WL.autoBudget(gameMs(), InCombatLockdown ~= nil and InCombatLockdown() and true or false) end
  return BUDGET[s]
end
-- for the checks: the budget of the last frame fed and the game's own share it was worked out from
function WL.jobPace() return pace.budget, gameMs() end
local job, deadline, feeding, armed                       -- armed: a wake-up call is on its way (C_Timer.After)
local driver = CreateFrame('Frame')
driver:Hide()

-- the sim's fight loop asks once a fight; it only pauses inside the job's own turn (a sim played outside a job runs through)
WL.onTick = function()
  if feeding and now() > deadline then coroutine.yield() end
end
-- A job is either one you started (a sim from the window, an item sim, the History page's kills) or background work (the
-- numbers on the character sheet). Background work never shows in the window, always runs at its own slow speed
-- (BUDGET.background), gives way at once when you start something yourself, and rests while WL.backgroundWait() says so
-- (the character sheet closed, or you are fighting: SheetUI.lua).
-- A job may also carry a wait of its own (startJob's `wait`, the History page: in combat or the page not shown). While a
-- job waits it is not fed and keeps its place, and the driver is hidden: no work at all each frame. It is woken by
--   WL.wakeJobs()            - shows the driver if there is a job (it looks once and goes back to sleep if it still waits);
--                              call it when what a wait depends on changes (a page or the character sheet is shown);
--   PLAYER_REGEN_ENABLED     - the end of a fight;
--   a timer once a second    - while a job waits, so nothing can stay asleep (C_Timer.After, 1 s, armed again at
--                              each look while it still waits; one that comes when nothing waits any more does nothing).
-- A job that waits counts neither as running (WL.jobRunning) nor in anyone's way: anything started by hand takes its
-- place (it is dropped; WL.onJobDropped says so). A job without a wait never waits.
-- `low` (the items in your bags, a loot roll: ItemUI.lua): a job that is in nobody's way. WL.jobRunning does not count it,
-- so every sim button works, and what you start takes its place at once; who made it starts the rest again later. What
-- starts by itself asks WL.jobGivesWay too, so that it does not push one out. A number: at most so many ms of a frame.
local function waits(j)
  local w = j.wait or (j.background and WL.backgroundWait)
  if not w then return false end
  local ok, v = pcall(w)
  return ok and v and true or false                         -- a wait that fails does not keep the job asleep
end
local function ring() armed = false; WL.wakeJobs() end
local function sleep()
  pace.lastSim = 0
  if not (C_Timer and C_Timer.After) then return end       -- no timer: the driver stays shown and looks every frame
  driver:Hide()
  if not armed then armed = true; C_Timer.After(1, ring) end
end
local function finish() job = nil; driver:Hide() end
function WL.wakeJobs()
  if job then driver:Show() end
end
driver:RegisterEvent('PLAYER_REGEN_ENABLED')
driver:SetScript('OnEvent', function() WL.wakeJobs() end)
function WL.jobRunning() return job ~= nil and not job.background and not job.low and not waits(job) end
function WL.jobGivesWay() return job ~= nil and job.low and job.label or nil end   -- the label of a `low` job, also while it waits
function WL.jobIsKills() return job ~= nil and not job.background and not job.low and job.wait ~= nil end   -- your kills (History): anything but background work takes its place, they go on later
function WL.jobPaused() return job ~= nil and not job.background and waits(job) end
function WL.backgroundRunning() return job ~= nil and job.background == true end
-- done, total, label, seconds since it started, and whether it waits now
function WL.jobProgress()
  if not job or job.background then return nil end
  return job.done, job.total, job.label, (now() - job.started) / 1000, waits(job)
end
function WL.cancelJob()
  if not job or job.background then return end
  finish()
  if WL.onJobEnd then WL.onJobEnd(nil, 'Stopped.') end
end
function WL.cancelBackground()
  if not job or not job.background then return end
  finish()
end
driver:SetScript('OnUpdate', function(_, elapsed)
  local j = job
  if not j then finish(); return end
  if waits(j) then sleep(); return end
  noteFrame(elapsed)
  local t0 = now()
  pace.budget = j.background and BUDGET.background or budget()
  if type(j.low) == 'number' and pace.budget > j.low then pace.budget = j.low end
  deadline = t0 + pace.budget
  feeding = true
  local ok, err = coroutine.resume(j.co)
  feeding = false
  local spent = now() - t0
  pace.lastSim = spent
  j.cpu = j.cpu + spent
  if job ~= j then return end                               -- stopped from inside
  if not ok then
    finish()
    WL.lastError = tostring(err)
    if j.background then
      if WL.onBackgroundEnd then WL.onBackgroundEnd(false, tostring(err)) end
    elseif WL.onJobEnd then WL.onJobEnd(nil, 'The sim stopped with an error: ' .. tostring(err)) end
  elseif coroutine.status(j.co) == 'dead' then
    finish()
    if j.background then
      if WL.onBackgroundEnd then WL.onBackgroundEnd(true) end
      return
    end
    j.result.cpuSeconds = j.cpu / 1000
    j.result.seconds = (now() - j.started) / 1000
    j.result.fights = j.done
    WL.db.lastTiming = { fights = j.done, cpuSeconds = j.result.cpuSeconds, seconds = j.result.seconds, msPerFight = j.done > 0 and j.cpu / j.done or 0, speed = WL.db.options.speed }
    if WL.onJobEnd then WL.onJobEnd(j.result) end
  end
end)
-- fn(job) runs in the coroutine; it adds to job.done as fights finish and fills job.result.
-- background = true: see above. wait: a function, true while the job is to wait (see above). Returns false when another
-- job is in the way. Gives way: background work and a job with a wait, to a job you start (not background); any job that
-- waits right now, to any other. What was done of a job that gives way stays done (the History page keeps each kill as
-- it is simmed, the character sheet each number); only the part it was on is played again later.
local function startJob(label, total, fn, background, wait, low)
  if job then
    local old = job
    local gives = (not background and (old.background or old.wait ~= nil or old.low)) or (not old.background and waits(old))
    if not gives then return false end
    job = nil
    if not old.background and WL.onJobDropped then WL.onJobDropped(old.label) end
  end
  local j = { label = label, total = total, done = 0, started = now(), cpu = 0, result = {}, background = background and true or false,
              wait = type(wait) == 'function' and wait or nil, low = low }
  j.co = coroutine.create(function() fn(j) end)
  job = j
  driver:Show()
  return true
end

WL.startJob = startJob

local function fights() return math.max(10, math.min(20000, math.floor(tonumber(WL.db.options.fights) or 300))) end

-- Stopping once the result is exact enough (options.stopEarly, on by default; the number of fights set is then the most
-- that are played, never fewer than MIN_FIGHTS). Two rules, each a function(fight number, that fight's DPS) -> stop?
--   one run on its own: stop when the +- of the DPS is at most 0.5% of it;
--   one side of a comparison (it plays the same fights as `baseList`): stop when the +- of the difference, taken fight
--   by fight, is at most `abs` DPS or `rel` of the difference - and at the end of the base run's fights at the latest.
local MIN_FIGHTS = 40
function WL.stopEarly() return WL.db ~= nil and WL.db.options.stopEarly ~= false end
local function margin(s, s2, i)
  local mean = s / i
  return mean, 1.96 * math.sqrt(math.max(0, (s2 - i * mean * mean) / (i - 1)) / i)
end
function WL.singleStop()
  if not WL.stopEarly() then return nil end
  local s, s2 = 0, 0
  return function(i, dps)
    s, s2 = s + dps, s2 + dps * dps
    if i < MIN_FIGHTS then return false end
    local mean, err = margin(s, s2, i)
    return err <= 0.005 * mean
  end
end
function WL.pairedStop(baseList, rel, abs)
  if not WL.stopEarly() then return nil end
  local s, s2 = 0, 0
  return function(i, dps)
    local d = dps - (baseList[i] or dps)
    s, s2 = s + d, s2 + d * d
    if i >= #baseList then return true end
    if i < MIN_FIGHTS then return false end
    local mean, err = margin(s, s2, i)
    return err <= math.max(abs or 0.5, (rel or 0.1) * math.abs(mean))
  end
end
-- Both sides of a comparison played fight by fight, side by side (fight i with the same seed and length on both), so
-- they stop together once the difference is exact enough. For "What if", which also shows the change per spell.
-- Returns two results with what the window shows: dps, dpsList, bySpell[k].dmg (an average fight), avgDuration, iterations.
function WL.pairedRun(build, race, cfgA, cfgB, n, onFight)
  local stA, stB = WL.computeStats(build, race, cfgA), WL.computeStats(build, race, cfgB)
  local tA, tB = WL.buildSpellTable(build, stA, cfgA), WL.buildSpellTable(build, stB, cfgB)
  local A, B = { dpsList = {}, bySpell = {}, dur = 0 }, { dpsList = {}, bySpell = {}, dur = 0 }
  local early, s, s2, played = WL.stopEarly(), 0, 0, 0
  local preA, preB = {}, {}                                -- what all fights of a side share (runSetup in Sim.lua)
  for i = 0, n - 1 do
    local seed, dur = WL.fightParams(cfgA, i)
    local a = WL.simulateOnce(build, race, cfgA, { stats = stA, table = tA, seed = seed, duration = dur, pre = preA })
    local b = WL.simulateOnce(build, race, cfgB, { stats = stB, table = tB, seed = seed, duration = dur, pre = preB })
    for _, pair in ipairs({ { A, a }, { B, b } }) do
      local side, r = pair[1], pair[2]
      side.dpsList[i + 1] = r.dps; side.dur = side.dur + r.duration
      for k, row in pairs(r.bySpell) do side.bySpell[k] = side.bySpell[k] or { dmg = 0 }; side.bySpell[k].dmg = side.bySpell[k].dmg + row.dmg end
    end
    played = i + 1
    if onFight then onFight(); onFight() end
    if WL.onTick then WL.onTick() end                      -- as in WL.simulate: short fights too are spread over the frames
    local d = b.dps - a.dps
    s, s2 = s + d, s2 + d * d
    if early and played >= MIN_FIGHTS and played < n then          -- the same rule as WL.pairedStop
      local mean, err = margin(s, s2, played)
      if err <= math.max(0.5, 0.1 * math.abs(mean)) then break end
    end
  end
  for _, side in ipairs({ A, B }) do
    local s = 0
    for f = 1, played do s = s + side.dpsList[f] end
    side.dps, side.avgDuration, side.iterations = s / played, side.dur / played, played
    for _, row in pairs(side.bySpell) do row.dmg = row.dmg / played end
  end
  return A, B
end
-- The difference of a comparison, fight by fight over the fights both sides played: mean, its +-, number of fights.
function WL.pairedDiff(baseList, list)
  local n = math.min(#baseList, #list)
  local s, s2 = 0, 0
  for f = 1, n do local d = list[f] - baseList[f]; s = s + d; s2 = s2 + d * d end
  if n < 2 then return n == 1 and s or 0, 0, n end
  local mean, err = margin(s, s2, n)
  return mean, err, n
end

-- What a result was made with, apart from how many fights: the build, the race, the settings with your gear numbers and
-- worn effects. result.with; the numbers of a page are those of now as long as it stays the same (WL.resultIsNow).
local function madeWith(build, race, cfg) return race .. '|' .. WL.buildKey(build) .. WL.jsonEncode(WL.settingsSnapshot(cfg)) .. WL.fxKey(cfg) end
-- The same for the list "What is each buff worth to me?" (WL.simWorth), which hangs on more: how many fights, stop early, the
-- weapon stone of My DPS (is a stone compared at all), how many Druids / Priests also while the buff is not ticked. A
-- profession counts only while something ticked needs it (ticking an explosive switches it on, unticking leaves it on).
local WORTH_FIGHTS = 500                                   -- the most fights for one entry (the number of fights in Options, if that is less)
local function worthFights() return math.min(fights(), WORTH_FIGHTS) end
local function worthWith(build, race, cfg)
  local c, needs = {}, {}
  for k, v in pairs(cfg) do c[k] = v end
  for _, x in pairs(cfg.consumables) do if x.on and x.requires and cfg.professions and cfg.professions[x.requires] then needs[x.requires] = true end end
  c.professions = needs
  local key = madeWith(build, race, c) .. '|' .. worthFights() .. '|' .. tostring(WL.stopEarly()) .. '|' .. tostring(WL.db.options.stone)
  for _, k in ipairs(WL.BUFF_ORDER) do local b = cfg.buffs[k]; if b and b.count then key = key .. '|' .. b.count end end
  return key
end
local function rankWith(list, race, cfg)
  local key = race .. '|' .. WL.jsonEncode(WL.settingsSnapshot(cfg)) .. WL.fxKey(cfg)
  for i = 1, #list do key = key .. '|' .. WL.buildKey(list[i]) end
  return key
end
-- The items you wear right now (their ids; the game tells them without reading your character): '' without a character.
local function wearing()
  if not WL.char then return '' end
  local ids = {}
  for inv = 1, 18 do
    local ok, id = pcall(GetInventoryItemID, 'player', inv)
    ids[inv] = ok and not (issecretvalue and issecretvalue(id)) and type(id) == 'number' and id or 0
  end
  return table.concat(ids, ',')
end
local function rankList()
  local list = {}
  local mine = WL.char and WL.characterBuildNow()
  if mine and #WL.validateBuild(mine, true) == 0 then list[#list + 1] = mine end
  local tpls = WL.templates()
  for i = 1, #tpls do list[#list + 1] = tpls[i] end
  return list
end
-- Would the same sim give this result now? false: settings, gear, talents or choices are others than they were - or the
-- numbers read, which a buff that came or went can move a little (the game rounds them).
function WL.resultIsNow(r)
  r = r.back or r                                          -- a build picked from a ranking: the ranking's
  if not r.with then return true end
  if r.wearing ~= wearing() then return false end
  if r.kind == 'rank' then return r.with == rankWith(rankList(), WL.raceKey(), WL.characterConfig()) end
  local build = WL.characterBuildNow()
  return build ~= nil and r.with == (r.kind == 'worth' and worthWith or madeWith)(build, WL.raceKey(), WL.characterConfig())
end
-- One build with stat weights (optional): result = { kind = 'single', res, weights, notes, build }.
-- Results of the last sims, by everything that decides them: asking for the same thing again costs nothing.
local remembered, REMEMBER = {}, 6
local function recall(key)
  for i = 1, #remembered do if remembered[i].key == key then return remembered[i].result end end
  return nil
end
local function remember(key, result)
  table.insert(remembered, 1, { key = key, result = result })
  remembered[REMEMBER + 1] = nil
end
local function answerFromMemory(result, notes)
  if WL.jobRunning() then return false end                 -- a sim of yours is running; background work and a job that waits do not matter here
  local r = {}
  for k, v in pairs(result) do r[k] = v end
  r.remembered, r.setup, r.wearing = true, WL.setupWords(), wearing()
  if notes then r.notes = notes end                        -- the sentences of now: the numbers do not decide all of them
  if WL.onJobEnd then WL.onJobEnd(r) end
  return true
end
function WL.simBuild(build, raceKey, cfg, label, notes)
  local n, weights = fights(), WL.db.options.weights
  local keys = WL.weightKeysFor(WL.STAT_WEIGHT_KEYS, raceKey)   -- sim v281: Stamina too for Undead (Touch of the Grave)
  local with, setup, worn = madeWith(build, raceKey, cfg), WL.setupWords(), wearing()
  local key = 'single|' .. n .. '|' .. tostring(WL.stopEarly()) .. '|' .. tostring(weights) .. '|' .. with
  local known = recall(key)
  if known then return answerFromMemory(known, notes) end
  return startJob(label, n * (weights and (1 + #keys) or 1), function(j)
    local function onFight() j.done = j.done + 1 end
    local res = WL.simulate(build, raceKey, cfg, { iterations = n, onFight = onFight, stop = WL.singleStop(), pay = true })
    j.result.with, j.result.setup, j.result.wearing = with, setup, worn
    j.result.kind, j.result.res, j.result.build, j.result.notes, j.result.race = 'single', res, build, notes, raceKey
    if weights then
      -- the DPS and the spells are on screen now; the stat weights follow
      j.result.weightsPending = true
      if WL.onJobPartial then WL.onJobPartial(j.result) end
      j.total = j.done + #res.dpsList * #keys             -- the weights play at most as many fights as the run above did
      local by = {}
      for i = 1, #keys do
        j.label = label .. ' - stat weights'
        -- the same fights with a little more of one stat; the difference is taken fight by fight, so each weight can stop
        -- on its own once exact enough (2% of the difference - the steps are big, +100 spell power, +2% hit... - or 0.25 DPS;
        -- close to the hit cap the step of hit is smaller (WL.weightStep), and the 0.25 DPS with it: as exact per 1%)
        local step = WL.weightStep(build, raceKey, cfg, keys[i])
        local c = copy(cfg)
        c.extra = c.extra or {}
        c.extra[keys[i]] = (c.extra[keys[i]] or 0) + step
        local r = WL.simulate(build, raceKey, c, { iterations = #res.dpsList, onFight = onFight, stop = WL.pairedStop(res.dpsList, 0.02, 0.25 * math.abs(step / cfg.weightDeltas[keys[i]])) })
        by[keys[i]] = res.dps + WL.pairedDiff(res.dpsList, r.dpsList)
      end
      j.result.weights = WL.combineWeights(cfg, res.dps, by, build, raceKey)
      j.result.weightsPending = nil
    end
    remember(key, j.result)
  end)
end
function WL.simCharacter()
  local build, notes = WL.characterBuildNow()
  if not build then return false, notes[1] end
  local errs = WL.validateBuild(build, true)
  if #errs > 0 then return false, errs[1] end
  return WL.simBuild(build, WL.raceKey(), WL.characterConfig(), 'My character', notes)
end
-- "What if": your character as it is against your character with some stats more or less (delta: the stats of
-- Items.lua, e.g. { sp = 10, hit = 1 }; hit / crit / haste in percent). Both sides play the same fights, so the
-- difference is measured, not two separate guesses. result = { kind = 'whatif', base, res, diff, err, delta, build, race }.
function WL.simWhatIf(delta)
  local build, notes = WL.characterBuildNow()
  if not build then return false, notes[1] end
  local errs = WL.validateBuild(build, true)
  if #errs > 0 then return false, errs[1] end
  local any, parts = false, {}
  for i = 1, #WL.ITEM_STAT_ORDER do
    local v = tonumber(delta[WL.ITEM_STAT_ORDER[i]]) or 0
    if v ~= 0 then any = true end
    parts[#parts + 1] = tostring(v)
  end
  if not any then return false, 'Enter a change first (or press one of the + buttons).' end
  local cfg, race, n = WL.characterConfig(), WL.raceKey(), fights()
  local gear, d = WL.gearWithSwap(cfg.gear, delta, {}, cfg)
  local changed = copy(cfg)
  changed.gear = gear
  local with, setup, worn = madeWith(build, race, cfg), WL.setupWords(), wearing()
  local key = 'whatif|' .. n .. '|' .. tostring(WL.stopEarly()) .. '|' .. table.concat(parts, ',') .. '|' .. with
  local known = recall(key)
  if known then return answerFromMemory(known, notes) end
  return startJob('What if', 2 * n, function(j)
    local function onFight() j.done = j.done + 1 end
    local base, res = WL.pairedRun(build, race, cfg, changed, n, onFight)
    local r = j.result
    r.kind, r.base, r.res, r.build, r.race, r.delta, r.notes = 'whatif', base, res, build, race, d, notes
    r.diff, r.err = WL.pairedDiff(base.dpsList, res.dpsList)
    r.with, r.setup, r.wearing = with, setup, worn
    remember(key, r)
  end)
end
-- Every ready build (and your character, if read) with your numbers: result = { kind = 'rank', rows = { { build, res }, ... } }.
function WL.simRanking()
  -- your gear as it is right now (not possible in combat, and not for another class: then what was read last, or the settings' numbers)
  if not (InCombatLockdown and InCombatLockdown()) then WL.doReadCharacter() end
  local n, race, cfg = fights(), WL.raceKey(), WL.characterConfig()
  local list = rankList()
  local with, setup, worn = rankWith(list, race, cfg), WL.setupWords(), wearing()
  local key = 'rank|' .. n .. '|' .. tostring(WL.stopEarly()) .. '|' .. with
  local known = recall(key)
  if known then return answerFromMemory(known) end
  return startJob(#list .. ' builds', n * #list, function(j)
    local rows = {}
    j.result.kind, j.result.rows, j.result.race = 'rank', rows, race
    j.result.with, j.result.setup, j.result.wearing = with, setup, worn
    for i = 1, #list do
      j.label = 'Builds: ' .. (list[i].short or list[i].key)
      local res = WL.simulate(list[i], race, cfg, { iterations = n, onFight = function() j.done = j.done + 1 end, stop = WL.singleStop() })
      j.done = n * i                                       -- a build that stopped early moves the bar on to the next one
      rows[#rows + 1] = { build = list[i], res = res }
      table.sort(rows, function(a, b) return a.res.dps > b.res.dps end)
      -- the list grows on screen build by build
      if i < #list then j.result.pending = #list - i; if WL.onJobPartial then WL.onJobPartial(j.result) end end
    end
    j.result.pending = nil
    remember(key, j.result)
  end)
end

-- ---------------------------------------------------------------------------------------------------------------------
-- "What is each buff worth to me?" (Raid setup): every raid buff, boss debuff and consumable of that page, one by one,
-- against your character as it is set up now. A ticked one: without it (what you would lose); an unticked one: with it
-- (what you would gain) - in place of the ticked one it cannot be together with (its group, WL.buffsClash). All sides play
-- the same fights as the one run of your setup, so each difference is taken fight by fight (WL.pairedStop, WL.pairedDiff).
-- What was on you while you were read counts once: a flask, elixir or oil that stays in your numbers is worked out of them
-- first (WL.gearFromSheet, as the reader does with the elixirs) and played as a ticked one. Where it cannot be told which
-- one it was (food), the kind is not compared, and the list says so.
-- ---------------------------------------------------------------------------------------------------------------------
local WORTH_LISTS = { { tbl = 'buffs', order = 'BUFF_ORDER' }, { tbl = 'debuffs', order = 'DEBUFF_ORDER' }, { tbl = 'consumables', order = 'CONSUMABLE_ORDER' } }
local worth                                               -- the last list, for as long as you are logged in
local function shallow(t) local o = {}; for k, v in pairs(t) do o[k] = v end; return o end

-- Your character with every consumable that was on you taken out of the numbers (so that the sim adds it itself). Returns
-- the character, mine = { key = true } (on you while being read), unclear = { group = true } (one of several, not known which).
local function worthCharacter(ch)
  local C, mine, unclear, left = WL.DEFAULT_CONFIG.consumables, {}, {}, {}
  local was = type(ch.state) == 'table' and type(ch.state.consumables) == 'table' and ch.state.consumables or {}
  local st, more = shallow(was), false
  for _, k in ipairs(type(ch.cons) == 'table' and ch.cons or {}) do
    local c = C[k]
    if c and c.group and c.group ~= 'stone' then
      mine[k] = true
      if st[k] ~= true then left[c.group] = left[c.group] or {}; table.insert(left[c.group], k) end
    end
  end
  for g, list in pairs(left) do
    if #list == 1 and type(ch.sheet) == 'table' and type(ch.state) == 'table' then st[list[1]] = true; more = true
    else unclear[g] = true; for i = 1, #list do mine[list[i]] = nil end end
  end
  if not more then return ch, mine, unclear end
  local c2 = shallow(ch)
  c2.state = shallow(ch.state); c2.state.consumables = st
  c2.gear = WL.gearFromSheet(ch.sheet, c2.state, ch.worn)
  return c2, mine, unclear
end
-- cfg with one entry of one list switched; the settings of the page are not touched (only the changed parts are copied).
local function worthPut(c, tbl, key, on) local x = shallow(c[tbl][key]); x.on = on; c[tbl][key] = x end
local function worthTogether(tbl, a, b)                    -- can both be on?
  if tbl == 'buffs' then return not WL.buffsClash(a, b) end
  return not (a.group and a.group == b.group)
end
-- The other side of an entry: cfg without it (it is on now) or with it. Returns the settings and the keys it replaces.
local function worthSide(cfg, tbl, order, key, on)
  local c, instead = shallow(cfg), {}
  c[tbl] = shallow(cfg[tbl])
  if on then worthPut(c, tbl, key, false); return c, instead end
  local e = cfg[tbl][key]
  for _, k in ipairs(order) do
    local x = c[tbl][k]
    if k ~= key and x and x.on and not worthTogether(tbl, e, x) then worthPut(c, tbl, k, false); instead[#instead + 1] = k end
  end
  worthPut(c, tbl, key, true)
  if e.requires and tbl == 'consumables' then c.professions = shallow(c.professions or {}); c.professions[e.requires] = true end
  return c, instead
end
-- What of the three lists can change a fight, as a text: two settings with the same one play the same fights, so nothing
-- has to be played to know the difference is 0. Left out is only what certainly does nothing: Blessed Wizard Oil or the
-- Potion of Elemental Purging on another boss type, a buff without the one it needs, protection from pushback when you are
-- never hit, and the boss's armor when nothing of yours hits in melee.
local NO_MATTER = { on = 1, id = 1, stoneIds = 1, name = 1, desc = 1, cls = 1, cat = 1, group = 1, key = 1, requires = 1, maxCount = 1 }
local MELEE_PET = { succubus = true, felhunter = true, voidwalker = true }
local function worthMelee(build, c)
  if (build.pet and MELEE_PET[build.pet]) or c.gearBuilder then return true end   -- an item you wear could summon or throw something
  for _, a in ipairs(WL.expandGroups(build)) do if a == 'swapToSuccubus' then return true end end
  for _, x in ipairs(WL.activeConsumables(c)) do if x.guardian then return true end end
  return false
end
local function worthKey(build, c)
  local parts, hits = {}, ((c.fight.hitEvery or 0) > 0)
  local function add(x)
    local o = {}
    for k, v in pairs(x) do if not NO_MATTER[k] and (hits or k ~= 'pushbackResistPct') then o[k] = v end end
    if next(o) ~= nil then parts[#parts + 1] = WL.jsonEncode(o) end
  end
  for _, b in ipairs(WL.activeBuffs(c)) do add(b) end
  for _, x in ipairs(WL.activeConsumables(c)) do if x.group ~= 'stone' and WL.consumableHolds(c, x) then add(x) end end
  parts[#parts + 1] = WL.stoneKey(build, c)
  parts[#parts + 1] = worthMelee(build, c) and tostring(WL.bossArmor(c)) or ''
  for _, k in ipairs(WL.DEBUFF_ORDER) do local d = c.debuffs[k]; if d and d.on and not d.armor then parts[#parts + 1] = k end end
  return table.concat(parts, '|')
end
-- Why an entry that changes nothing does nothing, where that is known before a fight is played.
local function worthWhy(build, c, tbl, e)
  if e.requires and tbl == 'buffs' and not (c.buffs[e.requires] and c.buffs[e.requires].on) then return 'It does nothing without ' .. WL.DEFAULT_CONFIG.buffs[e.requires].name end
  if e.vs and not WL.consumableHolds(c, e) then return 'It does nothing against this boss type (Raid setup: Boss type)' end
  if e.pushbackResistPct and not ((c.fight.hitEvery or 0) > 0) then return 'It matters only when you are hit (Raid setup: Hit taken every)' end
  if e.armor and not worthMelee(build, c) then return 'The boss\'s armor matters only for melee hits, and nothing of yours hits in melee' end
  return nil
end
-- r.rows: { tbl, key, name, on (counts now), onYou, instead = { names }, wasOnYou (the one it is compared in place of was on you
-- while being read), worth, err, n, same (every fight alike), why }. Ticked or not is asked when the list is drawn: it can change
-- without changing any number (a flask that is on you).
-- worth is nil until it is played. r.skipped: { names, why } of what is not compared. r.left: how many are still to come.
local function newWorth(build, race, ch, with, worn)
  local o = WL.db.options
  local c2, mine, unclear = worthCharacter(ch)
  local cfg = WL.characterConfig(c2)
  -- only what counts stays on: one of a kind, and nothing whose profession is missing
  local act = {}
  for _, x in ipairs(WL.activeConsumables(cfg)) do act[x.key] = true end
  for k, x in pairs(cfg.consumables) do if x.on and not act[k] then x.on = false end end
  for i, k in ipairs(WL.DEBUFF_ORDER) do
    local d = cfg.debuffs[k]
    for j = 1, i - 1 do local x = cfg.debuffs[WL.DEBUFF_ORDER[j]]; if d.on and x.on and not worthTogether('debuffs', d, x) then d.on = false end end
  end
  local r = { kind = 'worth', with = with, wearing = worn, rows = {}, skipped = {}, build = build, race = race, cfg = cfg, played = {} }
  local base, skip = worthKey(build, cfg), {}
  for _, l in ipairs(WORTH_LISTS) do
    local order = WL[l.order]
    for _, k in ipairs(order) do
      local e = cfg[l.tbl][k]
      local g = l.tbl == 'consumables' and e.group
      if g and (unclear[g] or (g == 'stone' and o.stone == 'sheet')) then
        if not skip[g] then
          skip[g] = { names = {}, why = g == 'stone' and 'your stone counts as already in your numbers (Weapon stone, My DPS)'
            or g == 'food' and 'you were well fed when you were read, and the game does not say on which food. It is in your numbers. Without it on you, press the button again'
            or 'one of them was on you when you were read, and it is not known which. It is in your numbers' }
          r.skipped[#r.skipped + 1] = skip[g]
        end
        table.insert(skip[g].names, e.name)
      else
        local on = e.on and true or false
        local c, instead = worthSide(cfg, l.tbl, order, k, on)
        local names = {}
        for i = 1, #instead do names[i] = cfg[l.tbl][instead[i]].name end
        local row = { tbl = l.tbl, key = k, name = e.name .. ((e.count or 1) > 1 and (' x' .. e.count) or ''), on = on,
          onYou = g and mine[k] and on or false, instead = names, wasOnYou = g and instead[1] and mine[instead[1]] or false, cfg = c, play = worthKey(build, c) }
        if row.play == base then row.worth, row.err, row.n, row.same, row.why = 0, 0, 0, true, worthWhy(build, on and cfg or c, l.tbl, e) end
        r.rows[#r.rows + 1] = row
      end
    end
  end
  return r
end
local function worthLeft(r) local n = 0; for i = 1, #r.rows do if not r.rows[i].worth then n = n + 1 end end; return n end
local function worthAnswer(row, p)
  row.worth, row.err, row.n, row.same = row.on and -p.diff or p.diff, p.err, p.n, p.same
  if p.same then row.worth = 0 end                         -- never "-0"
end
-- The list as it is: the list, does it belong to other settings or gear than now, is it being worked on.
function WL.worthList()
  if not worth then return nil end
  return worth, not WL.resultIsNow(worth), job ~= nil and job.result == worth
end
-- One entry while its number still holds, else nil (the tooltips of the tick boxes).
function WL.worthOf(tbl, key)
  if not worth then return nil end
  for i = 1, #worth.rows do
    local row = worth.rows[i]
    if row.tbl == tbl and row.key == key then return row.worth and WL.resultIsNow(worth) and row or nil end
  end
  return nil
end
-- Starts the list, or goes on with one that was stopped; nothing to do when it is complete and still holds.
function WL.simWorth()
  local build, notes = WL.characterBuildNow()
  if not build then return false, notes[1] end
  local errs = WL.validateBuild(build, true)
  if #errs > 0 then return false, errs[1] end
  if WL.jobRunning() then return false, 'A sim is running: wait for it or press Stop.' end
  local race = WL.raceKey()
  local with, worn = worthWith(build, race, WL.characterConfig()), wearing()
  local r = worth
  if not (r and r.with == with and r.wearing == worn) then r = newWorth(build, race, WL.char, with, worn) end
  r.left = worthLeft(r)
  if r.base and r.left == 0 then worth = r; return true end
  local n = worthFights()
  local ok = startJob('What each buff is worth', n + r.left * math.min(n, 100), function(j)
    local function onFight() j.done = j.done + 1 end
    if not r.base then
      local res = WL.simulate(r.build, r.race, r.cfg, { iterations = n, onFight = onFight })   -- once, in full: every entry is measured against it
      r.base = { dps = res.dps, err = res.dpsErr, list = res.dpsList }
    end
    local list, first = r.base.list, j.done
    local plays = 0
    for i = 1, #r.rows do
      local row = r.rows[i]
      if not row.worth then
        local p = r.played[row.play]
        if not p then
          local res = WL.simulate(r.build, r.race, row.cfg, { iterations = #list, onFight = onFight, stop = WL.pairedStop(list, 0.1, math.max(0.5, 0.001 * r.base.dps)) })
          p = { same = true }
          p.diff, p.err, p.n = WL.pairedDiff(list, res.dpsList)
          for f = 1, p.n do if res.dpsList[f] ~= list[f] then p.same = false; break end end
          r.played[row.play] = p
          plays = plays + 1
        end
        worthAnswer(row, p)
        r.left = worthLeft(r)
        j.total = j.done + math.ceil(r.left * (plays > 0 and (j.done - first) / plays or 0))   -- what the rest will take, by those so far
        if WL.onJobPartial then WL.onJobPartial(r) end
      end
    end
  end)
  if not ok then return false, 'A sim is running: wait for it or press Stop.' end
  worth, job.result = r, r
  return true
end

-- ---------------------------------------------------------------------------------------------------------------------
-- self-test: a few fights whose exact damage is known from the DPS sim (Expected.lua, written by tools/gen-expected.js)
-- ---------------------------------------------------------------------------------------------------------------------
function WL.selfTest()
  local exp = WL.EXPECTED
  if not exp then return false, 'No expected values in this copy.' end
  if job and job.background then job = nil; driver:Hide() end   -- background work gives way
  if WL.jobRunning() then return false, 'A sim is running - wait for it or type /wsim stop first.' end
  local bad, lines, t0 = 0, {}, now()
  for i = 1, #exp.fights do
    local e = exp.fights[i]
    local build = WL.BUILD_BY_KEY[e.build]
    local seed, dur = WL.fightParams(WL.DEFAULT_CONFIG, e.i)
    local ok, r = pcall(WL.simulateOnce, build, e.race, WL.DEFAULT_CONFIG, { seed = seed, duration = dur })
    local total = ok and r.total or nil
    local good = total ~= nil and math.abs(total - e.total) <= 1e-6 * e.total
    if not good then bad = bad + 1 end
    lines[#lines + 1] = string.format('%s %s #%d: %s (expected %.3f, got %s)', e.build, e.race, e.i, good and 'ok' or 'DIFFERENT', e.total, ok and string.format('%.3f', total) or tostring(r))
  end
  local ms = now() - t0
  local res = { ok = bad == 0, bad = bad, fights = #exp.fights, ms = ms, msPerFight = ms / #exp.fights, lines = lines, simCommit = WL.SIM_COMMIT, version = WL.VERSION }
  if WL.db then WL.db.selfTest = res end
  return bad == 0, res
end

-- ---------------------------------------------------------------------------------------------------------------------
-- diagnostic dump: what the game returned when the character was read, saved with the settings file so it can be looked at
-- ---------------------------------------------------------------------------------------------------------------------
function WL.dump()
  local d = { at = date and date('%Y-%m-%d %H:%M:%S') or '', version = WL.VERSION, simCommit = WL.SIM_COMMIT }
  if GetBuildInfo then d.build = { GetBuildInfo() } end
  if not (InCombatLockdown and InCombatLockdown()) then WL.doReadCharacter() end   -- fresh, so what the game returned (raw) is in it
  local ch = WL.char
  if ch then
    d.character = { name = ch.name, realm = ch.realm, level = ch.level, raceKey = ch.raceKey, pet = ch.pet, sacrifice = ch.sacrifice, sacrificeAura = ch.sacrificeAura, sheet = ch.sheet, gear = ch.gear,
                    talents = ch.talents, buffsOnYou = ch.buffsOnYou, otherAuras = ch.otherAuras, cons = ch.cons, notes = ch.notes, weaponEffect = ch.weaponEffect, spellRanks = ch.spellRanks, raw = ch.raw }
  end
  d.lastTiming, d.selfTest, d.lastError = WL.db.lastTiming, WL.db.selfTest, WL.lastError
  d.sheet = WL.sheetState and WL.sheetState() or nil      -- the numbers on the character sheet
  d.lastItem = WL.db.lastItem                              -- what the game returned for the items of the last item comparison
  d.lastGear = WL.db.lastGear                              -- the last gear code: each worn link, and how its enchant was read
  d.blocked = WL.db.blocked                                -- actions of this addon the game blocked (the watcher)
  WL.db.dump = d
  return d
end

-- ---------------------------------------------------------------------------------------------------------------------
-- bug report: a short text to paste into Discord (/wsim report, the button on the Codes page)
-- ---------------------------------------------------------------------------------------------------------------------
-- WL.reportText() -> the text, always under REPORT_MAX characters. One topic per line; each is made on its own, so one that
-- fails says so and the others are still there. No names of people, realm or guild: nothing of them is put in, and
-- what can hold text from elsewhere (errors, blocked actions, the names of the buffs on you, anything typed) goes through
-- `free`, which takes them out. The addon's own words (its sentences, spells, buffs, settings) do not: a player called
-- "Demon" or "Shadow" must not make them unreadable.
do
  local REPORT_MAX = 1700                                  -- Discord takes 2000 characters: room for the words of the player under it; bytes are counted, never fewer than characters
  local hidden = function(v) return issecretvalue ~= nil and issecretvalue(v) end
  local function ask(fn, ...)                              -- a game call that may be missing, fail or answer with a hidden value
    if not fn then return nil end
    local ok, a, b, c, d = pcall(fn, ...)
    if not ok then return nil end
    if hidden(a) then a = nil end; if hidden(b) then b = nil end; if hidden(c) then c = nil end; if hidden(d) then d = nil end
    return a, b, c, d
  end
  local function fighting() return InCombatLockdown ~= nil and InCombatLockdown() and true or false end
  local function n1(x)
    if type(x) ~= 'number' or hidden(x) then return '?' end
    return string.format('%g', math.floor(x * 10 + 0.5) / 10)
  end
  -- cut to `max` bytes, never in the middle of a letter
  local function cut(s, max)
    if #s <= max then return s end
    s = s:sub(1, math.max(0, max - 3))
    while s ~= '' and s:byte(-1) >= 128 and s:byte(-1) < 192 do s = s:sub(1, -2) end
    if s ~= '' and s:byte(-1) >= 192 then s = s:sub(1, -2) end
    return s .. '...'
  end

  -- Upper and lower case do not count. Also of the letters with accents, Greek and Cyrillic; the length in bytes stays.
  local function small(n)                                  -- the number of a letter (two bytes) -> of its small one, or nil
    if n >= 0xC0 and n <= 0xDE and n ~= 0xD7 or n >= 0x391 and n <= 0x3A9 or n >= 0x410 and n <= 0x42F then return n + 32 end
    if n == 0x178 then return 0xFF end
    if n >= 0x400 and n <= 0x40F then return n + 80 end
    if n ~= 0x130 and (n >= 0x100 and n <= 0x137 or n >= 0x14A and n <= 0x177) then return n % 2 == 0 and n + 1 or nil end
    if n >= 0x139 and n <= 0x148 or n >= 0x179 and n <= 0x17E then return n % 2 == 1 and n + 1 or nil end
  end
  local function fold(s)
    s = s:lower()
    if not s:find('[\194-\223]') then return s end
    return (s:gsub('[\194-\223][\128-\191]', function(c)
      local a, b = c:byte(1, 2)
      local n = small((a - 192) * 64 + b - 128)
      return n and string.char(192 + math.floor(n / 64), 128 + n % 64) or nil
    end))
  end
  -- A name as it is looked for: { text, fold, any }. any: wherever it stands, also inside a word (four letters or more, and
  -- every name in other than Latin letters, as those are often written without spaces); else as a whole word only.
  local function entry(v)
    local latin = not v:gsub('\225[\184-\187][\128-\191]', ''):find('[\206-\244]')
    return { text = v, fold = fold(v), any = not latin or #v:gsub('[\128-\191]', '') >= 4 }
  end
  local function addTo(list, seen, v)
    if type(v) ~= 'string' or hidden(v) or #v < 2 or v == _G['UNKNOWNOBJECT'] or v:find('\1', 1, true) or seen[v] then return end
    seen[v] = true
    list[#list + 1] = entry(v)
  end
  -- Every name that must not be in the report: yours, your other Warlocks', the realm, the guild, your group, a player you
  -- target. All that were seen since the login stay in the list (never saved): an error can be older than the group of now.
  -- WL.noteNames looks again: at the login, when the group changes, after a fight, for a report and at the logout.
  local known, knownSeen, MOST_NAMES = {}, {}, 600
  local function add(v) addTo(known, knownSeen, v) end
  local function addUnit(u) local name, realm = ask(UnitName, u); add(name); add(realm) end
  function WL.noteNames()
    while #known > MOST_NAMES do knownSeen[table.remove(known, 1).text] = nil end   -- the oldest; who is still there comes back below
    for i = 1, 4 do addUnit('party' .. i) end
    for i = 1, 40 do addUnit('raid' .. i) end
    if ask(UnitIsPlayer, 'target') then addUnit('target') end
    addUnit('player')
    add((ask(GetRealmName))); add((ask(GetNormalizedRealmName)))
    local guild, _, _, guildRealm = ask(GetGuildInfo, 'player')
    add(guild); add(guildRealm)
    if WL.char then add(WL.char.name); add(WL.char.realm) end
    local db = WL.db or {}
    for _, t in ipairs({ db.chars or {}, db.charsOld or {} }) do
      for key in pairs(type(t) == 'table' and t or {}) do
        if type(key) == 'string' then                      -- "Name", up to v0.19.27 "Name-Realm" (kept as "Name-Realm (2)" when there were two)
          key = key:gsub(' %(%d+%)$', '')
          add(key); add(key:match('^[^%-]+')); add(key:match('^[^%-]+%-(.+)$'))
        end
      end
    end
  end

  -- Is there a Latin letter or a digit at byte i (any byte of it)? Quotes, dashes, spaces and other scripts are none.
  local function letterAt(s, i)
    local b = s:byte(i)
    if not b then return false end
    if b < 128 then return s:sub(i, i):match('%w') ~= nil end
    while b and b >= 128 and b < 192 do i = i - 1; b = s:byte(i) end
    if not b then return false end
    if b == 195 then local c = s:byte(i + 1); return c ~= 151 and c ~= 183 end   -- not the signs for times and divided by
    if b == 225 then local c = s:byte(i + 1) or 0; return c >= 184 and c <= 187 end
    return b >= 196 and b <= 205
  end
  -- Words of an error text that stay, whoever is called like them: what Lua itself writes (always in small letters), the
  -- addon's own labels in front of an error, its name, and its files as the place of the error ("Core.lua:77:").
  local ERROR_WORDS, FILES = {}, {}
  for w in ('attempt to index call perform arithmetic on compare concatenate get length of field local upvalue global method a an nil value values number string table function boolean userdata thread with two ' ..
    'bad argument expected got no in is out range stack overflow invalid option key for missing and or not secret tainted by script ran too long character characters sheet numbers item sim saved'):gmatch('%a+') do ERROR_WORDS[w] = true end
  for w in ('Class Data Engine Sim Codes Character Reader Items Core Expected ItemUI Helper SheetUI History UI Minimap'):gmatch('%a+') do FILES[w] = true end
  WL.REPORT_FILES = FILES                                  -- for the check: every file of the .toc
  -- s without the names of the lists; "\1" stands for a name until `free` is done
  -- keep (optional): more words that stay, as they are written there
  local function without(s, lists, keep)
    local low, gone, stays = fold(s), {}, nil
    for i = 1, #lists do
      for j = 1, #lists[i] do
        local n = lists[i][j]
        local a, b = low:find(n.fold, 1, true)
        while a do
          if not stays then                                -- byte -> the word that stays it belongs to
            stays = {}
            for from, w, to in s:gmatch('()([%w_]+)()') do
              if ERROR_WORDS[w] or (keep and keep[w]) or w:find('^WarlockSim') or (FILES[w] and s:find('^%.lua%f[^%w]', to)) then for k = from, to - 1 do stays[k] = from end end
            end
          end
          if (n.any or not (letterAt(s, a - 1) or letterAt(s, b + 1))) and not (stays[a] and stays[a] == stays[b]) then
            for k = a, b do gone[k] = true end
          end
          a, b = low:find(n.fold, a + 1, true)
        end
      end
    end
    if next(gone) == nil then return s end
    local out, from = {}, 1
    for i = 1, #s do
      if gone[i] then
        if not gone[i - 1] then out[#out + 1] = s:sub(from, i - 1) .. '\1' end
        from = i + 1
      end
    end
    return table.concat(out) .. s:sub(from)
  end
  -- links that name someone: |Hplayer:Name-Realm:..|h[Name]|h, |HBNplayer:..., a unit, a guild or community, a trade skill of someone
  local PEOPLE = { 'player', 'unit', 'guild', 'club', 'communit', 'trade', 'calendar' }
  local function ofSomeone(link)
    local kind = (link:match('^[^:]*') or ''):lower()
    for i = 1, #PEOPLE do if kind:find(PEOPLE[i], 1, true) then return true end end
    return false
  end
  local function free(v, keep)
    if hidden(v) then return '(hidden)' end
    local s, linked, seen = tostring(v):gsub('%(name%)', '\1'), {}, {}
    s = s:gsub('||', '|'):gsub('|c%x%x%x%x%x%x%x%x', ''):gsub('|cn[^:|]*:', ''):gsub('|r', ''):gsub('|T.-|t', ''):gsub('|A.-|a', ''):gsub('|K.-|k', '\1')
    for link in s:gmatch('|H([^|]*)') do                    -- the name in the link may stand elsewhere in the text too
      if (link:match('^[^:]*') or ''):lower():find('player', 1, true) then
        local who = link:match('^[^:]*:([^:]+)') or ''
        addTo(linked, seen, who); addTo(linked, seen, who:match('^[^%-]+')); addTo(linked, seen, who:match('^[^%-]+%-(.+)$'))
      end
    end
    s = s:gsub('|H([^|]*)|h(.-)|h', function(link, text) return ofSomeone(link) and '\1' or text end)
      :gsub('|H([^|]*)|h([^|]*)$', function(link, text) return ofSomeone(link) and '\1' or text end)   -- one without its end
      :gsub('|H([^|]*)', function(link) return ofSomeone(link) and '\1' or '' end):gsub('|h', ''):gsub('|', '/')
    s = s:gsub('[Pp]layer%-%x+%-%x+', '\1'):gsub('BNetAccount%-%x+%-%x+', '\1'):gsub('[%w\128-\255]+#%d%d%d%d+', '\1')
    s = s:gsub('[^%s"]*WarlockSim[/\\]', '')                -- the place in the code: "UI.lua:123: ..."
    s = s:gsub('\194\160', ' '):gsub('%s+', ' '):gsub('^ ', ''):gsub(' $', '')
    s = without(s, { known, linked }, keep)
    -- "Name-Realm" of which only one half is known: the other goes too
    s = s:gsub('[%w\128-\255]+%-\1', '\1'):gsub("\1%-[%w\128-\255]+'%u[%w\128-\255]*", '\1'):gsub('\1%-[%w\128-\255]+', '\1'):gsub('\1%-\1', '\1')
    return (s:gsub('\1', '(name)'))
  end
  -- a text the addon wrote itself: on one line, without what a chat would take for a colour or a link
  local function own(v)
    if hidden(v) then return '(hidden)' end
    return (tostring(v):gsub('|c%x%x%x%x%x%x%x%x', ''):gsub('|r', ''):gsub('|', '/'):gsub('%s+', ' '))
  end
  -- "a, b and 5 more": as many of the list as fit into `room` characters, and how many do not
  local function listed(list, room)
    local s, n = '', #list
    for i = 1, n do
      local more = (i > 1 and ', ' or '') .. list[i]
      if #s + #more + (i < n and #string.format(' and %d more', n - i) or 0) > room then
        return s == '' and n .. ' of them' or string.format('%s and %d more', s, n - i + 1)
      end
      s = s .. more
    end
    return s
  end

  local function petName(k) local p = k and WL.DEFAULT_CONFIG.pets[k]; return p and p.name or 'none' end
  local function when(at) return type(at) == 'number' and at > 0 and date('%Y-%m-%d %H:%M', at) or 'before' end
  local function numbers(t, keys)
    local out = {}
    for i = 1, #keys do
      local k, word = keys[i][1], keys[i][2]
      if keys[i][3] == nil or (t[k] or 0) ~= 0 then out[#out + 1] = word .. ' ' .. n1(t[k]) end   -- [3]: only when it is not 0
    end
    return table.concat(out, ', ')
  end
  local function buildName(b)
    if not b then return '?' end
    local key = b.key == 'character' and b.template or b.key
    return tostring(key):match('^import') and 'a loaded build' or tostring(key)   -- the name of a loaded build is the player's own text
  end

  local parts = {}
  function parts.head()
    local version, build, _, toc = ask(GetBuildInfo)
    return string.format("Xn's Warlock Sim v%s, sim %s, game %s.%s (%s), %s, %s", tostring(WL.VERSION), tostring(WL.SIM_COMMIT), tostring(version or '?'), tostring(build or '?'), tostring(toc or '?'),
      tostring(ask(GetLocale) or 'language unknown'), date and date('%Y-%m-%d %H:%M') or '')
  end
  -- the errors since the login, without names, or nil
  local function errorsNow()
    local out = {}
    if WL.lastError ~= nil then out[#out + 1] = free(WL.lastError) end
    local h, hi = WL.helper and WL.helper.lastError, WL.history and WL.history.lastError
    if h ~= nil then out[#out + 1] = 'helper: ' .. free(h) end
    if hi ~= nil then out[#out + 1] = 'History: ' .. free(hi) end
    return #out > 0 and table.concat(out, ' / ') or nil
  end
  function parts.error()
    local e, kept = errorsNow(), WL.db.errorKept
    if e then return 'Last error: ' .. e end
    if type(kept) == 'table' and kept.clean then return 'Last error (before the last login or reload, ' .. own(kept.at) .. '): ' .. free(kept.text) end
    return 'Last error: none'
  end
  function parts.character()
    local ch = WL.char
    if not ch then
      local _, race = ask(UnitRace, 'player')
      return string.format('Character: not read yet%s. %s, level %s', fighting() and ' (in combat)' or '', own(race or 'race unknown'), tostring(ask(UnitLevel, 'player') or '?'))
    end
    return string.format('Character: %s, level %s, talents %s, demon %s, sacrificed %s. Read %s%s%s', WL.RACES[ch.raceKey] and WL.RACES[ch.raceKey].name or tostring(ch.raceKey), tostring(ch.level or '?'),
      WL.talentSplit(ch.talents), petName(ch.pet), petName(ch.sacrifice), when(ch.readAt), ch.restored and ', kept over the reload' or '', fighting() and ', in combat now' or '')
  end
  function parts.sheet()
    return WL.char and 'Character sheet: ' .. numbers(WL.char.sheet, { { 'sp', 'SP' }, { 'spShadow', 'Shadow' }, { 'spFire', 'Fire' }, { 'hit', 'hit' }, { 'crit', 'crit' }, { 'haste', 'haste' }, { 'spellHaste', 'of it a Spellstone', true }, { 'int', 'Int' }, { 'spi', 'Spi' },
      { 'sta', 'Sta' }, { 'mp5', 'mp5' }, { 'pierce', 'pierce' }, { 'spellPen', 'spell pen', true }, { 'maxHealth', 'health' }, { 'maxMana', 'mana' } })
  end
  function parts.gear()
    return WL.char and 'Counted as gear: ' .. numbers(WL.char.gear, { { 'sp', 'SP' }, { 'shadowSp', 'more for Shadow', true }, { 'fireSp', 'more for Fire', true }, { 'hitPct', 'hit' }, { 'critPct', 'crit' }, { 'hastePct', 'haste' }, { 'int', 'Int' },
      { 'spi', 'Spi' }, { 'sta', 'Sta' }, { 'mp5', 'mp5' }, { 'pierce', 'pierce' }, { 'spellPen', 'spell pen', true } })
  end
  -- the points of each talent, tree by tree in the order of the data (WL.TALENTS), the zeros at the end left out
  function parts.talents()
    if not WL.char then return nil end
    local out = {}
    for i = 1, #WL.TREE_ORDER do
      local s = ''
      for j = 1, #WL.TALENTS do
        local t = WL.TALENTS[j]
        if t.tree == WL.TREE_ORDER[i] then s = s .. tostring(WL.char.talents[t.key] or 0) end
      end
      out[i] = (s:gsub('0+$', ''))
    end
    return 'Talents, point by point: ' .. table.concat(out, '-')
  end
  function parts.rotation()
    local o = WL.db.options
    local _, _, tpl = WL.characterBuildNow()
    local function pick(v) return (v == nil or v == 'auto') and 'as read' or v == 'none' and 'none (picked)' or petName(v) .. ' (picked)' end
    return string.format('Rotation: %s%s; demon %s, sacrificed %s, stone %s', o.template and '' or 'automatic, ', tpl and buildName(tpl) or (o.template and free(o.template) or 'closest build'), pick(o.pet), pick(o.sacrifice),
      own(o.stone == 'sheet' and 'in my numbers' or o.stone))
  end
  function parts.result()
    local r = WL.lastResult
    if type(r) ~= 'table' then return 'Last result: none since the login' end
    local s
    if r.kind == 'rank' then
      local place
      for i = 1, #r.rows do if r.rows[i].build.key == 'character' then place = i end end
      s = string.format('ranking, best %s %s DPS%s', buildName(r.rows[1] and r.rows[1].build), n1(r.rows[1] and r.rows[1].res.dps),
        place and string.format(', you %s DPS (place %d of %d)', n1(r.rows[place].res.dps), place, #r.rows) or '')
    elseif r.kind == 'whatif' then
      s = string.format('what if %s: %s DPS +- %s (from %s)', WL.describeStats(r.delta, true), n1(r.diff), n1(r.err), n1(r.base.dps))
    else
      s = string.format('%s DPS +- %s, %s fights, %s', n1(r.res.dps), n1(r.res.dpsErr), n1(r.res.iterations), buildName(r.build))
      local w = r.weights
      if w and (w.sp or 0) > 0 then s = s .. string.format('; in SP: 1%% hit %s, crit %s, haste %s, 10 Int %s', n1((w.hitPct or 0) / w.sp), n1((w.critPct or 0) / w.sp), n1((w.hastePct or 0) / w.sp), n1(10 * (w.int or 0) / w.sp)) end
    end
    local ok, now = pcall(WL.resultIsNow, r)
    return 'Last result: ' .. s .. (r.setup and ', ' .. own(r.setup) or '') .. (ok and not now and ' (settings or gear changed since)' or '')
  end
  -- what was on you: taken off your numbers, and what stayed in them
  function parts.takenOff()
    local ch = WL.char
    if not ch then return nil end
    local C, st, out = WL.DEFAULT_CONFIG, type(ch.state) == 'table' and ch.state or {}, {}
    for _, k in ipairs(WL.BUFF_ORDER) do if (ch.buffsOnYou or {})[k] then out[#out + 1] = C.buffs[k].name end end
    local world = {}
    for _, k in ipairs(type(st.world) == 'table' and st.world or {}) do world[k] = true end
    for _, w in ipairs(WL.WORLD_BUFFS) do if world[w.key] then out[#out + 1] = w.name end end
    for _, k in ipairs(ch.cons or {}) do if (st.consumables or {})[k] and C.consumables[k] then out[#out + 1] = C.consumables[k].name end end
    if st.prepull then out[#out + 1] = 'the buff of your used item' end
    return 'On you, taken off: ' .. (#out > 0 and table.concat(out, ', ') or 'nothing')
  end
  -- the words the game's spells, talents and buffs are made of ("Demon", "Shadow"), from the sim's data: they stay in the names of the buffs on you
  local gameWords
  local function spellWords()
    if gameWords then return gameWords end
    gameWords = {}
    local C = WL.DEFAULT_CONFIG
    for _, list in ipairs({ WL.SPELLS, WL.TALENTS, WL.WORLD_BUFFS, C.buffs, C.debuffs, C.consumables }) do
      for _, x in pairs(list) do for w in tostring(type(x) == 'table' and x.name or ''):gmatch('%u%l+') do gameWords[w] = true end end
    end
    gameWords.Demon, gameWords.Armor, gameWords.Skin = true, true, true   -- your own armour buffs are not in it
    return gameWords
  end
  function parts.stayed()
    local ch = WL.char
    if not ch then return nil end
    local C, st, out, seen = WL.DEFAULT_CONFIG, type(ch.state) == 'table' and ch.state or {}, {}, {}
    local function add(s) if not seen[s] then seen[s] = true; out[#out + 1] = s end end
    for _, k in ipairs(ch.cons or {}) do if not (st.consumables or {})[k] and C.consumables[k] then add(C.consumables[k].name) end end
    if ch.weaponEffect then add('a weapon stone or oil') end
    for _, v in ipairs(ch.otherAuras or {}) do add(free(v, spellWords())) end
    return 'On you, left in the numbers: ' .. (#out > 0 and table.concat(out, ', ') or 'nothing')
  end
  -- what you wear now: slot:item, with /enchant (all by number)
  function parts.worn()
    local out, old = {}, WL.char and WL.char.worn and WL.char.worn.items or {}
    for inv = 1, 18 do
      local link = ask(GetInventoryItemLink, 'player', inv)
      local id, ench
      if type(link) == 'string' then id, ench = link:match('item:(%d+):?(%d*)') end
      id = id or ask(GetInventoryItemID, 'player', inv) or old[inv]
      if tonumber(id) then out[#out + 1] = inv .. ':' .. id .. ((tonumber(ench) or 0) > 0 and '/' .. ench or '') end
    end
    return 'Worn (slot:item/enchant): ' .. (#out > 0 and table.concat(out, ' ') or 'nothing found')
  end

  -- the settings that are not the sim's own: "fight.duration 240"
  local function flat(t, path, out)
    for k, v in pairs(t) do
      local p = path == '' and tostring(k) or path .. '.' .. tostring(k)
      if type(v) == 'table' then flat(v, p, out) else out[p] = v end
    end
    return out
  end
  -- the words a setting can have; anything else came with a settings code and is looked through
  local WORDS = {}
  for w in ('sec pct day night pull doom execute cds ready never auto smooth fast fastest all raid classic fitted'):gmatch('%a+') do WORDS[w] = true end
  for i = 1, #WL.ITEM_CLICKS do WORDS[WL.ITEM_CLICKS[i].value] = true end
  for _, list in ipairs({ WL.BOSS_TYPES, WL.ZONE_TYPES }) do for i = 1, #list do WORDS[list[i].key] = true end end
  local function word(v)
    if v == true then return 'on' elseif v == false then return 'off' elseif type(v) == 'number' then return string.format('%g', v) end
    if v == '' then return 'none' end
    if type(v) == 'string' and v:find(',', 1, true) then     -- several boss types or zones
      local all = true
      for w in v:gmatch('[^,]+') do if not WORDS[w] then all = false end end
      if all then return v end
    end
    return (WORDS[v] or WL.SPELLS[v] or WL.ACTIONS[v]) and v or free(v)
  end
  local ELSEWHERE = { gear = true, buffs = true, debuffs = true, cons = true, gm = true, v = true }   -- in lines of their own, or not a setting
  -- What is ticked, as the difference from the preset (or the starting setup) that is nearest: its name, what of it is off, what is on besides.
  local function nearestSetup()
    local C, best = WL.DEFAULT_CONFIG, nil
    local function try(name, isOn)
      local off, on = {}, {}
      for i = 1, #PRESET_GROUPS do
        local g = PRESET_GROUPS[i]
        for k, x in pairs(WL.cfg[g]) do
          local want, have = isOn(g, k) and true or false, x.on and true or false
          if want ~= have then
            local list = want and off or on
            list[#list + 1] = (tostring(C[g][k] and C[g][k].name or k):gsub(' / .*', ''))
          end
        end
      end
      if not best or #off + #on < #best.off + #best.on then best = { name = name, off = off, on = on } end
    end
    local list = WL.presetList()
    for i = 2, #list + 1 do                                -- "None" is the first of them: looked at last
      local p = list[i] or list[1]
      local on = {}
      for j = 1, #PRESET_GROUPS do local g = PRESET_GROUPS[j]; on[g] = {}; for _, k in ipairs(p[g]) do on[g][k] = true end end
      if p == list[1] then try('Starting setup', function(g, k) return C[g][k] and C[g][k].on end) end
      try(p.key == 'none' and 'No buffs' or p.key == 'default' and 'Default buffs' or p.name, function(g, k) return on[g][k] end)
    end
    table.sort(best.off); table.sort(best.on)
    return best
  end
  local FIRST = { ['fight.duration'] = 1, ['fight.targets'] = 2, ['fight.hitEvery'] = 3 }
  local function rank(k) return FIRST[k] or k:find('^fight%.') and 4 or 5 end
  -- The changed settings first (the fight's before all others), then the buffs. What finds no place is counted.
  function parts.settings(room)
    local function snap(cfg) local s, out = WL.settingsSnapshot(cfg), {}; for k, v in pairs(s) do if not ELSEWHERE[k] then out[k] = v end end; return flat(out, '', {}) end
    local mine, default, keys = snap(WL.cfg), snap(WL.newConfig()), {}
    for k, v in pairs(mine) do if default[k] ~= v then keys[#keys + 1] = k end end
    table.sort(keys, function(a, b) if rank(a) ~= rank(b) then return rank(a) < rank(b) end; return a < b end)
    for i = 1, #keys do local k = keys[i]; keys[i] = ((default[k] ~= nil or k:find('^counts%.%w+$')) and k or free(k)) .. ' ' .. word(mine[k]) end
    local near = nearestSetup()
    local off, on = table.concat(near.off, ', '), table.concat(near.on, ', ')
    local left = room - #'Raid setup: ' - #near.name - (off ~= '' and #' without ' or 0) - (on ~= '' and #', with ' or 0)
    local s = ''
    if #keys > 0 then
      left = left - #'changed ; buffs: '
      s = listed(keys, math.max(math.floor(left * 0.6), left - #off - #on))
      left = left - #s
      s = 'changed ' .. s .. '; buffs: '
    end
    if #off + #on > left then                              -- each its half, or what the other leaves
      local half = math.floor(left / 2)
      local a = #off <= half and #off or math.max(half, left - #on)
      off, on = off ~= '' and listed(near.off, a) or '', on
      on = on ~= '' and listed(near.on, left - #off) or ''
    end
    return 'Raid setup: ' .. s .. near.name .. (off ~= '' and ' without ' .. off or '') .. (on ~= '' and (off ~= '' and ', with ' or ' with ') .. on or '')
  end
  local NOT_CHOSEN = { speedDefault = true, itemClickDefault = true, minimapAngle = true, template = true, pet = true, sacrifice = true, stone = true, race = true }
  function parts.options()
    local out = {}
    for k, v in pairs(DEFAULT_OPTIONS) do
      local mine = WL.db.options[k]
      if not NOT_CHOSEN[k] and mine ~= v and type(mine) ~= 'table' then out[#out + 1] = k .. ' ' .. word(mine) end
    end
    for _, k in ipairs({ 'helperSize', 'helperClear', 'helperSpells' }) do   -- the helper bar's look (H.look): no value = the default
      local mine = WL.db.options[k]
      if type(mine) == 'number' then out[#out + 1] = k .. ' ' .. word(mine) end
    end
    table.sort(out)
    local size = type(WL.db.size) == 'table' and WL.db.size or {}
    return 'Options changed: ' .. (#out > 0 and table.concat(out, ', ') or 'none') .. '; page ' .. own(WL.db.options.page or 'none') .. (size[1] and string.format(', window %s x %s', n1(size[1]), n1(size[2])) or '')
  end
  function parts.item()
    local h = WL.itemHistory and WL.itemHistory()[1]
    if type(h) ~= 'table' or type(h.link) ~= 'string' then return nil end
    return 'Last item simmed: ' .. (h.link:match('item:(%d+)') or '?') .. (h.worn and ' (worn)' or '') .. ', ' .. own(h.text or '')
  end
  function parts.blocked()
    local list, out = type(WL.db.blocked) == 'table' and WL.db.blocked or {}, {}
    for i = 1, math.min(#list, 3) do local b = list[i]; out[i] = string.format('%s%s (%s, v%s)', free(b.action), b.combat and ' in combat' or '', own(b.at), own(b.version)) end
    return 'Blocked actions: ' .. (#list > 0 and #list .. ', the last: ' .. table.concat(out, '; ') or 'none')
  end
  function parts.speed()
    local t, out = WL.db.lastTiming, {}
    if type(t) == 'table' and t.msPerFight then out[1] = string.format('Speed: %s ms a fight (%s fights, %s)', n1(t.msPerFight), n1(t.fights), own(t.speed)) end
    local function take(v)
      if type(v) == 'table' then for i = 1, #v do take(v[i]) end
      elseif type(v) == 'string' then for line in v:gmatch('[^\n]+') do local s = own(line); if s ~= '' then out[#out + 1] = s end end end
    end
    if type(WL.perfText) == 'function' then
      local ok, a, b = pcall(WL.perfText)
      if ok then take(a); take(b) else out[#out + 1] = 'Speed notes: could not be made (' .. free(a) .. ')' end
    end
    return #out > 0 and table.concat(out, '\n') or nil
  end
  function parts.notes()
    local list, out = WL.char and WL.char.notes or {}, {}
    for i = 1, #list do out[i] = own(list[i]) end
    return #out > 0 and 'Notes: ' .. table.concat(out, ' ') or nil
  end
  -- the character with its rotation as a build code: only when it is there as a whole, and without any text the player typed
  function parts.code()
    if not WL.char then return nil end
    local b = copy((WL.characterBuildNow()))
    b.short, b.gearOf = 'Report', nil
    for i = 1, #(b.rules or {}) do b.rules[i].name = nil end
    if next(b.groups or {}) or next(b.vars or {}) then return nil end   -- they carry names of the player's own
    return 'Build code: ' .. WL.encodeBuild(b)
  end

  -- { part, its name when it fails, the most characters it may take (whole = all or nothing) }, in the order of the text; `first`:
  -- the order in which they get their room. A part is told its room; most leave it to be cut.
  local LINES = {
    { 'head', 'Version', 160 }, { 'error', 'Last error', 340 }, { 'blocked', 'Blocked actions', 220 }, { 'character', 'Character', 220 }, { 'sheet', 'Character sheet', 180 }, { 'gear', 'Counted as gear', 170 },
    { 'takenOff', 'On you, taken off', 220 }, { 'stayed', 'On you, left in the numbers', 220 }, { 'talents', 'Talents', 130 }, { 'worn', 'Worn', 340 }, { 'rotation', 'Rotation', 160 }, { 'settings', 'Raid setup', 320 },
    { 'result', 'Last result', 260 }, { 'item', 'Last item', 90 }, { 'options', 'Options', 200 }, { 'speed', 'Speed', REPORT_MAX }, { 'notes', 'Notes', 300 }, { 'code', 'Build code', REPORT_MAX, whole = true },
  }
  local first = { 'head', 'error', 'blocked', 'character', 'sheet', 'gear', 'talents', 'rotation', 'result', 'takenOff', 'worn', 'settings', 'stayed', 'item', 'options', 'speed', 'notes', 'code' }
  local LEAST = 30                                         -- a line with less room than this is left out

  -- { [part] = its line }, and the names of those without room, when all lines together may take `max` characters
  local BY = {}
  for i = 1, #LINES do BY[LINES[i][1]] = LINES[i] end
  local function fill(max)
    local made, out, left = {}, {}, max
    for i = 1, #first do
      local key = first[i]
      local L = BY[key]
      local room = math.min(L[3], left - 1)
      local ok, s = pcall(parts[key], math.max(room, LEAST))
      if not ok then s = cut(L[2] .. ': could not be made (' .. free(s) .. ')', 160) end
      if type(s) == 'string' and s ~= '' then
        if #s <= room or (not L.whole and room >= LEAST) then
          made[key] = cut(s, room)
          left = left - #made[key] - 1
        else out[#out + 1] = L[2] end
      end
    end
    return made, out, max - left
  end
  function WL.reportText()
    pcall(WL.noteNames)
    if not WL.char and not fighting() then pcall(WL.doReadCharacter, true) end   -- a character that was read stays as it is: it may be what is wrong
    local max, made, out, used, last = REPORT_MAX, nil, nil, nil, nil
    repeat                                                 -- the line about what is missing needs a place as well
      made, out, used = fill(max)
      last = #out > 0 and 'Left out: ' .. table.concat(out, ', ') .. ' (no room).' or nil
      max = last and REPORT_MAX - #last - 1 or REPORT_MAX
    until not last or used <= max
    local text = {}
    for i = 1, #LINES do text[#text + 1] = made[LINES[i][1]] end
    text[#text + 1] = last
    return table.concat(text, '\n')
  end
  WL.withoutNames = free

  -- An error of this session is kept for the next: many type /reload before they report it. The logout calls it. Its names
  -- are taken out first (the next session does not know them any more), then it is cut.
  function WL.keepError()
    pcall(WL.noteNames)
    local e = errorsNow()
    if e then WL.db.errorKept = { text = cut(e, 400), at = date and date('%Y-%m-%d %H:%M') or '', version = WL.VERSION, clean = true } end
  end
end

-- ---------------------------------------------------------------------------------------------------------------------
-- start-up and slash commands
-- ---------------------------------------------------------------------------------------------------------------------
WL.loginHooks, WL.logoutHooks = {}, {}                    -- other files add what they do at login / logout

-- The watcher: when the game blocks an action and names this addon (it says so through these two events, in combat
-- too, where it otherwise stays silent), it is noted with the action and the time (WarlockSimDB.blocked, the last 20)
-- and said once per action in chat. It only listens.
local blockedSaid = {}
local function noteBlocked(event, addon, action)
  if addon ~= ADDON or not WL.db then return end
  local list = type(WL.db.blocked) == 'table' and WL.db.blocked or {}
  WL.db.blocked = list
  table.insert(list, 1, { at = date and date('%Y-%m-%d %H:%M:%S') or '', event = event, action = WL.withoutNames(action), combat = (InCombatLockdown and InCombatLockdown()) and true or false, version = WL.VERSION })
  list[21] = nil
  if not blockedSaid[tostring(action)] then
    blockedSaid[tostring(action)] = true
    WL.print('|cffff6060The game blocked an action of this addon:|r ' .. tostring(action) .. '. It is noted for a bug report (/wsim blocked lists them).')
  end
end

local events = CreateFrame('Frame')
events:RegisterEvent('ADDON_LOADED')
events:RegisterEvent('PLAYER_LOGOUT')
events:RegisterEvent('PLAYER_LOGIN')
events:RegisterEvent('ADDON_ACTION_BLOCKED')
events:RegisterEvent('ADDON_ACTION_FORBIDDEN')
events:RegisterEvent('GROUP_ROSTER_UPDATE'); events:RegisterEvent('UNIT_NAME_UPDATE'); events:RegisterEvent('PLAYER_REGEN_ENABLED')   -- the names the bug report must not hold (WL.noteNames)
events:SetScript('OnEvent', function(_, event, name, extra)
  if event == 'ADDON_ACTION_BLOCKED' or event == 'ADDON_ACTION_FORBIDDEN' then noteBlocked(event, name, extra); return end
  if event == 'UNIT_NAME_UPDATE' and not (type(name) == 'string' and not (issecretvalue and issecretvalue(name)) and (name:find('^raid%d') or name:find('^party%d'))) then return end   -- only your group; the name of someone who just joined comes late
  if event == 'GROUP_ROSTER_UPDATE' or event == 'UNIT_NAME_UPDATE' or event == 'PLAYER_REGEN_ENABLED' then WL.noteNames(); return end
  if event == 'ADDON_LOADED' and name == ADDON then
    initDB()
    if #WL.ACTIONS_MISSING > 0 then WL.print('This copy does not know these priority actions of the sim yet: ' .. table.concat(WL.ACTIONS_MISSING, ', ')) end
  elseif event == 'PLAYER_LOGIN' then
    WL.loadConsumableItems()
    WL.noteNames()
    if WL.db and not WL.char then restoreCharacter() end
    if WL.db then readAfterUpdate() end
    for i = 1, #WL.loginHooks do WL.loginHooks[i]() end    -- the minimap button, the numbers on the character sheet
    if WL.db and WL.db.options.minimapHint then WL.print('v' .. WL.VERSION .. ' loaded. Type /wsim to open it.' .. (WL.itemClickText() and (' ' .. WL.itemClickText() .. ' an item to sim what it is worth to you.') or '')) end
  elseif event == 'PLAYER_LOGOUT' then
    if WL.db then WL.saveSettings(); WL.keepError() end
    for i = 1, #WL.logoutHooks do WL.logoutHooks[i]() end
  end
end)

-- ---------------------------------------------------------------------------------------------------------------------
-- what the addon costs (/wsim perf)
-- ---------------------------------------------------------------------------------------------------------------------
-- WL.perfWatch(part, frame, did) names a frame whose OnUpdate / OnEvent is work of the addon. That is all that happens while
-- nothing is measured: the frames keep their own functions, no check and no clock runs in them. For the 30 s of a
-- measurement each of these functions is put into one that takes the time around it, and afterwards the frame gets its
-- own back. Clicks (a button of the window, an item) and timers are not in it; the game's own count has them.
--   part: a key of PARTS, or a function that says it (the jobs: yours or background work);
--   did:  for an OnUpdate that mostly only waits for its turn: was this one a real look? (how often it ran)
do
  local PERF_S = 30
  local PARTS = { { 'sim', 'Sims' }, { 'back', 'Sims in the background (sheet, bags, loot rolls)' }, { 'helper', 'Helper bar' }, { 'sheet', 'Character sheet numbers' },
                  { 'history', 'History recording' }, { 'other', 'Window, item panel, other events' } }
  local watched, M, lastText = {}, nil, nil                 -- M: the measurement that runs
  local meter = CreateFrame('Frame')
  meter:Hide()
  local function hold(w, kind)
    local own = w.frame:GetScript(kind)
    if not own then return end
    local timed = function(...)
      if not M then return own(...) end
      local m, part = M, w.part
      if type(part) == 'function' then part = part() end
      local p = m.parts[part] or m.parts.other
      local outer = m.inner                                 -- one inside another counts for its own part only
      m.inner = 0
      local t0 = now()
      own(...)
      local ms = now() - t0
      p.ms = p.ms + ms - m.inner
      m.inner = outer + ms
      if kind ~= 'OnUpdate' or not w.did or w.did() then p.n = p.n + 1 end
    end
    w[kind] = { own = own, timed = timed }
    w.frame:SetScript(kind, timed)
  end
  local function letGo(w, kind)
    local h = w[kind]
    w[kind] = nil
    if h and w.frame:GetScript(kind) == h.timed then w.frame:SetScript(kind, h.own) end
  end
  function WL.perfWatch(part, frame, did)
    local w = { part = part, frame = frame, did = did }
    watched[#watched + 1] = w
    if M then hold(w, 'OnUpdate'); hold(w, 'OnEvent') end   -- made while it measures
  end
  -- The game's own count of what addons take, frame by frame, if it has it and it is switched on (never switched on here).
  local function gameMetric()
    if not (C_AddOnProfiler and C_AddOnProfiler.IsEnabled and C_AddOnProfiler.GetAddOnMetric) then return nil end
    local ok, on = pcall(C_AddOnProfiler.IsEnabled)
    local e = Enum and Enum.AddOnProfilerMetric
    return ok and on == true and type(e) == 'table' and e.LastTime or nil
  end
  local function addTo(g, fn, ...)
    local ok, v = pcall(fn, ...)
    if ok and type(v) == 'number' and not (issecretvalue and issecretvalue(v)) then g.sum, g.worst = g.sum + v, math.max(g.worst, v) end
  end
  local function ms(v) return v > 0 and v < 0.005 and 'under 0.01 ms' or string.format('%.2f ms', v) end
  local function report(m)
    local f, lines, idle = m.frames, {}, {}
    lines[1] = string.format('What the addon costs, measured for %.' .. (m.secs < 10 and 1 or 0) .. 'f s: %d frames, %.0f a second, the longest %.0f ms.', m.secs, f, f / m.secs, m.longest * 1000)
    lines[2] = string.format('All of it, without clicks and timers: %s a frame on average (%.1f%% of the frame), %s in its worst frame.', ms(m.sum / f), m.sum / (m.secs * 10), ms(m.worst))
    for i = 1, #PARTS do
      local p = m.parts[PARTS[i][1]]
      if p.n == 0 then idle[#idle + 1] = PARTS[i][2]
      else lines[#lines + 1] = string.format('%s: %s a frame, worst %s, ran %d time%s.', PARTS[i][2], ms(p.sum / f), ms(p.worst), p.n, p.n == 1 and '' or 's') end
    end
    if #idle > 0 then lines[#lines + 1] = 'Nothing ran: ' .. table.concat(idle, '; ') .. '.' end
    if m.game.sum > 0 then
      lines[#lines + 1] = string.format('Counted by the game: %s a frame, worst %s%s.', ms(m.game.sum / f), ms(m.game.worst),
        m.all.sum > 0 and string.format('; all addons together %s, worst %s', ms(m.all.sum / f), ms(m.all.worst)) or '')
    end
    if UpdateAddOnMemoryUsage and GetAddOnMemoryUsage then
      local ok, kb = pcall(function() UpdateAddOnMemoryUsage(); return GetAddOnMemoryUsage(ADDON) end)
      if ok and type(kb) == 'number' and kb > 0 then lines[#lines + 1] = string.format('Memory: %.1f MB.', kb / 1024) end
    end
    if m.parts.sim.n == 0 or m.parts.helper.n == 0 then lines[#lines + 1] = 'To see what a sim or the helper bar costs, sim something or fight with the bar on while it measures.' end
    return lines
  end
  local function stop()
    local m = M
    meter:Hide()
    for i = 1, #watched do letGo(watched[i], 'OnUpdate'); letGo(watched[i], 'OnEvent') end
    M = nil
    if m.frames == 0 or m.secs <= 0 then WL.print('Stopped before anything was measured.'); return end
    local lines = report(m)
    lastText = table.concat(lines, '\n')
    for i = 1, #lines do WL.print(lines[i]) end
  end
  meter:SetScript('OnUpdate', function(_, elapsed)          -- once a frame while it measures: the frame that ended is added up
    local m, all = M, 0
    m.inner = 0
    if not m.begun then                                     -- the frame it was started in was not seen from its beginning
      m.begun = true
      for _, p in pairs(m.parts) do p.ms, p.n = 0, 0 end
      return
    end
    for _, p in pairs(m.parts) do
      p.sum, p.worst, all = p.sum + p.ms, math.max(p.worst, p.ms), all + p.ms
      p.ms = 0
    end
    m.frames, m.secs, m.longest = m.frames + 1, m.secs + (elapsed or 0), math.max(m.longest, elapsed or 0)
    m.sum, m.worst = m.sum + all, math.max(m.worst, all)
    if m.metric then
      addTo(m.game, C_AddOnProfiler.GetAddOnMetric, ADDON, m.metric)
      if C_AddOnProfiler.GetOverallMetric then addTo(m.all, C_AddOnProfiler.GetOverallMetric, m.metric) end
    end
    if m.secs >= PERF_S then stop() end
  end)
  -- Starts a measurement; while one runs: ends it now. Returns true when it was started.
  function WL.perf()
    if M then stop(); return false end
    M = { parts = {}, inner = 0, frames = 0, secs = 0, longest = 0, sum = 0, worst = 0, game = { sum = 0, worst = 0 }, all = { sum = 0, worst = 0 }, metric = gameMetric() }
    for i = 1, #PARTS do M.parts[PARTS[i][1]] = { ms = 0, sum = 0, worst = 0, n = 0 } end
    for i = 1, #watched do hold(watched[i], 'OnUpdate'); hold(watched[i], 'OnEvent') end
    meter:Show()
    WL.print(string.format('Measuring for %d s what the addon costs. Fight or sim something now; /wsim perf again ends it earlier.', PERF_S))
    return true
  end
  -- The last result as plain lines (one text, "\n" between them, no colour codes), or nil: none made since the game started or /reload.
  function WL.perfText() return lastText end

  WL.perfWatch(function() return job and ((job.background or job.low) and 'back' or 'sim') or 'other' end, driver, function() return pace.lastSim ~= 0 end)   -- a job that waits is only looked at
  WL.perfWatch('other', events)
end

SLASH_WARLOCKSIM1, SLASH_WARLOCKSIM2 = '/wsim', '/warlocksim'
SlashCmdList['WARLOCKSIM'] = function(msg)
  msg = string.lower(strtrim and strtrim(msg or '') or (msg or ''))
  if msg == 'test' then
    local ok, res = WL.selfTest()
    if type(res) ~= 'table' then WL.print(tostring(res)); return end
    WL.print(string.format('Self-test: %s - %d of %d fights match the DPS sim exactly; %.0f ms a fight.', ok and '|cff40ff40passed|r' or '|cffff4040FAILED|r', res.fights - res.bad, res.fights, res.msPerFight))
    if not ok then for i = 1, #res.lines do if res.lines[i]:find('DIFFERENT') then WL.print(res.lines[i]) end end end
  elseif msg == 'dump' then
    WL.dump()
    WL.print('Saved what the game returned. Type /reload (or log out) so it is written to the settings file.')
  elseif msg == 'report' then
    WL.showReport()
  elseif msg == 'read' then
    local ch, err = WL.doReadCharacter()
    WL.print(ch and ('Read ' .. tostring(ch.name) .. ': ' .. WL.talentSplit(ch.talents) .. ', ' .. tostring(ch.sheet.sp) .. ' spell power.') or err)
    if WL.refresh then WL.refresh() end
  elseif msg == 'stop' then
    WL.cancelJob()
  elseif msg == 'blocked' then
    local list = type(WL.db.blocked) == 'table' and WL.db.blocked or {}
    if #list == 0 then WL.print('The game has not blocked anything of this addon.') end
    for i = 1, #list do local b = list[i]; WL.print(string.format('%s  %s  %s%s (v%s)', b.at, b.event == 'ADDON_ACTION_FORBIDDEN' and 'forbidden' or 'blocked', b.action, b.combat and ', in combat' or '', tostring(b.version))) end
  elseif msg == 'perf' then
    WL.perf()
  elseif msg == 'minimap' then
    WL.db.options.minimapButton = not WL.db.options.minimapButton
    if WL.updateMinimapButton then WL.updateMinimapButton() end
    WL.print('Minimap button ' .. (WL.db.options.minimapButton and 'shown.' or 'hidden. /wsim minimap brings it back.'))
    if WL.refresh then WL.refresh() end
  elseif msg == 'helper' or msg == 'helper on' or msg == 'helper off' then
    local on = WL.helper.toggle(msg == 'helper' and nil or msg == 'helper on')
    WL.print(on and (WL.helper.everywhere() and 'Helper on: in every fight a bar shows what the sim would cast next and the time to kill. /wsim helper move places the bar.' or 'Helper on: on raid bosses a bar shows what the sim would cast next and the time to kill. /wsim helper move places the bar.') or 'Helper off.')
    if WL.refresh then WL.refresh() end
  elseif msg == 'helper move' then
    WL.print(WL.helper.toggleMove() and 'Drag the helper bar where you want it, then type /wsim helper move again.' or 'Helper bar placed.')
  elseif msg == 'help' or msg == '?' then
    WL.print('/wsim - open or close the window  |  /wsim read - read your character  |  /wsim minimap - show or hide the minimap button  |  /wsim helper - the helper bar on or off (/wsim helper move places it)  |  /wsim test - check the maths against the DPS sim  |  /wsim report - a bug report to paste into Discord  |  /wsim dump - save what the game returned (for bug reports)  |  /wsim stop - stop a running sim  |  /wsim blocked - actions of this addon the game blocked  |  /wsim perf - measure for 30 s what the addon costs')
  else
    if WL.toggleWindow then WL.toggleWindow() end
  end
end
