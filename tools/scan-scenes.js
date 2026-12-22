// What no scene of tools/check-engine.js uses: a rule of the sim that no scene touches can be ported wrong (or not at all) and
// the check still says OK. A list to look at, never a failure.
//   node tools/scan-scenes.js          the whole list, and what is new in it since the last commit of the addon
//   node tools/scan-scenes.js new      only what is new (tools/sync.js shows the same)
//   node tools/scan-scenes.js new HEAD~3   new since that commit of the addon
// Read from the sim's tables (trinkets, items, weapon enchants, sets, priority actions, talents, consumables and buffs, plain
// settings) against the settings and builds of every scene; no fight is played, no Lua runs. "field": a field of an effect (or a
// short text value) that only effects no scene wears have, so its code never ran. "threshold": a set bonus for more pieces
// than the scenes that wear that set have on.
const fs = require('fs'), path = require('path'), cp = require('child_process'), Module = require('module');
const S = require('./sim-dir.js'), L = require('./lua-host.js');
const ROOT = path.join(__dirname, '..'), FILE = path.join(__dirname, 'check-engine.js');
const CUT = /^const builds = WL\.BUILDS/m;                  // check-engine.js: here its list of scenes is complete

// The scenes of a check-engine.js text and the sim it loads: the file up to CUT is run, its fights are not.
function scenesOf(src, commit) {
  const at = src.search(CUT);
  if (at < 0) throw new Error('check-engine.js has no line "const builds = WL.BUILDS": tools/scan-scenes.js reads the scenes up to it');
  const m = new Module(FILE, null), simDir = S.simDir, newLua = L.newLua, argv = process.argv;
  m.filename = FILE; m.paths = Module._nodeModulePaths(__dirname);
  S.simDir = () => S.simInfo(commit).dir;                   // the wanted commit, not the one Data.lua is at; no Lua is needed for a list
  L.newLua = () => ({ run: () => null, eval: () => '', loadAddon: () => {}, limits: () => '' });
  process.argv = argv.slice(0, 2);
  try { m._compile(src.slice(0, at) + 'module.exports = { scenes, WL }; return;\n' + src.slice(at), FILE); }
  finally { S.simDir = simDir; L.newLua = newLua; process.argv = argv; }
  return m.exports;
}

const clone = o => JSON.parse(JSON.stringify(o));
function setPath(obj, p, v) {
  const parts = p.split('.');
  (function walk(o, i) {
    if (!o) return;
    const keys = parts[i] === '*' ? Object.keys(o) : [parts[i]];
    keys.forEach(k => { if (i === parts.length - 1) o[k] = v; else walk(o[k], i + 1); });
  })(obj, 0);
}
// Every field of an effect as a path: 'proc.kind', and 'proc.kind = sp' for a short text (it picks a rule). Ids become N.
const PLAIN = /(^|\.)(name|text|note|about|src|tip|desc|label|icon|url|slot|pieces|stats|added|phase)$/;
function fields(o, pre, to) {
  if (Array.isArray(o)) { if (o[0] && typeof o[0] === 'object') o.forEach(x => fields(x, pre, to)); return to; }
  Object.keys(o || {}).forEach(k => {
    const p = (pre ? pre + '.' : '') + (/^\d+$/.test(k) ? 'N' : k), v = o[k];
    if (PLAIN.test(p) || v === null || v === undefined || typeof v === 'function') return;
    to.add(p);
    if (typeof v === 'object') fields(v, p, to); else if (typeof v === 'string' && v.length < 20) to.add(p + ' = ' + v);
  });
  return to;
}

