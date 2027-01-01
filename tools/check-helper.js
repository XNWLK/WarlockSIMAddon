// The helper bar (WarlockSim/Helper.lua) against the practice boss (tools/arena.lua): for every ready build, one fight
// played by what the helper shows - once with everything readable, once with the boss's health, buffs, debuffs and
// mana hidden as the game may hide them in combat. Fails on any error of the helper, on a fight where it fell silent,
// and when its time to kill is far off. With "compare" it also puts its casts next to the sim's own fights.
// Then trash (a dungeon group, alone in the open world, and with the target's health hidden) and a dungeon boss: no Bane of
// Doom on a target that dies within 60 s, no Curse of the Elements / Bane of Agony on one that dies within 10 s, hardly a
// cast cut by its target's death, the time to kill close after 3 s of watching.
// Then what a real raid does (the arena's switches): another Warlock's DoTs, hits that push casts back, the demon's mana, adds
// and target switches, a fight longer than the Raid setup says, a boss pulled out of trash, a respec, a resisted Searing Pain.
//   node tools/check-helper.js            quick
//   node tools/check-helper.js compare    + casts per spell: helper / sim (slower)
const { reset, step, lua } = require('./arena-server.js');
const compare = process.argv[2] === 'compare';
const builds = JSON.parse((reset({}), lua('local o = {}; for i, b in ipairs(WLX.BUILDS) do o[i] = b.key end; return WLX.jsonEncode(WLX.jsonArray(o))')));
let bad = 0;
const fail = msg => { bad++; console.log('FAIL ' + msg); };
for (const build of builds) {
  for (const hide of [false, true]) {
    const set = { auto: true, length: compare ? 150 : 60, raidDps: 3500, hideHealth: hide, hideAuras: hide, hideMana: hide };
    let s = JSON.parse(reset({ build, race: 'orc', set }));
    s = JSON.parse(step({ dt: 0.2 }));                            // the addon looks ten times a second
    if (!s.helper.active || !s.helper.keys.length) fail(build + ': nothing shown before the pull');
    s = JSON.parse(step({ dt: 0.1, pull: true }));
    let silent = 0, n = 0;
    const seen = new Set(), refused = [];
    for (let i = 0; i < 1500 && !(s.result && !s.combat); i++) {
      s = JSON.parse(step({ dt: 0.5 }));
      if (s.helper.error) { fail(build + ': ' + s.helper.error); break; }
      if (s.combat) { n++; if (!s.helper.active || (!s.helper.keys.length && !s.helper.hint)) silent++; }   // a hint ("too late for a cast") counts as shown
      s.log.forEach(l => { if (/^ {6,}/.test(l) && !seen.has(l)) { seen.add(l); refused.push(l.trim()); } });
    }
    const r = s.result;
    if (!r) { fail(build + ': the fight never ended'); continue; }
    if (refused.length) fail(`${build}${hide ? ' (hidden)' : ''}: the game refused what the helper showed: ${refused.slice(0, 3).join('; ')}`);
    if (silent > 2) fail(`${build}: no spell shown ${silent} of ${n} times`);
    if (!hide && r.ttkError > 6) fail(`${build}: time to kill off by ${r.ttkError.toFixed(1)} s on average`);
    const line = `${build}${hide ? ' (hidden)' : ''}: ${r.length.toFixed(0)} s, ${r.presses} casts, ${r.dps.toFixed(0)} DPS, time to kill off by ${r.ttkError != null ? r.ttkError.toFixed(1) : '-'} s`;
    console.log('ok   ' + line);
    if (compare && !hide) {
      const sim = JSON.parse(lua(`local C = WLX.helper.context(); local out, n = {}, 40
        for i = 0, n - 1 do local fc = WLX.copy(C.cfg); fc.fight.seed = 1000 + i; local res = WLX.simulateOnce(C.build, C.race, fc, { duration = ${r.length.toFixed(1)} })
          for k, v in pairs(res.bySpell) do if v.casts > 0 then out[k] = (out[k] or 0) + v.casts / n end end end
        return WLX.jsonEncode(out)`));
      const keys = [...new Set([...Object.keys(r.casts), ...Object.keys(sim)])].filter(k => !k.startsWith('pet:') && k !== 'touchOfTheGrave');
      console.log('     casts helper / sim: ' + keys.map(k => `${k} ${r.casts[k] || 0}/${(sim[k] || 0).toFixed(1)}`).join('  '));
    }
  }
}
// When the racial is suggested ("Pop cooldowns": "When Bane of Doom explodes", the default). The helper's own plan
// (decide, extras, effects) from the very start of a fight, with full mana and the boss on its Fight-tab length, until
// the racial shows among the extras. A build that never casts Bane of Doom: Blood Fury not with the opening DoTs and
// curse, only with the first filler (Wrack); Berserking from the first spell. A Doom build: as before, when Doom explodes.
function racialPlan(build, race, spellId, opt) {
  opt = opt || {};
  reset({ build, race });
  // opt: policy; duration (Raid setup's fight length); ttk (what the helper worked out from the boss's health, from t = 0 on)
  return JSON.parse(lua(`local H = WLX.helper
    local C, err = H.context(); assert(C, err)
    C.cfg.fight.duration = ${opt.duration || 'C.cfg.fight.duration'}; C.cfg.options.activesPolicy = ${opt.policy ? "'" + opt.policy + "'" : 'C.cfg.options.activesPolicy'}
    local d = ${opt.ttk || 'C.cfg.fight.duration'}
    local P = { t = 0, now = 0, rNow = d, hpNow = 100, slope = -100 / d, mana = C.stats.maxMana, tapMana = 0, manaStart = C.stats.maxMana,
                dots = {}, cds = {}, buffs = {}, brandCharges = 0, shards = math.huge, lastSpend = -math.huge }
    if C.cfg.debuffs.coeOther and C.cfg.debuffs.coeOther.on then P.buffs.coe = math.huge end
    local S = H.newS(C, P)
    local steps = {}
    for n = 1, 80 do
      local k, ki = H.decide(C, P, S)
      if not k then break end
      local a = ki and C.acts[ki]
      local x, racial = H.extras(C, P, S, k, ki), false
      for i = 1, #x do if x[i].spell == ${spellId} then racial = true end end
      steps[n] = { t = P.t, key = k, fill = (a and (a.filler or a.preFiller)) and true or false, racial = racial, doomEnd = P.dots.baneOfDoom }
      if racial then break end
      local s = C.SPELLS[k]
      local done = (k == 'lifeTap' or (s and s.kind == 'channel')) and P.t or P.t + H.castTime(C, P, k)
      local nextT = P.t + H.occupies(C, P, k) + C.lat
      H.effects(C, P, k, done)
      P.t = nextT
    end
    return WLX.jsonEncode({ policy = tostring(C.cfg.options.activesPolicy), castsDoom = C.castsDoom == true, steps = WLX.jsonArray(steps) })`));
}
{
  const BLOOD_FURY = 20572, BERSERKING = 20554, EUREKA = +lua("for _, r in ipairs(WLX.RACES.gnome.racials) do if r.effect == 'cooldown' then return tostring(r.id) end end");
  const seq = p => p.steps.map(x => x.key + (x.racial ? '+racial' : '')).join(' ');
  const before = bad;
  // 1. Wrack DS, Orc: Blood Fury waits for the first Wrack.
  const w = racialPlan('wrack_ds', 'orc', BLOOD_FURY);
  if (w.policy !== 'doom' || w.castsDoom) fail(`racial timing: wrack_ds should be a no-Doom build on the "doom" policy (policy ${w.policy}, castsDoom ${w.castsDoom})`);
  const wi = w.steps.findIndex(x => x.fill);
  if (wi < 1) fail(`racial timing: wrack_ds should open with DoTs before its first filler: ${seq(w)}`);
  else {
    const early = w.steps.slice(0, wi).filter(x => x.racial);
    if (early.length) fail(`racial timing: wrack_ds (Orc) shows Blood Fury with an opening spell (${early.map(x => x.key).join(', ')}): ${seq(w)}`);
    if (!w.steps.slice(0, wi).some(x => x.key === 'curseOfElements' || /bane/i.test(x.key))) fail(`racial timing: wrack_ds opener has no curse: ${seq(w)}`);
    if (w.steps[wi].key !== 'wrack' || !w.steps[wi].racial) fail(`racial timing: wrack_ds (Orc) does not show Blood Fury with the first Wrack: ${seq(w)}`);
  }
  // 2. Wrack DS, Troll: Berserking from the first spell.
  const b = racialPlan('wrack_ds', 'troll', BERSERKING);
  // sim v237: Curse of the Elements comes first in every build; cooldowns never go with a curse (only at the Doom explosion)
  const firstHit = p => p.steps.findIndex(x => x.key !== 'curseOfElements');
  if (!b.steps.length || b.steps[0].key !== 'curseOfElements' || b.steps[0].racial || firstHit(b) < 1 || !b.steps[firstHit(b)].racial || b.steps[firstHit(b)].fill) fail(`racial timing: wrack_ds (Troll) does not show Berserking with the first spell after the curse: ${seq(b)}`);
  // 3. A Doom build, Orc: not with the opening Bane of Doom, then when Doom explodes, as waiting costs no use in a 120 s fight
  //    (Blood Fury: 15 s, every 2 min). In a 180 s fight it costs one: with the first filler, the opening spells up.
  //    The expected end is the boss's time to kill where it is known, whatever the fight length of Raid setup says.
  const early = (name, p) => {
    const i = p.steps.findIndex(x => x.racial), f = p.steps.findIndex(x => x.fill);
    if (i < 1 || i !== f) fail('racial timing: ' + name + ': not with the first filler: ' + seq(p));
  };
  early('a 180 s fight', racialPlan('demo_pact_succ_sb', 'orc', BLOOD_FURY));
  early('150 s left by the boss, 120 s in Raid setup', racialPlan('demo_pact_succ_sb', 'orc', BLOOD_FURY, { duration: 120, ttk: 150 }));
  const live = racialPlan('demo_pact_succ_sb', 'orc', BLOOD_FURY, { duration: 180, ttk: 115 }), liveLast = live.steps[live.steps.length - 1] || {};
  if (!liveLast.racial || liveLast.t < 50) fail('racial timing: 115 s left by the boss, 180 s in Raid setup: ' + seq(live));
  early('a timeline without a place for it', racialPlan('demo_pact_succ_sb', 'orc', BLOOD_FURY, { policy: 'custom' }));
  const pull = racialPlan('demo_pact_succ_sb', 'orc', BLOOD_FURY, { policy: 'pull' });
  if (pull.steps[0].key !== 'curseOfElements' || pull.steps[0].racial || firstHit(pull) < 1 || !pull.steps[firstHit(pull)].racial) fail('racial timing: at the pull (the curse first, then the first damaging spell): ' + seq(pull));
  // Eureka! (Gnome): before the first filler, not at the Doom explosion, whatever the length; at the pull: the first long cast
  for (const duration of [90, 120, 180, 240]) for (const b2 of ['demo_pact_succ_sb', 'destro_incin_succ', 'wrack_ds']) for (const policy of ['doom', 'custom'])
    early('Eureka!, ' + b2 + ' ' + duration + ' s ' + policy, racialPlan(b2, 'gnome', EUREKA, { duration, policy }));
  const m = racialPlan('demo_pact_succ_sb', 'orc', BLOOD_FURY, { duration: 120 });
  const last = m.steps[m.steps.length - 1] || {};
  const doomEnd = m.steps.map(x => x.doomEnd).find(x => x != null);
  if (!m.castsDoom || m.steps.length < 2 || m.steps[0].key !== 'curseOfElements' || m.steps[1].key !== 'baneOfDoom') fail(`racial timing: demo_pact_succ_sb should open with Curse of the Elements, then Bane of Doom: ${seq(m)}`);
  else if (m.steps[0].racial || m.steps[1].racial) fail('racial timing: demo_pact_succ_sb (Orc) shows Blood Fury with the opening curse or Bane of Doom');
  else if (!last.racial || doomEnd == null || last.t < doomEnd - 4 || last.t > doomEnd + 4) fail(`racial timing: demo_pact_succ_sb (Orc) Blood Fury at ${last.t != null ? last.t.toFixed(1) : '-'} s (racial ${!!last.racial}), Bane of Doom explodes at ${doomEnd != null ? doomEnd.toFixed(1) : '-'} s`);
  if (bad === before) console.log(`ok   racial timing: Wrack DS Blood Fury with Wrack at ${w.steps[wi].t.toFixed(1)} s after ${w.steps.slice(0, wi).map(x => x.key).join(', ')}; Berserking with ${b.steps[firstHit(b)].key} at ${b.steps[firstHit(b)].t.toFixed(1)} s; Shadow Demo Blood Fury at ${last.t.toFixed(1)} s (Doom explodes at ${doomEnd.toFixed(1)} s)`);
}
// Every cooldown by its own length and cooldown: the rule itself (seconds worked out by hand), then what is shown with the first
// filler of a Doom build: a trinket and a potion each wait or not on their own.
{
  const before = bad;
  reset({ build: 'demo_pact_succ_sb', race: 'orc' });
  const r = JSON.parse(lua(`local H = WLX.helper
    local C = assert(H.context()); C.cfg.options.activesPolicy = 'doom'
    local errs, n = {}, 0
    local function state(t, left, doom) return { t = t, now = t, rNow = left, hpNow = 90, slope = -0.1, mana = C.stats.maxMana, tapMana = 0, manaStart = C.stats.maxMana, dots = { baneOfDoom = doom }, cds = {}, buffs = {}, brandCharges = 0, shards = 3, lastSpend = t } end
    local function rule(want, what, t, left, doom, fill, cd, dur)
      local P = state(t, left, doom); local S = H.newS(C, P); H.sync(S, P); n = n + 1
      local got = H.waitLoses(C, P, S, fill, cd, dur)
      if got ~= want then errs[#errs + 1] = what end
    end
    rule(true, 'Blood Fury, end at 180: 30 s of it, 15 when waiting', 6, 174, 61, true, 120, 15)
    rule(false, 'Blood Fury, end at 120', 6, 114, 61, true, 120, 15)
    rule(false, 'Blood Fury, end at 240: twice either way', 6, 234, 61, true, 120, 15)
    rule(true, 'the end 5 s after the second use', 6, 125, 61, true, 120, 15)
    rule(false, 'the end 3 s after the second use', 6, 123, 61, true, 120, 15)
    rule(false, 'not before a DoT', 6, 174, 61, false, 120, 15)
    rule(true, 'a list without a filler', 6, 174, 61, nil, 120, 15)
    rule(false, 'a 90 s trinket, end at 180', 6, 174, 61, true, 90, 20)
    rule(true, 'a 90 s trinket, end at 200', 6, 194, 61, true, 90, 20)
    rule(true, 'without a duration', 6, 174, 61, true, 60, nil)
    rule(false, 'without a duration, once either way', 6, 174, 61, true, 600, nil)
    rule(false, 'without a cooldown', 6, 174, 61, true, 0, 15)
    rule(false, 'no time left', 190, 0, 200, true, 120, 15)
    rule(true, 'no Doom up yet: 60 s from now', 6, 174, nil, true, 120, 15)
    C.cfg.options.activesPolicy = 'pull'; rule(false, 'at the pull: not its business', 6, 174, 61, true, 120, 15)
    C.cfg.options.activesPolicy = 'execute'; rule(false, 'in the execute phase: not its business', 6, 174, 61, true, 120, 15)
    C.cfg.options.activesPolicy = 'doom'; C.castsDoom = false; rule(false, 'a build without Doom', 6, 174, 61, true, 120, 15); C.castsDoom = true
    -- shown: each by its own cooldown (the racial 2 min, the trinkets 90 s and 5 min, the potion 3 min); Doom explodes at 61 s
    C.cfg.options.trinketUse = {}
    C.trinkets = { { slot = 'trinket1', id = 11, fx = { name = 'Short', use = { kind = 'sp', sp = 50, duration = 20, cd = 90 } } }, { slot = 'trinket2', id = 12, fx = { name = 'Long', use = { kind = 'sp', sp = 50, duration = 20, cd = 300 } } } }
    C.items = { { key = 'p', id = 13, cdGroup = 'potion', cd = 180, sp = true, spDur = 20, name = 'Potion' } }
    local fi; for i = 1, #C.rot do local a = C.acts[i]; if a and a.filler then fi = i end end
    local function shown(left, idx)
      local P = state(6, left, 61); local S = H.newS(C, P); H.sync(S, P)
      local x, o = H.extras(C, P, S, 'shadowBolt', idx), {}
      for i = 1, #x do o[#o + 1] = x[i].label end
      if P.actOpen then errs[#errs + 1] = 'the cooldowns all opened' end
      return table.concat(o, ',')
    end
    local function same(got, want, what) n = n + 1; if got ~= want then errs[#errs + 1] = what .. ': ' .. got .. ' instead of ' .. want end end
    same(shown(174, fi), C.racial.name, 'the end at 180')
    same(shown(194, fi), 'Potion,Short', 'the end at 200')
    same(shown(114, fi), 'Short', 'the end at 120')
    same(shown(84, fi), '', 'the end at 90')
    same(shown(194, 1), '', 'before a spell that is no filler')
    C.cfg.options.trinketUse = { trinket1 = 'never', trinket2 = 'ready' }
    same(shown(174, fi), C.racial.name .. ',Long', 'a trinket of its own setting')
    return WLX.jsonEncode({ n = n, errs = WLX.jsonArray(errs) })`));
  if (r.errs.length) fail('waiting for Doom: ' + r.errs.join('; '));
  // idle: the global cooldown is over and nothing runs - for "right after a cast" that is as free as at its end
  reset({ build: 'wrack_ds', race: 'orc', set: { auto: false, length: 60, raidDps: 3500 } });
  step({ dt: 0.2 }); step({ dt: 0.1, pull: true }); step({ dt: 1 });
  const idle = JSON.parse(lua(`local H = WLX.helper
    local F = assert(H.F, 'no fight'); local read = H.readAuras; H.readAuras = function() end; local now = GetTime(); local t = now - F.t0
    local function say(since, channel)
      F.cast, F.gcdUntil, F.lastSpend = nil, now - 0.5, t - since
      F.channel = channel and { key = 'wrack', finish = now + 6 - since, idx = #H.ctx.rot } or nil
      F.dots = { corruption = t + 10, baneOfAgony = t + 0.6, siphonLife = t + 10 }; F.buffs = { coe = t + 100 }
      local v = H.plan(now); return tostring(v.keys[1]) .. (v.clip and ' cut' or '')
    end
    local o = { idle = say(3), wrack = say(3, true), done = say(5.8), just = say(1.6) }; H.readAuras = read; return WLX.jsonEncode(o)`));
  if (idle.idle !== 'baneOfAgony' || idle.done !== 'baneOfAgony' || idle.just !== 'baneOfAgony' || / cut/.test(idle.wrack)) fail('free to recast early: ' + JSON.stringify(idle));
  if (bad === before) console.log('ok   waiting for Bane of Doom, per cooldown: ' + r.n + ' cases; free to recast early when nothing runs');
}
// sim v294: on-use gear in other slots: its cooldown is read from its own inventory slot; nothing out of its reach or without effect is shown
{
  const before = bad;
  reset({ build: 'wrack_ds', race: 'orc', set: { auto: false, length: 180, raidDps: 3500 } });
  step({ dt: 0.2 }); step({ dt: 0.1, pull: true }); step({ dt: 1 });
  const r = JSON.parse(lua(`local W, H = WLX, WLX.helper; local F, C = assert(H.F), H.ctx; local fx, o = W.ITEM_FX, {}
    C.trinkets = { { slot = 'trinket1', id = 1, fx = { use = {} } }, { slot = 'trinket2', id = 2, fx = { use = {} } }, { slot = 'back', id = 14134, fx = fx[14134] }, { slot = 'head', id = 9492, fx = fx[9492] },
      { slot = 'chest', id = 940, fx = fx[940] }, { slot = 'mainHand', id = 284042, fx = fx[284042] }, { slot = 'offHand', id = 13353, fx = fx[13353] } }
    local get = GetInventoryItemCooldown; GetInventoryItemCooldown = function(_, inv) return GetTime(), 100 + inv, 1 end
    H.readGame(C, F, GetTime()); GetInventoryItemCooldown = get
    for _, x in ipairs(C.trinkets) do o[x.slot] = math.floor(F.cds['tr:' .. x.slot] + F.t0 - GetTime() - 100 + 0.5) end
    local function shown(yards)                             -- the way the game does it: Raid setup's distance, then the context is made
      W.cfg.fight.distance = yards; local tr = C.trinkets; C = assert(H.context()); C.trinkets = tr; C.cfg.options.trinketUse = { back = 'ready', head = 'ready', chest = 'never', mainHand = 'never', offHand = 'never', trinket1 = 'never', trinket2 = 'never' }
      F.cds = {}; F.mana = C.stats.maxMana; local S = H.newS(C, F); H.sync(S, F); local l = {}
      for _, x in ipairs(H.extras(C, F, S, 'wrack', nil)) do if x.item then l[#l + 1] = x.item end end
      return table.concat(l, ',') end
    o.near, o.far, o.none = shown(5), shown(20), shown(0); W.cfg.fight.distance = 0; return W.jsonEncode(o)`));
  const want = { trinket1: 13, trinket2: 14, back: 15, head: 1, chest: 5, mainHand: 16, offHand: 17 };
  Object.keys(want).forEach(k => { if (r[k] !== want[k]) fail('cooldown of ' + k + ' read from slot ' + r[k]); });
  if (!/14134/.test(r.near) || !/14134/.test(r.none) || !/9492/.test(r.near) || /14134/.test(r.far) || !/9492/.test(r.far)) fail('on-use gear shown: near ' + r.near + ', far ' + r.far);
  if (bad === before) console.log('ok   on-use gear in every slot: its own cooldown, only within its reach');
}
// sim v295: Bane of Agony's ramp is on its base damage only. With next to no base damage the shortest time that is worth a cast is the one
// of a Bane without a ramp; with nothing but base damage it is a later one
{
  const before = bad;
  reset({ build: 'demo_pact_succ_sb', race: 'orc', set: { auto: false, length: 180, raidDps: 3500 } });
  step({ dt: 0.2 }); step({ dt: 0.1, pull: true }); step({ dt: 1 });
  const r = JSON.parse(lua(`local W, H = WLX, WLX.helper; local F, C = assert(H.F), H.ctx; local s, e = C.SPELLS.baneOfAgony, C.tbl.baneOfAgony
    local base, coef, ramp, dmg = s.tickBase, s.tickCoef, s.ramp, e.tickDmg
    local function first(b, c, r)                              -- the same average tick each time, only its make-up differs
      s.tickBase, s.tickCoef, s.ramp = b, c, r
      local S = H.newS(C, F); H.sync(S, F); S.actionIndex = 0
      for rem = 2, 26, 0.5 do S.remaining = rem; if H.dotWorth(C, F, S, 'baneOfAgony') then return rem end end
      return 99 end
    local o = { flat = first(base, coef, nil), power = first(0, coef, ramp), base = first(base, 0, ramp), real = first(base, coef, ramp) }
    s.tickBase, s.tickCoef, s.ramp = base, coef, ramp; return W.jsonEncode(o)`));
  if (r.power !== r.flat || !(r.base > r.flat) || !(r.real >= r.flat && r.real <= r.base)) fail('Bane of Agony near the end: ' + JSON.stringify(r));
  if (bad === before) console.log('ok   Bane of Agony near the end: the ramp counts for its base damage only ' + JSON.stringify(r));
}

