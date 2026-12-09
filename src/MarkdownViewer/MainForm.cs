using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Text;
using Microsoft.Web.WebView2.Core;
using Microsoft.Web.WebView2.WinForms;
using Microsoft.Win32;

namespace MarkdownViewer;

internal sealed class MainForm : Form
{
    private const string AppTitle = AppInfo.DisplayName;

    private const string Csp =
        "default-src 'self'; " +
        "script-src " + PathMap.Origin + PathMap.AppPrefix + "; " +
        "style-src 'self' 'unsafe-inline'; " +
        "img-src 'self' data: https: http:; " +
        "media-src 'self' https:; " +
        "font-src 'self' data:; " +
        "connect-src 'none'; object-src 'none'; frame-src 'self' https:";

    private static readonly Dictionary<string, string> Mime = new(StringComparer.OrdinalIgnoreCase)
    {
        [".html"] = "text/html; charset=utf-8", [".htm"] = "text/html; charset=utf-8",
        [".css"] = "text/css; charset=utf-8", [".js"] = "text/javascript; charset=utf-8",
        [".json"] = "application/json", [".txt"] = "text/plain; charset=utf-8",
        [".png"] = "image/png", [".jpg"] = "image/jpeg", [".jpeg"] = "image/jpeg",
        [".gif"] = "image/gif", [".webp"] = "image/webp", [".svg"] = "image/svg+xml",
        [".bmp"] = "image/bmp", [".ico"] = "image/x-icon", [".avif"] = "image/avif",
        [".mp4"] = "video/mp4", [".webm"] = "video/webm", [".mp3"] = "audio/mpeg",
        [".wav"] = "audio/wav", [".ogg"] = "audio/ogg", [".pdf"] = "application/pdf",
        [".woff"] = "font/woff", [".woff2"] = "font/woff2", [".ttf"] = "font/ttf",
    };

    private readonly ViewerApp _app;
    private readonly WebView2 _web;
    private readonly System.Windows.Forms.Timer _reloadTimer;
    private readonly bool _dark;
    private Task? _initTask;
    private TaskCompletionSource? _navDone;
    private FileSystemWatcher? _watcher;
    private bool _contentShownRaised;

    /// <summary>最初のページを表示し終えたとき (スペア準備のタイミング)。</summary>
    public event Action? ContentShown;

    public string? CurrentPath { get; private set; }

    public MainForm(ViewerApp app)
    {
        _app = app;
        _dark = IsSystemDark();

        Text = AppTitle;
        Icon = app.AppIcon;
        BackColor = _dark ? Color.FromArgb(13, 17, 23) : Color.White;
        StartPosition = FormStartPosition.Manual;
        Size = new Size(1000, 800);

        _web = new WebView2
        {
            Dock = DockStyle.Fill,
            DefaultBackgroundColor = BackColor,
        };
        Controls.Add(_web);

        _reloadTimer = new System.Windows.Forms.Timer { Interval = 200 };
        _reloadTimer.Tick += (_, _) =>
        {
            _reloadTimer.Stop();
            _web.CoreWebView2?.Reload();
        };
    }

    protected override void OnHandleCreated(EventArgs e)
    {
        base.OnHandleCreated(e);
        if (_dark)
        {
            int on = 1;
            DwmSetWindowAttribute(Handle, 20 /* DWMWA_USE_IMMERSIVE_DARK_MODE */, ref on, sizeof(int));
        }
    }

    protected override void OnShown(EventArgs e)
    {
        base.OnShown(e);
        Log.Write("WINDOW"); // ベンチマーク用: ウィンドウが初めて画面に出た時点
    }

    // ------------------------------------------------------------------ lifecycle

    private Task InitializeAsync() => _initTask ??= InitializeCoreAsync();

