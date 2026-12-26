-- Items: what an item gives, as the sim's numbers, and your gear with one item swapped for another.
-- No game API in this file (ItemUI.lua asks the game); tools/check-items.js runs it outside the game.
--   WL.itemStats      from the game's stat list of an item and the lines of its tooltip -> { sp = 30, int = 12, hit = 1, ... }
--   WL.gearWithSwap   your gear numbers + the new item - the item(s) it replaces
local ADDON, WL = ...
if WL.notWarlock then return end   -- not a Warlock: nothing of the addon loads (Class.lua)
local copy = WL.copy

-- The sim's stat, and the game's name for it on items. The game's stat list (GetItemStats) uses the name + "_SHORT" as
-- its key; the tooltip shows the text stored under the name itself, e.g. "Improves spell hit by %s.".
-- `rating`: the number may be a rating or a percentage (see WL.itemStats).
-- ITEM_MOD_SPELL_PENETRATION is "Spell Piercing" in Forever's own texts, so it is Spell Pierce (pierce); a line that says
-- "Spell Penetration" is Spell Penetration (spellPen). The words the game shows decide.
local ITEM_STATS = {
  { 'int', 'ITEM_MOD_INTELLECT' }, { 'spi', 'ITEM_MOD_SPIRIT' }, { 'sta', 'ITEM_MOD_STAMINA' },
  { 'sp', 'ITEM_MOD_SPELL_POWER' }, { 'sp', 'ITEM_MOD_SPELL_DAMAGE_DONE' },
  { 'shadowSp', 'ITEM_MOD_SHADOW_DAMAGE_DONE' }, { 'fireSp', 'ITEM_MOD_FIRE_DAMAGE_DONE' },
  { 'hit', 'ITEM_MOD_HIT_SPELL_RATING', rating = true }, { 'hit', 'ITEM_MOD_HIT_RATING', rating = true },
  { 'crit', 'ITEM_MOD_CRIT_SPELL_RATING', rating = true }, { 'crit', 'ITEM_MOD_CRIT_RATING', rating = true },
  { 'haste', 'ITEM_MOD_HASTE_SPELL_RATING', rating = true }, { 'haste', 'ITEM_MOD_HASTE_RATING', rating = true },
  { 'mp5', 'ITEM_MOD_MANA_REGENERATION' }, { 'mp5', 'ITEM_MOD_POWER_REGEN0' },
  { 'pierce', 'ITEM_MOD_SPELL_PENETRATION' },
}
-- "Equip:" lines of items that still carry the classic wording (English).
local CLASSIC_LINES = {
  { 'sp', 'Increases damage and healing done by magical spells and effects by up to (%d+)' },
  { 'shadowSp', 'Increases damage done by Shadow spells and effects by up to (%d+)' },
  { 'fireSp', 'Increases damage done by Fire spells and effects by up to (%d+)' },
  { 'hit', 'Improves your chance to hit with spells by (%d+%.?%d*)%%', pct = true },
  { 'crit', 'Improves your chance to get a critical strike with spells by (%d+%.?%d*)%%', pct = true },
  -- the plain wording (no "with spells"): Forever's crit and hit ratings count for spells too, as on the website
  { 'hit', 'Improves your chance to hit by (%d+%.?%d*)%%', pct = true },   -- "1%" and Forever's "1.0%"
  { 'crit', 'Improves your chance to get a critical strike by (%d+%.?%d*)%%', pct = true },
  { 'mp5', 'Restores (%d+) [Mm]ana per 5 sec', no = 'per 5 sec%a* [iw]' },   -- not "... in Forest and Grassland areas" (Wisdom of Ursol)
  { 'pierce', 'Your spells pierce (%d+) Magical Resistance' },   -- Forever's Spell Pierce wording
  { 'spellPen', 'Decreases the magical resistances of your spell targets by (%d+)' },
  { 'spellPen', '[Ss]pell [Pp]enetration by (%d+)' }, { 'spellPen', '^%+(%d+) [Ss]pell [Pp]enetration' }, { 'spellPen', '[Ss]pell [Pp]enetration %+(%d+)' },
}
-- "Increases healing done by up to 44 and damage done by up to 15 for all magical spells and effects.": the damage is spell
-- power. Not with a condition in the same sentence ("... while in Snowy areas"), nor a party's. Returns the number and what
-- else the line says after it ("This effect is doubled during the Day."), which is not counted.
local function healAndDamage(s)
  local n, rest = s:match('^Increases healing done by up to [%d%.,]+ and damage done by up to ([%d%.,]+) for all magical spells and effects(.*)$')
  if not n or (rest ~= '' and rest:sub(1, 1) ~= '.') then return nil end
  return n, (rest:gsub('^[%.%s]+', ''))
