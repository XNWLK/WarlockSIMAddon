// A small program that runs Lua code in LuaJIT (lua51.dll) for the checks (tools/lua-host.js starts it and builds it when needed).
//   luajit-host.exe <path of lua51.dll> <name of a pipe>
// Asked through the pipe: name length, code length (4 bytes each), name, code. Answer: type (1 byte: 0 nil, 1 boolean,
// 2 number, 3 text, 9 error), length (4 bytes), the value. A name length of -1: throw the Lua state away, a new one from here
// on (answer: nil). Ends when the pipe is closed.
using System;
using System.IO;
using System.IO.Pipes;
using System.Runtime.InteropServices;
static class Host {
  const string D = "lua51.dll";
  const CallingConvention C = CallingConvention.Cdecl;
  [DllImport("kernel32", CharSet = CharSet.Unicode)] static extern IntPtr LoadLibrary(string path);
  [DllImport(D, CallingConvention = C)] static extern IntPtr luaL_newstate();
  [DllImport(D, CallingConvention = C)] static extern void luaL_openlibs(IntPtr L);
  [DllImport(D, CallingConvention = C)] static extern void lua_close(IntPtr L);
  [DllImport(D, CallingConvention = C)] static extern int luaL_loadbuffer(IntPtr L, byte[] b, UIntPtr n, byte[] name);
  [DllImport(D, CallingConvention = C)] static extern int lua_pcall(IntPtr L, int nargs, int nres, int err);
  [DllImport(D, CallingConvention = C)] static extern int lua_type(IntPtr L, int i);
  [DllImport(D, CallingConvention = C)] static extern IntPtr lua_tolstring(IntPtr L, int i, out UIntPtr n);
  [DllImport(D, CallingConvention = C)] static extern double lua_tonumber(IntPtr L, int i);
  [DllImport(D, CallingConvention = C)] static extern int lua_toboolean(IntPtr L, int i);
  [DllImport(D, CallingConvention = C)] static extern void lua_settop(IntPtr L, int i);
  static byte[] Text(IntPtr L) {
    UIntPtr n; IntPtr p = lua_tolstring(L, -1, out n);
    byte[] b = new byte[p == IntPtr.Zero ? 0 : (int)n];
    if (b.Length > 0) Marshal.Copy(p, b, 0, b.Length);
    return b;
  }
  static byte[] Read(Stream s, int n) {
    byte[] b = new byte[n];
    for (int at = 0; at < n; ) { int k = s.Read(b, at, n - at); if (k <= 0) return null; at += k; }
    return b;
  }
  static int Main(string[] a) {
    if (LoadLibrary(a[0]) == IntPtr.Zero) return 2;
    using (var s = new NamedPipeServerStream(a[1], PipeDirection.InOut, 1, PipeTransmissionMode.Byte, PipeOptions.None, 1 << 16, 1 << 16)) {
      s.WaitForConnection();
      IntPtr L = luaL_newstate();
      luaL_openlibs(L);
      while (true) {
        byte[] h = Read(s, 8);
        if (h == null) return 0;
        if (BitConverter.ToInt32(h, 0) == -1) {
          lua_close(L); L = luaL_newstate(); luaL_openlibs(L);
          s.Write(new byte[5], 0, 5); s.Flush();
          continue;
        }
        byte[] name = Read(s, BitConverter.ToInt32(h, 0)), code = Read(s, BitConverter.ToInt32(h, 4));
        if (name == null || code == null) return 0;
        byte type = 0; byte[] v = new byte[0];
        byte[] z = new byte[name.Length + 1]; name.CopyTo(z, 0);
        if (luaL_loadbuffer(L, code, (UIntPtr)code.Length, z) != 0 || lua_pcall(L, 0, 1, 0) != 0) { type = 9; v = Text(L); }
        else {
          int t = lua_type(L, -1);
          if (t == 1) { type = 1; v = new byte[] { (byte)lua_toboolean(L, -1) }; }
          else if (t == 3) { type = 2; v = BitConverter.GetBytes(lua_tonumber(L, -1)); }
          else if (t == 4) { type = 3; v = Text(L); }
        }
        lua_settop(L, 0);
        byte[] o = new byte[5 + v.Length];
        o[0] = type; BitConverter.GetBytes(v.Length).CopyTo(o, 1); v.CopyTo(o, 5);
        s.Write(o, 0, o.Length); s.Flush();
      }
    }
  }
}
