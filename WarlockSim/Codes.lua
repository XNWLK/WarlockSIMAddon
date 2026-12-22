-- The website's codes: a settings code ("WFS1:...") and a build code ("WFB1:..."), read and written the way the sim's
-- engine/settings-code.js and engine/custom-builds.js do, so codes go both ways between the page and the game.
-- A code is its prefix + base64 of JSON text. JSON and base64 are written out here (no game API in this file).
-- Not read here: the page's share links ("#share=..."), which are compressed.
local ADDON, WL = ...
if WL.notWarlock then return end   -- not a Warlock: nothing of the addon loads (Class.lua)

local floor, huge = math.floor, math.huge
local byte, char, sub, format, concat = string.byte, string.char, string.sub, string.format, table.concat
local indexOf, copy = WL.indexOf, WL.copy

-- ---------------------------------------------------------------------------------------------------------------------
-- JSON
-- ---------------------------------------------------------------------------------------------------------------------
local ARRAY = {}                                            -- metatable that marks a table as a JSON list (also when empty)
function WL.jsonArray(t) return setmetatable(t or {}, ARRAY) end
WL.JSON_NULL = setmetatable({}, { __tostring = function() return 'null' end })
local NULL = WL.JSON_NULL

local function isArray(t)
  if getmetatable(t) == ARRAY then return true end
  local n = #t
  if n == 0 then return false end
  local c = 0
  for _ in pairs(t) do c = c + 1 end
  return c == n
end
local ESC = { ['"'] = '\\"', ['\\'] = '\\\\', ['\b'] = '\\b', ['\f'] = '\\f', ['\n'] = '\\n', ['\r'] = '\\r', ['\t'] = '\\t' }
local function encStr(s)
  return '"' .. s:gsub('[%c"\\]', function(c) return ESC[c] or format('\\u%04x', byte(c)) end) .. '"'
end
local function encNum(x)
  if x ~= x or x == huge or x == -huge then return 'null' end
  if x == floor(x) and x > -1e15 and x < 1e15 then return format('%.0f', x) end
  for p = 14, 17 do
    local s = format('%.' .. p .. 'g', x)
    if tonumber(s) == x then return s end
  end
  return format('%.17g', x)
