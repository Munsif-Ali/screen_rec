Add-Type -AssemblyName System.Drawing

$resourceDir = Join-Path $PSScriptRoot '../windows/runner/resources'
$sizes = @(16, 20, 24, 32, 48, 64, 128, 256)
$entries = foreach ($size in $sizes) {
    $bitmap = [Drawing.Bitmap]::new($size, $size)
    $graphics = [Drawing.Graphics]::FromImage($bitmap)
    $stream = [IO.MemoryStream]::new()
    $tile = [Drawing.Drawing2D.GraphicsPath]::new()
    try {
        $graphics.SmoothingMode = [Drawing.Drawing2D.SmoothingMode]::AntiAlias
        $graphics.ScaleTransform($size / 64.0, $size / 64.0)
        $tile.AddArc(2, 2, 24, 24, 180, 90)
        $tile.AddArc(38, 2, 24, 24, 270, 90)
        $tile.AddArc(38, 38, 24, 24, 0, 90)
        $tile.AddArc(2, 38, 24, 24, 90, 90)
        $tile.CloseFigure()
        $gradient = [Drawing.Drawing2D.LinearGradientBrush]::new(
            [Drawing.Rectangle]::new(2, 2, 60, 60),
            [Drawing.ColorTranslator]::FromHtml('#825BFF'),
            [Drawing.ColorTranslator]::FromHtml('#35228D'), 55.0
        )
        $frame = [Drawing.Pen]::new([Drawing.Color]::White, 4.5)
        $frame.StartCap = [Drawing.Drawing2D.LineCap]::Round
        $frame.EndCap = [Drawing.Drawing2D.LineCap]::Round
        $frame.LineJoin = [Drawing.Drawing2D.LineJoin]::Round
        $dot = [Drawing.SolidBrush]::new([Drawing.ColorTranslator]::FromHtml('#FF7291'))
        try {
            $graphics.FillPath($gradient, $tile)
            foreach ($corner in @(
                @(25, 17, 17, 17, 17, 25),
                @(39, 17, 47, 17, 47, 25),
                @(25, 47, 17, 47, 17, 39),
                @(39, 47, 47, 47, 47, 39)
            )) {
                $graphics.DrawLines($frame, [Drawing.PointF[]]@(
                    [Drawing.PointF]::new($corner[0], $corner[1]),
                    [Drawing.PointF]::new($corner[2], $corner[3]),
                    [Drawing.PointF]::new($corner[4], $corner[5])
                ))
            }
            $graphics.FillEllipse($dot, 25, 25, 14, 14)
        } finally {
            $gradient.Dispose()
            $frame.Dispose()
            $dot.Dispose()
        }
        $bitmap.Save($stream, [Drawing.Imaging.ImageFormat]::Png)
        $png = $stream.ToArray()
        if ($size -eq 256) {
            [IO.File]::WriteAllBytes((Join-Path $resourceDir 'freerec_logo.png'), $png)
        }
        @{ Size = $size; Png = $png }
    } finally {
        $tile.Dispose()
        $stream.Dispose()
        $graphics.Dispose()
        $bitmap.Dispose()
    }
}

$icon = [IO.BinaryWriter]::new([IO.File]::Create((Join-Path $resourceDir 'app_icon.ico')))
try {
    $icon.Write([uint16]0)
    $icon.Write([uint16]1)
    $icon.Write([uint16]$entries.Count)
    $offset = 6 + 16 * $entries.Count
    foreach ($entry in $entries) {
        $dimension = [byte]($entry.Size % 256)
        $icon.Write($dimension)
        $icon.Write($dimension)
        $icon.Write([uint16]0)
        $icon.Write([uint16]1)
        $icon.Write([uint16]32)
        $icon.Write([uint32]$entry.Png.Length)
        $icon.Write([uint32]$offset)
        $offset += $entry.Png.Length
    }
    foreach ($entry in $entries) { $icon.Write([byte[]]$entry.Png) }
} finally {
    $icon.Dispose()
}
