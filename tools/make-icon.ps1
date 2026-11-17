# アプリアイコン (src/MarkdownViewer/Resources/app.ico) を生成する。通常は再実行不要。
param([string]$Out)
$ErrorActionPreference = 'Stop'
if (-not $Out) { $Out = Join-Path (Split-Path -Parent $MyInvocation.MyCommand.Path) '..\src\MarkdownViewer\Resources\app.ico' }
$Out = [System.IO.Path]::GetFullPath($Out)

Add-Type -AssemblyName System.Drawing

function New-IconPng([int]$size) {
    $bmp = New-Object System.Drawing.Bitmap $size, $size
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = 'AntiAlias'
    $g.TextRenderingHint = 'AntiAliasGridFit'
    $g.Clear([System.Drawing.Color]::Transparent)

    $r = [Math]::Max(2, [int]($size * 0.18))
    $rect = New-Object System.Drawing.RectangleF 0, 0, ($size - 1), ($size - 1)
    $path = New-Object System.Drawing.Drawing2D.GraphicsPath
    $d = $r * 2
    $path.AddArc($rect.X, $rect.Y, $d, $d, 180, 90)
    $path.AddArc($rect.Right - $d, $rect.Y, $d, $d, 270, 90)
    $path.AddArc($rect.Right - $d, $rect.Bottom - $d, $d, $d, 0, 90)
    $path.AddArc($rect.X, $rect.Bottom - $d, $d, $d, 90, 90)
    $path.CloseFigure()
    $brush = New-Object System.Drawing.Drawing2D.LinearGradientBrush $rect, ([System.Drawing.Color]::FromArgb(255, 37, 99, 235)), ([System.Drawing.Color]::FromArgb(255, 29, 78, 216)), 90
    $g.FillPath($brush, $path)

    # "M" と "↓" を描く (Markdown ロゴ風)
    $white = [System.Drawing.Brushes]::White
    $pen = New-Object System.Drawing.Pen ([System.Drawing.Color]::White), ([single]([Math]::Max(1.5, $size * 0.09)))
    $pen.LineJoin = 'Round'; $pen.StartCap = 'Round'; $pen.EndCap = 'Round'
    $s = $size
    $pts = @(
        (New-Object System.Drawing.PointF ($s*0.16), ($s*0.72)),
        (New-Object System.Drawing.PointF ($s*0.16), ($s*0.30)),
        (New-Object System.Drawing.PointF ($s*0.33), ($s*0.50)),
        (New-Object System.Drawing.PointF ($s*0.50), ($s*0.30)),
        (New-Object System.Drawing.PointF ($s*0.50), ($s*0.72))
    )
    $g.DrawLines($pen, $pts)
    $g.DrawLine($pen, ($s*0.71), ($s*0.28), ($s*0.71), ($s*0.62))
    $arrow = @(
        (New-Object System.Drawing.PointF ($s*0.58), ($s*0.54)),
        (New-Object System.Drawing.PointF ($s*0.84), ($s*0.54)),
        (New-Object System.Drawing.PointF ($s*0.71), ($s*0.74))
    )
    $g.FillPolygon($white, $arrow)
    $g.Dispose()

    $ms = New-Object System.IO.MemoryStream
    $bmp.Save($ms, [System.Drawing.Imaging.ImageFormat]::Png)
    $bmp.Dispose()
    return ,$ms.ToArray()
}

$sizes = 16, 24, 32, 48, 64, 128, 256
$images = foreach ($sz in $sizes) { ,(New-IconPng $sz) }

$fs = [System.IO.File]::Create($Out)
$bw = New-Object System.IO.BinaryWriter $fs
$bw.Write([uint16]0); $bw.Write([uint16]1); $bw.Write([uint16]$sizes.Count)
$offset = 6 + 16 * $sizes.Count
for ($i = 0; $i -lt $sizes.Count; $i++) {
    $sz = $sizes[$i]; $data = $images[$i]
    $dim = if ($sz -ge 256) { 0 } else { $sz }
    $bw.Write([byte]$dim); $bw.Write([byte]$dim); $bw.Write([byte]0); $bw.Write([byte]0)
    $bw.Write([uint16]1); $bw.Write([uint16]32)
    $bw.Write([uint32]$data.Length); $bw.Write([uint32]$offset)
    $offset += $data.Length
}
foreach ($data in $images) { $bw.Write($data) }
$bw.Close()
Write-Host "Wrote $Out"