end
local RATING = { hit = true, crit = true, haste = true }
WL.ITEM_STAT_ORDER = { 'sp', 'shadowSp', 'fireSp', 'hit', 'crit', 'haste', 'int', 'spi', 'sta', 'mp5', 'pierce', 'spellPen' }
local STAT_WORDS = { sp = ' spell power', shadowSp = ' Shadow power', fireSp = ' Fire power', hit = '% hit', crit = '% crit', haste = '% haste',
                     int = ' Intellect', spi = ' Spirit', sta = ' Stamina', mp5 = ' mana per 5 s', pierce = ' Spell Pierce', spellPen = ' Spell Penetration' }

-- Where an item goes: the game's "equip location" -> inventory slot numbers (two for rings and trinkets).
WL.ITEM_SLOTS = {
  INVTYPE_HEAD = { 1 }, INVTYPE_NECK = { 2 }, INVTYPE_SHOULDER = { 3 }, INVTYPE_CHEST = { 5 }, INVTYPE_ROBE = { 5 }, INVTYPE_WAIST = { 6 },
  INVTYPE_LEGS = { 7 }, INVTYPE_FEET = { 8 }, INVTYPE_WRIST = { 9 }, INVTYPE_HAND = { 10 }, INVTYPE_FINGER = { 11, 12 }, INVTYPE_TRINKET = { 13, 14 },
  INVTYPE_CLOAK = { 15 }, INVTYPE_WEAPON = { 16 }, INVTYPE_WEAPONMAINHAND = { 16 }, INVTYPE_2HWEAPON = { 16 }, INVTYPE_WEAPONOFFHAND = { 17 },
  INVTYPE_HOLDABLE = { 17 }, INVTYPE_SHIELD = { 17 }, INVTYPE_RANGED = { 18 }, INVTYPE_RANGEDRIGHT = { 18 }, INVTYPE_RELIC = { 18 }, INVTYPE_THROWN = { 18 },
}

-- A text of the game with %s / %d in it -> a pattern that finds the number. "%c%s Intellect" -> "^([+-]?[%d.,]+)(%%?) Intellect%.?$"
local patternCache = {}
local function toPattern(fmt)
  local p = patternCache[fmt]
  if p then return p end
  p = fmt:gsub('%%c', ''):gsub('%%%d*%$?[sd]', '\1')
  p = p:gsub('%.$', '')
  p = p:gsub('[%(%)%.%%%+%-%*%?%[%]%^%$]', function(c) return '%' .. c end)
  p = '^' .. p:gsub('\1', function() return '([%+%-]?[%d%.,]+)(%%?)' end) .. '%.?$'
  patternCache[fmt] = p
  return p
end
-- The start of a set bonus line, "(5) Set: " or "Set: ", as a pattern: such a line is the set's, never the item's own
-- (the set bonuses are counted apart, WL.setChange; one that is not active must not count at all).
local function setLinePattern(fmt)
  local head = fmt:match('^(.-)%%s') or fmt
  head = head:gsub('%%%d*%$?d', '\1')
  head = head:gsub('[%(%)%.%%%+%-%*%?%[%]%^%$]', function(c) return '%' .. c end)
  head = head:gsub('\1', '%%d+'):gsub('%s+$', '')
  return '^' .. head
