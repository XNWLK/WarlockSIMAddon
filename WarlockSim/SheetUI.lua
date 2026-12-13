-- Numbers on the character sheet: over every item you wear, what that item is worth in DPS (your character as it is
-- against your character with that slot empty), and over your character the DPS it sims at.
-- They are worked out in the background the first time the sheet is opened with a given set of items, talents and sim
-- settings, one item after the other, and kept until one of those changes. The work is only fed while the sheet is
-- open and you are not fighting (WL.backgroundWait, Core.lua); otherwise it rests and keeps its place.
-- The texts live on a frame of the addon's own that is a child of the character sheet (so it shows and hides with it)
-- and are only anchored to the game's item slots. A small "sim: on / off" button of the addon's own, also a child of the
-- sheet, turns them on and off. Nothing of the game's is changed or hooked.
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
local state = { key = nil, base = nil, worth = {} }
local failedKey                                           -- a set of items that could not be simmed (no retry until something changes)
local since, lastRead = 0, 0                              -- the watcher's clock; when the character was last read while waiting for the demon

local function enabled() return WL.db ~= nil and WL.db.options.sheetNumbers ~= false end
-- the numbers over each item (Xn, 2026-11-21: a setting to turn them off): off = only the total over your character,
-- and no fights are played for the items
local function itemsOn() return WL.db ~= nil and WL.db.options.sheetItems ~= false end
local function inCombat() return InCombatLockdown and InCombatLockdown() and true or false end
local function sheetOpen() return PaperDollFrame ~= nil and PaperDollFrame.IsVisible ~= nil and PaperDollFrame:IsVisible() and true or false end

-- The background work rests while the sheet is closed, while you fight, and when the numbers are switched off.
WL.backgroundWait = function() return not enabled() or inCombat() or not sheetOpen() end

local function syncToggle()
  if not toggle then return end
  toggle.text:SetText(enabled() and 'sim: on' or 'sim: off')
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

-- What decides the numbers: the items you wear, your talents / demon / priority list, and the sim's settings.
-- Not the numbers read off the character sheet themselves: they move with every buff, and the worth of an item hardly does.
-- asYouAre: the key of the character as read, without the demon of the numbers standing in (above).
local function currentKey(asYouAre)
  local parts = {}
  for i = 1, #slots do
    local link = try(GetInventoryItemLink, 'player', slots[i].id)
    parts[#parts + 1] = type(link) == 'string' and link or '-'
  end
  if WL.char then
    local ch = WL.char
    if not asYouAre and demonAway() then
      ch = {}
      for k, v in pairs(WL.char) do ch[k] = v end
      ch.pet, ch.sacrifice = state.pet, state.sacrifice
    end
    local build = WL.characterBuildNow(ch)
    if build then parts[#parts + 1] = WL.encodeBuild(build) end
    local snap = copy(WL.settingsSnapshot(WL.cfg))
    snap.gear = nil
    parts[#parts + 1] = WL.jsonEncode(snap)
    -- a ticked consumable that is on you changes nothing (it is in your numbers instead); one that is not added because another
    -- of its kind is on you does
    local _, _, _, other = WL.consumablesRead(WL.char, WL.cfg)
    parts[#parts + 1] = 'on you:' .. table.concat(other, ',')
    parts[#parts + 1] = tostring(WL.db.options.stone) .. tostring(WL.itemFights()) .. tostring(WL.stopEarly()) .. WL.SIM_COMMIT   -- new game rules: work them out again
  end
  return table.concat(parts, '\1')
end

local function short(v)
  if v < 0.05 and v > -0.05 then return '0' end
  if v >= 9.95 or v <= -9.95 then return string.format('%.0f', v) end
  return string.format('%.1f', v)
end
local function show(key)
  if not overlay then return end
  local fresh = state.key == key
  for i = 1, #slots do
    local id = slots[i].id
    local fs, w = labels[id], state.worth[id]
    local link = try(GetInventoryItemLink, 'player', id)
    if type(link) ~= 'string' or not itemsOn() then fs:SetText('')
    elseif fresh and w and w.link == link then
      -- green: worth something; grey: nothing the sim counts, or less than the margin of the run
      if math.abs(w.dps) <= math.max(w.err or 0, 0.05) then fs:SetText('|cff999999' .. short(math.max(0, w.dps)) .. '|r')
      else fs:SetText('|cff40ff40' .. short(w.dps) .. '|r') end
    elseif WL.backgroundRunning() or not fresh then fs:SetText('|cff999999..|r')
    else fs:SetText('') end
  end
  if fresh and state.base then
    total:SetText(string.format('|cffffd100%.0f DPS|r', state.base))
    sub:SetText(((WL.char and (WL.char.level or 60) < 60) and 'level 60 sim' or 'sim') .. (demonAway() and ' with your demon, ' or ', ') .. (state.n or 0) .. ' fights')
  elseif WL.backgroundRunning() then total:SetText('|cff999999...|r'); sub:SetText(inCombat() and 'after the fight' or 'simming')
  else total:SetText(''); sub:SetText('') end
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
    local o = WL.db.options
    state = { key = key, base = nil, baseRes = nil, worth = {}, n = n,
              pet = o.pet == 'auto' and WL.char.pet or nil, sacrifice = o.sacrifice == 'auto' and WL.char.sacrifice or nil }
  end
  local todo = {}
  for i = 1, itemsOn() and #slots or 0 do
    local id = slots[i].id
    local link = try(GetInventoryItemLink, 'player', id)
    if type(link) == 'string' and not (state.worth[id] and state.worth[id].link == link) then todo[#todo + 1] = { id = id, link = link } end
  end
  if state.base and #todo == 0 then return false end
  local st = state
  return WL.startJob('Character sheet', n * (#todo + 1), function()
    if not st.baseRes then
      st.baseRes = WL.simulate(build, race, cfg, { iterations = n })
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
        local w = WL.wornSwap(worn, t.id, nil)
        local set = type(worn.items) == 'table' and WL.setChange(worn.items, w.items) or nil
        if set then                                          -- a set piece: the set bonus it keeps up counts with it
          gear = WL.gearWithSwap(gear, set.gain, { set.lose }, cfg)
          fxSwap, gb, any = true, WL.wornGearBuilder(w), true
        elseif WL.FX_SLOTS[t.id] then                       -- a trinket or weapon: its effect goes with it
          fxSwap, gb = true, WL.wornGearBuilder(w)
          if #WL.wornEffectNames(w) ~= #WL.wornEffectNames(worn) then any = true end
        end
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

local watcher = CreateFrame('Frame')
watcher:SetScript('OnUpdate', function(_, elapsed)
  since = since + (elapsed or 0)
  if since < 0.3 then return end
  since = 0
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
      local link = try(GetInventoryItemLink, 'player', slots[i].id)
      local w = state.worth[slots[i].id]
      if type(link) == 'string' and not (w and w.link == link) then pending = true; break end
    end
  end
  -- Not done, but your demon is away and nothing else changed: wait for it (the work as you are would be for no demon).
  -- Now and then the character is read again, so the work goes on once the demon is back.
  if pending and key == state.key and demonAway() then
    pending = false
    local t = GetTime and GetTime() or 0
    if not WL.backgroundRunning() and not WL.jobRunning() and not inCombat() and (t - lastRead >= 5 or t < lastRead) then
      lastRead = t
      WL.doReadCharacter()
      key = currentKey()
    end
  end
  if pending and not WL.backgroundRunning() and not WL.jobRunning() and not inCombat() and key ~= failedKey then
    start(key)
    key = currentKey()
  end
  show(key)
end)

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
