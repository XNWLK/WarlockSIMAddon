// Checks that settings codes and build codes go both ways between the sim's page (JavaScript) and the addon (Lua).
//   node tools/check-codes.js
const path = require('path'), assert = require('assert');
const ROOT = path.join(__dirname, '..');
const SIM = require('./sim-dir.js').simDir();               // the sim at the commit the addon is at
const WL = require(path.join(SIM, 'tools', 'load-wl.js')).load(SIM, ['engine/settings-code.js', 'tests/retired-builds.js']);
const { newLua } = require('./lua-host.js');
{ // the page's btoa / atob (a browser has them; the sim's engine runs here in a context of its own)
  const g = WL.validateBuild.constructor('return this')();
  g.btoa = x => Buffer.from(x, 'binary').toString('base64'); g.atob = x => Buffer.from(x, 'base64').toString('binary');
}
const host = newLua();
host.loadAddon(['Data.lua', 'Engine.lua', 'Sim.lua', 'Codes.lua']);
const b64 = s => Buffer.from(s, 'utf8').toString('base64'), unb64 = s => Buffer.from(s, 'base64').toString('utf8');
const q = s => JSON.stringify(s);
const norm = o => JSON.parse(JSON.stringify(o));
let n = 0;

// settings: page -> addon -> page
const variants = [c => {}, c => { Object.keys(c.buffs).forEach(k => { c.buffs[k].on = !c.buffs[k].on; }); c.gear.sp = 812.5; c.fight.precast = 'soulFire'; c.professions.engineering = true; },
  c => { Object.keys(c.buffs).forEach(k => { c.buffs[k].on = false; }); Object.keys(c.debuffs).forEach(k => { c.debuffs[k].on = false; }); Object.keys(c.consumables).forEach(k => { c.consumables[k].on = false; });
         c.options.activesPolicy = 'custom'; c.options.activesTimeline = { racial: [10, 'exec'], pi: ['doom'] }; c.combat.targetResist.fire = 15; c.combat.levelResist.on = false; c.petSpPct = 12.5; c.fight.seed = 4000000000; },
  c => { c.buffs.innervate.on = true; c.buffs.innervate.count = 3; c.buffs.powerInfusion.on = true; c.buffs.powerInfusion.count = 2; c.buffs.atieshWarlock.on = true; c.options.weightStats = ['sp', 'spi', 'mp5']; c.options.weightPrecision = 2; },
  c => { c.options.cheat = { hit: { shadowBolt: true, 'pet:melee': true }, crit: { immolate: true } }; c.options.trinketUse = { trinket1: 'ready', trinket2: 'never' }; c.buffs.darkInspiration.on = true; c.buffs.headmastersCharge.on = true; c.combat.revelationChancePct = 25; }];   // sim v263: Headmaster's Charge (party member)
variants.forEach((v, i) => {
  const cfg = norm(WL.DEFAULT_CONFIG); v(cfg);
  const snap = norm(WL.settingsSnapshot(cfg));
  const code = 'WFS1:' + b64(JSON.stringify(snap));
  const back = host.eval('local o, err = WLX.decodeSettings(' + q(code) + '); if not o then return "ERR " .. err end; local c = WLX.copy(WLX.DEFAULT_CONFIG); local u = WLX.applySettings(c, o); return WLX.encodeSettings(c) .. "|" .. #u');
  assert(back.indexOf('ERR') !== 0, back);
  const [code2, unknown] = back.split('|');
  assert.strictEqual(unknown, '0', 'unknown settings: ' + unknown);
  const snap2 = JSON.parse(unb64(code2.slice(5)));
  assert.deepStrictEqual(snap2, snap, 'settings variant ' + i);
  // a code without cheat mode switches it off (as on the page)
  const off = host.eval('local o = WLX.decodeSettings(' + q(code) + '); o.options.cheat = nil; local c = WLX.copy(WLX.DEFAULT_CONFIG); c.options.cheat = { hit = { shadowBolt = true }, crit = {} }; WLX.applySettings(c, o); return tostring(next(c.options.cheat.hit))');
  assert.strictEqual(off, 'nil', 'cheat mode off after a code without it');
  // and the page applies what the addon wrote
  const c3 = norm(WL.DEFAULT_CONFIG); assert.strictEqual(WL.applySettings(c3, snap2).length, 0);
  assert.deepStrictEqual(norm(WL.settingsSnapshot(c3)), snap);
  n++;
});

