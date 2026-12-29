// Runs every check. All of them must say OK before the addon is installed or pushed.
//   node tools/check-all.js          4 fights per scene in the engine check (1 when LuaJIT is not here: tools/lua-host.js)
//   node tools/check-all.js full     12 fights per scene (4 without LuaJIT)
//   node tools/check-all.js --fresh  the engine check too, even when it has passed on exactly these files already
//   node tools/check-all.js --one    one check after the other (slower; for a computer with few cores)
//   CHECK_WORKERS=10 node tools/check-all.js   at most 10 at a time
// The checks do not depend on each other, so they run at the same time, each in its own process (one core each). The two long
// ones are split: the engine check into pieces (CHECK_SHARD=i/n: every n-th scene), check-ui.js into its three parts; that
// together they played every scene and every step is looked at here. Data.lua is made again beside the real one: a difference is
// a FAIL. Each line gives how long its check took.
// The engine check is left out when it has passed on exactly the same files already (tools/engine-run.js); its line says so.
// When all pass and no file changed meanwhile, private/check-ok.json says so for exactly these files (tools/publish.js asks for
// it) - not with SIM_DIR, and not when a check had to skip a part.
const cp = require('child_process'), path = require('path'), os = require('os'), fs = require('fs');
const { newLua } = require('./lua-host.js');
const S = require('./sim-dir.js'), E = require('./engine-run.js');
const ROOT = path.join(__dirname, '..'), STAMP = path.join(ROOT, 'private', 'check-ok.json');
const kind = newLua().kind;
const args = process.argv.slice(2), odd = args.filter(a => ['full', '--one', '--fresh'].indexOf(a) < 0);
if (odd.length) { console.error('Not understood: ' + odd.join(' ') + '  (check-all.js [full] [--fresh] [--one])'); process.exit(2); }
const full = args.indexOf('full') >= 0, oneByOne = args.indexOf('--one') >= 0;
const cores = Math.max(1, (os.cpus() || []).length);
// CHECK_WORKERS=n: at most n at a time (the PC is in use: leave it room). Always at the lowest priority (Idle on Windows,
// inherited by the checks it starts), so a game on the same PC keeps its speed (Xn, 2026-11-22: "dont drain my performance").
try { os.setPriority(os.constants.priority.PRIORITY_LOW); } catch (e) { /* not allowed: run as is */ }
const workers = oneByOne ? 1 : Math.max(1, Math.min(cores - 1, parseInt(process.env.CHECK_WORKERS, 10) || cores - 1));
const fightsPerScene = kind === 'LuaJIT' ? (full ? '12' : '4') : (full ? '4' : '1');

// The files as git would commit them now (its tree hash), through an index of our own: the real one is not touched.
function treeNow() {
  const idx = path.join(os.tmpdir(), 'warlocksim-index-' + process.pid);
  try {
    const git = a => cp.execFileSync('git', a, { cwd: ROOT, env: Object.assign({}, process.env, { GIT_INDEX_FILE: idx }), stdio: ['ignore', 'pipe', 'ignore'] }).toString().trim();
    git(['read-tree', 'HEAD']); git(['add', '-A']);
    return git(['write-tree']);
  } catch (e) { return null; } finally { try { fs.unlinkSync(idx); } catch (e) { /* not made */ } }
}

// About how long each takes (seconds, one at a time), only to start the longest first: the short ones then fill the gaps.
const LONG = { 'check-ui.js': 85, 'check-ui.js 1': 36, 'check-ui.js 2': 14, 'check-ui.js 3': 41, 'check-helper.js': 45, 'check-character.js': 3, 'check-dotend.js': 6, 'check-history.js': 10 }, ENGINE = 150;
const job = (file, a, env) => ({ name: file + (a && a.length ? ' ' + a.join(' ') : ''), file, args: a || [], env: env || {} });
const SIM_NAME = process.env.SIM_DIR ? 'SIM_DIR (' + process.env.SIM_DIR + ')' : 'sim commit ' + S.addonCommit();
const DATA = path.join(os.tmpdir(), 'warlocksim-data-' + process.pid + '.lua');
const uiParts = workers > 1 ? ['1', '2', '3'].map(p => job('check-ui.js', [p])) : [job('check-ui.js')];
const data = Object.assign(job('gen-data.js', [S.addonCommit(), '--out', DATA]), { name: 'Data.lua', data: true });
const plain = [job('check-api.js'), job('check-limits.js'), data, job('check-codes.js'), job('check-character.js'), job('check-items.js'), job('check-dotend.js')].concat(uiParts, [job('check-helper.js'), job('check-history.js')]);

