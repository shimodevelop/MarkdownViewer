---
title: front matter は表示されません
---

# Markdown Viewer サンプル

**太字**、*斜体*、~~取り消し線~~、==マーカー==、`インラインコード`、[外部リンク](https://example.com)、[同じフォルダの別ファイル](other.md)。

> [!NOTE]
> GitHub 形式のアラートに対応しています。

> [!WARNING]
> 警告の表示例です。

> 普通の引用です。

## リスト

- 箇条書き
  - ネスト
- [x] 完了したタスク
- [ ] 未完了のタスク

1. 番号付き
2. リスト

## 表

| 機能 | 対応 | 備考 |
|:-----|:----:|-----:|
| テーブル | ✅ | 左/中央/右寄せ |
| 脚注 | ✅ | [^1] |
| 絵文字 | :tada: | `:tada:` |

## コード

```csharp
// シンタックスハイライト (オフライン)
public static int Fib(int n) => n < 2 ? n : Fib(n - 1) + Fib(n - 2);
```

```python
def hello(name: str) -> None:
    print(f"こんにちは, {name}!")
```

## 画像

![アイコン](../src/MarkdownViewer/Resources/app.ico)

<details>
<summary>折りたたみ (HTML)</summary>

中身です。

</details>

キーボード: <kbd>Ctrl</kbd>+<kbd>F</kbd> で検索

[^1]: 脚注の本文です。
