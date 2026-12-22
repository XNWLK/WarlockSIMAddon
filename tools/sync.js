// Prepares a sync with the DPS sim: what changed there, where it is in the addon, the new data, and what does not agree any more.
//   node tools/sync.js             to the sim's newest commit (committed changes only)
//   node tools/sync.js 1f0ae08     to that commit
//   node tools/sync.js --dry       only the report, nothing is written to WarlockSim/
//   node tools/sync.js done        after the port: Expected.lua, then check-limits and check-engine
//   --fresh                        check-engine runs even when it has passed on exactly these files already (tools/engine-run.js)
// The report: the sim's commits, the changed files (used by the addon or not), every changed function of engine/*.js and where
// it is in WarlockSim/*.lua. The full difference goes to private/sync-<commit>.diff. Then gen-data.js writes Data.lua and
// check-engine.js lists the scenes the port must bring back. Run again while porting: it goes straight to the check.
// At the end: what the last sync brought that no scene of check-engine uses (tools/scan-scenes.js), and a loud warning when the
// sim commit is not public (tools/publish.js would stop).
const fs = require('fs'), path = require('path'), os = require('os'), cp = require('child_process');
const S = require('./sim-dir.js');
const { newLua } = require('./lua-host.js');
const E = require('./engine-run.js');
const ROOT = path.join(__dirname, '..'), WS = path.join(ROOT, 'WarlockSim');
const args = process.argv.slice(2), dry = args.indexOf('--dry') >= 0, anew = args.indexOf('--fresh') >= 0, words = args.filter(a => a !== '--dry' && a !== '--fresh');
const unknown = words.filter(a => a[0] === '-').concat(words.slice(1));
if (unknown.length) { console.error('Not understood: ' + unknown.join(' ') + '  (sync.js [commit] [--dry] [--fresh] | sync.js done [--fresh])'); process.exit(2); }
try { os.setPriority(os.constants.priority.PRIORITY_LOW); } catch (e) { /* not allowed: run as is */ }
const CUT = 500, BIG = 120;                                 // a data line's length in the diff; a function this long gets its places listed one by one
const cores = Math.max(1, (os.cpus() || []).length);
const workers = Math.max(1, Math.min(cores - 1, parseInt(process.env.CHECK_WORKERS, 10) || cores - 1));
const git = a => S.git(a).toString();
const show = (c, f) => { try { return git(['show', c + ':' + f]).replace(/\r/g, ''); } catch (e) { return ''; } };
const plural = (n, w) => n + ' ' + w + (n === 1 ? '' : 's');

