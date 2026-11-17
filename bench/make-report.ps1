# benchmark.ps1 の結果 JSON から比較ドキュメント (Markdown) を生成する。
#   powershell -ExecutionPolicy Bypass -File bench\make-report.ps1 [-Json bench\results\xxx.json] [-Out docs\benchmark.md]
param([string]$Json, [string]$Out)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
if (-not $Json) { $Json = (Get-ChildItem (Join-Path $PSScriptRoot 'results\*.json') | Sort-Object Name | Select-Object -Last 1).FullName }
if (-not $Out) { $Out = Join-Path $root 'docs\benchmark.md' }

$data = [IO.File]::ReadAllText($Json, [Text.Encoding]::UTF8) | ConvertFrom-Json
$envInfo = $data.Environment
$timings = @($data.Timings)
$memory = @($data.Memory)

# ---------------------------------------------------------------- helpers
function Get-Stats($values) {
    $a = @($values | Where-Object { $null -ne $_ } | ForEach-Object { [double]$_ } | Sort-Object)
    $n = $a.Count
    if ($n -eq 0) { return $null }
    $med = if ($n % 2) { $a[[int](($n - 1) / 2)] } else { ($a[$n / 2 - 1] + $a[$n / 2]) / 2 }
    [pscustomobject]@{ N = $n; Median = $med; Mean = ($a | Measure-Object -Average).Average; Min = $a[0]; Max = $a[-1] }
}
function Ms($v) { if ($null -eq $v) { '—' } else { '{0:N0} ms' -f $v } }
function Mb($v) { if ($null -eq $v) { '—' } else { '{0:N0} MB' -f $v } }
# 等幅フォントでの表示幅 (全角 = 2)。罫線・ブロック文字 (U+2500–U+259F) は 1 幅として扱う
function Get-DisplayWidth([string]$s) {
    $w = 0
    foreach ($c in $s.ToCharArray()) {
        $code = [int]$c
        $w += if ($code -le 0xFF -or ($code -ge 0x2500 -and $code -le 0x259F)) { 1 } else { 2 }
    }
    $w
}
function Format-Pad([string]$s, [int]$width) { $s + (' ' * [math]::Max(0, $width - (Get-DisplayWidth $s))) }
function Get-Bar([double]$v, [double]$max, [int]$width = 32) {
    if ($max -le 0) { return '' }
    $n = [math]::Max(1, [math]::Round($v / $max * $width))
    if ($v -le 0) { $n = 0 }
    '█' * $n
}
function Get-Ratio($a, $b) { if (-not $b) { '—' } else { '{0:N1} 倍' -f ($a / $b) } }
# v1 の値 $a と v2 の値 $b を比べた文言 (差が 10% 未満なら同等とみなす)
function Compare-Time($a, $b) {
    if (-not $a -or -not $b) { return '—' }
    if ([math]::Abs($a - $b) / [math]::Max($a, $b) -lt 0.10) { return ('ほぼ同等 ({0:+#,0;-#,0;0} ms)' -f ($b - $a)) }
    if ($b -lt $a) { 'v2 が {0}速い' -f (Get-Ratio $a $b) } else { 'v1 が {0}速い' -f (Get-Ratio $b $a) }
}

$scenarios = @(
    [pscustomobject]@{ Key = 'v1-cold';   Ed = 'v1'; Name = 'v1 起動 (他にウィンドウなし)';        Desc = 'ダブルクリックのたびにプロセスと WebView2 を新規起動する、v1 の通常ケース' }
    [pscustomobject]@{ Key = 'v1-second'; Ed = 'v1'; Name = 'v1 2 つ目のウィンドウ';              Desc = '1 つ目を開いたまま別ファイルを開く。WebView2 のブラウザプロセスは共有される' }
    [pscustomobject]@{ Key = 'v2-cold';   Ed = 'v2'; Name = 'v2 初回起動 (常駐なし)';             Desc = '常駐プロセスがない状態から開く (事前起動なしでの最初の 1 回)' }
    [pscustomobject]@{ Key = 'v2-warm';   Ed = 'v2'; Name = 'v2 常駐中 (スペア準備済み)';         Desc = '2 回目以降、またはログオン時に事前起動した場合の通常ケース' }
    [pscustomobject]@{ Key = 'v2-burst';  Ed = 'v2'; Name = 'v2 常駐中・連続オープン';            Desc = '直前に開いた直後でスペアの準備が間に合わない場合 (WebView2 環境は共有)' }
)
$stats = @{}
$winStats = @{}
foreach ($s in $scenarios) {
    $rows = @($timings | Where-Object Scenario -eq $s.Key)
    $stats[$s.Key] = Get-Stats ($rows | ForEach-Object ReadyMs)
    $winStats[$s.Key] = Get-Stats ($rows | ForEach-Object WindowMs)
}