    private async Task InitializeCoreAsync()
    {
        _ = _web.Handle; // 非表示のままでもウィンドウハンドルを作って WebView2 を初期化できるようにする
        var env = await _app.GetEnvironmentAsync();
        Log.Write("env ready " + env.BrowserVersionString);
        await _web.EnsureCoreWebView2Async(env);
        Log.Write("core ready");

        var core = _web.CoreWebView2;
        var st = core.Settings;
        st.IsStatusBarEnabled = false;
        st.IsWebMessageEnabled = true;
        st.IsPasswordAutosaveEnabled = false;
        st.IsGeneralAutofillEnabled = false;
#if !DEBUG
        st.AreDevToolsEnabled = false;
#endif

        core.AddWebResourceRequestedFilter(PathMap.Origin + "/*", CoreWebView2WebResourceContext.All);
        core.WebResourceRequested += OnWebResourceRequested;
        core.NavigationStarting += OnNavigationStarting;
        core.NewWindowRequested += OnNewWindowRequested;
        core.SourceChanged += (_, _) => OnSourceChanged();
        core.WebMessageReceived += OnWebMessageReceived;
        // DOM 構築が終われば表示してよい (画像の読み込み完了までは待たない)
        core.DOMContentLoaded += (_, _) =>
        {
            Log.Write("DOMContentLoaded");
            SendNavState();
            _navDone?.TrySetResult();
        };
        // ページ内リンク (#見出し) の移動では DOMContentLoaded が来ないので、履歴の変化でも通知する
        core.HistoryChanged += (_, _) => SendNavState();
        core.NavigationCompleted += (_, a) =>
        {
            Log.Write($"NavigationCompleted ok={a.IsSuccess} status={a.WebErrorStatus} http={a.HttpStatusCode}");
            _navDone?.TrySetResult();
        };
        core.ProcessFailed += (_, a) =>
        {
            if (a.ProcessFailedKind == CoreWebView2ProcessFailedKind.BrowserProcessExited)
                _app.OnBrowserProcessExited();
        };
    }

    /// <summary>非表示のまま WebView2 を初期化し、低メモリ状態で待機する。</summary>
    public async void PrepareAsSpare()
    {
        try
        {
            await InitializeAsync();
            if (Visible || IsDisposed) return;
            var core = _web.CoreWebView2;

            // 同一オリジンのページを先に読み込んで、レンダラープロセスと CSS/JS キャッシュを温めておく
            _navDone = new TaskCompletionSource();
            core.Navigate(PathMap.Origin + PathMap.AppPrefix + "spare.html");
            await Task.WhenAny(_navDone.Task, Task.Delay(3000));
            if (Visible || IsDisposed) return;

            core.MemoryUsageTargetLevel = CoreWebView2MemoryUsageTargetLevel.Low;
            await core.TrySuspendAsync();
            Log.Write("spare ready (suspended)");
        }
        catch (Exception ex)
        {
            Log.Write("spare failed: " + ex.Message);
        }
    }

    /// <summary>
    /// ドキュメントを表示する。waitForContent = true (スペア使用時) は描画完了まで
    /// ウィンドウを出さないので、白画面を挟まずに内容が表示される。
    /// </summary>
    public async void ShowDocument(string? path, bool waitForContent)
    {
        Text = path != null ? Path.GetFileName(path) + " - " + AppTitle : AppTitle;
        if (!waitForContent) ShowAndActivate();

        try
        {
            await InitializeAsync();
        }
        catch (Exception ex)
        {
            ShowAndActivate();
            MessageBox.Show(this,
                "WebView2 ランタイムを初期化できませんでした。\n" +
                "Microsoft Edge WebView2 Runtime がインストールされているか確認してください。\n\n" + ex.Message,
                AppTitle, MessageBoxButtons.OK, MessageBoxIcon.Error);
            Close();
            return;
        }

        var core = _web.CoreWebView2;
        if (core.IsSuspended) core.Resume();
        core.MemoryUsageTargetLevel = CoreWebView2MemoryUsageTargetLevel.Normal;

        _navDone = new TaskCompletionSource();
        if (path != null) OpenPath(path);
        else NavigateTo(PathMap.Origin + PathMap.AppPrefix + "welcome.html");

        await Task.WhenAny(_navDone.Task, Task.Delay(waitForContent ? 500 : 3000));
        ShowAndActivate();
        Log.Write("READY"); // ベンチマーク用: ウィンドウが表示され、内容が描画可能になった時点

        if (!_contentShownRaised)
        {
            _contentShownRaised = true;
            ContentShown?.Invoke();
        }
    }

