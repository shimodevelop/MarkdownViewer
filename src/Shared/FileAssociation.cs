using System.Diagnostics;
using System.Runtime.InteropServices;
using Microsoft.Win32;

namespace MarkdownViewer;

/// <summary>
/// HKCU にファイル関連付けを登録する (管理者権限不要)。
/// Windows 10/11 では既定アプリの最終決定はユーザー操作が必要なため、登録後に設定画面を開く。
/// </summary>
internal static class FileAssociation
{
    // エディションごとに別の ProgID / 登録名にする (両エディションを同時に登録可能)
    private const string ProgId = AppInfo.Name + ".Markdown";
    private const string AppName = AppInfo.Name;
    private const string ExeName = AppInfo.Name + ".exe";
    private const string AppKeyPath = @"Software\" + AppInfo.Name;
    private const string CapabilitiesPath = AppKeyPath + @"\Capabilities";
    private const string BackupValue = AppInfo.Name + ".PreviousDefault";
    private const string Title = AppInfo.DisplayName;

    public static int RegisterInteractive(bool quiet)
    {
        try
        {
            Register();
        }
        catch (Exception ex)
        {
            if (!quiet) MessageBox.Show("関連付けの登録に失敗しました。\n" + ex.Message, Title, MessageBoxButtons.OK, MessageBoxIcon.Error);
            return 1;
        }

        if (!quiet)
        {
            var r = MessageBox.Show(
                Title + " を .md ファイルの「プログラムから開く」に登録しました。\n\n" +
                "既定のアプリにするには、続けて開く設定画面で .md の既定を「" + Title + "」に変更してください。\n\n" +
                "設定画面を開きますか？",
                Title, MessageBoxButtons.YesNo, MessageBoxIcon.Information);
            if (r == DialogResult.Yes) OpenDefaultAppsSettings();
        }
        return 0;
    }

    public static int UnregisterInteractive(bool quiet)
    {
        try
        {
            Unregister();
            if (!quiet) MessageBox.Show("関連付けを解除しました。", Title, MessageBoxButtons.OK, MessageBoxIcon.Information);
            return 0;
        }
        catch (Exception ex)
        {
            if (!quiet) MessageBox.Show("関連付けの解除に失敗しました。\n" + ex.Message, Title, MessageBoxButtons.OK, MessageBoxIcon.Error);
            return 1;
        }
    }

    public static void Register()
    {
        var exe = Environment.ProcessPath ?? throw new InvalidOperationException("実行ファイルのパスを取得できません。");
        var open = $"\"{exe}\" \"%1\"";
        var icon = $"\"{exe}\",0";

        using var classes = Registry.CurrentUser.CreateSubKey(@"Software\Classes");

        using (var k = classes.CreateSubKey(ProgId))
        {
            k.SetValue("", "Markdown ドキュメント");
            using (var i = k.CreateSubKey("DefaultIcon")) i.SetValue("", icon);
            using (var c = k.CreateSubKey(@"shell\open\command")) c.SetValue("", open);
        }

        using (var app = classes.CreateSubKey(@"Applications\" + ExeName))
        {
            app.SetValue("FriendlyAppName", Title);
            using (var c = app.CreateSubKey(@"shell\open\command")) c.SetValue("", open);
            using (var i = app.CreateSubKey("DefaultIcon")) i.SetValue("", icon);
            using var st = app.CreateSubKey("SupportedTypes");
            foreach (var ext in MarkdownRenderer.Extensions) st.SetValue(ext, "");
        }

        foreach (var ext in MarkdownRenderer.Extensions)
        {
            using var k = classes.CreateSubKey(ext);
            // ユーザーがまだ既定を選んでいなければ、これで既定になる (元の値は解除時に戻す)
            if (k.GetValue("") is string old && old.Length > 0 && old != ProgId)
                k.SetValue(BackupValue, old);
            k.SetValue("", ProgId);
            if (k.GetValue("Content Type") == null) k.SetValue("Content Type", "text/markdown");
            if (k.GetValue("PerceivedType") == null) k.SetValue("PerceivedType", "text");
            using var owp = k.CreateSubKey("OpenWithProgids");
            owp.SetValue(ProgId, Array.Empty<byte>(), RegistryValueKind.None);
        }

        using (var cap = Registry.CurrentUser.CreateSubKey(CapabilitiesPath))
        {
            cap.SetValue("ApplicationName", Title);
            cap.SetValue("ApplicationDescription", "高速・オフラインの Markdown ビューア");
            cap.SetValue("ApplicationIcon", icon);
            using var fa = cap.CreateSubKey("FileAssociations");
            foreach (var ext in MarkdownRenderer.Extensions) fa.SetValue(ext, ProgId);
        }

        using (var ra = Registry.CurrentUser.CreateSubKey(@"Software\RegisteredApplications"))
            ra.SetValue(AppName, CapabilitiesPath);

        NotifyShell();
    }

    public static void Unregister()
    {
        using var classes = Registry.CurrentUser.OpenSubKey(@"Software\Classes", writable: true);
        if (classes != null)
        {
            classes.DeleteSubKeyTree(ProgId, throwOnMissingSubKey: false);
            classes.DeleteSubKeyTree(@"Applications\" + ExeName, throwOnMissingSubKey: false);
            foreach (var ext in MarkdownRenderer.Extensions)
            {
                using var k = classes.OpenSubKey(ext, writable: true);
                if (k == null) continue;
                if (k.GetValue("") as string == ProgId)
                {
                    if (k.GetValue(BackupValue) is string old && old.Length > 0) k.SetValue("", old);
                    else k.DeleteValue("", throwOnMissingValue: false);
                }
                k.DeleteValue(BackupValue, throwOnMissingValue: false);
                using var owp = k.OpenSubKey("OpenWithProgids", writable: true);
                owp?.DeleteValue(ProgId, throwOnMissingValue: false);
            }
        }

        Registry.CurrentUser.DeleteSubKeyTree(AppKeyPath, throwOnMissingSubKey: false);
        using (var ra = Registry.CurrentUser.OpenSubKey(@"Software\RegisteredApplications", writable: true))
            ra?.DeleteValue(AppName, throwOnMissingValue: false);

        NotifyShell();
    }

    public static void OpenDefaultAppsSettings()
    {
        try
        {
            Process.Start(new ProcessStartInfo("ms-settings:defaultapps?registeredAppUser=" + AppName) { UseShellExecute = true });
        }
        catch
        {
            Process.Start(new ProcessStartInfo("ms-settings:defaultapps") { UseShellExecute = true });
        }
    }

    [DllImport("shell32.dll")]
    private static extern void SHChangeNotify(int wEventId, uint uFlags, IntPtr dwItem1, IntPtr dwItem2);

    private static void NotifyShell() => SHChangeNotify(0x08000000 /* SHCNE_ASSOCCHANGED */, 0, IntPtr.Zero, IntPtr.Zero);
}
