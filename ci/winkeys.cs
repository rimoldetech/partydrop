// Drives another console window: winkeys.exe spawn|ctrlc|type|mode|screen|close
using System; using System.Runtime.InteropServices; using System.Text;
static class Con {
  [StructLayout(LayoutKind.Sequential, CharSet=CharSet.Unicode)] struct SI { public int cb; public string r1, desk, title; public int x,y,xs,ys,xc,yc,fill,flags; public short show, cb2; public IntPtr r2, i, o, e; }
  [StructLayout(LayoutKind.Sequential)] struct PI { public IntPtr hp, ht; public int pid, tid; }
  [StructLayout(LayoutKind.Sequential)] struct CSBI { public short w,h,cx,cy; public ushort attr; public short l,t,r,b,mw,mh; }
  [StructLayout(LayoutKind.Explicit)] struct REC { [FieldOffset(0)] public ushort type; [FieldOffset(4)] public int down; [FieldOffset(8)] public ushort rep; [FieldOffset(10)] public ushort vk; [FieldOffset(12)] public ushort sc; [FieldOffset(14)] public ushort ch; [FieldOffset(16)] public uint state; }
  [DllImport("kernel32", SetLastError=true)] static extern bool FreeConsole();
  [DllImport("kernel32", SetLastError=true)] static extern bool AttachConsole(uint pid);
  [DllImport("kernel32", SetLastError=true)] static extern bool SetConsoleCtrlHandler(IntPtr h, bool add);
  [DllImport("kernel32", SetLastError=true)] static extern bool GenerateConsoleCtrlEvent(uint ev, uint grp);
  [DllImport("kernel32")] static extern IntPtr GetConsoleWindow();
  [DllImport("user32", SetLastError=true)] static extern bool PostMessage(IntPtr h, uint m, IntPtr w, IntPtr l);
  [DllImport("kernel32", SetLastError=true, CharSet=CharSet.Unicode)] static extern IntPtr CreateFile(string n, uint a, uint s, IntPtr sec, uint c, uint f, IntPtr t);
  [DllImport("kernel32", SetLastError=true)] static extern bool GetConsoleMode(IntPtr h, out uint m);
  [DllImport("kernel32", SetLastError=true)] static extern bool GetConsoleScreenBufferInfo(IntPtr h, out CSBI i);
  [DllImport("kernel32", SetLastError=true, CharSet=CharSet.Unicode)] static extern bool ReadConsoleOutputCharacter(IntPtr h, [Out] StringBuilder sb, uint n, uint coord, out uint read);
  [DllImport("kernel32", SetLastError=true, CharSet=CharSet.Unicode)] static extern bool WriteConsoleInput(IntPtr h, REC[] r, uint n, out uint w);
  [DllImport("kernel32", SetLastError=true, CharSet=CharSet.Unicode)] static extern bool CreateProcess(string app, StringBuilder cmd, IntPtr a, IntPtr b, bool inh, uint fl, IntPtr env, string cwd, ref SI si, out PI pi);
  static int Main(string[] a) {
    if (a[0] == "spawn") {
      SetConsoleCtrlHandler(IntPtr.Zero, false);
      var si = new SI(); si.cb = Marshal.SizeOf(typeof(SI)); si.flags = 8; si.xc = 200; si.yc = 2000; PI pi;
      if (!CreateProcess(null, new StringBuilder(a[2]), IntPtr.Zero, IntPtr.Zero, false, 0x10, IntPtr.Zero, a[1], ref si, out pi)) { Console.Error.WriteLine("spawn " + Marshal.GetLastWin32Error()); return 1; }
      Console.WriteLine(pi.pid); return 0;
    }
    var outw = Console.Out; FreeConsole();
    if (!AttachConsole(uint.Parse(a[1]))) { outw.WriteLine("attach-failed " + Marshal.GetLastWin32Error()); return 1; }
    IntPtr hin = CreateFile("CONIN$", 0xC0000000, 3, IntPtr.Zero, 3, 0, IntPtr.Zero), hout = CreateFile("CONOUT$", 0xC0000000, 3, IntPtr.Zero, 3, 0, IntPtr.Zero);
    switch (a[0]) {
      case "ctrlc": SetConsoleCtrlHandler(IntPtr.Zero, true); GenerateConsoleCtrlEvent(0, 0); System.Threading.Thread.Sleep(300); break;
      case "close": SetConsoleCtrlHandler(IntPtr.Zero, true); outw.WriteLine("post " + PostMessage(GetConsoleWindow(), 0x10, IntPtr.Zero, IntPtr.Zero)); break;
      case "mode": { uint i, o; GetConsoleMode(hin, out i); GetConsoleMode(hout, out o); outw.WriteLine("in=0x" + i.ToString("x") + " out=0x" + o.ToString("x")); break; }
      case "type": {
        string s = a[2] + "\r"; var r = new REC[s.Length * 2];
        for (int i = 0; i < s.Length; i++) for (int d = 0; d < 2; d++) { r[i*2+d].type = 1; r[i*2+d].down = 1 - d; r[i*2+d].rep = 1; r[i*2+d].ch = s[i]; r[i*2+d].vk = (ushort)(s[i] == '\r' ? 13 : 0); }
        uint w; WriteConsoleInput(hin, r, (uint)r.Length, out w); break; }
      case "screen": {
        CSBI b; GetConsoleScreenBufferInfo(hout, out b); var all = new StringBuilder();
        for (int y = 0; y <= b.cy; y++) { var sb = new StringBuilder(b.w + 1); uint n; ReadConsoleOutputCharacter(hout, sb, (uint)b.w, (uint)(y << 16), out n); all.AppendLine(sb.ToString().TrimEnd()); }
        outw.Write(all.ToString()); break; }
    }
    outw.Flush(); return 0;
  }
}
