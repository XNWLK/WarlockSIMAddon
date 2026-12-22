// Which folder of the DPS sim a tool reads, so that another chat's unfinished or newer work there does not reach the checks.
//   simDir(commit)   the folder. commit left out: the commit the addon is at (WL.SIM_COMMIT in WarlockSim/Data.lua)
//   publicState(commit)  { ok, why }: is that sim commit in the sim's main branch on GitHub (tools/publish.js stops if not)
//   simInfo(commit)  { dir, commit (short; null with SIM_DIR), snapshot, head, dirty (files of the sim changed and not committed) }
// SIM_DIR set: that folder as it is. Else the sim's own folder (../wow-forever-warlock-sim) if it is at that commit with
// nothing changed in the parts below; else a snapshot of the commit, kept in private/sim-cache/<commit> (delete it any time).
// The sim's folder is only read: no git command here changes anything in it.
const fs = require('fs'), path = require('path'), cp = require('child_process');
const ROOT = path.join(__dirname, '..');
const HOME = path.join(ROOT, '..', 'wow-forever-warlock-sim');
const CACHE = path.join(ROOT, 'private', 'sim-cache');
const PARTS = ['engine', 'data', 'app', 'tools', 'tests', 'index.html'];      // everything the addon's tools read of the sim
const RAW = 'research/raw/wowhead_forever_talents-classic_dv27.js';           // gen-data only; not in the sim's git
const REPO = process.env.SIM_DIR ? path.resolve(process.env.SIM_DIR) : HOME;  // for git: commits, differences
const nap = ms => Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, ms);