$states = @(
    [pscustomobject]@{ Key = 'idle';   Name = '待機中 (ウィンドウなし)' }
    [pscustomobject]@{ Key = 'win1';   Name = '1 ウィンドウ' }
    [pscustomobject]@{ Key = 'win5';   Name = '5 ウィンドウ' }
    [pscustomobject]@{ Key = 'closed'; Name = '全ウィンドウを閉じた後' }
)
function Get-Mem($ed, $state) { $memory | Where-Object { $_.Edition -eq $ed -and $_.State -eq $state } | Select-Object -First 1 }

$v1Cold = $stats['v1-cold'].Median
$v2Warm = $stats['v2-warm'].Median
$v2Cold = $stats['v2-cold'].Median
$v1Second = $stats['v1-second'].Median
$v2Burst = $stats['v2-burst'].Median
$m = @{}
foreach ($ed in 'v1', 'v2') { foreach ($st in $states) { $m["$ed-$($st.Key)"] = (Get-Mem $ed $st.Key).TotalPrivMB } }
$perWin1 = ($m['v1-win5'] - $m['v1-win1']) / 4
$perWin2 = ($m['v2-win5'] - $m['v2-win1']) / 4

# ---------------------------------------------------------------- build markdown
$sb = New-Object Text.StringBuilder
function L([string]$s = '') { [void]$sb.AppendLine($s) }

L '# Markdown Viewer 性能・メモリ比較'
L
L '**v1 単独起動版** (前回版) と **v2 常駐版** (今回版) の、ファイルを開いてから表示されるまでの時間とメモリ使用量の比較です。'
L
L ('> このドキュメントは `bench/benchmark.ps1` により自動生成されました ({0})。' -f $envInfo.Date)
L ('> 生データ: `bench/results/{0}`' -f (Split-Path $Json -Leaf))
L

L '## 要約'
L
L '| 指標 | v1 単独起動版 | v2 常駐版 | 比較 |'
L '|------|-------------:|---------:|------|'
L ('| ファイルを開いて表示されるまで (通常時) | {0} | **{1}** | {2} |' -f (Ms $v1Cold), (Ms $v2Warm), (Compare-Time $v1Cold $v2Warm))
L ('| 〃 (v2 の常駐プロセスがない最初の 1 回) | {0} | {1} | {2} |' -f (Ms $v1Cold), (Ms $v2Cold), (Compare-Time $v1Cold $v2Cold))
L ('| 〃 (直前に別のファイルを開いた直後) | {0} | {1} | {2} |' -f (Ms $v1Second), (Ms $v2Burst), (Compare-Time $v1Second $v2Burst))
L ('| メモリ: 何も開いていないとき | {0} | {1} | v2 は常駐分 **+{2:N0} MB** |' -f (Mb $m['v1-idle']), (Mb $m['v2-idle']), ($m['v2-idle'] - $m['v1-idle']))
L ('| メモリ: 使った後に全ウィンドウを閉じたとき | {0} | {1} | +{2:N0} MB |' -f (Mb $m['v1-closed']), (Mb $m['v2-closed']), ($m['v2-closed'] - $m['v1-closed']))
L ('| メモリ: 1 ウィンドウ | {0} | {1} | {2:+#,0;-#,0;0} MB |' -f (Mb $m['v1-win1']), (Mb $m['v2-win1']), ($m['v2-win1'] - $m['v1-win1']))
L ('| メモリ: 5 ウィンドウ | {0} | {1} | {2:+#,0;-#,0;0} MB |' -f (Mb $m['v1-win5']), (Mb $m['v2-win5']), ($m['v2-win5'] - $m['v1-win5']))
L ('| メモリ: ウィンドウ 1 枚追加あたり | {0} | {1} | |' -f (Mb $perWin1), (Mb $perWin2))
L
L '時間はすべて中央値。メモリは本体プロセスと WebView2 (msedgewebview2.exe) 子プロセスのプライベートメモリの合計です。'
L

