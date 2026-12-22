// Everything a push needs, in one command: checks first, then install, push, release, look at the release, notes.
//   node tools/publish.js --dry --words "push when done"     checks everything, shows what it would do; changes nothing
//   node tools/publish.js --words "push when done"           does it, and stops at the first problem
// Options:
//   --words "..."   Xn's own words for this push (required: nothing is pushed without them)
//   --note "..."    the summary for private/HANDOFF.md (default: the start of the version's CHANGELOG.md entry; without a
//                   new version the subjects of the commits being pushed)
//   --short "..."   the few words for the HANDOFF's Version row (default: first sentence of the CHANGELOG.md entry)
//   --sim "..."     the words for the HANDOFF's Sim copy row (default: "its vNNN", from the changelog or the commits)
// Run it after tools/check-all.js said OK (it leaves private/check-ok.json = { tree, when, text, kind, full }, tree = the git
// tree of exactly the files it checked, kind = the Lua it ran in: LuaJIT, or a full run) and after the commit. It stops when
// the sim commit of Data.lua is not in the sim's main branch on GitHub (tools/sim-dir.js, publicState). Never forces a push. It can be run again after a stop: what is
// already done (pushed, released, noted) is found and left alone.
// Needs git and the GitHub command line tool (gh), signed in. Node only, no packages.
const fs = require('fs'), path = require('path'), os = require('os'), zlib = require('zlib'), { spawnSync } = require('child_process');
const { publicState } = require('./sim-dir.js');
const ROOT = path.join(__dirname, '..'), REPO = 'XNWLK/WarlockSIMAddon', ADDON = 'WarlockSim';
const HANDOFF = path.join(ROOT, 'private', 'HANDOFF.md'), DEVLOG = path.join(ROOT, 'private', 'DEVLOG.md'), STAMP = path.join(ROOT, 'private', 'check-ok.json');

class Stop extends Error {}
const stop = msg => { throw new Stop(msg); };

function run(cmd, args, opt) {
  const r = spawnSync(cmd, args, Object.assign({ cwd: ROOT, encoding: 'utf8', timeout: 10 * 60e3, maxBuffer: 64 << 20, windowsHide: true, env: Object.assign({}, process.env, { GIT_TERMINAL_PROMPT: '0', GH_PROMPT_DISABLED: '1' }) }, opt));
  return { code: r.error ? -1 : r.status, out: r.stdout || '', err: (r.stderr || '') + (r.error ? ' ' + r.error.message : '') };
}
function sh(cmd, args, opt) {
  const r = run(cmd, args, opt);
  if (r.code !== 0) stop(cmd + ' ' + args.join(' ') + ' failed (' + r.code + '):\n' + (r.out + r.err).trim());
  return r.out.trim();
}
const git = (...args) => sh('git', args);
const gitOk = (...args) => run('git', args).code === 0;
const lf = s => s.replace(/\r\n/g, '\n');
const read = f => fs.readFileSync(f, 'utf8');
const wait = ms => Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, ms);
const thousands = n => String(n).replace(/\B(?=(\d{3})+$)/g, ',');
function today() { const d = new Date(), p = n => String(n).padStart(2, '0'); return d.getFullYear() + '-' + p(d.getMonth() + 1) + '-' + p(d.getDate()); }

// ---- small text helpers ----

const ONES = ['', 'one', 'two', 'three', 'four', 'five', 'six', 'seven', 'eight', 'nine', 'ten', 'eleven', 'twelve', 'thirteen', 'fourteen', 'fifteen', 'sixteen', 'seventeen', 'eighteen', 'nineteen'];
const TENS = ['', '', 'twenty', 'thirty', 'forty', 'fifty', 'sixty', 'seventy', 'eighty', 'ninety'];
const ODD = { one: 'first', two: 'second', three: 'third', five: 'fifth', eight: 'eighth', nine: 'ninth', twelve: 'twelfth' };
const nth = w => ODD[w] || (/y$/.test(w) ? w.slice(0, -1) + 'ieth' : w + 'th');
function ordinal(n) {
  if (n >= 100) return n % 100 ? ONES[Math.floor(n / 100)] + '-hundred-' + ordinal(n % 100) : ONES[n / 100] + '-hundredth';
  if (n < 20) return nth(ONES[n]);
  return n % 10 ? TENS[Math.floor(n / 10)] + '-' + nth(ONES[n % 10]) : nth(TENS[n / 10]);
}
function ordinalNumber(word) { for (let n = 1; n < 1000; n++) if (ordinal(n) === word) return n; return null; }

