namespace MarkdownViewer;

/// <summary>v1 単独起動版: 起動ごとに独立したプロセス・ウィンドウで表示し、閉じたら終了する。</summary>
internal static class Program
{
    [STAThread]
    private static int Main(string[] args)
    {
        Log.Write("Main");
        var quiet = args.Any(a => a.Equals("--quiet", StringComparison.OrdinalIgnoreCase));

        if (args.Any(a => a.Equals("--register", StringComparison.OrdinalIgnoreCase)))
            return FileAssociation.RegisterInteractive(quiet);

        if (args.Any(a => a.Equals("--unregister", StringComparison.OrdinalIgnoreCase)))
            return FileAssociation.UnregisterInteractive(quiet);

        ApplicationConfiguration.Initialize();

        string? path = args.FirstOrDefault(a => !a.StartsWith("--", StringComparison.Ordinal));
        if (path != null)
        {
            try { path = Path.GetFullPath(path); } catch { path = null; }
        }

        Application.Run(new MainForm(path));
        return 0;
    }
}