L '## 比較対象'
L
L '| | v1 単独起動版 | v2 常駐版 |'
L '|---|---|---|'
L '| プロジェクト | `src/MarkdownViewer.Standalone` | `src/MarkdownViewer` |'
L '| 実行ファイル | `MarkdownViewerStandalone.exe` | `MarkdownViewer.exe` |'
L '| プロセス | 1 ファイル = 1 プロセス。閉じると終了 | 1 つの常駐プロセスが全ウィンドウを管理 |'
L '| WebView2 | 起動のたびに環境を作成・初期化 | 環境を共有。初期化済みの非表示ウィンドウ (スペア) を常に 1 つ待機 |'
L '| 2 回目以降の起動 | 1 回目と同じ処理 | 新プロセスはパスをパイプで渡して即終了 → スペアに読み込んで表示 |'
L '| 待機中のリソース | なし | スペア (サスペンド + 低メモリモード) と WebView2 プロセス群 |'
L
L 'Markdown 変換・CSS・JavaScript などの共通部分 (`src/Shared`) は両者で同一です。'
L

L '## 1. 表示速度'
L
L '「プロセス生成 (OS 記録の起動時刻) → 内容が表示されるまで」の時間です。'
L 'v1 はウィンドウを先に出してから内容を描画するため、「ウィンドウ表示」(白いウィンドウが出るまで) も併記しています。v2 のスペア使用時は描画完了後にウィンドウを出すため両者は一致します。'
L
$maxMed = ($scenarios | ForEach-Object { if ($stats[$_.Key]) { $stats[$_.Key].Median } else { 0 } } | Measure-Object -Maximum).Maximum
$labelW = ($scenarios | ForEach-Object { Get-DisplayWidth $_.Name } | Measure-Object -Maximum).Maximum + 2
L '```text'
L 'ファイルを開いて表示されるまで (中央値, 短いほど良い)'
L
foreach ($s in $scenarios) {
    $st = $stats[$s.Key]; if (-not $st) { continue }
    L ((Format-Pad $s.Name $labelW) + (Format-Pad (Get-Bar $st.Median $maxMed) 34) + ('{0,6:N0} ms' -f $st.Median))
}
L '```'
L
L '| シナリオ | 内容表示 中央値 | 平均 | 最小 | 最大 | ウィンドウ表示 中央値 | 回数 |'
L '|----------|-------:|-----:|-----:|-----:|-------:|----:|'
foreach ($s in $scenarios) {
    $st = $stats[$s.Key]; if (-not $st) { continue }
    $ws = $winStats[$s.Key]
    L ('| {0} | **{1}** | {2} | {3} | {4} | {5} | {6} |' -f $s.Name, (Ms $st.Median), (Ms $st.Mean), (Ms $st.Min), (Ms $st.Max), (Ms $(if ($ws) { $ws.Median })), $st.N)
}
L
foreach ($s in $scenarios) { L ('- **{0}**: {1}' -f $s.Name, $s.Desc) }
L

L '## 2. メモリ使用量'
L
L '各状態で 5 秒待って安定させてから計測しました。'
L
$maxMem = ($memory | Measure-Object TotalPrivMB -Maximum).Maximum
$memLabelW = ($states | ForEach-Object { Get-DisplayWidth $_.Name } | Measure-Object -Maximum).Maximum + 6
L '```text'
L 'プライベートメモリ合計 (少ないほど良い)'
foreach ($st in $states) {
    L
    foreach ($ed in 'v1', 'v2') {
        $v = $m["$ed-$($st.Key)"]
        $label = if ($ed -eq 'v1') { $st.Name } else { '' }
        L ((Format-Pad $label $memLabelW) + $ed + '  ' + (Format-Pad (Get-Bar $v $maxMem) 34) + ('{0,6:N0} MB' -f $v))
    }
}
L '```'
L
L '| 状態 | 版 | 合計 (プライベート) | 内訳: 本体 | 内訳: WebView2 | プロセス数 (本体 + WebView2) | 参考: ワーキングセット合計 |'
L '|------|----|-----:|-----:|-----:|-----:|-----:|'
foreach ($st in $states) {
    foreach ($ed in 'v1', 'v2') {
        $x = Get-Mem $ed $st.Key
        if (-not $x) { continue }
        L ('| {0} | {1} | **{2}** | {3} | {4} | {5} + {6} | {7} |' -f $st.Name, $ed, (Mb $x.TotalPrivMB), (Mb $x.AppPrivMB), (Mb $x.WebViewPrivMB), $x.AppProcs, $x.WebViewProcs, (Mb $x.TotalWsMB))
    }
}
L