end
-- "1,234" is one thousand; a comma before the last one or two digits is a decimal point ("1,3%", other client languages).
local function number(s)
  if not s then return nil end
  local whole, part = s:match('^([%+%-]?[%d%.,]*),(%d%d?)$')
  if whole then return tonumber((whole:gsub('[%.,]', '')) .. '.' .. part) end
  return tonumber((s:gsub(',', '')))
end
local function clean(line, prefix)
  local s = line:gsub('|c%x%x%x%x%x%x%x%x', ''):gsub('|r', ''):gsub('^%s+', ''):gsub('%s+$', '')
  if prefix and prefix ~= '' and s:sub(1, #prefix) == prefix then s = s:sub(#prefix + 1):gsub('^%s+', '') end
  return s
end

-- api      the game's stat list of the item ({ ITEM_MOD_INTELLECT_SHORT = 12, ... }) or nil
-- lines    the tooltip's lines as texts (enchant lines left out by the caller)
-- strings  function(name) -> the game's text for that name, or nil
-- toPct    function(stat, rating) -> percent
-- Returns the stats ({ sp = 30, hit = 1, ... }; hit / crit / haste in percent) and the "Equip:" / "Use:" lines that were
-- not understood (they are not counted).
function WL.itemStats(api, lines, strings, toPct)
  strings = strings or function() return nil end
  local fromApi, apiRating, fromTip, tipIsPct = {}, {}, {}, {}
  local healDamage = 0                                        -- the spell power of "healing ... and damage ..." lines, also in fromTip
  if type(api) == 'table' then
    for i = 1, #ITEM_STATS do
      local e = ITEM_STATS[i]
      local v = api[e[2] .. '_SHORT']
      if type(v) == 'number' and v ~= 0 then fromApi[e[1]] = (fromApi[e[1]] or 0) + v end
    end
  end
  local equip, use, proc = strings('ITEM_SPELL_TRIGGER_ONEQUIP') or 'Equip:', strings('ITEM_SPELL_TRIGGER_ONUSE') or 'Use:', strings('ITEM_SPELL_TRIGGER_ONPROC') or 'Chance on hit:'
  local unknown = {}
  local setOn, setOff = setLinePattern(strings('ITEM_SET_BONUS') or 'Set: %s'), setLinePattern(strings('ITEM_SET_BONUS_GRAY') or '(%d) Set: %s')
  for li = 1, #(lines or {}) do
    local raw = type(lines[li]) == 'string' and clean(lines[li]) or ''
    if raw:find(setOn) or raw:find(setOff) then raw = '' end
    local isEquip = raw:sub(1, #equip) == equip
    local s = isEquip and clean(raw, equip) or raw
    local found = false
    local isUse = raw:sub(1, #use) == use or raw:sub(1, #proc) == proc   -- a Use: or Chance on hit: line is never a permanent stat
    for i = 1, isUse and 0 or #ITEM_STATS do
      local e = ITEM_STATS[i]
      local fmt = strings(e[2])
      if type(fmt) == 'string' and fmt ~= '' then
        local n, pct = s:match(toPattern(fmt))
        n = number(n)
        if n then
          fromTip[e[1]] = (fromTip[e[1]] or 0) + n
          if pct == '%' then tipIsPct[e[1]] = true end
          found = true
          break
        end
      end
    end
    if not found and not isUse then
      for i = 1, #CLASSIC_LINES do
        local c = CLASSIC_LINES[i]
        local n = not (c.no and s:match('^[^%.]*' .. c.no)) and number(s:match(c[2])) or nil
        if n then
          fromTip[c[1]] = (fromTip[c[1]] or 0) + n
          if c.pct then tipIsPct[c[1]] = true end
          found = true
          break
        end
      end
    end
    if not found and not isUse then
      local n, rest = healAndDamage(s)
      n = number(n)
      if n then
        fromTip.sp, healDamage, found = (fromTip.sp or 0) + n, healDamage + n, true
        if rest ~= '' then unknown[#unknown + 1] = rest end
      end
    end
    if not found and (isEquip or isUse) then unknown[#unknown + 1] = raw end
  end
  local stats = {}
  for i = 1, #WL.ITEM_STAT_ORDER do
    local k = WL.ITEM_STAT_ORDER[i]
    local v
    if RATING[k] then
      -- a percentage written in the tooltip is taken as it stands; a bare number is a rating and goes through the game's conversion
      if fromTip[k] and tipIsPct[k] then v = fromTip[k]
      elseif fromApi[k] then v = toPct and toPct(k, fromApi[k]) or fromApi[k]
      elseif fromTip[k] then v = toPct and toPct(k, fromTip[k]) or fromTip[k] end
    else
      v = fromApi[k] or fromTip[k]
      -- the game's stat list goes first (it has such a line in it already), unless it holds just what the other lines say
      if k == 'sp' and fromApi.sp and healDamage > 0 and fromApi.sp == fromTip.sp - healDamage and fromApi.sp ~= healDamage then v = fromTip.sp end
    end
    if v and v ~= 0 then stats[k] = v end
  end
  return stats, unknown
end

-- An enchant's text -> the sim's stats, as for items (hit / crit / haste in percent). The text is what the tooltip shows
-- after "Enchanted:", e.g. "+8 Intellect", "+30 Spell Damage and Healing", "Spell Power +18",
-- "+18 Spell Damage and Healing / +1% Spell Hit", "Mana Regen 4 per 5 sec.". Each part (split at "/" and ",") is read in
-- the game's own item wording first, then by its words. Returns the stats and whether every part was understood.
-- Agility and Armor are understood and give nothing (demons crit with your spell crit only), and so does run speed alone
-- ("Speed", "Minor Speed Increase", "Movement Speed +8%"): the boots enchants, one of them in the website's Phase 1 gear.
local SPEED_WORDS = { speed = true, minor = true, movement = true, run = true, running = true, increase = true, increased = true, slight = true, slightly = true, by = true }
local function speedOnly(p)                                    -- every word is about run speed: "Casting Speed" and "... and +9 Stamina" are not
  local w = p:lower()
  if not w:find('speed', 1, true) then return false end
  for x in w:gmatch('%a+') do if not SPEED_WORDS[x] then return false end end
  return true
end
local function enchantWords(p, toPct)
  if speedOnly(p) then return {}, true end
  local n, pct = p:match('(%d+%.?%d*)(%%?)')
  n = tonumber(n)
  if not n then return {}, false end
  local lp = p:lower()
  local w = lp:gsub('%d+%.?%d*%%?', ' ')
  local function has(x) return w:find(x, 1, true) ~= nil end
  local function rated(k) return pct == '%' and n or (toPct and toPct(k, n) or n) end
  local s = {}
  if has('all stats') or has('all attributes') then s.int, s.spi, s.sta = n, n, n
  elseif has('penetration') then s.spellPen = n
  elseif has('pierc') then s.pierce = n
  elseif has('mana') and (lp:find('per 5', 1, true) or lp:find('every 5', 1, true) or has('regen')) then s.mp5 = n
  elseif has('hit') then s.hit = rated('hit')
  elseif has('crit') then s.crit = rated('crit')
  elseif has('haste') then s.haste = rated('haste')
  elseif has('damage') or has('spell power') then               -- not "+24 Healing Spells": healing alone is no spell power
    if has('shadow') then s.shadowSp = n elseif has('fire') then s.fireSp = n else s.sp = n end
  elseif has('intellect') then s.int = n
  elseif has('spirit') then s.spi = n
  elseif has('stamina') then s.sta = n
  elseif has('agility') or has('armor') then return s, true end   -- read, and nothing the sim counts
  return s, next(s) ~= nil
end
function WL.enchantStats(text, strings, toPct)
  local stats, understood = {}, true
  text = tostring(text or ''):gsub('(%d),(%d%d?)%f[%D]', '%1.%2')   -- "1,3%": a decimal comma, not two parts
  for part in (text .. '/'):gmatch('([^/,]*)[/,]') do
    local whole = part:gsub('|c%x%x%x%x%x%x%x%x', ''):gsub('|r', ''):gsub('^%s+', ''):gsub('%s+$', '')
    -- two stats joined by "and", each with its number ("+6 Intellect and +5 Spirit"); not "Healing and Spell Damage +8"
    local l, r = whole:match('^(.-%d.-)%s+and%s+(.-%d.*)$')
    local pieces = l and { l, r } or { whole }
    for pi = 1, #pieces do
      local p = pieces[pi]
      if p ~= '' then
        local s = WL.itemStats(nil, { p }, strings, toPct)
        local known = next(s) ~= nil
        if not known then s, known = enchantWords(p, toPct) end
        if not known then understood = false end
        for k, v in pairs(s) do stats[k] = (stats[k] or 0) + v end
      end
    end
  end
  return stats, understood
end

-- gear: the sim's gear numbers; new: the stats of the item put on; olds: a list of the stats of the item(s) taken off.
-- Returns the new gear and the difference per stat. Intellect also moves the sheet's crit (the sim's 60 Int = 1%).
function WL.gearWithSwap(gear, new, olds, cfg)
  local g, d = copy(gear), {}
  for i = 1, #WL.ITEM_STAT_ORDER do
    local k = WL.ITEM_STAT_ORDER[i]
    local v = new[k] or 0
    for j = 1, #olds do v = v - (olds[j][k] or 0) end
    d[k] = v
  end
  g.sp = (g.sp or 0) + d.sp; g.shadowSp = (g.shadowSp or 0) + d.shadowSp; g.fireSp = (g.fireSp or 0) + d.fireSp
  g.int = (g.int or 0) + d.int; g.spi = (g.spi or 0) + d.spi; g.sta = (g.sta or 0) + d.sta
  g.hitPct = (g.hitPct or 0) + d.hit
  g.critPct = (g.critPct or 0) + d.crit + d.int * cfg.combat.critPerInt
  g.hastePct = (g.hastePct or 0) + d.haste
  g.mp5 = (g.mp5 or 0) + d.mp5; g.pierce = (g.pierce or 0) + d.pierce; g.spellPen = (g.spellPen or 0) + d.spellPen
  return g, d
end

-- Item sets (WL.ITEM_SETS, WL.SET_FX): what changes when what you wear goes from `before` to `after` ({ [slot] = item id },
-- each item counted once). nil when no set bonus changes; else { gain = stats, lose = stats (plain stat bonuses, item stat
-- names), delta = gain - lose, fx = true when a bonus of the fight changes, names = { "Magister's Regalia 2 -> 3 of 8" },
-- equips = the new bonuses that count against a kind of enemy only (WL.SET_FX equipAt entries) }.
local SET_OF
local function setCounts(items)
  if not SET_OF then
    SET_OF = {}
    for sid, s in pairs(WL.ITEM_SETS or {}) do for _, id in ipairs(s.items) do SET_OF[id] = sid end end
  end
  local by, seen = {}, {}
  for _, id in pairs(items or {}) do
    local sid = SET_OF[id]
    if sid and not seen[id] then seen[id] = true; by[sid] = (by[sid] or 0) + 1 end
  end
  return by
end
function WL.setChange(before, after)
  local a, b, list, seen = setCounts(before), setCounts(after), {}, {}
  for sid in pairs(a) do if not seen[sid] then seen[sid] = true; list[#list + 1] = sid end end
  for sid in pairs(b) do if not seen[sid] then seen[sid] = true; list[#list + 1] = sid end end
  table.sort(list)
  local gain, lose, names, equips, fx = {}, {}, {}, {}, false
  for _, sid in ipairs(list) do
    local s, n0, n1, changed = WL.ITEM_SETS[sid], a[sid] or 0, b[sid] or 0, false
    for _, bo in ipairs(s.bonuses or {}) do
      if (n0 >= bo.n) ~= (n1 >= bo.n) then
        changed = true
        local to = n1 >= bo.n and gain or lose
        for k, v in pairs(bo.stats) do to[k] = (to[k] or 0) + v end
      end
    end
    local sf = WL.SET_FX and WL.SET_FX[sid]
    if sf then
      for _, t in ipairs({ sf.at, sf.equipAt or {}, sf.tapAt or {}, sf.castAt or {} }) do   -- sim v251: equipAt (against a kind of enemy), tapAt (Life Tap's mana); v285: castAt (Immolate's cast time)
        for k in pairs(t) do local need = tonumber(k); if (n0 >= need) ~= (n1 >= need) then changed, fx = true, true end end
      end
      for k, e in pairs(sf.equipAt or {}) do if n0 < tonumber(k) and n1 >= tonumber(k) then equips[#equips + 1] = e end end
    end
    if changed then names[#names + 1] = string.format('%s %d -> %d of %d', s.name, n0, n1, s.size) end
  end
  if #names == 0 then return nil end
  local delta = {}
  for i = 1, #WL.ITEM_STAT_ORDER do local k = WL.ITEM_STAT_ORDER[i]; delta[k] = (gain[k] or 0) - (lose[k] or 0) end
  return { gain = gain, lose = lose, delta = delta, fx = fx, names = names, equips = equips }
end

-- The set an item belongs to, and the numbers of pieces at which a set gives something the sim counts, smallest first.
function WL.setOf(id) setCounts(nil); return SET_OF[id] end
function WL.setNeeds(sid)
  local s, sf, has, out = WL.ITEM_SETS[sid], WL.SET_FX and WL.SET_FX[sid], {}, {}
  for _, bo in ipairs(s and s.bonuses or {}) do has[bo.n] = true end
  if sf then for _, t in ipairs({ sf.at, sf.equipAt or {}, sf.tapAt or {}, sf.castAt or {} }) do for k in pairs(t) do has[tonumber(k)] = true end end end
  for n in pairs(has) do out[#out + 1] = n end
  table.sort(out)
  return out
end
-- Set pieces put on together: an item on its own never shows what a bonus of several pieces brings. worn: { [slot] = item
-- id }; cands: { { id = , uniq = , by = { [slot] = the DPS it changes alone there, set bonuses left out }, lost = { [slot] =
-- what breaking a set you wear costs then } }, ... }. For every bonus that takes at least two of them more than you wear:
-- the pieces that reach it at the smallest loss, one a slot, beside the pieces you wear. An estimate from the single items,
-- for the choice only: a bonus several of them break counts once. The choice is then simmed. Returns { { sid =, need =, worn = pieces you wear, puts = { { slot =, cand = }, ... } }, ... }, by set and bonus.
-- (The website's best-combination search does this since sim v300, WL.gearSetMoves.)
local PAIRED = { [11] = 12, [13] = 14 }                       -- two rings, two trinkets: both can be of one set
function WL.setPicks(worn, cands)
  local counts, on, bySet, sids, out = setCounts(worn), {}, {}, {}, {}
  for _, id in pairs(worn or {}) do on[id] = true end
  for i = 1, #cands do
    local c = cands[i]
    local sid = SET_OF[c.id]
    if sid and not on[c.id] then
      if not bySet[sid] then bySet[sid] = {}; sids[#sids + 1] = sid end
      for slot, d in pairs(c.by) do
        if SET_OF[worn[slot] or 0] ~= sid then                -- in the place of another piece it adds none
          local l = bySet[sid][slot] or {}
          bySet[sid][slot] = l
          if PAIRED[slot] or PAIRED[slot - 1] or not l[1] then l[#l + 1] = { slot = slot, cand = c, d = d }
          elseif d > l[1].d then l[1] = { slot = slot, cand = c, d = d } end   -- one slot: only its best piece
        end
      end
    end
  end
  table.sort(sids)
  for _, sid in ipairs(sids) do
    local slots, n0 = {}, counts[sid] or 0
    for slot in pairs(bySet[sid]) do slots[#slots + 1] = slot end
    table.sort(slots)
    for _, need in ipairs(WL.setNeeds(sid)) do
      local best, bestSum, picked = nil, nil, {}
      local function try(k, left, sum)
        if left == 0 then
          local broken = {}
          for i = 1, #picked do
            local p = picked[i]
            local s, v = SET_OF[worn[p.slot] or 0], p.cand.lost and p.cand.lost[p.slot] or 0
            if s and v < (broken[s] or 0) then broken[s] = v end
          end
          for _, v in pairs(broken) do sum = sum + v end
          if not best or sum > bestSum then best, bestSum = {}, sum; for i = 1, #picked do best[i] = picked[i] end end
          return
        end
        if #slots - k + 1 < left then return end
        for _, p in ipairs(bySet[sid][slots[k]]) do
          local ok = true
          for i = 1, #picked do
            local q = picked[i]
            if q.cand.id == p.cand.id or (PAIRED[q.slot] == p.slot and WL.uniqueClash(q.cand.id, q.cand.uniq, p.cand.id, p.cand.uniq)) then ok = false end
          end
          if ok then picked[#picked + 1] = p; try(k + 1, left - 1, sum + p.d); picked[#picked] = nil end
        end
        try(k + 1, left, sum)
      end
      if need - n0 >= 2 then try(1, need - n0, 0) end
      if best then out[#out + 1] = { sid = sid, need = need, worn = n0, puts = best } end
    end
  end
  return out
end

-- Unique items (sim v237: the website's gear builder never puts on two items of one unique-equipped category).
-- Don Julio's Band and Don Rodrigo's Band share one since the patch of 1 December 2026, though their tooltips say only
-- "Unique" (the sim's item data has it so).
WL.UNIQUE_CATS = { [19325] = "Don's Band", [21563] = "Don's Band" }
-- What an item's tooltip says about it being unique: { cat = name, max = n } for a category ("Unique-Equipped: Rune of
-- Battle (1)"), { max = 1 } for "Unique" / "Unique-Equipped" (one of this item), { max = n } for "Unique (n)"; nil for none.
-- lines: the tooltip's lines as texts; strings: function(name) -> the game's text; id: the item's id.
function WL.itemUnique(lines, strings, id)
  strings = strings or function() return nil end
  local u
  local cats = { strings('ITEM_LIMIT_CATEGORY_MULTIPLE') or 'Unique-Equipped: %s (%d)', strings('ITEM_LIMIT_CATEGORY') or 'Unique: %s (%d)' }
  local one = { [strings('ITEM_UNIQUE') or 'Unique'] = true, [strings('ITEM_UNIQUE_EQUIPPABLE') or 'Unique-Equipped'] = true }
  local many = strings('ITEM_UNIQUE_MULTIPLE') or 'Unique (%d)'
  local function pat(fmt)                                     -- "Unique-Equipped: %s (%d)" -> "^Unique%-Equipped: (.-) %((%d+)%)$"
    local p = fmt:gsub('%%s', '\1'):gsub('%%d', '\2')
    p = p:gsub('[%(%)%.%%%+%-%*%?%[%]%^%$]', function(c) return '%' .. c end)
    return '^' .. p:gsub('\1', '(.-)'):gsub('\2', '(%%d+)') .. '$'
  end
  for li = 1, #(lines or {}) do
    local s = type(lines[li]) == 'string' and clean(lines[li]) or ''
    for i = 1, #cats do
      local name, n = s:match(pat(cats[i]))
      if name and tonumber(n) then u = { cat = name, max = tonumber(n) } end
    end
    if not u then
      if one[s] then u = { max = 1 }
      else local n = tonumber(s:match(pat(many))); if n then u = { max = n } end end
    end
    if u then break end
  end
  if id and WL.UNIQUE_CATS[id] and not (u and u.cat) then u = { cat = WL.UNIQUE_CATS[id], max = 1 } end
  return u
end
-- Whether an item (id, its uniqueness) cannot be worn next to another one (otherId, otherUnique): the same unique item, or
-- two of a category that allows one. With two slots for rings and trinkets, a category of 2 or more never stops it.
function WL.uniqueClash(id, u, otherId, otherU)
  if not id or not otherId then return false end
  if id == otherId and ((u and u.max == 1 and not u.cat) or (otherU and otherU.max == 1 and not otherU.cat)) then return true end
  return (u and u.cat and otherU and otherU.cat == u.cat and u.max < 2) and true or false
end

-- What a Warlock can wear at all, by the game's item class and sub-class: cloth and what has no armour type (rings, necks,
-- trinkets, things held in the off hand); one-handed swords, staves, daggers, wands and weapons without a type.
local ARMOR_OK, WEAPON_OK = { [0] = true, [1] = true }, { [7] = true, [10] = true, [14] = true, [15] = true, [19] = true }
function WL.warlockType(equipLoc, classID, subclassID)
  if not WL.ITEM_SLOTS[equipLoc or ''] then return false end
  if classID == 4 then return ARMOR_OK[subclassID] == true end
  return classID == 2 and WEAPON_OK[subclassID] == true and equipLoc ~= 'INVTYPE_WEAPONOFFHAND'   -- no Warlock fights with two weapons
end
-- Can you wear it now? item: what ItemUI.lua read of it (lines: the tooltip's; cannot: the tooltip shows in red what you
-- lack; red: the colour of each of the lines, see readItem); level, class, race: yours. The last two are a name or a list
-- of names: some languages have a male and a female form, and a tooltip can write the other one than the game calls you.
local function named(list, names)
  list = ', ' .. list .. ','
  if type(names) == 'string' then names = { names } end
  for i = 1, names and #names or 0 do if list:find(', ' .. names[i] .. ',', 1, true) then return true end end
  return not names or #names == 0                         -- not known: it rules nothing out
end
function WL.itemWearable(item, level, strings, class, race)
  if not WL.warlockType(item.equipLoc, item.classID, item.subclassID) or item.cannot then return false end
  if type(item.req) == 'number' and type(level) == 'number' and item.req > level then return false end
  for i = 1, 2 do
    local fmt = i == 1 and (strings('ITEM_CLASSES_ALLOWED') or 'Classes: %s') or i == 2 and (strings('ITEM_RACES_ALLOWED') or 'Races: %s')
    local head, mine = fmt:match('^(.-)%%s'), i == 1 and class or i == 2 and race
    if head and head ~= '' then
      for li = 1, #(item.lines or {}) do
        local s = clean(item.lines[li])
        if s:sub(1, #head) == head then
          local no = item.red and item.red[li]             -- the game's own word, whatever the names are; else the names
          if no == nil then no = not named(s:sub(#head + 1), mine) end
          if no then return false end
        end
      end
    end
  end
  return true
end
-- What makes two item links the same item for a sim: the id, gems, random suffix and bonuses; not its enchant (left out on
-- both sides), nor what differs from copy to copy (its own number, the level of who linked it).
function WL.itemKey(link)
  local f = {}
  for x in ((link:match('item:([%-%d:]+)') or '') .. ':'):gmatch('([%-%d]*):') do f[#f + 1] = x end
  local suffix = tonumber(f[7]) or 0
  local key = { f[1] or link, f[3] or '', f[4] or '', f[5] or '', f[6] or '', suffix ~= 0 and f[7] or '', suffix < 0 and f[8] or '' }
  local n = tonumber(f[13]) or 0                               -- how many bonuses follow, then how many pairs that change them
  local pairsAt = 14 + n
  for i = 14, pairsAt - 1 do key[#key + 1] = f[i] or '' end
  for i = pairsAt + 1, pairsAt + 2 * (tonumber(f[pairsAt]) or 0) do key[#key + 1] = f[i] or '' end
  return table.concat(key, ':')
end

-- "+14 spell power, +7 Intellect, -1% hit"; "nothing the sim counts" when all are zero.
function WL.describeStats(d, signed)
  local parts = {}
  for i = 1, #WL.ITEM_STAT_ORDER do
    local k = WL.ITEM_STAT_ORDER[i]
    local v = d[k] or 0
    if math.abs(v) > 1e-9 then
      local n = math.floor(math.abs(v) * 100 + 0.5) / 100
      local text = n == math.floor(n) and string.format('%.0f', n) or tostring(n)
      parts[#parts + 1] = ((v < 0) and '-' or (signed and '+' or '')) .. text .. STAT_WORDS[k]
    end
  end
  if #parts == 0 then return 'nothing the sim counts' end
  return table.concat(parts, ', ')
end