const t0 = Date.now();
const secs = s => (s >= 60 ? Math.floor(s / 60) + ' min ' + Math.round(s % 60) + ' s' : s.toFixed(1) + ' s');
function runOne(r) {
  if (r.engine) return E.piece(r.i, r.n, fightsPerScene).then(x => Object.assign(r, x));
  return new Promise(resolve => {
    const t = Date.now();
    const p = cp.spawn(process.execPath, [path.join(__dirname, r.file)].concat(r.args), { env: Object.assign({}, process.env, r.env) });
    let out = '', err = '';
    p.stdout.on('data', d => { out += d; });
    p.stderr.on('data', d => { err += d; });
    p.on('close', code => { r.code = code; r.out = out; r.err = err; r.secs = (Date.now() - t) / 1000; resolve(); });
  });
}
// WarlockSim/Data.lua against the one just made from the sim: '' or the parts that differ.
function dataDiffers() {
  const parts = t => { const o = {}; let k = 'the start'; t.replace(/\r/g, '').split('\n').forEach(l => { const m = /^(WL\.\w+) =/.exec(l); if (m) k = m[1]; o[k] = (o[k] || '') + l + '\n'; }); return o; };
  const a = parts(fs.readFileSync(path.join(ROOT, 'WarlockSim', 'Data.lua'), 'utf8')), b = parts(fs.readFileSync(DATA, 'utf8'));
  const bad = Object.keys(Object.assign({}, a, b)).filter(k => a[k] !== b[k] && !(process.env.SIM_DIR && k === 'WL.SIM_COMMIT'));   // SIM_DIR: that folder, whatever commit it is at
  return bad.length ? 'WarlockSim/Data.lua is not what tools/gen-data.js makes from ' + SIM_NAME + '. Different: ' + bad.join(', ') +
    '\n(never edited by hand; made again with: node tools/gen-data.js' + (process.env.SIM_DIR ? '' : ' ' + S.addonCommit()) + ')' : '';
}
// The steps of check-ui.js that its processes played ("steps 1-37, 50-98 of 98"): '' or what is missing.
function stepsMissing(runs) {
  const got = new Set();
  let all = 0;
  runs.forEach(r => {
    const m = /\(steps ([\d, -]+?)(?: of (\d+))?\)\s*$/.exec(r.out || '');
    if (!m) return;
    m[1].split(', ').forEach(x => { const q = x.split('-').map(Number); for (let i = q[0]; i <= q[1]; i++) got.add(i); });
    all = Math.max(all, +m[2] || 0);
  });
  const miss = [];
  for (let i = 1; i <= all; i++) if (!got.has(i)) miss.push(i);
  return !all ? 'check-ui.js does not say how many steps it has' : miss.length ? 'steps of check-ui.js that no part played: ' + miss.join(', ') : got.size !== all ? 'check-ui.js: more steps played than it has' : '';
}