L '## 3. 考察'
L
L ('- **通常時の表示は v2 が約 {0}速い** ({1} → {2})。v1 は毎回 .NET ランタイムと WebView2 (Edge のブラウザプロセス) を起動するのに対し、v2 は起動済みのスペアにページを読み込むだけで済むため。' -f (Get-Ratio $v1Cold $v2Warm), (Ms $v1Cold), (Ms $v2Warm))
L ('- v2 の内訳は、新しく起動したプロセスが常駐プロセスにパスを渡すまで (.NET の起動を含む) と、ページの描画です。WebView2 の起動待ちがありません。')
L ('- **常駐プロセスがない最初の 1 回**: v2 {0}、v1 {1} で、{2}。インストール時にログオン時の事前起動 (`--background`) を登録すれば、この遅い 1 回を避けられます。' -f (Ms $v2Cold), (Ms $v1Cold), (Compare-Time $v1Cold $v2Cold))
L ('- v1 でも既に別のウィンドウを開いていればブラウザプロセスが共有されるので、2 つ目は速くなります ({0})。' -f (Ms $v1Second))
if ($v2Burst -and $v1Second -and $v2Burst -lt $v1Second * 0.9) {
    L ('- v2 で直前に開いた直後 (スペア補充前) に次を開く場合も {0} で、v1 の 2 つ目 ({1}) より速くなります。.NET の起動が不要なためです。' -f (Ms $v2Burst), (Ms $v1Second))
} else {
    L ('- **弱点**: v2 で直前に開いた直後 (スペア補充前) に次を開くと {0} かかります。v1 の 2 つ目 ({1}) との比較では{2}で、常駐の利点が出ません。スペアがないため WebView2 コントロールを新規作成していることと、直前のページ描画・スペア準備と処理が重なることが原因です。複数ファイルを一度に開く使い方では、常駐の効果が薄れます。' -f (Ms $v2Burst), (Ms $v1Second), (Compare-Time $v1Second $v2Burst))
}
L ('- **v2 の代償は待機中のメモリ**です。何も開いていなくても約 {0} を使い続けます (本体 + WebView2 プロセス群 + スペア)。v1 は閉じれば 0 です。' -f (Mb $m['v2-idle']))
if ($m['v2-closed'] -gt $m['v2-idle'] * 1.2) {
    L ('- さらに、v2 は一度ウィンドウを開いて閉じた後も {0} と、起動直後の待機状態 ({1}) より {2:N0} MB 多く残ります。WebView2 のブラウザプロセス・GPU プロセスが確保したキャッシュがすぐには解放されないためです。' -f (Mb $m['v2-closed']), (Mb $m['v2-idle']), ($m['v2-closed'] - $m['v2-idle']))
}
$diff1 = $m['v2-win1'] - $m['v1-win1']; $diff5 = $m['v2-win5'] - $m['v1-win5']
L ('- ウィンドウを開いているときの差は 1 ウィンドウで {0:+#,0;-#,0;0} MB、5 ウィンドウで {1:+#,0;-#,0;0} MB です。v1 はウィンドウごとに .NET プロセスが 1 つずつ増えます (本体だけで 5 ウィンドウ {2})。v2 はプロセスが 1 つですが、スペアを 1 つ余分に持っています。' -f $diff1, $diff5, (Mb (Get-Mem 'v1' 'win5').AppPrivMB))
if ($diff5 -lt 0) { L '  ウィンドウを多く開く使い方では、v2 の方が省メモリになります。' }
L
L '### どちらを使うか'
L
L '| こんな場合 | おすすめ |'
L '|-----------|---------|'
L '| .md を 1 つずつ頻繁に開く / 開く速さを最優先 | **v2 常駐版** (ログオン時事前起動あり) |'
L '| ときどきしか開かない / 常駐メモリを避けたい | **v1 単独起動版**、または v2 を `-NoStartup` でインストール (2 回目以降のみ高速) |'
L '| メモリが少ない PC (8 GB 以下など) | **v1 単独起動版** |'
L

