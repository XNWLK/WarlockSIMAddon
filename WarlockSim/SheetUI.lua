-- Numbers on the character sheet: over every item you wear, what that item is worth in DPS (your character as it is
-- against your character with that slot empty), and over your character the DPS it sims at.
-- They are worked out in the background the first time the sheet is opened with a given set of items, talents and sim
-- settings, one item after the other, and kept until one of those changes. The work is only fed while the sheet is
-- open and you are not fighting (WL.backgroundWait, Core.lua); otherwise it rests and keeps its place.
-- The texts live on a frame of the addon's own that is a child of the character sheet (so it shows and hides with it)
-- and are only anchored to the game's item slots. A small "sim: on / off" button of the addon's own, also a child of the
-- sheet, turns them on and off. Nothing of the game's is changed or hooked.
-- Cheap while nothing happens: the watcher is a child of the sheet too, so it only runs while the sheet is open; what
-- decides the numbers (the key) is only made again when something it is made of can have changed.
local ADDON, WL = ...
if WL.notWarlock then return end   -- not a Warlock: nothing of the addon loads (Class.lua)
local copy = WL.copy

local function isSecret(v) return issecretvalue ~= nil and issecretvalue(v) or false end
local function try(f, ...)
  if type(f) ~= 'function' then return nil end
  local ok, a, b = pcall(f, ...)
  if not ok or isSecret(a) then return nil end
  return a, b
end

-- the character sheet's slots that can hold something the sim counts (shirt, tabard and ammunition are left out)
local SLOT_NAMES = { 'Head', 'Neck', 'Shoulder', 'Back', 'Chest', 'Wrist', 'Hands', 'Waist', 'Legs', 'Feet', 'Finger0', 'Finger1',
                     'Trinket0', 'Trinket1', 'MainHand', 'SecondaryHand', 'Ranged' }
local overlay, total, sub, toggle
local labels = {}                                         -- inventory slot number -> its text
local slots = {}                                          -- list of { id, button }
-- worth[slot] = { link, dps, err } for the items of `key`; pet / sacrifice: the demon out and the one sacrificed that
-- the numbers were worked out with (only where the demon is taken from the game, not set by hand)
-- prev: the numbers before the last change, shown in grey until the new ones are worked out
local state = { key = nil, base = nil, worth = {} }
local failedKey                                           -- a set of items that could not be simmed (no retry until something changes)
local since, lastRead = 0, 0                              -- the watcher's clock; when the character was last read while waiting for the demon
local links, linkPart = {}, nil                           -- the link worn in each of `slots` ('-': nothing), all of them joined
local made = {}                                           -- the key's other parts, by kind ('as' / 'away'): { tail, from = what it was made of, links, key }
local gen, builtAt = 0, -1e9                              -- gen: counts what can change the key (events, the sheet opened); when its parts were last made
local REMAKE = 5                                          -- seconds: the key's parts are made again at least this often (a change no event tells)

local function enabled() return WL.db ~= nil and WL.db.options.sheetNumbers ~= false end
-- the numbers over each item (Xn, 2026-11-21: a setting to turn them off): off = only the total over your character,
-- and no fights are played for the items
local function itemsOn() return WL.db ~= nil and WL.db.options.sheetItems ~= false end
-- a sim of yours, or one that only gives way to yours (your bags, a loot roll): this work comes after both
local function busy() return WL.jobRunning() or WL.jobGivesWay() ~= nil end
local function inCombat() return InCombatLockdown and InCombatLockdown() and true or false end
local function sheetOpen() return PaperDollFrame ~= nil and PaperDollFrame.IsVisible ~= nil and PaperDollFrame:IsVisible() and true or false end

-- The background work rests while the sheet is closed and while you fight. Switched off (also from the Items page while
-- the sheet is closed), it is dropped.
WL.backgroundWait = function()
  if not enabled() then WL.cancelBackground(); return true end
  return inCombat() or not sheetOpen()
end
-- a text only set when it changed (the numbers are looked at every 0.3 s while the sheet is open)
local function setText(fs, t) if fs.wlText ~= t then fs.wlText = t; fs:SetText(t) end end

local function syncToggle()
  if not toggle then return end
  setText(toggle.text, enabled() and 'sim: on' or 'sim: off')
