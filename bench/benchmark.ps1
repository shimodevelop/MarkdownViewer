# v1 単独起動版 / v2 常駐版 の表示速度・メモリを計測し、docs\benchmark.md を生成する。
#   powershell -ExecutionPolicy Bypass -File bench\benchmark.ps1 [-Runs 10] [-NoBuild]
#
# 計測中はウィンドウが何度も開閉します。PC を操作せずにお待ちください (所要 約 3〜5 分)。
# 実行中の Markdown Viewer (インストール版を含む) は一旦終了し、最後に常駐版を再起動します。
param(
    [int]$Runs = 10,
    [switch]$NoBuild,
    [string]$Doc = ''
)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
if (-not $Doc) { $Doc = Join-Path $root 'samples\sample.md' }

$apps = [ordered]@{
    v1 = [pscustomobject]@{ Key = 'v1'; Label = 'v1 単独起動版'; Name = 'MarkdownViewerStandalone'; Resident = $false
                            Exe = Join-Path $root 'publish\standalone\MarkdownViewerStandalone.exe' }
    v2 = [pscustomobject]@{ Key = 'v2'; Label = 'v2 常駐版'; Name = 'MarkdownViewer'; Resident = $true
                            Exe = Join-Path $root 'publish\resident\MarkdownViewer.exe' }
}

if (-not $NoBuild) { & (Join-Path $root 'build.ps1') }
foreach ($a in $apps.Values) { if (-not (Test-Path $a.Exe)) { throw "見つかりません: $($a.Exe)  (build.ps1 を実行してください)" } }

# ---------------------------------------------------------------- Win32 helper
Add-Type @"
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
public static class BenchWin {
    private delegate bool EnumWindowsProc(IntPtr hWnd, IntPtr lParam);
    [DllImport("user32.dll")] private static extern bool EnumWindows(EnumWindowsProc cb, IntPtr lParam);
    [DllImport("user32.dll")] private static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint pid);
    [DllImport("user32.dll")] private static extern bool IsWindowVisible(IntPtr hWnd);
    [DllImport("user32.dll")] private static extern bool PostMessage(IntPtr hWnd, uint msg, IntPtr w, IntPtr l);
    // 指定プロセスの表示中トップレベルウィンドウに WM_CLOSE を送る
    public static int CloseWindows(int[] pids) {
        var set = new HashSet<uint>();
        foreach (var p in pids) set.Add((uint)p);
        int n = 0;
        EnumWindows(delegate (IntPtr h, IntPtr l) {
            uint pid;
            GetWindowThreadProcessId(h, out pid);
            if (set.Contains(pid) && IsWindowVisible(h)) { PostMessage(h, 0x0010, IntPtr.Zero, IntPtr.Zero); n++; }
            return true;
        }, IntPtr.Zero);
        return n;
    }
}
"@

# ---------------------------------------------------------------- log helpers
$log = Join-Path $env:TEMP 'mdview-bench.log'
$env:MDVIEW_LOG = $log
$today = (Get-Date).Date

function Read-LogEntries {
    if (-not (Test-Path $log)) { return ,@() }
    $fs = New-Object IO.FileStream($log, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::ReadWrite)
    $sr = New-Object IO.StreamReader($fs, [Text.Encoding]::UTF8)
    $text = $sr.ReadToEnd(); $sr.Close()
    $list = New-Object System.Collections.Generic.List[object]
    foreach ($line in ($text -split "`r?`n")) {
        if ($line -match '^(\d\d):(\d\d):(\d\d)\.(\d{3}) \[(\d+)\]\s+(-?\d+)ms  (.*)$') {
            $t = $today.AddHours([int]$Matches[1]).AddMinutes([int]$Matches[2]).AddSeconds([int]$Matches[3]).AddMilliseconds([int]$Matches[4])
            $list.Add([pscustomobject]@{ Time = $t; ProcId = [int]$Matches[5]; Rel = [int]$Matches[6]; Msg = $Matches[7] })
        }
    }
    return ,$list.ToArray()
}

function Get-LogCount { (Read-LogEntries).Count }