    private void ShowAndActivate()
    {
        if (IsDisposed) return;
        if (!Visible) Show();
        Activate();
    }

    public void BringToForeground()
    {
        if (WindowState == FormWindowState.Minimized) WindowState = FormWindowState.Normal;
        Activate();
    }

    // ------------------------------------------------------------------ navigation

    private void OpenPath(string path)
    {
        if (Directory.Exists(path))
        {
            var readme = FindIndex(path);
            if (readme == null) { ShellOpen(path); return; }
            path = readme;
        }
        NavigateTo(PathMap.ToUrl(path));
    }

    /// <summary>
    /// スペア準備用ページを表示中なら、その履歴を置き換えて移動する。
    /// (通常の Navigate だと準備用ページが履歴に残り、最初の文書でも「戻る」が有効になってしまう)
    /// </summary>
    private void NavigateTo(string url)
    {
        var core = _web.CoreWebView2;
        if (core == null) return;
        if (core.Source.EndsWith(PathMap.AppPrefix + "spare.html", StringComparison.OrdinalIgnoreCase))
            _ = core.ExecuteScriptAsync("location.replace(" + System.Text.Json.JsonSerializer.Serialize(url) + ")");
        else
            core.Navigate(url);
    }

    /// <summary>戻る／進むボタンの状態をページ (viewer.js) に知らせる。</summary>
    private void SendNavState()
    {
        var core = _web.CoreWebView2;
        if (core == null) return;
        try
        {
            var state = $"nav:{(core.CanGoBack ? 1 : 0)}{(core.CanGoForward ? 1 : 0)}";
            Log.Write("NavState " + state + " " + core.Source);
            core.PostWebMessageAsString(state);
        }
        catch
        {
            // ページ遷移中などで送れない場合は次の通知で反映される
        }
    }

    private static string? FindIndex(string dir)
    {
        foreach (var name in new[] { "README.md", "readme.md", "Readme.md", "index.md" })
        {
            var p = Path.Combine(dir, name);
            if (File.Exists(p)) return p;
        }
        return null;
    }

    private void OnNavigationStarting(object? sender, CoreWebView2NavigationStartingEventArgs e)
    {
        if (!Uri.TryCreate(e.Uri, UriKind.Absolute, out var uri)) return;
        if (!TryHandleNavigation(uri)) e.Cancel = true;
        Log.Write("NavigationStarting " + e.Uri + " cancel=" + e.Cancel);
    }

    private void OnNewWindowRequested(object? sender, CoreWebView2NewWindowRequestedEventArgs e)
    {
        e.Handled = true;
        if (!Uri.TryCreate(e.Uri, UriKind.Absolute, out var uri)) return;
        if (TryHandleNavigation(uri)) _web.CoreWebView2.Navigate(e.Uri);
    }