L '## 4. 測定環境と方法'
L
L '| 項目 | 値 |'
L '|------|----|'
L ('| 測定日時 | {0} |' -f $envInfo.Date)
L ('| CPU | {0} ({1}) |' -f $envInfo.Cpu, $envInfo.Cores)
L ('| メモリ | {0} GB |' -f $envInfo.RamGB)
L ('| OS | {0} |' -f $envInfo.Os)
L ('| WebView2 ランタイム | {0} |' -f $envInfo.WebView2)
L ('| .NET | {0} |' -f $envInfo.DotNet)
L ('| 表示したファイル | {0} (見出し・表・コードブロック・画像を含む) |' -f $envInfo.Doc)
L ('| 試行回数 | 各 {0} 回 (連続オープン系は {1} 回)。v1 起動・v2 初回起動・v2 常駐中は最初の 1 回をウォームアップとして除外 |' -f $envInfo.Runs, $envInfo.BurstRuns)
L
L '**時間の測り方**: 両アプリは環境変数 `MDVIEW_LOG` が設定されているとき、ミリ秒単位のタイムスタンプ付きログを出力します。'
L '起点はクリックされたプロセスの OS 上の生成時刻 (`Process.StartTime`)、終点は `READY` (ウィンドウが表示され、文書の DOM 構築が完了した時点) です。'
L '画像の読み込み完了は待ちません。PowerShell からの起動要求のオーバーヘッドは含みません。'
L
L '**v2 の常駐中の計測**: 各回でウィンドウを閉じ、新しいスペアの準備が終わってから次を開いています。'
L 'ファイルは毎回別名のコピーを使っています。v2 は同じファイルを開くと既存ウィンドウを前面に出すだけになるためです。'
L
L '**メモリの測り方**: 本体プロセスと、そのアプリ専用のユーザーデータフォルダを使う `msedgewebview2.exe` の `PrivateMemorySize64` の合計です。'
L 'v1 と v2 はデータフォルダが別なので、互いのプロセスは混ざりません。ワーキングセットはプロセス間の共有メモリを重複して数えるため、参考値です。'
L
L '**注意**: OS のファイルキャッシュが温まった状態での値です。PC 再起動直後の 1 回目は、どちらもこれより遅くなります。他のアプリの負荷でも変動します。'
L

L '## 5. 再測定'
L
L '```powershell'
L 'powershell -ExecutionPolicy Bypass -File bench\benchmark.ps1            # ビルド → 計測 → このファイルを再生成'
L 'powershell -ExecutionPolicy Bypass -File bench\benchmark.ps1 -Runs 20   # 試行回数を増やす'
L 'powershell -ExecutionPolicy Bypass -File bench\make-report.ps1          # 最新の結果 JSON からドキュメントだけ再生成'
L '```'
L
L '<details>'
L '<summary>各回の計測値 (ms)</summary>'
L
L '| シナリオ | 内容表示 | ウィンドウ表示 |'
L '|----------|------|------|'
foreach ($s in $scenarios) {
    $rows = @($timings | Where-Object Scenario -eq $s.Key)
    if (-not $rows.Count) { continue }
    L ('| {0} | {1} | {2} |' -f $s.Name, (($rows | ForEach-Object ReadyMs) -join ', '), (($rows | ForEach-Object { if ($null -ne $_.WindowMs) { $_.WindowMs } else { '—' } }) -join ', '))
}
L
L '</details>'

New-Item -ItemType Directory -Force (Split-Path $Out) | Out-Null
[IO.File]::WriteAllText($Out, $sb.ToString(), (New-Object Text.UTF8Encoding $false))
Write-Host "ドキュメントを生成しました: $Out" -ForegroundColor Green