end
local function toggleTip(self)
  if not GameTooltip then return end
  GameTooltip:SetOwner(self, 'ANCHOR_RIGHT')
  GameTooltip:SetText('Numbers on your character sheet', 1, 0.82, 0)
  GameTooltip:AddLine('Above the weapons the DPS your character sims at, over each item the DPS it is worth to you. ' ..
    'Worked out a little at a time, only while this sheet is open and you are not fighting, and again when your items, ' ..
    'talents or the sim\'s settings change.', 1, 1, 1, true)
  GameTooltip:AddLine(enabled() and 'Click to turn them off.' or 'Click to turn them on.', 0.25, 1, 0.25)
  GameTooltip:AddLine('Also on the Items page of the Xn\'s Warlock Sim window.', 0.7, 0.7, 0.7, true)
  GameTooltip:Show()
end

local function create()
  if overlay or not PaperDollFrame or inCombat() then return overlay ~= nil end
  overlay = CreateFrame('Frame', nil, PaperDollFrame)
  overlay:SetAllPoints(PaperDollFrame)
  local level = (PaperDollItemsFrame and PaperDollItemsFrame.GetFrameLevel and PaperDollItemsFrame:GetFrameLevel()) or (PaperDollFrame.GetFrameLevel and PaperDollFrame:GetFrameLevel()) or 0
  if type(level) ~= 'number' then level = 0 end
  overlay:SetFrameLevel(level + 50)                       -- above the item slots
  for i = 1, #SLOT_NAMES do
    local button = _G['Character' .. SLOT_NAMES[i] .. 'Slot']
    local id = button and button.GetID and try(button.GetID, button)
    if type(id) == 'number' and id > 0 then
      local fs = overlay:CreateFontString(nil, 'OVERLAY', 'NumberFontNormal')
      fs:SetPoint('BOTTOM', button, 'BOTTOM', 0, 1)
      fs:SetJustifyH('CENTER')
      labels[id] = fs
      slots[#slots + 1] = { id = id, button = button }
    end
  end
  -- right above the weapon slots (the middle one of the row), under your character
  local weapon = _G.CharacterSecondaryHandSlot or _G.CharacterMainHandSlot
  sub = overlay:CreateFontString(nil, 'OVERLAY', 'GameFontDisableSmall')
  if weapon then sub:SetPoint('BOTTOM', weapon, 'TOP', 0, 5)
  else sub:SetPoint('BOTTOM', CharacterModelScene or PaperDollFrame, 'BOTTOM', 0, 6) end
  total = overlay:CreateFontString(nil, 'OVERLAY', 'GameFontNormalLarge')
  total:SetPoint('BOTTOM', sub, 'TOP', 0, 1)
  -- the on / off button: right of the total, at a fixed place. Its own frame on the sheet, not on the numbers' frame,
  -- so that it stays there (and can turn them on again) while they are off.
  toggle = CreateFrame('Button', nil, PaperDollFrame)
  toggle:SetFrameLevel(level + 51)
  toggle:SetSize(46, 14)
  if weapon then toggle:SetPoint('LEFT', weapon, 'TOP', 44, 25)
  else toggle:SetPoint('BOTTOMRIGHT', CharacterModelScene or PaperDollFrame, 'BOTTOMRIGHT', -4, 6) end
  toggle.text = toggle:CreateFontString(nil, 'OVERLAY', 'GameFontDisableSmall')
  toggle.text:SetPoint('LEFT', toggle, 'LEFT', 0, 0)
  toggle.text:SetJustifyH('LEFT')
  toggle:SetScript('OnClick', function(self)
    if not WL.db then return end
    WL.db.options.sheetNumbers = not enabled()
    if not enabled() then overlay:Hide(); WL.cancelBackground() end
    since = 1                                             -- the watcher looks again at the next frame
    syncToggle()
    if WL.refresh then WL.refresh() end                   -- the boxes on the Items page, and the settings saved
    toggleTip(self)                                       -- the mouse is on it: the tip with the new state
  end)
  toggle:SetScript('OnEnter', function(self) self.text:SetTextColor(1, 1, 1); toggleTip(self) end)
  toggle:SetScript('OnLeave', function(self) self.text:SetTextColor(0.5, 0.5, 0.5); if GameTooltip then GameTooltip:Hide() end end)
  syncToggle()
  return true
end

-- Your demon is not out and no sacrificed demon's buff is on you (it died, you died, you sent it away), while the numbers
-- shown were worked out with one: that is a moment, not how you play. The key is then made as if that demon were there,
-- so nothing is simmed again for it and the numbers for your usual setup stay; with the demon back the key is the same as
-- before. Only if something else changes as well is the work done again as you are. A player who plays without a demon
-- has no numbers from a demon setup, so nothing is held back for them.
local function demonAway()
  local ch = WL.char
  return ch ~= nil and not ch.pet and not ch.sacrifice and (state.pet ~= nil or state.sacrifice ~= nil)
end

-- The items you wear, read once per look.
local function readLinks()
  local changed = false
  for i = 1, #slots do
    local link = try(GetInventoryItemLink, 'player', slots[i].id)
    if type(link) ~= 'string' then link = '-' end
    if links[i] ~= link then links[i] = link; changed = true end
  end
  if changed or not linkPart then linkPart = table.concat(links, '\1') end
end
-- An event that can change the key (items, talents, demon, spells), or the sheet opened: its parts are made again.
local function keyDirty() gen = gen + 1 end
-- What the key's parts were made of, all cheap to compare: tables by identity (a new read of your character, a new
-- config, new saved settings - WL.saveSettings makes a new table each time) and the options the key depends on.
local function sameFrom(f, away)
  local o = WL.db.options
  return f.gen == gen and f.char == WL.char and f.cfg == WL.cfg and f.settings == WL.db.settings and f.away == away
    and f.pet == (away and state.pet or nil) and f.sac == (away and state.sacrifice or nil)
    and f.template == o.template and f.opet == o.pet and f.osac == o.sacrifice and f.stone == o.stone
    and f.fights == WL.itemFights() and f.stop == WL.stopEarly()
