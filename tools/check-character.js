// Checks the addon's "from the character sheet back to gear" step: for every ready build, race and a few buff sets the
// sim works out the character's totals from known gear; the addon must find that gear again from those totals alone.
// Also: a character with a ready build's talents gets that build back as its template, with the same priority list.
// And: the rules, groups and variables of an imported build go with its priority list, and are played.
//   node tools/check-character.js
const path = require('path'), assert = require('assert');
const { newLua } = require('./lua-host.js');
const host = newLua();
host.loadAddon(['Data.lua', 'Engine.lua', 'Sim.lua', 'Codes.lua', 'Character.lua']);
const out = host.eval(`
local WL, n, bad = WLX, 0, {}
local buffSets = { {}, { arcaneIntellect = true, blessingOfKings = true, markOfTheWild = true, fortitude = true, divineSpirit = true, blessingOfWisdom = true, moonkinAura = true }, { blessingOfKings = true, concentrationAura = true, manaSpring = true } }
local gears = { WL.DEFAULT_CONFIG.gear, { sp = 1000, shadowSp = 21, fireSp = 40, hitPct = 17, critPct = 20.5, hastePct = 6, pierce = 40, spellPen = 25, int = 250, spi = 100, sta = 300, mp5 = 14, weaponIsSword = false },
  { sp = 37, shadowSp = 0, fireSp = 0, hitPct = 0, critPct = 3.2, hastePct = 0, pierce = 0, spellPen = 0, int = -40, spi = -30, sta = -10, mp5 = 0 } }
local fields = { 'sp', 'shadowSp', 'fireSp', 'hitPct', 'critPct', 'hastePct', 'pierce', 'spellPen', 'int', 'spi', 'sta', 'mp5' }
for bi = 1, #WL.BUILDS do
  local b = WL.BUILDS[bi]
  for _, race in ipairs({ 'human', 'gnome', 'orc', 'undead', 'troll' }) do
    for si = 1, #buffSets do
      for gi = 1, #gears do
        for _, withSupp in ipairs({ false, true }) do
          local cfg = WL.copy(WL.DEFAULT_CONFIG)
          for k, x in pairs(cfg.buffs) do x.on = buffSets[si][k] and true or false end
          for _, x in pairs(cfg.consumables) do x.on = false end
          cfg.gear = WL.copy(gears[gi]); cfg.gear.critIncludesAll = false
          local build = WL.copy(b); build.oil = 'none'
          local s = WL.computeStats(build, race, cfg)
          local supp = WL.talentValue(build, 'suppression', 'hitPct')
          local sheet = { int = s.int, spi = s.spi, sta = s.sta, sp = s.sp, spShadow = s.sp + s.schoolSp.shadow, spFire = s.sp + s.schoolSp.fire,
            hit = s.hitPctUncapped - cfg.combat.baseHitPct - (withSupp and 0 or supp), crit = s.critPct, haste = s.hastePct, mp5 = s.mp5 - s.mp5Tick, pierce = s.pierce, spellPen = s.spellPen }
          local g = WL.gearFromSheet(sheet, { raceKey = race, talents = build.talents, pet = build.pet, sacrifice = build.sacrifice, buffs = buffSets[si], hitHasSuppression = withSupp })
          for _, f in ipairs(fields) do
            n = n + 1
            if math.abs(g[f] - gears[gi][f]) > 0.001 then bad[#bad + 1] = b.key .. ' ' .. race .. ' buffs ' .. si .. ' gear ' .. gi .. ' ' .. f .. ': ' .. tostring(g[f]) .. ' instead of ' .. tostring(gears[gi][f]) end
          end
          -- the gear found plays with the same health (sim v237: 15 health per Stamina above 20; Touch of the Grave and Life Tap go by it)
          local c2 = WL.copy(cfg); c2.gear = g
          local s2 = WL.computeStats(build, race, c2)
          n = n + 1
          if math.abs(s2.maxHealth - s.maxHealth) > 0.05 then bad[#bad + 1] = b.key .. ' ' .. race .. ' buffs ' .. si .. ' gear ' .. gi .. ' health: ' .. s2.maxHealth .. ' instead of ' .. s.maxHealth end
        end
      end
    end
  end
  -- the template of a build's own talents is that build, and its priority list comes back unchanged
  local key = WL.bestTemplate(b.talents, WL.BUILDS, b.pet)
  n = n + 1
  if key ~= b.key then bad[#bad + 1] = 'template of ' .. b.key .. ' is ' .. tostring(key) end
  local cb, notes = WL.characterBuild({ talents = b.talents, pet = b.pet, sacrifice = b.sacrifice, oil = b.oil }, b)
  n = n + 1
  if table.concat(cb.rotation, ',') ~= table.concat(b.rotation, ',') or #notes > 0 or #WL.validateBuild(cb) > 0 then
    bad[#bad + 1] = 'character build of ' .. b.key .. ': ' .. table.concat(cb.rotation, ',') .. ' / ' .. table.concat(notes, ' ') .. ' / ' .. table.concat(WL.validateBuild(cb), ' ')
  end
end
-- sim v237 (patch of 1 December 2026): 15 health per point of Stamina above 20 (was 10), whatever adds to the Stamina
do
  for _, key in ipairs({ 'demo_pact_succ_sb', 'wrack_ds' }) do
    local cfg = WL.copy(WL.DEFAULT_CONFIG); cfg.gear = WL.copy(cfg.gear)
    cfg.gear.sta = 100; local s0 = WL.computeStats(WL.BUILD_BY_KEY[key], 'undead', cfg)
    cfg.gear.sta = 160; local s1 = WL.computeStats(WL.BUILD_BY_KEY[key], 'undead', cfg)
    n = n + 1
    if s1.sta <= s0.sta or math.abs((s1.maxHealth - s0.maxHealth) - 15 * (s1.sta - s0.sta)) > 1e-6 then bad[#bad + 1] = key .. ': ' .. (s1.maxHealth - s0.maxHealth) .. ' health for ' .. (s1.sta - s0.sta) .. ' Stamina' end
  end
end
-- the Wrack filler's number (cast again on itself after its tick) goes with the rotation you picked; left out without the Wrack talent
do
  local w = WL.copy(WL.BUILD_BY_KEY.wrack_ds)
  w.params = w.params or {}; w.params.wrack = { tick = 4 }
  local cb = WL.characterBuild({ talents = w.talents, pet = w.pet, sacrifice = w.sacrifice, oil = w.oil }, w)
  n = n + 1
  if not (cb.params and cb.params.wrack and cb.params.wrack.tick == 4) or WL.actionParams(cb, 'wrack').tick ~= 4 then bad[#bad + 1] = 'the tick of the Wrack filler is lost' end
  local none = WL.characterBuild({ talents = {}, pet = nil, sacrifice = nil, oil = 'none' }, w)
  n = n + 1
  if none.params and none.params.wrack then bad[#bad + 1] = 'the Wrack filler has a tick without Wrack in the list' end
  local plain = WL.characterBuild({ talents = w.talents, pet = w.pet, sacrifice = w.sacrifice, oil = w.oil }, WL.BUILD_BY_KEY.wrack_ds)
  n = n + 1
  if WL.actionParams(plain, 'wrack').tick ~= 0 then bad[#bad + 1] = 'the ready build casts Wrack on itself' end
end
-- a rotation with rules, groups and variables of its own (an imported build): your character plays them too
do
  local function ser(v)
    if type(v) ~= 'table' then return type(v) == 'number' and string.format('%.6g', v) or tostring(v) end
    local ks, o = {}, {}
    for k in pairs(v) do ks[#ks + 1] = k end
    table.sort(ks, function(a, b) return tostring(a) < tostring(b) end)
    for _, k in ipairs(ks) do o[#o + 1] = tostring(k) .. '=' .. ser(v[k]) end
    return '{' .. table.concat(o, ',') .. '}'
  end
  local function check(ok, what) n = n + 1; if not ok then bad[#bad + 1] = 'own rules: ' .. what end end
  local function same(got, want, what) check(got == want, what .. ': ' .. tostring(got) .. ' instead of ' .. tostring(want)) end
  local function import(b) local d = assert(WL.decodeBuild(WL.encodeBuild(b))); d.key = 'import1'; return d end
  local function char(b, t) return { talents = t or b.talents, pet = b.pet, sacrifice = b.sacrifice, oil = b.oil } end
  local w = WL.copy(WL.BUILD_BY_KEY.wrack_ds)
  w.short = 'Rules'
  w.rules = {
    { spell = 'lifeTap', when = { t = 'mana', op = '<', v = 10 } },                                                              -- 0: trained by everyone
    { spell = 'deathCoil', name = 'Coil', when = { t = 'all', c = { { t = 'var', name = 'Late' }, { t = 'any', c = { { t = 'mana', op = '>', v = { var = 'Some' } }, { t = 'shards', op = '>=', v = 0 } } } } } },   -- 1
    { spell = 'siphonLife', name = 'Siphon', when = { t = 'dot', spell = 'siphonLife', op = '<=', v = 0 } },                     -- 2
    { spell = 'immolate', when = { t = 'all', c = { { t = 'dot', spell = 'immolate', op = '<=', v = { cast = 'immolate' } }, { t = 'fight', what = 'bossHp', op = '>', v = { exec = 1 } } } } },   -- 3
    { spell = 'wrack', recastTick = 4 },                                                                                        -- 4: the filler
  }
  w.vars = { Late = { cond = { t = 'fight', what = 'elapsed', op = '>=', v = { var = 'Some' } } }, Some = { num = 8 }, Never = { cond = { t = 'any', c = {} } } }
  w.groups = { Dots = { 'rule:2', 'corruption', 'rule:3' }, Only = { 'siphonLife' }, Unused = { 'rule:1' } }
  w.actWhen = { corruption = { t = 'not', c = { t = 'var', name = 'Never' } } }
  w.params = nil
  w.rotation = { 'rule:0', 'curseOfElements', 'rule:1', 'group:Dots', 'group:Only', 'lifeTapNeed', 'rule:4' }
  local tpl = import(w)
  same(table.concat(WL.validateBuild(tpl), ' '), '', 'the test build is legal')
  -- the same talents: everything comes over, nothing to tell
  local cb, notes = WL.characterBuild(char(w), tpl)
  same(table.concat(notes, ' '), '', 'notes with the same talents')
  same(table.concat(WL.validateBuild(cb, true), ' '), '', 'problems with the same talents')
  same(table.concat(cb.rotation, ','), table.concat(w.rotation, ','), 'the list')
  same(ser(cb.rules), ser(w.rules), 'the rules')
  same(ser(cb.vars), ser(w.vars), 'the variables')
  same(ser(cb.groups), ser({ Dots = w.groups.Dots, Only = w.groups.Only }), 'the groups the list uses')
  same(ser(cb.actWhen), ser(w.actWhen), 'the condition of an action inside a group')
  -- a build code of it brings the same build back
  local back = assert(WL.decodeBuild(WL.encodeBuild(cb)))
  for _, f in ipairs({ 'rotation', 'rules', 'groups', 'vars', 'actWhen' }) do same(ser(back[f]), ser(cb[f]), 'build code, ' .. f) end
  if not (cb.rules and cb.groups and cb.vars and cb.actWhen) then return n .. '|' .. table.concat(bad, '\\n') end
  -- the fight: exactly the imported build's own, and the rules are played
  local cfg = WL.copy(WL.DEFAULT_CONFIG)
  local function play(b) local c = WL.copy(cfg); c.fight.seed = 77; return WL.simulateOnce(b, 'orc', c, { duration = 120 }) end
  local function casts(r, k) return r.bySpell[k] and r.bySpell[k].casts or 0 end
  local rt, rc = play(tpl), play(cb)
  same(rc.dps, rt.dps, 'DPS of your character with the talents of the imported build')
  for _, k in ipairs({ 'deathCoil', 'siphonLife', 'immolate', 'corruption', 'wrack' }) do
    check(casts(rc, k) > 0, 'your character never casts ' .. k)
  end
  check((rc.chanRecasts or 0) > 0 and rc.chanRecasts == rt.chanRecasts, 'the "cast again after its tick" of a rule is not played')
  check(WL.simulate(cb, 'orc', cfg, { iterations = 2 }).dps > 50, 'simulate')
  -- copies: changing your build leaves the imported one alone
  local was = ser(tpl)
  cb.rules[2].when.c[1].name = 'x'; cb.rules[1].spell = 'x'; cb.vars.Some.num = 99; cb.vars.Late.cond.op = '<'; cb.groups.Dots[1] = 'x'; cb.actWhen.corruption.c = nil; cb.rotation[1] = 'x'
  same(ser(tpl), was, 'the imported build was changed through yours')
  -- without Siphon Life: its rule and its group are gone and named once each, the numbers of the rules follow
  local t = WL.copy(w.talents); t.siphonLife = nil
  local tb, tn = WL.characterBuild(char(w, t), tpl)
  same(table.concat(tb.rotation, ','), 'rule:0,curseOfElements,rule:1,group:Dots,lifeTapNeed,rule:3', 'the list without Siphon Life')
  same(ser(tb.groups), ser({ Dots = { 'corruption', 'rule:2' } }), 'the groups without Siphon Life')
  same(ser(tb.rules), ser({ w.rules[1], w.rules[2], w.rules[4], w.rules[5] }), 'the rules without Siphon Life')
  same(table.concat(tn, ' '), 'Left out of the priority list (talent or demon missing): ' .. WL.actionLabel(tpl, 'rule:2') .. '; ' .. WL.actionLabel(tpl, 'siphonLife') .. '.', 'the note without Siphon Life')
  check(table.concat(tn, ' '):find('Siphon: Siphon Life if', 1, true), 'the note names the rule in words')
  same(table.concat(WL.validateBuild(tb, true), ' '), '', 'problems without Siphon Life')
  local ttpl = WL.copy(tpl); ttpl.talents = t; ttpl.rotation = WL.copy(tpl.rotation)
  for i = #ttpl.rotation, 1, -1 do if ttpl.rotation[i] == 'group:Only' then table.remove(ttpl.rotation, i) end end
  ttpl.groups.Dots = { 'corruption', 'rule:3' }                     -- by hand, with the old numbers
  same(play(tb).dps, play(ttpl).dps, 'DPS without Siphon Life')
  check(casts(play(tb), 'deathCoil') > 0, 'no Death Coil without Siphon Life')
  -- no talents at all: the filler rule is gone too, Shadow Bolt takes its place; the rules everyone can cast stay
  local nb, nn = WL.characterBuild({ talents = {}, oil = 'none' }, tpl)
  same(table.concat(nb.rotation, ','), 'rule:0,curseOfElements,rule:1,group:Dots,lifeTapNeed,shadowBolt', 'the list without talents')
  same(#nb.rules, 3, 'the rules without talents')
  check(nn[1]:find('Shadow Bolt is the filler', 1, true) and nn[2] and nn[2]:find(WL.actionLabel(tpl, 'rule:4'), 1, true), 'the notes without talents: ' .. table.concat(nn, ' '))
  same(table.concat(WL.validateBuild(nb, true), ' '), '', 'problems without talents')
  check(casts(play(nb), 'deathCoil') > 0, 'no Death Coil without talents')
  -- Shadow Bolt with a condition above a filler you lack: it is no filler, so one without a condition is put below it
  local s = WL.copy(tpl); s.rotation = { 'shadowBolt', 'rule:4' }; s.actWhen = { shadowBolt = { t = 'mana', op = '>', v = 50 } }; s.groups = nil
  local sb = WL.characterBuild({ talents = {}, oil = 'none' }, s)
  same(table.concat(WL.validateBuild(sb, true), ' '), '', 'Shadow Bolt with a condition, the filler missing')
  local sa = #sb.rotation == 2 and WL.actionOf(sb.rotation[2], sb)
  check(sb.rotation[1] == 'shadowBolt' and sa and sa.rule and sa.rule.spell == 'shadowBolt', 'Shadow Bolt with a condition: ' .. table.concat(sb.rotation, ','))
  -- nothing below the filler is kept: the filler is a rule without a condition, or stands inside a group
  local f = WL.copy(tpl); f.rotation = { 'rule:1', 'group:G', 'lifeTapNeed', 'shadowBolt' }; f.groups = { G = { 'corruption', 'rule:4', 'immolate' } }
  local fb = WL.characterBuild(char(w), f)
  same(table.concat(WL.expandGroups(fb), ','), 'rule:1,corruption,rule:4', 'below a filler in a group')
  same(#f.groups.G, 3, 'the group of the imported build')
  same(table.concat(WL.validateBuild(fb, true), ' '), '', 'problems with a filler in a group')
  f.rotation = { 'rule:1', 'rule:4', 'shadowBolt' }
  same(table.concat(WL.characterBuild(char(w), f).rotation, ','), 'rule:1,rule:4', 'below a filler rule')
  f.rotation = { 'rule:2', 'shadowBolt' }                           -- a rule with a condition is no filler
  same(table.concat(WL.characterBuild(char(w), f).rotation, ','), 'rule:2,shadowBolt', 'a rule with a condition')
  f.rotation = { 'rule:99', 'group:Gone', 'shadowBolt' }            -- names of nothing
  local gb, gn = WL.characterBuild(char(w), f)
  same(table.concat(gb.rotation, ',') .. #gn, 'shadowBolt0', 'a rule and a group that do not exist')
  -- the number of a built-in action inside a group
  f.rotation = { 'group:G' }; f.groups = { G = { 'wrack' } }; f.params = { wrack = { tick = 3 } }
  same(WL.actionParams(WL.characterBuild(char(w), f), 'wrack').tick, 3, 'the tick of Wrack in a group')
  -- a build saved by an older version of the addon can have lost numbers of its conditions ({} where the cast time of a
  -- spell or the execute % stood): such a line is left out and named, never cast without its condition, and what is left plays
  do
    local lost = { t = 'dot', spell = 'immolate', op = '<=', v = {} }
    local function broken(edit)
      local o = WL.copy(tpl); edit(o)
      local oc = import(o)                                            -- as it is stored
      local x, xn = WL.characterBuild(char(w), oc)
      same(table.concat(WL.validateBuild(x, true), ' '), '', 'problems of a build with a lost number')
      check(#WL.validateBuild(oc) > 0, 'the test build with a lost number has no problem')
      check(play(x).dps > 50, 'a build with a lost number does not play')
      local rb = assert(WL.decodeBuild(WL.encodeBuild(x)))
      same(ser({ rb.rotation, rb.rules, rb.groups, rb.vars, rb.actWhen }), ser({ x.rotation, x.rules, x.groups, x.vars, x.actWhen }), 'build code of a build with a lost number')
      return x, table.concat(xn, ' '), xn
    end
    local ONE = 'Left out of the priority list, because this line of the loaded build is incomplete (the condition cannot be read): '
    local MANY = 'Left out of the priority list, because these lines of the loaded build are incomplete (the condition cannot be read): '
    local BACK = '. Load the build code again on the Codes page to bring it back.'
    -- a rule: the ones after it keep their place, under new numbers
    local x, nt = broken(function(o) o.rules[3].when = lost end)
    same(nt, ONE .. 'Siphon: Siphon Life' .. BACK, 'the note of an incomplete rule')
    same(table.concat(WL.expandGroups(x), ','), 'rule:0,curseOfElements,rule:1,corruption,rule:2,siphonLife,lifeTapNeed,rule:3', 'the list without an incomplete rule')
    same(ser(x.rules), ser({ w.rules[1], w.rules[2], w.rules[4], w.rules[5] }), 'the rules without an incomplete one')
    -- deep inside a condition
    x, nt = broken(function(o) o.rules[4].when = { t = 'not', c = { t = 'any', c = { { t = 'pet' }, lost } } } end)
    same(nt, ONE .. 'Immolate' .. BACK, 'the note of an incomplete part of a condition')
    check(casts(play(x), 'immolate') == 0, 'Immolate is cast without its condition')
    -- the condition of a built-in action (here inside a group): the action goes too
    x, nt = broken(function(o) o.actWhen = { corruption = lost, lifeTapNeed = { t = 'mana', op = '<', v = 80 } } end)
    same(nt, ONE .. WL.ACTIONS.corruption.label .. BACK, 'the note of an incomplete condition of an action')
    same(table.concat(WL.expandGroups(x), ','), 'rule:0,curseOfElements,rule:1,rule:2,rule:3,siphonLife,lifeTapNeed,rule:4', 'the list without an incomplete action')
    same(ser(x.actWhen), ser({ lifeTapNeed = { t = 'mana', op = '<', v = 80 } }), 'the other conditions stay')
    check(casts(play(x), 'corruption') == 0, 'Corruption is cast without its condition')
    -- a variable: what refers to it, also through another variable or as a number, goes too
    x, nt = broken(function(o) o.vars.Never = { cond = lost } end)
    same(nt, ONE .. WL.ACTIONS.corruption.label .. BACK, 'the note of an incomplete variable')
    check(x.vars.Never == nil and x.vars.Late and x.vars.Some, 'the variables without the incomplete one')
    x, nt = broken(function(o) o.vars.Deep = { cond = { t = 'all', c = { lost } } }; o.vars.Never = { cond = { t = 'not', c = { t = 'var', name = 'Deep' } } }; o.rules[3].when = { t = 'var', name = 'Never' } end)
    same(nt, MANY .. 'Siphon: Siphon Life; ' .. WL.ACTIONS.corruption.label .. BACK:gsub(' it ', ' them '), 'the note of a variable that refers to an incomplete one')
    check(x.vars.Never == nil and x.vars.Deep == nil, 'a variable that refers to an incomplete one')
    x, nt = broken(function(o) o.vars.Some = { num = 8, cond = lost } end)   -- a number that is none: Late falls with it
    same(nt, ONE .. 'Coil: Death Coil' .. BACK, 'the note of an incomplete number')
    check(x.vars.Late == nil, 'a variable that compares with an incomplete number')
    -- a variable or rule nothing uses: gone without a word
    x, nt = broken(function(o) o.vars.Spare = { cond = lost }; o.rules[6] = { spell = 'lifeTap', when = lost } end)
    same(nt, '', 'the note of incomplete things nothing uses')
    same(table.concat(x.rotation, ','), table.concat(tpl.rotation, ','), 'the list with incomplete things nothing uses')
    same(#x.rules, 5, 'the rules with an incomplete one nothing uses')
    -- a whole group of incomplete lines, and a filler that had a condition
    x, nt = broken(function(o) o.actWhen.siphonLife = lost; o.rotation = { 'group:Only', 'shadowBolt', 'rule:4' }; o.actWhen.shadowBolt = lost end)
    same(table.concat(x.rotation, ','), 'rule:4', 'a group of incomplete lines')
    same(nt, MANY .. WL.ACTIONS.siphonLife.label .. '; ' .. WL.ACTIONS.shadowBolt.label .. BACK:gsub(' it ', ' them '), 'the note of a group of incomplete lines')
    -- talent missing and incomplete: the talent is told, and in words
    local o = WL.copy(tpl); o.rules[3].when = lost
    local _, on = WL.characterBuild(char(w, t), import(o))
    same(table.concat(on, ' '), 'Left out of the priority list (talent or demon missing): Siphon: Siphon Life; ' .. WL.actionLabel(tpl, 'siphonLife') .. '.', 'the note of an incomplete rule without its talent')
  end
  -- made-up lists with every talent set: what is left plays in the same order, is legal, and goes through a build code
  local plain = { 'corruption', 'immolate', 'siphonLife', 'curseOfElements', 'conflagrate', 'shadowburn', 'lifeTapNeed', 'shadowTrance', 'wrackDots' }
  local spells = { 'shadowBolt', 'conflagrate', 'shadowburn', 'incinerate', 'siphonLife', 'wrack', 'deathCoil', 'corruption', 'lifeTap', 'soulFire', 'searingPain', 'baneOfDoom' }
  local seed = 5
  local function rnd(k) seed = (seed * 1103 + 12345) % 65521; return seed % k + 1 end
  for round = 1, 25 do
    local m = { key = 'import9', short = 'Made up', talents = {}, oil = 'none', rules = {}, groups = {}, vars = { V = { cond = { t = 'mana', op = '>', v = { var = 'N' } } }, N = { num = 3 } }, rotation = {} }
    for i = 1, 8 do m.rules[i] = { spell = spells[rnd(#spells)], name = 'R' .. i, when = rnd(8) > 1 and { t = 'var', name = 'V' } or nil } end
    local function any() if rnd(2) == 1 then return 'rule:' .. string.format('%d', rnd(8) - 1) end return plain[rnd(#plain)] end
    for g = 1, 2 do m.groups['G' .. g] = {}; for i = 1, 3 do m.groups['G' .. g][i] = any() end end
    local seen = {}
    local function add(x) if not seen[x] then seen[x] = true; m.rotation[#m.rotation + 1] = x end end
    for i = 1, 8 do local q = rnd(5); add(q <= 2 and 'group:G' .. string.format('%d', q) or any()) end
    add('shadowBolt')
    for bi = 0, #WL.BUILDS do
      local tal = bi > 0 and WL.BUILDS[bi].talents or {}
      local want, all = {}, WL.expandGroups(m)
      for i = 1, #all do
        local A = WL.actionOf(all[i], m)
        local need = A.rule and WL.SPELLS[A.rule.spell].talent or WL.GATED_ACTIONS[all[i]]
        if not need or (tal[need] or 0) > 0 then want[#want + 1] = A.label; if A.filler then break end end
      end
      local mb = WL.characterBuild({ talents = tal, oil = 'none' }, m)
      local got = WL.expandGroups(mb)
      for i = 1, #got do local A = WL.actionOf(got[i], mb); got[i] = A and A.label or ('nothing: ' .. got[i]) end
      same(table.concat(got, ' / '), table.concat(want, ' / '), 'made-up list ' .. round .. ', talents ' .. bi)
      same(table.concat(WL.validateBuild(mb, true), ' '), '', 'problems of made-up list ' .. round .. ', talents ' .. bi)
      local rb = assert(WL.decodeBuild(WL.encodeBuild(mb)))
      same(ser({ rb.rotation, rb.rules, rb.groups, rb.vars }), ser({ mb.rotation, mb.rules, mb.groups, mb.vars }), 'build code of made-up list ' .. round .. ', talents ' .. bi)
      if bi == round % 5 then check(WL.simulate(mb, 'orc', WL.DEFAULT_CONFIG, { iterations = 1 }).dps >= 0, 'fight of made-up list ' .. round) end
    end
  end
end
-- Wrack DS, the first ready build with rules of its own: a character without Siphon Life loses its rule and its line (told once);
-- without Wrack the filler changes, the rules stay; an unused rule asks for no talent
do
  local w = WL.BUILD_BY_KEY.wrack_ds
  local function char(miss)
    local t = WL.copy(w.talents); if miss then t[miss] = nil end
    local b, nt = WL.characterBuild({ talents = t, pet = w.pet, sacrifice = w.sacrifice, oil = w.oil }, w)
    return b, table.concat(nt, ' ')
  end
  local function check(ok, what) n = n + 1; if not ok then bad[#bad + 1] = 'Wrack DS: ' .. what end end
  check(#w.rules == 2 and not w.imported, 'no rules')
  local b, nt = char()
  check(nt == '' and #b.rules == 2 and b.actWhen.shadowTrance and b.actWhen.lifeTapNeed and table.concat(b.rotation, ',') == table.concat(w.rotation, ','), 'with its talents: ' .. nt)
  check(b.rules ~= w.rules and b.rules[1] ~= w.rules[1] and b.rules[1].when ~= w.rules[1].when, 'the rules are copies')
  local sb, sn = char('siphonLife')
  check(table.concat(sb.rotation, ',') == 'curseOfElements,deathCoilFinisher,corruption,rule:0,baneOfAgony,shadowTrance,lifeTapNeed,activateTrinket,wrack', 'list without Siphon Life: ' .. table.concat(sb.rotation, ','))
  check(#sb.rules == 1 and sb.rules[1].spell == 'baneOfAgony', 'rules without Siphon Life')
  check(sn == 'Left out of the priority list (talent or demon missing): ' .. WL.ACTIONS.siphonLife.label .. '.', 'note without Siphon Life: ' .. sn)
  check(#WL.validateBuild(sb, true) == 0 and WL.simulate(sb, 'orc', WL.DEFAULT_CONFIG, { iterations = 2 }).dps > 50, 'does not play without Siphon Life')
  local wb, wn = char('wrack')
  check(#wb.rules == 2 and wb.rotation[#wb.rotation] == 'shadowBolt' and wn:find('Shadow Bolt is the filler', 1, true) and #WL.validateBuild(wb, true) == 0, 'without Wrack: ' .. wn)
  local nb = WL.characterBuild({ talents = {}, oil = 'none' }, w)
  check(#nb.rules == 1 and #WL.validateBuild(nb, true) == 0, 'without talents')
  -- a rule that is not in the list, its talent missing: legal, left out without a word
  local u = WL.copy(w); u.key = 'import1'
  for i = #u.rotation, 1, -1 do if u.rotation[i] == 'rule:1' or u.rotation[i] == 'siphonLife' then table.remove(u.rotation, i) end end
  u.talents.siphonLife = nil
  check(#WL.validateBuild(u, true) == 0, 'an unused rule: ' .. table.concat(WL.validateBuild(u, true), ' '))
  local ub, un = WL.characterBuild({ talents = u.talents, sacrifice = u.sacrifice, oil = 'none' }, u)
  check(#un == 0 and #ub.rules == 1 and table.concat(ub.rotation, ',') == table.concat(u.rotation, ','), 'an unused rule: ' .. table.concat(un, ' '))
  table.insert(u.rotation, 3, 'rule:1')
  check(#WL.validateBuild(u, true) == 1, 'a used rule without its talent')
  ub, un = WL.characterBuild({ talents = u.talents, sacrifice = u.sacrifice, oil = 'none' }, u)
  check(#un == 1 and un[1]:find('Siphon Life if', 1, true) and #WL.validateBuild(ub, true) == 0, 'a used rule without its talent: ' .. table.concat(un, ' '))
end
-- a race's Intellect is in its crit (sim v234), and is found again from the sheet: the same gear for every race
do
  local b = WL.copy(WL.BUILD_BY_KEY.wrack_ds); b.oil = 'none'; b.talents = {}; b.sacrifice = nil
  local cfg = WL.copy(WL.DEFAULT_CONFIG)
  for _, x in pairs(cfg.buffs) do x.on = false end
  for _, x in pairs(cfg.consumables) do x.on = false end
  cfg.gear = WL.copy(gears[2]); cfg.gear.critIncludesAll = false
  for _, race in ipairs({ 'human', 'gnome', 'orc', 'undead', 'troll' }) do
    local s, rc = WL.computeStats(b, race, cfg), 0
    for _, r in ipairs(WL.RACES[race].racials) do if r.effect == 'critPct' then rc = r.value end end
    local want = gears[2].critPct + WL.RACES[race].offset.int * cfg.combat.critPerInt + rc
    n = n + 1
    if math.abs(s.critPct - want) > 1e-6 then bad[#bad + 1] = race .. ' crit ' .. s.critPct .. ' instead of ' .. want end
    local g = WL.gearFromSheet({ int = s.int, spi = s.spi, sta = s.sta, sp = s.sp, hit = 0, crit = s.critPct, haste = s.hastePct, mp5 = s.mp5 }, { raceKey = race, talents = {}, buffs = {} })
    n = n + 1
    if math.abs(g.critPct - gears[2].critPct) > 0.001 or math.abs(g.int - gears[2].int) > 0.001 then bad[#bad + 1] = race .. ': gear crit ' .. g.critPct .. ', Int ' .. g.int end
  end
end
-- Headmaster's Charge (13937): its +20 Intellect, used before the pull, counts once for whoever wears it, whether its buff was on
-- you while reading or not; the buff of somebody else's staff stays in the numbers
do
  local STAFF = 13937
  local function check(ok, what) n = n + 1; if not ok then bad[#bad + 1] = "Headmaster's Charge: " .. what end end
  local function config(gear, buffs, gb)
    local cfg = WL.copy(WL.DEFAULT_CONFIG)
    for k, x in pairs(cfg.buffs) do x.on = buffs[k] and true or false end
    for _, x in pairs(cfg.consumables) do x.on = false end
    cfg.gear = WL.copy(gear); cfg.gear.critIncludesAll = false; cfg.gearBuilder = gb
    return cfg
  end
  local function sheetOf(build, race, cfg)
    local s = WL.computeStats(build, race, cfg)
    return { int = s.int, spi = s.spi, sta = s.sta, sp = s.sp, spShadow = s.sp + s.schoolSp.shadow, spFire = s.sp + s.schoolSp.fire,
      hit = s.hitPctUncapped - cfg.combat.baseHitPct - WL.talentValue(build, 'suppression', 'hitPct'), crit = s.critPct, haste = s.hastePct, mp5 = s.mp5 - s.mp5Tick, pierce = s.pierce, spellPen = s.spellPen }, s
  end
  local worn = { mainHand = STAFF, items = { [16] = STAFF } }
  local gb = WL.wornGearBuilder(worn)
  check(gb and #WL.prepullFx({ gearBuilder = gb }) == 1, 'not counted when worn')
  check(WL.wornEffectNames(worn)[1] == "Headmaster's Charge" and #WL.wornEffectNames(worn, true) == 0, 'named')
  local builds = { WL.BUILD_BY_KEY.wrack_ds, WL.BUILD_BY_KEY.demo_pact_succ_sb }
  for bn, bb in ipairs(builds) do
    local build = WL.copy(bb); build.oil = 'none'
    for _, race in ipairs(bn == 1 and { 'human', 'gnome', 'orc', 'undead', 'troll' } or { 'gnome' }) do
      for bi = 1, 2 do
        local buffs, G = buffSets[bi], gears[2]
        local kings = buffs.blessingOfKings and 1.1 or 1
        local on, s1 = sheetOf(build, race, config(G, buffs, gb))
        local off, s0 = sheetOf(build, race, config(G, buffs, nil))
        check(math.abs(s1.int - s0.int - 20 * kings) < 1e-6 and math.abs(s1.critPct - s0.critPct - 20 * kings * WL.DEFAULT_CONFIG.combat.critPerInt) < 1e-6 and s1.maxMana > s0.maxMana, 'the sim does not add it: ' .. race .. ' buffs ' .. bi)
        local state = { raceKey = race, talents = build.talents, pet = build.pet, sacrifice = build.sacrifice, buffs = buffs, prepull = true }
        local plain = WL.copy(state); plain.prepull = nil
        local cases = { { on, state, worn, 0, 'on you' }, { off, plain, worn, 0, 'not on you' }, { on, state, { mainHand = 1 }, 20, "somebody else's" }, { on, state, nil, 20, 'nothing known of what you wear' }, { on, plain, worn, 20, 'saved without the mark' } }
        for _, c in ipairs(cases) do
          local g = WL.gearFromSheet(c[1], c[2], c[3])
          for _, f in ipairs(fields) do
            local want = G[f]
            if f == 'int' then want = want + c[4] elseif f == 'critPct' then want = want + c[4] * WL.DEFAULT_CONFIG.combat.critPerInt end
            check(math.abs(g[f] - want) <= 0.001, race .. ' ' .. build.key .. ' buffs ' .. bi .. ', ' .. c[5] .. ': ' .. f .. ' ' .. tostring(g[f]) .. ' instead of ' .. tostring(want))
          end
          if c[3] == worn and c[4] == 0 then             -- simmed as you are: the totals with it, once
            local s = WL.computeStats(build, race, config(g, buffs, WL.wornGearBuilder(worn)))
            for _, k in ipairs({ 'int', 'critPct', 'maxMana', 'sp', 'spi', 'sta' }) do check(math.abs(s[k] - s1[k]) < 0.01, race .. ' ' .. c[5] .. ', total ' .. k .. ': ' .. s[k] .. ' instead of ' .. s1[k]) end
          end
        end
        -- item sims of somebody else's buff in your numbers: the staff put on adds its stats only, not its 20 Intellect again
        local ch = { state = state, worn = { mainHand = 1 } }
        local twice = WL.prepullTwice(ch, WL.wornSwap(ch.worn, 16, STAFF))
        check(twice and twice.int == 20 and WL.prepullTwice(ch, ch.worn) == nil and WL.prepullTwice({ state = plain, worn = { mainHand = 1 } }, worn) == nil and WL.prepullTwice({ state = state, worn = worn }, worn) == nil, 'counted twice')
      end
    end
  end
  -- what is saved can be anything
  local build = WL.copy(WL.BUILD_BY_KEY.wrack_ds); build.oil = 'none'
  local sheet = sheetOf(build, 'human', config(gears[2], {}, gb))
  for _, p in ipairs({ 'yes', 1, 0, {}, false }) do
    local g = WL.gearFromSheet(sheet, { raceKey = 'human', talents = build.talents, sacrifice = 'imp', buffs = {}, prepull = p }, worn)
    check(math.abs(g.int - gears[2].int - 20) < 0.001, 'prepull = ' .. tostring(p))
  end
  for _, w in ipairs({ 5, 'x', {}, { mainHand = {} }, { mainHand = 'x' }, { mainHand = false, items = 7 }, { items = { [16] = STAFF } } }) do
    local ok, g = pcall(WL.gearFromSheet, sheet, { raceKey = 'human', talents = build.talents, sacrifice = 'imp', buffs = {}, prepull = true }, w)
    check(ok and math.abs(g.int - gears[2].int - 20) < 0.001, 'worn = ' .. tostring(w) .. ': ' .. tostring(ok and g.int or g))
    check(pcall(WL.prepullTwice, { state = { prepull = true }, worn = w }, w), 'prepullTwice with worn = ' .. tostring(w))
  end
  check(pcall(WL.prepullTwice, { state = 5 }, 5) and pcall(WL.prepullTwice, nil, nil), 'prepullTwice with rubbish')
  -- taken off: gone; an enchant and a trinket beside it stay
  local w2 = { mainHand = STAFF, trinket1 = 19337, mainEnchant = 8217, items = { [16] = STAFF } }
  check(#WL.prepullFx({ gearBuilder = WL.wornGearBuilder(w2) }) == 1 and #WL.prepullFx({ gearBuilder = WL.wornGearBuilder(WL.wornSwap(w2, 16, nil)) }) == 0, 'taken off')
  check(WL.wornGearBuilder(WL.wornSwap(worn, 16, nil)) == nil and WL.wornGearBuilder(WL.wornSwap(worn, 16, 18873)) == nil, 'another weapon')
end
-- sim v263: Headmaster's Charge (party member) (buffs.headmastersCharge, samePrepull 13937): +20 Intellect as a raid buff; with
-- the staff worn its own Use adds nothing. Read off the sheet: a party member's (staff not worn) is taken off like Arcane
-- Intellect (state.buffs, Raid setup decides); with the staff worn the Use is taken off (state.prepull): +20 once, never twice.
do
  local STAFF, K = 13937, 'headmastersCharge'
  local function check(ok, what) n = n + 1; if not ok then bad[#bad + 1] = "Headmaster's Charge (party member): " .. what end end
  local hb = WL.DEFAULT_CONFIG.buffs[K]
  check(hb and hb.int == 20 and tonumber(hb.samePrepull) == STAFF and hb.notMax == true and not hb.on, 'the data')
  check(WL.indexOf(WL.BUFF_ORDER, K) ~= nil, 'a Raid setup row')
  for _, pre in ipairs(WL.BUFF_PRESETS) do check(WL.indexOf(pre.buffs, K) == nil, 'not in the preset ' .. pre.key) end
  local full
  for _, pre in ipairs(WL.BUFF_PRESETS) do if pre.key == 'full' then full = pre end end
  check(full and #full.buffs >= 15, 'Full buffs still has the other raid buffs')
  local function config(gear, buffs, gb)
    local cfg = WL.copy(WL.DEFAULT_CONFIG)
    for k, x in pairs(cfg.buffs) do x.on = buffs[k] and true or false end
    for _, x in pairs(cfg.consumables) do x.on = false end
    cfg.gear = WL.copy(gear); cfg.gear.critIncludesAll = false; cfg.gearBuilder = gb
    return cfg
  end
  local worn = { mainHand = STAFF, items = { [16] = STAFF } }
  local other = { mainHand = 1, items = { [16] = 1 } }
  local gb = WL.wornGearBuilder(worn)
  local on = { [K] = true }
  check(next(WL.prepullReplaced(nil)) == nil and next(WL.prepullReplaced({})) == nil and next(WL.prepullReplaced(config(gears[2], {}, gb))) == nil, 'nothing replaced with it off')
  check(WL.prepullReplaced(config(gears[2], on, gb))[STAFF] ~= nil and #WL.prepullFx(config(gears[2], on, gb)) == 0 and #WL.prepullFx(config(gears[2], {}, gb)) == 1, "the staff's Use left out with it on")
  -- the stats: +20 once
  local build = WL.copy(WL.BUILD_BY_KEY.wrack_ds); build.oil = 'none'
  local G = gears[2]
  for bi = 1, #buffSets do
    local B = WL.copy(buffSets[bi])
    local Bon = WL.copy(B); Bon[K] = true
    local base = WL.computeStats(build, 'gnome', config(G, B, nil)).int
    local staff = WL.computeStats(build, 'gnome', config(G, B, gb)).int
    local both = WL.computeStats(build, 'gnome', config(G, Bon, gb)).int
    local party = WL.computeStats(build, 'gnome', config(G, Bon, nil)).int
    local kings = B.blessingOfKings and 1.1 or 1
    check(math.abs(staff - base - 20 * kings) < 1e-6 and math.abs(both - staff) < 1e-6 and math.abs(party - staff) < 1e-6, 'buffs ' .. bi .. ': +20 once: ' .. base .. ' ' .. staff .. ' ' .. both .. ' ' .. party)
  end
  -- the words: its own line says the staff's Use does not stack; no line for the Use
  local function lines(cfg)
    local t = {}
    for _, x in ipairs(WL.computeStats(build, 'gnome', cfg).breakdown) do if x.stat == 'int' and x.source:find("Headmaster's Charge", 1, true) then t[#t + 1] = x.source end end
    return t
  end
  local l1, l2, l3 = lines(config(G, on, gb)), lines(config(G, on, nil)), lines(config(G, {}, gb))
  check(#l1 == 1 and l1[1] == "Headmaster's Charge (party member) (your own Headmaster's Charge Use does not stack with it: adds nothing)", 'the line with the staff: ' .. table.concat(l1, ' | '))
  check(#l2 == 1 and l2[1] == "Headmaster's Charge (party member)", 'the line without the staff: ' .. table.concat(l2, ' | '))
  check(#l3 == 1 and l3[1] == "Headmaster's Charge (used before the pull)", 'the staff alone: ' .. table.concat(l3, ' | '))
  -- read off the sheet (the reader: a party member's aura without the staff -> state.buffs; with the staff -> state.prepull)
  local function sheetOf(cfg)
    local s = WL.computeStats(build, 'gnome', cfg)
    return { int = s.int, spi = s.spi, sta = s.sta, sp = s.sp, spShadow = s.sp + s.schoolSp.shadow, spFire = s.sp + s.schoolSp.fire,
      hit = s.hitPctUncapped - cfg.combat.baseHitPct - WL.talentValue(build, 'suppression', 'hitPct'), crit = s.critPct, haste = s.hastePct, mp5 = s.mp5 - s.mp5Tick, pierce = s.pierce, spellPen = s.spellPen }, s
  end
  local st = function(buffs, pp) return { raceKey = 'gnome', talents = build.talents, pet = build.pet, sacrifice = build.sacrifice, buffs = buffs, prepull = pp } end
  local sheetParty = sheetOf(config(G, on, nil))                -- a party member's aura on you, no staff: the sheet has +20
  local sheetStaff = sheetOf(config(G, {}, gb))                 -- the staff worn and used: the sheet has +20
  local sheetNone = sheetOf(config(G, {}, nil))
  local cases = {
    -- sheet, state, worn, the fight's buffs, its gear builder, Intellect over the plain gear in the fight, what
    { sheetParty, st(on), other, on, nil, 20, "a party member's, ticked" },
    { sheetParty, st(on), other, {}, nil, 0, "a party member's, not ticked (Raid setup decides)" },
    { sheetStaff, st({}, true), worn, on, gb, 20, 'the staff on you, the party buff ticked' },
    { sheetStaff, st({}, true), worn, {}, gb, 20, 'the staff on you, not ticked' },
    { sheetNone, st({}), worn, on, gb, 20, 'the staff not used, ticked' },
    { sheetNone, st({}), other, on, nil, 20, 'nothing on you, ticked' },
  }
  local plainInt = WL.computeStats(build, 'gnome', config(G, {}, nil)).int
  for _, c in ipairs(cases) do
    local g = WL.gearFromSheet(c[1], c[2], c[3])
    check(math.abs(g.int - G.int) < 0.001, c[7] .. ': gear Int ' .. g.int .. ' instead of ' .. G.int)
    local s = WL.computeStats(build, 'gnome', config(g, c[4], c[5]))
    check(math.abs(s.int - plainInt - c[6]) < 0.01, c[7] .. ': Int in the fight ' .. s.int .. ', +' .. (s.int - plainInt) .. ' instead of +' .. c[6])
  end
  -- an item sim of the staff with a party member's buff taken off (not in your numbers): nothing to leave out
  check(WL.prepullTwice({ state = st(on), worn = other }, worn) == nil, 'item sim: not left out twice')
end
-- a character without any talents can still be simulated with every template
for bi = 1, #WL.BUILDS do
  local cb, notes = WL.characterBuild({ talents = {}, pet = nil, sacrifice = 'imp', oil = 'none' }, WL.BUILDS[bi])
  local errs = WL.validateBuild(cb, true)
  n = n + 1
  if #errs > 0 or cb.sacrifice ~= nil then bad[#bad + 1] = 'no talents with ' .. WL.BUILDS[bi].key .. ': ' .. table.concat(errs, ' ') end
  local r = WL.simulate(cb, 'orc', WL.DEFAULT_CONFIG, { iterations = 2 })
  n = n + 1
  if not (r.dps > 50) then bad[#bad + 1] = 'no talents with ' .. WL.BUILDS[bi].key .. ': dps ' .. tostring(r.dps) end
end
-- what you wear -> the fight's set bonuses: four pieces of Rotmender's Raiment (4: a bonus), one taken off (none left)
do
  local worn = { trinket1 = 1, items = { [1] = 271207, [5] = 271214, [7] = 286978, [10] = 286979, [13] = 1 } }
  local gb = WL.wornGearBuilder(worn)
  local fx = gb and WL.equippedSetFx({ gearBuilder = gb }) or {}
  n = n + 1
  if #fx ~= 1 or fx[1].fx.proc.kind ~= 'lowMana' then bad[#bad + 1] = 'set bonus from the worn items: ' .. #fx end
  local names = WL.wornEffectNames(worn)
  n = n + 1
  if names[1] ~= "Rotmender's Raiment (set bonus)" then bad[#bad + 1] = 'set bonus name: ' .. tostring(names[1]) end
  local off = WL.wornSwap(worn, 7, nil)
  n = n + 1
  if WL.wornGearBuilder(off) ~= nil or worn.items[7] ~= 286978 then bad[#bad + 1] = 'a set piece taken off still counts (or changed what you wear)' end
  n = n + 1
  if WL.wornGearBuilder({ items = { [1] = 271207 } }) ~= nil then bad[#bad + 1] = 'one set piece gave a bonus' end
end
-- an on-use off hand (Book of the Dead, 13353): in the fight as a trinket use (slot offHand), named once; taken off: gone;
-- a character read before the off hand was kept on its own (only in items[17]) has it too; under a two-hander: not
do
  local worn = { mainHand = 1, offHand = 13353, items = { [16] = 1, [17] = 13353 } }
  local gb = WL.wornGearBuilder(worn)
  local t = gb and WL.equippedTrinkets({ gearBuilder = gb }) or {}
  n = n + 1
  if #t ~= 1 or t[1].slot ~= 'offHand' or t[1].id ~= 13353 then bad[#bad + 1] = 'Book of the Dead as a use: ' .. #t end
  local names = WL.wornEffectNames(worn)
  n = n + 1
  if #names ~= 1 or names[1] ~= 'Book of the Dead' then bad[#bad + 1] = 'Book of the Dead named: ' .. table.concat(names, ', ') end
  n = n + 1
  if WL.wornGearBuilder(WL.wornSwap(worn, 17, nil)) ~= nil then bad[#bad + 1] = 'Book of the Dead taken off still counts' end
  local old = WL.wornGearBuilder({ mainHand = 1, items = { [16] = 1, [17] = 13353 } })
  n = n + 1
  if not (old and old.slots.offHand and old.slots.offHand.id == 13353) then bad[#bad + 1] = 'an old saved character loses its off hand' end
  n = n + 1
  if #WL.equippedTrinkets({ gearBuilder = { on = true, slots = { mainHand = { custom = { id = 2, slot = 'twoHand' } }, offHand = { id = 13353 } } } }) ~= 0 then bad[#bad + 1] = 'Book of the Dead under a two-hander' end
end
-- sim v296: several boss types and zones at once (the cases of the sim's test-round394.js)
do
  local function f(b, z) return { fight = { bossType = b, zone = z } } end
  local function is(got, want, what) n = n + 1; if got ~= want then bad[#bad + 1] = 'v296 ' .. what .. ': ' .. tostring(got) .. ', not ' .. tostring(want) end end
  local two, z = f('undead,satyr'), f(nil, 'haunted,wasteland')
  for k, want in pairs({ undead = true, satyr = true, demon = true, dragonkin = false, [''] = false }) do is(WL.bossIs(two, k), want, 'bossIs ' .. k) end
  is(WL.bossIs(f('demon'), 'satyr'), false, 'a Demon is no Satyr'); is(WL.bossIs(f(''), 'demon'), false, 'not set'); is(WL.bossIs({}, 'demon'), false, 'no fight')
  is(WL.fxMult(two, { vs = { undead = 2, demon = 3 } }), 3, 'raised once, by the larger'); is(WL.fxMult(two, { vs = { dragonkin = 2 }, onlyVs = true }), 0, 'only against another kind')
  is(WL.fxMult(z, { zones = { haunted = 2, wasteland = 2 } }), 2, 'doubled in both areas'); is(WL.fxMult(f(nil, 'forest,snowy'), { zones = { snowy = 0.5 } }), 0.5, 'halved in one')
  is(WL.fxMult(f(nil, 'forest,snowy'), { zones = { snowy = 0.5, forest = 2 } }), 1, 'doubled in one, halved in the other')
  is(WL.fxHolds(z, { zones = { wasteland = 1 } }), true, 'holds in one of them'); is(WL.fxHolds(z, { zones = { snowy = 1 } }), false, 'holds in none')
  is(WL.fxHolds(two, { vs = { demon = 1 } }), true, 'holds against one of them'); is(WL.fxHolds(two, { vs = { beast = 1 } }), false, 'holds against none')
  local v = WL.kindToggle(WL.BOSS_TYPES, WL.kindToggle(WL.BOSS_TYPES, '', 'undead'), 'demon')
  is(v, 'demon,undead', 'ticked, in the order of the list'); is(WL.kindToggle(WL.BOSS_TYPES, v, 'demon'), 'undead', 'unticked'); is(WL.kindToggle(WL.BOSS_TYPES, v, ''), '', 'Not set')
  is(table.concat(WL.kindNames(WL.ZONE_TYPES, 'snowy,forest'), ' + '), 'Forest / Grassland + Snowy', 'names')
end
-- sim v294: on-use gear in other slots (Gigaflux Reactivator, Robes of Insight, Energy Cloak, Eluvi'tor): each in its slot, with an inventory slot
-- for its cooldown, named once
do
  local gear = { head = { 1, 9492 }, chest = { 5, 940 }, back = { 15, 9397 }, mainHand = { 16, 284042 } }
  for slot, g in pairs(gear) do
    local worn = { mainHand = g[1] == 16 and g[2] or 1, items = { [16] = 1, [g[1]] = g[2] } }
    local gb = WL.wornGearBuilder(worn)
    local t, names = gb and WL.equippedTrinkets({ gearBuilder = gb }) or {}, WL.wornEffectNames(worn)
    n = n + 3
    if #t ~= 1 or t[1].slot ~= slot or t[1].id ~= g[2] then bad[#bad + 1] = 'on-use gear on ' .. slot .. ': ' .. #t end
    if WL.useSlotInv(slot) ~= g[1] then bad[#bad + 1] = 'inventory slot of ' .. slot .. ': ' .. tostring(WL.useSlotInv(slot)) end
    if #names ~= 1 or names[1] ~= WL.ITEM_FX[g[2]].name then bad[#bad + 1] = slot .. ' named: ' .. table.concat(names, ', ') end
  end
  for yards, want in pairs({ [0] = 'played', [10] = 'played', [20] = 'stats only' }) do   -- Cloak of Fire reaches 10 yd
    local t = WL.fxCountedText(WL.ITEM_FX[14134], { fight = { distance = yards } })
    n = n + 1; if not t:find(want, 1, true) then bad[#bad + 1] = 'Cloak of Fire at ' .. yards .. ' yd: ' .. t end
  end
  for id, fx in pairs(WL.ITEM_FX) do                           -- every on-use item the sim lists has a slot the addon can look at
    n = n + 1; if fx.use and not WL.useSlotInv(fx.slot) then bad[#bad + 1] = 'no inventory slot for the use of ' .. fx.name .. ' (' .. tostring(fx.slot) .. ')' end
  end
end
-- consumables on you: those of state.consumables are taken off and come back as the sim's own (Elixir of the Owl, of Sages, of the Mongoose
-- with their one crit bonus, Arcane Intellect over the Owl's Intellect); any other stays in the numbers
do
  local function sheetOf(build, race, cfg)
    local s = WL.computeStats(build, race, cfg)
    return { int = s.int, spi = s.spi, sta = s.sta, sp = s.sp, spShadow = s.sp + s.schoolSp.shadow, spFire = s.sp + s.schoolSp.fire,
      hit = s.hitPctUncapped - cfg.combat.baseHitPct - WL.talentValue(build, 'suppression', 'hitPct'), crit = s.critPct, haste = s.hastePct, mp5 = s.mp5 - s.mp5Tick, pierce = s.pierce, spellPen = s.spellPen }
  end
  local function config(gear, buffs, cons)
    local cfg = WL.copy(WL.DEFAULT_CONFIG)
    for k, x in pairs(cfg.buffs) do x.on = buffs[k] and true or false end
    for k, x in pairs(cfg.consumables) do x.on = cons[k] and true or false end
    cfg.gear = WL.copy(gear); cfg.gear.critIncludesAll = false
    return cfg
  end
  local sets = { { 'elixirOwl' }, { 'elixirSages' }, { 'elixirOwl', 'elixirSages' }, { 'cerebralCortex' }, { 'elixirOwl', 'elixirSages', 'cerebralCortex' },
    { 'elixirMongoose' }, { 'elixirMongoose', 'elixirOwl' }, { 'elixirSages', 'elixirMongoose' }, { 'elixirOwl', 'elixirSages', 'elixirMongoose', 'cerebralCortex' } }
  for _, bk in ipairs({ 'wrack_ds', 'destro_incin_succ' }) do
    local build = WL.copy(WL.BUILD_BY_KEY[bk]); build.oil = 'none'
    for _, race in ipairs({ 'human', 'gnome' }) do
      for bi, buffs in ipairs({ {}, { arcaneIntellect = true }, { divineSpirit = true, blessingOfKings = true }, buffSets[2] }) do
        for si, list in ipairs(sets) do
          local cons = {}
          for _, k in ipairs(list) do cons[k] = true end
          local state = { raceKey = race, talents = build.talents, pet = build.pet, sacrifice = build.sacrifice, buffs = buffs, consumables = cons }
          local g = WL.gearFromSheet(sheetOf(build, race, config(gears[2], buffs, cons)), state)
          for _, f in ipairs(fields) do
            n = n + 1
            if math.abs(g[f] - gears[2][f]) > 0.001 then bad[#bad + 1] = 'consumables ' .. table.concat(list, '+') .. ' ' .. bk .. ' ' .. race .. ' buffs ' .. bi .. ' ' .. f .. ': ' .. tostring(g[f]) .. ' instead of ' .. tostring(gears[2][f]) end
          end
        end
      end
    end
  end
  -- World buffs on you (Xn, 2026-12-22): the sheet with them on, made from known gear, gives that gear back. One by one, several
  -- at once, and Songflower with Blessing of Kings (its 15 to all stats are raised by it too; the crit of the Intellect goes once).
  local cpi = WL.DEFAULT_CONFIG.combat.critPerInt
  local worlds = { { 'rallyingCry', sp = 80, crit = 10 }, { 'rallyingCryCrit', crit = 10 }, { 'fengus', sp = 115 }, { 'songflower', crit = 5, all = 15 }, { 'slipkik', crit = 3 }, { 'moldar', sta = 1.15 },
    { 'zandalar', int = 1.15, spi = 1.15, sta = 1.15 }, { 'saygeInt', int = 1.1 }, { 'saygeSpi', spi = 1.1 }, { 'saygeSta', sta = 1.1 }, { 'saygeDamage' }, {}, { 'gone', 7, true },
    { 'rallyingCry', 'songflower', 'fengus', sp = 195, crit = 15, all = 15 },
    { 'rallyingCry', 'fengus', 'songflower', 'slipkik', 'moldar', 'zandalar', 'saygeInt', sp = 195, crit = 18, all = 15, int = 1.15 * 1.1, spi = 1.15, sta = 1.15 * 1.15 } }
  for _, bk in ipairs({ 'wrack_ds', 'destro_incin_succ' }) do
    local build = WL.copy(WL.BUILD_BY_KEY[bk]); build.oil = 'none'
    for _, race in ipairs({ 'human', 'gnome' }) do
      for bi, buffs in ipairs({ {}, { blessingOfKings = true }, buffSets[2] }) do
        for _, w in ipairs(worlds) do
          local with = WL.copy(gears[2]); for _, f in ipairs({ 'int', 'spi', 'sta' }) do with[f] = with[f] + (w.all or 0) end
          local bare, sheet = sheetOf(build, race, config(gears[2], buffs, {})), sheetOf(build, race, config(with, buffs, {}))
          for _, f in ipairs({ 'int', 'spi', 'sta' }) do sheet[f] = sheet[f] * (w[f] or 1) end
          for _, f in ipairs({ 'sp', 'spShadow', 'spFire' }) do sheet[f] = sheet[f] + (w.sp or 0) end
          sheet.crit = bare.crit + (w.crit or 0) + (sheet.int - bare.int) * cpi
          local g = WL.gearFromSheet(sheet, { raceKey = race, talents = build.talents, pet = build.pet, sacrifice = build.sacrifice, buffs = buffs, world = { unpack(w) } })
          for _, f in ipairs(fields) do
            n = n + 1
            if math.abs(g[f] - gears[2][f]) > 0.001 then bad[#bad + 1] = 'world buffs ' .. tostring(w[1]) .. ' (' .. #w .. ') ' .. bk .. ' ' .. race .. ' buffs ' .. bi .. ' ' .. f .. ': ' .. tostring(g[f]) .. ' instead of ' .. tostring(gears[2][f]) end
          end
        end
      end
    end
  end
  for _, junk in ipairs({ 'x', 5, true }) do n = n + 1; if WL.worldBuffStats(junk) ~= nil then bad[#bad + 1] = 'a broken saved list of world buffs: ' .. tostring(junk) end end
  -- a zone trinket's bonus on the sheet while reading: its Spell Pierce and mana per 5 s come off as its spell power does
  do
    local b = WL.BUILD_BY_KEY.wrack_ds
    local s = sheetOf(b, 'gnome', config(gears[2], {}, {}))
    local g = WL.gearFromSheet(s, { raceKey = 'gnome', talents = b.talents, pet = b.pet, sacrifice = b.sacrifice, buffs = {}, situSp = 15, situPierce = 7, situMp5 = 10 })
    n = n + 1; if math.abs(g.sp - gears[2].sp + 15) > 0.001 or math.abs(g.pierce - gears[2].pierce + 7) > 0.001 or math.abs(g.mp5 - gears[2].mp5 + 10) > 0.001 then bad[#bad + 1] = 'zone bonuses taken off: ' .. g.sp .. ' ' .. g.pierce .. ' ' .. g.mp5 end
  end
  -- the pieces of a set counted from other items than the effects (an item sim: the new item with your sets as they were)
  do
    local was, new = { items = { [13] = 17064 } }, { trinket1 = 17064, trinket2 = 278476, items = { [13] = 17064, [14] = 278476 } }
    local full, alone = WL.wornGearBuilder(new), WL.wornGearBuilder(new, was)
    local c = function(gb) return { gearBuilder = gb } end
    n = n + 1; if #WL.setEquipFx(c(full)) == #WL.setEquipFx(c(alone)) then bad[#bad + 1] = 'Scale of the Gods: the set as it was still has its bonus' end
    n = n + 1; if #WL.equippedTrinkets(c(full)) ~= #WL.equippedTrinkets(c(alone)) then bad[#bad + 1] = 'Scale of the Gods: the new trinket is not in' end
    n = n + 1; if WL.fxKey(c(full)) == WL.fxKey(c(alone)) then bad[#bad + 1] = 'Scale of the Gods: the same cache key' end
  end
  local build = WL.copy(WL.BUILD_BY_KEY.wrack_ds); build.oil = 'none'
  local function stats(buffs, cons) return WL.computeStats(build, 'human', config(gears[2], buffs, cons)) end
  local function same(got, want, what) n = n + 1; if math.abs(got - want) > 0.001 then bad[#bad + 1] = what .. ': ' .. got .. ' instead of ' .. want end end
  local none, owl, both = stats({}, {}), stats({}, { elixirOwl = true }), stats({}, { elixirOwl = true, elixirSages = true })
  same(both.critPct - owl.critPct, 0, 'the crit of Owl and Sages adds up'); same(owl.int - none.int, 25, "the Owl's Intellect")
  same(stats({ arcaneIntellect = true }, { elixirOwl = true }).int, stats({ arcaneIntellect = true }, {}).int, "the Owl's Intellect under Arcane Intellect")
  -- read with the Owl alone, then simmed with Sages or Arcane Intellect too: as if both had been on you while reading
  local g = WL.gearFromSheet(sheetOf(build, 'human', config(gears[2], {}, { elixirOwl = true })), { raceKey = 'human', talents = build.talents, pet = build.pet, sacrifice = build.sacrifice, buffs = {}, consumables = { elixirOwl = true } })
  local function read(buffs, cons) return WL.computeStats(build, 'human', config(g, buffs, cons)) end
  same(read({}, { elixirOwl = true, elixirSages = true }).critPct, both.critPct, 'Sages ticked, the Owl on you')
  same(read({ arcaneIntellect = true }, { elixirOwl = true }).int, stats({ arcaneIntellect = true }, {}).int, 'Arcane Intellect ticked, the Owl on you')
  -- sim v260: Owl, Sages and Elixir of the Mongoose are one slot ('critElixir'), one crit bonus ('elixirCrit'); the Mongoose's
  -- Agility is nothing for a Warlock (not in the data, not in the spell crit read off the sheet)
  local mongoose = stats({}, { elixirMongoose = true })
  same(mongoose.critPct - none.critPct, 2, 'the crit of the Mongoose'); same(mongoose.int, none.int, 'the Mongoose: no Intellect'); same(mongoose.spi, none.spi, 'the Mongoose: no Spirit')
  same(stats({}, { elixirMongoose = true, elixirOwl = true }).critPct, owl.critPct, 'the crit of the Mongoose and the Owl adds up')
  for _, k in ipairs({ 'elixirOwl', 'elixirSages', 'elixirMongoose' }) do
    local c = WL.DEFAULT_CONFIG.consumables[k]
    n = n + 1; if not c or c.group ~= 'critElixir' or c.critGroup ~= 'elixirCrit' or c.critPct ~= 2 then bad[#bad + 1] = k .. ': not in the crit elixir slot with its 2% crit' end
  end
  n = n + 1; if WL.DEFAULT_CONFIG.consumables.elixirMongoose.agi or WL.DEFAULT_CONFIG.consumables.elixirMongoose.elixirStats then bad[#bad + 1] = 'the Mongoose has stats the sim does not give it' end
  local all3 = config(gears[2], {}, { elixirOwl = true, elixirSages = true, elixirMongoose = true })
  n = n + 1; local act = 0; for _, c in ipairs(WL.activeConsumables(all3)) do if c.group == 'critElixir' then act = act + 1; if c.key ~= 'elixirOwl' then bad[#bad + 1] = 'old settings with several crit elixirs: ' .. c.key .. ' counts, not the first (the Owl)' end end end
  if act ~= 1 then bad[#bad + 1] = 'old settings with several crit elixirs: ' .. act .. ' of them count' end
  -- read with the Mongoose on you, simmed with the Owl ticked instead (or the Mongoose): its crit is not counted twice
  local gm = WL.gearFromSheet(sheetOf(build, 'human', config(gears[2], {}, { elixirMongoose = true })), { raceKey = 'human', talents = build.talents, pet = build.pet, sacrifice = build.sacrifice, buffs = {}, consumables = { elixirMongoose = true } })
  same(gm.critPct, gears[2].critPct, 'the Mongoose on you: its crit taken off the sheet')
  same(WL.computeStats(build, 'human', config(gm, {}, { elixirOwl = true })).critPct, owl.critPct, 'the Owl ticked, the Mongoose on you')
  same(WL.computeStats(build, 'human', config(gm, {}, { elixirMongoose = true })).critPct, mongoose.critPct, 'the Mongoose ticked and on you')
  -- a flask is no elixir of this kind: it stays in the numbers; what is not a table there is nothing
  local flask = sheetOf(build, 'human', config(gears[2], {}, { flaskSupremePower = true }))
  for _, c in ipairs({ {}, { flaskSupremePower = 'yes' }, 'rubbish', 5 }) do
    same(WL.gearFromSheet(flask, { raceKey = 'human', talents = build.talents, pet = build.pet, sacrifice = build.sacrifice, buffs = {}, consumables = c }).sp, gears[2].sp + 150, 'the flask stays in the numbers')
  end
  -- sim v238: Cerebral Cortex Compound adds up with everything: with Arcane Intellect up it still gives its +25 Intellect,
  -- and on you while read it stays in your numbers (Reader.lua takes off only the elixirs with a stacking rule)
  local C = WL.DEFAULT_CONFIG.consumables
  local AI = { arcaneIntellect = true }
  local gain = stats({}, { cerebralCortex = true }).int - stats({}, {}).int
  same(gain, 25, 'the Cortex alone')
  same(stats(AI, { cerebralCortex = true }).int - stats(AI, {}).int, gain, 'the Cortex under Arcane Intellect')
  same(stats({}, { cerebralCortex = true, elixirOwl = true }).int - stats({}, { elixirOwl = true }).int, gain, 'the Cortex with the Owl')
  n = n + 1; if C.cerebralCortex.elixirStats or C.cerebralCortex.critGroup or C.cerebralCortex.group ~= 'blastedLands' then bad[#bad + 1] = 'the Cortex is no elixir with a stacking rule any more' end
  for _, k in ipairs({ 'gizzardGum', 'lungJuiceCocktail', 'rumseyRumBlackLabel', 'rumseyRumDark', 'rumseyRum', 'rumseyRumLight' }) do
    n = n + 1; if not C[k] or C[k].elixirStats or C[k].critGroup then bad[#bad + 1] = k .. ': not in the data or with a stacking rule' end
  end
end
-- sim v268: the world buff on you while read (state.consumables.worldBuff, Reader.lua): the sheet's haste is your haste times
-- its 15% speed, its 10 mana per 5 s are in the sheet's; both come off, the sim adds them back (its speed a factor of its own)
do
  local function same(got, want, what) n = n + 1; if math.abs(got - want) > 0.001 then bad[#bad + 1] = 'world buff: ' .. what .. ': ' .. tostring(got) .. ' instead of ' .. tostring(want) end end
  for _, bk in ipairs({ 'wrack_ds', 'demo_pact_succ_sb' }) do
    local build = WL.copy(WL.BUILD_BY_KEY[bk]); build.oil = 'none'
    for _, race in ipairs({ 'human', 'troll' }) do
      local cfg = WL.copy(WL.DEFAULT_CONFIG); cfg.gear = WL.copy(gears[2]); cfg.gear.critIncludesAll = false
      for _, x in pairs(cfg.buffs) do x.on = false end
      for _, x in pairs(cfg.consumables) do x.on = false end
      cfg.consumables.worldBuff.on = true
      local s = WL.computeStats(build, race, cfg)
      same(s.speedMult, 1.15, bk .. ' ' .. race .. ' its speed')
      local sheet = { int = s.int, spi = s.spi, sta = s.sta, sp = s.sp, spShadow = s.sp + s.schoolSp.shadow, spFire = s.sp + s.schoolSp.fire,
        hit = s.hitPctUncapped - cfg.combat.baseHitPct - WL.talentValue(build, 'suppression', 'hitPct'), crit = s.critPct,
        haste = ((1 + s.hastePct / 100) * s.speedMult - 1) * 100, mp5 = s.mp5, pierce = s.pierce, spellPen = s.spellPen }
      local g = WL.gearFromSheet(sheet, { raceKey = race, talents = build.talents, pet = build.pet, sacrifice = build.sacrifice, buffs = {}, consumables = { worldBuff = true } })
      for _, f in ipairs(fields) do same(g[f], gears[2][f], bk .. ' ' .. race .. ' ' .. f) end
      local g2 = WL.gearFromSheet(sheet, { raceKey = race, talents = build.talents, pet = build.pet, sacrifice = build.sacrifice, buffs = {} })
      same(g2.hastePct, sheet.haste, bk .. ' ' .. race .. ' not taken off: the haste as read')
    end
  end
end
-- sim v238: spell ranks. The build of a character takes the ranks of the build its list comes from (cleaned); a character
-- at level 60 casts no rank above the highest one it knows (WL.characterRanks), Shadow Bolt on Shadow Trance too; below 60
-- nothing changes; rubbish is ignored; the notes name only spells the build casts
do
  local function check(ok, what) n = n + 1; if not ok then bad[#bad + 1] = 'spell ranks: ' .. what end end
  local cfg = WL.copy(WL.DEFAULT_CONFIG)
  local sb
  for i = 1, #WL.BUILDS do
    local l = WL.rankableSpells(WL.BUILDS[i])
    if not sb and WL.indexOf(l, 'shadowBolt') and not WL.indexOf(l, 'hellfire') then sb = WL.BUILDS[i] end
  end
  check(sb ~= nil, 'a ready build that casts Shadow Bolt')
  local hi = WL.highestRank('shadowBolt', cfg).rank
  check(hi > 2 and WL.ranksOf('shadowBolt') ~= nil, 'Shadow Bolt has ranks: ' .. tostring(hi))
  local function cb(tplRanks) local t = WL.copy(sb); t.ranks = tplRanks; return (WL.characterBuild({ talents = sb.talents, pet = sb.pet, sacrifice = sb.sacrifice, oil = sb.oil }, t)) end
  check(cb(nil).ranks == nil, 'no ranks: none')
  local b = cb({ shadowBolt = 3, foo = 2, immolate = 1.5 })
  check(b.ranks and b.ranks.shadowBolt == 3 and b.ranks.foo == nil and b.ranks.immolate == nil, 'the template ranks, cleaned')
  -- level 60, one rank below the highest known: cast at it, under Shadow Trance too, and said once
  b = cb(nil)
  local notes = WL.characterRanks(b, { shadowBolt = hi - 1, hellfire = 1 }, cfg, 60)
  check(b.ranks and b.ranks.shadowBolt == hi - 1 and b.ranks.nightfall == hi - 1, 'capped at the known rank: ' .. WL.jsonEncode(b.ranks or {}))
  check(b.ranks and b.ranks.hellfire == 1, 'a spell the build does not cast is capped too')
  check(#notes == 1 and notes[1]:find('Shadow Bolt Rank ' .. (hi - 1) .. ' (not Rank ' .. hi .. ')', 1, true) ~= nil and not notes[1]:find('Hellfire', 1, true), 'the note: ' .. tostring(notes[1]))
  check(#WL.validateBuild(b, true) == 0, 'legal with the ranks: ' .. table.concat(WL.validateBuild(b, true), ' '))
  check(WL.spellsFor(cfg, b).shadowBolt.rank == hi - 1, 'the fight casts that rank')
  -- the highest known, level below 60, nothing read, rubbish: nothing changes
  for _, c in ipairs({ { { shadowBolt = hi }, 60 }, { { shadowBolt = 1 }, 30 }, { nil, 60 }, { 'x', 60 }, { { shadowBolt = 'y' }, 60 }, { { shadowBolt = 77 }, 60 } }) do
    local x = cb(nil)
    local ok, nt = pcall(WL.characterRanks, x, c[1], cfg, c[2])
    check(ok and x.ranks == nil and #nt == 0, 'no change with ' .. tostring(c[1]) .. ' at level ' .. tostring(c[2]) .. ': ' .. tostring(ok and WL.jsonEncode(x.ranks or {}) or nt))
  end
  -- a rank of the build's own: kept when known, else the highest known
  local low = cb({ shadowBolt = 2, nightfall = hi }); WL.characterRanks(low, { shadowBolt = 4 }, cfg, 60)
  check(low.ranks.shadowBolt == 2 and low.ranks.nightfall == 4, 'own ranks: ' .. WL.jsonEncode(low.ranks))
  -- with the AQ20 book ranks on, "Highest" is the book rank: known the trainer's highest only, that one is cast
  local bc = WL.copy(cfg); bc.options.bookRanks = true
  local bk = WL.highestRank('shadowBolt', bc).rank
  check(bk > hi, 'a book rank of Shadow Bolt: ' .. bk)
  local x = cb(nil); local nt = WL.characterRanks(x, { shadowBolt = hi }, bc, 60)
  check(x.ranks and x.ranks.shadowBolt == hi and nt[1] and nt[1]:find('(not Rank ' .. bk .. ')', 1, true) ~= nil, 'book ranks: ' .. WL.jsonEncode(x.ranks or {}))
  -- Rank 1 Shadow Bolt deals less
  local r1 = cb(nil); WL.characterRanks(r1, { shadowBolt = 1 }, cfg, 60)
  local d0 = WL.simulate(cb(nil), 'orc', cfg, { iterations = 20 }).dps
  local d1 = WL.simulate(r1, 'orc', cfg, { iterations = 20 }).dps
  check(d1 < d0 - 1, 'Rank 1 Shadow Bolt: ' .. d1 .. ' against ' .. d0)
  -- sim v289: Shadow Demo casts Rank 2 and the highest rank; the highest is the highest you know, Rank 2 stays
  local sd; for i = 1, #WL.BUILDS do if WL.BUILDS[i].key == 'demo_pact_succ_sb' then sd = WL.BUILDS[i] end end
  local function sdb() return (WL.characterBuild({ talents = sd.talents, pet = sd.pet, sacrifice = sd.sacrifice, oil = sd.oil }, WL.copy(sd))) end
  local two = sdb(); check(two.ranks and two.ranks.shadowBolt == 2 and WL.castsBoltMax(two) and not WL.castsBoltMax(WL.BUILD_BY_KEY.wrack_ds), 'two ranks: ' .. WL.jsonEncode(two.ranks or {}))
  local tn = WL.characterRanks(two, { shadowBolt = hi }, cfg, 60); check(#tn == 0 and two.ranks.shadowBoltMax == nil and WL.spellsFor(cfg, two).shadowBoltMax.rank == hi, 'the highest known: nothing to say')
  tn = WL.characterRanks(two, { shadowBolt = hi - 1 }, cfg, 60)
  local ts = WL.spellsFor(cfg, two); check(ts.shadowBolt.rank == 2 and ts.shadowBoltMax.rank == hi - 1 and #tn == 1 and tn[1]:find('Rank ' .. (hi - 1) .. ' (not Rank ' .. hi .. ')', 1, true) ~= nil, 'one below: ' .. ts.shadowBolt.rank .. ', ' .. ts.shadowBoltMax.rank .. ' ' .. tostring(tn[1]))
  check(#WL.validateBuild(two, true) == 0 and WL.jsonEncode((WL.decodeBuild(WL.encodeBuild(two)) or {}).ranks or {}) == '{"nightfall":' .. (hi - 1) .. ',"shadowBolt":2}', 'legal, and no build code carries it: ' .. table.concat(WL.validateBuild(two, true), ' ') .. WL.jsonEncode((WL.decodeBuild(WL.encodeBuild(two)) or {}).ranks or {}))
  local tb = sdb(); WL.characterRanks(tb, { shadowBolt = 1 }, cfg, 60); ts = WL.spellsFor(cfg, tb); check(ts.shadowBolt.rank == 1 and ts.shadowBoltMax.rank == 1, 'only Rank 1 known')
  check(ts.shadowBoltMax.name == 'Shadow Bolt' and WL.buildKey(tb) ~= WL.buildKey(sdb()) and WL.buildKey(sdb()) == WL.encodeBuild(sdb()), 'its name with a lower rank, and the key of kept results')
  -- in words
  check(WL.ranksText({ shadowBolt = 8, nightfall = 4, foo = 1 }) == 'Shadow Bolt Rank 8, Shadow Bolt on Shadow Trance Rank 4', WL.ranksText({ shadowBolt = 8, nightfall = 4 }))
  check(WL.ranksText(nil) == '' and WL.ranksText({ foo = 2 }) == '' and WL.ranksText('x') == '', 'no ranks in words')
end
-- sim v238: Lord Sakrasis' Scepter (an off hand with a proc) and Scented Runewood Brooch (a trinket, only against Furbolg)
-- are effects of the fight: named among what you wear, and in the item panel's words; health per 5 sec. of worn items counts
do
  local function check(ok, what) n = n + 1; if not ok then bad[#bad + 1] = 'v238 items: ' .. what end end
  local worn = { mainHand = 1, offHand = 5028, trinket1 = 269741, items = { [16] = 1, [17] = 5028, [13] = 269741 } }
  local names = table.concat(WL.wornEffectNames(worn), ', ')
  check(names:find("Lord Sakrasis' Scepter", 1, true) and names:find('Scented Runewood Brooch', 1, true), 'named: ' .. names)
  check(WL.wornGearBuilder({ offHand = 5028, items = { [17] = 5028 } }) ~= nil, 'the Scepter alone has an effect')
  check(#WL.equippedItemFx({ gearBuilder = WL.wornGearBuilder({ offHand = 5028 }) }) == 1, 'the Scepter in the fight')
  local c = WL.copy(WL.DEFAULT_CONFIG)
  check(WL.fxCountedText(WL.ITEM_FX[5028], c) == 'what it does is played in the fight', 'the Scepter in words: ' .. tostring(WL.fxCountedText(WL.ITEM_FX[5028], c)))
  local t = WL.fxCountedText(WL.TRINKET_FX[269741], c)
  check(t and t:find('only against Furbolg', 1, true) and t:find('adds nothing', 1, true), 'the Brooch, boss type not set: ' .. tostring(t))
  c.fight.bossType = 'furbolg'; t = WL.fxCountedText(WL.TRINKET_FX[269741], c)
  check(t and t:find('only against Furbolg', 1, true) and not t:find('adds nothing', 1, true), 'the Brooch against a Furbolg: ' .. tostring(t))
  check(WL.fxCountedText(nil, c) == nil and WL.fxCountedText({ name = 'x' }, c) == nil, 'nothing to say')
  local hp5id, hp5 = next(WL.ITEM_HP5)
  local gb = WL.wornGearBuilder({ items = { [1] = hp5id } })
  check(gb ~= nil and WL.gearHp5({ gearBuilder = gb }) == hp5, 'an item with health per 5 sec. counts: ' .. tostring(hp5id))
  check(WL.fxKey({ gearBuilder = gb }) ~= WL.fxKey({ gearBuilder = WL.wornGearBuilder(worn) }) and WL.fxKey({ gearBuilder = gb }):find('hp5:' .. hp5, 1, true), 'its health per 5 sec. in the cache key')
end
-- sim v251: spell power against one kind of enemy from worn gear other than trinkets (by its id, in its own slot: neck,
-- feet, main hand), from set bonuses (Demonheart Raiment 4, Scale of the Gods 2), Life Tap's mana (Demonheart Raiment 5);
-- named among what you wear, only with that Boss type, in the item panel's words
do
  local function check(ok, what) n = n + 1; if not ok then bad[#bad + 1] = 'v251 items: ' .. what end end
  local function spVs(worn, boss)
    local c = WL.copy(WL.DEFAULT_CONFIG); c.gearBuilder = WL.wornGearBuilder(worn); c.fight.bossType = boss
    local s = 0; for _, x in ipairs(WL.trinketEquipFx(c)) do s = s + x.sp end
    return s
  end
  local und = { mainHand = 278221, items = { [2] = 278504, [8] = 278254, [16] = 278221 } }
  local gb = WL.wornGearBuilder(und)
  check(gb and gb.slots.neck and gb.slots.neck.id == 278504 and gb.slots.feet and gb.slots.feet.id == 278254, 'neck and feet under their own names')
  check(spVs(und, 'undead') == 30 + 19 + 26 and spVs(und, '') == 0 and spVs(und, 'demon') == 0, 'Undead gear: ' .. spVs(und, 'undead') .. ' / ' .. spVs(und, ''))
  check(WL.wornGearBuilder({ items = { [2] = 278504 } }) ~= nil, "Gharalis' Nightmare alone has an effect")
  local names = table.concat(WL.wornEffectNames(und), ', ')
  check(names:find("Gharalis' Nightmare", 1, true) and names:find('Footwraps of the Fallen Watch', 1, true) and names:find('Eventide Blade', 1, true), 'named: ' .. names)
  local c = WL.copy(WL.DEFAULT_CONFIG)
  local t = WL.fxCountedText(WL.ITEM_FX[278504], c)
  check(t and t:find('only against Undead', 1, true) and t:find('adds nothing', 1, true), "Gharalis' Nightmare in words: " .. tostring(t))
  c.fight.bossType = 'undead'; t = WL.fxCountedText(WL.ITEM_FX[278504], c)
  check(t and not t:find('adds nothing', 1, true), "Gharalis' Nightmare against Undead: " .. tostring(t))
  local dh = { items = { [1] = 280887, [3] = 280882, [5] = 280883, [10] = 280888 } }
  check(spVs(dh, 'demon') == 21 and spVs(dh, 'satyr') == 21 and spVs(dh, 'undead') == 0, 'Demonheart Raiment 4: ' .. spVs(dh, 'demon'))
  check(WL.gearTapPct({ gearBuilder = WL.wornGearBuilder(dh) }) == 0, 'Demonheart Raiment 4: no Life Tap bonus')
  local dh5 = WL.copy(dh); dh5.items[7] = 280886
  check(WL.gearTapPct({ gearBuilder = WL.wornGearBuilder(dh5) }) == 20, 'Demonheart Raiment 5: Life Tap +20%')
  names = WL.wornEffectNames(dh5)
  check(#names == 1 and names[1] == 'Demonheart Raiment (set bonus)', 'Demonheart named once: ' .. table.concat(names, ', '))
  check(WL.wornGearBuilder({ items = { [1] = 280887, [3] = 280882, [5] = 280883 } }) == nil, 'Demonheart Raiment 3: nothing in the fight')
  -- sim v254 (seen in the game by Xn): the crafted Demonheart pieces (Leggings, Gloves, Spaulders, Boots) count toward the set
  local dhc = { items = { [1] = 280887, [3] = 273942, [5] = 280883, [10] = 273941 } }
  check(spVs(dhc, 'demon') == 21, 'Demonheart Raiment 4 with 2 crafted pieces: ' .. spVs(dhc, 'demon'))
  local dhc5 = { items = { [1] = 280887, [3] = 273942, [5] = 280883, [7] = 273940, [8] = 273943 } }
  check(WL.gearTapPct({ gearBuilder = WL.wornGearBuilder(dhc5) }) == 20, 'Demonheart Raiment 5 with 3 crafted pieces: Life Tap +20%')
  check(WL.fxKey({ gearBuilder = WL.wornGearBuilder(dh) }) ~= WL.fxKey({ gearBuilder = WL.wornGearBuilder(dh5) }), 'the 5th piece in the cache key')
  local sg = { trinket1 = 278476, trinket2 = 17064, items = { [13] = 278476, [14] = 17064 } }
  -- sim v272: each piece +33 vs Dragonkin itself, both + the set's 53
  check(spVs(sg, 'dragonkin') == 119 and spVs({ trinket2 = 17064, items = { [14] = 17064 } }, 'dragonkin') == 33, 'Scale of the Gods 2: ' .. spVs(sg, 'dragonkin'))
  check(spVs({ trinket1 = 291869, items = { [13] = 291869 } }, 'beast') == 53 and spVs({ trinket1 = 291869, items = { [13] = 291869 } }, 'dragonkin') == 0, "Wild God's Blessing")
  check(spVs({ trinket1 = 278419, items = { [13] = 278419 } }, 'elemental') == 35, 'Old Gloomlurker Eye')
  -- sim v283: a bonus that was on the sheet while reading (standing still) is taken off, the fight adds it: counted once
  local still = { items = { [7] = 278970 } }
  local function readWith(sp, situ)
    local g = WL.gearFromSheet({ int = 200, spi = 150, sta = 200, sp = sp, crit = 10, hit = 0, haste = 0, mp5 = 0 }, { raceKey = 'orc', talents = {}, buffs = {}, situSp = situ }, still)
    local c = WL.copy(WL.DEFAULT_CONFIG); c.gear, c.gearBuilder = g, WL.wornGearBuilder(still)
    for _, b in pairs(c.buffs) do b.on = false end
    for _, x in pairs(c.consumables) do x.on = false end
    return WL.computeStats({ talents = {}, rotation = {}, oil = 'none' }, 'orc', c).sp
  end
  check(math.abs(readWith(500, 15) - 500) < 1e-6 and math.abs(readWith(485) - 500) < 1e-6, 'Legwraps read standing still / moving: ' .. readWith(500, 15) .. ' / ' .. readWith(485))
  local function txt(id, f) local c = WL.copy(WL.DEFAULT_CONFIG); if f then f(c.fight) end; return WL.fxCountedText(WL.ITEM_FX[id], c) end
  check(txt(278501):find('+6% crit with your spells while the boss is below 25% health', 1, true), 'Blackthorne Boots: ' .. txt(278501))
  check(txt(278970):find('while you have not moved for 5 s', 1, true), 'Legwraps: ' .. txt(278970))
  check(txt(278203):find('set to Day, so it adds nothing', 1, true) and not txt(278203, function(f) f.timeOfDay = 'night' end):find('adds nothing', 1, true), 'Moonwoven: ' .. txt(278203))
  check(txt(278223):find('only in Snowy areas', 1, true) and txt(278223):find('adds nothing', 1, true) and not txt(278223, function(f) f.zone = 'snowy' end):find('adds nothing', 1, true), 'Fang: ' .. txt(278223))
  check(WL.ITEM_FX[278223].stats.sp == 61 and WL.ITEM_FX[279863].stats.sp == 4 and WL.ITEM_FX[278970].stats.critPct == 1, 'their own stats')
  -- sim v285: the PvP sets' faster Immolate (3 epic or 4 blue pieces): kept as an effect, named, in the cache key, in the cast time
  for _, x in ipairs({ { 345, 4 }, { 346, 4 }, { 391, 3 }, { 392, 3 }, { 1734, 3 }, { 1746, 3 } }) do
    local sid, need = x[1], x[2]
    local function wear(k) local w = { items = {} }; for i = 1, k do w.items[({ 1, 3, 5, 7, 8, 10 })[i]] = WL.SET_FX[sid].pieces[i] end; return w end
    local gb1 = WL.wornGearBuilder(wear(need))
    check(gb1 and WL.gearCastRed({ gearBuilder = gb1 }, 'immolate') == 0.2 and WL.gearCastRed({ gearBuilder = gb1 }, 'shadowBolt') == 0, 'set ' .. sid .. ' with ' .. need .. ': Immolate 0.2 s faster')
    check(WL.wornGearBuilder(wear(need - 1)) == nil, 'set ' .. sid .. ' with ' .. (need - 1) .. ': nothing in the fight')
    local nm = WL.wornEffectNames(wear(need))
    check(#nm == 1 and nm[1] == WL.SET_FX[sid].name .. ' (set bonus)', 'set ' .. sid .. ' named once: ' .. table.concat(nm, ', '))
    check(WL.fxKey({ gearBuilder = gb1 }) ~= WL.fxKey({ gearBuilder = { on = true, slots = {}, enchants = {} } }), 'set ' .. sid .. ' in the cache key')
    local cf = WL.copy(WL.DEFAULT_CONFIG); cf.gearBuilder = gb1
    for _, bn in ipairs({ { 5, 1.3 }, { 0, 1.8 } }) do
      local b = WL.copy(WL.BUILD_BY_KEY.destro_incin_succ); b.talents.bane = bn[1]
      local c1 = WL.buildSpellTable(b, WL.computeStats(b, 'orc', cf), cf).immolate.cast
      check(math.abs(c1 - bn[2]) < 1e-9, 'set ' .. sid .. ', Bane ' .. bn[1] .. ': ' .. c1 .. ' s')
    end
  end
  -- a fight in it runs (the Life Tap mana itself: check-engine)
  local cfg = WL.copy(WL.DEFAULT_CONFIG); cfg.gearBuilder = WL.wornGearBuilder(dh5)
  local b = WL.copy(WL.BUILD_BY_KEY.wrack_ds)
  local r = WL.simulate(b, 'orc', cfg, { iterations = 2 })
  check(r and r.dps > 50, 'a fight in Demonheart Raiment')
end
-- the hit and crit your talents add, in words (My DPS page)
do
  local function check(ok, what) n = n + 1; if not ok then bad[#bad + 1] = 'talent hit / crit: ' .. what end end
  local line, t, ch = WL.talentHitCrit({ suppression = 5, malevolence = 5 }, 3.8)
  check(line:find('+5% hit', 1, true) and line:find('+5% Shadow crit', 1, true) and line:find('91.8%', 1, true), line)
  check(t:find('Suppression 5/5', 1, true) and t:find('Malevolence 5/5', 1, true), t)
  check(math.abs(ch - 91.8) < 1e-9, 'hit chance ' .. tostring(ch))
  line = WL.talentHitCrit({ agonizingFlames = 3, fireAndBrimstone = 3 }, 0)
  check(line:find('+10% Searing Pain crit', 1, true) and line:find('+25% Conflagrate crit', 1, true) and line:find('83%', 1, true), line)
  line, t, ch = WL.talentHitCrit({}, 20)
  check(line:find('no hit or crit', 1, true) and ch == WL.DEFAULT_CONFIG.combat.maxHitPct and line:find('over the cap', 1, true), line)
  line = WL.talentHitCrit(nil, nil)
  check(line:find('no hit or crit', 1, true), 'no talents read: ' .. line)
end
-- an elixir for one school (Shadow Power, Fire Power): named as the sim's own it goes off the gear's Shadow / Fire spell power,
-- not named (as the reader leaves it) it stays in the numbers
for _, x in ipairs({ { shadowPower = true }, { firePower = true }, { shadowPower = true, firePower = true } }) do
  local cfg = WL.copy(WL.DEFAULT_CONFIG)
  for _, l in ipairs({ 'buffs', 'consumables' }) do for _, e in pairs(cfg[l]) do e.on = false end end
  for k in pairs(x) do cfg.consumables[k].on = true end
  cfg.gear = { sp = 300, shadowSp = 33, fireSp = 12, hitPct = 3, critPct = 5, critIncludesAll = false, hastePct = 0, pierce = 0, spellPen = 0, int = 100, spi = 50, sta = 100, mp5 = 0 }; cfg.extra = {}
  local s = WL.computeStats({ talents = {}, oil = 'none', rotation = {} }, 'human', cfg)
  local sheet = { int = s.int, spi = s.spi, sta = s.sta, sp = s.sp, spShadow = s.sp + s.schoolSp.shadow, spFire = s.sp + s.schoolSp.fire, hit = 3, crit = s.critPct, haste = 0, mp5 = 0, pierce = 0, spellPen = 0 }
  local st = { raceKey = 'human', talents = {}, buffs = {}, consumables = x, hitHasSuppression = true }
  local g = WL.gearFromSheet(sheet, st, nil)
  n = n + 1; if math.abs(g.shadowSp - 33) > 1e-3 or math.abs(g.fireSp - 12) > 1e-3 or math.abs(g.sp - 300) > 1e-3 then bad[#bad + 1] = 'elixir of one school taken off: ' .. g.sp .. ' / ' .. g.shadowSp .. ' / ' .. g.fireSp end
  st.consumables = {}; g = WL.gearFromSheet(sheet, st, nil)
  n = n + 1; if math.abs(g.shadowSp - 33 - (x.shadowPower and 40 or 0)) > 1e-3 or math.abs(g.fireSp - 12 - (x.firePower and 10 or 0)) > 1e-3 then bad[#bad + 1] = 'elixir of one school left in: ' .. g.shadowSp .. ' / ' .. g.fireSp end
end
-- sim v302: a Spellstone's 2% inside the sheet's haste (sheet.spellHaste, Reader.lua): your spells keep it, your demon's swings do not take it
do
  local function same(got, want, what) n = n + 1; if math.abs(got - want) > 1e-6 then bad[#bad + 1] = 'Spellstone on the sheet: ' .. what .. ': ' .. tostring(got) .. ' instead of ' .. want end end
  local b = WL.copy(WL.BUILD_BY_KEY.demo_pact_succ_sb); b.oil = 'none'
  local st = { raceKey = 'human', talents = b.talents, pet = b.pet, sacrifice = b.sacrifice, buffs = {} }
  for _, c in ipairs({ { 5, 2, 5, 3 }, { 5, nil, 5, 5 }, { 1, 2, 1, 0 }, { 0, 2, 0, 0 } }) do   -- sheet haste, stone's share, haste, attack haste
    local sheet = { int = 200, spi = 150, sta = 200, sp = 400, crit = 10, hit = 0, haste = c[1], mp5 = 0, spellHaste = c[2] }
    local cfg = WL.copy(WL.DEFAULT_CONFIG); for _, x in pairs(cfg.consumables) do x.on = false end; for _, x in pairs(cfg.buffs) do x.on = false end
    cfg.gear = WL.gearFromSheet(sheet, st); local s = WL.computeStats(b, 'human', cfg)
    same(s.hastePct, c[3], 'your haste'); same(s.attackHastePct, c[4], 'attack haste')
  end
end
return n .. '|' .. table.concat(bad, '\\n')
`);
const [n, bad] = out.split('|');
if (bad) { console.log('FAIL\n' + bad.split('\n').slice(0, 15).join('\n')); process.exit(1); }
console.log('OK: ' + n + ' character checks (gear found again from the sheet, templates, builds without talents, the rules of an imported build)');
