namespace MarkdownViewer;

internal static class Program
{
    [STAThread]
    private static int Main(string[] args)
    {
        Log.Write("Main");
        bool Has(string flag) => args.Any(a => a.Equals(flag, StringComparison.OrdinalIgnoreCase));
        var quiet = Has("--quiet");

        if (Has("--register")) return FileAssociation.RegisterInteractive(quiet);
        if (Has("--unregister")) return FileAssociation.UnregisterInteractive(quiet);

        var exit = Has("--exit");          // 常駐プロセスを終了
        var background = Has("--background"); // ウィンドウを出さずに常駐 (ログオン時の事前起動用)

        string? path = args.FirstOrDefault(a => !a.StartsWith("--", StringComparison.Ordinal));
        if (path != null)
        {
            try { path = Path.GetFullPath(path); } catch { path = null; }
        }

        var message = exit ? "exit" : background ? "background" : "open\t" + path;

        // 1) 常駐プロセスがあれば渡して終了 (最速パス)
        if (SingleInstance.TrySend(message)) return 0;
        if (exit) return 0;

        // 2) 同時に複数起動された場合、1 つだけがサーバーになる
        using var mutex = new Mutex(false, SingleInstance.MutexName);
        bool owner;
        try { owner = mutex.WaitOne(0); }
        catch (AbandonedMutexException) { owner = true; }

        if (!owner && SingleInstance.TrySend(message, timeoutMs: 10000)) return 0;

        // 3) 自分が常駐プロセスになる
        ApplicationConfiguration.Initialize();
        var app = new ViewerApp();
        if (owner) SingleInstance.StartServer(app.PostMessage);

        if (background) app.PrepareSpareNow();
        else app.Open(path);

        Application.Run(app);
        if (owner) mutex.ReleaseMutex();
        return 0;
    }
}
