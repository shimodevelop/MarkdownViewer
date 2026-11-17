namespace MarkdownViewer;

internal static class AppPaths
{
    // エディションごとに別フォルダ (WebView2 のキャッシュ・プロセスも分離される)
    public static readonly string DataDir = Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), AppInfo.Name);

    public static readonly string WebViewData = Path.Combine(DataDir, "WebView2");

    public static readonly string WindowStateFile = Path.Combine(DataDir, "window.txt");
}

/// <summary>
/// 環境変数 MDVIEW_LOG にファイルパスを指定するとデバッグログを出力する。
/// ベンチマーク (bench/benchmark.ps1) はこのログの時刻から表示時間を算出する。
/// 書式: "HH:mm:ss.fff [pid] 経過ms  メッセージ" (経過 ms はプロセス起動時刻から)
/// </summary>
internal static class Log
{
    private static readonly string? LogFile = Environment.GetEnvironmentVariable("MDVIEW_LOG");
    private static readonly object Gate = new();
    private static readonly DateTime Start =
        LogFile == null ? DateTime.Now : System.Diagnostics.Process.GetCurrentProcess().StartTime;

    public static void Write(string message)
    {
        if (LogFile == null) return;
        var now = DateTime.Now;
        var line = $"{now:HH:mm:ss.fff} [{Environment.ProcessId}] {(now - Start).TotalMilliseconds,6:0}ms  {message}{Environment.NewLine}";
        lock (Gate)
        {
            // 複数プロセスが同じファイルに書くので、競合したら少し待って再試行
            for (var i = 0; i < 20; i++)
            {
                try
                {
                    File.AppendAllText(LogFile, line);
                    return;
                }
                catch (IOException)
                {
                    Thread.Sleep(2);
                }
                catch
                {
                    return;
                }
            }
        }
    }
}
