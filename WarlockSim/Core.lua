-- What ties the parts together inside the game: saved settings, the jobs that run fights a little every frame so the
-- game never freezes, the slash commands, the self-test and the diagnostic dump.
local ADDON, WL = ...
if WL.notWarlock then return end   -- not a Warlock: nothing of the addon loads (Class.lua)

WL.VERSION = '0.19.27'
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
                          itemClick = 'shift-right', itemClickDefault = 2, itemFights = 150, sheetNumbers = true, sheetItems = true, minimapButton = true, minimapAngle = 200, stopEarly = true, gearBags = false, helper = false, helperWhere = 'all', whatifOwn = true }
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

local function initDB()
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
  WL.db = db
  WL.cfg = WL.newConfig()
  if type(db.settings) == 'table' then pcall(WL.applySettings, WL.cfg, copy(db.settings)) end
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
function WL.saveSettings() if WL.db then WL.db.settings = copy(WL.settingsSnapshot(WL.cfg)) end end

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
-- rotation picked from one of them; the removed one, if picked, goes back to the closest ready build.
function WL.removeImportedBuild(slot)
  if not WL.db.builds[slot] then return nil end
  local picked = WL.db.options.template
  table.remove(WL.db.builds, slot)
  WL.loadImported()
  local n = type(picked) == 'string' and tonumber(picked:match('^import(%d+)$'))
  if n == slot then WL.db.options.template = nil elseif n and n > slot then WL.db.options.template = 'import' .. (n - 1) end
  return true
end

-- The website's presets for buffs, boss debuffs and consumables (WL.BUFF_PRESETS, from its page code): tick exactly
-- what the preset lists. Your gear, the fight and the counts of Innervate / Power Infusion stay.
local PRESET_GROUPS = { 'buffs', 'debuffs', 'consumables' }
-- "None" (Xn, 2026-12-18: "i will add a 'none' button for buffs and cons"): nothing ticked at all, the addon's own preset
-- next to the website's (not in WL.BUFF_PRESETS, which is generated).
WL.PRESET_NONE = { key = 'none', name = 'None', buffs = {}, debuffs = {}, consumables = {},
  tip = 'No raid buffs, no boss debuffs, no consumables: only your character as it is (what was on you when you were read stays in your numbers).' }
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

-- ---------------------------------------------------------------------------------------------------------------------
-- the character as the sim plays it
-- ---------------------------------------------------------------------------------------------------------------------
function WL.raceKey() return (WL.char and WL.char.raceKey) or WL.db.options.race or 'human' end

-- What the consumables that were on you when you were read (ch.cons; they are in your numbers) mean for the ones ticked in
-- `base`. Returns on = { key = true }: to switch on (your numbers are without them: ch.state.consumables); off = { key =
-- true }: to switch off, as one of its kind is in your numbers; and of those the ticked ones, as lists of keys: the same
-- one was on you; another of its kind was.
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
    if c and mine[k] and st[k] == true then on[k] = true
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
-- What is kept per character between sessions (WarlockSimDB.chars["Name-Realm"]): the character as last read and the
-- numbers on the character sheet, so both are there at once after a /reload or a login.
function WL.charKey()
  local ok, name, realm = pcall(function() return UnitName('player'), GetRealmName() end)
  if not ok or type(name) ~= 'string' or (issecretvalue and issecretvalue(name)) then return nil end
  return name .. '-' .. tostring(realm)
