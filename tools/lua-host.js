// Runs the addon's Lua files outside the game (test tool only), in one of two ways:
//   LuaJIT   a real Lua 5.1 like the game's, about a hundred times faster. Its lua51.dll comes with OBS Studio; it is copied
//            into tools/.luajit (not in git) and driven by a small program built there from tools/luajit-host.cs with the C#
//            compiler that is part of Windows. Used whenever both are there.
//   fengari  a Lua 5.3 written in JavaScript: anywhere else, or with LUA_HOST=fengari.
// LUA_HOST=luajit: fail instead of falling back. What the game has and the runner lacks (the `bit` library) is supplied here.
// Two limits of the game's Lua 5.1: 200 locals (both enforce it) and 60 upvalues per function (LuaJIT enforces it; limits()
// counts them in the files).
const fs = require('fs'), path = require('path'), os = require('os'), cp = require('child_process');
const ADDON_DIR = path.join(__dirname, '..', 'WarlockSim');
const JIT_DIR = path.join(__dirname, '.luajit');

// ---- LuaJIT ----------------------------------------------------------------------------------------------------------
const DLL_FROM = [process.env.LUAJIT_DLL, 'C:\\Program Files\\obs-studio\\bin\\64bit\\lua51.dll'];
const CSC = path.join(process.env.WINDIR || 'C:\\Windows', 'Microsoft.NET', 'Framework64', 'v4.0.30319', 'csc.exe');
let jitFiles;                                               // { dll, exe }, or false: not here
function findJit() {
  if (jitFiles !== undefined) return jitFiles;
  jitFiles = false;
  if (process.platform !== 'win32') return jitFiles;
  const dll = path.join(JIT_DIR, 'lua51.dll'), exe = path.join(JIT_DIR, 'luajit-host.exe'), cs = path.join(__dirname, 'luajit-host.cs');
  try {
    if (!fs.existsSync(dll) || !fs.existsSync(exe) || fs.statSync(exe).mtimeMs < fs.statSync(cs).mtimeMs) {
      fs.mkdirSync(JIT_DIR, { recursive: true });
      if (!fs.existsSync(dll)) {
        const from = DLL_FROM.filter(f => f && fs.existsSync(f))[0];
        if (!from) return jitFiles;
        fs.copyFileSync(from, dll);
      }
      const tmp = path.join(JIT_DIR, 'build-' + process.pid + '.exe');   // several checks can build at once: the last one in place wins
      cp.execFileSync(CSC, ['/nologo', '/optimize', '/platform:x64', '/out:' + tmp, cs], { stdio: 'pipe' });
      try { fs.renameSync(tmp, exe); } catch (e) { try { fs.unlinkSync(tmp); } catch (e2) { /* left there */ } }
    }
    if (fs.existsSync(dll) && fs.existsSync(exe)) jitFiles = { dll, exe };
  } catch (e) { if (process.env.LUA_HOST === 'luajit') throw e; }
  return jitFiles;
}
const nap = ms => Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, ms);
let pipes = 0;
function newJit(files) {
  const pipe = 'warlocksim-' + process.pid + '-' + (++pipes) + '-' + Math.random().toString(36).slice(2);
  const p = cp.spawn(files.exe, [files.dll, pipe], { stdio: 'ignore', windowsHide: true });
  p.unref();
  let fd;
  for (const t = Date.now(); fd === undefined;) {
    try { fd = fs.openSync('\\\\.\\pipe\\' + pipe, 'r+'); } catch (e) { if (Date.now() - t > 20000) throw new Error('LuaJIT did not start: ' + e.message); nap(5); }
  }
  const read = n => {
    const b = Buffer.alloc(n);
    for (let at = 0; at < n;) { const k = fs.readSync(fd, b, at, n - at, null); if (!k) throw new Error('LuaJIT ended'); at += k; }
    return b;
  };
  function run(code, name) {
    const c = Buffer.from(code), m = Buffer.from(name || '=chunk'), h = Buffer.alloc(8);
    h.writeInt32LE(m.length, 0); h.writeInt32LE(c.length, 4);
    const all = Buffer.concat([h, m, c]);
    for (let at = 0; at < all.length;) at += fs.writeSync(fd, all, at, all.length - at, null);
    const r = read(5), v = read(r.readInt32LE(1));
    switch (r[0]) {
      case 1: return v[0] !== 0;
      case 2: return v.readDoubleLE(0);
      case 3: return v.toString();
      case 9: throw new Error('Lua: ' + v.toString());
      default: return null;
    }
  }
  // the same process with a new, empty Lua state (about 0.3 s less than a new process); throws when the process is gone
  run.fresh = () => {
    const h = Buffer.alloc(8);
    h.writeInt32LE(-1, 0);
    try { fs.writeSync(fd, h, 0, 8, null); read(5); } catch (e) { try { fs.closeSync(fd); } catch (e2) { /* closed */ } throw e; }
  };
  return run;
}
// The game's Lua has no jit, ffi, table.unpack ...; `bit` gives unsigned numbers, as in fengari below.
const JIT_PRELUDE = `
jit.off()   -- the interpreter: the fight's code gains nothing from compiling (16 ms a fight with it, 3 ms without)
WLX = {}
HOST = {}
do
  local b = bit
  local function u(f) return function(...) local r = f(...); if r < 0 then r = r + 4294967296 end; return r end end
  bit = { bxor = u(b.bxor), bor = u(b.bor), band = u(b.band), rshift = u(b.rshift), lshift = u(b.lshift) }
  local load = loadstring
  function HOST.load(src, name) local f = assert(load(src, name)); return f('WarlockSim', WLX) end
end
table.unpack = unpack
`;