// one line that fits into a table cell
const cell = s => s.replace(/\s+/g, ' ').replace(/\|/g, '/').trim();
function cut(s, max) {
  if (s.length <= max) return s;
  const part = s.slice(0, max), at = part.lastIndexOf('. ');
  return at > max * 0.5 ? part.slice(0, at + 1) : part.slice(0, part.lastIndexOf(' ')) + ' ...';
}
const dot = s => /[.!?)]$/.test(s) ? s : s + '.';
function newer(a, b) {
  const x = a.split('.').map(Number), y = b.split('.').map(Number);
  for (let i = 0; i < 3; i++) if (x[i] !== y[i]) return x[i] > y[i];
  return false;
}

// the newest entry of CHANGELOG.md (the same reading as tools/release.js): { version, bullets }
function newestEntry(text) {
  const m = /^## v(\d+\.\d+\.\d+)\n([\s\S]*?)(?=^## v\d+\.\d+\.\d+\n|(?![\s\S]))/m.exec(lf(text));
  if (!m) return null;
  const bullets = [];
  m[2].trim().split('\n').forEach(line => {
    if (/^[-*] /.test(line) || !bullets.length) bullets.push(line.replace(/^[-*] /, '')); else if (line.trim()) bullets[bullets.length - 1] += ' ' + line.trim().replace(/^[-*] /, '');
  });
  return { version: m[1], bullets: bullets.map(b => cell(b.replace(/\*/g, ''))).filter(Boolean) };
}

// ---- the zip ----

// All files of a zip as { name: Buffer } (stored and deflated entries, sizes and CRC checked).
function unzip(buf) {
  let end = buf.length - 22;
  while (end >= 0 && buf.readUInt32LE(end) !== 0x06054b50) end--;
  if (end < 0) stop('not a zip file');
  const files = {};
  let at = buf.readUInt32LE(end + 16);
  for (let n = buf.readUInt16LE(end + 10); n > 0; n--) {
    if (buf.readUInt32LE(at) !== 0x02014b50) stop('zip: broken list of files');
    const method = buf.readUInt16LE(at + 10), crc = buf.readUInt32LE(at + 16), packed = buf.readUInt32LE(at + 20), size = buf.readUInt32LE(at + 24);
    const nameLen = buf.readUInt16LE(at + 28), local = buf.readUInt32LE(at + 42), name = buf.toString('utf8', at + 46, at + 46 + nameLen);
    at += 46 + nameLen + buf.readUInt16LE(at + 30) + buf.readUInt16LE(at + 32);
    if (/\/$/.test(name)) continue;
    const from = local + 30 + buf.readUInt16LE(local + 26) + buf.readUInt16LE(local + 28), raw = buf.subarray(from, from + packed);
    const data = method === 0 ? raw : method === 8 ? zlib.inflateRawSync(raw) : stop('zip: unknown packing ' + method + ' of ' + name);
    if (data.length !== size || zlib.crc32(data) !== crc) stop('zip: ' + name + ' is damaged');
    if (files[name]) stop('zip: ' + name + ' is in it twice');
    files[name] = data;
  }
  return files;
}

