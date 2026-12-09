# 配布用パッケージ (zip) を作成する
#   .\package.ps1  →  dist\MarkdownViewer-<version>-win-x64.zip
# 中身: v2 常駐版 (.NET 同梱の self-contained ビルド) + install.cmd + 説明書 + ライセンス表記
# 受け取った人は zip を展開して install.cmd を実行するだけ (.NET のインストール・管理者権限は不要)
$ErrorActionPreference = 'Stop'
$root = $PSScriptRoot
$pkg  = Join-Path $root 'packaging'

$csproj  = Join-Path $root 'src\MarkdownViewer\MarkdownViewer.csproj'
$version = ([xml](Get-Content $csproj -Encoding UTF8)).Project.PropertyGroup.Version | Where-Object { $_ } | Select-Object -First 1
if (-not $version) { throw "Version が $csproj に見つかりません" }

$baseName = "MarkdownViewer-$version-win-x64"
$dist     = Join-Path $root 'dist'
$stage    = Join-Path $dist $baseName
$zip      = Join-Path $dist "$baseName.zip"
$appOut   = Join-Path $stage 'app'

foreach ($p in $stage, $zip) { if (Test-Path $p) { Remove-Item -Recurse -Force $p } }
New-Item -ItemType Directory -Force $appOut | Out-Null

# --- アプリ本体 (.NET ランタイム同梱) ---
Write-Host "=== publish (self-contained) $version ===" -ForegroundColor Cyan
dotnet publish $csproj -c Release -r win-x64 --self-contained true `
    -p:PublishReadyToRun=true `
    -o $appOut
if ($LASTEXITCODE -ne 0) { throw 'publish failed' }
Get-ChildItem $appOut -Filter 'Microsoft.Web.WebView2.Wpf.dll' | Remove-Item -Force
Get-ChildItem $appOut -Include '*.pdb', '*.xml' -Recurse | Remove-Item -Force

# --- スクリプト・説明書 ---
# PowerShell 5.1 は BOM なし UTF-8 を ANSI と誤認するので、日本語を含むファイルは BOM 付き UTF-8 + CRLF で出力する
$utf8Bom = New-Object System.Text.UTF8Encoding $true
function Write-Text([string]$name, [string]$text) {
    $text = ($text -replace "`r`n", "`n") -replace "`n", "`r`n"
    [IO.File]::WriteAllText((Join-Path $stage $name), $text, $utf8Bom)
}
function Read-Text([string]$path) { [IO.File]::ReadAllText($path, [Text.Encoding]::UTF8) }

Write-Text 'setup.ps1'     ((Read-Text "$pkg\setup.ps1").Replace('{{VERSION}}', $version))
Write-Text 'uninstall.ps1' (Read-Text "$pkg\uninstall.ps1")
Write-Text 'README.txt'    ((Read-Text "$pkg\README.txt").Replace('{{VERSION}}', $version))
# cmd.exe は BOM を解釈できないので ASCII で出力
$cmd = ((Read-Text "$pkg\install.cmd") -replace "`r`n", "`n") -replace "`n", "`r`n"
[IO.File]::WriteAllText((Join-Path $stage 'install.cmd'), $cmd, [Text.Encoding]::ASCII)

# --- ライセンス表記 (同梱しているサードパーティ製コンポーネント) ---
$lic = "$pkg\licenses"
$sections = @(
    @{ Title = 'Markdig';                                   Url = 'https://github.com/xoofx/markdig';             Files = 'Markdig-LICENSE.txt' }
    @{ Title = 'highlight.js 11.9.0';                       Url = 'https://github.com/highlightjs/highlight.js'; Files = 'highlightjs-LICENSE.txt' }
    @{ Title = 'Microsoft Edge WebView2 SDK';               Url = 'https://aka.ms/webview2';                      Files = 'WebView2-LICENSE.txt', 'WebView2-NOTICE.txt' }
    @{ Title = '.NET Runtime';                              Url = 'https://github.com/dotnet/runtime';            Files = 'dotnet-runtime-LICENSE.txt', 'dotnet-runtime-THIRD-PARTY-NOTICES.txt' }
    @{ Title = 'Windows Forms (.NET)';                      Url = 'https://github.com/dotnet/winforms';           Files = 'dotnet-winforms-THIRD-PARTY-NOTICES.txt' }
)
$sb = New-Object System.Text.StringBuilder
[void]$sb.AppendLine("Markdown Viewer $version - THIRD-PARTY SOFTWARE NOTICES")
[void]$sb.AppendLine('')
[void]$sb.AppendLine('This software includes the following third-party components.')
foreach ($s in $sections) { [void]$sb.AppendLine("  - $($s.Title)  $($s.Url)") }
foreach ($s in $sections) {
    [void]$sb.AppendLine('')
    [void]$sb.AppendLine('=' * 78)
    [void]$sb.AppendLine("$($s.Title)  ($($s.Url))")
    [void]$sb.AppendLine('=' * 78)
    foreach ($f in $s.Files) {
        [void]$sb.AppendLine('')
        [void]$sb.AppendLine((Read-Text (Join-Path $lic $f)).TrimEnd())
    }
}
Write-Text 'THIRD-PARTY-NOTICES.txt' $sb.ToString()

# --- zip ---
Add-Type -AssemblyName System.IO.Compression.FileSystem
[IO.Compression.ZipFile]::CreateFromDirectory($stage, $zip, [IO.Compression.CompressionLevel]::Optimal, $true)

$files = Get-ChildItem $stage -Recurse -File
'{0}: {1} files, {2:N1} MB' -f $stage, $files.Count, (($files | Measure-Object Length -Sum).Sum / 1MB) | Write-Host
'{0}: {1:N1} MB' -f $zip, ((Get-Item $zip).Length / 1MB) | Write-Host -ForegroundColor Green