// sim v228: a website code with a single stone for every build (Major Firestone) and Hot Smoked Bass reads in the addon
// with the same keys, picks the same stone for every build as the page does, and the addon's code reads back on the page
{
  const cfg = norm(WL.DEFAULT_CONFIG);
  Object.keys(cfg.consumables).forEach(k => { const c = cfg.consumables[k]; if (c.group === 'stone' || c.group === 'food') c.on = false; });
  cfg.consumables.majorFirestone.on = true; cfg.consumables.hotSmokedBass.on = true;
  const snap = norm(WL.settingsSnapshot(cfg));
  assert(snap.cons.indexOf('majorFirestone') >= 0 && snap.cons.indexOf('hotSmokedBass') >= 0 && snap.cons.indexOf('buildOil') < 0, 'page code: ' + snap.cons);
  const code = 'WFS1:' + b64(JSON.stringify(snap));
  const back = host.eval('local o = WLX.decodeSettings(' + q(code) + '); local c = WLX.copy(WLX.DEFAULT_CONFIG); local u = WLX.applySettings(c, o); local ks = {}; ' +
    'for i = 1, #WLX.BUILDS do ks[i] = WLX.stoneKey(WLX.BUILDS[i], c) end; local act = {}; for _, x in ipairs(WLX.activeConsumables(c)) do if x.group == "stone" or x.group == "food" then act[#act + 1] = x.key end end; ' +
    'return #u .. "|" .. table.concat(ks, ",") .. "|" .. table.concat(act, ",") .. "|" .. WLX.encodeSettings(c)');
  const [unknown, ks, act, code2] = back.split('|');
  assert.strictEqual(unknown, '0', 'unknown settings');
  assert.strictEqual(ks, WL.BUILDS.map(b => WL.stoneKey(b, cfg)).join(','), 'the stone each build gets');
  assert(ks.split(',').every(k => k === 'firestone'), 'Major Firestone for every build: ' + ks);
  assert.strictEqual(act, 'hotSmokedBass,majorFirestone', 'active food and stone');
  const snap2 = JSON.parse(unb64(code2.slice(5)));
  assert.deepStrictEqual(snap2, snap, 'stone / food code back');
  const c3 = norm(WL.DEFAULT_CONFIG); assert.strictEqual(WL.applySettings(c3, snap2).length, 0);
  assert.deepStrictEqual(norm(WL.settingsSnapshot(c3)), snap);
  // auto (the build's own stone), Major Spellstone, no stone: the same stone per build in both
  [['buildOil'], ['majorSpellstone'], []].forEach(on => {
    const c = norm(WL.DEFAULT_CONFIG);
    Object.keys(c.consumables).forEach(k => { if (c.consumables[k].group === 'stone') c.consumables[k].on = on.indexOf(k) >= 0; });
    const cd = 'WFS1:' + b64(JSON.stringify(norm(WL.settingsSnapshot(c))));
    const got = host.eval('local o = WLX.decodeSettings(' + q(cd) + '); local c = WLX.copy(WLX.DEFAULT_CONFIG); WLX.applySettings(c, o); local ks = {}; for i = 1, #WLX.BUILDS do ks[i] = WLX.stoneKey(WLX.BUILDS[i], c) end; return table.concat(ks, ",")');
    assert.strictEqual(got, WL.BUILDS.map(b => WL.stoneKey(b, c)).join(','), 'stones with ' + (on[0] || 'no stone'));
  });
  assert.strictEqual(host.eval('return WLX.stoneKey(WLX.BUILDS[1], { consumables = {} })'), WL.stoneKey(WL.BUILDS[0], { consumables: {} }), 'no consumables: the build\'s own');
  n++;
}

// a code in one of the website's gear-list modes (Phase 1 BiS, its default since v252; Pre-BiS; Max Pre-BiS): no gear numbers
// in it; the addon keeps its own and says so
for (const gm of ['p1Bis', 'preBis', 'maxBis']) {
  const pc = norm(WL.pageDefaultConfig()); pc.gearMode = gm; const snap = norm(WL.settingsSnapshot(pc));
  if (gm === 'p1Bis') assert.strictEqual(WL.pageDefaultConfig().gearMode, 'p1Bis', 'the page default is Phase 1 BiS');
  assert.strictEqual(snap.gm, gm); assert(!snap.gear, 'a ' + gm + ' code has no gear numbers');
  const code = 'WFS1:' + b64(JSON.stringify(snap));
  const back = host.eval('local o = WLX.decodeSettings(' + q(code) + '); local c = WLX.copy(WLX.DEFAULT_CONFIG); c.gear.sp = 345; local u, pb = WLX.applySettings(c, o); return tostring(pb) .. "|" .. #u .. "|" .. c.gear.sp .. "|" .. tostring(c.consumables.wizardOil.on) .. "|" .. WLX.encodeSettings(c)');
  const [pb, unknown, sp, oil, code2] = back.split('|');
  assert.strictEqual(pb, 'true', gm + ' code seen'); assert.strictEqual(unknown, '0'); assert.strictEqual(sp, '345', 'gear numbers kept'); assert.strictEqual(oil, 'true', 'Wizard Oil on');
  const snap2 = JSON.parse(unb64(code2.slice(5)));
  assert.strictEqual(snap2.gm, 'custom'); assert.deepStrictEqual(snap2.buffs, snap.buffs); assert.deepStrictEqual(snap2.cons, snap.cons);
  n++;
}

// sim v233: a code without the reaction after a channel gets the sim's defaults (not what is set now), on both sides; a code
// with it keeps its values both ways
{
  const oldSnap = norm(WL.settingsSnapshot(norm(WL.DEFAULT_CONFIG))); delete oldSnap.fight.channelEndDelayMs; delete oldSnap.fight.clipReaction;
  const KEYS = ['channelEndDelayMs', 'clipReaction'];
  const cases = [[oldSnap, 150, true]];
  [[0, false], [150, true], [275, false], [0, true]].forEach(([d, r]) => { const s = norm(oldSnap); s.fight.channelEndDelayMs = d; s.fight.clipReaction = r; cases.push([s, d, r]); });
  const half = norm(oldSnap); half.fight.channelEndDelayMs = 90; cases.push([half, 90, true]);      // one key of the two
  const noFight = norm(oldSnap); delete noFight.fight; cases.push([noFight, 333, false]);            // no fight part at all: what is set now stays
  cases.forEach(([s, d, r]) => {
    const code = 'WFS1:' + b64(JSON.stringify(s));
    const back = host.eval('local o = WLX.decodeSettings(' + q(code) + '); local c = WLX.copy(WLX.DEFAULT_CONFIG); c.fight.channelEndDelayMs = 333; c.fight.clipReaction = false; local u = WLX.applySettings(c, o); ' +
      'return #u .. "|" .. c.fight.channelEndDelayMs .. "|" .. tostring(c.fight.clipReaction) .. "|" .. WLX.encodeSettings(c)').split('|');
    assert.strictEqual(back.slice(0, 3).join('|'), '0|' + d + '|' + r, 'channel reaction out of ' + JSON.stringify(s.fight));
    const c2 = norm(WL.DEFAULT_CONFIG); c2.fight.channelEndDelayMs = 333; c2.fight.clipReaction = false; WL.applySettings(c2, WL.decodeSettings(code));
    assert.deepStrictEqual(KEYS.map(k => c2.fight[k]), [d, r], 'the page does the same');
    const c3 = norm(WL.DEFAULT_CONFIG); assert.strictEqual(WL.applySettings(c3, WL.decodeSettings(back[3])).length, 0);
    assert.deepStrictEqual(KEYS.map(k => c3.fight[k]), [d, r], 'the page reads the addon\'s code');
    n++;
  });
}