end
local function encode(v, out)
  local t = type(v)
  if v == nil or v == NULL then out[#out + 1] = 'null'
  elseif t == 'boolean' then out[#out + 1] = v and 'true' or 'false'
  elseif t == 'number' then out[#out + 1] = encNum(v)
  elseif t == 'string' then out[#out + 1] = encStr(v)
  elseif t == 'table' then
    if isArray(v) then
      out[#out + 1] = '['
      for i = 1, #v do
        if i > 1 then out[#out + 1] = ',' end
        encode(v[i], out)
      end
      out[#out + 1] = ']'
    else
      local keys = {}
      for k in pairs(v) do if type(k) == 'string' then keys[#keys + 1] = k end end
      table.sort(keys)
      out[#out + 1] = '{'
      for i = 1, #keys do
        if i > 1 then out[#out + 1] = ',' end
        out[#out + 1] = encStr(keys[i]); out[#out + 1] = ':'
        encode(v[keys[i]], out)
      end
      out[#out + 1] = '}'
    end
  else error('cannot write a ' .. t .. ' as JSON') end
end
function WL.jsonEncode(v)
  local out = {}
  encode(v, out)
  return concat(out)
end

local function utf8(cp)
  if cp < 0x80 then return char(cp) end
  if cp < 0x800 then return char(0xC0 + floor(cp / 64), 0x80 + cp % 64) end
  if cp < 0x10000 then return char(0xE0 + floor(cp / 4096), 0x80 + floor(cp / 64) % 64, 0x80 + cp % 64) end
  return char(0xF0 + floor(cp / 262144), 0x80 + floor(cp / 4096) % 64, 0x80 + floor(cp / 64) % 64, 0x80 + cp % 64)
end
local UNESC = { b = '\b', f = '\f', n = '\n', r = '\r', t = '\t', ['"'] = '"', ['\\'] = '\\', ['/'] = '/' }
-- Returns the value, or nil and a message. JSON null becomes nil (a missing field).
function WL.jsonDecode(s)
  local pos, len = 1, #s
  local value
  local function ws() local _, e = s:find('^[ \n\r\t]*', pos); pos = e + 1 end
  local function fail(m) error({ json = m .. ' at character ' .. pos }) end
  local function str()
    pos = pos + 1
    local out = {}
    while true do
      local a = s:find('["\\]', pos)
      if not a then fail('text without an end') end
      out[#out + 1] = sub(s, pos, a - 1)
      if sub(s, a, a) == '"' then pos = a + 1; break end
      local c = sub(s, a + 1, a + 1)
      if c == 'u' then
        local cp = tonumber(sub(s, a + 2, a + 5), 16)
        if not cp then fail('bad \\u') end
        pos = a + 6
        if cp >= 0xD800 and cp < 0xDC00 and sub(s, pos, pos + 1) == '\\u' then    -- surrogate pair
          local lo = tonumber(sub(s, pos + 2, pos + 5), 16)
          if lo and lo >= 0xDC00 and lo < 0xE000 then cp = 0x10000 + (cp - 0xD800) * 1024 + (lo - 0xDC00); pos = pos + 6 end
        end
        out[#out + 1] = utf8(cp)
      else
        if not UNESC[c] then fail('bad escape') end
        out[#out + 1] = UNESC[c]; pos = a + 2
      end
    end
    return concat(out)
  end
  value = function()
    ws()
    local c = sub(s, pos, pos)
    if c == '{' then
      local o = {}
      pos = pos + 1; ws()
      if sub(s, pos, pos) == '}' then pos = pos + 1; return o end
      while true do
        ws()
        if sub(s, pos, pos) ~= '"' then fail('a name was expected') end
        local k = str()
        ws()
        if sub(s, pos, pos) ~= ':' then fail('":" was expected') end
        pos = pos + 1
        o[k] = value()
        ws()
        local d = sub(s, pos, pos)
        pos = pos + 1
        if d == '}' then return o end
        if d ~= ',' then fail('"," was expected') end
      end
    elseif c == '[' then
      local a, n = WL.jsonArray(), 0
      pos = pos + 1; ws()
      if sub(s, pos, pos) == ']' then pos = pos + 1; return a end
      while true do
        local v = value()
        n = n + 1
        a[n] = v == nil and NULL or v
        ws()
        local d = sub(s, pos, pos)
        pos = pos + 1
        if d == ']' then return a end
        if d ~= ',' then fail('"," was expected') end
      end
    elseif c == '"' then return str()
    elseif sub(s, pos, pos + 3) == 'true' then pos = pos + 4; return true
    elseif sub(s, pos, pos + 4) == 'false' then pos = pos + 5; return false
    elseif sub(s, pos, pos + 3) == 'null' then pos = pos + 4; return nil
    else
      local a, e = s:find('^-?%d+%.?%d*[eE]?[+-]?%d*', pos)
      local n = a and tonumber(sub(s, a, e))
      if not n then fail('unexpected text') end
      pos = e + 1
      return n
    end
  end
  local ok, res = pcall(value)
  if not ok then return nil, type(res) == 'table' and res.json or tostring(res) end
  ws()
  if pos <= len then return nil, 'text after the end' end
  return res
end

-- ---------------------------------------------------------------------------------------------------------------------
-- base64
-- ---------------------------------------------------------------------------------------------------------------------
local B64 = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/'
local B64V = {}
for i = 1, 64 do B64V[byte(B64, i)] = i - 1 end
function WL.base64Encode(s)
  local out, n = {}, #s
  for i = 1, n, 3 do
    local a, b, c = byte(s, i, i + 2)
    local v = a * 65536 + (b or 0) * 256 + (c or 0)
    local c1, c2, c3, c4 = floor(v / 262144), floor(v / 4096) % 64, floor(v / 64) % 64, v % 64
    out[#out + 1] = sub(B64, c1 + 1, c1 + 1) .. sub(B64, c2 + 1, c2 + 1) .. (b and sub(B64, c3 + 1, c3 + 1) or '=') .. (c and sub(B64, c4 + 1, c4 + 1) or '=')
  end
  return concat(out)
end
function WL.base64Decode(s)
  s = s:gsub('=+$', '')
  local out, n = {}, #s
  for i = 1, n, 4 do
    local a, b, c, d = B64V[byte(s, i)], B64V[byte(s, i + 1) or 0], B64V[byte(s, i + 2) or 0], B64V[byte(s, i + 3) or 0]
    if not a or not b or (i + 2 <= n and not c) or (i + 3 <= n and not d) then return nil end
    local v = a * 262144 + b * 4096 + (c or 0) * 64 + (d or 0)
    if i + 3 <= n then out[#out + 1] = char(floor(v / 65536), floor(v / 256) % 256, v % 256)
    elseif i + 2 <= n then out[#out + 1] = char(floor(v / 65536), floor(v / 256) % 256)
    else out[#out + 1] = char(floor(v / 65536)) end
  end
  return concat(out)
end

-- ---------------------------------------------------------------------------------------------------------------------
-- settings code (settings-code.js)
-- ---------------------------------------------------------------------------------------------------------------------
WL.SETTINGS_CODE_PREFIX = 'WFS1:'
WL.BUILD_CODE_PREFIX = 'WFB1:'

local function onKeys(o, order)
  local a = WL.jsonArray()
  for i = 1, #order do if o and o[order[i]] and o[order[i]].on then a[#a + 1] = order[i] end end
  return a
end
function WL.settingsSnapshot(c)
  local options = copy(c.options)
  if options.alwaysShowBestTrees then WL.jsonArray(options.alwaysShowBestTrees) end
  if options.weightStats then WL.jsonArray(options.weightStats) end
  local counts                                                -- Innervate / Power Infusion from more than one Druid / Priest
  for k, b in pairs(c.buffs or {}) do if b.on and b.count and b.count > 1 then counts = counts or {}; counts[k] = b.count end end
  return {
    counts = counts,
    v = 1, fight = c.fight, gear = c.gear, options = options,
    buffs = onKeys(c.buffs, WL.BUFF_ORDER), debuffs = onKeys(c.debuffs, WL.DEBUFF_ORDER), cons = onKeys(c.consumables, WL.CONSUMABLE_ORDER),
    prof = c.professions or {}, petSpPct = c.petSpPct,
    succ = { apPerSp = c.pets.succubus.melee.apPerSp, baseDps = c.pets.succubus.melee.baseDps },
    bossArmor = c.combat.bossArmor,
    resist = c.combat.targetResist, levelResist = (c.combat.levelResist and c.combat.levelResist.on) and true or false,
    resModel = c.combat.resistModel or 'classic',
    itemSummons = c.itemSummons and true or false,            -- sim v257: Count item summons
    gm = 'custom',                                           -- the website's gear mode: the addon always fights in its own gear numbers
  }
end
-- Gear codes ("WFG1:", the website's gear builder): the addon only makes them, from what you wear (ItemUI.lua, WL.gearCode).
-- { v = 1, items = { <slot key> = { id, name, slot, quality, weapon, stats, ilvl, req, icon or iconId, set, raw } },
--   enchants = { <slot key> = { id, name, stats } }, bag = { { id, name, slot, ... as items } } (only when asked for) }
-- raw = the stats as the game gives them, by its ITEM_MOD_* names; stats = the sim's Sheet (gear) names.
WL.GEAR_CODE_PREFIX = 'WFG1:'
function WL.encodeGear(o)
  return WL.GEAR_CODE_PREFIX .. WL.base64Encode(WL.jsonEncode(o))
end
function WL.encodeSettings(c)
  return WL.SETTINGS_CODE_PREFIX .. WL.base64Encode(WL.jsonEncode(WL.settingsSnapshot(c)))
end
local function decodeCode(code, prefix, what)
  local s = tostring(code or ''):gsub('%s+', '')
  if sub(s, 1, #prefix) ~= prefix then return nil, 'Not a ' .. what .. ' code (it must start with ' .. prefix .. ')' end
  local raw = WL.base64Decode(sub(s, #prefix + 1))
  local o = raw and WL.jsonDecode(raw)
  if type(o) ~= 'table' then return nil, 'The ' .. what .. ' code is damaged (could not be read)' end
  return o
end
function WL.decodeSettings(code)
  local o, err = decodeCode(code, WL.SETTINGS_CODE_PREFIX, 'settings')
  if not o then return nil, err end
  if o.v ~= 1 then return nil, 'Unknown settings-code version' end
  return o
end
local function isNum(x) return type(x) == 'number' and x == x and x ~= huge and x ~= -huge end
-- Applies a snapshot onto config `c` in place. Returns the list of names in the code that this version does not know, and
-- true when the code is in the website's Pre-BiS or Max Pre-BiS gear mode (each build in its own list of items: no gear numbers in it, the
-- addon has no such lists and keeps the gear numbers it had).
function WL.applySettings(c, o)
  local unknown = {}
  if c.options and not (type(o.options) == 'table' and o.options.cheat) then c.options.cheat = { hit = {}, crit = {} } end   -- a code without cheat mode = none
  local secs = { 'fight', 'gear', 'options' }
  for i = 1, 3 do
    local sec = secs[i]
    if type(o[sec]) == 'table' then
      for k, v in pairs(o[sec]) do
        if c[sec][k] ~= nil then c[sec][k] = v
        elseif not indexOf(WL.RETIRED_SETTINGS, sec .. '.' .. k) then unknown[#unknown + 1] = sec .. '.' .. k end
      end
    end
  end
  -- A code (or saved settings) from before the reaction after a channel existed gets the sim's defaults for it, not whatever is set now.
  if type(o.fight) == 'table' then
    if o.fight.channelEndDelayMs == nil then c.fight.channelEndDelayMs = WL.DEFAULT_CONFIG.fight.channelEndDelayMs end
    if o.fight.clipReaction == nil then c.fight.clipReaction = WL.DEFAULT_CONFIG.fight.clipReaction end
    -- sim v237: a code from before the length variation in seconds was made with the % one; it keeps that, whatever was set.
    if o.fight.durationVarMode == nil then c.fight.durationVarMode = 'pct' end
    -- sim v283: a code from before the Time of day setting was made by day.
    if o.fight.timeOfDay == nil then c.fight.timeOfDay = 'day' end
    -- sim v238: a code from before the leech setting gets its default (1: the full heal, as before), not whatever was set.
    if o.fight.leechFactor == nil and c.fight.leechFactor ~= nil then c.fight.leechFactor = WL.DEFAULT_CONFIG.fight.leechFactor end
    -- sim v248: a code from before Demon Armor gets its default (on), one from before the Imp's Fire Shield its defaults (off,
    -- a hit every 3 s), one from before Soul Harvesting's adds none, one from before the demon's health the demon settings'
    -- defaults (no damage to it, no autocasts) - not whatever was set.
    local DF = WL.DEFAULT_CONFIG.fight
    if o.fight.demonArmor == nil then c.fight.demonArmor = DF.demonArmor end
    if o.fight.fireShield == nil then c.fight.fireShield = DF.fireShield end
    if o.fight.tankHitEvery == nil then c.fight.tankHitEvery = DF.tankHitEvery end
    if o.fight.soulHarvestEvery == nil then c.fight.soulHarvestEvery = DF.soulHarvestEvery end
    -- sim v249: a code from before your distance to the boss gets its default (0: right at the boss, every spell reaches).
    if o.fight.distance == nil then c.fight.distance = DF.distance end
    if o.fight.petDmgTaken == nil then
      local ks = { 'petDmgTaken', 'petResummon', 'petTaunt', 'petSacrificeBelow', 'petTaintedBlood', 'petSpellLock', 'petDevourPerMin', 'petSoothingKiss' }
      for j = 1, #ks do c.fight[ks[j]] = DF[ks[j]] end
    end
  end
  local pairsOf = { { 'buffs', 'buffs' }, { 'debuffs', 'debuffs' }, { 'cons', 'consumables' } }
  for i = 1, 3 do
    local raw, tgt = type(o[pairsOf[i][1]]) == 'table' and o[pairsOf[i][1]] or {}, c[pairsOf[i][2]] or {}
    local list = {}                                         -- settings that moved to a new key (WL.RENAMED_SETTINGS, sim v203)
    for j = 1, #raw do list[j] = (WL.RENAMED_SETTINGS or {})[pairsOf[i][1] .. '.' .. tostring(raw[j])] or raw[j] end
    for k, e in pairs(tgt) do e.on = indexOf(list, k) ~= nil end
    for j = 1, #list do
      local name = pairsOf[i][1] .. '.' .. tostring(list[j])
      if not tgt[list[j]] and not indexOf(WL.RETIRED_SETTINGS, name) then unknown[#unknown + 1] = name end
    end
  end
  c.professions = c.professions or {}
  for k in pairs(c.professions) do c.professions[k] = (type(o.prof) == 'table' and o.prof[k]) and true or false end
  if isNum(o.petSpPct) then c.petSpPct = o.petSpPct end
  if type(o.succ) == 'table' then
    if isNum(o.succ.apPerSp) then c.pets.succubus.melee.apPerSp = o.succ.apPerSp end
    if isNum(o.succ.baseDps) then c.pets.succubus.melee.baseDps = o.succ.baseDps end
  end
  if isNum(o.bossArmor) then c.combat.bossArmor = o.bossArmor end
  if type(o.resist) == 'table' then
    if isNum(o.resist.shadow) then c.combat.targetResist.shadow = o.resist.shadow end
    if isNum(o.resist.fire) then c.combat.targetResist.fire = o.resist.fire end
  end
  if type(o.levelResist) == 'boolean' and c.combat.levelResist then c.combat.levelResist.on = o.levelResist end
  if o.resModel == 'fitted' or o.resModel == 'classic' then c.combat.resistModel = o.resModel end   -- a code without it keeps yours
  -- Sim v257: Count item summons is off by default; a code from before it counted the items' summoned creatures (Book of the
  -- Dead, Zarla's Snack Pouch, Cannonball Runner), so it opens with it on. (Saved settings from before: Core.lua, the default.)
  if type(o.itemSummons) == 'boolean' then c.itemSummons = o.itemSummons else c.itemSummons = true end
  for k, b in pairs(c.buffs or {}) do                         -- counts: a code without them sets 1
    if b.count ~= nil then
      local n = type(o.counts) == 'table' and o.counts[k]
      b.count = (isNum(n) and n > 0) and math.min(b.maxCount or 5, floor(n + 0.5)) or 1
    end
  end
  return unknown, o.gm == 'p1Bis' or o.gm == 'preBis' or o.gm == 'maxBis'   -- sim v212: + Max Pre-BiS; v252: + Phase 1 BiS (each build its own items)
end

-- ---------------------------------------------------------------------------------------------------------------------
-- build code (custom-builds.js)
-- ---------------------------------------------------------------------------------------------------------------------
-- A rule's condition as JSON: the lists of "all of" / "any of" stay lists (also when empty).
local function condJson(n)
  if type(n) ~= 'table' then return n end
  local o = {}
  for k, v in pairs(n) do o[k] = v end
  if (n.t == 'all' or n.t == 'any') and type(n.c) == 'table' then
    o.c = WL.jsonArray()
    for i = 1, #n.c do o.c[i] = condJson(n.c[i]) end
  elseif n.t == 'not' then o.c = condJson(n.c) end
  if type(n.v) == 'table' then o.v = copy(n.v) end            -- a named number, a cast time, the execute threshold
  return o
end
local function hasKeys(t) return type(t) == 'table' and next(t) ~= nil end
-- sim v238: a build's spell ranks (build.ranks = { <spell key> = <rank number>, nightfall = <the Shadow Bolt rank cast under
-- Shadow Trance> }; a spell not named = "Highest") with only spells of the sim and whole rank numbers 1 to 99. nil when
-- none is left. (custom-builds.js cleanRanks)
function WL.cleanRanks(r)
  if type(r) ~= 'table' then return nil end
  local out, any = {}, false
  for k, n in pairs(r) do
    if type(k) == 'string' and (k == 'nightfall' or WL.SPELLS[k] ~= nil) and type(n) == 'number' and n >= 1 and n <= 99 and n == floor(n) then
      out[k] = n; any = true
    end
  end
  return any and out or nil
end
function WL.encodeBuild(b)
  local o = { v = 1, short = b.short, talents = b.talents, pet = b.pet or NULL, sacrifice = b.sacrifice or NULL, oil = b.oil, rotation = WL.jsonArray(copy(b.rotation)) }
  if b.timeline and #b.timeline > 0 then
    o.tl = WL.jsonArray()
    for i = 1, #b.timeline do o.tl[i] = WL.jsonArray({ floor(b.timeline[i].t * 100 + 0.5) / 100, b.timeline[i].k }) end
  end
  local p = WL.cleanParams(b.params, WL.actionsInUse(b))
  if p then o.p = p end
  if type(b.rules) == 'table' and #b.rules > 0 then           -- rules, groups and variables of the build's own
    o.rules = WL.jsonArray()
    for i = 1, #b.rules do local r = b.rules[i]; o.rules[i] = { spell = r.spell, when = condJson(r.when), name = r.name, recastTick = r.recastTick } end
  end
  if hasKeys(b.groups) then o.groups = {}; for k, g in pairs(b.groups) do o.groups[k] = WL.jsonArray(copy(g)) end end
  if hasKeys(b.vars) then
    o.vars = {}
    for k, v in pairs(b.vars) do o.vars[k] = v.cond ~= nil and { cond = condJson(v.cond) } or { num = v.num } end
  end
  if hasKeys(b.actWhen) then                                  -- conditions on built-in actions
    o.aw = {}
    for k, w in pairs(b.actWhen) do o.aw[k] = condJson(w) end
  end
  if type(b.gearOf) == 'string' and b.gearOf ~= '' then o.g = b.gearOf end   -- sim v232: whose Pre-BiS gear list (kept for the website)
  local rk = WL.cleanRanks(b.ranks)                           -- sim v238: spell ranks
  if rk then o.rk = rk end
  return WL.BUILD_CODE_PREFIX .. WL.base64Encode(WL.jsonEncode(o))
end
function WL.decodeBuild(code)
  local o, err = decodeCode(code, WL.BUILD_CODE_PREFIX, 'build')
  if not o then return nil, err end
  if o.v ~= 1 or type(o.talents) ~= 'table' then return nil, 'Unknown build-code version' end
  local b = { short = sub(tostring(o.short or 'Custom build'), 1, 40), talents = {}, pet = type(o.pet) == 'string' and o.pet or nil,
              sacrifice = type(o.sacrifice) == 'string' and o.sacrifice or nil, oil = type(o.oil) == 'string' and o.oil or 'none', rotation = {} }
  local migrated
  b.talents, migrated = WL.migrateTalents(o.talents)
  local gone = 0                                             -- sim v288: talents (and timeline spells, below) that do not exist are left out
  for k, v in pairs(b.talents) do if not WL.TALENT_BY_KEY[k] or not (v > 0) then b.talents[k] = nil; gone = gone + 1 end end
  if gone > 0 then migrated[#migrated + 1] = gone .. ' unknown talent' .. (gone > 1 and 's' or '') .. ' left out' end
  if #migrated > 0 then b.migrated = migrated end              -- what a patch changed in this build
  if type(o.g) == 'string' and o.g ~= '' then b.gearOf = sub(o.g, 1, 40) end   -- sim v232: the build it came from (the website's gear list)
  if type(o.rotation) == 'table' then
    local rot = {}
    for i = 1, #o.rotation do rot[i] = tostring(o.rotation[i]) end
    b.rotation = WL.migrateRotation(rot)
  end
  b.params = type(o.p) == 'table' and WL.cleanParams(o.p) or nil
  if type(o.tl) == 'table' then
    b.timeline = {}
    for i = 1, #o.tl do
      local x = o.tl[i]
      local t = type(x) == 'table' and (x[1] == NULL and 0 or tonumber(x[1])) or nil
      if t and isNum(t) and WL.SPELLS[tostring(x[2])] then b.timeline[#b.timeline + 1] = { t = t, k = tostring(x[2]) } end
    end
  end
  if type(o.rules) == 'table' then
    b.rules = {}
    for i = 1, #o.rules do
      local r = o.rules[i]
      if type(r) == 'table' and type(r.spell) == 'string' then
        local tick = tonumber(r.recastTick)
        b.rules[#b.rules + 1] = { spell = r.spell, when = type(r.when) == 'table' and r.when or nil, name = r.name ~= nil and sub(tostring(r.name), 1, 40) or nil,
                                  recastTick = tick and tick > 0 and tick <= 5 and floor(tick + 0.5) or nil }   -- sim v233: a Wrack line cast again on itself after its tick N
      end
    end
  end
  if type(o.groups) == 'table' then
    b.groups = {}
    for k, g in pairs(o.groups) do
      if type(g) == 'table' and getmetatable(g) ~= nil then
        local l = {}
        for i = 1, #g do l[i] = tostring(g[i]) end
        b.groups[sub(tostring(k), 1, 30)] = l
      end
    end
  end
  if type(o.aw) == 'table' then
    b.actWhen = {}
    for k, w in pairs(o.aw) do if WL.ACTIONS[k] and w then b.actWhen[k] = w end end
    if next(b.actWhen) == nil then b.actWhen = nil end
  end
  if type(o.vars) == 'table' then
    b.vars = {}
    for k, v in pairs(o.vars) do
      if type(v) == 'table' and (v.cond or type(v.num) == 'number') then b.vars[sub(tostring(k), 1, 30)] = v.cond and { cond = v.cond } or { num = v.num } end
    end
  end
  b.ranks = WL.cleanRanks(o.rk)                                 -- sim v238: spell ranks (a code without them: every spell at "Highest")
  return b
end