// [{ group, key, text }]: what none of the scenes uses
function unused(scenes, WL) {
  const worn = {}, ench = {}, pieces = {}, values = {}, rot = new Set(), tal = new Set(), sac = new Set(), out = [];
  const builds = WL.BUILDS.concat(WL.RETIRED_BUILDS || []), sets = WL.SET_FX || {};
  scenes.forEach(sc => {
    const cfg = clone(WL.DEFAULT_CONFIG);
    sc.patch.forEach(p => setPath(cfg, p[0], p[1]));
    const gb = cfg.gearBuilder, n = {};
    if (gb && gb.on) {
      Object.keys(gb.slots || {}).forEach(k => {
        const e = gb.slots[k] || {}, id = e.id != null ? e.id : e.custom && e.custom.id;
        if (id == null) return;
        worn[id] = true;
        Object.keys(sets).forEach(s => { if (sets[s].pieces.indexOf(+id) >= 0) n[s] = (n[s] || 0) + 1; });
      });
      Object.keys(gb.enchants || {}).forEach(k => { const e = gb.enchants[k]; if (e) ench[e.id != null ? e.id : e] = true; });
    }
    Object.keys(n).forEach(s => { pieces[s] = Math.max(pieces[s] || 0, n[s]); });
    (function walk(o, p) {
      Object.keys(o || {}).forEach(k => {
        const v = o[k], q = p ? p + '.' + k : k;
        if (q === 'gearBuilder') return;
        if (v && typeof v === 'object') walk(v, q); else (values[q] = values[q] || new Set()).add(String(v));
      });
    })(cfg, '');
    builds.filter(b => !sc.builds || sc.builds.indexOf(b.key) >= 0).forEach(b0 => {
      const b = clone(b0);
      if (sc.rotation) b.rotation = sc.rotation(b.rotation);
      if (sc.timeline) b.timeline = sc.timeline;
      if (sc.mod) sc.mod(b);
      (b.rotation || []).forEach(k => rot.add(k));
      Object.keys(b.talents || {}).forEach(t => { if (b.talents[t] > 0) tal.add(t); });
      sac.add(b.sacrifice);
    });
  });
  const add = (group, key, more) => out.push({ group, key: String(key), text: group + ' ' + key + (more ? '  ' + more : '') });
  const short = o => { const t = JSON.stringify(o); return t.length > 90 ? t.slice(0, 90) + ' ...' : t; };
  const table = (group, T, used, seenPart, more) => {
    const ids = Object.keys(T || {}), have = new Set(), gone = new Map();
    ids.forEach(i => { const p = seenPart ? seenPart(i) : used(i) ? T[i] : null; if (p) fields(p, '', have); });
    ids.forEach(i => {
      if (!used(i)) add(group, i, T[i].name + (more ? more(i) : ''));
      fields(T[i], '', new Set()).forEach(f => { if (!have.has(f)) gone.set(f, (gone.get(f) || []).concat(i)); });
    });
    gone.forEach((l, f) => {                                // of a missing field only the field itself, not all that is in it
      if (f.split('.').some((x, k, a) => k && gone.has(a.slice(0, k).join('.')))) return;
      const t = f.replace(/ = .*/, ''); if (t !== f && gone.has(t)) return;
      add('field', group + ': ' + f, '(' + l.slice(0, 3).map(i => i + ' ' + T[i].name).join(', ') + (l.length > 3 ? ' +' + (l.length - 3) : '') + ')');
    });
  };
  table('trinket', WL.TRINKET_FX, i => worn[i]);
  table('item', WL.ITEM_FX, i => worn[i]);
  table('enchant', WL.ENCHANT_FX, i => ench[i]);
  // a set: only the bonuses some scene has the pieces for count as used; its tables by the number of pieces: at, equipAt, castAt ...
  const isTable = v => v && typeof v === 'object' && !Array.isArray(v) && Object.keys(v).every(n => /^\d+$/.test(n));
  table('set', sets, s => pieces[s], s => {
    const o = {};
    Object.keys(sets[s]).forEach(f => {
      const v = sets[s][f];
      if (!isTable(v)) { if (pieces[s]) o[f] = v; return; }
      const on = Object.keys(v).filter(n => (pieces[s] || 0) >= +n);
      if (on.length || !Object.keys(v).length) o[f] = on.reduce((r, n) => { r[n] = v[n]; return r; }, {});
    });
    return o;
  }, s => Object.keys(sets[s]).filter(f => isTable(sets[s][f])).map(f => Object.keys(sets[s][f]).map(n => ', ' + f + ' ' + n + ' ' + short(sets[s][f][n])).join('')).join(''));
  Object.keys(sets).filter(s => pieces[s]).forEach(s => Object.keys(sets[s]).filter(f => isTable(sets[s][f])).forEach(f => Object.keys(sets[s][f]).forEach(n => {
    if ((pieces[s] || 0) < +n) add('threshold', s + ' ' + f + ' ' + n, sets[s].name + ' ' + short(sets[s][f][n]));
  })));
  Object.keys(WL.ACTIONS).filter(k => !rot.has(k)).forEach(k => add('action', k));
  WL.TALENTS.filter(t => !tal.has(t.key)).forEach(t => add('talent', t.key));
  (WL.SACRIFICE_KEYS || []).filter(k => k && !sac.has(k)).forEach(k => add('sacrifice', k));
  const D = WL.DEFAULT_CONFIG, inD = k => { let o = D; return k.split('.').every(x => o && typeof o === 'object' && x in o && ((o = o[x]), true)); };
  ['consumables', 'buffs', 'debuffs'].forEach(g => {
    const on = k => values[g + '.' + k + '.on'] && values[g + '.' + k + '.on'].has('true'), have = new Set();
    Object.keys(D[g]).filter(on).forEach(k => fields(D[g][k], '', have));
    Object.keys(D[g]).filter(k => !on(k)).forEach(k => {
      const f = Array.from(fields(D[g][k], '', new Set())).filter(x => !have.has(x));
      add(g.slice(0, -1), k, f.length ? '(only here: ' + f.join(', ') + ')' : '');
    });
  });
  // plain settings that are the same in every scene; not how the sim is run, nor what the page lists
  Object.keys(values).filter(k => values[k].size === 1 && inD(k) && !/^(buffs|consumables|debuffs|weightDeltas)\.|^fight\.(iterations|weightIterations|seed)$|^options\.(weight|show|alwaysShow)|\.(name|text|tip|desc|label|icon|src)$/.test(k))
    .forEach(k => add('setting', k, '(always ' + Array.from(values[k])[0].slice(0, 40) + ')'));
  return out;
}

