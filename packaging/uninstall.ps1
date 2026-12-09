# Markdown Viewer アンインストール
#   「設定 → アプリ」から実行されるほか、インストール先フォルダで直接実行してもよい。
#   -Quiet            確認・待機なしで実行
#   -NoSystemChanges  インストール先フォルダの削除のみ行う (動作確認用)
param([switch]$Quiet, [switch]$NoSystemChanges)
$ErrorActionPreference = 'Continue'

$name    = 'MarkdownViewer'
$display = 'Markdown Viewer'
$dir     = $PSScriptRoot
$exe     = Join-Path $dir "$name.exe"
$lnk        = Join-Path ([Environment]::GetFolderPath('Programs')) "$display.lnk"
$startupLnk = Join-Path ([Environment]::GetFolderPath('Startup')) "$display (事前起動).lnk"
$uninstKey  = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\$name"
$dataDir    = Join-Path $env:LOCALAPPDATA $name

# 自分自身のフォルダを削除するので、カレントディレクトリを外へ移す
Set-Location $env:TEMP

if (-not $NoSystemChanges -and (Test-Path $exe)) {
    # 関連付けの解除 (以前の既定アプリに戻す) と常駐プロセスの終了
    Start-Process $exe -ArgumentList '--unregister', '--quiet' -Wait -ErrorAction SilentlyContinue
    Start-Process $exe -ArgumentList '--exit' -Wait -ErrorAction SilentlyContinue
}
$deadline = (Get-Date).AddSeconds(5)
while ($true) {
    $procs = Get-Process $name -ErrorAction SilentlyContinue |
        Where-Object { $_.Path -and $_.Path.StartsWith($dir, [StringComparison]::OrdinalIgnoreCase) }
    if (-not $procs) { break }
    if ((Get-Date) -gt $deadline) { $procs | Stop-Process -Force; Start-Sleep -Milliseconds 500; break }
    Start-Sleep -Milliseconds 200
}

if (-not $NoSystemChanges) {
    foreach ($l in $lnk, $startupLnk) { if (Test-Path $l) { Remove-Item $l -Force } }
    if (Test-Path $uninstKey) { Remove-Item $uninstKey -Recurse -Force }
}

# WebView2 の子プロセスがファイルを掴んでいることがあるので、少し待ちながら再試行する
function Remove-WithRetry([string]$path) {
    for ($i = 0; $i -lt 20 -and (Test-Path $path); $i++) {
        Remove-Item -Recurse -Force $path -ErrorAction SilentlyContinue
        if (Test-Path $path) { Start-Sleep -Milliseconds 500 }
    }
    -not (Test-Path $path)
}
$ok = $true
if (-not $NoSystemChanges) { $ok = (Remove-WithRetry $dataDir) -and $ok }
$ok = (Remove-WithRetry $dir) -and $ok

if ($ok) {
    Write-Host "$display をアンインストールしました。" -ForegroundColor Green
} else {
    Write-Host "一部のファイルを削除できませんでした。PC を再起動後、次のフォルダを手動で削除してください:" -ForegroundColor Yellow
    Write-Host "  $dir"
    Write-Host "  $dataDir"
}
if (-not $Quiet) { Start-Sleep -Seconds 3 }
