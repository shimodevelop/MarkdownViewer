# リリースビルド (ReadyToRun で起動高速化)
#   .\build.ps1                      両エディション
#   .\build.ps1 -Edition Resident    v2 常駐版のみ     → publish\resident
#   .\build.ps1 -Edition Standalone  v1 単独起動版のみ → publish\standalone
param([ValidateSet('All', 'Resident', 'Standalone')][string]$Edition = 'All')
$ErrorActionPreference = 'Stop'
$root = $PSScriptRoot

$targets = @(
    @{ Name = 'Resident';   Project = 'src\MarkdownViewer\MarkdownViewer.csproj';                       Out = 'publish\resident';   Exe = 'MarkdownViewer' }
    @{ Name = 'Standalone'; Project = 'src\MarkdownViewer.Standalone\MarkdownViewer.Standalone.csproj'; Out = 'publish\standalone'; Exe = 'MarkdownViewerStandalone' }
) | Where-Object { $Edition -eq 'All' -or $_.Name -eq $Edition }

foreach ($t in $targets) {
    $out = Join-Path $root $t.Out

    # 実行中のプロセスが publish 内の exe を使用中だと削除できないので終了させる
    Get-Process $t.Exe -ErrorAction SilentlyContinue |
        Where-Object { $_.Path -and $_.Path.StartsWith($out, [StringComparison]::OrdinalIgnoreCase) } |
        Stop-Process -Force
    Start-Sleep -Milliseconds 300
    if (Test-Path $out) { Remove-Item -Recurse -Force $out }

    Write-Host "=== $($t.Name) ===" -ForegroundColor Cyan
    dotnet publish (Join-Path $root $t.Project) `
        -c Release -r win-x64 --self-contained false `
        -p:PublishReadyToRun=true `
        -o $out
    if ($LASTEXITCODE -ne 0) { throw "build failed: $($t.Name)" }

    # 不要ファイルを削除 (WPF 用 WebView2 DLL / デバッグシンボル / XML ドキュメント)
    Get-ChildItem $out -Filter 'Microsoft.Web.WebView2.Wpf.dll' | Remove-Item -Force
    Get-ChildItem $out -Include '*.pdb', '*.xml' -Recurse | Remove-Item -Force

    Write-Host "出力先: $out" -ForegroundColor Green
}

# 旧レイアウト (publish 直下) の残骸を削除
Get-ChildItem (Join-Path $root 'publish') -File -ErrorAction SilentlyContinue | Remove-Item -Force -ErrorAction SilentlyContinue
$legacyRuntimes = Join-Path $root 'publish\runtimes'
if (Test-Path $legacyRuntimes) { Remove-Item -Recurse -Force $legacyRuntimes -ErrorAction SilentlyContinue }