// sim v237: the length variation in seconds or in %. A code without durationVarMode (made before) keeps its ± %, whatever is set
// now, on both sides (sim v289: the seconds get their default); a code with it keeps mode, seconds and % both ways; no fight part at all: what is set now stays
{
  const oldSnap = norm(WL.settingsSnapshot(norm(WL.DEFAULT_CONFIG))); delete oldSnap.fight.durationVarMode; delete oldSnap.fight.durationVarSec;
  const KEYS = ['durationVarMode', 'durationVarSec', 'durationVarPct'];
  const cases = [[oldSnap, ['pct', 5, 10]]];
  const old15 = norm(oldSnap); old15.fight.durationVarPct = 15; cases.push([old15, ['pct', 5, 15]]);
  [['sec', 5, 10], ['sec', 12.5, 10], ['pct', 5, 20], ['sec', 0, 0]].forEach(([m, s, p]) => { const x = norm(oldSnap); x.fight.durationVarMode = m; x.fight.durationVarSec = s; x.fight.durationVarPct = p; cases.push([x, [m, s, p]]); });
  const noFight = norm(oldSnap); delete noFight.fight; cases.push([noFight, ['sec', 7, 3]]);
  cases.forEach(([s, want]) => {
    const code = 'WFS1:' + b64(JSON.stringify(s));
    const back = host.eval('local o = WLX.decodeSettings(' + q(code) + '); local c = WLX.copy(WLX.DEFAULT_CONFIG); c.fight.durationVarMode = "sec"; c.fight.durationVarSec = 7; c.fight.durationVarPct = 3; local u = WLX.applySettings(c, o); ' +
      'return #u .. "|" .. c.fight.durationVarMode .. "|" .. c.fight.durationVarSec .. "|" .. c.fight.durationVarPct .. "|" .. WLX.encodeSettings(c)').split('|');
    assert.strictEqual(back.slice(0, 4).join('|'), '0|' + want.join('|'), 'length variation out of ' + JSON.stringify(s.fight || null));
    const c2 = norm(WL.DEFAULT_CONFIG); c2.fight.durationVarMode = 'sec'; c2.fight.durationVarSec = 7; c2.fight.durationVarPct = 3; WL.applySettings(c2, WL.decodeSettings(code));
    assert.deepStrictEqual(KEYS.map(k => c2.fight[k]), want, 'the page does the same');
    const c3 = norm(WL.DEFAULT_CONFIG); assert.strictEqual(WL.applySettings(c3, WL.decodeSettings(back[4])).length, 0);
    assert.deepStrictEqual(KEYS.map(k => c3.fight[k]), want, 'the page reads the addon\'s code');
    n++;
  });
  // sim v289: every fight and options key that is missing from a code gets its default, never what is set now; the % mode for a
  // code from before the seconds; a code without the whole section leaves it. The same on both sides.
  const other = v => typeof v === 'number' ? v + 3 : typeof v === 'boolean' ? !v : typeof v === 'string' ? 'zz' : v;
  const luaOther = 'local function other(v) if type(v) == "number" then return v + 3 elseif type(v) == "boolean" then return not v elseif type(v) == "string" then return "zz" end return v end; ' +
    'local c = WLX.copy(WLX.DEFAULT_CONFIG); for _, s in ipairs({ "fight", "options" }) do for k, v in pairs(c[s]) do c[s][k] = other(v) end end; ';
  const full = norm(WL.settingsSnapshot(norm(WL.DEFAULT_CONFIG)));
  let missing = 0;
  ['fight', 'options'].forEach(sec => Object.keys(WL.DEFAULT_CONFIG[sec]).forEach(k => {
    const v = WL.DEFAULT_CONFIG[sec][k]; if (v === null || typeof v === 'object') return;
    const s = norm(full); delete s[sec][k];
    const got = host.eval(luaOther + 'WLX.applySettings(c, WLX.decodeSettings(' + q('WFS1:' + b64(JSON.stringify(s))) + ')); return tostring(c.' + sec + '.' + k + ')');
    const c = norm(WL.DEFAULT_CONFIG); ['fight', 'options'].forEach(x => Object.keys(c[x]).forEach(y => { c[x][y] = other(c[x][y]); })); WL.applySettings(c, s);
    assert.strictEqual(got, String(c[sec][k]), 'a code without ' + sec + '.' + k); assert.strictEqual(got, k === 'durationVarMode' ? 'pct' : String(v), sec + '.' + k + ': its default'); missing++;
  }));
  assert.ok(missing > 30, 'settings tried: ' + missing);
  assert.strictEqual(host.eval(luaOther + 'WLX.applySettings(c, { v = 1, fight = { duration = 200 } }); return c.fight.duration .. "|" .. tostring(c.options.includePetDamage)'), '200|' + !WL.DEFAULT_CONFIG.options.includePetDamage, 'no options section: left as it is');
  n += missing;
  // the defaults: ± 5 s on both sides, and the addon's default code carries it
  const d = host.eval('local f = WLX.DEFAULT_CONFIG.fight; return f.durationVarMode .. "|" .. f.durationVarSec').split('|');
  assert.deepStrictEqual(d, [WL.DEFAULT_CONFIG.fight.durationVarMode, String(WL.DEFAULT_CONFIG.fight.durationVarSec)], 'the default variation');
  assert.deepStrictEqual(d, ['sec', '5'], 'the default is ± 5 s');
  n++;
}

