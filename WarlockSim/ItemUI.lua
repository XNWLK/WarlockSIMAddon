-- Sim an item: your character as it is against your character with one item changed.
--   * A small "Sim this item" button under the item link window (the one that opens when you click an item link in chat).
--   * Shift+right-click (the click can be chosen: options.itemClick) on an item in your bags, on your character sheet, at a vendor, in a loot or quest window: a small panel
--     opens at the mouse and the sim starts at once. An item you are wearing is simmed against an empty slot: what it is
--     worth to you.
--   * A small "Sim" button beside each loot roll popup (Need / Greed) of an item you can wear: the popup's item icon
--     takes left clicks only, so the chosen click never reaches the game's handler there.
-- The panel is the addon's own frame, parented to the screen. Nothing of the game's is changed; the Alt+click comes in
-- through a post-hook on the game's own handler for modified item clicks (hooksecurefunc: runs after it, cannot block it).
local ADDON, WL = ...
if WL.notWarlock then return end   -- not a Warlock: nothing of the addon loads (Class.lua)
local copy = WL.copy

local function isSecret(v) return issecretvalue ~= nil and issecretvalue(v) or false end
-- every value the game returns is passed on (GetItemInfoInstant's weapon sub-class is its 7th: a fixed list of six lost it)
local function pass(ok, ...)
  if not ok or isSecret((...)) then return nil end
  return ...
end
local function try(f, ...)
  if type(f) ~= 'function' then return nil end
  return pass(pcall(f, ...))
end

local CR = { hit = 8, crit = 11, haste = 20 }               -- the game's numbers for spell hit, spell crit and spell haste rating
local function toPct(stat, rating)
  local id = (stat == 'hit' and CR_HIT_SPELL) or (stat == 'crit' and CR_CRIT_SPELL) or (stat == 'haste' and CR_HASTE_SPELL) or CR[stat]
  local v = try(GetCombatRatingBonusForCombatRatingValue, id, rating)
  if type(v) == 'number' and v > 0 then return v end
  return rating
end
local function gameString(name) local v = _G[name]; return type(v) == 'string' and v or nil end

-- An effect's `stats` (the item's own, as the website counts them) by the names items have here (hit, crit, haste).
local function ownStats(fx)
  local s = {}
  for k, v in pairs(fx.stats) do s[(k == 'critPct' and 'crit') or (k == 'hitPct' and 'hit') or (k == 'hastePct' and 'haste') or k] = v end
  return s
end
-- Has the game loaded this item? One it has not has no stats yet, so a sim of it would be wrong. Asks the game for it (once
-- a second at most). When the game cannot say, it counts as loaded.
local asked = {}
local function itemLoaded(link)
  local id = type(link) == 'string' and tonumber(link:match('item:(%d+)'))
  if not id or try(C_Item.IsItemDataCachedByID, id) ~= false or try(C_Item.GetItemInfo, link) ~= nil then return true end
  local t = GetTime()
  if not asked[id] or t - asked[id] >= 1 or t < asked[id] then asked[id] = t; try(C_Item.RequestLoadItemDataByID, id) end
  return false
end
WL.itemLoaded = itemLoaded
-- a colour of a tooltip line: the game's red for what you lack?
local function isRed(c)
  return type(c) == 'table' and type(c.r) == 'number' and not isSecret(c.r) and c.r > 0.9 and type(c.g) == 'number' and c.g < 0.2 and type(c.b) == 'number' and c.b < 0.2
end
-- red (you lack it), not red, or nil: not known (no colour, or the text has colours of its own)
local function lineRed(l)
  local c = l.leftColor
  if type(c) ~= 'table' or type(c.r) ~= 'number' or isSecret(c.r) or l.leftText:find('|c', 1, true) then return nil end
  return isRed(c)
