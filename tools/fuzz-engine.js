// Random characters (talents, priority, own rules, ranks, timeline, gear, buffs, fight settings) played in the DPS sim's own
// engine (JavaScript) and in the addon's engine (Lua): every number must be the same. tools/check-engine.js plays chosen
// scenes; this one finds combinations nobody thought of.
//   node tools/fuzz-engine.js             45 seconds, seed 1
//   node tools/fuzz-engine.js 120 7       120 seconds, seed 7 (another seed: other characters)
//   node tools/fuzz-engine.js 0 7 123     only character 123 of seed 7, printed whole (what a difference tells you to run)
// The same seed always makes the same characters; how many are played depends on the time. Each plays fights 0, 1 and 0 again
// with one run table (runSetup in Sim.lua), so a fight that changes what the fights of a run share shows up as well.
// Ends with exit code 1 when something differs. Not part of tools/check-all.js.
const fs = require('fs'), path = require('path'), os = require('os');
const SIM = require('./sim-dir.js').simDir();               // the sim at the commit the addon is at
const { toLua } = require('./lua-ser.js');
const { newLua } = require('./lua-host.js');
try { os.setPriority(os.constants.priority.PRIORITY_LOW); } catch (e) { /* not allowed: run as is */ }

const SECS = process.argv[2] !== undefined ? +process.argv[2] : 45, SEED = parseInt(process.argv[3], 10) || 1;
const ONLY = process.argv[4] !== undefined ? parseInt(process.argv[4], 10) : null, FIGHTS = [0, 1, 0], MAX_BAD = 5;
const WL = require(path.join(SIM, 'tools', 'load-wl.js')).load(SIM, ['tests/retired-builds.js', 'app/gear-builder.js'].filter(f => fs.existsSync(path.join(SIM, f))));
if (!WL.ITEMS) WL.ITEMS = {};
const host = newLua();
host.loadAddon(['Data.lua', 'Engine.lua', 'Sim.lua', 'Codes.lua']);
host.run(fs.readFileSync(path.join(__dirname, 'check-engine.lua'), 'utf8'), '@check-engine.lua');

// ---- dice: character n of a seed has its own, so it can be made again alone ----
let dice = 0;
const rnd = () => { dice = (dice + 0x6D2B79F5) | 0; let t = Math.imul(dice ^ dice >>> 15, 1 | dice); t = t + Math.imul(t ^ t >>> 7, 61 | t) ^ t; return ((t ^ t >>> 14) >>> 0) / 4294967296; };
const int = (a, b) => a + Math.floor(rnd() * (b - a + 1)), pick = l => l[int(0, l.length - 1)], chance = p => rnd() < p;
const copy = o => JSON.parse(JSON.stringify(o));
const setPath = (o, p, v) => { const k = p.split('.'); let x = o; for (let i = 0; i < k.length - 1; i++) x = x[k[i]] = x[k[i]] || {}; x[k[k.length - 1]] = v; };

