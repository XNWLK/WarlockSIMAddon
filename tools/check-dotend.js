// The seconds behind the end-of-fight DoT check (sim v304): the addon reads them from the fights a sim plays anyway (WL.simulate's
// opt.pay, Sim.lua payCollector), the website plays the same fights for them (its WL.dotEndTimes). Both must give the same rows, and
// looking must change nothing in the fights. One difference on purpose: a DoT that still runs its full time is always recast (both
// engines play that), and only the addon counts it: put into the sim's look here (`full`).
//   node tools/check-dotend.js
const path = require('path');
const SIM = require('./sim-dir.js').simDir();               // the sim at the commit the addon is at
const WL = require(path.join(SIM, 'tools', 'load-wl.js')).load(SIM);
const { newLua } = require('./lua-host.js');
const { toLua } = require('./lua-ser.js');
const host = newLua();
host.loadAddon(['Data.lua', 'Engine.lua', 'Sim.lua']);
const set = (o, k, v) => { const p = k.split('.'), l = p.pop(); p.reduce((a, x) => a[x], o)[l] = v; };
const bad = [];
let n = 0, rowsSeen = 0, tranceSeen = 0, ruleSeen = 0;
const ok = (c, what) => { n++; if (!c) bad.push(what); };
// the sim's look with the rule that a DoT which still runs its full time is recast
const once = WL.simulateOnce;
let fullCount = 0;
WL.simulateOnce = (b, r, c, o) => once(b, r, c, !o || !o.payProbe ? o : Object.assign({}, o, { payProbe: (S, dotValue, table, left) => o.payProbe(S, (k, ti) => {
  const v = dotValue(k, ti), fits = S.castTime(k) + WL.SPELLS[k].duration <= left + 1e-9;
  if (fits && !v.worth) fullCount++;
  return fits ? Object.assign({}, v, { worth: true }) : v;
}, table, left) }));
const near = (a, b) => a === b || (typeof a === 'number' && typeof b === 'number' && Math.abs(a - b) < 1e-6);
// one sim of the addon: with opt.pay and without; its rows and whether the two are the same run
host.run(`PAY = function(b, race, patch, n)
  local WL, cfg = WLX, WLX.copy(WLX.DEFAULT_CONFIG)
  for _, p in ipairs(patch) do local o, parts = cfg, {}; for s in p[1]:gmatch('[^.]+') do parts[#parts + 1] = s end; for i = 1, #parts - 1 do o = o[parts[i]] end; o[parts[#parts]] = p[2] end
  local a, c = WL.simulate(b, race, cfg, { iterations = n, pay = true }), WL.simulate(b, race, cfg, { iterations = n })
  local same = a.dps == c.dps and a.lifeTaps == c.lifeTaps and a.minMana == c.minMana and c.dotEnd == nil
  for i = 1, n do same = same and a.dpsList[i] == c.dpsList[i] end
  for k, r in pairs(c.bySpell) do same = same and a.bySpell[k] ~= nil and a.bySpell[k].casts == r.casts and a.bySpell[k].dmg == r.dmg end
  local out = {}
  for _, r in ipairs(a.dotEnd or {}) do out[#out + 1] = string.format('["%s",%s,%.17g,%.17g]', r.spell, tostring(r.trance), r.lo, r.hi) end
  return (same and '1' or '0') .. '[' .. table.concat(out, ',') .. ']'
end`);
function compare(name, b, race, patch, fights) {
  const cfg = JSON.parse(JSON.stringify(WL.DEFAULT_CONFIG));
  patch.forEach(p => set(cfg, p[0], p[1]));
  const want = (WL.dotEndTimes(b, race, cfg, fights ? { fights } : undefined) || []).map(r => [r.spell, r.trance, r.lo, r.hi]);
  const auto = Math.max(30, Math.min(120, Math.round(21600 / cfg.fight.duration)));
  const back = host.eval('return PAY(' + toLua(b) + ', "' + race + '", ' + toLua(patch) + ', ' + (fights || auto + 10) + ')');   // 10 more: only the first ones count
  const got = JSON.parse(back.slice(1));
  ok(back[0] === '1', name + ': the fights are others while looking');
  ok(got.length === want.length && got.every((r, i) => r.every((x, j) => near(x, want[i][j]))), name + ': addon ' + JSON.stringify(got) + ', sim ' + JSON.stringify(want));
  rowsSeen += got.length; tranceSeen += got.filter(r => r[1]).length;
  return got;
}
const T = [['fight.duration', 90]];
WL.BUILDS.filter(b => !b.custom).forEach((b, i) => { ok(compare(b.key, b, ['orc', 'troll', 'undead', 'gnome', 'human'][i % 5], []).length > 0, b.key + ': no seconds'); compare(b.key + ', 90 s, haste', b, 'troll', T.concat([['gear.hastePct', 6]]), 40); });
const w = WL.BUILDS.find(b => b.key === 'wrack_ds');
compare('three targets', w, 'orc', T.concat([['fight.targets', 3], ['fight.multiDot', true]]), 30);
// a DoT weaker than the filler: never later than a full DoT needs
const inc = WL.BUILDS.find(b => b.key === 'destro_incin_ds');
[['gear.pierce', 60], ['gear.fireSp', 100]].forEach(p => compare('a weak Corruption, ' + p[0], inc, 'orc', [p], 40).forEach(r => {
  ok(r[3] <= WL.SPELLS[r[0]].duration + 2.5, 'a weak ' + r[0] + ', ' + p[0] + ': ' + r[3] + ' s, more than its full time'); }));
ok(fullCount > 0, 'no DoT that is weaker than the filler and still runs its full time');
// a rule of the build's own for a DoT counts as its line
const own = JSON.parse(JSON.stringify(w)); own.rules = [{ spell: 'corruption', when: { t: 'paysOff', spell: 'corruption' } }]; own.rotation = ['rule:0', 'wrack'];
if (WL.validateBuild(own).length === 0) ruleSeen = compare('a rule for Corruption', own, 'orc', T, 30).length;
ok(ruleSeen > 0, 'no seconds for a rule of the build\'s own: ' + JSON.stringify(WL.validateBuild(own)));
ok(compare('the check off', w, 'orc', T.concat([['options.dotEndCheck', false]]), 30).length === 0, 'the check off: seconds shown');
const bare = Object.assign({}, w, { key: 'bare', talents: {}, pet: null, sacrifice: null, rotation: ['shadowBolt'] });
ok(compare('no DoT', bare, 'orc', T, 30).length === 0, 'no DoT: seconds shown');
ok(tranceSeen > 0, 'no row with a Nightfall bolt ready');
if (bad.length) { console.log('FAIL\n' + bad.slice(0, 10).join('\n')); process.exit(1); }
console.log('OK: ' + n + ' checks of the last seconds a DoT is worth recasting (' + rowsSeen + ' rows as on the website, the same fights with and without looking)');