end
function WL.charStore(create)
  local key = WL.db and WL.charKey()
  if not key then return nil end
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
  keep.simCommit = WL.SIM_COMMIT                                       -- the rules it was read under
  e.char = copy(keep)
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
-- have changed with that patch, so it is read again.
local function restoreCharacter()
  local e = WL.charStore(false)
  if not (e and type(e.char) == 'table' and e.char.class == 'WARLOCK' and type(e.char.sheet) == 'table' and type(e.char.state) == 'table') then return end
  if e.char.simCommit ~= WL.SIM_COMMIT then e.char = nil; return end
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
function WL.doReadCharacter()
  local ch, err = WL.readCharacter()
  if not ch then return nil, err end
  ch.gear = WL.gearFromSheet(ch.sheet, ch.state, ch.worn)
  WL.char = ch
  saveCharacter(ch)
  return ch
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
function WL.jobRunning() return job ~= nil and not job.background and not waits(job) end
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
local function startJob(label, total, fn, background, wait)
  if job then
    local old = job
    local gives = (not background and (old.background or old.wait ~= nil)) or (not old.background and waits(old))
    if not gives then return false end
    job = nil
    if not old.background and WL.onJobDropped then WL.onJobDropped(old.label) end
  end
  local j = { label = label, total = total, done = 0, started = now(), cpu = 0, result = {}, background = background and true or false,
              wait = type(wait) == 'function' and wait or nil }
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
  for i = 0, n - 1 do
    local seed, dur = WL.fightParams(cfgA, i)
    local a = WL.simulateOnce(build, race, cfgA, { stats = stA, table = tA, seed = seed, duration = dur })
    local b = WL.simulateOnce(build, race, cfgB, { stats = stB, table = tB, seed = seed, duration = dur })
    for _, pair in ipairs({ { A, a }, { B, b } }) do
      local side, r = pair[1], pair[2]
      side.dpsList[i + 1] = r.dps; side.dur = side.dur + r.duration
      for k, row in pairs(r.bySpell) do side.bySpell[k] = side.bySpell[k] or { dmg = 0 }; side.bySpell[k].dmg = side.bySpell[k].dmg + row.dmg end
    end
    played = i + 1
    if onFight then onFight(); onFight() end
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
  if job and not job.background then return false end      -- a sim of yours is running; background work does not matter here
  local r = {}
  for k, v in pairs(result) do r[k] = v end
  r.remembered = true
  if notes then r.notes = notes end                        -- the sentences of now: the numbers do not decide all of them
  if WL.onJobEnd then WL.onJobEnd(r) end
  return true