// sim v238: the leech factor. A code without it (made before) gets the default 1 (the full heal), whatever is set now, on
// both sides; a code with it keeps its value both ways; no fight part at all: what is set now stays
{
  const oldSnap = norm(WL.settingsSnapshot(norm(WL.DEFAULT_CONFIG))); delete oldSnap.fight.leechFactor;
  assert.strictEqual(WL.DEFAULT_CONFIG.fight.leechFactor, 1, 'the default leech factor is 1');
  const cases = [[oldSnap, 1]];
  [0, 0.5, 0.75, 1, 2].forEach(v => { const s = norm(oldSnap); s.fight.leechFactor = v; cases.push([s, v]); });
  const noFight = norm(oldSnap); delete noFight.fight; cases.push([noFight, 0.4]);
  cases.forEach(([s, want]) => {
    const code = 'WFS1:' + b64(JSON.stringify(s));
    const back = host.eval('local o = WLX.decodeSettings(' + q(code) + '); local c = WLX.copy(WLX.DEFAULT_CONFIG); c.fight.leechFactor = 0.4; local u = WLX.applySettings(c, o); ' +
      'return #u .. "|" .. c.fight.leechFactor .. "|" .. WLX.encodeSettings(c)').split('|');
    assert.strictEqual(back[0], '0', 'unknown settings with a leech factor');
    assert.strictEqual(+back[1], want, 'leech factor out of ' + JSON.stringify(s.fight || null));
    const c2 = norm(WL.DEFAULT_CONFIG); c2.fight.leechFactor = 0.4; WL.applySettings(c2, WL.decodeSettings(code));
    assert.strictEqual(c2.fight.leechFactor, want, 'the page does the same');
    const c3 = norm(WL.DEFAULT_CONFIG); assert.strictEqual(WL.applySettings(c3, WL.decodeSettings(back[2])).length, 0);
    assert.strictEqual(c3.fight.leechFactor, want, 'the page reads the addon\'s code');
    n++;
  });
}

// sim v249: your distance to the boss. A code without it (made before) gets the default 0 (every spell reaches), whatever is
// set now, on both sides; a code with it keeps its value both ways; no fight part at all: what is set now stays
{
  const oldSnap = norm(WL.settingsSnapshot(norm(WL.DEFAULT_CONFIG))); delete oldSnap.fight.distance;
  assert.strictEqual(WL.DEFAULT_CONFIG.fight.distance, 0, 'the default distance is 0');
  const cases = [[oldSnap, 0]];
  [0, 8, 20, 33.5, 50].forEach(v => { const s = norm(oldSnap); s.fight.distance = v; cases.push([s, v]); });
  const noFight = norm(oldSnap); delete noFight.fight; cases.push([noFight, 25]);
  cases.forEach(([s, want]) => {
    const code = 'WFS1:' + b64(JSON.stringify(s));
    const back = host.eval('local o = WLX.decodeSettings(' + q(code) + '); local c = WLX.copy(WLX.DEFAULT_CONFIG); c.fight.distance = 25; local u = WLX.applySettings(c, o); ' +
      'return #u .. "|" .. c.fight.distance .. "|" .. WLX.encodeSettings(c)').split('|');
    assert.strictEqual(back[0], '0', 'unknown settings with a distance');
    assert.strictEqual(+back[1], want, 'distance out of ' + JSON.stringify(s.fight || null));
    const c2 = norm(WL.DEFAULT_CONFIG); c2.fight.distance = 25; WL.applySettings(c2, WL.decodeSettings(code));
    assert.strictEqual(c2.fight.distance, want, 'the page does the same');
    const c3 = norm(WL.DEFAULT_CONFIG); assert.strictEqual(WL.applySettings(c3, WL.decodeSettings(back[2])).length, 0);
    assert.strictEqual(c3.fight.distance, want, 'the page reads the addon\'s code');
    n++;
  });
}

// sim v257: Count item summons (itemSummons, off by default). A code without it (made before) opens with it on, whatever is
// set now, on both sides; a code with it keeps its value both ways.
{
  const oldSnap = norm(WL.settingsSnapshot(norm(WL.DEFAULT_CONFIG))); delete oldSnap.itemSummons;
  assert.strictEqual(WL.DEFAULT_CONFIG.itemSummons, false, 'off by default');
  const withIt = v => { const s = norm(oldSnap); s.itemSummons = v; return s; };
  [[oldSnap, true, false], [oldSnap, true, true], [withIt(true), true, false], [withIt(false), false, true]].forEach(([s, want, now]) => {
    const code = 'WFS1:' + b64(JSON.stringify(s));
    const back = host.eval('local o = WLX.decodeSettings(' + q(code) + '); local c = WLX.copy(WLX.DEFAULT_CONFIG); c.itemSummons = ' + now + '; local u = WLX.applySettings(c, o); ' +
      'return #u .. "|" .. tostring(c.itemSummons) .. "|" .. WLX.encodeSettings(c)').split('|');
    assert.strictEqual(back[0], '0', 'unknown settings with item summons');
    assert.strictEqual(back[1], String(want), 'item summons out of ' + JSON.stringify(s.itemSummons));
    const c2 = norm(WL.DEFAULT_CONFIG); c2.itemSummons = now; WL.applySettings(c2, WL.decodeSettings(code));
    assert.strictEqual(c2.itemSummons, want, 'the page does the same');
    assert.strictEqual(JSON.parse(unb64(back[2].slice(5))).itemSummons, want, 'in the addon\'s code');
    const c3 = norm(WL.DEFAULT_CONFIG); assert.strictEqual(WL.applySettings(c3, WL.decodeSettings(back[2])).length, 0);
    assert.strictEqual(c3.itemSummons, want, 'the page reads the addon\'s code');
    n++;
  });
}

// sim v296: several boss types and zones in a settings code: page -> addon -> page
[['demon,undead,troll', 'forest,marsh,mountain,snowy,volcanic,desert,wasteland,haunted,city'], ['demon', ''], ['', 'snowy,city']].forEach(([boss, zone]) => {
  const c = WL.pageDefaultConfig(); c.fight.bossType = boss; c.fight.zone = zone;
  const back = host.eval('local o = assert(WLX.decodeSettings(' + q(WL.encodeSettings(c)) + ')); local c = WLX.copy(WLX.DEFAULT_CONFIG); WLX.applySettings(c, o); return WLX.encodeSettings(c)');
  const o = WL.decodeSettings(back); n += 2;
  if (o.fight.bossType !== boss || o.fight.zone !== zone) throw new Error('boss types / zones through the addon: ' + o.fight.bossType + ' | ' + o.fight.zone);
});