// Compares the zip's files with the addon's folder (line ends do not count). Returns { count, problems }.
function compareZip(buf, dir) {
  const zip = unzip(buf), problems = [], noCR = b => Buffer.from(b.toString('latin1').replace(/\r/g, ''), 'latin1');
  const names = fs.readdirSync(dir, { recursive: true, withFileTypes: true }).filter(e => e.isFile())
    .map(e => path.relative(dir, path.join(e.parentPath, e.name)).replace(/\\/g, '/'));
  for (const n of names) {
    const z = zip[ADDON + '/' + n];
    if (!z) problems.push('missing in the zip: ' + n);
    else if (!noCR(z).equals(noCR(fs.readFileSync(path.join(dir, n))))) problems.push('different: ' + n);
  }
  for (const z of Object.keys(zip)) if (z.indexOf(ADDON + '/') !== 0 || names.indexOf(z.slice(ADDON.length + 1)) < 0) problems.push('too many in the zip: ' + z);
  const a = simCommit((zip[ADDON + '/Data.lua'] || '').toString()), b = simCommit(read(path.join(dir, 'Data.lua')));
  if (!b || a !== b) problems.push('SIM_COMMIT in the zip ' + a + ', in the tree ' + b);
  return { count: names.length, problems };
}
const simCommit = text => (/^WL\.SIM_COMMIT = "([^"]+)"/m.exec(text) || [])[1] || null;

// ---- the local notes ----

// Replaces the one line that begins with `start` by fn(line).
function editLine(text, start, fn) {
  const lines = text.split('\n'), hits = lines.map((l, i) => l.indexOf(start) === 0 ? i : -1).filter(i => i >= 0);
  if (hits.length !== 1) stop('private/HANDOFF.md: ' + hits.length + ' lines begin with "' + start + '", expected 1');
  const was = lines[hits[0]];
  lines[hits[0]] = fn(was);
  return { text: lines.join('\n'), was, now: lines[hits[0]] };
}
function swap(line, re, fn, what) { if (!re.test(line)) stop('private/HANDOFF.md: ' + what + ' does not look as expected: ' + line.slice(0, 200)); return line.replace(re, fn); }

const RE_GITHUB = /\*\*Local = GitHub = `([0-9a-f]{7,})`, pushed (\d{4}-\d\d-\d\d)\*\* \(([a-z-]+) push, (.*?)\): /;

// p: { short, date, words, version, released (bool), summary, brief, sim, simWords, files, restart }
function handoffEdits(text, p) {
  const rows = [];
  const edit = (start, fn) => { const e = editLine(text, start, fn); text = e.text; if (e.was !== e.now) rows.push(e); };
  const m = RE_GITHUB.exec(text);
  if (!m) stop('private/HANDOFF.md: the GitHub row has no "**Local = GitHub = `<commit>`, pushed <date>** (<nth> push, ...): "');
  const n = ordinalNumber(m[3]);
  if (!n) stop('private/HANDOFF.md: cannot count on from "' + m[3] + ' push"');
  if (m[1] === p.short) return { text, rows, ord: m[3], done: true };
  const ord = ordinal(n + 1);

  edit('# Handoff', l => swap(l, /updated \d{4}-\d\d-\d\d after the [^)]*\)/, () => 'updated ' + p.date + ' after the ' + (p.released ? 'v' + p.version : ord) + ' push)', 'the title line'));
  edit('| GitHub |', l => swap(l, RE_GITHUB, (all, commit, date, oldOrd, inner) =>
    '**Local = GitHub = `' + p.short + '`, pushed ' + p.date + '** (' + ord + ' push, Xn: "' + p.words + '"): ' + p.summary + ' Before (' + oldOrd + ', ' + date + ', ' + inner + '): ', 'the GitHub row'));
  if (p.released) edit('| Version |', l => swap(l, /^\| Version \| \*\*v([\d.]+)\*\* \(([^)]*)\): /, (all, v, inner) => {
    const now = '| Version | **v' + p.version + '** (' + p.date + ', pushed, release Latest): ';
    return v === p.version ? now : now + dot(p.brief) + ' Before it, v' + v + ' (' + inner.split(',')[0] + '): ';
  }, 'the Version row'));
  edit('| Sim copy |', l => swap(l, /^\| Sim copy \| sim commit `([0-9a-f]+\+?)`/, (all, commit) => commit === p.sim ? all
    : '| Sim copy | sim commit `' + p.sim + '` (' + p.simWords + '; next port = `git diff ' + p.sim + '..<new> -- engine data`). Before: ' + commit, 'the Sim copy row'));
  edit('| Installed |', l => swap(l, /= v[\d.]+ at `[0-9a-f]+` \((?:[^()]|\([^()]*\))*\)/, () => '= v' + p.version + ' at `' + p.short + '` (' + p.files + ' files; ' + p.restart + ')', 'the Installed row'));
  return { text, rows, ord, done: false };
}