function git(args) {
  return cp.execFileSync('git', ['--no-optional-locks', '-C', REPO].concat(args), { stdio: ['ignore', 'pipe', 'pipe'], maxBuffer: 1 << 29, windowsHide: true });
}
const gitText = args => git(args).toString().trim();
function shortOf(commit) {                                  // null: the sim's git does not have it
  try { return gitText(['rev-parse', '--short', '--verify', '--quiet', commit + '^{commit}']) || null; } catch (e) { return null; }
}
function addonCommitRaw() {                                 // the commit WarlockSim/Data.lua was made from, with its "+" (= with uncommitted changes)
  const m = /WL\.SIM_COMMIT = "([^"]*)"/.exec(fs.readFileSync(path.join(ROOT, 'WarlockSim', 'Data.lua'), 'utf8'));
  if (!m) throw new Error('WL.SIM_COMMIT not found in WarlockSim/Data.lua');
  return m[1];
}
const addonCommit = () => addonCommitRaw().replace(/\+$/, '');
// Is a sim commit public, i.e. in the main branch of the sim on GitHub? The addon must not carry data of any other one (the
// sim's folder also has branches that are only on this computer). { ok, why }. Asks the sim's own git what it knows of
// GitHub, and GitHub itself (ls-remote, nothing is downloaded) when that is not enough; what cannot be proven is not ok.
// Always the sim's own folder, whatever SIM_DIR says.
const SIM_REPO = /[/:]XNWLK\/WarlockSIM(\.git)?\/?$/i;
function publicState(commit, home) {
  const run = (a, timeout) => {
    const r = cp.spawnSync('git', ['--no-optional-locks', '-C', home || HOME].concat(a), { encoding: 'utf8', timeout, windowsHide: true, env: Object.assign({}, process.env, { GIT_TERMINAL_PROMPT: '0', GIT_NO_LAZY_FETCH: '1' }) });
    return { ok: r.status === 0, code: r.status, out: (r.stdout || '').trim() };
  };
  const no = why => ({ ok: false, why });
  if (!commit) return no('no sim commit is named');
  if (/\+$/.test(commit)) return no(commit + ': made from a sim folder with uncommitted changes, which are in no commit');
  const full = /^[0-9a-f]{7,40}$/.test(commit) ? run(['rev-parse', '--verify', '--quiet', commit + '^{commit}']) : { ok: false };
  if (!full.ok || !full.out) return no('the sim\'s folder does not know the commit ' + commit);
  const url = run(['remote', 'get-url', 'origin']);
  if (!url.ok || !SIM_REPO.test(url.out)) return no('the sim\'s folder has another origin (' + (url.out || 'none') + '), so what is public cannot be told');
  const inside = ref => run(['merge-base', '--is-ancestor', full.out, ref]).code;       // 0 yes, 1 no, else git does not know
  if (inside('refs/remotes/origin/main') === 0) return { ok: true, why: 'in the sim\'s main on GitHub' };
  const ls = run(['ls-remote', 'origin', 'refs/heads/main'], 30000), top = (/^([0-9a-f]{40})\s+refs\/heads\/main$/m.exec(ls.out) || [])[1];
  if (!ls.ok || !top) return no('sim commit ' + commit + ' is not in what the sim\'s folder last saw of GitHub, and GitHub did not answer');
  const there = inside(top);
  if (there === 0) return { ok: true, why: 'in the sim\'s main on GitHub (asked just now)' };
  if (there === 1) return no('sim commit ' + commit + ' is NOT in the sim\'s main on GitHub (' + top.slice(0, 7) + '): it is only on this computer');
  return no('sim commit ' + commit + ' cannot be proven public: GitHub\'s main (' + top.slice(0, 7) + ') is not in the sim\'s folder yet (the sim\'s own chat has to fetch or push)');
}
function dirtyFiles() {
  return git(['-c', 'core.quotePath=false', 'status', '--porcelain', '--'].concat(PARTS)).toString().split('\n').filter(Boolean).map(l => l.slice(3).trim());
}
// Into a folder of its own first, then renamed: several checks can make it at once, the first one in place wins.
function makeSnapshot(commit, dir) {
  const tmp = path.join(CACHE, '.tmp-' + commit + '-' + process.pid + '-' + Math.random().toString(36).slice(2));
  fs.mkdirSync(tmp, { recursive: true });
  try {
    const tarExe = process.platform === 'win32' ? path.join(process.env.WINDIR || 'C:\\Windows', 'System32', 'tar.exe') : 'tar';
    const tar = git(['archive', '--format=tar', commit, '--'].concat(PARTS));
    cp.execFileSync(tarExe, ['-xf', '-'], { cwd: tmp, input: tar, stdio: ['pipe', 'ignore', 'pipe'], windowsHide: true });
    for (let i = 0; !fs.existsSync(dir); i++) {
      try { fs.renameSync(tmp, dir); } catch (e) { if (i >= 40 && !fs.existsSync(dir)) throw e; nap(50); }   // a virus scanner can hold it for a moment
    }
  } finally { fs.rmSync(tmp, { recursive: true, force: true, maxRetries: 5 }); }
}
// The archived talent data (gen-data), put into the snapshot from the sim's folder if it is there.
function addRaw(dir) {
  const to = path.join(dir, RAW), from = path.join(HOME, RAW), tmp = to + '.' + process.pid;
  if (fs.existsSync(to) || !fs.existsSync(from)) return;
  fs.mkdirSync(path.dirname(to), { recursive: true });
  fs.copyFileSync(from, tmp);
  try { fs.renameSync(tmp, to); } catch (e) { fs.rmSync(tmp, { force: true }); if (!fs.existsSync(to)) throw e; }
}
// Where the archived talent data is: in that folder, or (SIM_DIR: another worktree has no research/raw) in the sim's own.
function rawFile(dir) { return [path.join(dir, RAW), path.join(HOME, RAW)].filter(f => fs.existsSync(f))[0] || null; }

function simInfo(commit) {
  if (process.env.SIM_DIR) return { dir: REPO, commit: null, snapshot: false, head: shortOf('HEAD'), dirty: [] };
  if (!fs.existsSync(path.join(HOME, '.git'))) throw new Error('the sim\'s folder is not there: ' + HOME + ' (or set SIM_DIR)');
  const asked = commit || addonCommit(), want = shortOf(asked), head = shortOf('HEAD'), dirty = dirtyFiles();
  const dir = path.join(CACHE, want || asked);
  if (!want && !(/^[0-9a-f]{7,}$/.test(asked) && fs.existsSync(dir))) throw new Error('the sim has no commit ' + asked);
  const info = { dir: HOME, commit: want || asked, snapshot: false, head, dirty };
  if (want === head && !dirty.length) return info;
  if (!fs.existsSync(dir)) makeSnapshot(want, dir);
  addRaw(dir);
  info.dir = dir; info.snapshot = true;
  return info;
}
function simDir(commit) {
  const i = simInfo(commit);
  if (i.snapshot) console.log('sim: commit ' + i.commit + ' from private/sim-cache (the sim\'s folder ' + (i.head === i.commit ? 'has uncommitted changes: ' + i.dirty.length + ' files' : 'is at ' + i.head) + ')');
  return i.dir;
}
module.exports = { simDir, simInfo, addonCommit, addonCommitRaw, publicState, shortOf, git, rawFile, REPO, RAW };
