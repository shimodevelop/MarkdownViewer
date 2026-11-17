using Microsoft.Web.WebView2.Core;

namespace MarkdownViewer;

/// <summary>
/// 常駐プロセス全体の管理。
/// WebView2 環境を全ウィンドウで共有し、初期化済みの非表示ウィンドウ (スペア) を
/// 常に 1 つ用意しておくことで、ファイルを開いた瞬間に表示できるようにする。
/// </summary>
internal sealed class ViewerApp : ApplicationContext
{
    private readonly Control _ui;
    private readonly List<MainForm> _windows = [];
    private readonly System.Windows.Forms.Timer _spareTimer;
    private Task<CoreWebView2Environment>? _env;
    private MainForm? _spare;

    public MarkdownRenderer Renderer { get; } = new();
    public Icon? AppIcon { get; }

    public ViewerApp()
    {
        _ui = new Control();
        _ui.CreateControl();
        _ = _ui.Handle;

        using (var s = typeof(ViewerApp).Assembly.GetManifestResourceStream("app.ico"))
            if (s != null) AppIcon = new Icon(s);

        _spareTimer = new System.Windows.Forms.Timer { Interval = 800 };
        _spareTimer.Tick += (_, _) =>
        {
            _spareTimer.Stop();
            PrepareSpareNow();
        };
    }

    public Task<CoreWebView2Environment> GetEnvironmentAsync()
    {
        if (_env == null)
        {
            Directory.CreateDirectory(AppPaths.WebViewData);
            _env = CoreWebView2Environment.CreateAsync(null, AppPaths.WebViewData);
        }
        return _env;
    }

    /// <summary>ブラウザプロセスが落ちた場合、次回から環境を作り直す。</summary>
    public void OnBrowserProcessExited()
    {
        _env = null;
        var spare = _spare;
        _spare = null;
        spare?.Dispose();
    }

    /// <summary>パイプスレッドから呼ばれる。</summary>
    public void PostMessage(string message)
    {
        if (_ui.IsDisposed) return;
        _ui.BeginInvoke(() => HandleMessage(message));
    }

    private void HandleMessage(string message)
    {
        Log.Write("Message: " + message);
        if (message == "exit")
        {
            Exit();
        }
        else if (message.StartsWith("open\t", StringComparison.Ordinal))
        {
            var path = message[5..];
            Open(path.Length == 0 ? null : path);
        }
        else if (message == "background")
        {
            ScheduleSpare();
        }
    }

    public void Open(string? path)
    {
        if (path != null)
        {
            // 既に開いているファイルならそのウィンドウを前面に
            var existing = _windows.FirstOrDefault(w => string.Equals(w.CurrentPath, path, StringComparison.OrdinalIgnoreCase));
            if (existing != null)
            {
                existing.BringToForeground();
                return;
            }
            if (MarkdownRenderer.IsMarkdown(path)) Renderer.Prewarm(path);
        }

        var form = _spare;
        _spare = null;
        var warm = form != null;
        form ??= CreateForm();

        _windows.Add(form);
        WindowPlacement.Apply(form, _windows.Where(w => w != form && w.Visible));
        form.ShowDocument(path, waitForContent: warm);
        Log.Write("Open (warm=" + warm + ")");
    }

    private MainForm CreateForm()
    {
        var form = new MainForm(this);
        form.FormClosed += (_, _) =>
        {
            _windows.Remove(form);
            if (_spare == form) _spare = null;
        };
        form.ContentShown += ScheduleSpare;
        return form;
    }

    /// <summary>表示処理が落ち着いてからスペアを用意する (表示中の描画と競合させない)。</summary>
    public void ScheduleSpare()
    {
        if (_spare != null) return;
        _spareTimer.Stop();
        _spareTimer.Start();
    }

    public void PrepareSpareNow()
    {
        if (_spare != null) return;
        _spare = CreateForm();
        _spare.PrepareAsSpare();
    }

    public void Exit()
    {
        foreach (var w in _windows.ToArray()) w.Close();
        _spare?.Dispose();
        _spare = null;
        ExitThread();
    }
}

/// <summary>ウィンドウ位置・サイズの保存と復元。</summary>
internal static class WindowPlacement
{
    public static void Apply(Form form, IEnumerable<Form> others)
    {
        var bounds = new Rectangle(0, 0, 1000, 800);
        var maximized = false;
        var wa = Screen.PrimaryScreen?.WorkingArea ?? new Rectangle(0, 0, 1280, 1024);
        bounds.Location = new Point(wa.Left + (wa.Width - bounds.Width) / 2, wa.Top + (wa.Height - bounds.Height) / 2);

        try
        {
            if (File.Exists(AppPaths.WindowStateFile))
            {
                var p = File.ReadAllText(AppPaths.WindowStateFile).Split(',').Select(int.Parse).ToArray();
                var rect = new Rectangle(p[0], p[1], p[2], p[3]);
                if (rect.Width >= 200 && rect.Height >= 150 && Screen.AllScreens.Any(s => s.WorkingArea.IntersectsWith(rect)))
                {
                    bounds = rect;
                    maximized = p.Length > 4 && p[4] == 1;
                }
            }
        }
        catch
        {
            // 壊れた設定は無視
        }

        // 他のウィンドウと完全に重ならないよう少しずらす
        var occupied = others.Select(o => o.WindowState == FormWindowState.Normal ? o.Location : o.RestoreBounds.Location).ToHashSet();
        for (var i = 0; i < 20 && occupied.Contains(bounds.Location); i++)
            bounds.Offset(30, 30);

        form.WindowState = FormWindowState.Normal;
        form.Bounds = bounds;
        if (maximized) form.WindowState = FormWindowState.Maximized;
    }

    public static void Save(Form form)
    {
        try
        {
            var b = form.WindowState == FormWindowState.Normal ? form.Bounds : form.RestoreBounds;
            var max = form.WindowState == FormWindowState.Maximized ? 1 : 0;
            Directory.CreateDirectory(AppPaths.DataDir);
            File.WriteAllText(AppPaths.WindowStateFile, $"{b.X},{b.Y},{b.Width},{b.Height},{max}");
        }
        catch
        {
        }
    }
}
