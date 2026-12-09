# Markdown Viewer セットアップ (配布パッケージ用)
#   通常は同じフォルダの install.cmd をダブルクリックして実行する。
#   -Startup / -NoStartup   ログオン時の事前起動を確認なしで有効 / 無効にする
#   -InstallDir <path>      インストール先 (既定: %LOCALAPPDATA%\Programs\MarkdownViewer)
#   -NoSystemChanges        ファイルのコピーのみ行う (ショートカット・レジストリ・関連付け・起動なし。動作確認用)
param(
    [switch]$Startup,
    [switch]$NoStartup,
    [string]$InstallDir = (Join-Path $env:LOCALAPPDATA 'Programs\MarkdownViewer'),
    [switch]$NoSystemChanges
)
$ErrorActionPreference = 'Stop'

$name    = 'MarkdownViewer'
$display = 'Markdown Viewer'
$version = '{{VERSION}}'
$src     = Join-Path $PSScriptRoot 'app'
$exe     = Join-Path $InstallDir "$name.exe"
$lnk        = Join-Path ([Environment]::GetFolderPath('Programs')) "$display.lnk"
$startupLnk = Join-Path ([Environment]::GetFolderPath('Startup')) "$display (事前起動).lnk"
$uninstKey  = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\$name"

Write-Host "$display $version をインストールします" -ForegroundColor Cyan
Write-Host "インストール先: $InstallDir"
Write-Host ''

if (-not (Test-Path (Join-Path $src "$name.exe"))) {
    throw "app フォルダが見つかりません。zip を展開してから install.cmd を実行してください。"
}

# --- WebView2 ランタイムの確認 (Windows 11 には標準搭載) ---
$wv2Guid = '{F3017226-FE2A-4295-8BDF-00C3A9A7E4C5}'
$wv2 = foreach ($k in "HKLM:\SOFTWARE\WOW6432Node\Microsoft\EdgeUpdate\Clients\$wv2Guid",
                      "HKLM:\SOFTWARE\Microsoft\EdgeUpdate\Clients\$wv2Guid",
                      "HKCU:\Software\Microsoft\EdgeUpdate\Clients\$wv2Guid") {
    $pv = (Get-ItemProperty $k -ErrorAction SilentlyContinue).pv
    if ($pv -and $pv -ne '0.0.0.0') { $pv; break }
}
if (-not $wv2) {
    Write-Host 'Microsoft Edge WebView2 ランタイムが見つかりません。' -ForegroundColor Yellow
    Write-Host '次のページから "Evergreen Bootstrapper" をインストールしてから再度実行してください:'
    Write-Host '  https://developer.microsoft.com/microsoft-edge/webview2/'
    if (-not $NoSystemChanges) { Start-Process 'https://developer.microsoft.com/microsoft-edge/webview2/' }
    exit 1
}

# --- 既存のインスタンスを終了 ---
if (-not $NoSystemChanges -and (Test-Path $exe)) {
    Start-Process $exe -ArgumentList '--exit' -Wait -ErrorAction SilentlyContinue
}
$deadline = (Get-Date).AddSeconds(5)
while ($true) {
    $procs = Get-Process $name -ErrorAction SilentlyContinue |
        Where-Object { $_.Path -and $_.Path.StartsWith($InstallDir, [StringComparison]::OrdinalIgnoreCase) }
    if (-not $procs) { break }
    if ((Get-Date) -gt $deadline) { $procs | Stop-Process -Force; Start-Sleep -Milliseconds 500; break }
    Start-Sleep -Milliseconds 200
}

# --- ファイルのコピー (古いバージョンのファイルが残らないよう入れ替える) ---
for ($i = 0; ; $i++) {
    try {
        if (Test-Path $InstallDir) { Remove-Item -Recurse -Force $InstallDir }
        break
    } catch {
        if ($i -ge 10) { throw "インストール先を削除できません (使用中の可能性があります): $InstallDir" }
        Start-Sleep -Milliseconds 500
    }
}
New-Item -ItemType Directory -Force $InstallDir | Out-Null
Copy-Item -Recurse -Force (Join-Path $src '*') $InstallDir
foreach ($f in 'uninstall.ps1', 'README.txt', 'THIRD-PARTY-NOTICES.txt') {
    Copy-Item -Force (Join-Path $PSScriptRoot $f) $InstallDir
}
# インターネットから取得した zip 由来の「ブロック」属性を外す
Get-ChildItem $InstallDir -Recurse -File | Unblock-File -ErrorAction SilentlyContinue
Write-Host 'ファイルをコピーしました。' -ForegroundColor Green

if ($NoSystemChanges) {
    Write-Host '(-NoSystemChanges: ショートカット・レジストリ・関連付けは変更していません)' -ForegroundColor Yellow
    exit 0
}

$ws = New-Object -ComObject WScript.Shell

# --- スタートメニュー ---
$s = $ws.CreateShortcut($lnk)
$s.TargetPath = $exe
$s.WorkingDirectory = $InstallDir
$s.Description = 'Markdown ファイルを高速表示するビューア'
$s.Save()

# --- ログオン時の事前起動 (常駐) ---
if (-not $Startup -and -not $NoStartup) {
    Write-Host ''
    Write-Host 'ログオン時に裏で起動しておくと、.md ファイルを一瞬で開けるようになります。'
    Write-Host '(待機中のメモリ使用量は約 130 MB。あとからスタートアップアプリの設定で無効にできます)'
    $ans = Read-Host 'ログオン時に事前起動しますか? [Y/n]'
    $Startup = -not ($ans -match '^\s*[nN]')
}
if ($Startup) {
    $s = $ws.CreateShortcut($startupLnk)
    $s.TargetPath = $exe
    $s.Arguments = '--background'
    $s.WorkingDirectory = $InstallDir
    $s.Save()
    Start-Process $exe -ArgumentList '--background'
} elseif (Test-Path $startupLnk) {
    Remove-Item $startupLnk -Force
}

# --- 「設定 → アプリ」に表示 (ここからアンインストールできる) ---
$sizeKb = [int]((Get-ChildItem $InstallDir -Recurse -File | Measure-Object Length -Sum).Sum / 1KB)
$uninstCmd = "powershell.exe -NoProfile -ExecutionPolicy Bypass -File `"$InstallDir\uninstall.ps1`""
New-Item -Force $uninstKey | Out-Null
$props = [ordered]@{
    DisplayName          = $display
    DisplayVersion       = $version
    DisplayIcon          = "$exe,0"
    InstallLocation      = $InstallDir
    UninstallString      = $uninstCmd
    QuietUninstallString = "$uninstCmd -Quiet"
    InstallDate          = (Get-Date -Format 'yyyyMMdd')
}
foreach ($p in $props.GetEnumerator()) { Set-ItemProperty $uninstKey -Name $p.Key -Value $p.Value }
foreach ($p in @{ NoModify = 1; NoRepair = 1; EstimatedSize = $sizeKb }.GetEnumerator()) {
    New-ItemProperty $uninstKey -Name $p.Key -Value $p.Value -PropertyType DWord -Force | Out-Null
}

# --- .md の関連付け (アプリ側のダイアログで「既定のアプリ」設定を開くか確認) ---
Start-Process $exe -ArgumentList '--register' -Wait

Write-Host ''
Write-Host "$display をインストールしました。" -ForegroundColor Green
Write-Host 'アンインストールは「設定 → アプリ → インストールされているアプリ」から行えます。'