    /// <summary>true = WebView 内で表示してよい / false = キャンセル (必要なら外部で開く)</summary>
    private bool TryHandleNavigation(Uri uri)
    {
        if (PathMap.IsOurs(uri))
        {
            if (PathMap.IsAppResource(uri))
            {
                // スペア準備用ページには「戻る」で戻らせない
                return !(Visible && uri.AbsolutePath.EndsWith("/spare.html", StringComparison.OrdinalIgnoreCase));
            }
            var local = PathMap.FromUri(uri);
            if (local == null) return true; // 404 を表示
            if (MarkdownRenderer.IsMarkdown(local) || !File.Exists(local) && !Directory.Exists(local)) return true;
            if (Directory.Exists(local))
            {
                var readme = FindIndex(local);
                if (readme != null) BeginInvoke(() => OpenPath(readme));
                else ShellOpen(local);
                return false;
            }
            ShellOpen(local); // .md 以外のローカルファイルは関連付けアプリで開く
            return false;
        }

        if (uri.IsFile)
        {
            // ドラッグ＆ドロップされたファイル
            var local = uri.LocalPath;
            if (MarkdownRenderer.IsMarkdown(local) || Directory.Exists(local)) BeginInvoke(() => OpenPath(local));
            else ShellOpen(local);
            return false;
        }

        if (uri.Scheme is "http" or "https" or "mailto")
        {
            ShellOpen(uri.AbsoluteUri);
            return false;
        }

        return uri.Scheme is "about" or "data";
    }

    private void OnSourceChanged()
    {
        if (!Uri.TryCreate(_web.CoreWebView2.Source, UriKind.Absolute, out var uri) || !PathMap.IsOurs(uri) || PathMap.IsAppResource(uri))
        {
            CurrentPath = null;
            Text = AppTitle;
            StopWatching();
            return;
        }
        var path = PathMap.FromUri(uri);
        if (path == null) return;
        Text = Path.GetFileName(path) + " - " + AppTitle;
        if (!string.Equals(path, CurrentPath, StringComparison.OrdinalIgnoreCase))
        {
            CurrentPath = path;
            Watch(path);
        }
    }

    // ------------------------------------------------------------------ resources