// sim v237: Curse of the Elements is cast again with 3 s or less left (before: once it had fallen off); and with "When Bane of
// Doom explodes", when the explosion falls in the global cooldown of a Life Tap or a curse (before the end of the fight),
// the cooldowns are used right before that Life Tap / curse, not just after it. Eureka! still waits for a filler.
{
  const before = bad;
  const one = (build, race, body) => { reset({ build, race }); return JSON.parse(lua(`local H = WLX.helper
    local C = assert(H.context()); C.cfg.options.activesPolicy = 'doom'
    local function state(t, left, doom, coe) return { t = t, now = t, rNow = left, hpNow = 90, slope = -0.1, mana = C.stats.maxMana, tapMana = 0, manaStart = C.stats.maxMana, dots = { baneOfDoom = doom }, cds = {}, buffs = { coe = coe }, brandCharges = 0, shards = 3, lastSpend = t } end
    local errs, n = {}, 0
    local function same(got, want, what) n = n + 1; if got ~= want then errs[#errs + 1] = what .. ': ' .. tostring(got) .. ' instead of ' .. tostring(want) end end
    ${body}
    return WLX.jsonEncode({ n = n, errs = WLX.jsonArray(errs) })`)); };
  const coe = one('demo_pact_succ_sb', 'orc', `
    same(C.rot[1], 'curseOfElements', 'the curse first')
    local function nextOne(left) local P = state(20, 160, 61, left and 20 + left or nil); local S = H.newS(C, P); return (H.decide(C, P, S)) end
    same(nextOne(nil), 'curseOfElements', 'no curse on the boss'); same(nextOne(2.5), 'curseOfElements', '2.5 s left'); same(nextOne(3), 'curseOfElements', '3 s left')
    n = n + 1; if nextOne(3.5) == 'curseOfElements' then errs[#errs + 1] = '3.5 s left: cast again already' end
    n = n + 1; if nextOne(30) == 'curseOfElements' then errs[#errs + 1] = '30 s left: cast again already' end`);
  if (coe.errs.length) fail('Curse of the Elements recast: ' + coe.errs.join('; '));
  const boom = one('demo_pact_succ_sb', 'orc', `
    C.cfg.options.trinketUse = {}
    C.trinkets = { { slot = 'trinket1', id = 11, fx = { name = 'Short', use = { kind = 'sp', sp = 50, duration = 20, cd = 90 } } } }
    C.items = { { key = 'p', id = 13, cdGroup = 'potion', cd = 180, sp = true, spDur = 20, name = 'Potion' } }
    local gcd = H.gcd(C, state(60, 120, 61))
    local function shown(key, t, left, doom, open)
      local P = state(t, left, doom, t + 100); P.actOpen = open; local S = H.newS(C, P); H.sync(S, P)
      local x, o = H.extras(C, P, S, key, nil), {}
      for i = 1, #x do o[#o + 1] = x[i].label end
      return table.concat(o, ',')
    end
    local all = C.racial.name .. ',Potion,Short'
    same(shown('lifeTap', 60, 120, 61), all, 'a Life Tap, Doom explodes 1 s later')
    same(shown('curseOfElements', 60, 120, 61), all, 'a curse, Doom explodes 1 s later')
    same(shown('lifeTap', 60, 120, 60 + gcd - 0.01), all, 'a Life Tap, Doom explodes at the end of its global cooldown')
    same(shown('lifeTap', 60, 120, 60 + gcd + 0.3), '', 'a Life Tap, Doom explodes after its global cooldown')
    same(shown('lifeTap', 60, 0.5, 61), '', 'a Life Tap, the fight is over before Doom explodes')
    same(shown('lifeTap', 60, 120, nil), '', 'a Life Tap, no Doom on the boss')
    same(shown('lifeTap', 60, 120, 61, true), '', 'a Life Tap once the cooldowns were let go: nothing with it')
    C.cfg.options.activesPolicy = 'custom'; same(shown('lifeTap', 60, 120, 61), '', 'a cooldown timeline of a code'); C.cfg.options.activesPolicy = 'pull'
    same(shown('lifeTap', 60, 120, 61), '', 'at the pull: never with a Life Tap'); C.cfg.options.activesPolicy = 'doom'
    C.trinkets[1].slot = 'trinket2'; C.cfg.options.trinketUse = { trinket2 = 'never' }
    same(shown('lifeTap', 60, 120, 61), C.racial.name .. ',Potion', 'a trinket set to Never')`);
  if (boom.errs.length) fail('Doom explodes in a Life Tap: ' + boom.errs.join('; '));
  const eureka = one('demo_pact_succ_sb', 'gnome', `
    C.items, C.trinkets = {}, {}; local P = state(60, 120, 61, 160); local S = H.newS(C, P); H.sync(S, P)
    local x = H.extras(C, P, S, 'lifeTap', nil); local o = {}; for i = 1, #x do o[#o + 1] = x[i].label end
    same(table.concat(o, ','), '', 'Eureka! with a Life Tap')`);
  if (eureka.errs.length) fail('Doom explodes in a Life Tap: ' + eureka.errs.join('; '));
  if (bad === before) console.log(`ok   Curse of the Elements again with 3 s or less left (${coe.n} cases); cooldowns before a Life Tap or curse the Doom explosion falls in (${boom.n + eureka.n} cases)`);
}
// An imported build with rules, groups and variables of its own as the rotation: the helper plays them with your character.
function ownRules(build, edit, test) {
  reset({ build, race: 'orc', set: { auto: true, length: 60, raidDps: 3500 } });
  return JSON.parse(lua(`
    local b = WLX.copy(WLX.BUILD_BY_KEY['${build}']); b.short = 'Own rules'
    b.groups, b.vars, b.actWhen, b.params = nil, nil, nil, nil
    ${edit}
    local imp = assert(WLX.addImportedBuild(WLX.encodeBuild(b))); WLX.db.options.template = imp.key
    local H = WLX.helper
    local C, err = H.context(); assert(C, err)
    for i = 1, #C.rot do assert(C.acts[i], 'no action for ' .. tostring(C.rot[i])) end
    ARENA.setup(); H.ctx = nil
    ${test}`));
}
{
  const before = bad;
  const first = ownRules('wrack_ds', `
    b.rules = { { spell = 'deathCoil', name = 'Coil', when = { t = 'var', name = 'Late' } },
      { spell = 'siphonLife', when = { t = 'refresh', spell = 'siphonLife' } },
      { spell = 'immolate', when = { t = 'all', c = { { t = 'dot', spell = 'immolate', op = '<=', v = { cast = 'immolate' } }, { t = 'paysOff', spell = 'immolate' } } } },
      { spell = 'wrack', recastTick = 4 },
      { spell = 'lifeTap', when = { t = 'all', c = { { t = 'manaNeed' }, { t = 'not', c = { t = 'freeMana' } }, { t = 'mana', op = '<', v = 60 } } } },
      { spell = 'searingPain', when = { t = 'any', c = { { t = 'check', act = 'deathCoilFinisher' }, { t = 'check', act = 'lifeTapPet' }, { t = 'all', c = { { t = 'fsr', op = '>', v = 99 }, { t = 'brand', op = '>', v = 50 } } },
        { t = 'minDot', op = '<', v = 0 }, { t = 'cd', spell = 'deathCoil', op = '>', v = 999 }, { t = 'fight', what = 'bossHp', op = '<', v = 0 }, { t = 'pet' }, { t = 'talent', talent = 'ruin', op = '>', v = 9 }, { t = 'shards', op = '<', v = 0 },
        { t = 'not', c = { t = 'any', c = { { t = 'known', spell = 'wrack' }, { t = 'setting', key = 'coe' } } } } } } } }
    b.vars = { Late = { cond = { t = 'fight', what = 'elapsed', op = '>=', v = { var = 'Sec' } } }, Sec = { num = 10 } }
    b.groups = { Dots = { 'rule:1', 'corruption', 'rule:2' } }
    b.rotation = { 'curseOfElements', 'rule:4', 'rule:0', 'rule:5', 'group:Dots', 'rule:3' }`, `
    -- every line answers without an error in every situation (decide itself would swallow one)
    local d = C.cfg.fight.duration
    local n, errs = 0, {}
    for _, t in ipairs({ 0, 5, 30, d - 12, d - 2 }) do for _, mana in ipairs({ 0, 0.5, 1 }) do for _, dots in ipairs({ {}, { corruption = t + 1, siphonLife = t + 9, immolate = t + 0.5 } }) do
      local P = { t = t, now = t, rNow = d - t, hpNow = 100 - 100 * t / d, slope = -100 / d, mana = C.stats.maxMana * mana, tapMana = 0, manaStart = C.stats.maxMana,
                  dots = dots, cds = { deathCoil = t + 5 }, buffs = { coe = t + 50, decimation = t + 3 }, brandCharges = 0, shards = 3, lastSpend = t - 2 }
      local S = H.newS(C, P); H.sync(S, P)
      for i = 1, #C.rot do
        S.actionIndex = i; n = n + 1
        local ok, e = pcall(C.acts[i].pick, S)
        if not ok then errs[#errs + 1] = C.rot[i] .. ': ' .. tostring(e) end
      end
      local ok, e = pcall(H.decide, C, P, S)
      if not ok then errs[#errs + 1] = 'decide: ' .. tostring(e) end
    end end end
    return WLX.jsonEncode({ n = n, errs = WLX.jsonArray(errs), rot = table.concat(C.rot, ',') })`);
  if (first.errs.length) fail('own rules: ' + first.errs.slice(0, 3).join('; '));
  if (first.rot !== 'curseOfElements,rule:4,rule:0,rule:5,rule:1,corruption,rule:2,rule:3') fail('own rules: the helper plays ' + first.rot);
  // a whole practice fight by what the helper shows
  const wrong = [];
  let s = JSON.parse(step({ dt: 0.2 })), silent = 0, looks = 0, chan = 0;
  s = JSON.parse(step({ dt: 0.1, pull: true }));
  for (let i = 0; i < 400 && !(s.result && !s.combat); i++) {
    s = JSON.parse(step({ dt: 0.5 }));
    if (s.helper.error) { fail('own rules: ' + s.helper.error); break; }
    if (s.combat) { looks++; if (!s.helper.active || (!s.helper.keys.length && !s.helper.hint)) silent++; }
    const line = lua('local F, C = WLX.helper.F, WLX.helper.ctx; local c = F and F.channel; return c and C and tostring(C.rot[c.idx]) or ""');
    if (line) { chan++; if (line !== 'rule:3') wrong.push(line); }
  }
  const r = s.result;
  if (!r) fail('own rules: the fight never ended');
  else {
    if (silent > 2) fail(`own rules: no spell shown ${silent} of ${looks} times`);
    for (const k of ['deathCoil', 'siphonLife', 'immolate', 'corruption', 'wrack']) if (!r.casts[k]) fail(`own rules: the helper never said ${k}: ${JSON.stringify(r.casts)}`);
    if (!chan || wrong.length) fail(`own rules: the Wrack channel stands at "${wrong[0]}" of the list instead of its rule (${wrong.length} of ${chan} looks)`);
  }
  // a rule for a spell the game would refuse now is not shown
  const no = ownRules('destro_incin_succ', `
    local w = { t = 'mana', op = '>', v = 0 }
    b.rules = { { spell = 'conflagrate', when = w }, { spell = 'shadowburn', when = w }, { spell = 'soulFire', when = w } }
    b.rotation = { 'rule:0', 'rule:1', 'rule:2', 'shadowBolt' }`, `
    local function say(dots, shards, cds)
      local P = { t = 10, now = 10, rNow = 100, hpNow = 90, slope = -1, mana = C.stats.maxMana, tapMana = 0, manaStart = C.stats.maxMana, dots = dots, cds = cds or {}, buffs = {}, brandCharges = 0, shards = shards, lastSpend = 0 }
      return (H.decide(C, P, H.newS(C, P)))
    end
    return WLX.jsonEncode({ none = say({}, 0), imm = say({ immolate = 20 }, 0), shard = say({}, 1), sf = say({}, 1, { shadowburn = 20 }) })`);
  if (no.none !== 'shadowBolt' || no.imm !== 'conflagrate' || no.shard !== 'shadowburn' || no.sf !== 'soulFire') fail('own rules: with and without Immolate / Soul Shards: ' + JSON.stringify(no));
  // two rules for the same channel: the place of the one the bar showed, else the lowest
  const two = ownRules('wrack_ds', `
    b.rules = { { spell = 'wrack', when = { t = 'mana', op = '>', v = 99 } }, { spell = 'wrack' } }
    b.rotation = { 'rule:0', 'corruption', 'rule:1' }`, `
    H.view = { keys = { 'wrack' }, idx = 1 }; local a = H.channelLine(C, 'wrack')
    H.view = { keys = { 'corruption' }, idx = 2 }; local c = H.channelLine(C, 'wrack')
    return WLX.jsonEncode({ a = a, c = c, none = H.channelLine(C, 'drainLife') })`);
  if (two.a !== 1 || two.c !== 3 || two.none !== 4) fail('own rules: two rules for one channel: ' + JSON.stringify(two));
  if (bad === before) console.log(`ok   own rules of an imported build: ${first.n} answers, a fight of ${r.length.toFixed(0)} s with ${r.presses} casts, ${r.dps.toFixed(0)} DPS, the Wrack channel at its rule`);
}
// sim v238: a build with spell ranks of its own: the helper's spells are at those ranks, the bar names a rank that is not
// the highest (the Shadow Bolt on Shadow Trance at its own rank), and your casts of any rank are known by their spell id
{
  const r = ownRules('wrack_ds', `b.ranks = { shadowBolt = 4, nightfall = 2, corruption = 3 }`, `
    local C = assert(H.context())
    local c3, c1 = WLX.rankEntry('corruption', 3), WLX.rankEntry('corruption', 1)
    return WLX.jsonEncode({ sb = C.SPELLS.shadowBolt.rank, cor = C.SPELLS.corruption.rank, tbl = C.tbl.corruption and C.tbl.corruption.spell and C.tbl.corruption.spell.rank or -1,
      l = H.entryOf(C, 'shadowBolt').label, nf = H.entryOf(C, 'shadowBolt', true).label, cl = H.entryOf(C, 'corruption').label, im = H.entryOf(C, 'immolate').label,
      k3 = (H.ctx == nil and (function() H.ctx = C; local k = H.keyOf(c3.id); local k1 = H.keyOf(c1.id); H.ctx = nil; return k .. ',' .. k1 end)()) or 'x' })`);
  const want = { sb: 4, cor: 3, l: 'Shadow Bolt (Rank 4)', nf: 'Shadow Bolt (Rank 2)', cl: 'Corruption (Rank 3)', im: 'Immolate', k3: 'corruption,corruption' };
  const got = Object.keys(want).filter(k => r[k] !== want[k]);
  if (got.length) fail('spell ranks in the helper: ' + JSON.stringify(r));
  else console.log('ok   spell ranks in the helper: ' + [r.l, r.nf, r.cl].join(', ') + '; lower ranks known by their spell id');
}
// sim v289: Shadow Demo casts two ranks of Shadow Bolt: each has its own name, key and spell id; a rank without a key of its own
// shows none (the big one: the highest rank on your bars above the filler's, also the book's or below level 60); when the big one would
// not land before the target dies, Rank 2 comes before Searing Pain
{
  const r = ownRules('demo_pact_succ_sb', '', `
    local C = assert(H.context()); local r2, hi = WLX.rankEntry('shadowBolt', 2).id, WLX.SPELLS.shadowBolt.id
    local function keys(bar) local a, b = GetActionInfo, GetBindingKey
      GetActionInfo = function(s) if bar[s] then return 'spell', bar[s] end end; GetBindingKey = function(c) return 'K' .. c:match('(%d+)$') end
      H.readBindings(); GetActionInfo, GetBindingKey = a, b; return H.keyText(H.entryOf(C, 'shadowBolt')) .. '/' .. H.keyText(H.entryOf(C, 'shadowBoltMax')) end
    local function R(n) return WLX.rankEntry('shadowBolt', n).id end
    local function fin(left)                                    -- the finisher with that many seconds left (raid boss, time to kill known)
      local P = { t = 0, now = 0, rNow = left, hpNow = 5, slope = -1, mana = 3000, tapMana = 0, manaStart = 5000, dots = {}, cds = { deathCoil = 99 }, buffs = {}, brandCharges = 0, shards = 0 }
      local S = H.newS(C, P); H.sync(S, P); return tostring(H.finisher(C, P, S)) end
    H.ctx = C; local k = H.keyOf(r2) .. ',' .. H.keyOf(hi) .. ',' .. H.keyOf(WLX.rankEntry('shadowBolt', 5).id); H.ctx = nil
    return WLX.jsonEncode({ l = H.entryOf(C, 'shadowBolt').label, m = H.entryOf(C, 'shadowBoltMax').label, k = k, both = keys({ hi, r2 }), one = keys({ hi }), two = keys({ [3] = r2 }), r8 = keys({ R(8), r2, R(5) }), book = keys({ R(10), r2 }), exact = keys({ R(8), hi, r2 }),
      fin = fin(1.9) .. ',' .. fin(2.8) .. ',' .. fin(3.9), rot = table.concat(C.build.rotation, ',') })`);
  const want = { l: 'Shadow Bolt (Rank 2)', m: 'Shadow Bolt (highest rank)', k: 'shadowBolt,shadowBoltMax,shadowBoltMax', both: 'K2/K1', one: '/K1', two: 'K3/', r8: 'K2/K1', book: 'K2/K1', exact: 'K3/K2', fin: 'searingPain,shadowBolt,nil' };
  if (Object.keys(want).some(k => r[k] !== want[k])) fail('two ranks of Shadow Bolt in the helper: ' + JSON.stringify(r));
  else console.log('ok   two ranks of Shadow Bolt in the helper: ' + r.l + ', ' + r.m + ', each with its own key');
}
// sim v249: the game does not tell how far you stand from the boss, so the helper plays at distance 0 (every spell reaches)
// whatever Raid setup's "Distance to the boss" says: its decision and its precast are those of distance 0
{
  const r = ownRules('wrack_ds', ``, `
    local function plan(d)
      WLX.cfg.fight.distance = d; WLX.cfg.fight.precast = 'shadowBolt'
      local C = assert(H.context())
      local P = { t = 0, now = 0, rNow = 120, hpNow = 100, slope = -100 / 120, mana = C.stats.maxMana, tapMana = 0, manaStart = C.stats.maxMana,
                  dots = {}, cds = {}, buffs = {}, brandCharges = 0, shards = math.huge, lastSpend = -math.huge }
      return C.cfg.fight.distance, H.decide(C, P, H.newS(C, P)), C.precast
    end
    local d0, k0, p0 = plan(0)
    local d50, k50, p50 = plan(50)
    WLX.cfg.fight.distance = 0; WLX.cfg.fight.precast = ''
    return WLX.jsonEncode({ d50 = d50, same = k0 == k50 and k50 ~= nil, k = k50 or 'none', p0 = p0 or 'none', p50 = p50 or 'none', saved = 50 })`);
  if (r.d50 !== 0 || !r.same || r.p50 !== r.p0 || r.p50 === 'none') fail('distance in the helper: ' + JSON.stringify(r));
  else console.log('ok   distance in the helper: a Raid setup distance of 50 yd still shows ' + r.k + ', precast ' + r.p50 + ' (the helper plays at distance 0)');
}
// Everywhere (the default): trash and a dungeon boss, every build. mode 1: a dungeon group of 5, packs of 3-4 mobs that live
// 8-15 s; 2: alone in the open world; 3: a dungeon boss. Seeds fixed, so the numbers repeat.
let trashRuns = 0;
function trashRun(build, mode, seed, extra) {
  const set = Object.assign({ auto: true, length: 60, raidDps: 3500, mode, packs: 3 }, extra || {});
  reset({ build, race: 'orc', set });
  lua(`math.randomseed(${seed}); ARENA.newEnemies(); return ''`);
  let s = JSON.parse(step({ dt: 0.2 }));
  if (!s.helper.active || !s.helper.keys.length) fail(`${build} mode ${mode}: nothing shown before the pull`);
  s = JSON.parse(step({ dt: 0.1, pull: true }));
  let silent = 0, n = 0, err = null;
  const seen = new Set(), refused = [];
  for (let i = 0; i < 4000 && !(s.result && !s.combat); i++) {
    s = JSON.parse(step({ dt: 0.5 }));
    if (s.helper.error) { err = s.helper.error; break; }
    if (s.combat) { n++; if (!s.helper.active || (!s.helper.keys.length && !s.helper.hint)) silent++; }
    s.log.forEach(l => { if (/^ {6,}/.test(l) && !/target is dead/.test(l) && !seen.has(l)) { seen.add(l); refused.push(l.trim()); } });
  }
  trashRuns++;
  return { r: s.result, silent, n, err, refused };
}
{
  const before = bad, sum = { 1: [], 2: [] };
  for (const build of builds) {
    for (const mode of [1, 2]) for (const seed of [11, 23]) {
      const name = `${build} ${mode === 1 ? 'dungeon trash' : 'open-world trash'} (seed ${seed})`;
      const { r, silent, n, err, refused } = trashRun(build, mode, seed);
      if (err) { fail(name + ': ' + err); continue; }
      if (!r) { fail(name + ': the packs never died'); continue; }
      if (refused.length) fail(`${name}: the game refused what the helper showed: ${refused.slice(0, 3).join('; ')}`);
      if (silent > 2) fail(`${name}: no spell shown ${silent} of ${n} times`);
      const doom = r.casts.baneOfDoom || 0;
      if (doom || r.doomShort) fail(`${name}: Bane of Doom ${doom} times on mobs that die within 60 s`);
      if (r.curseShort + r.agonyShort > 1) fail(`${name}: Curse of the Elements ${r.curseShort}x / Bane of Agony ${r.agonyShort}x on a mob with less than 10 s left`);
      if (r.wasted > Math.max(1, 0.05 * r.presses)) fail(`${name}: ${r.wasted} of ${r.presses} casts cut by their target's death`);
      if (mode === 1 && !(r.ttkError < 3)) fail(`${name}: time to kill off by ${r.ttkError != null ? r.ttkError.toFixed(1) : '-'} s after 3 s of watching`);
      sum[mode].push(r);
    }
  }
  // the target's health and debuffs hidden: a guess by its kind, nothing breaks
  for (const build of ['demo_pact_succ_sb', 'wrack_ds']) {
    const { r, silent, n, err } = trashRun(build, 1, 5, { hideHealth: true, hideAuras: true, hideMana: true });
    if (err || !r) fail(`${build} dungeon trash (hidden): ${err || 'the packs never died'}`);
    else if (silent > 2) fail(`${build} dungeon trash (hidden): no spell shown ${silent} of ${n} times`);
    else if (r.casts.baneOfDoom) fail(`${build} dungeon trash (hidden): Bane of Doom on trash`);
  }
  // a dungeon boss: a boss encounter in a 5-player instance (before: the helper stayed off there)
  const boss = [];
  for (const build of builds) {
    const { r, silent, n, err } = trashRun(build, 3, 7, { length: 60, partyDps: 1300 });
    if (err || !r) { fail(`${build} dungeon boss: ${err || 'the fight never ended'}`); continue; }
    if (silent > 2) fail(`${build} dungeon boss: no spell shown ${silent} of ${n} times`);
    if (r.ttkError > 6) fail(`${build} dungeon boss: time to kill off by ${r.ttkError.toFixed(1)} s`);
    boss.push(`${build} ${r.dps.toFixed(0)} DPS, off by ${r.ttkError != null ? r.ttkError.toFixed(1) : '-'} s`);
  }
  // "Raid bosses only": nothing on trash, nothing in a dungeon
  {
    reset({ build: 'wrack_ds', race: 'orc', set: { auto: true, mode: 1, packs: 1 } });
    lua(`WLX.db.options.helperWhere = 'raid'; return ''`);
    let s = JSON.parse(step({ dt: 0.2 })); const pre = s.helper.active;
    s = JSON.parse(step({ dt: 0.1, pull: true })); s = JSON.parse(step({ dt: 2 }));
    if (pre || s.helper.active) fail('raid bosses only: the helper showed on dungeon trash');
    reset({ build: 'wrack_ds', race: 'orc', set: { auto: true, mode: 3, length: 30 } });
    lua(`WLX.db.options.helperWhere = 'raid'; return ''`);
    s = JSON.parse(step({ dt: 0.2 })); s = JSON.parse(step({ dt: 0.1, pull: true })); s = JSON.parse(step({ dt: 2 }));
    if (s.helper.active) fail('raid bosses only: the helper showed on a dungeon boss');
  }
  // a target switch with the debuffs hidden: your DoTs on the new target are none, and those on the old one come back
  {
    reset({ build: 'wrack_ds', race: 'orc', set: { auto: true, mode: 1, packs: 1, hideAuras: true } });
    lua(`math.randomseed(3); ARENA.newEnemies(); return ''`);
    step({ dt: 0.2 }); step({ dt: 0.1, pull: true }); step({ dt: 6 });
    const r = JSON.parse(lua(`local H = WLX.helper; local F = assert(H.F, 'no fight'); local had = F.dots.corruption ~= nil
      local m1, m2 = ARENA.mobs[1], ARENA.mobs[2]; ARENA.switchTo(m2); ARENA.step(0.2); local none = next(H.F.dots) == nil
      ARENA.switchTo(m1); ARENA.step(0.2); local back = H.F.dots.corruption ~= nil
      return WLX.jsonEncode({ had = had, none = none, back = back })`));
    if (!r.had || !r.none || !r.back) fail('target switch with hidden debuffs: ' + JSON.stringify(r));
  }
  const avg = (L, k) => L.reduce((a, x) => a + (x[k] || 0), 0) / Math.max(1, L.length);
  if (bad === before) console.log(`ok   trash, everywhere: dungeon group ${sum[1].length} runs ${avg(sum[1], 'dps').toFixed(0)} DPS, ${avg(sum[1], 'wasted').toFixed(1)} casts cut by a death, time to kill off by ${avg(sum[1], 'ttkError').toFixed(1)} s; alone ${sum[2].length} runs ${avg(sum[2], 'dps').toFixed(0)} DPS, ${avg(sum[2], 'wasted').toFixed(1)} cut, off by ${avg(sum[2], 'ttkError').toFixed(1)} s; no Bane of Doom on trash; dungeon boss: ${boss.join('; ')}; raid bosses only stays off there; DoTs follow a target switch`);
}
// What a real raid does. H: the helper, F: its fight, A: the practice boss; each line of `want` must be true.
{
  const before = bad;
  const J = code => { try { return JSON.parse(lua(`local H, A = WLX.helper, ARENA; local F, SP = H.F, WLX.SPELLS
    local function go(s) for _ = 1, math.floor(s * 10 + 0.5) do A.step(0.1) end; F = H.F end
    local function id(k) return SP[k].id end
    ${code}`)); } catch (e) { return { ran: false, error: e.message.split('\n')[0] }; } };
  const start = (build, set) => { reset({ build, race: 'orc', set: Object.assign({ auto: false, length: 150, raidDps: 3500 }, set || {}) }); step({ dt: 0.2 }); step({ dt: 0.1, pull: true }); };
  const yes = (name, r) => { const no = Object.keys(r).filter(k => r[k] === false); if (no.length) fail(name + ': not ' + no.join(', not ') + '  ' + JSON.stringify(r)); };
  const play = (n, watch) => { let s; for (let i = 0; i < n; i++) { s = JSON.parse(step({ dt: 0.5 })); if (s.helper.error) { fail(s.helper.error); break; } if (watch) watch(s); if (s.result && !s.combat) break; } return s; };

  // another Warlock's DoTs are not yours - also when the game does not say whose they are; your own stay
  start('wrack_ds', { others: true });
  yes('another Warlock on the boss', J(`go(1); local none = next(F.dots) == nil
    A.press('corruption'); go(0.4); local mine = math.abs((F.dots.corruption or 0) + F.t0 - A.boss.debuffs.corruption.expires) < 0.3
    A.boss.debuffs = {}; go(0.2); local gone = F.dots.corruption == nil
    local real = C_UnitAuras.GetAuraDataByIndex
    C_UnitAuras.GetAuraDataByIndex = function(u, i, f) local a = real(u, i, f); if a and u ~= 'player' then a.sourceUnit = nil end; return a end
    go(2); local unknownNone = F.dots.siphonLife == nil and F.dots.corruption == nil
    A.press('siphonLife'); go(0.4); local unknownMine = F.dots.siphonLife ~= nil and F.dots.corruption == nil
    A.boss.debuffs.coe = { name = SP.curseOfElements.name, id = id('curseOfElements'), expires = A.now + 100 }; go(0.2)
    return WLX.jsonEncode({ none = none, mine = mine, gone = gone, unknownNone = unknownNone, unknownMine = unknownMine, curseOfAnyone = (F.buffs.coe or 0) > 0 })`));
  start('wrack_ds', { others: true, auto: true, length: 60 });
  { const c = play(400).result.casts; if (!c.corruption || !c.siphonLife || !c.baneOfAgony) fail('another Warlock on the boss: your own DoTs were left out: ' + JSON.stringify(c)); }

  // a raid boss that lives longer than the Raid setup's fight length: never "0 s" while it has health, back from an add too
  for (const adds of [false, true]) {
    start('demo_pact_succ_sb', { auto: true, length: 150, setup: 45, adds });
    let low = 999, off = 0, n = 0, swaps = 0;
    const s = play(700, x => {
      const b = JSON.parse(lua(`local A, v = ARENA, WLX.helper.view; return WLX.jsonEncode({ add = A.boss.add == true, left = A.main.hp / (A.set.raidDps + 500), since = A.now - (A.main.targetedAt or A.now), ttk = v.ttk or -1, hp = A.main.hp / A.main.max })`));
      if (b.add) swaps++;
      if (!x.combat || b.add || b.hp < 0.1 || b.hp > 0.93 || b.ttk < 0) return;
      low = Math.min(low, b.ttk / b.left); off += Math.abs(b.ttk - b.left) / b.left; n++;
    });
    if (!s.result) fail('fight longer than set up: it never ended');
    if (low < 0.4 || off / n > 0.25 || (adds && !swaps)) fail(`fight longer than set up${adds ? ', with adds' : ''}: time to kill ${(100 * low).toFixed(0)}% of the real one at the lowest, off by ${(100 * off / n).toFixed(0)}% on average`);
  }
  start('wrack_ds', { length: 300, setup: 60 });
  yes('the boss stands still', J(`go(100); local before = H.view.ttk; A.set.raidDps = 0; go(25)
    return WLX.jsonEncode({ moving = before > 100, still = H.view.ttk > 60 and H.view.ttk < 1000, ttk = H.view.ttk })`));

  // your demon's mana: Life Tap for it only below two of its spells, with the real cost
  start('demo_pact_fire', { petMana: true });
  yes('Life Tap for the demon', J(`go(1); local cost = WLX.cfg.pets.imp.spell.cost
    local function tap(m, own) A.p.petMana = m; A.p.petCast = A.now + 99; H.readGame(H.ctx, F, A.now)
      local P = { t = 30, now = 30, rNow = 90, hpNow = 80, slope = -1, mana = own or 500, tapMana = 0, manaStart = 5000, dots = {}, cds = {}, buffs = {}, brandCharges = 0, shards = 3, lastSpend = 0,
        petMana = H.ctx.petCost and F.petMana, petMax = F.petMax, petManaPct = F.petManaPct }
      local S = H.newS(H.ctx, P); H.sync(S, P); local k = WLX.actionOf('lifeTapPet', H.ctx.build).pick(S); H.effects(H.ctx, P, 'lifeTap', 30); return k, P.petMana end
    local full, after = tap(2 * cost + 60); local low = tap(2 * cost - 60); local _, whole = tap(2 * cost + 60, H.ctx.stats.maxMana)   -- your own bar full: the demon gets its share all the same (sim v307)
    return WLX.jsonEncode({ cost = H.ctx.petCost == cost, full = full == nil, low = low == 'lifeTap', share = after > 2 * cost + 60, whole = whole == after })`));
  start('demo_pact_fire', { petMana: true, auto: true, length: 60 });
  { const r = play(400).result; if (!r || (r.casts.lifeTap || 0) > 6) fail('Life Tap for the demon: ' + (r ? r.casts.lifeTap + ' Life Taps in a minute' : 'the fight never ended')); }

  // a hit pushes the cast back, a channel ends sooner: what comes next moves with it
  start('destro_incin_succ');
  yes('cast pushed back', J(`go(1); A.press('immolate'); go(0.3); local c = A.p.cast; A.hit(); go(0.1)
    local moved = math.abs(F.cast.finish - c.finish) < 0.01; A.hit(); go(c.finish - A.now - 0.1); local still = H.view.wait > 0
    return WLX.jsonEncode({ moved = moved, still = still })`));
  start('wrack_ds');
  yes('channel hit', J(`go(1); A.press('wrack'); go(0.3); local c = A.p.channel; A.hit(); go(0.1)
    return WLX.jsonEncode({ sooner = math.abs(F.channel.finish - c.finish) < 0.01 })`));
  start('destro_incin_succ', { auto: true, pushback: true, length: 60 });
  { const s = play(400); if (!s.result) fail('pushback: the fight never ended'); }

  // new talents, gear or a level: read again out of combat, once, never in combat
  reset({ build: 'wrack_ds', race: 'orc', set: { auto: false, length: 150, raidDps: 3500 } }); step({ dt: 0.2 });
  yes('a respec', J(`go(3); local n, real = 0, WLX.doReadCharacter; WLX.doReadCharacter = function() n = n + 1; return real() end
    go(5); local quiet = n == 0; local old = H.ctx.title
    MOCK.talents = WLX.BUILD_BY_KEY.destro_incin_ds.talents; WLX.db.options.template = nil
    for _ = 1, 20 do MOCK.fire('PLAYER_TALENT_UPDATE'); MOCK.fire('TRAIT_CONFIG_UPDATED', 1) end
    go(4); local once, new = n == 1, (H.ctx.build.talents.conflagrate or 0) > 0
    MOCK.fire('PLAYER_EQUIPMENT_CHANGED', 13, false); go(2); local gear = n == 2
    MOCK.fire('PLAYER_LEVEL_UP', 60); go(2); local level = n == 3
    A.pull(); MOCK.fire('PLAYER_EQUIPMENT_CHANGED', 13, false); go(5); local fight = n == 3
    return WLX.jsonEncode({ quiet = quiet, once = once, new = new, gear = gear, level = level, notInCombat = fight, was = old })`));

  // a second on an add does not open the cooldowns that wait for Bane of Doom on the boss
  start('demo_pact_succ_sb', { auto: true, length: 115 }); play(16);
  yes('cooldowns after a look at an add', J(`local shut = not F.actOpen; A.addComes(2e5); go(8); A.set.auto = false; A.switchTo(A.main); go(1)
    return WLX.jsonEncode({ shut = shut, still = not F.actOpen, doom = F.dots.baneOfDoom ~= nil })`));

  // the boss is pulled out of trash that still fights: a new fight, with what is still true
  start('wrack_ds', { mode: 1 });
  yes('a boss pulled out of trash', J(`for _, m in ipairs(A.mobs) do m.hp, m.max = 9e9, 9e9 end; go(1); A.press('corruption'); go(100); A.press('baneOfAgony'); F.cds.deathCoil = nil
    A.p.mana = 1500; go(1.5); F.actOpen = true
    A.set.mode = 0; A.pack = nil; local trashMob = A.boss; A.boss = { id = 1, name = 'Boss', debuffs = {} }; A.resetBoss(); A.mobs = { A.boss }; A.main = A.boss
    MOCK.fire('PLAYER_TARGET_CHANGED'); go(0.2); A.press('corruption'); go(0.2); F.cds.racial = F.t + 60; F.cast = nil; local racial, dot = F.cds.racial + F.t0, F.dots.corruption + F.t0
    MOCK.fire('ENCOUNTER_START', 9999, 'Boss', 9, 40)
    local kept = math.abs(F.cds.racial + F.t0 - racial) < 0.01 and math.abs(F.dots.corruption + F.t0 - dot) < 0.01
    local mana = F.manaStart < 2000; local shut = not F.actOpen; go(1)
    return WLX.jsonEncode({ time = F.t0 > A.now - 1.5, kept = kept, stillThere = F.dots.corruption ~= nil, mana = mana, shut = shut, ttk = H.view.ttk > 100 })`));

  // a resisted Searing Pain gives no Decimation; one that lands does; Curse of Exhaustion is cast once
  start('demo_pact_fire');
  yes('Decimation', J(`A.boss.hp = 0.2 * A.boss.max; go(0.3); A.missNext = true; A.press('searingPain'); go(2); local resisted = F.buffs.decimation == nil
    A.C.stats.hitPct = 200; for _ = 1, 3 do A.press('searingPain'); go(2); if F.buffs.decimation then break end end
    return WLX.jsonEncode({ resisted = resisted, landed = F.buffs.decimation ~= nil })`));
  start('demo_pact_fire', { hideAuras: true });
  yes('Decimation, buffs hidden, the cast time shown', J(`C_Spell.GetSpellInfo = function(i) for k, s in pairs(SP) do if s.id == i then return { castTime = A.castTime(k) * 1000 } end end end
    A.boss.hp = 0.2 * A.boss.max; go(0.3); A.missNext = true; A.press('searingPain'); go(2); local resisted = F.buffs.decimation == nil
    A.C.stats.hitPct = 200; for _ = 1, 3 do A.press('searingPain'); go(2); if F.buffs.decimation then break end end
    return WLX.jsonEncode({ resisted = resisted, landed = F.buffs.decimation ~= nil })`));
  start('wrack_ds');
  yes('Curse of Exhaustion', J(`local C = H.ctx; C.build = WLX.copy(C.build); local s = SP.curseOfExhaustion
    C.tbl.curseOfExhaustion = { cost = s.cost, cast = 0, cd = 0, critPct = 0, critMult = 1 }
    C.rot = { 'curseOfExhaustion', 'wrack' }; C.acts = { WLX.actionOf('curseOfExhaustion', C.build), WLX.actionOf('wrack', C.build) }
    local P = { t = 20, now = 20, rNow = 100, hpNow = 90, slope = -1, mana = C.stats.maxMana, tapMana = 0, manaStart = C.stats.maxMana, dots = {}, cds = {}, buffs = {}, brandCharges = 0, shards = 3, lastSpend = 0 }
    local S = H.newS(C, P); local a = H.decide(C, P, S); H.effects(C, P, a, P.t); P.t = P.t + 1.5; local b = H.decide(C, P, S)
    P.t = P.t + s.duration; local c = H.decide(C, P, S)
    return WLX.jsonEncode({ first = a == 'curseOfExhaustion', once = b == 'wrack', again = c == 'curseOfExhaustion' })`));

  // Demonic Brand is over when the demon has spent its charges; the mana you start with is the one you have
  start('demo_pact_succ_sb');
  yes('Demonic Brand', J(`A.C.stats.hitPct = 200; for _ = 1, 4 do A.press('searingPain'); go(0.3); if A.boss.debuffs.brand then break end; go(1.5) end
    local on = F.buffs.brand ~= nil; A.boss.debuffs.brand = nil; go(0.2)
    return WLX.jsonEncode({ on = on, spent = F.buffs.brand == nil })`));
  reset({ build: 'wrack_ds', race: 'orc', set: { auto: false, length: 150, raidDps: 3500 } }); step({ dt: 0.2 });
  yes('mana at the start', J(`A.p.mana = 1000; go(0.2); A.pull(); go(0.2); return WLX.jsonEncode({ start = math.abs(F.manaStart - 1000) < 60 })`));
  if (bad === before) console.log('ok   in a real raid: another Warlock\'s DoTs, a fight longer than the Raid setup, adds, hits, the demon\'s mana, a respec, a boss pulled out of trash, resists, Curse of Exhaustion, Demonic Brand, mana at the start');
}
// ---- reading you again: another demon, dead, a short buff; a friend targeted; the guessed DPS; an encounter that never ends ----
{
  const before = bad;
  const J = code => { try { return JSON.parse(lua(`local W, H, A = WLX, WLX.helper, ARENA
    local function go(s) for _ = 1, math.floor(s * 10 + 0.5) do A.step(0.1) end end
    local function pet(k) MOCK.pet = k and A.PET_NPC[k] or nil; MOCK.fire('UNIT_PET', 'player') end
    local function sac(k) for i = #MOCK.auras, 1, -1 do for _, s in pairs(A.SAC_AURA) do if MOCK.auras[i] and MOCK.auras[i].spellId == s[1] then table.remove(MOCK.auras, i) end end end
      if k then MOCK.auras[#MOCK.auras + 1] = { name = A.SAC_AURA[k][2], spellId = A.SAC_AURA[k][1] } end end
    local function is(p, s) return W.char.pet == p and W.char.sacrifice == s end
    local dead = false; UnitIsDeadOrGhost = function() return dead end
    ${code}`)); } catch (e) { return { ran: false, error: e.message.split('\n')[0] }; } };
  const start = (build, set) => { reset({ build, race: 'orc', set: Object.assign({ auto: false, length: 150, raidDps: 3500 }, set || {}) }); step({ dt: 0.2 }); };
  const yes = (name, r) => { const no = Object.keys(r).filter(k => r[k] === false); if (no.length) fail(name + ': not ' + no.join(', not ') + '  ' + JSON.stringify(r)); };

  // after a wipe the demon is made again and sacrificed: quickly or slowly, with and without Demonic Pact
  for (const b of ['wrack_ds', 'destro_incin_ds']) for (const slow of [3, 25]) {
    start(b);
    yes(b + ', the demon sacrificed again after ' + slow + ' s', J(`go(3); local was = is(nil, 'imp') or W.char.sacrifice; local S = W.char.sacrifice; dead = true; sac(nil); go(5); local kept = is(nil, S); dead = false; go(3)
      MOCK.fire('PLAYER_EQUIPMENT_CHANGED', 16, false); go(3); local alive = is(nil, S)            -- a repair or a new weapon before that
      pet(S); go(${slow}); local out = ${slow} < 10 and is(nil, S) or ${slow} > 10 and is(S, nil); sac(S); pet(nil); go(3); local back = is(nil, S)
      A.pull(); go(1); return W.jsonEncode({ was = was ~= nil, kept = kept, alive = alive, out = out, back = back, bar = H.ctx.build.sacrifice == S and H.ctx.build.pet == nil })`));
  }
  start('demo_pact_succ_sb');
  yes('Demonic Pact', J(`go(3); local P, S = W.char.pet, W.char.sacrifice; local both = P ~= nil and S ~= nil and P ~= S
    pet(nil); go(20); local rides = is(P, S); MOCK.fire('PLAYER_EQUIPMENT_CHANGED', 1, false); go(3); local read = is(P, S); pet(P); go(20); local returns = is(P, S)
    sac(nil); pet(nil); go(3); pet(S); go(3); sac(S); pet(nil); go(3); local sacrificed = is(P, S); pet(P); go(20); local again = is(P, S)
    sac(nil); pet(nil); go(2); pet(P); go(20); local without = is(P, nil)
    return W.jsonEncode({ both = both, rides = rides, read = read, returns = returns, sacrificed = sacrificed, again = again, without = without })`));
  start('destro_incin_succ');
  yes('another demon', J(`go(3); local P = W.char.pet; pet(nil); go(20); local away = W.char.pet == P; pet('imp'); go(15); return W.jsonEncode({ away = away, imp = W.char.pet == 'imp' })`));

  // dead or a ghost: not read; alive: read
  start('wrack_ds');
  yes('dead after the fight', J(`go(3); A.pull(); go(2); MOCK.fire('PLAYER_EQUIPMENT_CHANGED', 16, false); go(1); local old, S = W.char, W.char.sacrifice; dead = true; sac(nil); A.combat = false; A.boss = nil; H.encounter = nil; MOCK.fire('PLAYER_REGEN_ENABLED'); go(20)
    local kept = W.char == old; dead = false; go(3); return W.jsonEncode({ kept = kept, later = W.char ~= old, sacrifice = W.char.sacrifice == S })`));

  // a trinket is still up after the fight: its spell power is not your gear's; hidden buffs: half a minute; never for ever
  const after = `go(3); local gear, g = W.char.gear.sp, GetSpellBonusDamage; A.pull(); go(2); MOCK.fire('PLAYER_EQUIPMENT_CHANGED', 13, false); go(1); local old = W.char
    GetSpellBonusDamage = function(s) return g(s) + 175 end
    local function calm() A.combat = false; A.boss = nil; H.encounter = nil; MOCK.fire('PLAYER_REGEN_ENABLED') end`;
  start('wrack_ds');
  yes('a trinket still up', J(`${after}; MOCK.auras[#MOCK.auras + 1] = { name = 'Ephemeral Power', spellId = 23271, expirationTime = A.now + 12 }; calm(); go(10); local waits = W.char == old
    table.remove(MOCK.auras); GetSpellBonusDamage = g; go(6); return W.jsonEncode({ waits = waits, read = W.char ~= old, sp = W.char.gear.sp == gear })`));
  start('wrack_ds');
  yes('buffs hidden', J(`${after}; local real = C_UnitAuras.GetAuraDataByIndex; C_UnitAuras.GetAuraDataByIndex = function(u, i, f) local a = real(u, i, f); if a and u == 'player' then a = W.copy(a); a.expirationTime = A.SECRET end; return a end
    calm(); go(20); local waits = W.char == old; go(15); return W.jsonEncode({ waits = waits, read = W.char ~= old })`));
  start('wrack_ds');
  yes('a short buff again and again', J(`${after}; local a = { name = 'Renew', spellId = 25315, expirationTime = A.now + 15 }; MOCK.auras[#MOCK.auras + 1] = a; calm()
    for _ = 1, 11 do go(10); a.expirationTime = A.now + 15 end; local waits = W.char == old; go(15); return W.jsonEncode({ waits = waits, read = W.char ~= old })`));

  // a friend targeted: the boss is followed through its own frame, with your DoTs on it
  start('destro_incin_succ');
  yes('a friend targeted', J(`A.pull(); A.C.stats.hitPct = 200; A.press('corruption'); go(2); local F = H.F; local had = F.dots.corruption ~= nil
    local can, guid, aura, boss, class = UnitCanAttack, UnitGUID, C_UnitAuras.GetAuraDataByIndex, UnitIsBossMob, UnitClassification
    UnitCanAttack = function(p, u) if u == 'target' then return false end; return can(p, u) end; UnitGUID = function(u) if u == 'target' then return 'Player-1-2' end; return guid(u) end
    C_UnitAuras.GetAuraDataByIndex = function(u, i, f) if u == 'target' then return nil end; return aura(u, i, f) end
    MOCK.fire('PLAYER_TARGET_CHANGED'); go(1); local unit, still = F.unit == 'boss1', F.dots.corruption ~= nil
    UnitCanAttack, UnitGUID, C_UnitAuras.GetAuraDataByIndex = can, guid, aura; MOCK.fire('PLAYER_TARGET_CHANGED'); go(1)
    return W.jsonEncode({ had = had, unit = unit, still = still, back = F.unit == 'target' and F.dots.corruption ~= nil })`));

  // your DPS in the sim is worked out again for other talents and another demon
  start('demo_pact_succ_sb');
  yes('the guessed DPS', J(`go(1); local function dps(k, v) local ch = W.char; if k then W.char = W.copy(ch); W.char[k] = v end; local d = H.dpsOf(H.context()); W.char = ch; return d end
    local t = W.copy(W.char.talents); t.ruin = nil; local a = dps(); local same = dps() == a; local c, b = dps('talents', t), dps('pet', nil)
    return W.jsonEncode({ same = same, demon = b ~= a, talents = c ~= a and c ~= b })`));

  // you left the raid while the others fight on: the bar goes, you are read again; a loading screen inside the raid ends nothing
  start('destro_incin_succ');
  yes('left the raid in a fight', J(`go(2); A.pull(); go(3); MOCK.fire('PLAYER_ENTERING_WORLD'); local inside = H.encounter ~= nil and H.F ~= nil
    A.combat = false; A.boss = nil; MOCK.fire('PLAYER_REGEN_ENABLED'); go(1); local on = H.encounter ~= nil; UnitExists = function() return false end; A.set.mode = 2; MOCK.fire('PLAYER_ENTERING_WORLD'); go(1)
    local old = W.char; local over = H.encounter == nil and H.F == nil and not H.view.active; MOCK.fire('PLAYER_EQUIPMENT_CHANGED', 13, false); go(4)
    return W.jsonEncode({ inside = inside, on = on, over = over, read = W.char ~= old })`));
  if (bad === before) console.log('ok   reading you again: the demon after a wipe, dead, a trinket still up, hidden buffs; a friend targeted; the guessed DPS; a raid left in the fight');
}
// ---- the look of the bar (Options): a saved one is there when the bar is made; fewer spells shown = fewer planned, the first the same
{
  const before = bad;
  for (const n of [1, 2, 3]) {
    reset({ build: 'destro_incin_succ', race: 'orc', set: { auto: true, length: 60, raidDps: 3500 } });
    const r = JSON.parse(lua(`local W, H, A = WLX, WLX.helper, ARENA; local o = W.db.options; assert(not WarlockSimHelperBar, 'made too early')
      o.helperSize, o.helperClear, o.helperSpells, o.helperPos = 150, 20, ${n}, { 'BOTTOMLEFT', 300, 210 }
      A.step(0.2); A.pull(); local most, same, looks = 0, 0, 0
      for i = 1, 200 do A.step(0.2); if H.F and A.combat then local now = GetTime(); local few = H.plan(now); most = math.max(most, #few.keys)
        o.helperSpells = 3; local all = H.plan(now); o.helperSpells = ${n}; looks = looks + 1; if few.keys[1] == all.keys[1] then same = same + 1 end end end
      local b = WarlockSimHelperBar; local q = b.points[1]
      return W.jsonEncode({ most = most, looks = looks, same = same, scale = b.scale, alpha = b.alpha, x = q[4] * b.scale, y = q[5] * b.scale, error = H.lastError and tostring(H.lastError) or nil })`));
    if (r.most !== n || r.looks < 100 || r.same !== r.looks || r.scale !== 1.5 || Math.abs(r.alpha - 0.8) > 1e-9 || Math.abs(r.x - 300) > 1e-6 || Math.abs(r.y - 210) > 1e-6 || r.error) fail('the look of the bar, ' + n + ' spells: ' + JSON.stringify(r));
  }
  if (bad === before) console.log('ok   the look of the bar: as saved when it is made; 1, 2 or 3 spells planned, the first is the same');
}
console.log(bad ? 'FAIL: ' + bad + ' problems' : 'OK: the helper played ' + (builds.length * 2 + trashRuns) + ' fights without a problem');
process.exit(bad ? 1 : 0);
