# Markdown Viewer

Windows 用の高速・完全オフライン Markdown ビューア。

- **高速表示**: ダブルクリックから表示まで約 0.2 秒 (常駐プロセス＋初期化済みウィンドウの事前準備。詳細は下記)
- **完全オフライン**: CSS / highlight.js はすべて exe に埋め込み。ネットワーク通信なし
- **GitHub 風の表示**: テーブル、タスクリスト、脚注、絵文字 (`:tada:`)、アラート (`> [!NOTE]`)、コードのシンタックスハイライト、ライト/ダーク自動切替
- **自動リロード**: ファイルを保存すると即座に再描画 (スクロール位置を保持)
- **リンク**: 相対リンクの `.md` はアプリ内で移動 (Alt+← で戻る)、Web リンクは既定ブラウザ、その他のファイルは関連付けアプリで開く
- **文字コード**: UTF-8 / UTF-16 (BOM) / Shift_JIS を自動判別
- ドラッグ＆ドロップで開く、ウィンドウ位置・サイズを記憶

## 2 つのエディション

| | v1 単独起動版 (Standalone) | v2 常駐版 (Resident) |
|---|---|---|
| プロジェクト | `src/MarkdownViewer.Standalone` | `src/MarkdownViewer` |
| 実行ファイル | `MarkdownViewerStandalone.exe` | `MarkdownViewer.exe` |
| 方式 | 1 ファイル = 1 プロセス。閉じると終了 | 常駐プロセス + 初期化済みスペアウィンドウ |
| 表示まで (通常時) | 約 0.8 秒 | **約 0.19 秒** |
| 待機中メモリ | 0 MB | 約 133 MB |

性能・メモリの詳しい比較は **[docs/benchmark.md](docs/benchmark.md)** を参照してください。
Mermaid / PlantUML 対応の検討結果は [docs/diagram-support.md](docs/diagram-support.md) にあります (未実装)。
2 つは exe 名・データフォルダ・WebView2 キャッシュ・関連付け名がすべて別なので、同時にインストールして比較できます。
Markdown 変換・CSS・関連付けなどの共通コードは `src/Shared` にあり、両方が同じものを使います。

## 必要環境