// sim v294: a built-in build's own code names its own gear list, on both sides; one of your own names none
WL.BUILDS.filter(b => !b.custom && WL.BUILDS.some(x => x.key === b.key)).forEach(b => {
  const own = !!(WL.gearListsFor && WL.gearListsFor('p1Bis') && WL.gearListsFor('p1Bis')[b.key]);
  const inAddon = host.eval('return WLX.BUILD_BY_KEY[' + q(b.key) + '] ~= nil') === 'true' || host.eval('return WLX.BUILD_BY_KEY[' + q(b.key) + '] and 1 or 0') == 1;
  if (!inAddon) return;
  const page = WL.decodeBuild(WL.encodeBuild(b)).gearOf, addon = WL.decodeBuild(host.eval('return WLX.encodeBuild(WLX.BUILD_BY_KEY[' + q(b.key) + '])')).gearOf;
  n += 2;
  if (own && (page !== b.key || addon !== b.key)) throw new Error('gear list of ' + b.key + ': page ' + page + ', addon ' + addon);
  const mine = WL.decodeBuild(host.eval('local b = WLX.copy(WLX.BUILD_BY_KEY[' + q(b.key) + ']); b.key, b.custom = "mine", true; return WLX.encodeBuild(b)')).gearOf;
  if (mine) throw new Error('a build of your own names a gear list: ' + mine);
});

// sim v238: a build's spell ranks (build.ranks, "rk" in the code): page -> addon -> page, the same cleaning on both sides,
// a code without them has none, and the addon's own code with ranks reads on the page
{
  const base = () => norm(WL.BUILDS.filter(b => b.key === 'wrack_ds')[0] || WL.BUILDS[0]);
  const rankSets = [{ shadowBolt: 5, nightfall: 3, immolate: 2, lifeTap: 4 }, { corruption: 1 }, { nightfall: 9 },
    { shadowBolt: 2.5, foo: 3, immolate: 0, corruption: '3', nightfall: 100, lifeTap: 2, siphonLife: -1 },   // only lifeTap is whole and known
    { shadowBolt: 42 },                                                                                      // whole, but no such rank: kept, the check says so
    { foo: 1 }, {}, null];
  rankSets.forEach(rs => {
    const b = base(); if (rs) b.ranks = rs; else delete b.ranks;
    const code = WL.encodeBuild(b), want0 = WL.cleanRanks(rs), want = want0 === undefined ? undefined : norm(want0);
    const back = host.eval('local b, err = WLX.decodeBuild(' + q(code) + '); if not b then return "ERR " .. err end; return WLX.encodeBuild(b) .. "|" .. WLX.jsonEncode(b.ranks or WLX.JSON_NULL) .. "|" .. WLX.jsonEncode(WLX.cleanRanks(WLX.jsonDecode(' + q(JSON.stringify(rs)) + ')) or WLX.JSON_NULL)').split('|');
    assert(back[0].indexOf('ERR') !== 0, back[0]);
    assert.deepStrictEqual(JSON.parse(back[1]), want === undefined ? null : want, 'the addon reads the ranks of ' + JSON.stringify(rs));
    assert.deepStrictEqual(JSON.parse(back[2]), want === undefined ? null : want, 'the addon cleans ' + JSON.stringify(rs) + ' as the page does');
    const page = WL.decodeBuild(back[0]);
    assert.deepStrictEqual(page.ranks === undefined ? undefined : norm(page.ranks), want, 'the page reads the addon\'s code with ranks ' + JSON.stringify(rs));
    assert.strictEqual('rk' in JSON.parse(unb64(back[0].slice(5))), want !== undefined, 'rk only when there are ranks');
    n++;
  });
  // the problems found in a build with ranks: the same number on both sides (the engine's check of the ranks)
  [{ shadowBolt: 5, nightfall: 3 }, { shadowBolt: 42 }, { incinerate: 7, nightfall: 50 }].forEach(rs => {
    const b = base(); b.ranks = rs;
    const e1 = WL.validateBuild(WL.decodeBuild(WL.encodeBuild(b))).length;
    const e2 = host.eval('local b = WLX.decodeBuild(' + q(WL.encodeBuild(b)) + '); return #WLX.validateBuild(b)');
    assert.strictEqual(e2, e1, 'the same number of problems with ranks ' + JSON.stringify(rs));
    n++;
  });
}

