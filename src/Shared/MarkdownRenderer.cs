using System.Net;
using System.Text;
using Markdig;

namespace MarkdownViewer;

internal sealed class MarkdownRenderer
{
    public static readonly string[] Extensions =
        [".md", ".markdown", ".mdown", ".mkd", ".mkdn", ".mdwn", ".mdtxt", ".mdtext"];

    private static readonly MarkdownPipeline Pipeline = new MarkdownPipelineBuilder()
        .UseAdvancedExtensions()
        .UseEmojiAndSmiley(enableSmileys: false)
        .UseYamlFrontMatter()
        .Build();

    private readonly object _gate = new();
    private string? _cachePath;
    private DateTime _cacheStamp;
    private long _cacheLength;
    private string? _cacheHtml;

    public static bool IsMarkdown(string path) =>
        Extensions.Contains(Path.GetExtension(path), StringComparer.OrdinalIgnoreCase);

    /// <summary>WebView2 の初期化と並行して最初のファイルを変換しておく。</summary>
    public void Prewarm(string path) => Task.Run(() =>
    {
        try { RenderPage(path); } catch { /* 本番リクエスト時に改めてエラー表示 */ }
    });

    public string RenderPage(string path)
    {
        lock (_gate)
        {
            var info = new FileInfo(path);
            var stamp = info.LastWriteTimeUtc;
            var length = info.Length;
            if (_cacheHtml != null && _cachePath == path && _cacheStamp == stamp && _cacheLength == length)
                return _cacheHtml;

            var text = TextFile.Read(path);
            var body = Markdown.ToHtml(text, Pipeline);
            var html = BuildPage(Path.GetFileName(path), body);

            _cachePath = path;
            _cacheStamp = stamp;
            _cacheLength = length;
            _cacheHtml = html;
            return html;
        }
    }

    private static string BuildPage(string title, string body)
    {
        var hasCode = body.Contains("<code class=\"language-", StringComparison.Ordinal);
        var sb = new StringBuilder(body.Length + 1024);
        sb.Append("<!DOCTYPE html><html lang=\"ja\"><head><meta charset=\"utf-8\">");
        sb.Append("<meta name=\"viewport\" content=\"width=device-width,initial-scale=1\">");
        sb.Append("<title>").Append(WebUtility.HtmlEncode(title)).Append("</title>");
        sb.Append("<link rel=\"icon\" href=\"data:,\">");
        sb.Append("<link rel=\"stylesheet\" href=\"").Append(AppResources.Url("style.css")).Append("\">");
        if (hasCode)
        {
            sb.Append("<link rel=\"stylesheet\" href=\"").Append(AppResources.Url("hl-light.css")).Append("\" media=\"(prefers-color-scheme: light)\">");
            sb.Append("<link rel=\"stylesheet\" href=\"").Append(AppResources.Url("hl-dark.css")).Append("\" media=\"(prefers-color-scheme: dark)\">");
            sb.Append("<script src=\"").Append(AppResources.Url("highlight.min.js")).Append("\" defer></script>");
        }
        sb.Append("<script src=\"").Append(AppResources.Url("viewer.js")).Append("\" defer></script>");
        sb.Append("</head><body><article class=\"markdown-body\">");
        sb.Append(body);
        sb.Append("</article></body></html>");
        return sb.ToString();
    }

    public static string ErrorPage(string title, string message) =>
        BuildPage(title, "<h2>" + WebUtility.HtmlEncode(title) + "</h2><pre>" + WebUtility.HtmlEncode(message) + "</pre>");
}

internal static class TextFile
{
    private static bool _codePagesRegistered;

    /// <summary>BOM → UTF-8 → Shift_JIS(CP932) の順に判定して読み込む。</summary>
    public static string Read(string path)
    {
        byte[] bytes;
        using (var fs = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete))
        {
            bytes = new byte[fs.Length];
            fs.ReadExactly(bytes);
        }

        if (bytes.Length >= 3 && bytes[0] == 0xEF && bytes[1] == 0xBB && bytes[2] == 0xBF)
            return Encoding.UTF8.GetString(bytes, 3, bytes.Length - 3);
        if (bytes.Length >= 2 && bytes[0] == 0xFF && bytes[1] == 0xFE)
            return Encoding.Unicode.GetString(bytes, 2, bytes.Length - 2);
        if (bytes.Length >= 2 && bytes[0] == 0xFE && bytes[1] == 0xFF)
            return Encoding.BigEndianUnicode.GetString(bytes, 2, bytes.Length - 2);

        try
        {
            return new UTF8Encoding(false, true).GetString(bytes);
        }
        catch (DecoderFallbackException)
        {
            if (!_codePagesRegistered)
            {
                Encoding.RegisterProvider(CodePagesEncodingProvider.Instance);
                _codePagesRegistered = true;
            }
            return Encoding.GetEncoding(932).GetString(bytes);
        }
    }
}
