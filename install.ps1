# ユーザー領域にインストールして .md に関連付ける (管理者権限不要)
#   v2 常駐版:          powershell -ExecutionPolicy Bypass -File install.ps1
#   v2 (事前起動なし):  powershell -ExecutionPolicy Bypass -File install.ps1 -NoStartup
#   v1 単独起動版:      powershell -ExecutionPolicy Bypass -File install.ps1 -Edition Standalone
#   アンインストール:   powershell -ExecutionPolicy Bypass -File install.ps1 [-Edition Standalone] -Uninstall
# 2 つのエディションは別フォルダ・別の関連付け名なので同時にインストールできる。
param(
    [ValidateSet('Resident', 'Standalone')][string]$Edition = 'Resident',
    [switch]$Uninstall,
    [switch]$NoStartup
)
$ErrorActionPreference = 'Stop'

if ($Edition -eq 'Resident') {
    $name = 'MarkdownViewer'; $display = 'Markdown Viewer'; $src = Join-Path $PSScriptRoot 'publish\resident'
} else {
    $name = 'MarkdownViewerStandalone'; $display = 'Markdown Viewer (Standalone)'; $src = Join-Path $PSScriptRoot 'publish\standalone'
}
$resident = $Edition -eq 'Resident'

$dest = Join-Path $env:LOCALAPPDATA "Programs\$name"
$exe = Join-Path $dest "$name.exe"
$lnk = Join-Path ([Environment]::GetFolderPath('Programs')) "$display.lnk"
$startupLnk = Join-Path ([Environment]::GetFolderPath('Startup')) "$display (事前起動).lnk"

function Stop-Viewer {
    if ($resident -and (Test-Path $exe)) { Start-Process $exe -ArgumentList '--exit' -Wait -ErrorAction SilentlyContinue }
    Start-Sleep -Milliseconds 500
    Get-Process $name -ErrorAction SilentlyContinue | Stop-Process -Force
    # 残った WebView2 プロセスがファイルを掴んでいることがあるので待つ
    Start-Sleep -Milliseconds 1000
}

if ($Uninstall) {
    if (Test-Path $exe) { Start-Process $exe -ArgumentList '--unregister', '--quiet' -Wait }
    Stop-Viewer
    foreach ($l in $lnk, $startupLnk) { if (Test-Path $l) { Remove-Item $l -Force } }
    if (Test-Path $dest) { Remove-Item -Recurse -Force $dest }
    $data = Join-Path $env:LOCALAPPDATA $name
    if (Test-Path $data) { Remove-Item -Recurse -Force $data -ErrorAction SilentlyContinue }
    Write-Host "$display をアンインストールしました。" -ForegroundColor Green
    return
}

if (-not (Test-Path (Join-Path $src "$name.exe"))) {
    & (Join-Path $PSScriptRoot 'build.ps1') -Edition $Edition
}

Stop-Viewer
New-Item -ItemType Directory -Force $dest | Out-Null
Copy-Item -Recurse -Force (Join-Path $src '*') $dest

$ws = New-Object -ComObject WScript.Shell

# スタートメニューにショートカット
$s = $ws.CreateShortcut($lnk)
$s.TargetPath = $exe
$s.WorkingDirectory = $dest
$s.Save()

# 常駐版: ログオン時に裏で起動しておく (初回から即表示するため)
if ($resident -and -not $NoStartup) {
    $s = $ws.CreateShortcut($startupLnk)
    $s.TargetPath = $exe
    $s.Arguments = '--background'
    $s.WorkingDirectory = $dest
    $s.Save()
    Start-Process $exe -ArgumentList '--background'
} elseif (Test-Path $startupLnk) {
    Remove-Item $startupLnk -Force
}

# 関連付け (ダイアログで既定アプリ設定を開くか確認)
Start-Process $exe -ArgumentList '--register' -Wait
Write-Host "$display をインストールしました: $dest" -ForegroundColor Green
