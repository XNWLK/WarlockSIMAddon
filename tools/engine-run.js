// The engine check (tools/check-engine.js) in pieces, and what it said last time: for tools/check-all.js and tools/sync.js.
// When every scene has passed, private/engine-ok.json keeps a fingerprint of everything the result depends on (the addon's four
// engine files, the sim's files, the check itself, the Lua runner, Node, the number of fights). While that fingerprint is the
// same, the check would say the same again, so it is not run again; --fresh runs it anyway.
// Never kept or used with SIM_DIR (somebody else's unfinished sim). One scene alone (check-engine.js 4 "name") never gets here.
const fs = require('fs'), path = require('path'), cp = require('child_process'), crypto = require('crypto');
const S = require('./sim-dir.js');
const ROOT = path.join(__dirname, '..'), KEEP = path.join(ROOT, 'private', 'engine-ok.json');
const OURS = ['Data.lua', 'Engine.lua', 'Sim.lua', 'Codes.lua'].map(f => 'WarlockSim/' + f)
  .concat(['check-engine.js', 'check-engine.lua', 'engine-run.js', 'lua-host.js', 'lua-ser.js', 'sim-dir.js', 'luajit-host.cs', '.luajit/lua51.dll', '.luajit/luajit-host.exe', 'package-lock.json'].map(f => 'tools/' + f));
const SIMS = ['engine', 'data', 'tools/load-wl.js', 'tests/retired-builds.js', 'app/gear-builder.js'];   // all of engine/ and data/: more than is loaded, never less

function hashOf(dir, kind, fights) {
  const h = crypto.createHash('sha256').update(JSON.stringify([process.version, process.arch, kind, String(fights)]));
  const one = (root, f) => {
    const p = path.join(root, f), st = fs.existsSync(p) ? fs.statSync(p) : null;
    if (st && st.isDirectory()) return fs.readdirSync(p).sort().forEach(x => one(root, f + '/' + x));
    const b = st ? fs.readFileSync(p) : null;
    h.update('\n' + f + ' ' + (b ? b.length : 'none') + '\n'); if (b) h.update(b);
  };
  OURS.forEach(f => one(ROOT, f)); SIMS.forEach(f => one(dir, f));
  return h.digest('hex');
}
// What the check would look at now: { hash, dir, kind, fights }, or null (SIM_DIR: nothing is kept or used).
function state(kind, fights) {
  if (process.env.SIM_DIR) return null;
  const dir = S.simInfo().dir;
  return { hash: hashOf(dir, kind, fights), dir, kind, fights: String(fights) };
}
// The result kept for exactly that: { total, scenes, text }, or null.
function known(st) {
  if (!st) return null;
  let k = null;
  try { k = JSON.parse(fs.readFileSync(KEEP, 'utf8')); } catch (e) { return null; }
  if (!k || k.hash !== st.hash || k.kind !== st.kind || k.fights !== st.fights || !(k.total > 0) || !(k.scenes > 0)) return null;
  const d = new Date(k.when), p = n => String(n).padStart(2, '0'), day = d.toDateString() === new Date().toDateString() ? '' : ' on ' + d.getFullYear() + '-' + p(d.getMonth() + 1) + '-' + p(d.getDate());
  return { total: k.total, scenes: k.scenes, text: 'checked at ' + p(d.getHours()) + ':' + p(d.getMinutes()) + day + ' on exactly these files' };
}
const envOf = (i, n) => ({ CHECK_SHARD: i + '/' + n });
function piece(i, n, fights) {
  return new Promise(resolve => {
    const t = Date.now(), p = cp.spawn(process.execPath, [path.join(__dirname, 'check-engine.js'), String(fights)], { env: Object.assign({}, process.env, envOf(i, n)) });
    let out = '', err = '';
    p.stdout.on('data', d => { out += d; });
    p.stderr.on('data', d => { err += d; });
    p.on('close', code => resolve({ code, out, err, secs: (Date.now() - t) / 1000 }));
  });
}
// All pieces' outputs together: { total: fights, scenes: played, problem }. problem: a scene that no piece has played.
function sum(runs) {
  let total = 0, scenes = 0, list = 0, tables = 0, weights = 0;
  runs.forEach(r => {
    const m = /^(\d+) fights compared .*, (\d+) scenes in the list$/m.exec(r.out.replace(/\r/g, ''));
    if (m) { total += +m[1]; list = Math.max(list, +m[2]); }
    r.out.split(/\r?\n/).filter(l => /^(ok  |FAIL) /.test(l)).forEach(l => { if (/^(ok  |FAIL) stats and spell tables: /.test(l)) tables++; else if (/^(ok  |FAIL) stat weights near the hit cap: /.test(l)) weights++; else scenes++; });
  });
  const problem = !list || scenes !== list || tables !== 1 || weights !== 1 ? 'only ' + scenes + ' of ' + list + ' scenes, ' + tables + ' of 1 spell table checks and ' + weights + ' of 1 stat weight checks were played' : '';
  return { total, scenes, problem };
}
// Keeps the result of complete, passed runs; before = state() from before they started. Returns why not, or ''.
function keep(before, runs) {
  const s = sum(runs);
  if (!before) return 'SIM_DIR is set';
  if (s.problem || runs.some(r => r.code !== 0 || !/^OK: /m.test(r.out))) return 'not everything passed';
  // the same files at the end, also when the sim's folder was changed meanwhile and later pieces read the kept copy of the commit
  const now = state(before.kind, before.fights);
  if (!now || now.hash !== before.hash || (now.dir !== before.dir && hashOf(before.dir, before.kind, before.fights) !== before.hash)) return 'files changed while it ran';
  if (!fs.existsSync(path.dirname(KEEP))) return 'no private folder';
  fs.writeFileSync(KEEP, JSON.stringify({ hash: before.hash, when: new Date().toISOString(), kind: before.kind, fights: before.fights, scenes: s.scenes, total: s.total }));
  return '';
}
module.exports = { state, known, keep, sum, piece, KEEP };