// ---- running the other tools ----
function tool(file, a) {                                    // its output goes to the screen; false: it failed
  return cp.spawnSync(process.execPath, [path.join(__dirname, file)].concat(a || []), { stdio: 'inherit' }).status === 0;
}
// Loud, because the addon's repository is public: a sim commit that is only on this computer must not reach it.
function warnPublic(commit) {                               // true: it is public
  const p = S.publicState(commit);
  if (!p.ok) console.log('\n' + '!'.repeat(100) + '\n!!  WARNING: ' + p.why + '.\n!!  The addon must NOT be pushed with this Data.lua (tools/publish.js stops). Commits made with it go up later too.\n' + '!'.repeat(100) + '\n');
  return p.ok;
}
async function checkEngine() {                              // true: everything agrees
  const t = Date.now(), n = Math.min(16, workers), kind = newLua().kind, perScene = kind === 'LuaJIT' ? '4' : '1';
  const before = E.state(kind, perScene), old = anew ? null : E.known(before);
  if (old) { console.log('check-engine OK, not run again: ' + old.text + ' (' + old.total + ' fights of ' + old.scenes + ' scenes; --fresh runs it)'); return true; }
  const runs = await Promise.all(Array.from({ length: n }, (_, i) => E.piece(i, n, perScene)));
  const failing = [], firsts = [], crashed = [];
  let fights = 0;
  runs.forEach(r => {
    const lines = r.out.split(/\r?\n/), m = /^(\d+) fights compared/m.exec(r.out);
    if (m) fights += +m[1];
    lines.filter(l => /^FAIL /.test(l)).forEach(l => failing.push(l.slice(5)));
    const at = lines.findIndex(l => /^FAIL: .* First:/.test(l));
    if (at >= 0) firsts.push(lines.slice(at + 1).join('\n').replace(/\s+$/, ''));
    else if (r.code !== 0) crashed.push((r.out.trim().split('\n').slice(-3).join('\n') + '\n' + r.err.trim()).trim());
  });
  const took = ' (' + ((Date.now() - t) / 1000).toFixed(0) + ' s, ' + plural(n, 'piece') + ' at a time)';
  if (crashed.length) {
    console.log('check-engine stopped with an error in ' + plural(crashed.length, 'piece') + took + '. The first:\n' + crashed[0].replace(/^/gm, '    '));
  }
  if (failing.length) {
    console.log(plural(failing.length, 'scene') + ' of check-engine do not agree' + took + ' - what the port must bring back:');
    failing.sort().forEach(l => console.log('  ' + l));
    console.log('The first difference of each piece (at most 3 shown):');
    firsts.slice(0, 3).forEach(l => console.log(l.replace(/^/gm, '  ')));
    if (firsts.some(l => /: sim (.+) addon (.+), expected /.test(l) && RegExp.$1 === RegExp.$2)) console.log('  (sim and addon the same, only not as expected: the scene in check-engine.js no longer fits the sim, not the port)');
    console.log('One scene alone: node tools/check-engine.js 4 "part of its name"');
  }
  const missed = failing.length || crashed.length ? '' : E.sum(runs).problem;
  if (missed) console.log('check-engine: ' + missed + took);
  if (failing.length || crashed.length || missed) return false;
  console.log('check-engine OK: both engines agree in all ' + fights + ' fights' + took);
  E.keep(before, runs);
  return true;
}