// builds: page -> addon -> page
const builds =WL.BUILDS.concat(WL.RETIRED_BUILDS || []);
builds.push(Object.assign(norm(WL.BUILDS[0]), { short: 'Tïmeline "test" \ build', timeline: [{ t: 0, k: 'curseOfElements' }, { t: 12.345, k: 'soulFire' }], rotation: ['shadowBoltR2LowMana', 'bane', 'isbUpkeepR2', 'shadowBoltR2'] }));
builds.forEach(b => {
  const o = { v: 1, short: b.short, talents: b.talents, pet: b.pet || null, sacrifice: b.sacrifice || null, oil: b.oil, rotation: b.rotation };
  if (b.timeline) o.tl = b.timeline.map(e => [Math.round(e.t * 100) / 100, e.k]);
  const p = WL.cleanParams(b.params, WL.actionsInUse(b)); if (p) o.p = p;
  if (b.actWhen) o.aw = b.actWhen;                                   // conditions on built-in actions (Wrack Succubus)
  if (b.rules) o.rules = b.rules;                                    // rules of its own (Wrack DS since sim v234)
  const code = 'WFB1:' + b64(JSON.stringify(o));
  const back = host.eval('local b, err = WLX.decodeBuild(' + q(code) + '); if not b then return "ERR " .. err end; return WLX.encodeBuild(b) .. "|" .. #WLX.validateBuild(b)');
  assert(back.indexOf('ERR') !== 0, back);
  const o2 = JSON.parse(unb64(back.split('|')[0].slice(5)));
  const rot = WL.migrateRotation(b.rotation);
  assert.deepStrictEqual(o2.talents, norm(WL.migrateTalents(b.talents).talents), b.key + ' talents');   // Malediction -> Grim Reach
  assert.deepStrictEqual(o2.rotation, norm(rot), b.key + ' rotation');
  assert.strictEqual(o2.pet || null, b.pet || null); assert.strictEqual(o2.sacrifice || null, b.sacrifice || null); assert.strictEqual(o2.oil, b.oil);
  assert.strictEqual(o2.short, String(b.short).slice(0, 40));
  assert.deepStrictEqual(o2.p || null, norm(WL.cleanParams(b.params, WL.actionsInUse(Object.assign({}, b, { rotation: rot }))) || null), b.key + ' params');
  if (b.timeline) assert.deepStrictEqual(o2.tl, norm(o.tl), b.key + ' timeline');
  assert.deepStrictEqual(o2.aw || null, b.actWhen ? norm(b.actWhen) : null, b.key + ' conditions on actions');
  assert.deepStrictEqual(o2.rules || null, b.rules ? norm(b.rules) : null, b.key + ' rules');
  if (!b.timeline) assert.strictEqual(back.split('|')[1], String(WL.validateBuild(Object.assign(norm(b), { rotation: rot })).length), b.key + ': the addon and the page find the same number of problems');
  n++;
});
// a build's own rules, groups and variables: page -> addon -> page, and the same problems found
{
  const sorted = x => JSON.stringify(x, (k, v) => v && typeof v === 'object' && !Array.isArray(v) ? Object.keys(v).sort().reduce((o, kk) => { o[kk] = v[kk]; return o; }, {}) : v);
  const sm = () => norm(WL.BUILDS.concat(WL.RETIRED_BUILDS || []).filter(b => b.key === 'sm_ruin_classic')[0]);   // a retired build since sim v161
  const b = sm();
  b.rules = [{ spell: 'shadowBolt', name: 'Nightfall', when: { t: 'aura', aura: 'shadowTrance', op: '>', v: 0 } },
    { spell: 'corruption', when: { t: 'all', c: [{ t: 'dot', spell: 'corruption', op: '<=', v: 0 }, { t: 'var', name: 'Not ending' }, { t: 'any', c: [] }, { t: 'not', c: { t: 'mana', op: '<', v: 2.5 } }] } }];
  b.vars = { 'Not ending': { cond: { t: 'fight', what: 'remaining', op: '>', v: { var: 'Min left' } } }, 'Min left': { num: 12 } };
  b.groups = { DoTs: ['rule:1', 'siphonLife'] };
  b.rotation = b.rotation.map(a => a === 'shadowTrance' ? 'rule:0' : a === 'corruption' ? 'group:DoTs' : a).filter(a => a !== 'siphonLife');
  assert.strictEqual(WL.validateBuild(b).join(' | '), '', 'the rules build is legal on the page');
  const back = host.eval('local b, err = WLX.decodeBuild(' + q(WL.encodeBuild(b)) + '); if not b then return "ERR " .. err end; return WLX.encodeBuild(b) .. "|" .. table.concat(WLX.validateBuild(b), "/") .. "|" .. WLX.actionLabel(b, "rule:0") .. "|" .. WLX.actionLabel(b, "group:DoTs") .. "|" .. WLX.actionLabel(b, "rule:1")');
  assert(back.indexOf('ERR') !== 0, back);
  const [code2, errs, l0, lg, l1] = back.split('|');
  assert.strictEqual(errs, '', 'the addon finds no problem in the rules build');
  const d = WL.decodeBuild(code2);
  assert.strictEqual(sorted(d.rules), sorted(b.rules), 'rules come back unchanged'); assert.strictEqual(sorted(d.vars), sorted(b.vars), 'variables'); assert.strictEqual(sorted(d.groups), sorted(b.groups), 'groups');
  assert.strictEqual(JSON.stringify(d.rotation), JSON.stringify(b.rotation), 'rotation with rules and groups');
  assert.strictEqual(l0, WL.actionLabel(b, 'rule:0')); assert.strictEqual(lg, WL.actionLabel(b, 'group:DoTs')); assert.strictEqual(l1, WL.actionLabel(b, 'rule:1'));
  n += 3;
  const bad = sm();
  bad.rules = [{ spell: 'shadowfury' }, { spell: 'conflagrate' }, { spell: 'shadowBolt', when: { t: 'dot', spell: 'shadowBolt', op: '>', v: 0 } }, { spell: 'shadowBolt', when: { t: 'fight', what: 'remaining', op: '>', v: { var: 'Nope' } } },
    { spell: 'shadowBolt', when: { t: 'aura', aura: 'nothing', op: '!', v: 1 } }, { spell: 'shadowBolt', when: { t: 'var', name: 'Gone' } }, { spell: 'shadowBolt', when: { t: 'odd' } }];
  bad.vars = { '9 lives': { num: 1 }, Empty: {} };
  bad.groups = { Nest: ['group:Nest', 'shadowBolt'], Hollow: [] };
  bad.rotation = bad.rotation.concat(['group:None', 'group:Nest', 'group:Hollow', 'rule:99']);
  const e1 = norm(WL.validateBuild(WL.decodeBuild(WL.encodeBuild(bad)))).sort();
  const e2 = host.eval('local b = WLX.decodeBuild(' + q(WL.encodeBuild(bad)) + '); return table.concat(WLX.validateBuild(b), "\\n")').split('\n').sort();
  assert.deepStrictEqual(e2.map(x => x.replace(/ - /g, ' — ').replace(/\.\.\./g, '…')), e1, 'the same problems in a build with faulty rules');
  n++;
}
// sim v234: Wrack DS is the first ready build with rules of its own: the page's code and the addon's code both ways, legal in
// the addon, the same words for every line; and a rule asks for its talent only when it is used (in the list or in a group)
{
  const w = () => norm(WL.BUILDS.filter(b => b.key === 'wrack_ds')[0]);
  const probs = b => { const e1 = norm(WL.validateBuild(WL.decodeBuild(WL.encodeBuild(b)))); const e2 = host.eval('local b = WLX.decodeBuild(' + q(WL.encodeBuild(b)) + '); return table.concat(WLX.validateBuild(b), "\\n")').split('\n').filter(x => x); return [e1, e2]; };
  assert(w().rules.length === 2 && w().rotation.indexOf('rule:1') > 0 && w().actWhen.shadowTrance, 'Wrack DS has its rules');
  const own = host.eval('local b = WLX.BUILD_BY_KEY.wrack_ds; local l = {}; for i = 1, #b.rotation do l[i] = WLX.actionLabel(b, b.rotation[i]) end; return WLX.encodeBuild(b) .. "\\n" .. table.concat(l, "\\n")').split('\n');
  const page = WL.decodeBuild(own[0]), pw = WL.BUILDS.filter(b => b.key === 'wrack_ds')[0];
  ['rotation', 'rules', 'actWhen', 'params', 'talents'].forEach(k => assert.deepStrictEqual(norm(page[k]), norm(w()[k]), 'the code of the addon for Wrack DS on the page: ' + k));
  assert.deepStrictEqual(own.slice(1), norm(pw.rotation.map(a => WL.actionLabel(pw, a))), 'the lines of Wrack DS in words');
  // without Siphon Life: an error while its rule is used, none once the rule is out of the list (it stays among the rules)
  const b = w(); delete b.talents.siphonLife; b.rotation = b.rotation.filter(a => a !== 'siphonLife');
  let [e1, e2] = probs(b);
  const rules = l => l.filter(x => /^Rule/.test(x)).join(' | '), NEEDS = 'Rule 2: Siphon Life needs the Siphon Life talent';
  assert.strictEqual(rules(e1), NEEDS); assert.deepStrictEqual(e2, e1, 'a used rule without its talent');
  b.rotation = b.rotation.filter(a => a !== 'rule:1');
  [e1, e2] = probs(b); assert.strictEqual(rules(e1), ''); assert.deepStrictEqual(e2, e1, 'an unused rule without its talent');
  const kept = host.eval('local b = WLX.decodeBuild(' + q(WL.encodeBuild(b)) + '); return #b.rules .. WLX.encodeBuild(b)');
  assert.strictEqual(kept[0], '2'); assert.deepStrictEqual(norm(WL.decodeBuild(kept.slice(1)).rules), norm(b.rules), 'the unused rule stays in the code');
  b.groups = { Dots: ['rule:1', 'corruption'] };                     // in a group (also one the list does not name): used
  [e1, e2] = probs(b); assert.strictEqual(rules(e1), NEEDS); assert.deepStrictEqual(e2, e1, 'a rule in a group without its talent');
  n += 6;
}
// sim v233: the Wrack filler's "cast again on itself after its tick _" (params.wrack.tick) and a rule's recastTick
{
  const wb = () => norm(WL.BUILDS.filter(b => b.key === 'wrack_ds')[0]);
  [0, 1, 3, 5].forEach(t => {
    const b = wb(); b.params = Object.assign(b.params || {}, { wrack: { tick: t } });
    const back = host.eval('local b, err = WLX.decodeBuild(' + q(WL.encodeBuild(b)) + '); if not b then return "ERR " .. err end; return WLX.encodeBuild(b) .. "|" .. tostring(b.params.wrack and b.params.wrack.tick) .. "|" .. WLX.actionLabel(b, "wrack")').split('|');
    assert.strictEqual(back[1].replace('.0', ''), String(t), 'the Wrack filler\'s tick in the addon'); assert.deepStrictEqual(norm(WL.decodeBuild(back[0]).params), norm(b.params), 'and back on the page');
    assert.strictEqual(back[2], WL.actionLabel(b, 'wrack'), 'its label');
    n++;
  });
  const ticks = [1, 2, 3, 4, 5, 2.4, 2.5, 0.4, 0, -1, 6, 5.01, '3', 'x', null, undefined];
  ticks.forEach(t => {
    const b = wb(); b.rules = [{ spell: 'corruption', when: { t: 'dot', spell: 'corruption', op: '<=', v: 0 } }, { spell: 'wrack', name: 'Filler' }]; if (t !== undefined) b.rules[1].recastTick = t;
    b.rotation = b.rotation.map(a => a === 'wrack' ? 'rule:1' : a);
    const code = WL.encodeBuild(b), page = WL.decodeBuild(code);
    const back = host.eval('local b, err = WLX.decodeBuild(' + q(code) + '); if not b then return "ERR " .. err end; return WLX.encodeBuild(b) .. "|" .. tostring(b.rules[2].recastTick) .. "|" .. WLX.actionLabel(b, "rule:1")').split('|');
    const want = page.rules[1].recastTick;
    assert.strictEqual(back[1].replace('.0', ''), want === undefined ? 'nil' : String(want), 'recastTick ' + t);
    assert.deepStrictEqual(norm(WL.decodeBuild(back[0]).rules), norm(WL.decodeBuild(WL.encodeBuild(page)).rules), 'rules back on the page, recastTick ' + t);
    assert.strictEqual(back[2], WL.actionLabel(page, 'rule:1'), 'the line\'s words, recastTick ' + t);
    n++;
  });
}
// codes made before the patch of 2026-10-16: the removed totems and the sword box load quietly, Malediction moves to Grim Reach
{
  const snap = norm(WL.settingsSnapshot(norm(WL.DEFAULT_CONFIG)));
  snap.buffs = snap.buffs.concat(['windfuryTotem', 'flametongueTotem', 'tranquilAir', 'graceOfAir', 'scrollOfAgility']); snap.gear.weaponIsSword = true; snap.gear.agi = 17;
  const r = host.eval('local o = WLX.decodeSettings(' + q('WFS1:' + b64(JSON.stringify(snap))) + '); local c = WLX.copy(WLX.DEFAULT_CONFIG); return #WLX.applySettings(c, o)');
  assert.strictEqual(r, 0, 'old settings code: names reported as unknown'); n++;
  const old = { v: 1, short: 'Old', talents: Object.assign(norm(WL.BUILDS[0].talents), { malediction: 5 }), pet: WL.BUILDS[0].pet, sacrifice: WL.BUILDS[0].sacrifice || null, oil: WL.BUILDS[0].oil, rotation: WL.BUILDS[0].rotation };
  const mt = WL.migrateTalents(old.talents);
  const back = host.eval('local b = WLX.decodeBuild(' + q('WFB1:' + b64(JSON.stringify(old))) + '); return WLX.encodeBuild(b) .. "|" .. table.concat(b.migrated or {}, "/")');
  assert.deepStrictEqual(JSON.parse(unb64(back.split('|')[0].slice(5))).talents, norm(mt.talents), 'old build code with Malediction');
  assert.strictEqual(back.split('|')[1], mt.notes.join('/'), 'migration note');
  n += 2;
}
// sim v288: an action inside a group keeps its numbers (in the list or in a group it does not name), one the build does not use
// loses them; talents and timeline spells that do not exist are left out, and the addon says so in the page's words
{
  const key = WL.ACTIONS.lifeTapNeed.params[0].key, make = f => { const b = norm(WL.BUILDS[0]); b.rotation = b.rotation.filter(a => a !== 'lifeTapNeed'); b.params = { lifeTapNeed: { [key]: 7 } }; f(b); return b; };
  [[b => { b.groups = { taps: ['lifeTapNeed'] }; b.rotation.unshift('group:taps'); }, 7], [b => { b.groups = { spare: ['lifeTapNeed'] }; }, 7], [b => { b.rotation.unshift('lifeTapNeed'); }, 7], [b => { b.groups = {}; }, null]].forEach(([f, want], i) => {
    const b = make(f), of = x => (x.params && x.params.lifeTapNeed ? x.params.lifeTapNeed[key] : null);
    const raw = { v: 1, short: 'G', talents: b.talents, pet: b.pet, sacrifice: b.sacrifice || null, oil: b.oil, rotation: b.rotation, p: b.params, groups: b.groups };
    const back = host.eval('local b, err = WLX.decodeBuild(' + q('WFB1:' + b64(JSON.stringify(raw))) + '); if not b then return "ERR " .. err end; return WLX.encodeBuild(b)');
    assert(back.indexOf('ERR') !== 0, back);
    assert.strictEqual(of(WL.decodeBuild(back)), want, 'numbers of an action, case ' + i); assert.strictEqual(of(WL.decodeBuild(WL.encodeBuild(b))), want, 'the page, case ' + i); n++;
  });
  const base = { v: 1, short: 'x', pet: null, sacrifice: null, oil: 'none', rotation: ['shadowBolt'] };
  [{ talents: { bane: 5, zz: 1 }, tl: [[0, 'corruption'], [1, 'zz'], [2, 'constructor'], [3.5, 'shadowBoltR2'], ['4', 'immolate'], ['x', 'immolate'], [null, 'corruption'], 7] },
    { talents: { zz: 2 } }, { talents: { bane: -1, ruin: 1 } }, { talents: { bane: 0, ruin: 1 }, tl: [[1, 'zz']] }, { talents: { malediction: 5, zz: 1 } }, { talents: [1, 2] }, { talents: { bane: 5 }, tl: [] }].forEach(o => {
    const code = 'WFB1:' + b64(JSON.stringify(Object.assign({}, base, o))), page = WL.decodeBuild(code);
    const r = JSON.parse(host.eval('local b, err = WLX.decodeBuild(' + q(code) + '); if not b then error(err) end; return WLX.jsonEncode({ t = next(b.talents) and b.talents or nil, m = table.concat(b.migrated or {}, "/"), tl = b.timeline and WLX.jsonArray(b.timeline) or nil })'));
    assert.deepStrictEqual(r.t || {}, norm(page.talents), 'talents of ' + JSON.stringify(o)); assert.deepStrictEqual(r.tl, page.timeline && norm(page.timeline), 'timeline of ' + JSON.stringify(o));
    assert.strictEqual(r.m, (page.migrated || []).join('/'), 'what was left out of ' + JSON.stringify(o)); n++;
  });
  WL.BUILDS.forEach(b => { assert.strictEqual(host.eval('return tostring(WLX.decodeBuild(' + q(WL.encodeBuild(b)) + ').migrated)'), 'nil', b.key + ': nothing left out'); n++; });
}
// damaged codes give a message, not an error
// an old settings code with the food the website renamed (sim v203): it turns on the new one, on both sides, and nothing is unknown
{
  const old = JSON.parse(JSON.stringify(WL.settingsSnapshot(JSON.parse(JSON.stringify(WL.DEFAULT_CONFIG))))); old.cons = (old.cons || []).concat(['nightfinSoup', 'runnTumTuber']);
  const code = WL.SETTINGS_CODE_PREFIX + b64(JSON.stringify(old));
  const r = host.eval('local o = WLX.decodeSettings(' + q(code) + '); local c = WLX.copy(WLX.DEFAULT_CONFIG); local u = WLX.applySettings(c, o); return tostring(c.consumables.bakedSalmon.on) .. tostring(c.consumables.soaringPamplona.on) .. #u');
  const c2 = JSON.parse(JSON.stringify(WL.DEFAULT_CONFIG)); WL.applySettings(c2, WL.decodeSettings(code));
  assert.strictEqual(r, 'truetrue0', 'old food keys: ' + r); assert(c2.consumables.bakedSalmon.on && c2.consumables.soaringPamplona.on, 'the website does the same'); n++;
}
['', 'hello', 'WFS1:!!!!', 'WFS1:' + b64('{"v":2}'), 'WFB1:' + b64('[1,2'), 'WFB1:' + b64('{"v":1}')].forEach(c => {
  const r = host.eval('local a, e1 = WLX.decodeSettings(' + q(c) + '); local b, e2 = WLX.decodeBuild(' + q(c) + '); return tostring(a == nil and b == nil) .. " " .. tostring(e1) .. " / " .. tostring(e2)');
  assert(r.indexOf('true ') === 0, c + ' -> ' + r); n++;
});
console.log('OK: ' + n + ' code checks (settings and builds, page -> addon -> page)');