// ---- a character ----
const PETS = ['imp', 'succubus', 'felhunter', 'voidwalker'], BUILDS = WL.BUILDS.concat(WL.RETIRED_BUILDS || []);
const isFiller = k => WL.ACTIONS[k].filler, ACTS = Object.keys(WL.ACTIONS);
const FILLERS = ACTS.filter(isFiller), OTHERS = ACTS.filter(k => !isFiller(k));
function talents() {                                        // 51 points by the rules of the trees, each tree more or less liked
  const t = {}, like = {};
  let left = 51;
  Object.keys(WL.TREES).forEach(k => { like[k] = pick([0.05, 1, 1, 3]); });
  for (let g = 0; g < 6000 && left > 0; g++) {
    const c = pick(WL.TALENTS);
    if (rnd() > like[c.tree] / 3 || (t[c.key] || 0) >= c.ranks || (c.req && (t[c.req] || 0) < c.reqQty)) continue;
    if (WL.TALENTS.reduce((n, x) => n + (x.tree === c.tree && x.row < c.row ? t[x.key] || 0 : 0), 0) < c.row * 5) continue;
    t[c.key] = (t[c.key] || 0) + 1; left--;
  }
  return t;
}
const CAST_OF = WL.RULE_SPELLS;                             // also spells the build does not have (sim v288: their plain cast time)
function condition(depth) {
  const op = pick(WL.RULE_OPS), sec = () => pick([0, 0, int(1, 30), int(1, 90), rnd() * 20]);
  const t = pick(['all', 'any', 'not', 'dot', 'dot', 'aura', 'cd', 'fight', 'fight', 'mana', 'shards', 'known', 'refresh', 'paysOff', 'check', 'talent', 'pet', 'setting', 'manaNeed', 'freeMana', 'fsr', 'minDot', 'brand', 'petHp', 'var']);
  switch (t) {
    case 'all': case 'any': return depth > 2 ? { t: 'mana', op, v: int(1, 100) } : { t, c: [condition(depth + 1), condition(depth + 1)] };
    case 'not': return depth > 2 ? { t: 'pet' } : { t, c: condition(depth + 1) };
    case 'dot': return { t, spell: pick(WL.RULE_DOTS), op, v: chance(0.1) ? { cast: pick(CAST_OF) } : sec() };
    case 'aura': return { t, aura: pick(WL.RULE_AURAS)[0], op, v: sec() };
    case 'cd': return { t, spell: pick(WL.RULE_SPELLS), op, v: sec() };
    case 'fight': return { t, what: pick(['remaining', 'elapsed', 'bossHp']), op, v: chance(0.1) ? { exec: 1 } : chance(0.1) ? { cast: pick(CAST_OF) } : int(0, 120) };
    case 'known': return { t, spell: pick(WL.RULE_SPELLS) };
    case 'refresh': case 'paysOff': return { t, spell: pick(WL.RULE_DOTS) };
    case 'check': return { t, act: pick(Object.keys(WL.APL_CHECKS)) };
    case 'talent': return { t, talent: pick(WL.TALENTS).key, op: '>=', v: 1 };
    case 'setting': return { t, key: 'coe' };
    case 'var': return { t, name: 'V' };
    case 'pet': case 'manaNeed': case 'freeMana': return { t };
    default: return { t, op, v: sec() };                    // mana, shards, brand, petHp, minDot, fsr
  }
}
let ruleAt = 0;                                             // own rules go through WL.RULE_SPELLS in turn: every spell comes up
function makeBuild(n) {
  let b;
  if (chance(0.5)) {                                        // a ready build, perhaps with other talents or a few more actions
    b = copy(pick(BUILDS));
    if (chance(0.3)) b.talents = talents();
    else if (chance(0.4)) for (let i = 0; i < 4; i++) { const t = pick(WL.TALENTS); if (chance(0.3)) delete b.talents[t.key]; else b.talents[t.key] = int(1, t.ranks); }
    if (chance(0.4)) for (let i = 0; i < 3; i++) { const k = pick(OTHERS); if (b.rotation.indexOf(k) < 0) b.rotation.splice(int(0, b.rotation.length - 1), 0, k); }
    if (chance(0.3)) { if (chance(0.5)) { b.pet = pick(PETS); b.sacrifice = null; } else { b.sacrifice = pick(PETS); if (chance(0.5)) b.pet = null; } }
  } else {
    const acts = OTHERS.filter(() => chance(0.35)).map(k => [rnd(), k]).sort((x, y) => x[0] - y[0]).map(x => x[1]);
    b = { key: 'fuzz', short: 'fuzz', name: 'fuzz', talents: talents(), pet: pick([null].concat(PETS)), sacrifice: null, oil: pick(['none', 'spellstone', 'firestone']), rotation: acts.concat([pick(FILLERS)]) };
    if (b.talents.demonicSacrifice && chance(0.6)) { b.sacrifice = pick(PETS); if (!b.talents.demonicPact || b.sacrifice === b.pet) b.pet = null; }
  }
  if (!b.pet) b.pet = null;
  if (!b.talents.demonicSacrifice) b.sacrifice = null;
  if (chance(0.45)) {
    b.rules = b.rules || [];
    for (let i = int(1, 3); i > 0; i--) {
      const r = { spell: WL.RULE_SPELLS[(SEED + n + ruleAt++) % WL.RULE_SPELLS.length] };
      if (chance(0.85)) r.when = condition(0);
      if (chance(0.15)) r.recastTick = int(1, 4);
      b.rules.push(r); b.rotation.splice(int(0, b.rotation.length - 1), 0, 'rule:' + (b.rules.length - 1));
    }
  }
  if (chance(0.2)) { const k = pick(b.rotation.filter(a => WL.ACTIONS[a])); b.actWhen = Object.assign({}, b.actWhen); b.actWhen[k] = condition(0); }
  if (chance(0.08)) { const k = pick(b.rotation.filter(a => WL.ACTIONS[a] && WL.ACTIONS[a].filler).concat(b.rotation.filter(a => WL.ACTIONS[a]).slice(-1))), c = { t: 'check', act: 'deathCoilFinisher' }; b.actWhen = Object.assign({}, b.actWhen); b.actWhen[k] = pick([c, { t: 'not', c }, { t: 'any', c: [c, condition(1)] }]); }   // sim v288: a filler that asks for the check that asks for the filler
  if (JSON.stringify([b.rules, b.actWhen]).indexOf('"var"') >= 0) b.vars = Object.assign({}, b.vars, { V: { cond: { t: 'fight', what: 'elapsed', op: '>', v: 20 } } });
  if (chance(0.15)) { const i = int(0, b.rotation.length - 1), j = int(i, b.rotation.length - 1); b.groups = Object.assign({}, b.groups, { G: b.rotation.slice(i, j) }); b.rotation.splice(i, j - i, 'group:G'); }
  if (chance(0.3)) b.rotation.forEach(k => { const A = WL.ACTIONS[k]; if (A && A.params) { b.params = b.params || {}; b.params[k] = {}; A.params.forEach(p => { b.params[k][p.key] = int(Math.ceil(p.min), Math.min(p.max, 20 + Math.ceil(p.min))); }); } });
  if (chance(0.2)) {
    b.ranks = {};
    for (let i = 0; i < 3; i++) { const k = pick(Object.keys(WL.SPELL_RANKS)); b.ranks[k] = pick(WL.SPELL_RANKS[k]).rank; }
    if (chance(0.4)) b.ranks.nightfall = pick(WL.SPELL_RANKS.shadowBolt).rank;
  }
  if (chance(0.12)) { let t = 0; b.timeline = []; for (let i = int(1, 8); i > 0; i--) { b.timeline.push({ t, k: pick(WL.TIMELINE_SPELLS) }); t += pick([0, 1.5, 3, rnd() * 20]); } }
  return b;
}
const TRINKETS = Object.keys(WL.TRINKET_FX), ITEMS = Object.keys(WL.ITEM_FX), ENCHANTS = Object.keys(WL.ENCHANT_FX), SETS = Object.keys(WL.SET_FX);
const SET_SLOTS = ['head', 'shoulder', 'chest', 'hands', 'legs', 'feet', 'waist', 'wrist'];
const CD_ROWS = ['racial', 'pi', 'potion', 'rune', 'trinket1', 'trinket2', 'petSwap', 'amplifyCurse', 'sapper', 'explosive', 'arcaniteDragonling', 'majorSpellblasting'];
const PULLS = {                                             // each: a value now and then, else the default
  'fight.duration': () => pick([int(5, 60), int(60, 240), int(60, 240), int(240, 480)]), 'fight.durationVarMode': () => pick(['sec', 'pct']), 'fight.durationVarSec': () => int(0, 30), 'fight.durationVarPct': () => int(0, 25),
  'fight.seed': () => int(1, 1e6), 'fight.executePct': () => pick([0, 20, 35, 100]), 'fight.latencyMs': () => pick([50, 137, 400]), 'fight.channelEndDelayMs': () => pick([0, 300, 500]), 'fight.clipReaction': () => false,
  'fight.travelMs': () => pick([200, 700]), 'fight.distance': () => pick([5, 10, 20, 28, 31, 36, 41]), 'fight.precast': () => pick(WL.PRECAST_SPELLS), 'fight.moveEvery': () => int(10, 40), 'fight.moveDuration': () => int(1, 6),
  'fight.hitEvery': () => pick([1.5, int(2, 12)]), 'fight.lifeTapWhileMoving': () => true, 'fight.targets': () => pick([2, 3]), 'fight.multiDot': () => true, 'fight.soulHarvestEvery': () => int(10, 60), 'fight.healAmount': () => pick([0, 200, 3000]),
  'fight.healEvery': () => int(3, 30), 'fight.leechFactor': () => pick([0, 0.5, 2]), 'fight.demonArmor': () => false, 'fight.fireShield': () => true, 'fight.tankHitEvery': () => int(1, 5), 'fight.petDmgTaken': () => pick([30, 120, 400]),
  'fight.petResummon': () => false, 'fight.petTaunt': () => true, 'fight.petSacrificeBelow': () => pick([20, 60]), 'fight.petTaintedBlood': () => true, 'fight.petSpellLock': () => true, 'fight.petDevourPerMin': () => pick([2, 6]), 'fight.petSoothingKiss': () => true,
  'fight.bossType': () => pick(WL.BOSS_TYPES).key, 'fight.zone': () => pick(WL.ZONE_TYPES).key, 'fight.timeOfDay': () => 'night',
  'options.useCurseOfElements': () => chance(0.5), 'options.activesPolicy': () => pick(['pull', 'doom', 'execute']), 'options.activesAmpLeft': () => pick([0, 8, 30]), 'options.bookRanks': () => true, 'options.includePetDamage': () => false,
  'options.dotEndCheck': () => false, 'options.activesRacialSplit': () => true, 'options.cheat': () => ({ hit: { corruption: true, 'pet:melee': true }, crit: { shadowBolt: true, 'pet:firebolt': true } }),
  'combat.targetResist.shadow': () => pick([20, 75, 150, 300]), 'combat.targetResist.fire': () => pick([20, 75, 150, 300]), 'combat.levelResist.on': () => chance(0.5), 'combat.casterLevel': () => int(40, 60), 'combat.resistModel': () => 'classic', 'combat.fsrSeconds': () => pick([0, 3]),
  'gear.sp': () => int(0, 1000), 'gear.shadowSp': () => int(0, 120), 'gear.fireSp': () => int(0, 120), 'gear.hitPct': () => pick([0, rnd() * 17, 17, 25]), 'gear.critPct': () => pick([rnd() * 30, 95]), 'gear.critIncludesAll': () => true, 'gear.hastePct': () => pick([rnd() * 20, 60]),
  'gear.pierce': () => int(1, 120), 'gear.spellPen': () => int(1, 80), 'gear.int': () => int(-60, 350), 'gear.spi': () => int(-60, 250), 'gear.sta': () => int(-60, 500), 'gear.mp5': () => int(0, 60),
  'petCrit.fromOwner': () => true, 'petSchoolSp': () => false, 'petSpPct': () => pick([0, 50, 150]), 'itemSummons': () => true, 'professions.engineering': () => true,
};
function makeSettings() {                                   // [path, value] changes to the default settings
  const patch = [], often = pick([0.05, 0.15, 0.35]), buffs = pick([0.1, 0.4, 0.9]), D = WL.DEFAULT_CONFIG;
  Object.keys(PULLS).forEach(k => { if (chance(often)) patch.push([k, PULLS[k]()]); });
  Object.keys(D.buffs).forEach(k => patch.push(['buffs.' + k + '.on', chance(buffs)]));
  Object.keys(D.debuffs).forEach(k => patch.push(['debuffs.' + k + '.on', chance(buffs)]));
  Object.keys(D.consumables).forEach(k => patch.push(['consumables.' + k + '.on', chance(buffs * 0.5)]));
  if (chance(0.3)) patch.push(['buffs.innervate.count', int(1, 4)], ['buffs.powerInfusion.count', int(1, 3)]);
  if (chance(0.6)) {
    const slots = {}, enchants = {}, use = {};
    if (chance(0.7)) slots.trinket1 = { id: +pick(TRINKETS) };
    if (chance(0.7)) slots.trinket2 = { id: +pick(TRINKETS) };
    for (let i = int(0, 4); i > 0; i--) { const id = pick(ITEMS), s = WL.ITEM_FX[id].slot; slots[s === 'finger' ? pick(['finger1', 'finger2']) : s] = { id: +id }; }
    if (chance(0.5)) WL.SET_FX[pick(SETS)].pieces.slice(0, int(1, 8)).forEach((id, i) => { slots[SET_SLOTS[i]] = { id }; });
    if (chance(0.5)) enchants.mainHand = { id: +pick(ENCHANTS) };
    ['trinket1', 'trinket2', 'offHand', 'mainHand', 'head', 'chest', 'back'].forEach(s => { if (chance(0.4)) use[s] = pick(['ready', 'execute', 'never', 'cds']); });
    patch.push(['gearBuilder', { on: true, slots, enchants }], ['options.trinketUse', use]);
  }
  if (chance(0.15)) {
    const tl = {};
    CD_ROWS.forEach(k => { if (chance(0.4)) tl[k] = [pick([0, 10, 45.5, 'exec', 'doom']), pick([60, 130, 'exec'])]; });
    patch.push(['options.activesPolicy', 'custom'], ['options.activesTimeline', tl]);
  }
  return patch;
}