// ---- reading JavaScript: comments and strings blanked, the named functions and objects around a line ----
function blank(src, keepStrings) {
  const out = src.split('');
  const wipe = (a, b) => { for (let i = a; i < b; i++) if (out[i] !== '\n') out[i] = ' '; };
  let prev = '', word = '';
  for (let i = 0; i < src.length;) {
    const c = src[i], d = src[i + 1];
    let j = i + 1;
    if (c === '/' && d === '/') { j = src.indexOf('\n', i); if (j < 0) j = src.length; wipe(i, j); i = j; continue; }
    if (c === '/' && d === '*') { j = src.indexOf('*/', i + 2); j = j < 0 ? src.length : j + 2; wipe(i, j); i = j; continue; }
    if (c === '"' || c === '\'' || c === '`') {
      while (j < src.length && src[j] !== c) j += src[j] === '\\' ? 2 : 1;
      if (!keepStrings) wipe(i + 1, j);
      i = j + 1; prev = c; word = ''; continue;
    }
    if (c === '/' && (!prev || /[(,=:[!&|?{};+\-*%<>~^]/.test(prev) || /^(return|typeof|case|in|of)$/.test(word))) {   // a regular expression
      for (let cls = false; j < src.length && src[j] !== '\n' && (cls || src[j] !== '/'); j++) {
        if (src[j] === '\\') j++; else if (src[j] === '[') cls = true; else if (src[j] === ']') cls = false;
      }
      if (!keepStrings) wipe(i + 1, j);
      i = j + 1; prev = ')'; word = ''; continue;
    }
    if (/[\w$]/.test(c)) { while (j < src.length && /[\w$]/.test(src[j])) j++; word = src.slice(i, j); prev = 'a'; }
    else if (!/\s/.test(c)) { prev = c; word = ''; }
    i = j;
  }
  return out.join('');
}
const last = n => n.split('.').pop();
function scopes(code) {                                     // [{ name, fn, from, to }] by line, the code with strings blanked
  const list = [], open = [];
  let line = 1;
  for (let i = 0; i < code.length; i++) {
    if (code[i] === '\n') line++;
    else if (code[i] === '{') {
      const before = code.slice(Math.max(0, i - 400), i);
      let name = null, fn = false, m;
      if ((m = /function\s*([\w$]*)\s*\((?:[^()]|\([^()]*\))*\)\s*$/.exec(before))) {
        const own = /([\w$.]+)\s*[=:]\s*\(?\s*$/.exec(before.slice(0, m.index));
        name = m[1] || (own ? last(own[1]) : null); fn = true;
      } else if ((m = /([\w$.]+)\s*[=:]\s*(?:\([^()]*\)|[\w$]+)\s*=>\s*$/.exec(before))) { name = last(m[1]); fn = true; }
      else if ((m = /([\w$.]+)\s*[=:]\s*$/.exec(before))) name = last(m[1]);
      open.push({ name, fn, from: line, depth: open.length });
    } else if (code[i] === '}') { const o = open.pop(); if (o) { o.to = line; if (o.name) list.push(o); } }
  }
  return list;
}
function chainAt(list, line) {                              // the named functions / objects around a line, outermost first
  const c = list.filter(s => s.from <= line && line <= s.to).sort((a, b) => a.depth - b.depth);
  while (c.length && !c[c.length - 1].fn && c[c.length - 1].to === c[c.length - 1].from) c.pop();   // a small { } on the line itself
  const one = [];                                           // two on one line side by side: the last one only
  c.forEach(s => { if (one.length && one[one.length - 1].depth === s.depth) one.pop(); one.push(s); });
  return one;
}

// ---- the addon's hand-written Lua ----
const FIRST = ['Engine.lua', 'Sim.lua', 'Codes.lua', 'Helper.lua', 'History.lua'];
const luaFiles = FIRST.concat(fs.readdirSync(WS).filter(f => f.endsWith('.lua') && FIRST.indexOf(f) < 0 && f !== 'Data.lua' && f !== 'Expected.lua').sort())
  .filter(f => fs.existsSync(path.join(WS, f)))
  .map(f => ({ f, lines: fs.readFileSync(path.join(WS, f), 'utf8').split(/\r?\n/).map(l => l.replace(/--.*$/, '')) }));
const luaText = luaFiles.map(x => x.lines.join('\n')).join('\n');
const esc = s => s.replace(/[$]/g, '\\$&');
// Sim.lua keeps the sim's trinket functions in a table: trSp -> TR.sp
const ALIAS = { setLowMana: 'TR.lowMana', useManaTrinkets: 'TR.useMana', useTrinketsApl: 'TR.useApl' };
function luaPlaces(name) {                                  // { def: ['Sim.lua:12'], use: [...] }
  const r = placesOf(name), tr = (Object.prototype.hasOwnProperty.call(ALIAS, name) && ALIAS[name]) || (/^tr[A-Z]/.test(name) ? 'TR.' + name[2].toLowerCase() + name.slice(3) : null);
  return !tr || r.def.length ? r : placesOf(tr);
}
function placesOf(name) {
  const n = esc(name).replace(/\./g, '\\.'), word = new RegExp('(^|[^\\w])' + n + '(?![\\w])');
  const isDef = new RegExp('function\\s+(?:[\\w.]+[.:])?' + n + '\\s*\\(|(^|[^\\w])' + n + '\\s*=\\s*(?:\\w+\\()?function\\b|\\blocal\\s+(?:[\\w]+\\s*,\\s*)*' + n + '\\b(?!\\s*\\()|\\bWL\\.' + n + '\\s*=[^=]');
  const r = { def: [], use: [] };
  luaFiles.forEach(x => x.lines.forEach((l, i) => { if (word.test(l)) (isDef.test(l) ? r.def : r.use).push(x.f + ':' + (i + 1)); }));
  return r;
}
function places(list, max) {                                // 'Sim.lua:12, 40, Engine.lua:7'
  let was = '', s = '';
  list.slice(0, max).forEach(p => { const q = p.split(':'); s += (s ? ', ' : '') + (q[0] === was ? q[1] : p); was = q[0]; });
  return s + (list.length > max ? ' +' + (list.length - max) : '');
}
const GENERIC = new Set(['pick', 'label', 'params', 'filler']);                             // of every priority action: the action's name says more
const KEYWORDS = new Set(('break case catch const continue default delete else false finally for function if in instanceof let new null return switch this throw true try typeof undefined var void while with ' +
  'Math Object Array Number String length push forEach keys floor ceil round max min abs some filter map indexOf slice sort concat reduce join call apply window Infinity').split(' '));

// Every changed function of one engine file.
function engineReport(file, from, to) {
  const src = { o: show(from, file), n: show(to, file) }, code = {}, plain = {}, sc = {};
  ['o', 'n'].forEach(k => { const b = blank(src[k]); code[k] = b.split('\n'); sc[k] = scopes(b); plain[k] = blank(src[k], true).split('\n'); });
  const has = { o: new Set(sc.o.map(s => s.name)), n: new Set(sc.n.map(s => s.name)) };
  const oldWords = new Set(code.o.join('\n').match(/[A-Za-z_$][\w$]*/g) || []);
  const groups = new Map();
  let comments = 0;
  git(['diff', '-U0', '--no-ext-diff', from, to, '--', file]).split('\n').forEach(l => {
    const m = /^@@ -(\d+)(?:,(\d+))? \+(\d+)(?:,(\d+))? @@/.exec(l);
    if (!m) return;
    const h = { oa: +m[1], on: m[2] === undefined ? 1 : +m[2], na: +m[3], nn: m[4] === undefined ? 1 : +m[4] };
    const part = (k, a, n, from0) => from0[k].slice(a - 1, a - 1 + n).join('').replace(/\s+/g, '');
    if (part('o', h.oa, h.on, plain) === part('n', h.na, h.nn, plain)) { comments++; return; }   // comments or indentation only
    // the hunk's functions: of its new lines, and of its old lines what the new ones do not name
    const here = new Map();
    const add = (k, line) => {
      if (!code[k][line - 1] || !code[k][line - 1].trim()) return;
      const c = chainAt(sc[k], line);
      while (c.length && (c[c.length - 1].name.length < 2 || c[c.length - 1].from === c[c.length - 1].to && c.length > 1 && c[c.length - 2].to - c[c.length - 2].from <= BIG)) c.pop();   // a helper inside a function: the function
      const cut = c.findIndex(s => !has[k === 'n' ? 'o' : 'n'].has(s.name));
      if (cut >= 0) c.length = cut + 1;                     // a new (or removed) function: as a whole
      const key = c.map(s => s.name).join(' > ') || '(outside of functions)';
      if (k === 'o' && !here.has(key) && c.length && c.every(s => has.n.has(s.name)) && here.size) return;   // only moved
      if (!here.has(key)) here.set(key, { chain: c, k, h: { oa: 0, on: 0, na: 0, nn: 0 } });
      const g = here.get(key).h, a = k + 'a', n = k + 'n';
      if (!g[n]) g[a] = line;
      g[n] = line - g[a] + 1;
    };
    for (let i = 0; i < h.nn; i++) add('n', h.na + i);
    for (let i = 0; i < h.on; i++) add('o', h.oa + i);
    here.forEach((v, key) => {
      if (!groups.has(key)) groups.set(key, { chain: v.chain, k: v.k, hunks: [] });
      if (!v.h.na) v.h.na = h.na;                           // only lines taken out: where that is in the new file
      groups.get(key).hunks.push(v.h);
    });
  });
  console.log('\n' + file + (comments ? '  (' + plural(comments, 'more place') + ': comments or spacing only)' : ''));
  groups.forEach((g, key) => {
    const name = g.chain.map(s => s.name).filter(n => !GENERIC.has(n)).pop();
    const own = g.chain[g.chain.length - 1], big = !own || own.to - own.from > BIG;
    const at = h => (h.nn ? h.na + (h.nn > 1 ? '-' + (h.na + h.nn - 1) : '') : h.na + ' (removed)');
    let where = '';
    if (name) {
      const p = luaPlaces(name);
      where = p.def.length ? places(p.def, 4) : p.use.length ? 'used at ' + places(p.use, 4) : 'NOT IN THE ADDON';
      where = (g.k === 'o' && !has.n.has(name) ? 'gone from the sim' : !has.o.has(name) ? 'new' : 'changed') + '  ->  ' + where;
    }
    console.log('  ' + key + (big ? '' : '  ' + path.basename(file) + ':' + g.hunks.map(at).join(', ')) + (where ? '  ' + where : ''));
    if (!big && !/NOT IN THE ADDON/.test(where)) return;
    if (!big) g.hunks = [g.hunks.reduce((a, h) => ({ oa: 0, on: 0, na: Math.min(a.na, h.na), nn: Math.max(a.na + a.nn, h.na + h.nn) - Math.min(a.na, h.na) }))];
    g.hunks.forEach(h => {                                  // a long function, or one the addon has not under that name: the names in each place say where it is in the Lua
      const ids = new Set(((code.o.slice(h.oa - 1, h.oa - 1 + h.on).concat(code.n.slice(h.na - 1, h.na - 1 + h.nn))).join('\n').match(/[A-Za-z_$][\w$]*/g) || [])
        .filter(w => w.length > 3 && !KEYWORDS.has(w)));
      const known = [], fresh = [];
      ids.forEach(w => {
        const p = luaPlaces(w), all = p.def.concat(p.use);
        if (all.length && all.length <= 40) known.push({ w, n: all.length, p }); else if (!all.length && !oldWords.has(w)) fresh.push(w);
      });
      known.sort((a, b) => a.n - b.n);
      if (!big && !known.length) return;
      console.log('      ' + path.basename(file) + ':' + at(h) + '  ' + known.slice(0, 4).map(x => x.w + ' ' + places(x.p.def.concat(x.p.use), 3)).join('; ') +
        (fresh.length ? (known.length ? '; ' : '') + 'new names: ' + fresh.slice(0, 5).join(', ') + (fresh.length > 5 ? ' +' + (fresh.length - 5) : '') : ''));
    });
  });
  if (!groups.size) console.log('  nothing but comments or spacing');
}

// ---- is a file of the sim used by the addon? By the WL names it defines: read by gen-data.js or present in the Lua files ----
const genData = fs.readFileSync(path.join(__dirname, 'gen-data.js'), 'utf8');
function usedNames(file, commits) {
  const names = new Set();
  commits.forEach(c => { const b = blank(show(c, file)); (b.match(/\bWL\.[A-Za-z_$][\w$]*(?=\s*=[^=])/g) || []).forEach(n => names.add(n.slice(3))); });
  const all = Array.from(names);
  return { all, used: all.filter(n => new RegExp('\\bWL\\.' + esc(n) + '(?![\\w$])').test(genData + '\n' + luaText)) };
}
function dataBlocks(text) {                                 // Data.lua by its WL names
  const o = {}; let k = '';
  text.split(/\r?\n/).forEach(l => { const m = /^(WL\.\w+) =/.exec(l); if (m) k = m[1]; o[k] = (o[k] || '') + l + '\n'; });
  return o;
}

async function main() {
  if (words[0] === 'done') {
    if (dry) { console.error('done writes Expected.lua: not with --dry'); process.exit(2); }
    if (!tool('gen-expected.js')) process.exit(1);
    const limits = tool('check-limits.js'), same = await checkEngine();
    console.log('\nsim commit ' + S.addonCommit() + '; changed in the addon:');
    console.log(cp.execFileSync('git', ['-C', ROOT, 'status', '--short', '--', 'WarlockSim', 'tools']).toString().replace(/\s+$/, '') || '  nothing');
    console.log('\n' + require('./scan-scenes.js').report() + '\n');
    warnPublic(S.addonCommitRaw());
    console.log(limits && same ? 'OK. Next: node tools/check-all.js' : 'FAIL: ' + [limits ? '' : 'check-limits', same ? '' : 'check-engine'].filter(Boolean).join(', '));
    process.exit(limits && same ? 0 : 1);
  }

  const asked = words[0] || 'HEAD', from = S.addonCommit(), to = S.shortOf(asked);
  if (!to) { console.error('The sim has no commit ' + asked); process.exit(1); }
  const fromFull = S.shortOf(from);
  if (!fromFull) { console.error('The sim has no commit ' + from + ' (WL.SIM_COMMIT): a sync cannot tell what changed since'); process.exit(1); }
  if (process.env.SIM_DIR) {
    console.log('SIM_DIR is set: Data.lua and the checks come from ' + process.env.SIM_DIR + ' as it is; the report is of its commits');
    if (to !== S.shortOf('HEAD')) { console.error('That folder is at ' + S.shortOf('HEAD') + ', not ' + to); process.exit(1); }
  }
  const left = S.simInfo(to).dirty;
  console.log('sync ' + fromFull + ' -> ' + to + (left.length ? '  (left out, not committed in the sim: ' + left.join(', ') + ')' : ''));

  warnPublic(to);
  const plus = /\+$/.test(S.addonCommitRaw());              // Data.lua holds uncommitted changes of the sim: that is no commit's data
  if (fromFull === to && plus) {
    console.log('Data.lua is NOT at that commit: it was made from the sim\'s folder with uncommitted changes (' + S.addonCommitRaw() + ').');
    if (dry) { console.log('Without --dry it is made again from the commit itself.'); return; }
    if (!tool('gen-data.js', [to])) { console.error('FAIL: gen-data.js'); process.exit(1); }
    console.log('');
    if (await checkEngine()) console.log('Next: node tools/sync.js done');
    return;
  }
  if (plus) console.log('NOTE: Data.lua was made with uncommitted changes of the sim (' + S.addonCommitRaw() + '); the report below starts at the commit ' + fromFull + ' itself');
  if (fromFull === to) {
    const d = path.join(ROOT, 'private', 'sync-' + to + '.diff');
    console.log('Data.lua is at that commit already' + (fs.existsSync(d) ? '; what changed: private/sync-' + to + '.diff' : '') + '.');
    if (dry) return;
    console.log('');
    if (await checkEngine()) console.log('Nothing to port. Next: node tools/sync.js done');
    return;
  }
  let older = false;
  try { git(['merge-base', '--is-ancestor', fromFull, to]); } catch (e) { older = true; }
  if (older) console.log('NOTE: ' + to + ' does not come after ' + fromFull + ' in the sim\'s history');
  const commits = git(['log', '--format=%h %s', fromFull + '..' + to]).trim().split('\n').filter(Boolean);
  console.log('\n' + plural(commits.length, 'commit') + ' of the sim:');
  commits.forEach(l => console.log('  ' + l));

  // the changed files
  const numbers = dirs => git(['diff', '--numstat', '--no-renames', fromFull, to, '--'].concat(dirs)).trim().split('\n').filter(Boolean)
    .map(l => { const q = l.split('\t'); return { file: q[2], add: q[0], del: q[1] }; });
  const changed = numbers(['engine', 'data']);
  changed.forEach(c => Object.assign(c, usedNames(c.file, [fromFull, to])));
  const mark = c => '  ' + (c.file + ' ').padEnd(28) + ('+' + c.add + ' -' + c.del + ' ').padEnd(12);
  const use = changed.filter(c => c.used.length || !c.all.length), not = changed.filter(c => use.indexOf(c) < 0);
  console.log('\nChanged in engine/ and data/ - used by the addon:' + (use.length ? '' : ' nothing'));
  use.forEach(c => console.log(mark(c) + (c.all.length ? c.used.length + ' of its ' + plural(c.all.length, 'name') + (c.used.length <= 4 ? ': ' + c.used.join(', ') : '') : 'defines no WL name: look yourself')));
  if (not.length) { console.log('not used (none of its WL names is in gen-data.js or WarlockSim/*.lua):'); not.forEach(c => console.log(mark(c).trimEnd())); }
  const others = numbers(['app/app.js', 'app/gear-builder.js', 'data/items.js', 'tests/retired-builds.js', 'tools/load-wl.js']).filter(c => !/^data/.test(c.file));
  if (others.length) console.log('read by the addon\'s tools too: ' + others.map(c => c.file + ' +' + c.add + ' -' + c.del).join(', '));
  const tests = git(['diff', '--name-only', '--no-renames', '--diff-filter=A', fromFull, to, '--', 'tests']).trim().split('\n').filter(Boolean);
  if (tests.length) console.log('new tests of the sim (their cases may need a scene in check-engine.js): ' + tests.map(f => path.basename(f)).join(', '));

  // what it does to Data.lua (made beside it, to look at)
  const preview = path.join(os.tmpdir(), 'warlocksim-sync-' + process.pid + '.lua'), now = path.join(os.tmpdir(), 'warlocksim-sync-' + process.pid + '-now.lua');
  let dataDiff = '';
  try {
    const r = cp.spawnSync(process.execPath, [path.join(__dirname, 'gen-data.js'), to, '--out', preview]);
    if (r.status !== 0) console.log('\ngen-data.js FAILS:\n' + (r.stderr.toString() + r.stdout).trim().replace(/^/gm, '    '));
    else {
      fs.copyFileSync(path.join(WS, 'Data.lua'), now);
      const a = dataBlocks(fs.readFileSync(now, 'utf8')), b = dataBlocks(fs.readFileSync(preview, 'utf8'));
      const diff = Object.keys(Object.assign({}, a, b)).filter(k => a[k] !== b[k] && k !== 'WL.SIM_COMMIT');
      console.log('\nData.lua: ' + (diff.length ? 'changes in ' + diff.join(', ') : 'nothing but the commit changes'));
      const d = cp.spawnSync('git', ['diff', '--no-index', '--no-ext-diff', '-U0', now, preview]);
      dataDiff = d.stdout.toString().split('\n').filter(l => /^([-+@])/.test(l) && !/^(---|\+\+\+)/.test(l)).join('\n');
    }
  } finally { [preview, now].forEach(f => fs.rmSync(f, { force: true })); }

  // the differences, as one file to read
  const cut = t => t.split('\n').map(l => (l.length > CUT ? l.slice(0, CUT) + ' ... (' + (l.length - CUT) + ' more)' : l)).join('\n');
  const diffOf = f => git(['diff', '--no-ext-diff', '--no-renames', fromFull, to, '--', f]);
  const eng = use.concat(not).filter(c => /^engine\//.test(c.file)), dat = use.filter(c => /^data\//.test(c.file));
  const text = ['# sim ' + fromFull + ' -> ' + to + '\n' + commits.map(l => '#   ' + l).join('\n') + '\n']
    .concat(eng.map(c => (not.indexOf(c) >= 0 ? '# not used by the addon:\n' : '') + diffOf(c.file)), dat.map(c => cut(diffOf(c.file))),
      dataDiff ? ['# WarlockSim/Data.lua\n' + cut(dataDiff) + '\n'] : []).join('\n');
  const out = path.join(ROOT, 'private', 'sync-' + to + '.diff');
  fs.mkdirSync(path.dirname(out), { recursive: true });
  fs.writeFileSync(out, text);
  console.log('\nprivate/sync-' + to + '.diff written: ' + text.split('\n').length + ' lines (' + eng.concat(dat).map(c => c.file).join(', ') + (dataDiff ? ', Data.lua' : '') + ')');

  const port = use.filter(c => /^engine\//.test(c.file) && show(to, c.file)), gone = use.filter(c => /^engine\//.test(c.file) && !show(to, c.file));
  if (port.length) console.log('\nThe changed functions of the engine, and where they are in WarlockSim/:');
  port.forEach(c => engineReport(c.file, fromFull, to));
  gone.forEach(c => console.log('\n' + c.file + ': the whole file is gone from the sim'));
  const scenes = () => console.log('\n' + require('./scan-scenes.js').report(to));
  if (dry) { scenes(); console.log('\n--dry: Data.lua not written, nothing checked'); return; }

  console.log('');
  if (!tool('gen-data.js', [to])) { console.error('FAIL: gen-data.js'); process.exit(1); }
  console.log('');
  const same = await checkEngine();
  scenes();
  console.log('');
  if (same) console.log('Nothing to port, as far as check-engine\'s scenes go' + (port.length ? ' (the engine did change: see above)' : '') + '. Next: node tools/sync.js done');
  else console.log('Port it, then node tools/sync.js again (only checks) or node tools/sync.js done');
}
main().catch(e => { console.error(e); process.exit(1); });