const gitText = a => cp.execFileSync('git', ['-C', ROOT].concat(a), { stdio: ['ignore', 'pipe', 'ignore'], maxBuffer: 1 << 28, windowsHide: true }).toString();
// rev: a commit of the addon (its scenes, the sim commit it was at). Left out: the files as they are now, against sim commit `sim`
// (default: the one Data.lua is at).
function scan(rev, sim) {
  let src, commit;
  if (rev) {
    src = gitText(['show', rev + ':tools/check-engine.js']);
    commit = (/^WL\.SIM_COMMIT = "([^"+]*)/m.exec(gitText(['show', rev + ':WarlockSim/Data.lua'])) || [])[1];
  } else { src = fs.readFileSync(FILE, 'utf8'); commit = sim || S.addonCommit(); }
  const r = scenesOf(src, commit);
  return Object.assign(unused(r.scenes, r.WL), { scenes: r.scenes.length, commit });
}
// What no scene uses now, but was used or not there at the addon's commit `rev`.
function fresh(rev, sim, now) {
  const was = new Set(scan(rev || 'HEAD').map(x => x.group + ' ' + x.key));
  return (now || scan(null, sim)).filter(x => !was.has(x.group + ' ' + x.key));
}
// The short block for tools/sync.js. Never fails: a problem is only told.
function report(sim, rev) {
  try {
    const now = scan(null, sim), list = fresh(rev, sim, now), MAX = 14;
    if (!list.length) return 'scan-scenes: nothing new that no scene of check-engine uses (' + now.length + ' older ones: node tools/scan-scenes.js)';
    return 'WARNING: new since ' + (rev || 'the last commit') + ' and used by NO scene of check-engine (it would say OK with these ported wrong) - add scenes:\n' +
      list.slice(0, MAX).map(x => '  ' + (x.text.length > 170 ? x.text.slice(0, 170) + ' ...' : x.text)).join('\n') + (list.length > MAX ? '\n  +' + (list.length - MAX) + ' more: node tools/scan-scenes.js new' : '');
  } catch (e) { return 'NOTE: tools/scan-scenes.js could not look: ' + String(e.message).split('\n')[0]; }
}
module.exports = { scan, fresh, report, scenesOf, unused };

if (require.main === module) {
  const t = Date.now(), only = process.argv[2] === 'new', rev = process.argv[3];
  if (process.argv[2] && !only) { console.error('Not understood: ' + process.argv[2] + '  (scan-scenes.js [new [commit]])'); process.exit(2); }
  const now = scan();
  if (!only) {
    console.log(now.scenes + ' scenes of check-engine.js, sim ' + now.commit + '. Used by none of them:');
    const rest = {};                                        // the many plain numbers of the sim: one line for each part
    now.forEach((x, i) => {
      if (!i || now[i - 1].group !== x.group) console.log('');
      if (x.group !== 'setting' || /^(fight|options)\./.test(x.key)) console.log(x.text);
      else { const top = x.key.split('.')[0]; (rest[top] = rest[top] || []).push(x.key.slice(top.length + 1) || top); }
    });
    Object.keys(rest).forEach(k => console.log('setting ' + k + ', always the same: ' + rest[k].join(', ')));
    console.log('');
  }
  const list = fresh(rev, null, now);
  console.log(list.length ? 'New since ' + (rev || 'the last commit') + ':\n' + list.map(x => '  ' + x.text).join('\n') : 'Nothing new since ' + (rev || 'the last commit') + '.');
  console.log(now.length + ' in all, ' + list.length + ' new, ' + ((Date.now() - t) / 1000).toFixed(1) + ' s');
}
