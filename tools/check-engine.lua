-- Lua side of tools/check-engine.js: plays one fight with the addon's engine and returns it as JSON text.
local WL = WLX
CHK = {}
local cfg, build
-- What the fights of one build and race share, as in WL.simulate: stats, spell table and the run's own table (runSetup in
-- Sim.lua). Fight 0 fills it, so a fight that changes something in it makes the next ones differ from the sim's.
local run

local function setPath(obj, parts, i, v)
  local k = parts[i]
  if i == #parts then
    if k == '*' then for kk in pairs(obj) do obj[kk] = v end else obj[k] = v end
    return
  end
  if k == '*' then for _, o in pairs(obj) do setPath(o, parts, i + 1, v) end else setPath(obj[k], parts, i + 1, v) end
end
function CHK.setScene(patch)
  run = nil
  cfg = WL.copy(WL.DEFAULT_CONFIG)
  for _, p in ipairs(patch) do
    local parts = {}
    for s in string.gmatch(p[1], '[^.]+') do parts[#parts + 1] = s end
    setPath(cfg, parts, 1, p[2])
  end
end
function CHK.setBuild(b) build, run = b, nil end

-- Did the fights change the run's own table? Its values against those of one a very short fight has just filled
-- (tools/fuzz-engine.js). Functions and the game's texts are not compared, only that something is there.
function CHK.runChanged(race)
  local function text(v, depth)
    if type(v) == 'number' then return string.format('%.17g', v) end
    if type(v) ~= 'table' then return type(v) == 'function' and 'f' or tostring(v) end
    if depth > 8 then return '...' end
    local o = {}
    for k, x in pairs(v) do o[#o + 1] = tostring(k) .. '=' .. text(x, depth + 1) end
    table.sort(o)
    return '{' .. table.concat(o, ',') .. '}'
  end
  local fresh = {}
  WL.simulateOnce(build, race, cfg, { seed = 1, duration = 0.01, stats = run.stats, table = run.table, pre = fresh })
  return text(fresh, 0) ~= text(run.pre, 0)
end

local function num(x)
  if x == nil then return 'null' end
  if x == math.huge then return '1e999' end
  if x == -math.huge then return '-1e999' end
  return string.format('%.17g', x)
end
function CHK.fight(race, i)
  local seed, dur = WL.fightParams(cfg, i)
  if not run or run.race ~= race then
    local stats = WL.computeStats(build, race, cfg)
    run = { race = race, stats = stats, table = WL.buildSpellTable(build, stats, cfg), pre = {} }
  end
  local r = WL.simulateOnce(build, race, cfg, { seed = seed, duration = dur, stats = run.stats, table = run.table, pre = run.pre })
  local rows = {}
  for k, x in pairs(r.bySpell) do
    rows[#rows + 1] = string.format('%q:[%s,%s,%s,%s,%s]', k, num(x.casts), num(x.dmg), num(x.misses), num(x.crits + x.tickCrits), num(x.castTime))
  end
  return '{"seed":' .. num(seed) .. ',"duration":' .. num(dur) .. ',"total":' .. num(r.total) .. ',"endMana":' .. num(r.endMana) .. ',"minMana":' .. num(r.minMana)
    .. ',"healthMin":' .. num(r.health.min) .. ',"healthEnd":' .. num(r.health.finish) .. ',"healthRegen":' .. num(r.health.regen) .. ',"healthLeech":' .. num(r.health.leech) .. ',"healthHealed":' .. num(r.health.healed) .. ',"lifeTaps":' .. num(r.lifeTaps) .. ',"threat":' .. num(r.threat)
    .. ',"idle":' .. num(r.idle) .. ',"clipped":' .. num(r.clipped) .. ',"exDmg":' .. num(r.exDmg) .. ',"pushbacks":' .. num(r.pushbacks) .. ',"chanEnds":' .. num(r.chanEnds) .. ',"chanDelay":' .. num(r.chanDelay) .. ',"chanPushEnds":' .. num(r.chanPushEnds) .. ',"chanRecasts":' .. num(r.chanRecasts) .. ',"petRegen":' .. num(r.petRegen)
    .. ',"v248":' .. CHK.v248(r) .. ',"rows":{' .. table.concat(rows, ',') .. '}}'
end
-- sim v248: demon health, Health Funnel, Soul Harvesting, dazes / stuns, Fire Shield casts (the order of tools/check-engine.js V248)
local PH_KEYS = { 'max', 'min', 'finish', 'taken', 'link', 'energies', 'funnel', 'devour', 'deaths', 'sacrifices', 'resummons', 'deadTime', 'absorbed', 'pushShielded', 'threat' }
function CHK.v248(r)
  local p, cc, v = r.petHealth or {}, r.cc or {}, {}
  for i = 1, #PH_KEYS do v[#v + 1] = num(p[PH_KEYS[i]]) end
  v[#v + 1] = num(p.firstDeath)
  v[#v + 1] = num(r.health.funnel); v[#v + 1] = num(r.harvestCasts); v[#v + 1] = num(r.harvests); v[#v + 1] = num(r.manaFromHarvest); v[#v + 1] = num(r.manaFromSpirit)
  v[#v + 1] = num(cc.dazes); v[#v + 1] = num(cc.stuns); v[#v + 1] = num(cc.stunImmune); v[#v + 1] = num(r.fireShieldCasts); v[#v + 1] = num(r.petOomTime)
  return '[' .. table.concat(v, ',') .. ']'
end
-- sim v288: the steps and the stat weights themselves (WL.weightStep, WL.statWeightRun, WL.combineWeights)
function CHK.weights(race, n, keys)
  local base, by, s, w = WL.statWeightRun(build, race, cfg, n, nil), {}, {}, {}
  for _, k in ipairs(keys) do by[k] = WL.statWeightRun(build, race, cfg, n, k) end
  local r = WL.combineWeights(cfg, base, by, build, race)
  for _, k in ipairs(keys) do s[#s + 1] = string.format('%q:%s', k, num(WL.weightStep(build, race, cfg, k))); w[#w + 1] = string.format('%q:%s', k, num(r[k])) end
  return '{"base":' .. num(base) .. ',"step":{' .. table.concat(s, ',') .. '},"w":{' .. table.concat(w, ',') .. '}}'
end
-- WL.validateBuild: how many problems the addon sees in this build; how many pre-pull buffs of worn items there are
function CHK.problems() return #WL.validateBuild(build) end
function CHK.prepull() return #WL.prepullFx(cfg) end
function CHK.table(race)
  local stats = WL.computeStats(build, race, cfg)
  local tbl = WL.buildSpellTable(build, stats, cfg)
  local s, t = {}, {}
  for _, k in ipairs({ 'int', 'spi', 'sta', 'maxMana', 'maxHealth', 'sp', 'hitPct', 'critPct', 'hastePct', 'attackHastePct', 'speedMult', 'mp5', 'pierce', 'spellPen', 'mp5Tick', 'gearCritPct', 'sacPct' }) do
    s[#s + 1] = string.format('%q:%s', k, num(stats[k]))
  end
  for k, e in pairs(tbl) do
    local f = {}
    for _, n in ipairs({ 'cast', 'cd', 'range', 'reach', 'cost', 'sp', 'critPct', 'critMult', 'directMult', 'periodicMult', 'ticks', 'costRed', 'op0', 'op22', 'ownDot', 'ownHit' }) do
      if e[n] ~= nil then f[#f + 1] = string.format('%q:%s', n, num(e[n])) end
    end
    t[#t + 1] = string.format('%q:{%s}', k, table.concat(f, ','))
  end
  return '{"stats":{' .. table.concat(s, ',') .. '},"table":{' .. table.concat(t, ',') .. '}}'
end
