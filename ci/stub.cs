// Stands in for cloudflared.exe (STUB_CF=ok|slow|die) or copyparty.exe (STUB_RC=n), so no real tunnel is needed.
using System; using System.Threading;
static class Stub {
  static void Main(string[] a) {
    string rc = Environment.GetEnvironmentVariable("STUB_RC"), me = System.IO.Path.GetFileNameWithoutExtension(System.Reflection.Assembly.GetExecutingAssembly().Location);
    if (me == "copyparty") { Console.WriteLine("stub copyparty exits " + rc); Environment.Exit(int.Parse(rc ?? "0")); }
    Console.CancelKeyPress += (s, e) => { e.Cancel = true; };
    string m = Environment.GetEnvironmentVariable("STUB_CF") ?? "ok";
    Console.Error.WriteLine("args " + string.Join("|", a) + " cwd " + Environment.CurrentDirectory);
    if (m != "slow") {
      Thread.Sleep(500);
      Console.Error.WriteLine("2026-01-01T00:00:00Z INF |  https://stub-" + System.Diagnostics.Process.GetCurrentProcess().Id + "-words.trycloudflare.com  |");
      if (m == "die") Environment.Exit(1);
      Console.Error.WriteLine("2026-01-01T00:00:01Z INF Registered tunnel connection connIndex=0");
    }
    Thread.Sleep(Timeout.Infinite);
  }
}
