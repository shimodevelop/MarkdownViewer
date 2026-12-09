using System.Text;

namespace MarkdownViewer;

/// <summary>
/// exe に埋め込んだ CSS / JS / HTML を配信する。
/// これらは長期キャッシュ (immutable) で配信するため、URL にビルドごとに変わる値 (?v=...) を付け、
/// アプリを更新したときに古い CSS / JS がキャッシュから使われ続けないようにする。
/// </summary>
internal static class AppResources
{
    /// <summary>ビルドごとに変わる値 (アセンブリのモジュール ID)。</summary>
    public static readonly string Version =
        typeof(AppResources).Assembly.ManifestModule.ModuleVersionId.ToString("N")[..12];

    /// <summary>リソースの URL (例: /__app__/style.css?v=xxxx)。</summary>
    public static string Url(string name) => PathMap.AppPrefix + name + "?v=" + Version;

    /// <summary>
    /// 埋め込みリソースを開く。HTML の中の "{{v}}" はバージョン値に置き換える
    /// (welcome.html / spare.html から CSS / JS を参照するため)。
    /// </summary>
    public static Stream? Open(string name)
    {
        var stream = typeof(AppResources).Assembly.GetManifestResourceStream(name);
        if (stream == null || !name.EndsWith(".html", StringComparison.OrdinalIgnoreCase)) return stream;

        using var reader = new StreamReader(stream, Encoding.UTF8);
        var html = reader.ReadToEnd().Replace("{{v}}", Version, StringComparison.Ordinal);
        return new MemoryStream(Encoding.UTF8.GetBytes(html));
    }
}