- Windows 10 / 11 (x64)
- [.NET 10 デスクトップランタイム](https://dotnet.microsoft.com/download/dotnet/10.0)
- Microsoft Edge WebView2 ランタイム (Windows 11 は標準搭載)

## ビルド & インストール

```powershell
# ビルド (publish\resident と publish\standalone に出力。-Edition で片方だけも可)
powershell -ExecutionPolicy Bypass -File build.ps1

# v2 常駐版をインストール (%LOCALAPPDATA%\Programs\MarkdownViewer、ログオン時事前起動あり)
powershell -ExecutionPolicy Bypass -File install.ps1
powershell -ExecutionPolicy Bypass -File install.ps1 -NoStartup              # 事前起動なし

# v1 単独起動版をインストール (%LOCALAPPDATA%\Programs\MarkdownViewerStandalone)
powershell -ExecutionPolicy Bypass -File install.ps1 -Edition Standalone

# アンインストール
powershell -ExecutionPolicy Bypass -File install.ps1 -Uninstall
powershell -ExecutionPolicy Bypass -File install.ps1 -Edition Standalone -Uninstall
```

管理者権限は不要です (関連付けは HKCU に登録)。

### .md ファイルの関連付けについて

`install.ps1` (または `<exe> --register`) で以下を登録します。

- `.md` `.markdown` `.mdown` `.mkd` `.mkdn` `.mdwn` `.mdtxt` `.mdtext`
- 右クリック →「プログラムから開く」に表示 (両エディションを入れると両方が出ます)
- 「既定のアプリ」設定に「Markdown Viewer」/「Markdown Viewer (Standalone)」として表示

Windows 10/11 では、別のアプリ (VS Code など) を既定に選んだことがある場合、セキュリティ上の理由でアプリから既定を変更できません。登録後に表示されるダイアログで「はい」を選ぶと設定画面が開くので、`.md` の既定を使いたいエディションに変更してください。
(または .md ファイルを右クリック →「プログラムから開く」→「別のプログラムを選択」→ 使いたいエディション →「常に使う」)

解除は `<exe> --unregister` (元の既定値に戻します)。

## v2 の高速化の仕組み (常駐)

表示エンジン (WebView2 = Edge) の起動に毎回 0.4〜1 秒かかるため、常駐方式にしています。

1. 最初の起動プロセスが常駐し、WebView2 を初期化済みの**非表示ウィンドウ (スペア)** を 1 つ用意しておく
2. 以降 `.md` を開くと、新しいプロセスはパスを名前付きパイプで常駐プロセスに渡してすぐ終了
3. 常駐プロセスはスペアにページを読み込み、描画できた時点でウィンドウを表示 (白画面なし)
4. 使ったスペアの代わりを裏で再び用意

`install.ps1` は既定でスタートアップに `MarkdownViewer.exe --background` を登録し、ログオン時に事前起動します (初回から高速)。
待機中のメモリ使用量は約 133 MB です。不要なら `install.ps1 -NoStartup` でインストールしてください (2 回目以降のみ高速になります)。
複数ファイルを立て続けに開くとスペアの補充が間に合わず、v1 と同程度の速さになります ([docs/benchmark.md](docs/benchmark.md) 参照)。

- ウィンドウをすべて閉じても常駐は続きます。終了するには `MarkdownViewer.exe --exit`
- 既に開いているファイルを再度開くと、そのウィンドウが前面に出ます

## ショートカット

| キー | 動作 |
|------|------|
| Ctrl+O | ファイルを開く |
| Ctrl+F | ページ内検索 |
| F5 | 再読み込み |
| Alt+← / Alt+→ / Backspace | 戻る / 進む / 戻る (左上の ← → ボタンでも可) |
| Ctrl+ホイール / Ctrl+0 | 拡大縮小 / リセット |
| Ctrl+P | 印刷 (PDF 保存も可) |
| Ctrl+E | エクスプローラーでファイルの場所を開く |
| Ctrl+W | 閉じる |

## 構成

```
MarkdownViewer.sln
src/Shared/                     両エディション共通
  Shared.props                  共通ビルド設定 (各 csproj が Import)
  AppPaths.cs                   データフォルダ / デバッグログ
  MarkdownRenderer.cs           Markdig による HTML 変換、文字コード判別
  PathMap.cs                    ローカルパス ⇔ https://mdview.example/C:/... の変換
  FileAssociation.cs            レジストリ (HKCU) への関連付け登録
  Resources/                    埋め込みリソース (CSS, JS, highlight.js, アイコン)
src/MarkdownViewer/             v2 常駐版
  AppInfo.cs                    エディション名 (exe・データフォルダ・ProgID の元)
  Program.cs                    --register, --unregister, --background, --exit
  SingleInstance.cs             常駐プロセスとの名前付きパイプ通信
  ViewerApp.cs                  常駐管理、WebView2 環境の共有、スペアウィンドウ
  MainForm.cs                   WebView2 ホスト、仮想ホスト配信、リンク処理、自動リロード
src/MarkdownViewer.Standalone/  v1 単独起動版
  AppInfo.cs / Program.cs / MainForm.cs
bench/
  benchmark.ps1                 両エディションの速度・メモリを計測 → docs/benchmark.md を生成
  make-report.ps1               結果 JSON からドキュメントだけ再生成
  results/                      計測結果 (JSON)
docs/benchmark.md               性能・メモリ比較 (自動生成)
docs/diagram-support.md         Mermaid / PlantUML 対応の検討メモ
tools/make-icon.ps1             アイコン生成スクリプト
```

ローカルファイルは `https://mdview.example/<絶対パス>` という仮想 URL で WebView2 に配信します。
これにより相対パスの画像・リンクがそのまま解決されます。
`.local` ドメインは mDNS 解決待ちで約 2 秒遅延するため、予約済み TLD の `.example` を使用しています。

ページには CSP を設定しており、Markdown 内に書かれた `<script>` は実行されません。

### デバッグログ

環境変数 `MDVIEW_LOG` にファイルパスを設定して起動すると、ナビゲーションやリクエストのタイミングを記録します。
`bench/benchmark.ps1` はこのログの `WINDOW` (ウィンドウ表示) と `READY` (内容表示) の時刻を使って計測しています。