async function main() {
  const tree = treeNow();
  try { fs.unlinkSync(STAMP); } catch (e) { /* none */ }
  const before = E.state(kind, fightsPerScene), old = args.indexOf('--fresh') >= 0 ? null : E.known(before);
  // enough pieces of the engine check that they fill the gaps beside the long checks; each costs half a second to start
  const pieces = workers === 1 ? 1 : Math.min(16, Math.max(workers, 6)), eng = [];
  for (let i = 0; !old && i < pieces; i++) eng.push({ name: 'check-engine.js piece ' + (i + 1) + ' of ' + pieces, engine: true, i, n: pieces });
  const cost = r => (r.engine ? ENGINE / pieces : LONG[r.name] || 1), queue = plain.concat(eng).sort((a, b) => cost(b) - cost(a));
  let next = 0;
  async function lane() { while (next < queue.length) { const r = queue[next++]; await runOne(r); } }
  await Promise.all(Array.from({ length: Math.min(workers, queue.length) }, lane));

  let bad = 0;
  const lastLine = r => { const l = (r.out || '').trim().split('\n'); return (l[l.length - 1] || '(no output)').replace(/^OK: /, ''); };
  const fail = (name, text) => { bad++; console.log('FAIL ' + name + '\n' + text); };
  plain.forEach(r => {
    if (r.code !== 0) return fail(r.name + ' (' + secs(r.secs) + ')', r.out + r.err);
    if (r.data) { const d = dataDiffers(); return d ? fail(r.name, d) : console.log('ok   Data.lua: exactly what gen-data.js makes from ' + SIM_NAME + '  [' + secs(r.secs) + ']'); }
    console.log('ok   ' + r.name + ': ' + lastLine(r) + '  [' + secs(r.secs) + ']');
  });
  fs.rmSync(DATA, { force: true });
  if (uiParts.every(r => r.code === 0)) { const m = stepsMissing(uiParts); if (m) fail('check-ui.js', m); }
  // the engine pieces as one line: their fights added up, the time of the slowest piece
  let fights = 0;
  if (old) {
    fights = old.total;
    console.log('ok   check-engine.js: not run again, ' + old.text + ': the addon\'s engine and the sim\'s engine agree in all ' + old.total + ' fights of ' + old.scenes + ' scenes  (--fresh runs it)');
  } else {
    const failed = eng.filter(r => r.code !== 0), s = E.sum(eng);
    const slowest = Math.max.apply(null, eng.map(r => r.secs)), cpu = eng.reduce((n, r) => n + r.secs, 0);
    fights = s.total;
    if (failed.length) { bad++; failed.forEach(r => console.log('FAIL ' + r.name + ' (' + secs(r.secs) + ')\n' + r.out + r.err)); }
    else if (s.problem) fail('check-engine.js', s.problem);
    else {
      console.log('ok   check-engine.js: the addon\'s engine and the sim\'s engine agree in all ' + fights + ' fights of ' + s.scenes + ' scenes  [' + secs(slowest) +
        (eng.length > 1 ? ' for the slowest of ' + eng.length + ' pieces, ' + secs(cpu) + ' in all' : '') + ']');
      E.keep(before, eng);
    }
  }
  const skipped = plain.filter(r => /^(SKIPPED|NOTE: .* is missing)/m.test(r.out || ''));
  const why = process.env.SIM_DIR ? 'SIM_DIR is set (' + process.env.SIM_DIR + ')' : skipped.length ? 'a part was skipped in ' + skipped.map(r => r.name).join(', ') + ' (' + /^(?:SKIPPED|NOTE).*$/m.exec(skipped[0].out)[0] + ')'
    : !tree ? 'git does not answer' : bad ? '' : treeNow() !== tree ? 'files changed while the checks ran' : !fs.existsSync(path.dirname(STAMP)) ? 'there is no private folder' : '';
  const text = 'in ' + secs((Date.now() - t0) / 1000) + ', ' + fights + ' fights' + (old ? ' (engine ' + old.text + ')' : '') + ', ' + kind;
  if (!bad && !why) fs.writeFileSync(STAMP, JSON.stringify({ tree, when: new Date().toISOString(), text, kind, full }));
  else if (!bad) console.log('NOTE: this result is not kept for tools/publish.js: ' + why + '.');
  console.log('\n' + (bad ? 'FAIL: ' + bad + ' checks failed' : 'OK: all checks pass') + ' in ' + secs((Date.now() - t0) / 1000) +
    (workers === 1 ? ' (one after the other, ' + kind + ')' : ' (' + Math.min(workers, queue.length) + ' at a time on ' + cores + ' cores, ' + kind + ')'));
  process.exitCode = bad ? 1 : 0;
}
main().catch(e => { console.error(e); process.exit(1); });
