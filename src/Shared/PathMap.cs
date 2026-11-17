namespace MarkdownViewer;

/// <summary>
/// ローカルパス ⇔ 仮想URL (https://mdview.local/C:/dir/file.md) の相互変換。
/// 絶対パスをそのままURLにするので、相対リンク・画像・../ がブラウザ側で自然に解決される。
/// </summary>
internal static class PathMap
{
    // ".local" は mDNS 解決待ち (約2秒) が発生するため、予約済み TLD の ".example" を使う
    public const string Host = "mdview.example";
    public const string Origin = "https://" + Host;
    public const string AppPrefix = "/__app__/";

    public static string ToUrl(string path)
    {
        var full = Path.GetFullPath(path);
        string rest;
        if (full.StartsWith(@"\\", StringComparison.Ordinal))
            rest = "UNC/" + full[2..];
        else
            rest = full;

        var segments = rest.Split('\\', StringSplitOptions.RemoveEmptyEntries)
            .Select((s, i) => i == 0 && s.Length == 2 && s[1] == ':' ? s : Uri.EscapeDataString(s));
        return Origin + "/" + string.Join("/", segments);
    }

    public static bool IsOurs(Uri uri) =>
        uri.Scheme == Uri.UriSchemeHttps && uri.Host.Equals(Host, StringComparison.OrdinalIgnoreCase);

    public static bool IsAppResource(Uri uri) =>
        uri.AbsolutePath.StartsWith(AppPrefix, StringComparison.OrdinalIgnoreCase);

    public static string? FromUri(Uri uri)
    {
        var p = Uri.UnescapeDataString(uri.AbsolutePath).TrimStart('/');
        if (p.StartsWith("UNC/", StringComparison.OrdinalIgnoreCase))
            p = @"\\" + p[4..];
        p = p.Replace('/', '\\');
        if (p.Length == 2 && p[1] == ':') p += "\\";
        try
        {
            return Path.IsPathFullyQualified(p) ? Path.GetFullPath(p) : null;
        }
        catch
        {
            return null;
        }
    }
}