end
function WL.simBuild(build, raceKey, cfg, label, notes)
  local n, weights = fights(), WL.db.options.weights
  local keys = WL.weightKeysFor(WL.STAT_WEIGHT_KEYS, raceKey)   -- sim v281: Stamina too for Undead (Touch of the Grave)
  local key = 'single|' .. n .. '|' .. tostring(WL.stopEarly()) .. '|' .. raceKey .. '|' .. tostring(weights) .. '|' .. WL.encodeBuild(build) .. WL.jsonEncode(WL.settingsSnapshot(cfg)) .. WL.fxKey(cfg)
  local known = recall(key)
  if known then return answerFromMemory(known, notes) end
  return startJob(label, n * (weights and (1 + #keys) or 1), function(j)
    local function onFight() j.done = j.done + 1 end
    local res = WL.simulate(build, raceKey, cfg, { iterations = n, onFight = onFight, stop = WL.singleStop() })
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
        -- on its own once exact enough (2% of the difference - the steps are big, +100 spell power, +2% hit... - or 0.25 DPS)
        local c = copy(cfg)
        c.extra = c.extra or {}
        c.extra[keys[i]] = (c.extra[keys[i]] or 0) + cfg.weightDeltas[keys[i]]
        local r = WL.simulate(build, raceKey, c, { iterations = #res.dpsList, onFight = onFight, stop = WL.pairedStop(res.dpsList, 0.02, 0.25) })
        by[keys[i]] = res.dps + WL.pairedDiff(res.dpsList, r.dpsList)
      end
      j.result.weights = WL.combineWeights(cfg, res.dps, by)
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
  local key = 'whatif|' .. n .. '|' .. tostring(WL.stopEarly()) .. '|' .. race .. '|' .. table.concat(parts, ',') .. '|' .. WL.encodeBuild(build) .. WL.jsonEncode(WL.settingsSnapshot(cfg)) .. WL.fxKey(cfg)
  local known = recall(key)
  if known then return answerFromMemory(known, notes) end
  return startJob('What if', 2 * n, function(j)
    local function onFight() j.done = j.done + 1 end
    local base, res = WL.pairedRun(build, race, cfg, changed, n, onFight)
    local r = j.result
    r.kind, r.base, r.res, r.build, r.race, r.delta, r.notes = 'whatif', base, res, build, race, d, notes
    r.diff, r.err = WL.pairedDiff(base.dpsList, res.dpsList)
    remember(key, r)
  end)
end
-- Every ready build (and your character, if read) with your numbers: result = { kind = 'rank', rows = { { build, res }, ... } }.
function WL.simRanking()
  -- your gear as it is right now (not possible in combat, and not for another class: then what was read last, or the settings' numbers)
  if not (InCombatLockdown and InCombatLockdown()) then WL.doReadCharacter() end
  local n, race, cfg = fights(), WL.raceKey(), WL.characterConfig()
  local list = {}
  local mine = WL.char and WL.characterBuildNow()
  if mine and #WL.validateBuild(mine, true) == 0 then list[#list + 1] = mine end
  local tpls = WL.templates()
  for i = 1, #tpls do list[#list + 1] = tpls[i] end
  local key = 'rank|' .. n .. '|' .. tostring(WL.stopEarly()) .. '|' .. race .. '|' .. WL.jsonEncode(WL.settingsSnapshot(cfg)) .. WL.fxKey(cfg)
  for i = 1, #list do key = key .. '|' .. WL.encodeBuild(list[i]) end
  local known = recall(key)
  if known then return answerFromMemory(known) end
  return startJob(#list .. ' builds', n * #list, function(j)
    local rows = {}
    j.result.kind, j.result.rows, j.result.race = 'rank', rows, race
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
-- self-test: a few fights whose exact damage is known from the DPS sim (Expected.lua, written by tools/gen-expected.js)
-- ---------------------------------------------------------------------------------------------------------------------
function WL.selfTest()
  local exp = WL.EXPECTED
  if not exp then return false, 'No expected values in this copy.' end
  if job and job.background then job = nil; driver:Hide() end   -- background work gives way
  if job then return false, 'A sim is running - wait for it or type /wsim stop first.' end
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
  table.insert(list, 1, { at = date and date('%Y-%m-%d %H:%M:%S') or '', event = event, action = tostring(action), combat = (InCombatLockdown and InCombatLockdown()) and true or false, version = WL.VERSION })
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
events:SetScript('OnEvent', function(_, event, name, extra)
  if event == 'ADDON_ACTION_BLOCKED' or event == 'ADDON_ACTION_FORBIDDEN' then noteBlocked(event, name, extra); return end
  if event == 'ADDON_LOADED' and name == ADDON then
    initDB()
    if #WL.ACTIONS_MISSING > 0 then WL.print('This copy does not know these priority actions of the sim yet: ' .. table.concat(WL.ACTIONS_MISSING, ', ')) end
  elseif event == 'PLAYER_LOGIN' then
    WL.loadConsumableItems()
    if WL.db and not WL.char then restoreCharacter() end
    for i = 1, #WL.loginHooks do WL.loginHooks[i]() end    -- the minimap button, the numbers on the character sheet
    if WL.db and WL.db.options.minimapHint then WL.print('v' .. WL.VERSION .. ' loaded. Type /wsim to open it.' .. (WL.itemClickText() and (' ' .. WL.itemClickText() .. ' an item to sim what it is worth to you.') or '')) end
  elseif event == 'PLAYER_LOGOUT' then
    if WL.db then WL.saveSettings() end
    for i = 1, #WL.logoutHooks do WL.logoutHooks[i]() end
  end
end)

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
    WL.print('/wsim - open or close the window  |  /wsim read - read your character  |  /wsim minimap - show or hide the minimap button  |  /wsim helper - the helper bar on or off (/wsim helper move places it)  |  /wsim test - check the maths against the DPS sim  |  /wsim dump - save what the game returned (for bug reports)  |  /wsim stop - stop a running sim  |  /wsim blocked - actions of this addon the game blocked')
  else
    if WL.toggleWindow then WL.toggleWindow() end
  end
end