// ---- the comparison ----
const near = (a, b) => a === b || (typeof a === 'number' && typeof b === 'number' && Math.abs(a - b) <= 1e-9 * Math.max(1, Math.abs(a), Math.abs(b)));
const nul = x => x == null || x !== x ? null : x;           // not there and "not a number" are written the same way
const PH = ['max', 'min', 'end', 'taken', 'link', 'energies', 'funnel', 'devour', 'deaths', 'sacrifices', 'resummons', 'deadTime', 'absorbed', 'pushShielded', 'threat', 'firstDeath'];
function compare(diffs, at, r, o) {
  const cmp = (k, a, b) => { if (!near(nul(a), nul(b))) diffs.push(at + ' ' + k + ': sim ' + a + ' addon ' + b); };
  ['total', 'endMana', 'minMana', 'lifeTaps', 'threat', 'idle', 'clipped', 'exDmg', 'pushbacks', 'chanEnds', 'chanDelay', 'chanPushEnds', 'chanRecasts', 'petRegen'].forEach(k => cmp(k, r[k], o[k]));
  cmp('health.min', r.health.min, o.healthMin); cmp('health.end', r.health.end, o.healthEnd); cmp('health.regen', r.health.regen, o.healthRegen); cmp('health.leech', r.health.leech, o.healthLeech); cmp('health.healed', r.health.healed, o.healthHealed);
  const p = r.petHealth || {}, cc = r.cc || {};
  PH.map(k => p[k]).concat([r.health.funnel, r.harvestCasts, r.harvests, r.manaFromHarvest, r.manaFromSpirit, cc.dazes, cc.stuns, cc.stunImmune, r.fireShieldCasts, r.petOomTime]).forEach((x, i) => cmp('v248 #' + i, x, o.v248[i]));
  Object.keys(Object.assign({}, r.bySpell, o.rows)).forEach(k => {
    const x = r.bySpell[k] || { casts: 0, dmg: 0, misses: 0, crits: 0, tickCrits: 0, castTime: 0 }, y = o.rows[k] || [0, 0, 0, 0, 0];
    [x.casts, x.dmg, x.misses, x.crits + x.tickCrits, x.castTime].forEach((v, i) => cmp(k + ['.casts', '.dmg', '.misses', '.crits', '.castTime'][i], v, y[i]));
  });
}
const attempt = f => { try { return { v: f() }; } catch (e) { return { err: String(e && e.message || e).slice(0, 200) }; } };
const askLua = code => JSON.parse(host.eval(code).replace(/-?nan(\([a-z]*\))?/gi, 'null'));