end
-- What the game says about an item: name, where it goes, its stats, and what was read (kept for /wsim dump).
local function readItem(link)
  local item = { link = link }
  item.name = try(C_Item.GetItemNameByID, link) or link:match('%[(.-)%]') or 'this item'
  local _, _, _, equipLoc, icon, classID, subclassID = try(C_Item.GetItemInfoInstant, link)
  item.equipLoc, item.classID, item.subclassID, item.icon = equipLoc, classID, subclassID, icon
  -- item level, required level, icon and item set (GetItemInfo: 4th, 5th, 10th and 16th value); the level the item really has
  local info = { try(C_Item.GetItemInfo, link) }
  item.ilvl, item.req, item.setID = info[4], info[5], info[16]
  if info[10] ~= nil then item.icon = info[10] end
  local eff = try(C_Item.GetDetailedItemLevelInfo, link)
  if type(eff) == 'number' and eff > 0 then item.ilvl = eff end
  local api = try(C_Item.GetItemStats, link)
  local lines, enchants, red = {}, {}, {}
  local data = C_TooltipInfo and try(C_TooltipInfo.GetHyperlink, link)
  local types = Enum and Enum.TooltipDataLineType
  local enchanted = gameString('ENCHANTED_TOOLTIP_LINE')
  enchanted = enchanted and enchanted:match('^(.-)%%s')
  local requires = (gameString('ITEM_REQ_SKILL') or 'Requires %s'):match('^(.-)%%s')
  if type(data) == 'table' and type(data.lines) == 'table' then
    for i = 1, #data.lines do
      local l = data.lines[i]
      local text = type(l) == 'table' and l.leftText
      if type(text) == 'string' and not isSecret(text) then
        local plain = text:gsub('|c%x%x%x%x%x%x%x%x', ''):gsub('|r', '')
        -- "Requires ..." in red, or the armour / weapon type (at the right) in red: you cannot wear it now
        if isRed(l.rightColor) or (requires and requires ~= '' and isRed(l.leftColor) and plain:sub(1, #requires) == requires) then item.cannot = true end
        local isEnchant = (types and l.type == types.ItemEnchantmentPermanent) or (enchanted and enchanted ~= '' and plain:sub(1, #enchanted) == enchanted)
        if isEnchant then
          -- kept apart: an item's own stats never include its enchant (the gear code sends the enchant on its own)
          if enchanted and enchanted ~= '' and plain:sub(1, #enchanted) == enchanted then plain = plain:sub(#enchanted + 1) end
          enchants[#enchants + 1] = (plain:gsub('^%s+', ''))
        elseif not (types and l.type == types.GemSocket) then lines[#lines + 1] = text; red[#lines] = lineRed(l) end
      end
    end
  end
  item.enchantLines, item.lines, item.red = enchants, lines, red
  item.stats, item.unknown = WL.itemStats(type(api) == 'table' and api or nil, lines, gameString, toPct)
  local id = tonumber(link:match('item:(%d+)'))
  item.uniq = WL.itemUnique(lines, gameString, id)              -- "Unique", "Unique-Equipped: <category> (n)"
  if id and WL.TRINKET_FX[id] then                              -- its use effect, proc or bonus is counted in the fight
    local fx = WL.TRINKET_FX[id]
    item.unknown, item.fx = {}, fx
    if fx.stats then item.stats = ownStats(fx) end               -- a zone trinket: its own stats, as the website counts them
  elseif id and WL.ITEM_FX and WL.ITEM_FX[id] then               -- other gear whose effect the fight plays (Blade of Eternal Darkness)
    item.unknown, item.fx = {}, WL.ITEM_FX[id]
    if item.fx.stats then item.stats = ownStats(item.fx) end     -- sim v283: more in one kind of area, at night or standing still
  elseif id and WL.ITEM_HP5 and WL.ITEM_HP5[id] then             -- its health per 5 sec. regenerates in the fight (sim v238)
    item.hp5 = WL.ITEM_HP5[id]
    for i = #item.unknown, 1, -1 do if item.unknown[i]:lower():find('health per 5', 1, true) then table.remove(item.unknown, i) end end
  end
  item.raw = { api = type(api) == 'table' and api or nil, lines = lines }
  return item
end
local function equipped(slot)
  local link = try(GetInventoryItemLink, 'player', slot)
  if type(link) ~= 'string' then return nil end
  return readItem(link)
end
local function itemID(link) return link and tonumber(link:match('item:(%d+)')) end

-- ---------------------------------------------------------------------------------------------------------------------
-- the gear code: what you wear, for the website's gear builder ("WFG1:", format agreed with the sim; see Codes.lua)
-- ---------------------------------------------------------------------------------------------------------------------
local GEAR_KEYS = { 'head', 'neck', 'shoulder', 'shirt', 'chest', 'waist', 'legs', 'feet', 'wrist', 'hands', 'finger1', 'finger2',
                    'trinket1', 'trinket2', 'back', 'mainHand', 'offHand', 'ranged', 'tabard' }   -- = the game's inventory slots 1 to 19
local ENCHANTABLE = { head = true, neck = true, shoulder = true, back = true, chest = true, wrist = true, hands = true, waist = true, legs = true, feet = true,
                      mainHand = true, offHand = true }   -- Forever: necklace enchants, belt augments, off-hand enchants
local ITEM_TYPE = { INVTYPE_HEAD = 'head', INVTYPE_NECK = 'neck', INVTYPE_SHOULDER = 'shoulder', INVTYPE_CLOAK = 'back', INVTYPE_CHEST = 'chest',
  INVTYPE_ROBE = 'chest', INVTYPE_BODY = 'shirt', INVTYPE_TABARD = 'tabard', INVTYPE_WRIST = 'wrist', INVTYPE_HAND = 'hands', INVTYPE_WAIST = 'waist',
  INVTYPE_LEGS = 'legs', INVTYPE_FEET = 'feet', INVTYPE_FINGER = 'finger', INVTYPE_TRINKET = 'trinket', INVTYPE_WEAPON = 'oneHand',
  INVTYPE_WEAPONMAINHAND = 'mainHand', INVTYPE_2HWEAPON = 'twoHand', INVTYPE_WEAPONOFFHAND = 'offHand', INVTYPE_HOLDABLE = 'offHand',
  INVTYPE_SHIELD = 'offHand', INVTYPE_RANGED = 'ranged', INVTYPE_RANGEDRIGHT = 'ranged', INVTYPE_THROWN = 'ranged', INVTYPE_RELIC = 'ranged' }
local WEAPON_TYPE = { [7] = 'sword', [8] = 'sword', [15] = 'dagger', [10] = 'staff', [4] = 'mace', [5] = 'mace' }   -- weapon sub-classes
local QUALITY = { [0] = 'poor', [1] = 'common', [2] = 'uncommon', [3] = 'rare', [4] = 'epic', [5] = 'legendary' }
-- the addon's item stats -> the sim's Sheet (gear) names (pierce = Spell Pierce, spellPen = Spell Penetration: the same keys)
local CODE_STAT = { hit = 'hitPct', crit = 'critPct', haste = 'hastePct' }
local function codeStats(s)
  local o = {}
  for k, v in pairs(s or {}) do if v ~= 0 then o[CODE_STAT[k] or k] = math.floor(v * 100 + 0.5) / 100 end end
  return o
end
-- the stats exactly as the game gives them: { ITEM_MOD_SPELL_POWER = 36, ... } (the game's keys without "_SHORT")
local function rawStats(api)
  if type(api) ~= 'table' then return nil end
  local o, any = {}, false
  for k, v in pairs(api) do
    if type(k) == 'string' and type(v) == 'number' and v ~= 0 then o[(k:gsub('_SHORT$', ''))] = v; any = true end
  end
  return any and o or nil
end
-- one item of the code: id, name, slot, quality, stats, and what the game says besides (level, icon, set, raw stats)
local function codeItem(item, link)
  local e = { id = itemID(link), name = item.name, slot = ITEM_TYPE[item.equipLoc or ''], stats = codeStats(item.stats) }
  e.quality = QUALITY[try(C_Item.GetItemQualityByID, link) or -1]
  if item.classID == 2 then e.weapon = WEAPON_TYPE[item.subclassID or -1] or 'other' end
  if type(item.ilvl) == 'number' and item.ilvl > 0 then e.ilvl = item.ilvl end
  if type(item.req) == 'number' and item.req > 0 then e.req = item.req end
  if type(item.icon) == 'number' then e.iconId = item.icon
  elseif type(item.icon) == 'string' and item.icon ~= '' then e.icon = (item.icon:match('([^\\/]+)$') or item.icon):gsub('%.%a+$', ''):lower() end
  if type(item.setID) == 'number' and item.setID > 0 then e.set = item.setID end
  e.raw = rawStats(item.raw and item.raw.api)
  return e
end
-- one enchant of the code: id, name (the game's own words), stats; and whether all of it was understood
local function codeEnchant(item, link)
  local text = table.concat(item.enchantLines, ' / ')
  local stats, understood = WL.enchantStats(text, gameString, toPct)
  return { id = tonumber(link:match('item:%d+:(%d+)')), name = text, stats = codeStats(stats) }, understood, stats
end
-- What the game says about everything you wear, kept with the character (ch.wornInfo, saved) for programs that read the
-- saved file: { [inventory slot 1 to 19] = { link, name, slot, quality, weapon, stats, enchant = { id, name, stats } } }, the
-- names and numbers of the gear code. before: the table of the last reading - an item with the same link is not read again.
-- An item the game has not loaded yet keeps its link only (its stats come with the next reading). Nothing here is used to sim.
function WL.wornInfo(before)
  local out = {}
  for inv = 1, #GEAR_KEYS do
    local link = try(GetInventoryItemLink, 'player', inv)
    if type(link) == 'string' then
      local old = type(before) == 'table' and before[inv]
      if type(old) == 'table' and old.link == link and type(old.stats) == 'table' then out[inv] = old
      elseif not itemLoaded(link) then out[inv] = { link = link }
      else
        local item = readItem(link)
        local e = codeItem(item, link)
        if #item.lines == 0 then out[inv] = { link = link }
        else
          out[inv] = { link = link, name = e.name, slot = e.slot, quality = e.quality, weapon = e.weapon, stats = e.stats }
          if ENCHANTABLE[GEAR_KEYS[inv]] and #item.enchantLines > 0 then out[inv].enchant = (codeEnchant(item, link)) end
        end
      end
    end
  end
  return out
end
-- the bags the game counts (0 = the backpack); a bag slot without a bag has no slots
local function bagItems()
  local list = {}
  if not (C_Container and C_Container.GetContainerNumSlots) then return list end
  for bag = 0, 4 do                                       -- the backpack and the four bag slots
    local n = try(C_Container.GetContainerNumSlots, bag)
    for slot = 1, (type(n) == 'number' and n or 0) do
      local link = try(C_Container.GetContainerItemLink, bag, slot)
      if type(link) == 'string' then
        local item = readItem(link)
        if ITEM_TYPE[item.equipLoc or ''] then list[#list + 1] = codeItem(item, link) end
      end
    end
  end
  return list
end
-- Returns the code, the number of items and enchants, notes (enchants not understood) and the number of items from the
-- bags (options.gearBags), or nil and a plain sentence.
function WL.gearCode()
  if InCombatLockdown and InCombatLockdown() then return nil, 'You are in combat. The game hides item details from addons then - make the code after the fight.' end
  local out, notes, items, enchants, seen = { v = 1, items = {}, enchants = {} }, {}, 0, 0, {}
  for inv = 1, #GEAR_KEYS do
    local key, link = GEAR_KEYS[inv], try(GetInventoryItemLink, 'player', inv)
    if type(link) == 'string' then
      local item = readItem(link)
      out.items[key] = codeItem(item, link)
      items = items + 1
      local ench = { link = link }
      if ENCHANTABLE[key] and #item.enchantLines > 0 then
        local e, understood, stats = codeEnchant(item, link)
        local text = e.name
        out.enchants[key] = e
        enchants = enchants + 1
        if not understood then notes[#notes + 1] = 'Enchant not understood, counted as 0: ' .. text end
        ench.text, ench.stats, ench.understood = text, stats, understood
      end
      seen[key] = ench
    end
  end
  WL.db.lastGear = seen                                   -- for /wsim dump: the links and how each enchant was read
  local bags = 0
  if WL.db.options.gearBags then
    out.bag = bagItems()
    bags = #out.bag
    if bags == 0 then out.bag = nil end
  end
  return WL.encodeGear(out), items, enchants, notes, bags
end

-- An item you wear against an empty slot: what it is worth.
local function worth(item)
  local main = try(GetInventoryItemLink, 'player', 16)
  local slot, wornLink                                     -- the slot it is in (for trinket and weapon effects), the worn copy's link
  local list = WL.ITEM_SLOTS[item.equipLoc or ''] or {}
  for i = 1, #list do
    local l = try(GetInventoryItemLink, 'player', list[i])
    if not slot and type(l) == 'string' and itemID(l) == itemID(item.link) then slot, wornLink = list[i], l end
  end
  -- its enchant is read from the copy you wear (a link from chat may have none)
  return { { worth = true, label = item.name, olds = { item.stats }, items = {}, enchFrom = { wornLink and readItem(wornLink) or item }, slot = slot,
             mainHand = type(main) == 'string' and itemID(main) == itemID(item.link) } }
end
-- The swaps an item stands for: one per slot it could go into. `worn` = the item was clicked on the character sheet.
-- Returns a list of { label, olds = { stats, ... }, ... } or nil and a plain sentence.
local function alternatives(item, worn)
  local slots = WL.ITEM_SLOTS[item.equipLoc or '']
  if not slots then return nil, 'This is not something you can wear.' end
  if worn then return worth(item) end
  local list = {}
  local main = equipped(16)
  local mainIs2H = main and main.equipLoc == 'INVTYPE_2HWEAPON'
  if item.equipLoc == 'INVTYPE_2HWEAPON' then
    local off = equipped(17)
    local olds, names = {}, {}
    if main then olds[#olds + 1] = main.stats; names[#names + 1] = main.name end
    if off then olds[#olds + 1] = off.stats; names[#names + 1] = off.name end
    if main and itemID(main.link) == itemID(item.link) then return worth(item) end
    list[1] = { label = #names > 0 and table.concat(names, ' and ') or 'empty hands', olds = olds, mainHand = true, slot = 16, items = { main, off } }
    return list
  end
  if slots[1] == 17 and mainIs2H then return nil, 'You hold a two-hand weapon: an off-hand item cannot be compared on its own.' end
  local same, worn, id = 0, {}, itemID(item.link)
  -- a unique item (two rings or trinkets): only in the place of the one it cannot be worn next to, as the game allows
  local clash
  for i = 1, #slots do
    worn[i] = equipped(slots[i])
    if worn[i] and not clash and WL.uniqueClash(id, item.uniq, itemID(worn[i].link), worn[i].uniq) then clash = i end
  end
  if clash and itemID(worn[clash].link) == id then return worth(item) end   -- the unique item you wear: what it is worth
  for i = 1, #slots do
    local old = worn[i]
    if old and itemID(old.link) == id then same = same + 1
    elseif not clash or i == clash then
      list[#list + 1] = { label = old and old.name or 'the empty slot', olds = old and { old.stats } or {}, items = { old }, mainHand = slots[i] == 16, slot = slots[i] }
    end
  end
  if #list == 0 then return worth(item) end
  if clash then
    local cat = (item.uniq and item.uniq.cat) or (worn[clash].uniq and worn[clash].uniq.cat)
    list[1].note = 'Only one of ' .. (cat and ('"' .. cat .. '"') or 'these') .. ' can be worn: this is it in the place of ' .. worn[clash].name .. '.'
  elseif same > 0 and #list == 1 then list[1].note = 'You wear one of these already; this is it in your other slot.' end
  return list
end

-- ---------------------------------------------------------------------------------------------------------------------
-- the sim
-- ---------------------------------------------------------------------------------------------------------------------
local bases = {}                                          -- the runs "as you are", reused while nothing changed: bases[''] as you are,
                                                          -- bases[<enchants>] without the enchants named; bases.key = what they were played with
local results = {}                                        -- the answers: results[key] = { text, made }, key = link (+ "|worn"), made = what it was simmed with (madeWith)

local function itemFights() return math.max(20, math.min(2000, math.floor(tonumber(WL.db.options.itemFights) or 150))) end
WL.readItemInfo, WL.itemFights = readItem, itemFights     -- also used by the numbers on the character sheet (SheetUI.lua)

-- The run as you are is shared with the numbers on the character sheet (SheetUI.lua): both play
-- WL.simulate(build, race, cfg, { iterations = n }) with your build, WL.characterConfig(), your race and the item sims'
-- number of fights, never stopped early (only the other side of a comparison stops), each fight with its fixed seed and
-- length (WL.fightParams). The key holds all of them, the settings with the gear numbers read off your sheet and the
-- worn effects included; a run kept under it is the very run the other would play.
function WL.baseRunKey(build, cfg, race, n) return n .. race .. WL.buildKey(build) .. WL.jsonEncode(WL.settingsSnapshot(cfg)) .. WL.fxKey(cfg) end
function WL.sharedBaseRun(key) return bases.key == key and bases[''] or nil end
function WL.keepBaseRun(key, res)
  if bases.key ~= key then bases = { key = key } end
  bases[''] = res
end

-- What an answer was simmed with: the run as you are, and every item you wear. An answer is only shown while that is still so.
local function wornLinks()
  local t = {}
  for inv = 1, 18 do local l = try(GetInventoryItemLink, 'player', inv); t[inv] = type(l) == 'string' and l or '-' end
  return table.concat(t, '|')
end
local function madeWith(baseKey) return baseKey .. '|' .. tostring(WL.stopEarly()) .. '|' .. wornLinks() end
local function madeNow()
  local build = WL.char and WL.characterBuildNow()
  return build and madeWith(WL.baseRunKey(build, WL.characterConfig(), WL.raceKey(), itemFights())) or nil
end

-- Spell Penetration on what you wear, items and enchants: the character sheet has no number for it (its "Spell
-- Piercing" is Spell Pierce), so reading the character adds it up from the items (Reader.lua).
function WL.wornSpellPen()
  local sum = 0
  for inv = 1, 19 do
    local link = try(GetInventoryItemLink, 'player', inv)
    if type(link) == 'string' then
      local item = readItem(link)
      sum = sum + (item.stats.spellPen or 0)
      if #item.enchantLines > 0 then sum = sum + (WL.enchantStats(table.concat(item.enchantLines, ' / '), gameString, toPct).spellPen or 0) end
    end
  end
  return sum
end

-- The enchants on the items a swap takes off (an item you wear: on itself). Both sides of the comparison leave them
-- out, so the items are compared as they are without enchants (Xn: "make it ignore the enchant that is on my gear").
-- Returns nil when there is none, else { stats = { stats, ... }, names = { 'Revelation on Witchblade', ... },
-- fx = true when it is the main hand's enchant with an effect in the fight, unread = { texts not read: still counted } }.
local function enchantsOn(items, mainHand)
  local e = { stats = {}, names = {}, unread = {}, fx = false }
  for _, it in pairs(items or {}) do
    local eid = type(it.link) == 'string' and tonumber(it.link:match('item:%d+:(%d+)')) or nil
    local fx = eid and WL.ENCHANT_FX[eid] or nil
    local lines = it.enchantLines or {}
    if #lines > 0 or fx then
      local text = #lines > 0 and table.concat(lines, ' / ') or fx.name
      local stats, understood = WL.enchantStats(text, gameString, toPct)
      e.stats[#e.stats + 1] = stats
      e.names[#e.names + 1] = text .. ' on ' .. (it.name or 'your item')
      if fx and mainHand and WL.char and WL.char.worn and WL.char.worn.mainEnchant == eid then e.fx = true end
      if not understood and not fx then e.unread[#e.unread + 1] = text end
    end
  end
  if #e.names == 0 then return nil end
  return e
end
-- Does such an enchant change anything the sim counts?
local function enchantCounts(e)
  if not e then return false end
  if e.fx then return true end
  for i = 1, #e.stats do for _, v in pairs(e.stats[i]) do if v ~= 0 then return true end end end
  return false
end

-- The item and what you wear in the slots it could go into: all loaded by the game?
local function allLoaded(link)
  local ok = itemLoaded(link)
  local _, _, _, equipLoc = try(C_Item.GetItemInfoInstant, link)
  local list = WL.ITEM_SLOTS[equipLoc or ''] or {}
  for i = 1, #list do
    for _, inv in ipairs(list[i] == 16 and { 16, 17 } or { list[i] }) do
      local l = try(GetInventoryItemLink, 'player', inv)
      if type(l) == 'string' and not itemLoaded(l) then ok = false end
    end
  end
  return ok
end
-- What an item is simmed with: you, your build and settings as they are now, and the runs as you are played with them.
local function contextNow()
  local build, notes = WL.characterBuildNow()
  if not build then return nil, notes[1] end
  local errs = WL.validateBuild(build, true)
  if #errs > 0 then return nil, errs[1] end
  local cfg, race, n = WL.characterConfig(), WL.raceKey(), itemFights()
  local key = WL.baseRunKey(build, cfg, race, n)
  if bases.key ~= key then bases = { key = key } end
  return { build = build, cfg = cfg, race = race, n = n, made = madeWith(key), bases = bases, ch = WL.char }
end
-- Your class and your race in every form the game has for them (German: Hexenmeister, Hexenmeisterin).
local myNames = {}
local function namesOfMine()
  local class, file = try(UnitClass, 'player')
  local race, _, raceID = try(UnitRace, 'player')
  if myNames.class ~= class or myNames.race ~= race then
    myNames = { class = class, race = race, classes = { class }, races = { race } }
    for i = 1, file and 2 or 0 do
      local list = try(LocalizedClassList, i == 2)          -- the names for a man, for a woman
      local name = type(list) == 'table' and list[file]
      if type(name) == 'string' then myNames.classes[#myNames.classes + 1] = name end
    end
    local info = raceID and C_CreatureInfo and try(C_CreatureInfo.GetRaceInfo, raceID)
    if type(info) == 'table' and type(info.raceName) == 'string' then myNames.races[#myNames.races + 1] = info.raceName end
  end
  return myNames
end
-- Can you wear this item now (class, armour and weapon type, level)?
local function wearable(item)
  local mine = namesOfMine()
  return WL.itemWearable(item, try(UnitLevel, 'player'), gameString, mine.classes, mine.races)
end
-- An item's comparison made ready to be played: { item, alts, total = its fights, play = function(j, res) }, or nil and a
-- plain sentence. given: the context of the sims that start by themselves or for many items (your bags, loot rolls); they
-- leave out what you cannot wear ('cannot' instead of a sentence).
local comparison
local function itemPlan(link, worn, given)
  local item = readItem(link)
  if given and not wearable(item) then return nil, 'cannot' end
  local alts, why = alternatives(item, worn)
  if not alts then return nil, why end
  local cx = given
  if not cx then
    cx, why = contextNow()
    if not cx then return nil, why end
  end
  return comparison(item, alts, cx, link, worn, given)
end
-- The stats of several items or enchants as one.
local function sumStats(list)
  local t = {}
  for i = 1, #list do for k, v in pairs(list[i]) do t[k] = (t[k] or 0) + v end end
  return t
end
-- The same for several set pieces put on together (e: a line of setRows, further down): one comparison, all of them against
-- all that comes off. res.item is then { name, stats = their sum, parts = the items }.
local function setPlan(e, cx)
  local item = { name = e.name, stats = {}, parts = {}, unknown = {} }
  local a = { puts = {}, olds = {}, items = {}, label = {} }
  for i = 1, #e.puts do
    local p = e.puts[i]
    local new, old = readItem(p.link), equipped(p.slot)
    if not wearable(new) then return nil, 'You cannot wear all of them.' end
    item.parts[i], item.stats[i] = new, new.stats
    a.puts[i] = { slot = p.slot, item = new }
    if p.slot == 16 then a.mainHand = true end
    if old then
      a.olds[#a.olds + 1], a.items[#a.items + 1], a.label[#a.label + 1] = old.stats, old, old.name
    end
  end
  item.stats = sumStats(item.stats)
  a.label = #a.label > 0 and table.concat(a.label, ', ') or 'empty slots'
  return comparison(item, { a }, cx, e.link, nil, true)
end
-- Both of them. item: what is put on; alts: what it is put on instead of, each played on its own.
function comparison(item, alts, cx, link, worn, given)
  local build, cfg, race, n, made, ch = cx.build, cx.cfg, cx.race, cx.n, cx.made, cx.ch
  local B, plan, planned, more = cx.bases, {}, {}, 0       -- plan: the runs as you are still to play; more: the runs with a new item's own enchant
  for i = 1, #alts do
    local a = alts[i]
    -- the enchant on what comes off is left out on both sides: as you are without it, and with the new item without it
    a.ench = enchantsOn(a.enchFrom or a.items, a.mainHand)
    local start, w = cfg.gear, ch and ch.worn
    a.sub = ''
    if a.ench then
      start = WL.gearWithSwap(cfg.gear, {}, a.ench.stats, cfg)
      if a.ench.fx then w = copy(w); w.mainEnchant = nil end
      a.sub = table.concat(a.ench.names, '|') .. (a.ench.fx and '|fx' or '')
    end
    if not B[a.sub] and not planned[a.sub] then
      planned[a.sub] = true
      plan[#plan + 1] = { sub = a.sub, gear = start, gb = w and WL.wornGearBuilder(w) or nil }
    end
    a.gear, a.delta = WL.gearWithSwap(start, a.worth and {} or item.stats, a.olds, cfg)
    local after
    local hand = a.slot == 16 and item or nil                  -- what goes into the main hand
    if ch and (a.slot or a.puts) then
      if a.puts then
        after = w
        for k = 1, #a.puts do
          after = WL.wornSwap(after, a.puts[k].slot, itemID(a.puts[k].item.link))
          if a.puts[k].slot == 16 then hand = a.puts[k].item end
        end
      else after = WL.wornSwap(w, a.slot, (not a.worth) and itemID(item.link) or nil) end
      if item.equipLoc == 'INVTYPE_2HWEAPON' and not a.worth then after = WL.wornSwap(after, 17, nil) end   -- the off hand comes off too
      -- its buff from before the pull is in your numbers already (somebody else's was on you): it counts once
      local twice = WL.prepullTwice(ch, after)
      if twice then a.gear = WL.gearWithSwap(a.gear, {}, { twice }, cfg) end
      a.set = w and type(w.items) == 'table' and WL.setChange(w.items, after.items) or nil
      -- in every slot an item's effect goes with it, the new one's in and the old one's out (nil: nothing you wear then has one)
      a.fxSwap = true
      if a.set then                                            -- it completes or breaks a set bonus: the item alone (its own
        a.gb = WL.wornGearBuilder(after, w)                    -- effect, the sets as they were), then with the set bonus's change as well
        a.setGear = WL.gearWithSwap(a.gear, a.set.gain, { a.set.lose }, cfg)
        a.setGb = WL.wornGearBuilder(after)
      else a.gb = WL.wornGearBuilder(after) end
    end
    -- a second number when either side has an enchant (Xn, 2026-12-24): you as you are against the new item, every item with
    -- the enchant it has now. The side with the new item is only played again when that one's own enchant changes something:
    -- without one it is the side above (what comes off took its enchant with it).
    a.newEnch = (not a.worth) and enchantsOn(item.parts or { item }) or nil
    local main = a.newEnch and hand and after and tonumber(hand.link:match('item:%d+:(%d+)')) or nil
    if main and WL.ENCHANT_FX[main] then a.newEnch.fx = true end
    if enchantCounts(a.ench) or enchantCounts(a.newEnch) then
      a.with = {}
      if enchantCounts(a.newEnch) then
        a.with.gear = WL.gearWithSwap(a.setGear or a.gear, sumStats(a.newEnch.stats), {}, cfg)
        if a.newEnch.fx then after = copy(after); after.mainEnchant = main end
        a.with.gb = after and WL.wornGearBuilder(after) or nil
        more = more + 1
      end
      if not B[''] and not planned[''] then
        planned[''] = true
        plan[#plan + 1] = { sub = '' }
      end
    end
  end
  -- kept for /wsim dump: what the game returned for the items of the last comparison
  if not given then WL.db.lastItem = { link = link, name = item.name, equipLoc = item.equipLoc, stats = item.stats, unknown = item.unknown, raw = item.raw, worn = worn or nil, against = {} } end
  for i = 1, given and 0 or #alts do
    for _, old in pairs(alts[i].items or {}) do
      WL.db.lastItem.against[#WL.db.lastItem.against + 1] = { link = old.link, name = old.name, stats = old.stats, unknown = old.unknown, raw = old.raw }
    end
    if alts[i].ench then WL.db.lastItem.ignored = alts[i].ench.names end
    if alts[i].newEnch then WL.db.lastItem.ignoredNew = alts[i].newEnch.names end
  end
  local sets = 0
  for i = 1, #alts do if alts[i].set then sets = sets + 1 end end
  return { item = item, alts = alts, total = n * (#alts + #plan + sets + more), play = function(j, res)
    local function onFight() j.done = j.done + 1 end
    for i = 1, #plan do
      local p, c = plan[i], cfg
      if p.sub ~= '' then c = copy(cfg); c.gear = p.gear; c.gearBuilder = p.gb end
      B[p.sub] = WL.simulate(build, race, c, { iterations = n, onFight = onFight })
    end
    for i = 1, #alts do
      local c, base = copy(cfg), B[alts[i].sub]
      -- when the second number (with the enchants) is taken from the same fights, they go on until both are exact enough
      local function stopBoth()
        local one, two = WL.pairedStop(base.dpsList), nil
        if one and alts[i].with and not alts[i].with.gear then two = WL.pairedStop(B[''].dpsList) end
        return two and function(f, dps) local x, y = one(f, dps), two(f, dps); return x and y end or one   -- both add up every fight
      end
      c.gear = alts[i].gear
      if alts[i].fxSwap then c.gearBuilder = alts[i].gb end
      local before = j.done
      -- same fights on both sides, so the difference is taken fight by fight: its margin is far smaller than that of
      -- either DPS, and this side can stop as soon as it is exact enough (the run as you are always plays all of them)
      local r = WL.simulate(build, race, c, { iterations = n, onFight = onFight, stop = alts[i].set and WL.pairedStop(base.dpsList) or stopBoth() })
      j.done = before + n
      alts[i].dps, alts[i].base = r.dps, base
      alts[i].diff, alts[i].err, alts[i].n = WL.pairedDiff(base.dpsList, r.dpsList)
      if alts[i].set then                                      -- the same with the set bonus's change: three numbers
        local c2 = copy(cfg)
        c2.gear, c2.gearBuilder = alts[i].setGear, alts[i].setGb
        before = j.done
        local r2 = WL.simulate(build, race, c2, { iterations = n, onFight = onFight, stop = stopBoth() })
        j.done = before + n
        -- all three over the same fights, so item + set bonus = total
        local m = math.min(#r.dpsList, #r2.dpsList)
        local function cut(l) local o = {}; for f = 1, m do o[f] = l[f] end; return o end
        local A, B1, C1 = cut(base.dpsList), cut(r.dpsList), cut(r2.dpsList)
        alts[i].itemDiff, alts[i].itemErr = WL.pairedDiff(A, B1)
        alts[i].setDiff, alts[i].setErr = WL.pairedDiff(B1, C1)
        alts[i].diff, alts[i].err, alts[i].n = WL.pairedDiff(A, C1)
        alts[i].dps = r2.dps
        r = r2
      end
      local with = alts[i].with
      if with then                                             -- the same with every enchant as it is now
        if with.gear then
          local c3 = copy(cfg)
          c3.gear = with.gear
          if alts[i].fxSwap then c3.gearBuilder = with.gb end
          before = j.done
          r = WL.simulate(build, race, c3, { iterations = n, onFight = onFight, stop = WL.pairedStop(B[''].dpsList) })
          j.done = before + n
        end
        with.diff, with.err, with.n = WL.pairedDiff(B[''].dpsList, r.dpsList)
        res.now = B['']
      end
    end
    res.kind, res.link, res.worn, res.item, res.alts, res.n = 'item', link, worn, item, alts, n
    res.made = made
    -- the line "as you are": the plain run when a comparison used it, else the one without the enchant
    res.base, res.plain = alts[1].base, false
    for i = 1, #alts do if alts[i].sub == '' then res.base, res.plain = alts[i].base, true end end
  end }
end
-- worn = the item was clicked on the character sheet (sim it against an empty slot).
-- Returns true when a sim was started, or false, a plain sentence, and 'loading' when it only has to wait for the game.
function WL.simItem(link, worn)
  if WL.jobRunning() and not WL.jobIsKills() then return false, 'A sim is running. Wait for it, or type /wsim stop.' end   -- your kills go on after it
  if not allLoaded(link) then return false, 'The game has not loaded this item yet, so its stats are not known. Try again in a moment.', 'loading' end
  if not (InCombatLockdown and InCombatLockdown()) then
    local ch, err = WL.doReadCharacter()
    if not ch and not WL.char then return false, err end
  elseif not WL.char then
    return false, 'You are in combat and your character has not been read yet. Try again after the fight.'
  end
  local p, why = itemPlan(link, worn)
  if not p then return false, why end
  return WL.startJob('Item', p.total, function(j) p.play(j, j.result) end)
end

-- "Item: +5.0 DPS  Set bonus: +7.3 DPS" (signed, coloured), and what the set bonus change is
local function signed(v, err)
  local col = math.abs(v) <= err and 'cccccc' or (v > 0 and '40ff40' or 'ff5050')
  return string.format('|cff%s%+.1f DPS|r |cff999999+-%.1f|r', col, v, err)
end
local function setLines(lines, a, sign)
  lines[#lines + 1] = (a.puts and 'Items: ' or 'Item: ') .. signed(sign * a.itemDiff, a.itemErr) .. '   Set bonus: ' .. signed(sign * a.setDiff, a.setErr)
  local d = sign > 0 and a.set.delta or {}
  if sign < 0 then for k, v in pairs(a.set.delta) do d[k] = -v end end
  local what = WL.describeStats(d, true)
  local any = false
  for _, v in pairs(d) do if v ~= 0 then any = true end end
  lines[#lines + 1] = '|cffaaaaaaSet: ' .. table.concat(a.set.names, ', ') .. ' (' .. (any and what or '') .. (a.set.fx and ((any and ', ' or '') .. 'its effect in the fight') or '') .. ')|r'
  for _, e in ipairs(sign > 0 and a.set.equips or {}) do     -- a bonus against a kind of enemy: which, and whether you fight it
    lines[#lines + 1] = '|cffaaaaaaSet bonus: ' .. WL.fxCountedText({ equip = e }, WL.cfg) .. '|r'
  end
end
-- stats in words; no stat, but an effect that is played in the fight (named below): said so, not "nothing"
local NOTHING = WL.describeStats({}, false)
local function hasEffect(it)
  for _, p in ipairs(it and it.parts or {}) do if p.fx ~= nil or p.hp5 ~= nil then return true end end
  return it ~= nil and (it.fx ~= nil or it.hp5 ~= nil)
end
local function statWords(d, signed, effect)
  local t = WL.describeStats(d, signed)
  return (effect and t == NOTHING) and 'no plain stats, only its effect (below)' or t
end
local function resultText(res)
  local lines = {}
  for i = 1, #res.alts do
    local a = res.alts[i]
    local baseDps = (a.base or res.base).dps
    local pct = baseDps > 0 and 100 * a.diff / baseDps or 0
    if a.worth then
      -- an item you wear, against an empty slot: the loss without it is what it is worth
      lines[#lines + 1] = string.format('You are wearing this. It is worth%s:\n|cff40ff40%.1f DPS|r (%.1f%% of your damage)  |cff999999+-%.1f|r', a.set and ' in total' or '', -a.diff, -pct, a.err)
      if a.set then setLines(lines, a, -1) end
      lines[#lines + 1] = '|cffaaaaaaIt gives: ' .. statWords(res.item.stats, false, hasEffect(res.item)) .. '|r'
    else
      local verdict
      if math.abs(a.diff) <= a.err then verdict = string.format('|cffcccccc%+.1f DPS: about the same|r', a.diff)
      elseif a.diff > 0 then verdict = string.format('|cff40ff40%+.1f DPS|r (%+.1f%%)', a.diff, pct)
      else verdict = string.format('|cffff5050%+.1f DPS|r (%+.1f%%)', a.diff, pct) end
      lines[#lines + 1] = string.format('Instead of %s:\n%s%s  |cff999999+-%.1f|r', a.label, a.set and 'Total: ' or '', verdict, a.err)
      if a.set then setLines(lines, a, 1) end
      local effect = hasEffect(res.item)
      for _, old in pairs(a.items or {}) do effect = effect or hasEffect(old) end
      lines[#lines + 1] = '|cffaaaaaaChange: ' .. statWords(a.delta, true, effect) .. '|r'
    end
    if a.note then lines[#lines + 1] = '|cffaaaaaa' .. a.note .. '|r' end
    local names = {}
    for _, e in ipairs({ a.ench or false, a.newEnch or false }) do
      for k = 1, e and #e.names or 0 do names[#names + 1] = e.names[k] end
    end
    if #names > 0 then
      lines[#lines + 1] = '|cffffb060Enchant' .. (#names > 1 and 's' or '') .. ' ignored: ' .. table.concat(names, ', ') .. '. Both sides are simmed without ' .. (#names > 1 and 'them' or 'it') .. '.|r'
      if a.ench and #a.ench.unread > 0 then lines[#lines + 1] = '|cffffb060Could not be read, so still counted: ' .. table.concat(a.ench.unread, ', ') .. '|r' end
      if a.newEnch and #a.newEnch.unread > 0 then lines[#lines + 1] = '|cffffb060Could not be read, so not counted: ' .. table.concat(a.newEnch.unread, ', ') .. '|r' end
    end
    if a.with then
      local w, now = a.with, res.now.dps
      local wpct = now > 0 and 100 * w.diff / now or 0
      if a.worth then lines[#lines + 1] = string.format('With its enchant: |cff40ff40%.1f DPS|r (%.1f%%)  |cff999999+-%.1f|r', -w.diff, -wpct, w.err)
      else
        lines[#lines + 1] = string.format('With the enchants as they are now:\n|cff%s%+.1f DPS%s|r%s  |cff999999+-%.1f|r', math.abs(w.diff) <= w.err and 'cccccc' or (w.diff > 0 and '40ff40' or 'ff5050'),
          w.diff, math.abs(w.diff) <= w.err and ': about the same' or '', math.abs(w.diff) <= w.err and '' or string.format(' (%+.1f%%)', wpct), w.err)
      end
    end
  end
  -- effects the sim does not know (use effects, procs, odd equip lines): on the new item and on what it would replace
  local function notCounted(name, unknown)
    if not unknown or #unknown == 0 then return end
    local first = unknown[1]
    if #first > 60 then first = first:sub(1, 57) .. '...' end
    lines[#lines + 1] = '|cffffb060Not counted on ' .. name .. ': ' .. first .. (#unknown > 1 and (' (and ' .. (#unknown - 1) .. ' more)') or '') .. '|r'
  end
  -- an effect the fight plays is no item stat: said here that it counts (a use before the pull that lasts the whole fight,
  -- Headmaster's Charge, in what it gives; a proc or use effect, Lord Sakrasis' Scepter or a trinket, as played in the fight)
  local function counted(name, it)
    local t = WL.fxCountedText(it.fx, WL.cfg) or (it.hp5 and ('its ' .. it.hp5 .. ' health per 5 sec., played in the fight')) or nil
    if t then lines[#lines + 1] = '|cffaaaaaaCounted on ' .. name .. ': ' .. t .. '|r' end
  end
  for _, it in ipairs(res.item.parts or { res.item }) do counted(it.name, it); notCounted(it.name, it.unknown) end
  local seen = {}
  for i = 1, #res.alts do
    for _, old in pairs(res.alts[i].items or {}) do
      if not seen[old.link] then seen[old.link] = true; counted(old.name, old); notCounted(old.name, old.unknown) end
    end
  end
  local fewest = res.n
  for i = 1, #res.alts do
    local a = res.alts[i]
    if a.n and a.n < fewest then fewest = a.n end
    if a.with and a.with.n < fewest then fewest = a.with.n end
  end
  -- as you are: with your enchants when they were played as well (the number on the character sheet)
  lines[#lines + 1] = string.format('|cff777777%.1f DPS as you are%s. %s%s%s|r', (res.now or res.base).dps,
    res.plain == false and (res.now and string.format(', %.1f without the enchant', res.base.dps) or ' (without the enchant)') or '',
    fewest < res.n and string.format('Exact enough after %d of %d fights.', fewest, res.n) or string.format('%d fights.', res.n),
    res.now and '' or ' Enchants are not counted.',
    (WL.char and (WL.char.level or 60) < 60) and ' Played at level 60.' or '')
  return table.concat(lines, '\n')
end

-- ---------------------------------------------------------------------------------------------------------------------
-- items simmed without a click on each: everything in your bags, and loot rolls (further down)
-- ---------------------------------------------------------------------------------------------------------------------
-- Their jobs give way at once to a sim you start (startJob's `low`) and rest while you fight; what is left is started
-- again by the frames that look after them. Their answers go where all item answers are (results), not in the last 10.
local BAGS, ROLL = 'Your bags', 'Loot roll'
local ROLL_MS = 8                                         -- a roll's sim starts by itself: never more of a frame than "Stay smooth"
local function inCombat() return InCombatLockdown ~= nil and InCombatLockdown() and true or false end
-- The short form of an answer: the better one of two slots; what the sim did not play on either side of it; nil for what
-- an item you wear is worth. by, lost: the difference in each slot without a change of
-- set bonuses, and what a broken one costs (for the choice of set pieces, WL.setPicks).
local function summary(res)
  local best, by, lost = res.alts[1], {}, {}
  if res.worn or best.worth then return nil end
  for i = 1, #res.alts do
    local a = res.alts[i]
    if a.diff > best.diff then best = a end
    if a.slot then by[a.slot] = a.set and a.itemDiff or a.diff; lost[a.slot] = a.set and math.min(0, a.setDiff) or nil end
  end
  local unplayed, wear = false, true
  for _, it in ipairs(res.item.parts or { res.item }) do
    if #(it.unknown or {}) > 0 then unplayed = true end
    wear = wear and wearable(it)
  end
  for _, old in pairs(best.items or {}) do if #(old.unknown or {}) > 0 then unplayed = true end end
  return { diff = best.diff, err = best.err, label = best.label, unplayed = unplayed, wear = wear, by = by, lost = lost }
end
-- f in a coroutine of its own: its pauses are passed on, its error is caught (a pcall could not be paused in).
local function guarded(f, ...)
  local co = coroutine.create(f)
  local ok, a = coroutine.resume(co, ...)
  while ok and coroutine.status(co) ~= 'dead' do
    coroutine.yield()
    ok, a = coroutine.resume(co)
  end
  return ok, a
end
-- Inside a job: one item simmed as WL.simItem does. planned: its share of the job's fights so far. Returns { sum = its
-- short answer } (the whole one is in results) or { why = a plain sentence }; none = true: you cannot wear it, nothing to
-- say. sure: it stays so until your gear or settings change (none: until you learn to wear it, looked at again each time).
-- set: set pieces together (a line of setRows) in place of the item; link is then the name their answer is kept under.
local function simOne(j, link, cx, planned, set)
  local p, why
  if set then p, why = setPlan(set, cx) else p, why = itemPlan(link, false, cx) end
  if p and p.alts[1].worth then p, why = nil, 'You wear one of these.' end
  j.total = j.total + (p and p.total or 0) - planned
  if not p then return { none = why == 'cannot' or nil, why = why, sure = true } end
  WL.onTick()
  local res, before = {}, j.done
  p.play(j, res)
  j.done = before + p.total
  local r = { text = resultText(res), made = cx.made, sum = summary(res) }
  results[link] = r
  return { sum = r.sum }
end
local function simOneSafe(j, link, cx, planned, set)
  local before = j.done
  local ok, ans = guarded(simOne, j, link, cx, planned, set)
  if ok then return ans end
  WL.lastError = 'item sim: ' .. tostring(ans)
  j.done = before
  return { why = set and 'These items could not be simmed.' or 'This item could not be simmed.' }
end

-- Your bags. bag.rows: every kind of item in them once, the ones of the highest item level first; row.ans is its answer.
-- bag.run: rows are still to be done. bag.stopped: 'you' (Stop), 'gear' or 'settings' (changed on the way: the rest would be
-- against something else than the ones before). bag.sets: set pieces out of the bags put on together (setRows), made when every
-- item has its answer; simmed after them.
local bag
local bagWatch, bagSince = CreateFrame('Frame'), 0        -- shown only while bag.run
bagWatch:Hide()
local function bagsChanged() if WL.onBags then pcall(WL.onBags) end end   -- the window's page; never takes the sims down with it
local function endBags(why)
  if not bag or not bag.run then return end
  bag.run, bag.stopped = false, why
  bagWatch:Hide()
end
local function bagRows()
  local rows, seen = {}, {}
  if not (C_Container and C_Container.GetContainerNumSlots) then return rows end
  for b = 0, 4 do                                         -- the backpack and the four bag slots
    local n = try(C_Container.GetContainerNumSlots, b)
    for slot = 1, (type(n) == 'number' and n or 0) do
      local link = try(C_Container.GetContainerItemLink, b, slot)
      if type(link) == 'string' then
        local _, _, _, equipLoc, icon, classID, subclassID = try(C_Item.GetItemInfoInstant, link)
        local key = WL.warlockType(equipLoc, classID, subclassID) and WL.itemKey(link)
        if key and not seen[key] then
          seen[key] = true
          rows[#rows + 1] = { link = link, icon = icon, equipLoc = equipLoc, slot = WL.ITEM_SLOTS[equipLoc][1], both = #WL.ITEM_SLOTS[equipLoc] > 1,
            where = gameString(equipLoc) or '', ilvl = tonumber((try(C_Item.GetDetailedItemLevelInfo, link))) or 0, at = #rows + 1 }
        end
      end
    end
  end
  table.sort(rows, function(x, y) if x.ilvl ~= y.ilvl then return x.ilvl > y.ilvl end; return x.at < y.at end)
  return rows
end
-- The set pieces in the bags that reach a bonus only together, chosen by what each of them does alone (WL.setPicks): one
-- line for each set and bonus. Lines like the items' (link = the name their answer is kept under).
local function setRows(this)
  local ch, cands, out = this.cx.ch, {}, {}
  local worn = ch and ch.worn and ch.worn.items
  if type(worn) ~= 'table' then return out end
  for i = 1, #this.rows do
    local row = this.rows[i]
    local s, id = row.ans and row.ans.sum, itemID(row.link)
    if s and s.by and WL.setOf(id) and row.slot ~= 17 and row.equipLoc ~= 'INVTYPE_2HWEAPON' then
      cands[#cands + 1] = { id = id, by = s.by, lost = s.lost, uniq = readItem(row.link).uniq, row = row }
    end
  end
  for i, p in ipairs(#cands > 1 and WL.setPicks(worn, cands) or {}) do
    local e = { sid = p.sid, need = p.need, puts = {}, at = i, name = WL.ITEM_SETS[p.sid].name .. ', ' .. p.need .. ' pieces' }
    local key, where = { 'set', p.sid, p.need }, {}
    for k = 1, #p.puts do
      local row, slot = p.puts[k].cand.row, p.puts[k].slot
      e.puts[k] = { slot = slot, link = row.link }
      key[#key + 1], where[k] = slot .. '=' .. row.link, row.where
    end
    e.icon = p.puts[1].cand.row.icon
    e.where = table.concat(where, ', ') .. (p.worn > 0 and ' (you wear ' .. p.worn .. ')' or '')
    e.link = table.concat(key, '|')
    local r = results[e.link]
    if r and r.made == this.cx.made and r.sum and r.sum.wear then e.ans = { sum = r.sum } end
    out[i] = e
  end
  return out
end
-- The items of a line, loaded by the game?
local function rowLoaded(row)
  for i = 1, row.puts and #row.puts or 0 do if not allLoaded(row.puts[i].link) then return false end end
  return row.puts ~= nil or allLoaded(row.link)
end
local LATE = 5                                            -- seconds an item may take to load
local function playBags(j, this, todo, fights)
  local cx, since = this.cx, nil
  j.result.kind = 'bags'
  while this == bag and (#todo > 0 or not this.sets) do
    WL.bagSims()                                          -- ends the run when your gear or settings have changed
    if not this.run then break end
    if #todo == 0 then                                    -- every item has its answer: now the set pieces together
      this.sets = setRows(this)
      for i = 1, #this.sets do
        local e = this.sets[i]
        if not e.ans then todo[#todo + 1] = e; j.total = j.total + fights(e) end
      end
      if #todo == 0 then break end
    end
    local at
    for i = 1, #todo do if rowLoaded(todo[i]) then at = i; break end end
    if at then
      since = nil
      local row = table.remove(todo, at)
      row.ans = simOneSafe(j, row.link, cx, fights(row), row.puts and row or nil)
      bagsChanged()
    else                                                  -- only items the game has not loaded yet are left
      local t = GetTime()
      since = since or t
      if t - since > LATE then
        for i = 1, #todo do todo[i].ans = { why = todo[i].puts and 'The game has not loaded these items.' or 'The game has not loaded this item.' } end
        todo, since = {}, nil
      else coroutine.yield() end
    end
  end
  if this == bag then endBags(this.stopped) end
  bagsChanged()
end
-- Starts what is left of the bags, if nothing else is running or wants to. anew: in place of the list before.
local function feedBags(anew)
  local low = WL.jobGivesWay()
  if not bag or not bag.run or inCombat() or WL.jobRunning() or (low and not (anew and low == BAGS)) or WL.itemWaits() then return end
  local this, todo, total = bag, {}, 0
  local function fights(row) return this.cx.n * (row.both and 2 or 1) end
  for _, list in ipairs({ this.rows, this.sets or {} }) do
    for i = 1, #list do
      local row = list[i]
      if not row.ans then todo[#todo + 1] = row; total = total + fights(row) end
    end
  end
  WL.startJob(BAGS, total, function(j)
    local ok, err = guarded(playBags, j, this, todo, fights)
    if not ok then                                        -- or it would be started again and again
      if this == bag then endBags('you') end
      error(err, 0)
    end
  end, false, inCombat, true)
end
bagWatch:SetScript('OnUpdate', function(_, elapsed)
  bagSince = bagSince + (elapsed or 0)
  if bagSince < 0.2 then return end
  bagSince = 0
  if WL.jobGivesWay() ~= BAGS then feedBags() end         -- a sim of yours or a loot roll took its place: on with the rest
end)
if WL.perfWatch then WL.perfWatch('other', bagWatch) end
-- Every item in your bags that you can wear, against what you wear. What was simmed with the same gear and settings
-- before (also by a click) is taken as it is. Returns true, or false and a plain sentence.
function WL.simBags()
  if not WL.db then return false, 'Not ready yet.' end
  if inCombat() then return false, 'You are in combat. Your bags can be simmed after the fight.' end
  local ch, err = WL.doReadCharacter()
  if not ch and not WL.char then return false, err end
  local cx, why = contextNow()
  if not cx then return false, why end
  local without = {}                                      -- the ones without a number in the list before, if it still counts
  for i = 1, bag and bag.cx.made == cx.made and #bag.rows or 0 do
    local a, link = bag.rows[i].ans, bag.rows[i].link
    if a and a.sure and not (a.none and wearable(readItem(link))) then without[link] = a end   -- learned to wear it since: simmed now
  end
  bag = { rows = bagRows(), cx = cx, worn = wornLinks(), run = false }
  for i = 1, #bag.rows do
    local r = results[bag.rows[i].link]
    if r and r.made == cx.made and r.sum and r.sum.wear then bag.rows[i].ans = { sum = r.sum }
    else bag.rows[i].ans = without[bag.rows[i].link]; bag.run = bag.run or not bag.rows[i].ans end
  end
  if not bag.run then                                     -- every item has its answer already
    bag.sets = setRows(bag)
    for i = 1, #bag.sets do bag.run = bag.run or not bag.sets[i].ans end
  end
  if bag.run then bagSince = 0; bagWatch:Show(); feedBags(true) else bagWatch:Hide() end
  bagsChanged()
  return true
end
-- For the window: nil before the first time, else { rows, sets (nil until the items are done), run, stopped, old = other gear or settings now than then }.
-- old is only worked out again when something it depends on changed. Other gear or settings while the bags run end the run.
-- Your character read again meanwhile (a sim you started does that) with other buffs does not: the list goes on with your
-- numbers of its start, so that all of it is against the same, and is old.
local function sameSettings(cx)                           -- as in the context cx, whatever was read of you since
  local build = WL.characterBuildNow(cx.ch)
  return build ~= nil and madeWith(WL.baseRunKey(build, WL.characterConfig(cx.ch), cx.race, itemFights())) == cx.made
end
local bagLook = {}
function WL.bagSims()
  if not bag then return nil end
  local worn = wornLinks()
  if bagLook.bag ~= bag or bagLook.char ~= WL.char or bagLook.settings ~= WL.db.settings or bagLook.worn ~= worn then
    bagLook = { bag = bag, char = WL.char, settings = WL.db.settings, worn = worn }
    bag.old = madeNow() ~= bag.cx.made
    if bag.run and worn ~= bag.worn then endBags('gear')
    elseif bag.run and bag.old and not sameSettings(bag.cx) then endBags('settings') end
  end
  return bag
end
function WL.bagAnswer(link) local r = results[link]; return r and r.text end   -- the whole answer, as on the item panel

-- ---------------------------------------------------------------------------------------------------------------------
-- the panel: under the item link window, or pinned at the mouse after an Alt+click
-- ---------------------------------------------------------------------------------------------------------------------
local panel
local shown                                               -- what the panel is showing: { link, worn, pinned, name, own = opened from the addon's window }
local running                                             -- the key of the item whose sim is running
local lastRefLink                                         -- the item the item link window showed last time we looked
local panelUpdate                                         -- the panel's own look while it is shown (below)
local WAIT = '|cffaaaaaaPlaying the fights...|r'
local QUEUED = '|cffaaaaaaIts turn comes after the sim that is running.|r'
local LOADING = '|cffaaaaaaThe game is still loading this item...|r'
local CHANGED = '|cffaaaaaaYour settings, gear or buffs have changed since this item was simmed. Press the button for the new number.|r'
local LOAD_WAIT = 5                                       -- seconds an item may take to load
local function keyOf(link, worn) return link .. (worn and '|worn' or '') end
-- One item can wait its turn (the newest click takes the place of the one before): for the sim that is running, or for the
-- game to load it. { link, worn, own, left = seconds it still waits for the game }. Looked at 5 times a second, only then.
local waiting
local waiter, waitSince = CreateFrame('Frame'), 0
waiter:Hide()
local function stopWaiting() waiting = nil; waiter:Hide() end
function WL.itemWaits() return waiting ~= nil end         -- the bags and loot rolls start nothing before it
local function waits(link, worn) return waiting ~= nil and keyOf(waiting.link, waiting.worn) == keyOf(link, worn) end

local function layout(text)
  local head = (shown and shown.pinned) and 18 or 0
  panel.title:SetShown(head > 0); panel.close:SetShown(head > 0)
  panel.button:ClearAllPoints(); panel.button:SetPoint('TOPLEFT', 6, -5 - head)
  panel.text:ClearAllPoints(); panel.text:SetPoint('TOPLEFT', 8, -28 - head)
  panel.text:SetText(text or '')
  local h = (text and text ~= '') and ((panel.text.GetStringHeight and panel.text:GetStringHeight() or 40) + 8) or 0
  panel:SetHeight(30 + head + h)
end
-- a text for an item, if the panel is showing that item
local answer                                              -- the answer on the panel: results[key], nil while it shows something else
local function say(link, worn, text)
  if panel and shown and keyOf(shown.link, shown.worn) == keyOf(link, worn) then answer = nil; layout(text) end
end
-- The waiting item's turn? Returns true when it no longer waits (its sim started, or it cannot be simmed).
local function tryWaiting()
  local w = waiting
  if WL.jobRunning() and not WL.jobIsKills() then say(w.link, w.worn, QUEUED); return false end
  local ok, err, why = WL.simItem(w.link, w.worn)
  if not ok and why == 'loading' and w.left > 0 then say(w.link, w.worn, LOADING); return false end
  stopWaiting()
  if ok then running = keyOf(w.link, w.worn); say(w.link, w.worn, WAIT)
  else say(w.link, w.worn, '|cffffb060' .. tostring(err) .. '|r') end
  return true
end
waiter:SetScript('OnUpdate', function(_, elapsed)
  waitSince = waitSince + (elapsed or 0)
  if waitSince < 0.2 then return end
  local dt = waitSince
  waitSince = 0
  if not waiting or not WL.db or (WL.db.options.itemClick == 'off' and not waiting.own) then stopWaiting(); return end
  if not WL.jobRunning() then waiting.left = waiting.left - dt end
  if tryWaiting() and WL.refresh then WL.refresh() end
end)
-- Stop (the window's button, /wsim stop) also forgets the item that waits and the rest of the bags: nothing starts after it by
-- itself - but for the loot rolls on screen when it was a sim of yours that you stopped: they run out.
local cancelJob = WL.cancelJob
function WL.cancelJob()
  local w = waiting
  stopWaiting()
  endBags('you')
  if WL.dropRolls and not (WL.jobRunning() and not WL.jobIsKills()) then WL.dropRolls() end
  if w then say(w.link, w.worn, '|cffffb060Stopped.|r') end
  return cancelJob()
end
local function start()
  if not shown then return end
  stopWaiting()
  if running == keyOf(shown.link, shown.worn) and WL.jobRunning() then say(shown.link, shown.worn, WAIT)   -- this very item is being simmed
  else
    waiting = { link = shown.link, worn = shown.worn, own = shown.own, left = LOAD_WAIT }
    if not tryWaiting() then waitSince = 0; waiter:Show() end
  end
  if WL.refresh then WL.refresh() end
end
local function create()
  panel = CreateFrame('Frame', 'WarlockSimItemPanel', UIParent, BackdropTemplateMixin and 'BackdropTemplate' or nil)
  panel:SetFrameStrata('TOOLTIP')
  panel:SetSize(260, 30)
  panel:SetClampedToScreen(true); panel:EnableMouse(true)
  if panel.SetBackdrop then
    panel:SetBackdrop({ bgFile = 'Interface\\Buttons\\WHITE8X8', edgeFile = 'Interface\\Tooltips\\UI-Tooltip-Border', edgeSize = 12, insets = { left = 3, right = 3, top = 3, bottom = 3 } })
    panel:SetBackdropColor(0.05, 0.04, 0.08, 0.95); panel:SetBackdropBorderColor(0.58, 0.51, 0.79, 1)
  end
  panel.title = panel:CreateFontString(nil, 'ARTWORK', 'GameFontNormalSmall')
  panel.title:SetPoint('TOPLEFT', 8, -7); panel.title:SetWidth(220); panel.title:SetJustifyH('LEFT')
  if panel.title.SetWordWrap then panel.title:SetWordWrap(false) end
  panel.close = CreateFrame('Button', nil, panel, 'UIPanelCloseButton')
  panel.close:SetSize(22, 22); panel.close:SetPoint('TOPRIGHT', 1, 1)
  panel.close:SetScript('OnClick', function()
    if shown and waits(shown.link, shown.worn) then stopWaiting() end
    shown = nil; panel:Hide()
    lastRefLink = nil                                     -- if the item link window is still open, its own panel comes back
  end)
  panel.button = CreateFrame('Button', nil, panel, 'UIPanelButtonTemplate')
  panel.button:SetSize(120, 20)
  panel.button:SetText('Sim this item')
  panel.button:SetScript('OnClick', start)
  panel.progress = panel:CreateFontString(nil, 'ARTWORK', 'GameFontDisableSmall')
  panel.progress:SetPoint('LEFT', panel.button, 'RIGHT', 8, 0)
  panel.text = panel:CreateFontString(nil, 'ARTWORK', 'GameFontHighlightSmall')
  panel.text:SetWidth(244)
  panel.text:SetJustifyH('LEFT'); panel.text:SetJustifyV('TOP')
  if panel.text.SetSpacing then panel.text:SetSpacing(2) end
  panel:SetScript('OnUpdate', panelUpdate)                -- runs only while the panel is shown
  WL.perfWatch('other', panel)
  panel:Hide()
end
-- Shows the panel for an item. anchor = nil: at the mouse (pinned, with the item's name and a close button). own: from the
-- addon's window, so it also stays with "Sim an item with: Off", which is about clicks on the game's items.
local function show(link, worn, underRef, own)
  if not panel then create() end
  local name = link:match('%[(.-)%]') or 'Item'
  shown = { link = link, worn = worn, pinned = not underRef, name = name, own = own }
  panel.title:SetText(name)
  panel.button:SetText(worn and 'Sim its worth' or 'Sim this item')
  panel:ClearAllPoints()
  if underRef then
    panel:SetPoint('TOPLEFT', ItemRefTooltip, 'BOTTOMLEFT', 0, 2)
  else
    local x, y = GetCursorPosition()
    local scale = UIParent:GetEffectiveScale()
    if type(scale) ~= 'number' or scale <= 0 then scale = 1 end
    panel:SetPoint('TOPLEFT', UIParent, 'BOTTOMLEFT', (x or 0) / scale + 18, (y or 0) / scale - 6)
  end
  local key = keyOf(link, worn)
  local r = results[key]
  answer = nil
  if running == key and WL.jobRunning() then layout(WAIT)
  elseif waits(link, worn) then layout(WL.jobRunning() and QUEUED or LOADING)
  elseif not r then layout('')
  elseif r.made == madeNow() then answer = r; layout(r.text)
  else results[key] = nil; layout(CHANGED) end
  panel:Show()
end

-- The item shown in the item link window right now, if it is one you can wear.
local function refLink()
  local tt = ItemRefTooltip
  if not tt or not tt.IsShown or not tt:IsShown() then return nil end
  local link
  if TooltipUtil and TooltipUtil.GetDisplayedItem then
    local _, l = try(TooltipUtil.GetDisplayedItem, tt)
    link = l
  end
  if not link and tt.GetItem then
    local _, l = try(tt.GetItem, tt)
    link = l
  end
  if type(link) ~= 'string' or isSecret(link) or not link:find('item:', 1, true) then return nil end
  local _, _, _, equipLoc = try(C_Item.GetItemInfoInstant, link)
  if not WL.ITEM_SLOTS[equipLoc or ''] then return nil end
  return link
end
local function enabled() return WL.db ~= nil and WL.db.options.itemClick ~= 'off' end
-- Is the click that is happening right now the one chosen for item sims ("shift-right", "alt-right", ...)?
-- The mouse button and each of Shift, Ctrl and Alt must be exactly as the choice names them.
local function clickMatches()
  local bind = WL.db.options.itemClick or 'shift-right'
  local button = GetMouseButtonClicked and GetMouseButtonClicked()
  if type(button) == 'string' and (button == 'RightButton') ~= (bind:find('right', 1, true) ~= nil) then return false end
  local alt = IsAltKeyDown and IsAltKeyDown() and true or false
  local shift = IsShiftKeyDown and IsShiftKeyDown() and true or false
  local ctrl = IsControlKeyDown and IsControlKeyDown() and true or false
  return alt == (bind:find('alt', 1, true) ~= nil) and shift == (bind:find('shift', 1, true) ~= nil) and ctrl == (bind:find('ctrl', 1, true) ~= nil)
end

-- Loot rolls simmed by themselves (options.rollSim, on by default): the answer stands on the Sim button in place of "Sim".
-- One after the other, never in combat (they wait for its end), only what you can wear. The buttons on screen are looked at
-- 5 times a second anyway (below); each look that finds an item without an answer starts the next sim if it can.
-- rollAnswers: [link] = { sum = nil: nothing to say, made = what it was simmed with (madeNow), stays = whatever changes }.
-- rollWanted: the links without one. rolls: out = when you were last in a fight, from = since when a look at you is waited
-- for, skip = looks to leave out, blocked = none can start now, held = the kills of the History page wait for them, made and
-- seen = the key of now and what it was made of.
local rollAnswers, rollWanted, rolls = {}, {}, { out = GetTime(), skip = 0, seen = {} }
local function rollSimOn() return WL.db ~= nil and WL.db.options.rollSim ~= false end
local function rollWords(link)
  local s = rollSimOn() and rollAnswers[link] and rollAnswers[link].sum
  if not s then return 'Sim' end
  if math.abs(s.diff) <= s.err then return '|cffccccccabout the same|r' end
  return string.format(math.abs(s.diff) < 9.95 and '|cff%s%+.1f DPS|r' or '|cff%s%+.0f DPS|r', s.diff > 0 and '40ff40' or 'ff5050', s.diff)
end
local function rollLabel(b, link)
  local t = rollWords(link)
  if b.words ~= t then
    b.words = t
    b:SetText(t)
    local w = t ~= 'Sim' and b.GetTextWidth and b:GetTextWidth()
    b:SetWidth(t == 'Sim' and 44 or math.max(44, (type(w) == 'number' and w > 0 and w or 76) + 16))
  end
  if rollSimOn() and not rollAnswers[link] then rollWanted[#rollWanted + 1] = link end
end
-- An answer simmed with other settings, gear or buffs than those of now is dropped (and worked out again). The key of now is
-- only made when something it depends on changed.
local function rollsMadeNow(made)
  rolls.made, rolls.seen = made, { char = WL.char, settings = WL.db.settings, worn = wornLinks() }
end
local function dropOldRolls()
  if not WL.db or next(rollAnswers) == nil then return end
  local s = rolls.seen
  if s.char ~= WL.char or s.settings ~= WL.db.settings or s.worn ~= wornLinks() then rollsMadeNow(madeNow()) end
  for link, a in pairs(rollAnswers) do if a.made ~= rolls.made and not a.stays then rollAnswers[link] = nil end end
end
-- Is what was read of you (WL.char) with the items you wear now?
local function readAsWorn()
  local items = WL.char and WL.char.worn and WL.char.worn.items
  if type(items) ~= 'table' then return false end
  for inv = 1, 18 do if try(GetInventoryItemID, 'player', inv) ~= items[inv] then return false end end
  return true
end
-- Your character for a roll: as it was read last. Nobody asked for a reading, so you are only read when you wear something
-- else than then, and only when it is a good moment (WL.waitToRead: right after a kill your procs are still on you; never
-- while you are dead). false: not yet.
local function readForRoll()
  if readAsWorn() then rolls.from = nil; return true end
  if rolls.skip > 0 then rolls.skip = rolls.skip - 1; return false end
  local t = GetTime()
  rolls.from = rolls.from or t
  if WL.waitToRead(t - rolls.out, t - math.max(rolls.out, rolls.from)) <= 0 and WL.doReadCharacter(true) then rolls.from = nil; return true end
  rolls.skip = 4                                          -- again in a second
  return false
end
local function feedRolls()
  rolls.blocked = false
  if #rollWanted == 0 or inCombat() or waiting or (WL.jobRunning() and not WL.jobIsKills()) or WL.jobGivesWay() == ROLL then return end   -- a roll runs out, your kills can wait
  local link
  for i = 1, #rollWanted do if allLoaded(rollWanted[i]) then link = rollWanted[i]; break end end
  if not link then return end
  local _, _, _, equipLoc, _, classID, subclassID = try(C_Item.GetItemInfoInstant, link)
  if not WL.warlockType(equipLoc, classID, subclassID) then rollAnswers[link] = { stays = true }; return end
  if not readForRoll() then rolls.blocked = true; return end
  local cx = contextNow()
  rollsMadeNow(cx and cx.made or madeNow())
  if not cx then rollAnswers[link] = { made = rolls.made }; return end
  local known = results[link]
  if known and known.made == cx.made and known.sum and known.sum.wear then rollAnswers[link] = { sum = known.sum, made = cx.made }; return end
  local n, mine = cx.n * #WL.ITEM_SLOTS[equipLoc], rollAnswers
  WL.startJob(ROLL, n, function(j)
    j.result.kind = 'roll'
    local a = simOneSafe(j, link, cx, n)
    mine[link] = { sum = a.sum, made = cx.made }          -- the table of now: when you put on something else, it is left behind
  end, false, inCombat, ROLL_MS)
end
-- Stop: the rolls on screen are not simmed by themselves any more
function WL.dropRolls()
  for i = 1, #rollWanted do rollAnswers[rollWanted[i]] = rollAnswers[rollWanted[i]] or { stays = true } end
  rolls.held = false
end
-- Is an item of your bags or of a loot roll still to come, also between two of their jobs? The kills of the History page
-- start by themselves after them (WL.onItemsDone). Not for a roll that cannot start yet.
function WL.itemsToCome()
  local yes = bag ~= nil and bag.run
  for i = 1, rollSimOn() and not rolls.blocked and #rollWanted or 0 do yes = yes or not rollAnswers[rollWanted[i]] and allLoaded(rollWanted[i]) end
  if yes then rolls.held = true end
  return yes
end

-- Loot roll icons take left clicks only. Add a Sim button beside a roll for an item with a supported equipment slot.
local rollButtons = {}
local function simRollLink(link)
  if type(link) ~= 'string' or isSecret(link) or not link:find('item:', 1, true) then return nil end
  local _, _, _, equipLoc = try(C_Item.GetItemInfoInstant, link)
  if not WL.ITEM_SLOTS[equipLoc or ''] then return nil end
  return link
end
local function rollLink(f)
  if not f or not f.IsShown or not f:IsShown() then return nil end
  local id = f.rollID
  if id == nil or isSecret(id) or not GetLootRollItemLink then return nil end
  return simRollLink(try(GetLootRollItemLink, id))
end
local function rollButton(parent, linkOnClick)
  local b = CreateFrame('Button', nil, parent, 'UIPanelButtonTemplate')
  b:SetSize(44, 22); b:SetText('Sim'); b:SetFrameStrata('DIALOG')
  b:SetScript('OnClick', function(self)
    local link = self.link
    if linkOnClick then link = linkOnClick(self) end
    if not link then return end
    show(link, false, false)
    start()
  end)
  b:SetScript('OnEnter', function(self)
    GameTooltip:SetOwner(self, 'ANCHOR_LEFT')
    GameTooltip:SetText("Xn's Warlock Sim")
    GameTooltip:AddLine('Sims this item against the one you wear in its slot.', 1, 1, 1, true)
    local s = self.link and rollSimOn() and rollAnswers[self.link] and rollAnswers[self.link].sum
    if s then
      GameTooltip:AddLine(string.format('%+.1f DPS +-%.1f instead of %s.%s Click for the whole answer.', s.diff, s.err, s.label, s.unplayed and ' An effect on these items is not counted.' or ''), 1, 0.82, 0, true)
    end
    GameTooltip:Show()
  end)
  b:SetScript('OnLeave', function() GameTooltip:Hide() end)
  b:Hide()
  return b
end

local addonRollButtons = {}
local function addonRollLink(id, link)
  if type(id) ~= 'number' or isSecret(id) then return end
  if isSecret(link) then return end
  if not link then link = try(GetLootRollItemLink, id) end
  return simRollLink(link), id
end
local function ellesmereRollLink(row)
  local data = row.data
  if type(data) ~= 'table' or data.closed or data.done then return end
  return addonRollLink(data.rollID, data.link)
end
local function elvRollLink(bar)
  return addonRollLink(bar.rollID, bar.button and bar.button.link)
end
local function elvRollEdges(bar)
  local icon = bar.button
  local questIcon = icon and icon.questIcon
  local left, right = questIcon and questIcon:IsShown() and questIcon or icon or bar, bar
  -- ElvUI can put the Need/Greed/Pass controls outside a narrow bar.
  local needLeft, passRight = bar.need and bar.need:GetLeft(), bar.pass and bar.pass:GetRight()
  local xLeft, xRight = left:GetLeft(), right:GetRight()
  if needLeft and xLeft and needLeft < xLeft then left = bar.need end
  if passRight and xRight and passRight > xRight then right = bar.pass end
  return left, right
end
local function positionAddonRollButton(b, row, edges)
  -- A fixed-height button could overlap the one on the next compact roll bar.
  local height = row:GetHeight()
  local scale = height > 0 and math.min(1, height / b:GetHeight()) or 1
  if b.rowScale ~= scale then b:SetScale(scale); b.rowScale = scale end

  local needed = (b:GetWidth() + 2) * scale
  local anchor, onRight = row, false
  if edges then
    -- ElvUI's clickable item icon is outside the bar on the left.
    local left, right = edges(row)
    local xRight, screenRight = right:GetRight(), UIParent:GetRight()
    onRight = not xRight or not screenRight
      or (xRight + needed) * row:GetEffectiveScale() <= screenRight * UIParent:GetEffectiveScale()
    anchor = onRight and right or left
  else
    local left = row:GetLeft()
    onRight = left ~= nil and left < needed
  end
  local y = 0
  if anchor ~= row then
    -- ElvUI can draw its roll controls above the bar. Keep Sim centered on the row.
    local _, rowY = row:GetCenter()
    local _, anchorY = anchor:GetCenter()
    if rowY and anchorY then
      y = (rowY * row:GetEffectiveScale() - anchorY * anchor:GetEffectiveScale()) / b:GetEffectiveScale()
    end
  end
  if b.rollAnchor == anchor and b.onRight == onRight and b.rollY == y then return end
  b:ClearAllPoints()
  if onRight then b:SetPoint('LEFT', anchor, 'RIGHT', 2, y)
  else b:SetPoint('RIGHT', anchor, 'LEFT', -2, y) end
  b.rollAnchor, b.onRight, b.rollY = anchor, onRight, y
end
local function updateAddonRollButton(row, linkFor, on, edges)
  local link, id
  if on and row:IsVisible() then link, id = linkFor(row) end
  local b = addonRollButtons[row]
  if link and not b then
    b = rollButton(row, function(self)
      if not enabled() or not self:IsVisible() then return end
      -- The row may have ended or been reused since the last update.
      local ok, current, rollID = pcall(linkFor, row)
      if ok and rollID == self.rollID and current == self.link then return current end
    end)
    addonRollButtons[row] = b
  end
  if b then
    b.link, b.rollID = link, id
    if link then rollLabel(b, link); positionAddonRollButton(b, row, edges) end
    b:SetShown(link ~= nil)
  end
end
-- These rows belong to other addons: should one ever look different, only its button is gone, the item panel goes on.
local function tryAddonRollButton(row, linkFor, on, edges)
  if pcall(updateAddonRollButton, row, linkFor, on, edges) then return end
  local b = addonRollButtons[row]
  if b then b.link, b.rollID = nil, nil; b:Hide() end
end
-- the names of the roll frames, made once (not a new text at every look)
local GROUP_LOOT, ELV_BARS = {}, {}
for i = 1, 8 do GROUP_LOOT[i] = 'GroupLootFrame' .. i end
local function elvBar(i)
  local name = ELV_BARS[i]
  if not name then name = 'ElvUI_LootRollFrame' .. i; ELV_BARS[i] = name end
  return _G[name]
end
-- EllesmereUI's rows, handed over as they come (no table made for them); true when one of them is shown
local function ellesmereRows(on, any, ...)
  for i = 1, select('#', ...) do
    local row = (select(i, ...))
    tryAddonRollButton(row, ellesmereRollLink, on)
    if row.IsVisible and row:IsVisible() then any = true end
  end
  return any
end
-- Returns true when a roll bar of these addons is shown.
local function updateAddonRollButtons(on)
  local any = false
  -- EllesmereUI QoL pools rows under an anchor. Its preview rows have no roll ID.
  local anchor = _G.EllesmereUILootRolls
  if anchor and anchor:IsVisible() then any = ellesmereRows(on, any, anchor:GetChildren()) end
  -- ElvUI creates its numbered bars in order up to the user's configured limit.
  local i, bar = 1, elvBar(1)
  while bar do
    tryAddonRollButton(bar, elvRollLink, on, elvRollEdges)
    if bar.IsVisible and bar:IsVisible() then any = true end
    i = i + 1
    bar = elvBar(i)
  end
  return any
end

-- Returns true while a roll popup or roll bar is shown (the look goes on while there is one).
local function updateRollButtons()
  local on, any = enabled(), false
  for i = #rollWanted, 1, -1 do rollWanted[i] = nil end
  dropOldRolls()
  for i = 1, 8 do
    local f = _G[GROUP_LOOT[i]]
    if not f and not rollButtons[i] then break end
    if f and f.IsShown and f:IsShown() then any = true end
    local link = on and rollLink(f) or nil
    local b = rollButtons[i]
    if link and not b then b = rollButton(UIParent); rollButtons[i] = b end
    if b then
      if link then
        if b.owner ~= f then b:ClearAllPoints(); b:SetPoint('RIGHT', f, 'LEFT', -2, 0); b.owner = f end
        b.link = link
        rollLabel(b, link)
        if not b:IsShown() then b:Show() end
      elseif b:IsShown() then b.link = nil; b:Hide() end
    end
  end
  local ok, addons = pcall(updateAddonRollButtons, on)
  any = any or (ok and addons) or false
  if any then feedRolls()                                  -- the next rolls: afresh
  else rolls.from, rolls.skip, rolls.blocked = nil, 0, false; if next(rollAnswers) then rollAnswers = {} end end
  if rolls.held and not WL.jobGivesWay() and not WL.itemsToCome() then
    rolls.held = false
    if WL.onItemsDone then pcall(WL.onItemsDone) end
  end
  return any
end

-- Nothing here runs while nothing is to be seen:
--   the roll buttons are looked at 5 times a second from a loot roll's start (START_LOOT_ROLL and the like) as long as a
--   roll popup or bar is shown, and at least ROLL_AFTER seconds (other addons make their bars a moment after the event);
--   in a group also once a second, so that a roll is not missed if the events come in another way;
--   the panel under the item link window looks at that window only while it is open (a frame of the addon's own on it);
--   the panel itself shows its progress only while it is shown.
local ROLL_AFTER = 3
local rollWatch, rollSince, rollLeft = CreateFrame('Frame'), 0, 0
rollWatch:Hide()
rollWatch:SetScript('OnUpdate', function(self, elapsed)
  rollSince, rollLeft = rollSince + (elapsed or 0), rollLeft - (elapsed or 0)
  if rollSince < 0.2 then return end
  rollSince = 0
  if not updateRollButtons() and rollLeft <= 0 then self:Hide() end
end)
local function rollsComing()
  rollLeft, rollSince = ROLL_AFTER, 1                       -- the first look at the next frame
  rollWatch:Show()
end
local rollSlow, slowSince = CreateFrame('Frame'), 0         -- once a second, shown only while you are in a group
rollSlow:Hide()
rollSlow:SetScript('OnUpdate', function(_, elapsed)
  slowSince = slowSince + (elapsed or 0)
  if slowSince < 1 then return end
  slowSince = 0
  if not rollWatch:IsShown() and updateRollButtons() then rollsComing() end
end)
local rollEvents = CreateFrame('Frame')
rollEvents:RegisterEvent('START_LOOT_ROLL'); rollEvents:RegisterEvent('CANCEL_LOOT_ROLL'); rollEvents:RegisterEvent('CANCEL_ALL_LOOT_ROLLS')
rollEvents:RegisterEvent('PLAYER_EQUIPMENT_CHANGED'); rollEvents:RegisterEvent('PLAYER_REGEN_ENABLED')
rollEvents:RegisterEvent('LOOT_ROLLS_COMPLETE'); rollEvents:RegisterEvent('GROUP_ROSTER_UPDATE'); rollEvents:RegisterEvent('PLAYER_ENTERING_WORLD')
rollEvents:SetScript('OnEvent', function(_, event)
  if event == 'PLAYER_EQUIPMENT_CHANGED' then               -- the answers were against what you wore
    local keep = {}
    for link, a in pairs(rollAnswers) do if a.stays then keep[link] = a end end
    rollAnswers, rolls.skip = keep, 0
  elseif event == 'PLAYER_REGEN_ENABLED' then rolls.out = GetTime()
  elseif event == 'GROUP_ROSTER_UPDATE' or event == 'PLAYER_ENTERING_WORLD' then
    rollSlow:SetShown(try(IsInGroup) and true or false)
  else
    rollsComing()
  end
end)

-- the item link window: its panel follows it; a newly opened link takes the panel over from a pinned item
local function lookAtRef()
  if not enabled() then
    if shown and shown.own then return end
    if panel and panel:IsShown() then panel:Hide() end
    shown = nil
    return
  end
  local link = refLink()
  if link ~= lastRefLink then
    lastRefLink = link
    if link then show(link, nil, true)
    elseif shown and not shown.pinned then shown = nil; panel:Hide() end
  end
end
-- the item link window closed: its panel goes with it (a pinned one stays); the same link opened again brings it back
local function refClosed()
  lastRefLink = nil
  if shown and not shown.pinned and waits(shown.link, shown.worn) then stopWaiting() end
  if shown and not shown.pinned then shown = nil; if panel then panel:Hide() end end
end
local refWatch, refSince
local function attachRef()
  if refWatch or not ItemRefTooltip then return end
  refWatch, refSince = CreateFrame('Frame', nil, ItemRefTooltip), 0
  refWatch:SetScript('OnUpdate', function(_, elapsed)
    refSince = refSince + (elapsed or 0)
    if refSince < 0.2 then return end
    refSince = 0
    lookAtRef()
  end)
  refWatch:SetScript('OnShow', function() refSince = 1 end)   -- opened: a look at the next frame
  refWatch:SetScript('OnHide', refClosed)
  WL.perfWatch('other', refWatch, function() return refSince == 0 end)
end
attachRef()
-- The answer on the panel was simmed with other gear or settings than those of now: said instead of it. The comparison (the
-- settings as text) is only made when the character was read again, the settings were saved or a worn item changed.
local lookedAt = {}
local function checkAnswer()
  if not answer or WL.jobRunning() then return end
  local worn = wornLinks()
  if lookedAt.answer == answer and lookedAt.char == WL.char and lookedAt.settings == WL.db.settings and lookedAt.worn == worn then return end
  lookedAt = { answer = answer, char = WL.char, settings = WL.db.settings, worn = worn }
  if answer.made ~= madeNow() then results[keyOf(shown.link, shown.worn)] = nil; say(shown.link, shown.worn, CHANGED) end
end
-- the panel, while it is shown: switched off, its link window closed, the progress of its sim
local panelSince = 0
panelUpdate = function(_, elapsed)
  panelSince = panelSince + (elapsed or 0)
  if panelSince < 0.2 then return end
  panelSince = 0
  if not enabled() and not (shown and shown.own) then panel:Hide(); shown = nil; return end
  if (lastRefLink or (shown and not shown.pinned)) and not (ItemRefTooltip and ItemRefTooltip:IsShown()) then refClosed() end
  if not shown then return end
  local done, total = WL.jobProgress()
  local text = (done and running == keyOf(shown.link, shown.worn)) and string.format('%d%%', math.floor(total > 0 and 100 * done / total or 0)) or ''
  if panel.progress.wlText ~= text then panel.progress.wlText = text; panel.progress:SetText(text) end
  if panel.button.SetEnabled then
    panel.button:SetEnabled(not waits(shown.link, shown.worn) and not (running == keyOf(shown.link, shown.worn) and WL.jobRunning()))
  end
  checkAnswer()
end

-- The chosen click on an item (bags, character sheet, vendor, loot, quest reward: everything the game sends through its
-- handler for modified item clicks). Any other click keeps its usual meaning only.
local function onModifiedItemClick(link, itemLocation)
  if not enabled() or type(link) ~= 'string' or isSecret(link) then return end
  if not clickMatches() then return end
  if not link:find('item:', 1, true) then return end
  local _, _, _, equipLoc = try(C_Item.GetItemInfoInstant, link)
  if not WL.ITEM_SLOTS[equipLoc or ''] then return end
  -- items on the character sheet are handled by the other hook below (the game does not send every click on them here)
  if type(itemLocation) == 'table' and itemLocation.IsEquipmentSlot and try(itemLocation.IsEquipmentSlot, itemLocation) then return end
  show(link, false, false)
  start()
end
-- The chosen click on a slot of the character sheet: the item you wear there, against an empty slot. Its own hook,
-- because the game ends some clicks on a slot (Shift + right-click, its "socket this item" click) before they reach the
-- general handler above.
local function onCharacterSlotClick(slot)
  if not enabled() or not clickMatches() then return end
  local id = type(slot) == 'table' and slot.GetID and try(slot.GetID, slot)
  if type(id) ~= 'number' then return end
  local link = try(GetInventoryItemLink, 'player', id)
  if type(link) ~= 'string' or not link:find('item:', 1, true) then return end
  local _, _, _, equipLoc = try(C_Item.GetItemInfoInstant, link)
  if not WL.ITEM_SLOTS[equipLoc or ''] then return end
  show(link, true, false)
  start()
end
-- Post-hooks (hooksecurefunc): they run after the game's own function and cannot change or block what it does.
local hooked = {}
local function hookClicks()
  if not hooksecurefunc then return end
  if not hooked.items and HandleModifiedItemClick then
    hooked.items = true
    hooksecurefunc('HandleModifiedItemClick', function(link, itemLocation) pcall(onModifiedItemClick, link, itemLocation) end)
  end
  if not hooked.slots and PaperDollItemSlotButton_OnModifiedClick then
    hooked.slots = true
    hooksecurefunc('PaperDollItemSlotButton_OnModifiedClick', function(slot) pcall(onCharacterSlotClick, slot) end)
  end
end
hookClicks()
local late = CreateFrame('Frame')                           -- once more at login, in case the game made its functions after this file was read
late:RegisterEvent('PLAYER_LOGIN')
late:SetScript('OnEvent', function() hookClicks(); attachRef() end)
-- /wsim perf (the panel and the watcher on the item link window: where they are made)
WL.perfWatch('other', waiter, function() return waitSince == 0 end)
WL.perfWatch('other', rollWatch, function() return rollSince == 0 end)
WL.perfWatch('other', rollSlow, function() return slowSince == 0 end)
WL.perfWatch('other', rollEvents)

-- The last 10 item sims of this character, newest first (WarlockSimDB.chars[...].items): the window's Items page lists
-- them, a click sims the item again. { link, worn, text } - text is the short answer ("+14.2 DPS", one per ring / trinket).
local HISTORY = 10
function WL.itemHistory()
  local e = WL.charStore(false)
  return (e and type(e.items) == 'table') and e.items or {}
end
local function shortAnswer(res)
  local parts = {}
  for i = 1, #res.alts do
    local a = res.alts[i]
    local v = a.worth and -a.diff or a.diff
    local col = math.abs(a.diff) <= a.err and 'cccccc' or ((v > 0 or a.worth) and '40ff40' or 'ff5050')
    parts[#parts + 1] = string.format('|cff%s%s%.1f|r', col, (v >= 0 and not a.worth) and '+' or '', v)
  end
  return (res.alts[1] and res.alts[1].worth and 'worth ' or '') .. table.concat(parts, ' / ') .. ' DPS'
end
local function remember(res)
  local e = WL.charStore(true)
  if not e or not res.link or not res.alts or #res.alts == 0 then return end
  local list = type(e.items) == 'table' and e.items or {}
  for i = #list, 1, -1 do if list[i].link == res.link and (list[i].worn and true or false) == (res.worn and true or false) then table.remove(list, i) end end
  table.insert(list, 1, { link = res.link, worn = res.worn and true or nil, text = shortAnswer(res) })
  for i = #list, HISTORY + 1, -1 do list[i] = nil end
  e.items = list
end
-- a click on the Items page: the panel opens at the mouse and the item is simmed again
function WL.simItemAgain(i)
  local h = WL.itemHistory()[i]
  if not h then return end
  show(h.link, h.worn, false, true)
  start()
end

-- a click on an item of the bag list: the panel opens with its answer, or sims it when there is none that still counts
function WL.showBagItem(link)
  show(link, false, false, true)
  if not answer then start() end
end

-- called by the window's code when a job ends
function WL.onItemResult(res, err)
  local key = (res and keyOf(res.link, res.worn)) or running
  running = nil
  if not key then return end
  if res then results[key] = { text = resultText(res), made = res.made, sum = summary(res) }; remember(res) end   -- a sim that was stopped or failed leaves no answer
  if panel and shown and keyOf(shown.link, shown.worn) == key then
    answer = res and results[key] or nil
    layout(res and results[key].text or ('|cffffb060' .. tostring(err) .. '|r'))
  end
end
