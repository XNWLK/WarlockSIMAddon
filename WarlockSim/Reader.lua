-- Reads your character from the game: race, level, talents, demon, the character sheet's spell numbers and the buffs
-- on you. Everything is read with care: the Forever client hides numbers from addons in combat ("secret values"), so
-- nothing is read then, and every call is wrapped so that a missing function or a hidden value becomes a note, not an error.
local ADDON, WL = ...
if WL.notWarlock then return end   -- not a Warlock: nothing of the addon loads (Class.lua)

local function isSecret(v) return issecretvalue ~= nil and issecretvalue(v) or false end
-- f(...) -> its results, or nil when the function is missing, fails, or its first result is hidden
-- every value the game returns is passed on (GetItemInfoInstant's weapon sub-class is its 7th: a fixed list of six lost it)
local function pass(ok, ...)
  if not ok or isSecret((...)) then return nil end
  return ...
end
local function try(f, ...)
  if type(f) ~= 'function' then return nil end
  return pass(pcall(f, ...))
end
local function num(v) return (type(v) == 'number' and not isSecret(v)) and v or nil end

local RACE_BY_FILE = { Human = 'human', Gnome = 'gnome', Orc = 'orc', Scourge = 'undead', Undead = 'undead', Troll = 'troll' }
local PET_BY_NPC = { ['416'] = 'imp', ['1863'] = 'succubus', ['417'] = 'felhunter', ['1860'] = 'voidwalker' }
-- Demonic Sacrifice's buff per demon. Forever changed what the sacrifices do (Imp +15% Shadow, Succubus +15% Fire,
-- Voidwalker mana, Felhunter health). Seen in the game (Xn's dumps):
--   Imp sacrificed       = Burning Shadow 18789, "Shadow damage done increased by 15%" (2026-11-23; classic: the
--                          Imp's Burning Wish, same spell id, new name and effect; it was read as the Succubus before)
--   Felhunter sacrificed = Fel Stamina 18790 (2026-11-19; classic: the Voidwalker's)
--   Succubus sacrificed  = Touch of Fire, "Fire damage done increased by 15%" (Xn's screenshot, 2026-11-23; its spell id
--                          not seen: 18791 inferred, the classic Succubus's, as the Imp kept its own)
-- Not seen yet: Voidwalker = 18792 (a guess: the classic Felhunter's, as the Felhunter took the Voidwalker's).
-- Matched by spell id first; a name only when no id matched, and only the names seen in Forever (the classic names now
-- belong to other demons' ids or effects, so they are not used).
local SACRIFICE_AURAS = {
  { 'imp', 18789, 'Burning Shadow' }, { 'felhunter', 18790, 'Fel Stamina' }, { 'succubus', 18791, 'Touch of Fire' }, { 'voidwalker', 18792 },
}
-- Raid buffs of the sim that can sit on you as a buff, with the names they go by.
local BUFF_NAMES = {
  arcaneIntellect = { 'Arcane Intellect', 'Arcane Brilliance' },
  markOfTheWild = { 'Mark of the Wild', 'Gift of the Wild' },
  fortitude = { 'Power Word: Fortitude', 'Prayer of Fortitude' },
  divineSpirit = { 'Divine Spirit', 'Prayer of Spirit' },
  blessingOfKings = { 'Blessing of Kings', 'Greater Blessing of Kings' },
  blessingOfWisdom = { 'Blessing of Wisdom', 'Greater Blessing of Wisdom' },
  concentrationAura = { 'Concentration Aura' },
  manaSpring = { 'Mana Spring', 'Mana Spring Totem' },
  moonkinAura = { 'Moonkin Aura', 'Moonkin Form', 'Leader of the Pack' },   -- sim v283: either Druid's aura, 3% crit; they do not add up
  atieshWarlock = {}, atieshMage = {}, atieshDruid = {},
}
-- The same buffs under other spell ids: the group versions (a name of their own) and the auras a totem or a form puts on
-- you, from the client's data. With them the names are known in every language of the game: a lower rank has the same name.
local BUFF_IDS = {
  arcaneIntellect = { 23028 }, markOfTheWild = { 21849, 21850 }, fortitude = { 21562, 21564 }, divineSpirit = { 27681 },
  blessingOfKings = { 25898 }, blessingOfWisdom = { 25894, 25918 }, manaSpring = { 5677, 10491, 10493, 10494 }, moonkinAura = { 24907, 24932 },
}
-- The Atiesh auras share one name, so only their spell id tells them apart. Blood Pact is not looked for: it can be
-- your own Imp's, which the sim does not add, so it stays part of your numbers.
local ID_ONLY = { atieshWarlock = true, atieshMage = true, atieshDruid = true }

local function spellName(id)
  if not id then return nil end
  local n = C_Spell and try(C_Spell.GetSpellName, id)
  return type(n) == 'string' and n or nil
end

-- Items whose use is a buff put up before the pull (WL.ITEM_FX prepull) -> the spell of that buff. It can also come from
-- another member of the party.
local PREPULL_AURA = { [13937] = 18264 }                   -- Headmaster's Charge
-- Items whose bonus is a buff of its own on you only while it holds (sim v283; spell ids from the game's data) -> that spell:
-- Fang of the Forlorn in Snowy areas, Black Horn Necklace in cities, Legwraps of Gathering Flame after 5 s without moving.
-- The zone trinkets the same way: each has a spell of its own for its bonus in Forest / Grassland (Briarwood Reed: Swamp)
-- beside the one that always counts. By id only: both spells of an item have the same name.
local SITU_AURA = { [278223] = 1306905, [279863] = 1320332, [278970] = 1309243,
  [12930] = 1318327, [270225] = 1318002, [270276] = 1318003,                           -- spell power
  [21565] = 1317444, [21566] = 1315971,                                                -- Spell Pierce
  [271903] = 1318132, [271905] = 1316054, [272059] = 1316056, [272061] = 1318125 }     -- mana per 5 s

-- The buffs on you: a list of { name, id }, and whether they could be read. One whose name the game hides is kept by its id;
-- the third value counts those with neither.
local function readAuras()
  local list, hidden = {}, 0
  if not (C_UnitAuras and C_UnitAuras.GetAuraDataByIndex) then return list, false end
  for i = 1, 80 do
    local a = try(C_UnitAuras.GetAuraDataByIndex, 'player', i, 'HELPFUL')
    if type(a) ~= 'table' then break end
    local name, id = a.name, a.spellId
    if isSecret(name) or type(name) ~= 'string' then name = nil end
    id = num(id)
    if name or id then list[#list + 1] = { name = name, id = id } else hidden = hidden + 1 end
  end
  return list, true, hidden
end

-- Is a buff on you that ends within `within` seconds? The seconds until the last of them is gone, 0 when there is none, nil
-- when the game does not show it.
function WL.shortBuffs(within)
  local get, left = C_UnitAuras and C_UnitAuras.GetAuraDataByIndex, 0
  if not get then return nil end
  for i = 1, 80 do
    local ok, a = pcall(get, 'player', i, 'HELPFUL')
    if not ok or isSecret(a) then return nil end
    if type(a) ~= 'table' then break end
    if isSecret(a.expirationTime) then return nil end
    local s = (num(a.expirationTime) or 0) - GetTime()
    if s > left and s <= within then left = s end
  end
  return left
end
-- The demon that is out now (the sim's key), or nil.
function WL.demonOut()
  local guid = try(UnitExists, 'pet') and try(UnitGUID, 'pet')
  if type(guid) ~= 'string' or isSecret(guid) then return nil end
  local _, _, _, _, _, npc = strsplit('-', guid)
  return PET_BY_NPC[npc or '']
end

-- The world buffs on you (WL.WORLD_BUFFS): `on` = the keys of those that count, `idle` = the names of those that do nothing
-- here, and `used` = { [index in auras] = true }. inRaid: you are in a raid instance: only one whose hidden aura with the
-- stats is on you counts there, and one whose text names no raid. Both spells of one buff on you count once.
function WL.worldBuffsOnYou(auras, inRaid)
  local on, idle, used, known, had = {}, {}, {}, {}, {}
  for _, w in ipairs(WL.WORLD_BUFFS) do for _, id in ipairs({ w.outer, w.outer2 or w.outer, w.inner or w.outer }) do known[id] = true end end
  for _, w in ipairs(WL.WORLD_BUFFS) do
    local own, seen, works = spellName(w.outer), false, false
    for i, a in ipairs(type(auras) == 'table' and auras or {}) do
      local named = not w.byId and not known[a.id or 0] and a.name ~= nil and (a.name == w.name or a.name == own)
      if (w.inner and a.id == w.inner) or a.id == w.outer or (w.outer2 and a.id == w.outer2) or named then
        seen, used[i] = true, true
        if a.id == w.inner or w.anywhere or not inRaid then works = true end
      end
    end
    if seen and not had[w.name] then
      had[w.name] = true
      if works then on[#on + 1] = w.key else idle[#idle + 1] = w.name end
    end
  end
  return on, idle, used
end
-- What was taken off for them, in words: "Rallying Cry of the Dragonslayer (80 spell power, 10% crit)".
local STAT_NAMES = { { 'int', 'Intellect' }, { 'spi', 'Spirit' }, { 'sta', 'Stamina' } }
local function worldBuffWords(w)
  local p, pct = {}, w.pct or {}
  if w.sp then p[#p + 1] = w.sp .. ' spell power' end
  if w.critPct then p[#p + 1] = w.critPct .. '% crit' end
  if w.all then p[#p + 1] = w.all .. ' to all stats' end
  if pct.int and pct.int == pct.spi and pct.int == pct.sta then p[#p + 1] = pct.int .. '% of all stats'
  else for _, s in ipairs(STAT_NAMES) do if pct[s[1]] then p[#p + 1] = pct[s[1]] .. '% ' .. s[2] end end end
  return w.name .. ' (' .. table.concat(p, ', ') .. ')'
end
local function worldBuffNotes(notes, on, idle, blessing)
  local is, off = {}, {}
  for _, k in ipairs(on) do is[k] = true end
  for _, w in ipairs(WL.WORLD_BUFFS) do
    if is[w.key] and w.damage then
      notes[#notes + 1] = w.name .. ' is on you: its ' .. w.damage .. '% damage is in none of your numbers, so there was nothing to take off. It is not counted.'
    elseif is[w.key] then off[#off + 1] = worldBuffWords(w) end
  end
  if #off > 0 then notes[#notes + 1] = 'World buffs on you, taken off your numbers and not counted: ' .. table.concat(off, ', ') .. '.' end
  if blessing then
    local c = WL.DEFAULT_CONFIG.consumables.worldBuff
    notes[#notes + 1] = c.name .. ' is on you and was taken off your numbers. It counts only when you tick it in Raid setup (' .. c.cat .. ').'
  end
  if #idle > 0 then notes[#notes + 1] = 'World buffs that do nothing in a raid, so nothing was taken off: ' .. table.concat(idle, ', ') .. '.' end
end

-- The consumables of the Raid setup that can be in your character sheet's numbers: potions, runes and explosives are used
-- in the fight; the stone has its own choice; one that works against some bosses only (`vs`) is never on the sheet.
local function onSheet(c) return not (c.manaRestore or c.spPotion or c.explosive or c.group == 'stone' or c.vs) end
-- Is a Spellstone on your weapon? By the weapon's own tooltip, which names what is on it for a time ("Major Spellstone (55 min)"):
-- the stone's enchant id is not known yet. The first line is the weapon's name. (Not seen in Forever yet: the words of that line.)
local function spellstoneOn()
  local data = C_TooltipInfo and try(C_TooltipInfo.GetInventoryItem, 'player', 16)
  if type(data) ~= 'table' or type(data.lines) ~= 'table' then return false end
  local own = C_Item and try(C_Item.GetItemNameByID, WL.DEFAULT_CONFIG.consumables.majorSpellstone.id)   -- its name in the game's language
  own = type(own) == 'string' and own ~= '' and own:lower() or nil
  for i = 2, #data.lines do
    local l = data.lines[i]
    local text = type(l) == 'table' and l.leftText
    if type(text) == 'string' and not isSecret(text) then
      text = text:lower()
      if text:find('spellstone', 1, true) or (own and text:find(own, 1, true)) then return true end
    end
  end
  return false
end
local OIL_BY_ENCHANT = { [2627] = 'wizardOil', [2628] = 'brilliantWizardOil', [2685] = 'blessedWizardOil' }
-- The buff of an item the game does not say the spell of (GetItemSpell is empty until the game has loaded the item).
-- Elixir of the Mongoose: the classic spell id of its buff (not seen in Forever yet; its buff carries the item's name too).
local CONSUMABLE_BUFF = { flaskSupremePower = 17628, greaterArcaneElixir = 17539, shadowPower = 11474, firePower = 7844, spiritOfZanza = 24382,
                          cerebralCortex = 10692, kreegsStout = 22790, elixirMongoose = 17538 }
-- The same for buffs whose name is not the item's and whose spell id the sim does not list: their name (the classic names of
-- the Blasted Lands buffs; not seen in Forever yet). The Rumsey Rums' buffs carry the item's name, which is looked for anyway.
local CONSUMABLE_BUFF_NAME = { cerebralCortex = 'Infallible Mind', gizzardGum = 'Spiritual Domination', lungJuiceCocktail = 'Spirit of Boar' }
-- Sim v268: the world buff is a spell, not an item (its id is no item's): Warchief's Blessing (16609) / Might of Stormwind
-- (460939), and the haste auras the sim names for them (1304594 / 1304678). Looked for by these ids and names only.
local SPELL_BUFF = { worldBuff = { ids = { 16609, 460939, 1304594, 1304678 }, names = { "Warchief's Blessing", 'Might of Stormwind' } } }
local function spellBuffOn(sb, byId, byName)
  for _, id in ipairs(sb.ids) do
    if byId[id] then return true end
    local n = spellName(id)
    if n and byName[n] then return true end
  end
  for _, n in ipairs(sb.names) do if byName[n] then return true end end
  return false
end
-- Which of the sim's consumables are on you, ticked or not: a sorted list of their keys. auras = { { name, id }, ... } (id
-- can be missing); oil = false: the weapon is not looked at. Foods cannot be told apart: all of them when you are fed.
function WL.consumablesOnYou(auras, oil)
  local byId, byName, noId, out = {}, {}, {}, {}
  for _, a in ipairs(type(auras) == 'table' and auras or {}) do
    local name, id = type(a) == 'table' and type(a.name) == 'string' and a.name or nil, type(a) == 'table' and num(a.id) or nil
    if name then byName[name] = true; if not id then noId[name] = true end end
    if id then byId[id] = true end
  end
  local fed = byName['Well Fed'] or byName[spellName(24870) or 'Well Fed']
  local enchant
  if oil ~= false and C_Item then local _; _, _, _, enchant = try(C_Item.GetWeaponEnchantInfo); enchant = num(enchant) end
  for k, c in pairs(WL.DEFAULT_CONFIG.consumables) do
    if SPELL_BUFF[k] then
      if spellBuffOn(SPELL_BUFF[k], byId, byName) then out[#out + 1] = k end
    elseif onSheet(c) then
      local name, sid = try(C_Item and C_Item.GetItemSpell, c.id)
      sid = num(sid)
      local known = CONSUMABLE_BUFF[k]
      local knownName = known and spellName(known)
      if (c.group == 'food' and fed) or (sid and byId[sid]) or (type(name) == 'string' and byName[name]) or (c.name and byName[c.name])
        or (known and byId[known]) or (knownName and noId[knownName]) or (CONSUMABLE_BUFF_NAME[k] and byName[CONSUMABLE_BUFF_NAME[k]])
        or (c.oil and enchant and OIL_BY_ENCHANT[enchant] == k) then out[#out + 1] = k end
    end
  end
  table.sort(out)
  return out
end
-- Once at login: asks the game to load those items, so that it can say which buff each one gives.
function WL.loadConsumableItems()
  local load = C_Item and C_Item.RequestLoadItemDataByID
  if not load then return end
  for k, c in pairs(WL.DEFAULT_CONFIG.consumables) do if onSheet(c) and c.id and not SPELL_BUFF[k] then try(load, c.id) end end
end

-- Talent points per sim talent: { key = points }, how they were found, and what the game returned (for /wsim dump).
local function readTalents(raw)
  local talents, found = {}, 0
  local configID
  if C_SpecializationInfo and C_SpecializationInfo.GetCombatConfigIDForSpecGroup and C_SpecializationInfo.GetActiveSpecGroup then
    local group = try(C_SpecializationInfo.GetActiveSpecGroup)
    if group then configID = num((try(C_SpecializationInfo.GetCombatConfigIDForSpecGroup, group))) end
    raw.specGroup = group
  end
  if not configID and C_ClassTalents and C_ClassTalents.GetActiveConfigID then configID = num((try(C_ClassTalents.GetActiveConfigID))) end
  raw.configID = configID
  if not configID or not C_Traits then return talents, 'The game did not give out your talents (no talent set found).' end

  -- every node of your talent tree: rank by node id, by definition id, by spell id and by name
  local byNode, byDef, bySpell, byName, nodes = {}, {}, {}, {}, 0
  local info = try(C_Traits.GetConfigInfo, configID)
  local treeIDs = type(info) == 'table' and info.treeIDs or {}
  raw.treeIDs = treeIDs
  raw.nodes = {}
  for _, treeID in ipairs(treeIDs) do
    local ids = try(C_Traits.GetTreeNodes, treeID)
    for _, nodeID in ipairs(type(ids) == 'table' and ids or {}) do
      local node = try(C_Traits.GetNodeInfo, configID, nodeID)
      if type(node) == 'table' then
        local rank = num(node.activeRank) or num(node.currentRank) or num(node.ranksPurchased) or 0
        byNode[nodeID] = rank
        nodes = nodes + 1
        local entryID = (type(node.activeEntry) == 'table' and node.activeEntry.entryID) or (type(node.entryIDs) == 'table' and node.entryIDs[1])
        local entry = entryID and try(C_Traits.GetEntryInfo, configID, entryID)
        local defID = type(entry) == 'table' and entry.definitionID
        local def = defID and try(C_Traits.GetDefinitionInfo, defID)
        local sid = type(def) == 'table' and (def.spellID or def.overriddenSpellID)
        local name = (type(def) == 'table' and type(def.overrideName) == 'string' and def.overrideName ~= '' and def.overrideName) or spellName(sid)
        if defID then byDef[defID] = rank end
        if sid then bySpell[sid] = rank end
        if name then byName[name] = rank end
        if rank > 0 or nodes <= 6 then raw.nodes[#raw.nodes + 1] = { node = nodeID, rank = rank, max = num(node.maxRanks), def = defID, spell = sid, name = name } end
      end
    end
  end
  raw.nodeCount = nodes
  local how = {}
  for i = 1, #WL.TALENTS do
    local t = WL.TALENTS[i]
    local rank, via = byNode[t.wid], 'node'
    if rank == nil and t.def then rank, via = byDef[t.def], 'definition' end
    if rank == nil and t.spell then rank, via = bySpell[t.spell], 'spell' end
    if rank == nil then rank, via = byName[t.name], 'name' end
    if rank == nil and t.wid then                                         -- a node the tree walk did not list: ask for it directly
      local node = try(C_Traits.GetNodeInfo, configID, t.wid)
      if type(node) == 'table' and num(node.ID) and node.ID ~= 0 then rank, via = num(node.activeRank) or num(node.ranksPurchased) or 0, 'node (direct)' end
    end
    if rank ~= nil then
      found = found + 1
      how[via] = (how[via] or 0) + 1
      if rank > 0 then talents[t.key] = math.min(rank, t.ranks) end
    end
  end
  raw.talentsFound, raw.talentsHow = found, how
  if found == 0 then return talents, 'The game gave out a talent tree, but none of its talents could be matched to the sim\'s (' .. nodes .. ' talents seen).' end
  if found < #WL.TALENTS then return talents, (#WL.TALENTS - found) .. ' of the sim\'s ' .. #WL.TALENTS .. ' talents were not found in your talent tree; they count as 0 points.' end
  return talents, nil
end

-- The highest rank you know of each spell that has ranks in the sim (WL.SPELL_RANKS): { shadowBolt = 9, ... }, from your
-- spell book (every rank's spell id asked). nil when the game says nothing about any of them (a missing function, or
-- no rank known at all - then the sim keeps its "Highest"). A spell of which you know no rank is left out.
local function readSpellRanks(raw)
  local SB = C_SpellBook
  if type(WL.SPELL_RANKS) ~= 'table' or type(SB) ~= 'table' or not (SB.IsSpellKnown or SB.IsSpellKnownOrInSpellBook) then return nil end
  local out, any = {}, false
  for k, list in pairs(WL.SPELL_RANKS) do
    for i = 1, (type(list) == 'table' and #list or 0) do
      local r = list[i]
      local id, n = type(r) == 'table' and r.id, type(r) == 'table' and r.rank
      if id and n and (try(SB.IsSpellKnown, id) == true or try(SB.IsSpellKnownOrInSpellBook, id) == true) then
        if not out[k] or n > out[k] then out[k] = n; any = true end
      end
    end
  end
  raw.spellRanks = out
  return any and out or nil
end

-- Returns the character (a table), or nil and a plain sentence why not.
function WL.readCharacter()
  if InCombatLockdown and InCombatLockdown() then return nil, 'You are in combat. The game hides your numbers from addons then - read again after the fight.' end
  local raw, notes = {}, {}
  local c = { raw = raw, notes = notes, readAt = time and time() or 0 }
  local _, class = try(UnitClass, 'player')
  c.class = class
  if class ~= 'WARLOCK' then return nil, 'This character is not a Warlock.' end
  c.name, c.realm, c.level = try(UnitName, 'player'), try(GetRealmName), num((try(UnitLevel, 'player')))
  local _, raceFile = try(UnitRace, 'player')
  raw.raceFile = raceFile
  c.raceKey = RACE_BY_FILE[raceFile or ''] or WL.BASELINE_RACE
  if not RACE_BY_FILE[raceFile or ''] then notes[#notes + 1] = 'Your race (' .. tostring(raceFile) .. ') is not one the sim knows: no racials are counted.' end

  -- the character sheet
  local sheet = {}
  local STAT = { sta = 3, int = 4, spi = 5 }
  for k, i in pairs(STAT) do
    local base, eff = try(UnitStat, 'player', i)
    sheet[k] = num(eff) or num(base)
    raw['stat' .. i] = { num(base), num(eff) }
  end
  local sps = {}
  for school = 2, 7 do sps[school] = num((try(GetSpellBonusDamage, school))) end
  raw.spellPower = sps
  local spMin
  for school = 2, 7 do if sps[school] and (not spMin or sps[school] < spMin) then spMin = sps[school] end end
  sheet.sp, sheet.spShadow, sheet.spFire = spMin, sps[6], sps[3]
  local crits, critMin = {}, num((try(GetSpellCritChance)))
  crits[1] = critMin
  for school = 2, 7 do
    crits[school] = num((try(GetSpellCritChance, school)))
    if crits[school] and (not critMin or crits[school] < critMin) then critMin = crits[school] end
  end
  raw.crit = crits
  sheet.crit = critMin
  local hitRating, hitMod = num((try(GetCombatRatingBonus, CR_HIT_SPELL or 8))), num((try(GetSpellHitModifier)))
  raw.hit = { hitRating, hitMod }
  sheet.hit = (hitRating or hitMod) and ((hitRating or 0) + (hitMod or 0)) or nil
  sheet.haste = num((try(UnitSpellHaste, 'player')))
  local regenBase, regenCasting = try(GetManaRegen)
  raw.manaRegen = { num(regenBase), num(regenCasting) }
  sheet.mp5 = num(regenCasting) and regenCasting * 5 or nil
  sheet.pierce = num((try(GetSpellPenetration)))                     -- the client's "Spell Piercing" = the sim's Spell Pierce
  sheet.spellPen = WL.wornSpellPen and WL.wornSpellPen() or 0       -- Spell Penetration: from the items you wear (no sheet number)
  sheet.maxHealth, sheet.maxMana = num((try(UnitHealthMax, 'player'))), num((try(UnitPowerMax, 'player', 0)))
  c.sheet = sheet
  local missing = {}
  local NEED = { { 'int', 'Intellect' }, { 'spi', 'Spirit' }, { 'sta', 'Stamina' }, { 'sp', 'spell power' }, { 'crit', 'spell crit' }, { 'hit', 'spell hit' }, { 'haste', 'haste' } }
  for i = 1, #NEED do if sheet[NEED[i][1]] == nil then missing[#missing + 1] = NEED[i][2] end end
  if #missing > 0 then notes[#notes + 1] = 'The game did not give out: ' .. table.concat(missing, ', ') .. '. They count as 0 - set them by hand with a settings code.' end

  -- talents
  local talents, talentNote = readTalents(raw)
  c.talents = talents
  if talentNote then notes[#notes + 1] = talentNote end
  -- the spell ranks you know (WL.characterRanks: the sim casts no rank you do not have)
  c.spellRanks = readSpellRanks(raw)

  -- demon
  if try(UnitExists, 'pet') then
    raw.petGUID = try(UnitGUID, 'pet')
    if type(raw.petGUID) == 'string' then
      c.pet = WL.demonOut()
      if not c.pet then notes[#notes + 1] = 'Your pet is not a demon the sim knows; it is left out.' end
    end
  end

  -- buffs on you
  local auras, aurasOk, hidden = readAuras()
  raw.auras = auras
  local inside, zone = try(IsInInstance)
  local inRaid = inside ~= nil and not isSecret(zone) and zone == 'raid'
  local buffs, used = {}, {}
  for key, names in pairs(BUFF_NAMES) do
    local b = WL.DEFAULT_CONFIG.buffs[key]
    local own = b and not ID_ONLY[key] and spellName(b.id)
    local ids, idNames = BUFF_IDS[key] or {}, {}
    for j = 1, #ids do idNames[j] = spellName(ids[j]) end
    for i = 1, #auras do
      local a = auras[i]
      local hit = (b and a.id == b.id) or (own and a.name == own)
      for j = 1, #ids do if a.id == ids[j] or (a.name and a.name == idNames[j]) then hit = true end end
      if not hit then for j = 1, #names do if a.name == names[j] then hit = true end end end
      if hit and b then buffs[key] = true; used[i] = true end
    end
  end
  for pass = 1, 2 do                                       -- 1: by spell id; 2: by a name seen in Forever (none matched by id)
    for s = 1, #SACRIFICE_AURAS do
      local sa = SACRIFICE_AURAS[s]
      for i = 1, #auras do
        if not c.sacrificeAura and ((pass == 1 and auras[i].id == sa[2]) or (pass == 2 and sa[3] and auras[i].name == sa[3])) then
          c.sacrifice = sa[1]; used[i] = true
          c.sacrificeAura = { id = auras[i].id, name = auras[i].name }   -- what the game called it (kept with the character, for checking)
        end
      end
    end
  end
  c.buffsOnYou = buffs
  -- the buff of an item used before the pull: in the sheet's numbers while it is on you. With the item worn the sim adds it
  -- itself (its Use), so it is taken off (WL.gearFromSheet). Not worn, it is a party member's: when the sim has that as a raid
  -- buff (samePrepull: Headmaster's Charge (party member), sim v263) it is taken off like Arcane Intellect and Raid setup
  -- decides; without one it stays in your numbers.
  local itemID = num((try(GetInventoryItemID, 'player', 16)))
  local prepull
  for id, sid in pairs(PREPULL_AURA) do
    local own = spellName(sid)
    local party
    for k, b in pairs(WL.DEFAULT_CONFIG.buffs) do if tonumber(b.samePrepull) == id then party = k end end
    for i = 1, #auras do
      local a = auras[i]
      if a.id == sid or (own and a.name == own) then
        if itemID == id then prepull = true; used[i] = true
        elseif party then buffs[party] = true; used[i] = true
        else prepull = true end
      end
    end
  end
  -- the spell power (zone trinkets: also Spell Pierce, mana per 5 s) of such bonuses that was in the sheet's numbers while
  -- reading: taken off (WL.gearFromSheet), the fight adds it where it holds. Night has no buff of
  -- its own (Moonwoven Leggings): the game says whether it is day.
  local situ = { sp = 0, pierce = 0, mp5 = 0 }
  local function addSitu(e) for k in pairs(situ) do situ[k] = situ[k] + (e[k] or 0) end end
  local isDay = C_DateAndTime and C_DateAndTime.IsDayTime and try(C_DateAndTime.IsDayTime)
  for inv = 1, 18 do
    local id = num((try(GetInventoryItemID, 'player', inv)))
    local fx = id and (WL.ITEM_FX[id] or WL.TRINKET_FX[id])
    local e = fx and fx.equip
    if e then
      if e.night and isDay == false then addSitu(e) end
      if SITU_AURA[id] then for i = 1, #auras do if auras[i].id == SITU_AURA[id] then addSitu(e); used[i] = true; break end end end
    end
  end
  -- the world buffs on you: taken off (WL.gearFromSheet), never added by the sim
  local world, idle, wused = WL.worldBuffsOnYou(auras, inRaid)
  for i in pairs(wused) do used[i] = true end
  local others = {}
  for i = 1, #auras do
    if not used[i] then
      if auras[i].name then others[#others + 1] = auras[i].name else hidden = hidden + 1 end
    end
  end
  c.otherAuras = others
  if not aurasOk or hidden > 0 then notes[#notes + 1] = (aurasOk and 'Some of the' or 'The') .. ' buffs on you could not be read: buffs that give stats count as part of your gear.' end

  -- weapon: what it is (for /wsim dump) and a temporary effect on it (stone, oil)
  if itemID and C_Item and C_Item.GetItemInfoInstant then
    local _, _, _, _, _, classID, subclassID = try(C_Item.GetItemInfoInstant, itemID)
    raw.weapon = { itemID, classID, subclassID }
  end
  if C_Item and C_Item.GetWeaponEnchantInfo then
    local hasMain, _, _, enchant = try(C_Item.GetWeaponEnchantInfo)
    c.weaponEffect = hasMain and true or false
    c.weaponEnchant = hasMain and num(enchant) or nil                -- which stone or oil: its enchant id (kept in the saved file)
    if hasMain and spellstoneOn() then sheet.spellHaste = WL.OILS.spellstone.hastePct end   -- in the haste read above; not in your demon's swings
  end

  -- the items whose effects the fight knows: the two trinkets, the main hand with its enchant, the off hand (Character.lua)
  local worn = { trinket1 = num((try(GetInventoryItemID, 'player', 13))), trinket2 = num((try(GetInventoryItemID, 'player', 14))), mainHand = itemID,
                 offHand = num((try(GetInventoryItemID, 'player', 17))) }
  local mainLink = try(GetInventoryItemLink, 'player', 16)
  if type(mainLink) == 'string' then worn.mainEnchant = tonumber(mainLink:match('item:%d+:(%d+)')) end
  worn.items = {}                                                    -- every worn item: set bonuses the fight plays
  for inv = 1, 18 do local id = num((try(GetInventoryItemID, 'player', inv))); if id then worn.items[inv] = id end end
  c.worn = worn

  -- The consumables on you are in your numbers. They stay there (WL.characterConfig adds none a second time), except for the
  -- elixirs that do not add up with a raid buff or with one another: those are taken off, and the sim adds them itself
  -- (Elixir of the Owl, Elixir of Sages, Elixir of the Mongoose: their 2% crit; the Mongoose's Agility is not in the spell
  -- crit read above, and the sim has no Agility). Since sim v238 Cerebral Cortex Compound adds up with everything, as the other
  -- Blasted Lands items and the Rumsey Rums do: it stays in your numbers like a flask.
  -- The world buff (sim v268) is taken off too: its 15% is a speed of its own in the sim (your haste and your demon's
  -- are multiplied by it), so the haste read above is divided by it (WL.gearFromSheet), and its health and mana per 5 s
  -- come off; it counts again only when it is ticked in Raid setup (WL.consumablesRead). Its tooltip says it does nothing in
  -- a raid instance: there (without its hidden aura on you), or when the haste read is below its 15%, it is not working on
  -- you, so it is not counted as on you (nothing of it is in your numbers then).
  c.cons = WL.consumablesOnYou(auras)
  local takenOff, blessing = {}, false
  local works = not inRaid
  for i = 1, #auras do if auras[i].id == 1304594 or auras[i].id == 1304678 then works = true end end   -- its hidden aura, the one with the stats
  for i = #c.cons, 1, -1 do
    local x = WL.DEFAULT_CONFIG.consumables[c.cons[i]]
    if x.speedPct and (not works or (sheet.haste or 0) < x.speedPct - 0.01) then
      if not works then idle[#idle + 1] = x.name end
      table.remove(c.cons, i)
    elseif x.elixirStats or x.critGroup or x.speedPct then takenOff[c.cons[i]] = true; blessing = blessing or x.speedPct ~= nil end
  end
  worldBuffNotes(notes, world, idle, blessing)

  c.state = { situSp = situ.sp ~= 0 and situ.sp or nil, situPierce = situ.pierce ~= 0 and situ.pierce or nil, situMp5 = situ.mp5 ~= 0 and situ.mp5 or nil,
              world = #world > 0 and world or nil, raceKey = c.raceKey, talents = c.talents, pet = c.pet, sacrifice = c.sacrifice, buffs = buffs, consumables = takenOff, prepull = prepull, hitHasSuppression = true }
  -- hitHasSuppression: seen in the game (Xn's dump 2026-12-03, Suppression 5/5): GetSpellHitModifier() = 5 is the talent,
  -- GetCombatRatingBonus(CR_HIT_SPELL) = 3.8 the items (1.8 + 1 + 1). Before v0.19.6 the sim added Suppression a second time.
  return c
end