# $skip 件目以降に $msg (前方一致) が現れるまで待つ
function Wait-LogMessage([string]$msg, [int]$skip, [int]$timeoutMs = 20000) {
    $sw = [Diagnostics.Stopwatch]::StartNew()
    while ($sw.ElapsedMilliseconds -lt $timeoutMs) {
        $e = Read-LogEntries
        for ($i = $skip; $i -lt $e.Count; $i++) { if ($e[$i].Msg.StartsWith($msg)) { return $e[$i] } }
        Start-Sleep -Milliseconds 10
    }
    return $null
}

# ---------------------------------------------------------------- process helpers
function Get-WebViewProcs($app) {
    @(Get-CimInstance Win32_Process -Filter "Name='msedgewebview2.exe'" |
        Where-Object { $_.CommandLine -like "*\$($app.Name)\WebView2*" })
}

function Stop-App($app) {
    if ($app.Resident) { Start-Process $app.Exe -ArgumentList '--exit' -Wait }
    $ids = @(Get-Process $app.Name -ErrorAction SilentlyContinue | ForEach-Object Id)
    if ($ids.Count) { [BenchWin]::CloseWindows($ids) | Out-Null }
    $sw = [Diagnostics.Stopwatch]::StartNew()
    while ($sw.ElapsedMilliseconds -lt 8000) {
        if (-not (Get-Process $app.Name -ErrorAction SilentlyContinue) -and (Get-WebViewProcs $app).Count -eq 0) { break }
        Start-Sleep -Milliseconds 200
    }
    Get-Process $app.Name -ErrorAction SilentlyContinue | Stop-Process -Force
    Get-WebViewProcs $app | ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
    Start-Sleep -Milliseconds 800
}

function Close-AppWindows($app) {
    $ids = @(Get-Process $app.Name -ErrorAction SilentlyContinue | ForEach-Object Id)
    if ($ids.Count) { [BenchWin]::CloseWindows($ids) | Out-Null }
}

$docDir = Join-Path $env:TEMP 'mdview-bench-docs'
if (Test-Path $docDir) { Remove-Item -Recurse -Force $docDir }
New-Item -ItemType Directory -Force $docDir | Out-Null
$script:docNo = 0
# 毎回別ファイルを開く (v2 は同じファイルだと既存ウィンドウの前面化になるため)
function New-Doc {
    $script:docNo++
    $p = Join-Path $docDir ('doc{0:D3}.md' -f $script:docNo)
    Copy-Item $Doc $p
    $p
}