// ---- fengari ---------------------------------------------------------------------------------------------------------
const FENGARI_PRELUDE = `
unpack = unpack or table.unpack
WLX = {}
HOST = {}
function HOST.load(src, name) local f = assert(load(src, name)); return f('WarlockSim', WLX) end
`;
function newFengari() {
  const { lua, lauxlib, lualib, to_luastring, to_jsstring } = require('fengari');
  const L = lauxlib.luaL_newstate();
  lualib.luaL_openlibs(L);
  function run(code, name) {
    if (lauxlib.luaL_loadbuffer(L, to_luastring(code), null, to_luastring(name || '=chunk')) !== lua.LUA_OK || lua.lua_pcall(L, 0, 1, 0) !== lua.LUA_OK) {
      const msg = to_jsstring(lua.lua_tostring(L, -1)); lua.lua_pop(L, 1);
      throw new Error('Lua: ' + msg);
    }
    const t = lua.lua_type(L, -1);
    let v = null;
    if (t === lua.LUA_TSTRING) v = to_jsstring(lua.lua_tostring(L, -1));
    else if (t === lua.LUA_TNUMBER) v = lua.lua_tonumber(L, -1);
    else if (t === lua.LUA_TBOOLEAN) v = lua.lua_toboolean(L, -1);
    lua.lua_pop(L, 1);
    return v;
  }
  // fengari's whole numbers are 32 bits wide and wrap around; the game's Lua 5.1 has only 64-bit floats. So the bit
  // library and math.floor / math.ceil are given here as JavaScript functions that return floats.
  const reg = (tbl, name, fn) => {
    lua.lua_getglobal(L, to_luastring(tbl));
    if (lua.lua_isnil(L, -1)) { lua.lua_pop(L, 1); lua.lua_newtable(L); lua.lua_pushvalue(L, -1); lua.lua_setglobal(L, to_luastring(tbl)); }
    lua.lua_pushjsfunction(L, LL => { const n = lua.lua_gettop(LL), a = []; for (let i = 1; i <= n; i++) a.push(lua.lua_tonumber(LL, i)); lua.lua_pushnumber(LL, fn.apply(null, a)); return 1; });
    lua.lua_setfield(L, -2, to_luastring(name)); lua.lua_pop(L, 1);
  };
  reg('bit', 'bxor', (a, b) => (a ^ b) >>> 0);
  reg('bit', 'bor', (a, b) => (a | b) >>> 0);
  reg('bit', 'band', (a, b) => (a & b) >>> 0);
  reg('bit', 'rshift', (a, n) => a >>> n);
  reg('bit', 'lshift', (a, n) => (a << n) >>> 0);
  reg('math', 'floor', Math.floor);
  reg('math', 'ceil', Math.ceil);
  return run;
}

// The most upvalues of any function in the addon's files: { n, where }. fengari compiles them (nothing is run); it counts
// the globals table (_ENV) as one upvalue of a function that uses globals, the game's Lua does not.
function mostUpvalues(files) {
  const { lua, lauxlib, to_luastring } = require('fengari');
  const L = lauxlib.luaL_newstate();
  let n = 0, where = '';
  files.forEach(f => {
    if (lauxlib.luaL_loadbuffer(L, to_luastring(fs.readFileSync(path.join(ADDON_DIR, f), 'utf8')), null, to_luastring('@' + f)) !== lua.LUA_OK) throw new Error(f + ' does not compile');
    (function walk(p) {
      if (p.upvalues.length > n) { n = p.upvalues.length; where = f + ':' + p.linedefined; }
      p.p.forEach(walk);
    })(L.stack[L.top - 1].value.p);
    lua.lua_pop(L, 1);
  });
  return { n, where };
}

// old: a runner of before that is not needed any more; its process is used again (it must not be asked anything after this).
function newLua(old) {
  const want = process.env.LUA_HOST || '';
  const files = want === 'fengari' ? false : findJit();
  if (!files && want === 'luajit') throw new Error('LuaJIT is not here (OBS Studio\'s lua51.dll and the C# compiler of Windows are needed)');
  let run = null;
  if (files && old && old.run.fresh) try { old.run.fresh(); run = old.run; } catch (e) { /* its process ended: a new one */ }
  if (!run) run = files ? newJit(files) : newFengari();
  const loaded = [];
  run(files ? JIT_PRELUDE : FENGARI_PRELUDE, '=prelude');
  const long = s => { let e = ''; while (s.indexOf(']' + e + ']') >= 0) e += '='; return '[' + e + '[\n' + s + ']' + e + ']'; };
  return {
    run, eval: run, kind: files ? 'LuaJIT' : 'fengari',
    // The addon's files in the order given, each called with the addon's name and its shared table like the game does.
    loadAddon(list) {
      list.forEach(f => {
        loaded.push(f);
        run('return HOST.load(' + long(fs.readFileSync(path.join(ADDON_DIR, f), 'utf8')) + ', "@' + f + '")', '=load ' + f);
      });
    },
    limits() {
      const m = mostUpvalues(loaded);
      return 'Most upvalues in one function: ' + m.n + ' (limit in the game: 60) at ' + m.where + (m.n > 58 ? '  <-- TOO CLOSE' : '');
    },
  };
}
module.exports = { newLua };