const seenRows = {}, ruleSpells = {};
let chars = 0, fights = 0, refused = 0, bad = 0;
const refusals = {}, t0 = Date.now();
for (let n = ONLY !== null ? ONLY : 0; ONLY !== null ? n === ONLY : Date.now() - t0 < SECS * 1000 && bad < MAX_BAD; n++) {
  dice = (Math.imul(SEED, 0x9E3779B1) ^ Math.imul(n + 1, 0x85EBCA6B)) | 0; ruleAt = 0;
  const b = makeBuild(n), patch = makeSettings(), race = pick(WL.RACE_KEYS.concat(['none'])), diffs = [];
  const cfg = copy(WL.DEFAULT_CONFIG);
  patch.forEach(p => setPath(cfg, p[0], copy(p[1])));
  host.run('CHK.setScene(' + toLua(patch) + ')'); host.run('CHK.setBuild(' + toLua(b) + ')');
  chars++;
  if (ONLY !== null) console.log(JSON.stringify({ race, build: b, settings: patch.filter(p => !/^(buffs|debuffs|consumables)\..*\.on$/.test(p[0])), on: patch.filter(p => /\.on$/.test(p[0]) && p[1] === true).map(p => p[0].slice(0, -3)) }, null, 1));
  const c = attempt(() => { const stats = WL.computeStats(b, race, cfg); return { stats, table: WL.buildSpellTable(b, stats, cfg) }; });
  const lt = attempt(() => askLua('return CHK.table("' + race + '")'));
  if (!c.err && !lt.err) {
    Object.keys(lt.v.stats).forEach(k => { if (!near(nul(c.v.stats[k]), lt.v.stats[k])) diffs.push('stats ' + k + ': sim ' + c.v.stats[k] + ' addon ' + lt.v.stats[k]); });
    Object.keys(Object.assign({}, c.v.table, lt.v.table)).forEach(k => { const x = c.v.table[k] || {}, y = lt.v.table[k] || {}; Object.keys(y).concat(c.v.table[k] && lt.v.table[k] ? [] : ['cost']).forEach(f => { if (!near(nul(x[f]), nul(y[f]))) diffs.push('spell table ' + k + '.' + f + ': sim ' + x[f] + ' addon ' + y[f]); }); });
  } else if (!c.err !== !lt.err) diffs.push('error: sim ' + c.err + ' / addon ' + lt.err);
  let both = c.err && lt.err;
  if (!c.err && !lt.err) for (const i of FIGHTS) {
    const fp = WL.fightParams(cfg, i);
    const r = attempt(() => WL.simulateOnce(b, race, cfg, { stats: c.v.stats, table: c.v.table, seed: fp.seed, duration: fp.duration, log: false }));
    const o = attempt(() => askLua('return CHK.fight("' + race + '", ' + i + ')'));
    if (r.err && o.err) { both = r.err; break; }             // a build both refuse: nothing to compare
    if (r.err || o.err) { diffs.push('fight ' + i + ' error: sim ' + r.err + ' / addon ' + o.err); break; }
    fights++;
    compare(diffs, 'fight ' + i, r.v, o.v);
    Object.keys(r.v.bySpell).forEach(k => { seenRows[k] = 1; });
    if (diffs.length) break;
  }
  if (both) { refused++; refusals[both] = (refusals[both] || []).concat(n); continue; }
  if (!diffs.length && host.eval('return CHK.runChanged("' + race + '")')) diffs.push('a fight changed the table the fights of a run share (runSetup)');
  (b.rules || []).forEach((r, i) => { if (WL.expandGroups(b).indexOf('rule:' + i) >= 0) ruleSpells[r.spell] = 1; });
  if (diffs.length) {
    bad++;
    console.log('DIFFERS: seed ' + SEED + ', character ' + n + ' (' + b.key + ', ' + race + ')\n    ' + diffs.slice(0, 8).join('\n    ') + '\n    again, printed whole: node tools/fuzz-engine.js 0 ' + SEED + ' ' + n);
  }
}
console.log(chars + ' random characters (seed ' + SEED + '), ' + fights + ' fights compared in ' + ((Date.now() - t0) / 1000).toFixed(1) + ' s; ' + Object.keys(seenRows).length + ' kinds of damage rows, own rules with ' + Object.keys(ruleSpells).length + ' of ' + WL.RULE_SPELLS.length + ' spells');
if (refused) console.log(refused + ' characters not played, both engines stop with an error: ' + Object.keys(refusals).map(k => k + ' (' + refusals[k].slice(0, 5).join(', ') + ')').join('; '));
if (bad) { console.log('FAIL: ' + bad + ' characters differ'); process.exit(1); }
console.log('OK: the addon\'s engine and the sim\'s engine agree');
process.exit(0);