# ファイルを開き、プロセス起動 → READY (内容表示) / WINDOW (ウィンドウ表示) の時間を返す
function Invoke-Open($app) {
    $path = New-Doc
    $skip = Get-LogCount
    $p = Start-Process $app.Exe -ArgumentList "`"$path`"" -PassThru
    $ready = Wait-LogMessage 'READY' $skip
    if (-not $ready) { Write-Warning "READY が記録されませんでした ($($app.Key))"; return $null }
    $e = Read-LogEntries
    $main = $null; $win = $null
    for ($i = $skip; $i -lt $e.Count; $i++) {
        if (-not $main -and $e[$i].ProcId -eq $p.Id -and $e[$i].Msg -eq 'Main') { $main = $e[$i] }
        if (-not $win -and $e[$i].Msg -eq 'WINDOW') { $win = $e[$i] }
    }
    if (-not $main) { Write-Warning "Main が記録されませんでした"; return $null }
    $t0 = $main.Time.AddMilliseconds(-$main.Rel)   # OS 上のプロセス生成時刻
    [pscustomobject]@{
        ReadyMs  = [int]($ready.Time - $t0).TotalMilliseconds
        WindowMs = if ($win) { [int]($win.Time - $t0).TotalMilliseconds } else { $null }
    }
}

function Wait-Spare([int]$skip) {
    if (-not (Wait-LogMessage 'spare ready' $skip 15000)) { Write-Warning 'スペアの準備を確認できませんでした' }
    Start-Sleep -Milliseconds 300
}

function Measure-Memory($app) {
    $procs = @(Get-Process $app.Name -ErrorAction SilentlyContinue)
    $wv = @(Get-WebViewProcs $app | ForEach-Object { Get-Process -Id $_.ProcessId -ErrorAction SilentlyContinue })
    $sum = { param($list, $prop) $s = 0; foreach ($x in $list) { $s += $x.$prop }; [math]::Round($s / 1MB, 1) }
    [pscustomobject]@{
        AppProcs     = $procs.Count
        WebViewProcs = $wv.Count
        AppPrivMB    = & $sum $procs 'PrivateMemorySize64'
        WebViewPrivMB= & $sum $wv 'PrivateMemorySize64'
        TotalPrivMB  = (& $sum $procs 'PrivateMemorySize64') + (& $sum $wv 'PrivateMemorySize64')
        TotalWsMB    = (& $sum $procs 'WorkingSet64') + (& $sum $wv 'WorkingSet64')
    }
}

# ---------------------------------------------------------------- prepare
$installedResident = Get-Process MarkdownViewer -ErrorAction SilentlyContinue |
    Where-Object { $_.Path -and -not $_.Path.StartsWith((Join-Path $root 'publish'), [StringComparison]::OrdinalIgnoreCase) } |
    Select-Object -First 1 -ExpandProperty Path
Write-Host 'Markdown Viewer を終了しています...' -ForegroundColor Cyan
foreach ($a in $apps.Values) { Stop-App $a }
if (Test-Path $log) { Remove-Item $log -Force }

$timings = New-Object System.Collections.Generic.List[object]
function Add-Timing($scenario, $app, $r, $run) {
    if ($null -eq $r) { return }
    $timings.Add([pscustomobject]@{ Scenario = $scenario; Edition = $app.Key; Run = $run; ReadyMs = $r.ReadyMs; WindowMs = $r.WindowMs })
    Write-Host ("  {0,-10} #{1,-2} 表示 {2,5} ms  (ウィンドウ {3} ms)" -f $scenario, $run, $r.ReadyMs, $r.WindowMs)
}

$v1 = $apps.v1; $v2 = $apps.v2
$burstRuns = [math]::Max(3, [int]($Runs / 2))

# ---------------------------------------------------------------- 1. 表示速度
Write-Host "`n[1/6] v1: 他にウィンドウなしで起動 (毎回プロセス・WebView2 を新規起動)" -ForegroundColor Cyan
for ($i = 0; $i -le $Runs; $i++) {
    Stop-App $v1
    $r = Invoke-Open $v1
    if ($i -gt 0) { Add-Timing 'v1-cold' $v1 $r $i }   # 1 回目はウォームアップ
}
Stop-App $v1

Write-Host "`n[2/6] v1: 1 つ目のウィンドウを開いたまま 2 つ目を起動" -ForegroundColor Cyan
for ($i = 1; $i -le $burstRuns; $i++) {
    Stop-App $v1
    Invoke-Open $v1 | Out-Null
    Start-Sleep -Milliseconds 1000
    Add-Timing 'v1-second' $v1 (Invoke-Open $v1) $i
}
Stop-App $v1

Write-Host "`n[3/6] v2: 常駐プロセスなしから起動" -ForegroundColor Cyan
for ($i = 0; $i -le $Runs; $i++) {
    Stop-App $v2
    $r = Invoke-Open $v2
    if ($i -gt 0) { Add-Timing 'v2-cold' $v2 $r $i }
}
Stop-App $v2

Write-Host "`n[4/6] v2: 常駐中 (スペア準備済み) に開く" -ForegroundColor Cyan
$skip = Get-LogCount
Start-Process $v2.Exe -ArgumentList '--background' | Out-Null
Wait-Spare $skip
for ($i = 0; $i -le $Runs; $i++) {
    $skip = Get-LogCount
    $r = Invoke-Open $v2
    if ($i -gt 0) { Add-Timing 'v2-warm' $v2 $r $i }
    Start-Sleep -Milliseconds 300
    Close-AppWindows $v2
    Wait-Spare $skip
}

Write-Host "`n[5/6] v2: 常駐中に連続で開く (2 つ目はスペア未準備)" -ForegroundColor Cyan
for ($i = 1; $i -le $burstRuns; $i++) {
    Invoke-Open $v2 | Out-Null
    $skip = Get-LogCount
    Add-Timing 'v2-burst' $v2 (Invoke-Open $v2) $i
    Start-Sleep -Milliseconds 300
    Close-AppWindows $v2
    Wait-Spare $skip
    Start-Sleep -Milliseconds 1500
}
Stop-App $v2

# ---------------------------------------------------------------- 2. メモリ
Write-Host "`n[6/6] メモリ使用量" -ForegroundColor Cyan
$settle = 5000
$memory = New-Object System.Collections.Generic.List[object]
function Add-Memory($state, $app) {
    Start-Sleep -Milliseconds $settle
    $m = Measure-Memory $app
    $m | Add-Member State $state; $m | Add-Member Edition $app.Key
    $memory.Add($m)
    Write-Host ("  {0,-3} {1,-8} 合計 {2,6:N1} MB  (本体 {3:N1} MB x{4} / WebView2 {5:N1} MB x{6})" -f $app.Key, $state, $m.TotalPrivMB, $m.AppPrivMB, $m.AppProcs, $m.WebViewPrivMB, $m.WebViewProcs)
}

foreach ($app in $v1, $v2) {
    Stop-App $app
    if ($app.Resident) {
        $skip = Get-LogCount
        Start-Process $app.Exe -ArgumentList '--background' | Out-Null
        Wait-Spare $skip
    }
    Add-Memory 'idle' $app
    Invoke-Open $app | Out-Null
    Add-Memory 'win1' $app
    for ($k = 2; $k -le 5; $k++) { Invoke-Open $app | Out-Null }
    Add-Memory 'win5' $app
    Close-AppWindows $app
    Add-Memory 'closed' $app
    Stop-App $app
}

# ---------------------------------------------------------------- environment
$cpu = Get-CimInstance Win32_Processor | Select-Object -First 1
$cs = Get-CimInstance Win32_ComputerSystem
$os = Get-CimInstance Win32_OperatingSystem
$allEntries = Read-LogEntries
$wvVersion = ''
foreach ($e in $allEntries) { if ($e.Msg -like 'env ready *') { $wvVersion = $e.Msg.Substring('env ready '.Length) } }
$dotnet = (& dotnet --list-runtimes 2>$null | Select-String 'Microsoft.WindowsDesktop.App 10\.' | Select-Object -Last 1) -replace ' \[.*$', ''
$docInfo = Get-Item $Doc
$envInfo = [pscustomobject]@{
    Date      = (Get-Date).ToString('yyyy-MM-dd HH:mm')
    Cpu       = $cpu.Name.Trim()
    Cores     = "$($cpu.NumberOfCores) コア / $($cpu.NumberOfLogicalProcessors) スレッド"
    RamGB     = [math]::Round($cs.TotalPhysicalMemory / 1GB, 1)
    Os        = "$($os.Caption) (build $($os.BuildNumber))"
    WebView2  = $wvVersion
    DotNet    = "$dotnet"
    Doc       = "$($docInfo.Name) ($([math]::Round($docInfo.Length / 1KB, 1)) KB)"
    Runs      = $Runs
    BurstRuns = $burstRuns
}

# ---------------------------------------------------------------- save raw data
$resultsDir = Join-Path $PSScriptRoot 'results'
New-Item -ItemType Directory -Force $resultsDir | Out-Null
$stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
$raw = [pscustomobject]@{ Environment = $envInfo; Timings = $timings; Memory = $memory }
$jsonPath = Join-Path $resultsDir "$stamp.json"
[IO.File]::WriteAllText($jsonPath, ($raw | ConvertTo-Json -Depth 5), (New-Object Text.UTF8Encoding $false))

# ---------------------------------------------------------------- report
& (Join-Path $PSScriptRoot 'make-report.ps1') -Json $jsonPath -Out (Join-Path $root 'docs\benchmark.md')

# 計測前に常駐していたインストール版を復帰
if ($installedResident -and (Test-Path $installedResident)) {
    Start-Process $installedResident -ArgumentList '--background'
    Write-Host "インストール版の常駐を再開しました: $installedResident"
}
Remove-Item Env:MDVIEW_LOG -ErrorAction SilentlyContinue
Remove-Item -Recurse -Force $docDir -ErrorAction SilentlyContinue
Write-Host "`n生データ: $jsonPath" -ForegroundColor Green