end
-- What decides the numbers: the items you wear, your talents / demon / priority list, and the sim's settings.
-- Not the numbers read off the character sheet themselves: they move with every buff, and the worth of an item hardly does.
-- asYouAre: the key of the character as read, without the demon of the numbers standing in (above).
-- The items are compared one by one at every look. The rest (a build code and the settings as text, some 30 KB of work)
-- is only made again when something it is made of changed, after an event that can change it, when the sheet is opened,
-- and at least every REMAKE seconds. The text is the same as before (keys kept over a reload stay valid).
local function currentKey(asYouAre)
  readLinks()
  if not WL.char then return linkPart end
  local away = (not asYouAre) and demonAway() or false
  local kind = away and 'away' or 'as'
  local t = GetTime and GetTime() or 0
  if t - builtAt >= REMAKE or t < builtAt then keyDirty(); builtAt = t end
  local m = made[kind]
  if not (m and sameFrom(m.from, away)) then
    local ch, o = WL.char, WL.db.options
    if away then
      ch = {}
      for k, v in pairs(WL.char) do ch[k] = v end
      ch.pet, ch.sacrifice = state.pet, state.sacrifice
    end
    local parts = {}
    local build = WL.characterBuildNow(ch)
    if build then parts[#parts + 1] = WL.encodeBuild(build) end
    local snap = copy(WL.settingsSnapshot(WL.cfg))
    snap.gear = nil
    parts[#parts + 1] = WL.jsonEncode(snap)
    -- a ticked consumable that is on you changes nothing (it is in your numbers instead); one that is not added because another
    -- of its kind is on you does
    local _, _, _, other = WL.consumablesRead(WL.char, WL.cfg)
    parts[#parts + 1] = 'on you:' .. table.concat(other, ',')
    parts[#parts + 1] = tostring(o.stone) .. tostring(WL.itemFights()) .. tostring(WL.stopEarly()) .. WL.SIM_COMMIT .. WL.VERSION   -- new game rules, a new version of the addon: work them out again
    m = { tail = table.concat(parts, '\1'),
          from = { gen = gen, char = WL.char, cfg = WL.cfg, settings = WL.db.settings, away = away, pet = away and state.pet or nil,
                   sac = away and state.sacrifice or nil, template = o.template, opet = o.pet, osac = o.sacrifice, stone = o.stone,
                   fights = WL.itemFights(), stop = WL.stopEarly() } }
    made[kind] = m
    builtAt = t
    WL.sheetKeyBuilds = (WL.sheetKeyBuilds or 0) + 1      -- for the checks: how often the key's parts were made
  end
  if m.links ~= linkPart then m.links, m.key = linkPart, linkPart .. '\1' .. m.tail end
  return m.key
end

local function short(v)
  if v < 0.05 and v > -0.05 then return '0' end
  if v >= 9.95 or v <= -9.95 then return string.format('%.0f', v) end
  return string.format('%.1f', v)
end
local GREY = '|cff999999'
-- green: worth something; grey: nothing the sim counts, or less than the margin of the run (and a number of before: grey)
local function worthText(w, old)
  if math.abs(w.dps) <= math.max(w.err or 0, 0.05) then return GREY .. short(math.max(0, w.dps)) .. '|r' end
  return (old and GREY or '|cff40ff40') .. short(w.dps) .. '|r'
end
-- The numbers from before the last change (other items, talents or settings) while the new ones are worked out: the
-- state's own while it is not the one of now, else the ones kept when the work for now began (state.prev).
local function oldWorth(fresh, id)
  local w = (not fresh) and state.worth[id] or nil
  if not w and state.prev then w = state.prev.worth[id] end
  return w
end
local function oldBase(fresh) return ((not fresh) and state.base) or (state.prev and state.prev.base) or nil end
-- Uses the links read by the currentKey of the same look.
local function show(key)
  if not overlay then return end
  local fresh, busy = state.key == key, WL.backgroundRunning()
  local stale = busy or not fresh                          -- the numbers of now are still to come
  local failed, on = key == failedKey, itemsOn()
  for i = 1, #slots do
    local id = slots[i].id
    local fs, w, link = labels[id], state.worth[id], links[i]
    local text = ''
    if link == '-' or link == nil or not on then text = ''
    elseif fresh and w and w.link == link then text = worthText(w)
    else
      -- its number from before in grey while the new one is worked out; an item put on since: ".."
      local old = (not failed) and oldWorth(fresh, id) or nil
      if old and old.link == link and type(old.dps) == 'number' then text = worthText(old, true)
      elseif stale or not (failed or WL.itemLoaded(link)) then text = GREY .. '..|r' end   -- also an item the game has not loaded yet
    end
    setText(fs, text)
  end
  if fresh and state.base then
    setText(total, string.format('|cffffd100%.0f DPS|r', state.base))
    setText(sub, ((WL.char and (WL.char.level or 60) < 60) and 'level 60 sim' or 'sim') .. (demonAway() and ' with your demon, ' or ', ') .. (state.n or 0) .. ' fights')
    return
  end
  local old = (not failed) and stale and oldBase(fresh) or nil
  if old then setText(total, string.format(GREY .. '%.0f DPS|r', old)); setText(sub, inCombat() and 'new numbers after the fight' or 'simming the new numbers')
  elseif busy then setText(total, GREY .. '...|r'); setText(sub, inCombat() and 'after the fight' or 'simming')
  else setText(total, ''); setText(sub, '') end
end

-- The background work: the DPS as you are, then every worn item against an empty slot. Each finished number is kept at
-- once, so work that has to give way to a sim you start loses only the item it was on.
local function start(key)
  if not inCombat() then WL.doReadCharacter() end          -- your numbers as they are now (not in combat: then the last read)
  if not WL.char then failedKey = key; return false end    -- not a Warlock, or nothing could be read: no retry until the items change
  key = currentKey(true)                                   -- the read may have been the first: the key now holds talents and settings
  local build = WL.characterBuildNow()
  if not build or #WL.validateBuild(build, true) > 0 then failedKey = key; return false end
  local cfg, race, n = WL.characterConfig(), WL.raceKey(), WL.itemFights()
  if state.key ~= key then
    local o, old = WL.db.options, state
    -- the numbers of before stay on the sheet in grey until the new ones are there (those of the state before it too, if
    -- that one was not finished)
    local prev = { base = old.base or (old.prev and old.prev.base), worth = {} }
    for id, w in pairs(old.prev and old.prev.worth or {}) do prev.worth[id] = w end
    for id, w in pairs(old.worth or {}) do prev.worth[id] = w end
    state = { key = key, base = nil, baseRes = nil, worth = {}, n = n, prev = prev,
              pet = o.pet == 'auto' and WL.char.pet or nil, sacrifice = o.sacrifice == 'auto' and WL.char.sacrifice or nil }
  end
  -- the items still to do: the ones put on since the numbers of before first (their slot shows ".." until then), then the rest
  local todo, rest = {}, {}
  for i = 1, itemsOn() and #slots or 0 do
    local id, link = slots[i].id, links[i]
    if link ~= '-' and not (state.worth[id] and state.worth[id].link == link) and WL.itemLoaded(link) then
      local had = state.prev and state.prev.worth[id]
      local list = (had and had.link == link) and rest or todo
      list[#list + 1] = { id = id, link = link }
    end
  end
  for i = 1, #rest do todo[#todo + 1] = rest[i] end
  if state.base and #todo == 0 then return false end
  local st = state
  -- the run as you are is the same run as the item sims' (ItemUI.lua): same build, settings, race and fights, so one is
  -- enough for both
  local runKey = WL.baseRunKey and WL.baseRunKey(build, cfg, race, n)
  -- an item that came late (the game was still loading it): your numbers may be others by now (a flask, a proc), and it is
  -- only compared with a run at the same ones. What the items before it are worth was measured each against its own base: it stays.
  if st.baseKey ~= runKey then st.baseRes = nil end
  st.baseKey = runKey
  local shared = not st.baseRes and runKey and WL.sharedBaseRun(runKey)
  return WL.startJob('Character sheet', n * (#todo + ((st.baseRes or shared) and 0 or 1)), function()
    if not st.baseRes then
      st.baseRes = runKey and WL.sharedBaseRun(runKey)
      if not st.baseRes then
        st.baseRes = WL.simulate(build, race, cfg, { iterations = n })
        if runKey then WL.keepBaseRun(runKey, st.baseRes) end
      end
      st.base = st.baseRes.dps
    end
    local base = st.baseRes
    for i = 1, #todo do
      local t = todo[i]
      local item = WL.readItemInfo(t.link)
      local gear, delta = WL.gearWithSwap(cfg.gear, {}, { item.stats }, cfg)
      local any = false
      for _, v in pairs(delta) do if v ~= 0 then any = true end end
      local gb, fxSwap, worn = nil, false, WL.char and WL.char.worn
      if worn then
        local w = WL.wornSwap(worn, t.id, nil)                -- without it: its effect goes with it, whatever slot it is in
        fxSwap, gb = true, WL.wornGearBuilder(w)
        local set = type(worn.items) == 'table' and WL.setChange(worn.items, w.items) or nil
        if set then                                          -- a set piece: the set bonus it keeps up counts with it
          gear = WL.gearWithSwap(gear, set.gain, { set.lose }, cfg)
          any = true
        elseif item.hp5 or #WL.wornEffectNames(w) ~= #WL.wornEffectNames(worn) then any = true end   -- no stats, but an effect
      end
      if not any then
        st.worth[t.id] = { link = t.link, dps = 0, err = 0 }   -- nothing on it that the sim counts: no need to play fights
      else
        local c = copy(cfg)
        c.gear = gear
        if fxSwap then c.gearBuilder = gb end
        -- the same fights as the run as you are; stops once the item's worth is exact enough
        local r = WL.simulate(build, race, c, { iterations = n, stop = WL.pairedStop(base.dpsList) })
        local diff, err = WL.pairedDiff(base.dpsList, r.dpsList)
        st.worth[t.id] = { link = t.link, dps = -diff, err = err }
      end
    end
  end, true)
end
WL.onBackgroundEnd = function(ok, err)
  if not ok then failedKey = state.key; WL.lastError = 'character sheet numbers: ' .. tostring(err) end
  if overlay and overlay:IsShown() then show(currentKey()) end   -- the last number at once, not at the watcher's next look
end

local function look()
  if not WL.db then return end
  if not enabled() and WL.backgroundRunning() then WL.cancelBackground() end
  if not sheetOpen() then return end                       -- the work rests (WL.backgroundWait) and is taken up when the sheet opens
  if not create() then return end
  syncToggle()
  if not enabled() then
    if overlay:IsShown() then overlay:Hide() end
    return
  end
  if not overlay:IsShown() then overlay:Show() end
  local key = currentKey()
  -- Work for other items, talents or settings than the ones you have now (they changed while it rested): of no use any more.
  if WL.backgroundRunning() and key ~= state.key then WL.cancelBackground() end
  -- Something to work out (items, talents or settings changed; or the work gave way to a sim of yours and is not done)?
  -- Then start, unless you are fighting, a sim of yours is running, or this set of items could not be simmed.
  local pending = key ~= state.key or not state.base
  if not pending and itemsOn() then
    for i = 1, #slots do
      local link, w = links[i], state.worth[slots[i].id]
      if link ~= '-' and not (w and w.link == link) and WL.itemLoaded(link) then pending = true; break end
    end
  end
  -- Not done, but your demon is away and nothing else changed: wait for it (the work as you are would be for no demon).
  -- Now and then the character is read again, so the work goes on once the demon is back.
  if pending and key == state.key and demonAway() then
    pending = false
    local t = GetTime and GetTime() or 0
    if not WL.backgroundRunning() and not busy() and not inCombat() and (t - lastRead >= 5 or t < lastRead) then
      lastRead = t
      WL.doReadCharacter()
      key = currentKey()
    end
  end
  if pending and not WL.backgroundRunning() and not busy() and not inCombat() and key ~= failedKey then
    start(key)
    key = currentKey()
  end
  -- work that rested (the sheet was closed, a fight): fed again from the next frame on (the job driver sleeps while it waits)
  if WL.backgroundRunning() and WL.wakeJobs and not inCombat() then WL.wakeJobs() end
  show(key)
end

-- The watcher: a frame of the addon's own on the character sheet, so the game only runs it while the sheet is open
-- (nothing at all while it is closed). It looks every 0.3 s, and at once when the sheet is opened. Events that can
-- change what the numbers depend on only mark the key to be made again; they are taken up at the next look.
local watcher
local events = CreateFrame('Frame')
local function attach()
  if watcher or not PaperDollFrame or inCombat() then return end
  watcher = CreateFrame('Frame', nil, PaperDollFrame)
  watcher:SetScript('OnUpdate', function(_, elapsed)
    since = since + (elapsed or 0)
    if since < 0.3 then return end
    since = 0
    look()
  end)
  watcher:SetScript('OnShow', function()
    keyDirty()                                              -- opened: everything is looked at afresh
    since = 1                                               -- at the next frame
    if WL.wakeJobs then WL.wakeJobs() end                   -- work that rested goes on
  end)
  WL.perfWatch('sheet', watcher, function() return since == 0 end)   -- /wsim perf
end
events:RegisterEvent('PLAYER_LOGIN'); events:RegisterEvent('PLAYER_REGEN_ENABLED')
events:RegisterEvent('PLAYER_EQUIPMENT_CHANGED'); events:RegisterEvent('SPELLS_CHANGED'); events:RegisterEvent('UNIT_PET')
events:RegisterEvent('PLAYER_TALENT_UPDATE'); events:RegisterEvent('CHARACTER_POINTS_CHANGED'); events:RegisterEvent('TRAIT_CONFIG_UPDATED')
events:SetScript('OnEvent', function(_, event, unit)
  if event == 'UNIT_PET' and unit ~= 'player' then return end
  if not watcher then attach() end                          -- the sheet's frame was not there yet, or it was a fight
  keyDirty()
end)
WL.perfWatch('sheet', events)
attach()

-- Kept per character between sessions: after a /reload or a login the numbers are there at once, and are only worked
-- out again if the items, talents or settings changed in between (the key says so). The fights of the run as you are
-- (`baseRes`) are not kept: if an item is left to do, that run is played again first (same fights, same result).
WL.logoutHooks[#WL.logoutHooks + 1] = function()
  local e = state.key and state.base and WL.charStore(true)
  if e then e.sheet = { key = state.key, base = state.base, n = state.n, worth = copy(state.worth), pet = state.pet, sacrifice = state.sacrifice } end
end
WL.loginHooks[#WL.loginHooks + 1] = function()
  local e = WL.charStore(false)
  local s = e and e.sheet
  if type(s) == 'table' and type(s.key) == 'string' and type(s.base) == 'number' and type(s.worth) == 'table' then
    state = { key = s.key, base = s.base, n = s.n, worth = copy(s.worth),
              pet = type(s.pet) == 'string' and s.pet or nil, sacrifice = type(s.sacrifice) == 'string' and s.sacrifice or nil }
  end
end

-- for /wsim dump
function WL.sheetState() return { base = state.base, worth = state.worth, n = state.n, pet = state.pet, sacrifice = state.sacrifice } end