// Newest entry: "not pushed yet" -> what happened. Headings first; only if none says it, the text below them.
function devlogEdit(text, says) {
  const lines = text.split('\n'), from = lines.findIndex(l => /^## /.test(l));
  if (from < 0) return null;
  let to = lines.findIndex((l, i) => i > from && /^## /.test(l));
  if (to < 0) to = lines.length;
  const hits = [];
  for (let i = from; i < to; i++) if (lines[i].indexOf('not pushed yet') >= 0) hits.push(i);
  const head = hits.filter(i => /^#/.test(lines[i])), use = head.length ? head : hits;
  if (!use.length) return null;
  use.forEach(i => { lines[i] = lines[i].replace(/not pushed yet/g, says); });
  return { text: lines.join('\n'), lines: use.map(i => lines[i]) };
}

// Writes all files or none: a copy beside each (.bak) first, put back if anything fails, removed at the end.
function writeNotes(list) {
  list.forEach(([file]) => fs.copyFileSync(file, file + '.bak'));
  try {
    list.forEach(([file, text]) => { fs.writeFileSync(file, text); if (read(file) !== text) throw new Error(file + ' reads back differently'); });
  } catch (e) {
    list.forEach(([file]) => fs.copyFileSync(file + '.bak', file));
    stop('writing the notes failed, the old ones are back (copies: *.bak): ' + e.message);
  }
  list.forEach(([file]) => fs.unlinkSync(file + '.bak'));
}

// "from v0.19.0 to v0.19.2 `/reload` is enough ...": the game reads the list of files only when it starts, so a .toc that
// changed (besides its version) or a new file needs a full restart.
function restartWords(version) {
  const look = rev => {
    const toc = run('git', ['show', rev + ':' + ADDON + '/WarlockSim.toc']), names = run('git', ['ls-tree', '-r', '--name-only', rev, ADDON]);
    return toc.code === 0 && names.code === 0 ? lf(toc.out).replace(/^## Version:.*\n/m, '') + names.out : null;
  };
  const head = git('rev-parse', 'HEAD'), now = look('HEAD'), tags = git('tag', '--list', 'v*', '--sort=-v:refname').split('\n').filter(t => /^v\d+\.\d+\.\d+$/.test(t) && !newer(t.slice(1), version) && git('rev-parse', t + '^{commit}') !== head);
  const same = [];
  let other = null;
  for (const t of tags.slice(0, 40)) { if (look(t) === now) same.push(t); else { other = t; break; } }
  const parts = [];
  if (same.length) parts.push('from ' + (same.length > 1 ? same[same.length - 1] + ' to ' : '') + same[0] + ' `/reload` is enough');
  if (other) parts.push('from ' + other + ' and older full restart');
  return parts.join(', ') || 'full restart to be safe';
}

// ---- the steps ----

function options(argv) {
  const o = {};
  for (let i = 0; i < argv.length; i++) {
    const a = argv[i];
    if (a === '--dry') o.dry = true;
    else if (/^--(words|note|short|sim)$/.test(a)) {
      const v = argv[++i];
      if (v === undefined || /^--/.test(v) || !v.trim()) stop(a + ' needs a text behind it');
      o[a.slice(2)] = cell(v);
    } else stop('unknown option: ' + a);
  }
  if (!o.words) stop('no --words "..." : a push needs Xn\'s own words. Nothing done.');
  return o;
}

function main(o) {
  const dry = !!o.dry, say = console.log, warnings = [], problems = [];
  // a problem stops at once; a dry run lists all of them first
  const problem = msg => { if (!dry) stop(msg); problems.push(msg); say('   PROBLEM  ' + msg); };
  const good = (what, text) => say('   ok  ' + what.padEnd(12) + text);
  const warn = msg => { warnings.push(msg); say('   NOTE  ' + msg); };

  say((dry ? 'DRY RUN, nothing is changed. ' : '') + 'Xn: "' + o.words + '"\n1. what must be true first');
  const branch = git('rev-parse', '--abbrev-ref', 'HEAD'), head = git('rev-parse', 'HEAD'), short = head.slice(0, 7), tree = git('rev-parse', 'HEAD^{tree}');
  if (branch !== 'main') problem('branch is ' + branch + ', not main'); else good('branch', 'main at ' + short);
  const origin = git('remote', 'get-url', '--push', 'origin');
  if (!/[/:]XNWLK\/WarlockSIMAddon(\.git)?\/?$/.test(origin)) problem('origin is ' + origin + ', not ' + REPO);
  const dirty = git('--no-optional-locks', 'status', '--porcelain');
  if (dirty) problem('working tree not clean:\n' + dirty.split('\n').slice(0, 10).map(l => '            ' + l).join('\n')); else good('files', 'nothing uncommitted');

  if (!dry) git('fetch', '--quiet', '--tags', 'origin');
  const remoteRef = name => (git('ls-remote', 'origin', name).split(/\s+/)[0] || '');
  let remote = remoteRef('refs/heads/main');
  if (!remote) stop('GitHub has no branch main?');
  const pushed = remote === head;
  if (pushed) good('GitHub', 'main is ' + short + ' already: nothing to push');
  else if (gitOk('merge-base', '--is-ancestor', remote, 'HEAD')) good('GitHub', 'main at ' + remote.slice(0, 7) + ', ' + git('rev-list', '--count', remote + '..HEAD') + ' commit(s) to push');
  else problem('GitHub main (' + remote.slice(0, 7) + ') has commits that are not here: look at them first');

  const version = (/^WL\.VERSION = '([^']+)'/m.exec(read(path.join(ROOT, ADDON, 'Core.lua'))) || [])[1], toc = (/^## Version:\s*(\S+)/m.exec(read(path.join(ROOT, ADDON, 'WarlockSim.toc'))) || [])[1];
  if (!version || version !== toc) stop('version: Core.lua says ' + version + ', the .toc says ' + toc);
  const tag = 'v' + version, sim = simCommit(read(path.join(ROOT, ADDON, 'Data.lua'))), entry = newestEntry(read(path.join(ROOT, 'CHANGELOG.md')));
  if (!sim) stop('no SIM_COMMIT in Data.lua');
  // only data of the public sim: Data.lua as it is, and as it was in every commit that would go up with it
  const known = {}, simState = c => known[c] || (known[c] = publicState(c)), state = simState(sim);
  if (state.ok) good('sim data', sim + ' is ' + state.why); else problem('WL.SIM_COMMIT: ' + state.why + '. The addon must not go up with it');
  if (!pushed) (gitOk('cat-file', '-e', remote + '^{commit}') ? git('rev-list', '--full-history', remote + '..HEAD', '--', ADDON + '/Data.lua').split('\n').filter(Boolean) : []).forEach(c => {
    const was = run('git', ['show', c + ':' + ADDON + '/Data.lua']), s = was.code === 0 ? simCommit(was.out) : null;
    if (was.code === 0 && s !== sim && !simState(s).ok) problem('the commit ' + c.slice(0, 7) + ' would go up too, its Data.lua: ' + simState(s).why);
  });
  const releases = JSON.parse(sh('gh', ['release', 'list', '-R', REPO, '-L', '300', '--json', 'tagName,isLatest,isDraft']));
  const hasRelease = releases.some(r => r.tagName === tag), tagRefs = git('ls-remote', '--tags', 'origin', 'refs/tags/' + tag, 'refs/tags/' + tag + '^{}').split('\n').filter(Boolean);
  const tagAt = tagRefs.length ? tagRefs[tagRefs.length - 1].split(/\s+/)[0] : '';
  if (hasRelease !== !!tagAt) problem(tag + ': ' + (hasRelease ? 'a release (draft?) without its tag' : 'the tag without a release') + ' on GitHub: to be sorted out by hand');
  const isNew = !hasRelease && !tagAt, here = tagAt === head;          // here: this very commit is the released one (an earlier run stopped later on)
  const latest = (releases.find(r => r.isLatest) || {}).tagName || 'none';
  if (!entry) problem('CHANGELOG.md has no "## vX.Y.Z" entry');
  else if (entry.version !== version) problem('CHANGELOG.md begins with v' + entry.version + ', the addon says ' + tag);
  else if (isNew && !entry.bullets.length) problem('CHANGELOG.md: the entry of ' + tag + ' is empty');
  if (isNew && latest !== 'none' && !newer(version, latest.slice(1))) problem(tag + ' is not newer than the Latest release ' + latest);
  good('version', tag + (isNew ? ', new (Latest is ' + latest + ')' : here ? ', released from this commit' : ', released before: no release this time') + ', sim ' + sim);
  if (!isNew && !here && tagAt) {
    const diff = run('git', ['diff', '--name-only', tagAt, 'HEAD', '--', ADDON]);
    if (diff.code === 0 && diff.out.trim()) warn('the addon changed since ' + tag + ' (' + diff.out.trim().split('\n').map(f => path.basename(f)).join(', ') + ') but has no new version: players do not get it');
  }

  let stamp = null;
  try { stamp = JSON.parse(read(STAMP)); } catch (e) { /* none */ }
  if (!stamp || !stamp.tree) problem('no private/check-ok.json: run node tools/check-all.js');
  else if (stamp.kind !== 'LuaJIT' && !stamp.full) problem('check-all ran without LuaJIT and with few fights (' + (stamp.kind || 'an older check-all') + ', ' + stamp.when + '): run it again with LuaJIT, or node tools/check-all.js full');
  else if (stamp.tree !== tree) problem('check-all ran on other files (tree ' + String(stamp.tree).slice(0, 7) + ', ' + stamp.when + '; this commit is tree ' + tree.slice(0, 7) + '): run it again');
  else good('check-all', 'OK on exactly these files, ' + stamp.when + ', ' + stamp.kind + (stamp.full ? ', full' : ''));
  const checkText = stamp && stamp.tree === tree ? cell(String(stamp.text || '')) : '';

  // what goes into the notes, worked out (and the rows found) before anything is pushed
  const fileCount = git('ls-tree', '-r', '--name-only', 'HEAD', ADDON).split('\n').length, released = isNew || here, date = today();
  // pushed by an earlier run that stopped later on: the commits since the last push in HANDOFF.md
  const noted = (RE_GITHUB.exec(read(HANDOFF)) || [])[1], base = !pushed ? remote : noted && gitOk('merge-base', '--is-ancestor', noted, 'HEAD') ? noted : 'HEAD~1';
  const subjects = gitOk('cat-file', '-e', base + '^{commit}') ? git('log', '--no-merges', '--format=%s', base + '..HEAD').split('\n').filter(Boolean).reverse() : [];
  const note = o.note || cut(released && entry ? entry.bullets.join(' ') : subjects.map(s => cell(s)).join('; '), 600);
  const brief = o.short || (entry && entry.bullets.length ? cut((/^.*?[.!?](?= |$)/.exec(entry.bullets[0]) || [entry.bullets[0]])[0], 200) : tag);
  // the sim's version: its commit's own subject ("v236: ..."); else the newest one named in the changelog or the commits
  let simSubject = '';
  try { simSubject = spawnSync('git', ['-C', path.join(ROOT, '..', 'wow-forever-warlock-sim'), 'log', '-1', '--format=%s', sim], { encoding: 'utf8', windowsHide: true }).stdout || ''; } catch (e) { /* no sim here */ }
  const named = ((entry && released ? entry.bullets.join(' ') : '') + ' ' + subjects.join(' ')).match(/v\d{3,}/g) || [];
  const simV = (/^(v\d+):/.exec(simSubject) || [])[1] || named.sort((a, b) => +b.slice(1) - +a.slice(1))[0];
  const simWords = o.sim || (simV ? 'its ' + simV : 'see the GitHub row');
  const notes = (zipSize, count) => {
    const summary = (released ? '**' + tag + '** = `' + short + '` (sim ' + sim + '): ' + dot(note) + ' Release **' + tag + ' Latest**, zip ' + zipSize + ' bytes, ' + count + ' files, content compared.'
      : dot(note) + ' No new version (still ' + tag + '), no release.') + (checkText ? ' ' + dot(/^check-all/.test(checkText) ? checkText : 'check-all ' + checkText) : '');
    const h = handoffEdits(read(HANDOFF), { short, date, words: o.words.replace(/"/g, "'"), version, released, summary, brief, sim, simWords, files: fileCount, restart: restartWords(version) });
    return { h, d: devlogEdit(read(DEVLOG), 'pushed, ' + short + ', ' + h.ord + ' push, ' + (released ? 'release Latest' : 'no release')) };
  };
  let plan = null;
  try { plan = notes('?', fileCount); good('notes', plan.h.done ? 'HANDOFF.md has ' + short + ' already' : 'HANDOFF.md rows found, this is the ' + plan.h.ord + ' push'); } catch (e) { if (!(e instanceof Stop)) throw e; problem(e.message); }
  if (plan && !plan.d && !plan.h.done) warn('DEVLOG.md: the newest entry does not say "not pushed yet"');

  // 2
  say('2. install into the game');
  if (dry) say('   would run tools/install.ps1 (needs "' + '0 differ")');
  else {
    const r = run('powershell.exe', ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', path.join(ROOT, 'tools', 'install.ps1')]), text = (r.out + r.err).trim();
    say(text.split(/\r?\n/).map(l => '   ' + l).join('\n'));
    if (r.code !== 0 || !/ files copied to .*, 0 differ/.test(text)) stop('install failed (' + r.code + '), nothing pushed');
    text.split(/\r?\n/).filter(l => /^NOTE: /.test(l)).forEach(l => warnings.push('install: ' + l.slice(6)));
  }

  // 3
  say('3. push');
  if (pushed) say('   nothing to push');
  else if (dry) say('   would run: git push origin main (' + remote.slice(0, 7) + ' -> ' + short + ')\n' + git('log', '--format=%h %s', remote + '..HEAD').replace(/^/gm, '      '));
  else {
    if (git('rev-parse', 'HEAD') !== head || git('--no-optional-locks', 'status', '--porcelain')) stop('the files or the commit changed while this ran: start again');
    git('push', 'origin', 'main');
    remote = remoteRef('refs/heads/main');
    if (remote !== head) stop('after the push GitHub main is ' + remote.slice(0, 7) + ', not ' + short);
    say('   GitHub main = ' + short);
  }

  // 4
  say('4. release');
  if (!isNew) say('   no new version: no release (' + tag + (here ? ' is this commit)' : ' was released before)'));
  else if (dry) say('   would run: node tools/release.js --dry, then node tools/release.js -> ' + tag + ', ' + ADDON + '-' + version + '.zip, text:\n' + (entry ? entry.bullets : []).map(b => '      - ' + cut(b, 110)).join('\n'));
  else {
    const rel = path.join(ROOT, 'tools', 'release.js');
    sh(process.execPath, [rel, '--dry']);
    say(sh(process.execPath, [rel]).split('\n').slice(-3).map(l => '   ' + l).join('\n'));
  }

  // 5
  say('5. look at the release');
  let zipSize = 0, compared = 0;
  if (!released) say('   no release this time' + (latest === tag ? ', ' + tag + ' stays Latest' : ''));
  else if (dry) say('   would download ' + tag + ' into a new temp folder and compare the zip with ' + ADDON + '/ (' + fileCount + ' files, SIM_COMMIT ' + sim + '); ' + tag + ' must be Latest' + (here ? ' (now: ' + latest + ')' : ''));
  else {
    const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'warlocksim-verify-'));
    let r = null;
    for (let i = 0; i < 4; i++) { if (i) wait(5000); r = run('gh', ['release', 'download', tag, '-R', REPO, '-D', dir, '--clobber']); if (r.code === 0) break; }
    if (r.code !== 0) stop('the release could not be downloaded: ' + (r.out + r.err).trim());
    const got = fs.readdirSync(dir), want = ADDON + '-' + version + '.zip';
    if (got.length !== 1 || got[0] !== want) stop('the release has ' + (got.join(', ') || 'no file') + ', expected ' + want + ' (' + dir + ')');
    const buf = fs.readFileSync(path.join(dir, want)), c = compareZip(buf, path.join(ROOT, ADDON));
    if (c.problems.length) stop('the zip is not the tree (' + dir + '):\n   ' + c.problems.join('\n   '));
    zipSize = buf.length; compared = c.count;
    let top = {};
    for (let i = 0; i < 4; i++) { if (i) wait(5000); top = JSON.parse(sh('gh', ['release', 'list', '-R', REPO, '-L', '1', '--json', 'tagName,isLatest']))[0] || {}; if (top.tagName === tag && top.isLatest) break; }
    if (top.tagName !== tag || !top.isLatest) stop('newest release on GitHub is ' + top.tagName + (top.isLatest ? '' : ' (not Latest)') + ', expected ' + tag + ' Latest');
    fs.rmSync(dir, { recursive: true, force: true });
    say('   zip ' + thousands(zipSize) + ' bytes, ' + compared + ' files, all the same as the tree, sim ' + sim + '; ' + tag + ' Latest');
  }

  // 6
  say('6. notes (private/HANDOFF.md, private/DEVLOG.md)');
  if (!dry) plan = notes(thousands(zipSize), compared);
  if (plan && plan.h.done) say('   HANDOFF.md says ' + short + ' already: left alone');
  else if (plan) {
    plan.h.rows.forEach(e => say('   ' + (dry ? cut(e.now, 1100) : e.now.slice(0, 120) + ' ...')));
    if (plan.d) plan.d.lines.forEach(l => say('   DEVLOG: ' + l.slice(0, 400)));
    if (dry) say('   (' + plan.h.rows.length + ' lines of HANDOFF.md, ' + (plan.d ? plan.d.lines.length : 0) + ' of DEVLOG.md would change)');
    else writeNotes([[HANDOFF, plan.h.text]].concat(plan.d ? [[DEVLOG, plan.d.text]] : []));
  }

  // 7
  if (dry) {
    say('\nDRY RUN: ' + (problems.length ? problems.length + ' problem(s), a real run would stop at the first:\n   - ' + problems.join('\n   - ') : 'nothing in the way'));
    return problems.length ? 1 : 0;
  }
  say('\nDone (' + plan.h.ord + ' push, Xn: "' + o.words + '")\n  version  ' + tag + (released ? '' : ' (no new version, no release)') + '\n  commit   ' + short + ' ' + git('log', '-1', '--format=%s') +
    (released ? '\n  release  https://github.com/' + REPO + '/releases/tag/' + tag + '\n  zip      ' + thousands(zipSize) + ' bytes, ' + compared + ' files compared, all the same' : '') +
    '\n  sim      ' + sim + '\n  install  ' + fileCount + ' files; ' + restartWords(version) + '\n  checks   ' + (checkText || '(no text in the stamp)') + '\n  notes    HANDOFF.md' + (plan.h.done ? ' (had it already)' : plan.d ? ', DEVLOG.md' : ', DEVLOG.md NOT (no "not pushed yet" in the newest entry)') +
    warnings.map(w => '\n  note     ' + w).join(''));
  return 0;
}

module.exports = { ordinal, ordinalNumber, newestEntry, unzip, compareZip, handoffEdits, devlogEdit, writeNotes, restartWords };
if (require.main === module) {
  try { process.exitCode = main(options(process.argv.slice(2))); } catch (e) {
    if (!(e instanceof Stop)) throw e;
    console.error('\nSTOPPED: ' + e.message);
    process.exitCode = 1;
  }
}