    private void OnWebResourceRequested(object? sender, CoreWebView2WebResourceRequestedEventArgs e)
    {
        Log.Write("Request " + e.Request.Uri);
        var env = _web.CoreWebView2.Environment;
        Uri uri;
        try { uri = new Uri(e.Request.Uri); }
        catch { return; }

        try
        {
            if (PathMap.IsAppResource(uri))
            {
                var name = uri.AbsolutePath[PathMap.AppPrefix.Length..];
                var stream = AppResources.Open(name);
                e.Response = stream == null
                    ? NotFound(env, uri)
                    : Respond(env, 200, "OK", stream, MimeOf(name), isHtml: name.EndsWith(".html", StringComparison.OrdinalIgnoreCase), cache: true);
                return;
            }

            var path = PathMap.FromUri(uri);
            if (path == null || !File.Exists(path))
            {
                e.Response = NotFound(env, uri);
                return;
            }

            if (MarkdownRenderer.IsMarkdown(path))
            {
                var html = _app.Renderer.RenderPage(path);
                Log.Write("Rendered " + html.Length + " chars");
                e.Response = Respond(env, 200, "OK", new MemoryStream(Encoding.UTF8.GetBytes(html)), "text/html; charset=utf-8", isHtml: true, cache: false);
                return;
            }

            var fs = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete);
            e.Response = Respond(env, 200, "OK", fs, MimeOf(path), isHtml: false, cache: false);
        }
        catch (Exception ex)
        {
            var html = MarkdownRenderer.ErrorPage("読み込みエラー", ex.Message);
            e.Response = Respond(env, 500, "Error", new MemoryStream(Encoding.UTF8.GetBytes(html)), "text/html; charset=utf-8", isHtml: true, cache: false);
        }
    }

    private static CoreWebView2WebResourceResponse NotFound(CoreWebView2Environment env, Uri uri)
    {
        var shown = PathMap.FromUri(uri) ?? uri.ToString();
        var html = MarkdownRenderer.ErrorPage("ファイルが見つかりません", shown);
        return Respond(env, 404, "Not Found", new MemoryStream(Encoding.UTF8.GetBytes(html)), "text/html; charset=utf-8", isHtml: true, cache: false);
    }

    private static CoreWebView2WebResourceResponse Respond(CoreWebView2Environment env, int status, string reason, Stream body, string mime, bool isHtml, bool cache)
    {
        var headers = "Content-Type: " + mime +
                      (cache ? "\r\nCache-Control: max-age=31536000, immutable" : "\r\nCache-Control: no-store") +
                      (isHtml ? "\r\nContent-Security-Policy: " + Csp : "");
        return env.CreateWebResourceResponse(body, status, reason, headers);
    }

    private static string MimeOf(string path) =>
        Mime.TryGetValue(Path.GetExtension(path), out var m) ? m : "application/octet-stream";

    // ------------------------------------------------------------------ messages from page (viewer.js)

    private void OnWebMessageReceived(object? sender, CoreWebView2WebMessageReceivedEventArgs e)
    {
        string? msg;
        try { msg = e.TryGetWebMessageAsString(); } catch { return; }
        switch (msg)
        {
            case "open": ShowOpenDialog(); break;
            case "close": Close(); break;
            case "explorer":
                if (CurrentPath != null) Process.Start("explorer.exe", $"/select,\"{CurrentPath}\"");
                break;
        }
    }

    private void ShowOpenDialog()
    {
        using var dlg = new OpenFileDialog
        {
            Title = "Markdown ファイルを開く",
            Filter = "Markdown (*.md;*.markdown)|" + string.Join(";", MarkdownRenderer.Extensions.Select(x => "*" + x)) + "|すべてのファイル (*.*)|*.*",
            InitialDirectory = CurrentPath != null ? Path.GetDirectoryName(CurrentPath) : null,
        };
        if (dlg.ShowDialog(this) == DialogResult.OK) OpenPath(dlg.FileName);
    }

    // ------------------------------------------------------------------ auto reload

    private void Watch(string path)
    {
        StopWatching();
        try
        {
            var w = new FileSystemWatcher(Path.GetDirectoryName(path)!, Path.GetFileName(path))
            {
                NotifyFilter = NotifyFilters.LastWrite | NotifyFilters.Size | NotifyFilters.FileName | NotifyFilters.CreationTime,
            };
            w.Changed += (_, _) => ScheduleReload();
            w.Created += (_, _) => ScheduleReload();
            w.Renamed += (_, _) => ScheduleReload();
            w.EnableRaisingEvents = true;
            _watcher = w;
        }
        catch
        {
            // ネットワークドライブ等で監視できない場合は F5 で手動更新
        }
    }

    private void StopWatching()
    {
        _watcher?.Dispose();
        _watcher = null;
    }

    private void ScheduleReload()
    {
        if (IsDisposed) return;
        BeginInvoke(() =>
        {
            _reloadTimer.Stop();
            _reloadTimer.Start();
        });
    }

    // ------------------------------------------------------------------ close

    protected override void OnFormClosing(FormClosingEventArgs e)
    {
        base.OnFormClosing(e);
        if (Visible) WindowPlacement.Save(this);
        StopWatching();
    }

    protected override void Dispose(bool disposing)
    {
        if (disposing)
        {
            StopWatching();
            _reloadTimer.Dispose();
        }
        base.Dispose(disposing);
    }

    // ------------------------------------------------------------------ helpers

    private static void ShellOpen(string target)
    {
        try
        {
            Process.Start(new ProcessStartInfo(target) { UseShellExecute = true });
        }
        catch
        {
        }
    }

    private static bool IsSystemDark()
    {
        try
        {
            using var k = Registry.CurrentUser.OpenSubKey(@"Software\Microsoft\Windows\CurrentVersion\Themes\Personalize");
            return k?.GetValue("AppsUseLightTheme") is int v && v == 0;
        }
        catch
        {
            return false;
        }
    }

    [DllImport("dwmapi.dll")]
    private static extern int DwmSetWindowAttribute(IntPtr hwnd, int attr, ref int value, int size);
}
