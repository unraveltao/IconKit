Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'

Add-Type -AssemblyName WindowsBase
Add-Type -AssemblyName PresentationCore
Add-Type -AssemblyName PresentationFramework

if (-not ('IconKitNative.Ico' -as [type])) {
    Add-Type -TypeDefinition @'
using System;

namespace IconKitNative
{
    public static class Ico
    {
        // pixels: BGRA, premultiplied alpha, top-down rows.
        public static byte[] ToDib32(int w, int h, byte[] premul)
        {
            int row = w * 4;
            byte[] px = new byte[row * h];
            for (int y = 0; y < h; y++)
            {
                Buffer.BlockCopy(premul, (h - 1 - y) * row, px, y * row, row);
            }
            for (int i = 0; i < px.Length; i += 4)
            {
                int a = px[i + 3];
                if (a != 0 && a != 255)
                {
                    px[i]     = (byte)Math.Min(255, (px[i]     * 255 + a / 2) / a);
                    px[i + 1] = (byte)Math.Min(255, (px[i + 1] * 255 + a / 2) / a);
                    px[i + 2] = (byte)Math.Min(255, (px[i + 2] * 255 + a / 2) / a);
                }
            }
            int maskRow = ((w + 31) / 32) * 4;
            int maskSize = maskRow * h;
            byte[] outp = new byte[40 + px.Length + maskSize];
            BitConverter.GetBytes(40).CopyTo(outp, 0);
            BitConverter.GetBytes(w).CopyTo(outp, 4);
            BitConverter.GetBytes(h * 2).CopyTo(outp, 8);
            BitConverter.GetBytes((short)1).CopyTo(outp, 12);
            BitConverter.GetBytes((short)32).CopyTo(outp, 14);
            BitConverter.GetBytes(0).CopyTo(outp, 16);
            BitConverter.GetBytes(px.Length).CopyTo(outp, 20);
            Buffer.BlockCopy(px, 0, outp, 40, px.Length);
            return outp;
        }

        public static byte[] Assemble(int[] sizes, byte[][] blobs)
        {
            int n = sizes.Length;
            int header = 6 + 16 * n;
            int total = header;
            for (int i = 0; i < n; i++) total += blobs[i].Length;
            byte[] outp = new byte[total];
            outp[2] = 1;                 // type: icon
            outp[4] = (byte)n;           // count
            int entry = 6;
            int data = header;
            for (int i = 0; i < n; i++)
            {
                int s = sizes[i];
                outp[entry] = (byte)(s >= 256 ? 0 : s);
                outp[entry + 1] = (byte)(s >= 256 ? 0 : s);
                outp[entry + 2] = 0;
                outp[entry + 3] = 0;
                BitConverter.GetBytes((short)1).CopyTo(outp, entry + 4);
                BitConverter.GetBytes((short)32).CopyTo(outp, entry + 6);
                BitConverter.GetBytes(blobs[i].Length).CopyTo(outp, entry + 8);
                BitConverter.GetBytes(data).CopyTo(outp, entry + 12);
                Buffer.BlockCopy(blobs[i], 0, outp, data, blobs[i].Length);
                data += blobs[i].Length;
                entry += 16;
            }
            return outp;
        }
    }
}
'@
}

$script:AllowedElements = @(
    'svg', 'g', 'title', 'desc', 'path', 'circle', 'rect', 'line',
    'polyline', 'polygon', 'ellipse'
)
$script:AllowedAttributes = @(
    'xmlns', 'width', 'height', 'viewBox', 'fill', 'stroke', 'stroke-width',
    'stroke-linecap', 'stroke-linejoin', 'stroke-miterlimit', 'fill-rule',
    'fill-opacity', 'stroke-opacity', 'opacity', 'color', 'd', 'cx', 'cy',
    'r', 'rx', 'ry', 'x', 'y', 'x1', 'y1', 'x2', 'y2', 'points', 'id'
)
$script:MaxSvgBytes = 262144
$script:MaxElements = 400
$script:MaxPathLength = 12000

function Read-IconKitSvgText {
    param([Parameter(Mandatory = $true)][string]$Path)
    $item = Get-Item -LiteralPath $Path -ErrorAction Stop
    if ($item.Length -gt $script:MaxSvgBytes) {
        throw "SVG is too large ($($item.Length) bytes, limit $script:MaxSvgBytes)."
    }
    return [System.IO.File]::ReadAllText($item.FullName, [System.Text.Encoding]::UTF8)
}

function Test-IconKitSvgSafe {
    param([Parameter(Mandatory = $true)][string]$Text)

    if ($Text.IndexOf('<!DOCTYPE', [System.StringComparison]::OrdinalIgnoreCase) -ge 0 -or
        $Text.IndexOf('<!ENTITY', [System.StringComparison]::OrdinalIgnoreCase) -ge 0) {
        throw 'Unsafe SVG: DTD / entity declarations are not allowed.'
    }
    if ($Text.IndexOf('<?xml-stylesheet', [System.StringComparison]::OrdinalIgnoreCase) -ge 0) {
        throw 'Unsafe SVG: stylesheet processing instructions are not allowed.'
    }

    $settings = New-Object System.Xml.XmlReaderSettings
    $settings.DtdProcessing = [System.Xml.DtdProcessing]::Prohibit
    $settings.XmlResolver = $null
    $settings.MaxCharactersInDocument = $script:MaxSvgBytes
    $settings.MaxCharactersFromEntities = 0
    $settings.IgnoreComments = $true
    $settings.IgnoreProcessingInstructions = $true

    $reader = [System.Xml.XmlReader]::Create(
        (New-Object System.IO.StringReader($Text)), $settings)
    $doc = New-Object System.Xml.XmlDocument
    $doc.PreserveWhitespace = $true
    try { $doc.Load($reader) } finally { $reader.Dispose() }

    $count = 0
    $stack = New-Object System.Collections.Stack
    $stack.Push($doc.DocumentElement)
    while ($stack.Count -gt 0) {
        $node = $stack.Pop()
        $count++
        if ($count -gt $script:MaxElements) {
            throw "Unsafe SVG: more than $script:MaxElements elements."
        }
        $local = $node.LocalName
        if ($script:AllowedElements -notcontains $local) {
            throw "Unsafe SVG: element <$local> is not allowed."
        }
        foreach ($attr in $node.Attributes) {
            $an = $attr.LocalName
            if ($an.StartsWith('on', [System.StringComparison]::OrdinalIgnoreCase)) {
                throw "Unsafe SVG: event attribute '$an' is not allowed."
            }
            if ($script:AllowedAttributes -notcontains $an) {
                throw "Unsafe SVG: attribute '$an' is not allowed."
            }
            $v = [string]$attr.Value
            if ($v.IndexOf('url(', [System.StringComparison]::OrdinalIgnoreCase) -ge 0 -or
                $v.IndexOf('javascript:', [System.StringComparison]::OrdinalIgnoreCase) -ge 0 -or
                $v.IndexOf('data:', [System.StringComparison]::OrdinalIgnoreCase) -ge 0) {
                throw "Unsafe SVG: attribute '$an' contains a disallowed reference."
            }
            if ($an -eq 'd' -and $v.Length -gt $script:MaxPathLength) {
                throw "Unsafe SVG: path data is too long."
            }
        }
        foreach ($child in $node.ChildNodes) {
            if ($child.NodeType -eq [System.Xml.XmlNodeType]::Element) {
                $stack.Push($child)
            }
        }
    }
    return $doc
}

function Get-IconKitSvgInfo {
    param([Parameter(Mandatory = $true)][string]$Text)
    $doc = Test-IconKitSvgSafe -Text $Text
    $root = $doc.DocumentElement
    if ($root.LocalName -ne 'svg') {
        throw 'Unsafe SVG: root element must be <svg>.'
    }
    $vb = $null
    $w = $null
    $h = $null
    foreach ($a in $root.Attributes) {
        switch ($a.LocalName) {
            'viewBox' {
                $parts = ($a.Value -split '[,\s]+') | Where-Object { $_ -ne '' }
                if ($parts.Count -ne 4) { throw 'Invalid SVG: viewBox must have four numbers.' }
                $vb = @([double]$parts[0], [double]$parts[1], [double]$parts[2], [double]$parts[3])
            }
            'width'  { $w = $a.Value }
            'height' { $h = $a.Value }
        }
    }
    if ($null -eq $vb) {
        $wn = 0.0; $hn = 0.0
        if (-not [double]::TryParse(($w -replace '[^0-9.]', ''), [ref]$wn) -or
            -not [double]::TryParse(($h -replace '[^0-9.]', ''), [ref]$hn) -or $wn -le 0 -or $hn -le 0) {
            throw 'Invalid SVG: needs a viewBox or numeric width/height.'
        }
        $vb = @(0.0, 0.0, $wn, $hn)
    }
    if ($vb[2] -le 0 -or $vb[3] -le 0) {
        throw 'Invalid SVG: viewBox width/height must be positive.'
    }
    return [pscustomobject]@{
        viewBoxX = $vb[0]
        viewBoxY = $vb[1]
        viewBoxWidth = $vb[2]
        viewBoxHeight = $vb[3]
        declaredWidth = $w
        declaredHeight = $h
    }
}

function ConvertTo-IconKitColor {
    param([string]$Value, [string]$CurrentColor, [string]$Fallback)
    if ([string]::IsNullOrWhiteSpace($Value)) { $Value = $Fallback }
    if ([string]::IsNullOrWhiteSpace($Value)) { return $null }
    $v = $Value.Trim()
    if ($v -ieq 'none' -or $v -ieq 'transparent') { return $null }
    if ($v -ieq 'currentColor') { $v = $CurrentColor }
    if ($v -match '^#([0-9a-fA-F]{3})$') {
        $v = '#' + $matches[1][0] + $matches[1][0] + $matches[1][1] + $matches[1][1] + $matches[1][2] + $matches[1][2]
    }
    if ($v -match '^#([0-9a-fA-F]{6})$') {
        return [System.Windows.Media.SolidColorBrush]::new(
            [System.Windows.Media.Color]::FromRgb(
                [Convert]::ToByte($matches[1].Substring(0, 2), 16),
                [Convert]::ToByte($matches[1].Substring(2, 2), 16),
                [Convert]::ToByte($matches[1].Substring(4, 2), 16)))
    }
    if ($v -ieq 'black') { return [System.Windows.Media.Brushes]::Black }
    if ($v -ieq 'white') { return [System.Windows.Media.Brushes]::White }
    throw "Unsupported paint value '$Value' (allowed: none, currentColor, #rgb, #rrggbb, black, white)."
}

function Read-IconKitStyle {
    param($Node, $ParentStyle, [string]$CurrentColor)
    $style = @{
        fill = $ParentStyle.fill
        stroke = $ParentStyle.stroke
        strokeWidth = $ParentStyle.strokeWidth
        lineCap = $ParentStyle.lineCap
        lineJoin = $ParentStyle.lineJoin
        fillOpacity = $ParentStyle.fillOpacity
        strokeOpacity = $ParentStyle.strokeOpacity
        opacity = $ParentStyle.opacity
    }
    foreach ($a in $Node.Attributes) {
        switch ($a.LocalName) {
            'fill'          { $style.fill = $a.Value }
            'stroke'        { $style.stroke = $a.Value }
            'stroke-width'  { $style.strokeWidth = [double]$a.Value }
            'stroke-linecap' { $style.lineCap = $a.Value.ToLowerInvariant() }
            'stroke-linejoin' { $style.lineJoin = $a.Value.ToLowerInvariant() }
            'fill-opacity'  { $style.fillOpacity = [double]$a.Value }
            'stroke-opacity' { $style.strokeOpacity = [double]$a.Value }
            'opacity'       { $style.opacity = [double]$a.Value }
        }
    }
    $null = $CurrentColor
    return $style
}

function New-IconKitPen {
    param($Style, [string]$CurrentColor)
    $brush = ConvertTo-IconKitColor -Value $Style.stroke -CurrentColor $CurrentColor -Fallback 'none'
    if ($null -eq $brush) { return $null }
    $pen = [System.Windows.Media.Pen]::new($brush, [double]$Style.strokeWidth)
    switch ($Style.lineCap) {
        'round'  { $pen.StartLineCap = 'Round'; $pen.EndLineCap = 'Round'; $pen.DashCap = 'Round' }
        'square' { $pen.StartLineCap = 'Square'; $pen.EndLineCap = 'Square' }
        default  { $pen.StartLineCap = 'Flat'; $pen.EndLineCap = 'Flat' }
    }
    switch ($Style.lineJoin) {
        'round' { $pen.LineJoin = 'Round' }
        'bevel' { $pen.LineJoin = 'Bevel' }
        default { $pen.LineJoin = 'Miter' }
    }
    $op = [double]$Style.strokeOpacity
    if ($op -lt 1.0) {
        $solid = $brush.Clone()
        $solid.Opacity = $op
        $pen.Brush = $solid
    }
    return $pen
}

function New-IconKitBrush {
    param($Style, [string]$CurrentColor)
    $brush = ConvertTo-IconKitColor -Value $Style.fill -CurrentColor $CurrentColor -Fallback 'none'
    if ($null -eq $brush) { return $null }
    $op = [double]$Style.fillOpacity
    if ($op -lt 1.0) {
        $solid = $brush.Clone()
        $solid.Opacity = $op
        return $solid
    }
    return $brush
}

function Get-IconKitAttribute {
    param($Node, [string]$Name)
    foreach ($a in $Node.Attributes) {
        if ($a.LocalName -eq $Name) { return [string]$a.Value }
    }
    return $null
}

function Invoke-IconKitDrawNode {
    param($Node, $Dc, $ParentStyle, [string]$CurrentColor)

    if ($Node.LocalName -eq 'title' -or $Node.LocalName -eq 'desc') { return }
    $style = Read-IconKitStyle -Node $Node -ParentStyle $ParentStyle -CurrentColor $CurrentColor

    if ($Node.LocalName -eq 'g' -or $Node.LocalName -eq 'svg') {
        foreach ($child in $Node.ChildNodes) {
            if ($child.NodeType -eq [System.Xml.XmlNodeType]::Element) {
                Invoke-IconKitDrawNode -Node $child -Dc $Dc -ParentStyle $style -CurrentColor $CurrentColor
            }
        }
        return
    }

    $geo = $null
    switch ($Node.LocalName) {
        'path' {
            $d = Get-IconKitAttribute $Node 'd'
            if ([string]::IsNullOrWhiteSpace($d)) { return }
            $geo = [System.Windows.Media.Geometry]::Parse($d)
        }
        'circle' {
            $cx = [double](Get-IconKitAttribute $Node 'cx'); $cy = [double](Get-IconKitAttribute $Node 'cy')
            $r = [double](Get-IconKitAttribute $Node 'r')
            if ($r -gt 0) { $geo = [System.Windows.Media.EllipseGeometry]::new([System.Windows.Point]::new($cx, $cy), $r, $r) }
        }
        'ellipse' {
            $cx = [double](Get-IconKitAttribute $Node 'cx'); $cy = [double](Get-IconKitAttribute $Node 'cy')
            $rx = [double](Get-IconKitAttribute $Node 'rx'); $ry = [double](Get-IconKitAttribute $Node 'ry')
            if ($rx -gt 0 -and $ry -gt 0) { $geo = [System.Windows.Media.EllipseGeometry]::new([System.Windows.Point]::new($cx, $cy), $rx, $ry) }
        }
        'rect' {
            $x = [double](Get-IconKitAttribute $Node 'x'); $y = [double](Get-IconKitAttribute $Node 'y')
            $w = [double](Get-IconKitAttribute $Node 'width'); $h = [double](Get-IconKitAttribute $Node 'height')
            if ($w -gt 0 -and $h -gt 0) {
                $rx = 0.0; $ry = 0.0
                $srx = Get-IconKitAttribute $Node 'rx'; $sry = Get-IconKitAttribute $Node 'ry'
                if ($srx) { $rx = [double]$srx }; if ($sry) { $ry = [double]$sry }
                $geo = [System.Windows.Media.RectangleGeometry]::new(
                    [System.Windows.Rect]::new($x, $y, $w, $h), $rx, $ry)
            }
        }
        'line' {
            $x1 = [double](Get-IconKitAttribute $Node 'x1'); $y1 = [double](Get-IconKitAttribute $Node 'y1')
            $x2 = [double](Get-IconKitAttribute $Node 'x2'); $y2 = [double](Get-IconKitAttribute $Node 'y2')
            $geo = [System.Windows.Media.LineGeometry]::new(
                [System.Windows.Point]::new($x1, $y1), [System.Windows.Point]::new($x2, $y2))
        }
        'polyline' { $geo = New-IconKitPolyGeometry -Node $Node -Closed $false }
        'polygon'  { $geo = New-IconKitPolyGeometry -Node $Node -Closed $true }
    }
    if ($null -eq $geo) { return }

    $brush = New-IconKitBrush -Style $style -CurrentColor $CurrentColor
    $pen = New-IconKitPen -Style $style -CurrentColor $CurrentColor
    $opacity = [double]$style.opacity
    if ($opacity -lt 1.0) { $Dc.PushOpacity($opacity) }
    $Dc.DrawGeometry($brush, $pen, $geo)
    if ($opacity -lt 1.0) { $Dc.Pop() }
}

function New-IconKitPolyGeometry {
    param($Node, [bool]$Closed)
    $pointsText = Get-IconKitAttribute $Node 'points'
    if ([string]::IsNullOrWhiteSpace($pointsText)) { return $null }
    $nums = @($pointsText -split '[,\s]+' | Where-Object { $_ -ne '' } | ForEach-Object { [double]$_ })
    if ($nums.Count -lt 4) { return $null }
    $figure = New-Object System.Windows.Media.PathFigure
    $figure.StartPoint = [System.Windows.Point]::new($nums[0], $nums[1])
    for ($i = 2; $i + 1 -lt $nums.Count; $i += 2) {
        $figure.Segments.Add(
            [System.Windows.Media.LineSegment]::new([System.Windows.Point]::new($nums[$i], $nums[$i + 1]), $true))
    }
    $figure.IsClosed = $Closed
    $pg = New-Object System.Windows.Media.PathGeometry
    $pg.Figures.Add($figure)
    return $pg
}

function ConvertTo-IconKitPng {
    param(
        [Parameter(Mandatory = $true)][string]$Text,
        [Parameter(Mandatory = $true)][int]$Size,
        [string]$Color = '#000000'
    )
    if ($Size -lt 1 -or $Size -gt 256) { throw "Icon size must be between 1 and 256 (got $Size)." }
    $info = Get-IconKitSvgInfo -Text $Text
    $doc = Test-IconKitSvgSafe -Text $Text

    $scale = [Math]::Min($Size / $info.viewBoxWidth, $Size / $info.viewBoxHeight)
    $ox = ($Size - $info.viewBoxWidth * $scale) / 2.0 - $info.viewBoxX * $scale
    $oy = ($Size - $info.viewBoxHeight * $scale) / 2.0 - $info.viewBoxY * $scale

    $visual = [System.Windows.Media.DrawingVisual]::new()
    $dc = $visual.RenderOpen()
    $dc.PushTransform([System.Windows.Media.MatrixTransform]::new(
        [System.Windows.Media.Matrix]::new($scale, 0, 0, $scale, $ox, $oy)))
    $rootStyle = @{
        fill = 'black'; stroke = 'none'; strokeWidth = 1.0
        lineCap = 'butt'; lineJoin = 'miter'
        fillOpacity = 1.0; strokeOpacity = 1.0; opacity = 1.0
    }
    Invoke-IconKitDrawNode -Node $doc.DocumentElement -Dc $dc -ParentStyle $rootStyle -CurrentColor $Color
    $dc.Pop()
    $dc.Close()

    $rtb = [System.Windows.Media.Imaging.RenderTargetBitmap]::new(
        $Size, $Size, 96, 96, [System.Windows.Media.PixelFormats]::Pbgra32)
    $rtb.Render($visual)
    $encoder = [System.Windows.Media.Imaging.PngBitmapEncoder]::new()
    $encoder.Frames.Add([System.Windows.Media.Imaging.BitmapFrame]::Create($rtb))
    $ms = New-Object System.IO.MemoryStream
    $encoder.Save($ms)
    return $ms.ToArray()
}

function ConvertTo-IconKitIco {
    param(
        [Parameter(Mandatory = $true)][string]$Text,
        [Parameter(Mandatory = $true)][int[]]$Sizes,
        [string]$Color = '#000000'
    )
    $sizes = @($Sizes | Sort-Object -Unique)
    $blobs = New-Object 'System.Collections.Generic.List[byte[]]'
    foreach ($s in $sizes) {
        if ($s -lt 1 -or $s -gt 256) { throw "Icon size must be between 1 and 256 (got $s)." }
        if ($s -ge 256) {
            $blobs.Add((ConvertTo-IconKitPng -Text $Text -Size $s -Color $Color))
        }
        else {
            $visual = Get-IconKitVisual -Text $Text -Size $s -Color $Color
            $rtb = [System.Windows.Media.Imaging.RenderTargetBitmap]::new(
                $s, $s, 96, 96, [System.Windows.Media.PixelFormats]::Pbgra32)
            $rtb.Render($visual)
            $stride = $s * 4
            $pixels = New-Object byte[] ($stride * $s)
            $rtb.CopyPixels([System.Windows.Int32Rect]::new(0, 0, $s, $s), $pixels, $stride, 0)
            $blobs.Add([IconKitNative.Ico]::ToDib32($s, $s, $pixels))
        }
    }
    return [IconKitNative.Ico]::Assemble([int[]]$sizes, $blobs.ToArray())
}

function Get-IconKitVisual {
    param([string]$Text, [int]$Size, [string]$Color)
    $info = Get-IconKitSvgInfo -Text $Text
    $doc = Test-IconKitSvgSafe -Text $Text
    $scale = [Math]::Min($Size / $info.viewBoxWidth, $Size / $info.viewBoxHeight)
    $ox = ($Size - $info.viewBoxWidth * $scale) / 2.0 - $info.viewBoxX * $scale
    $oy = ($Size - $info.viewBoxHeight * $scale) / 2.0 - $info.viewBoxY * $scale
    $visual = [System.Windows.Media.DrawingVisual]::new()
    $dc = $visual.RenderOpen()
    $dc.PushTransform([System.Windows.Media.MatrixTransform]::new(
        [System.Windows.Media.Matrix]::new($scale, 0, 0, $scale, $ox, $oy)))
    $rootStyle = @{
        fill = 'black'; stroke = 'none'; strokeWidth = 1.0
        lineCap = 'butt'; lineJoin = 'miter'
        fillOpacity = 1.0; strokeOpacity = 1.0; opacity = 1.0
    }
    Invoke-IconKitDrawNode -Node $doc.DocumentElement -Dc $dc -ParentStyle $rootStyle -CurrentColor $Color
    $dc.Pop()
    $dc.Close()
    return $visual
}

function ConvertFrom-IconKitPngFile {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)][int[]]$Sizes
    )
    $stream = [IO.File]::Open($Path,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::Read)
    try {
        if ($stream.Length -gt 20MB) { throw 'PNG exceeds the 20 MiB import limit.' }
        $reader = [IO.BinaryReader]::new($stream,[Text.Encoding]::UTF8,$true)
        try { $head = $reader.ReadBytes(24) } finally { $reader.Dispose() }
        if ($head.Length -ne 24 -or [BitConverter]::ToString($head,0,16) -ne '89-50-4E-47-0D-0A-1A-0A-00-00-00-0D-49-48-44-52') {
            throw 'PNG contains an invalid header.'
        }
        $width = 0L; $height = 0L
        for ($i=0;$i -lt 4;$i++) {
            $width = $width * 256 + $head[16+$i]
            $height = $height * 256 + $head[20+$i]
        }
        if ($width -lt 1 -or $height -lt 1 -or $width -gt 8192 -or $height -gt 8192 -or ($width * $height) -gt 32000000) {
            throw 'PNG exceeds 8192 pixels per side or 32 million total pixels.'
        }
        $stream.Position = 0
        $img = [System.Windows.Media.Imaging.BitmapImage]::new()
        $img.BeginInit()
        $img.CacheOption = 'OnLoad'
        $img.StreamSource = $stream
        if ($width -ge $height) { $img.DecodePixelWidth = [int][Math]::Min($width,256) }
        else { $img.DecodePixelHeight = [int][Math]::Min($height,256) }
        $img.EndInit()
        $img.Freeze()
    }
    finally { $stream.Dispose() }

    $sizes = @($Sizes | Sort-Object -Unique)
    $blobs = New-Object 'System.Collections.Generic.List[byte[]]'
    foreach ($s in $sizes) {
        if ($s -lt 1 -or $s -gt 256) { throw "Icon size must be between 1 and 256 (got $s)." }
        $scale = [Math]::Min($s / $img.PixelWidth, $s / $img.PixelHeight)
        $w = [Math]::Max(1,[int][Math]::Round($img.PixelWidth * $scale))
        $h = [Math]::Max(1,[int][Math]::Round($img.PixelHeight * $scale))
        $visual = [System.Windows.Media.DrawingVisual]::new()
        $dc = $visual.RenderOpen()
        $dc.DrawImage($img, [System.Windows.Rect]::new((($s - $w) / 2.0), (($s - $h) / 2.0), $w, $h))
        $dc.Close()
        $rtb = [System.Windows.Media.Imaging.RenderTargetBitmap]::new(
            $s, $s, 96, 96, [System.Windows.Media.PixelFormats]::Pbgra32)
        $rtb.Render($visual)
        if ($s -ge 256) {
            $encoder = [System.Windows.Media.Imaging.PngBitmapEncoder]::new()
            $encoder.Frames.Add([System.Windows.Media.Imaging.BitmapFrame]::Create($rtb))
            $ms = New-Object System.IO.MemoryStream
            $encoder.Save($ms)
            $blobs.Add($ms.ToArray())
        }
        else {
            $stride = $s * 4
            $pixels = New-Object byte[] ($stride * $s)
            $rtb.CopyPixels([System.Windows.Int32Rect]::new(0, 0, $s, $s), $pixels, $stride, 0)
            $blobs.Add([IconKitNative.Ico]::ToDib32($s, $s, $pixels))
        }
    }
    return [IconKitNative.Ico]::Assemble([int[]]$sizes, $blobs.ToArray())
}

function Get-IconKitIcoInfo {
    param([Parameter(Mandatory = $true)][string]$Path)
    $bytes = [System.IO.File]::ReadAllBytes((Get-Item -LiteralPath $Path -Force).FullName)
    if ($bytes.Length -lt 6) { throw 'Not an ICO file: too short.' }
    $reserved = [BitConverter]::ToUInt16($bytes, 0)
    $type = [BitConverter]::ToUInt16($bytes, 2)
    $count = [BitConverter]::ToUInt16($bytes, 4)
    if ($reserved -ne 0 -or $type -ne 1 -or $count -lt 1 -or $bytes.Length -lt (6 + 16 * $count)) {
        throw 'Not a valid ICO file (bad header).'
    }
    $frames = @()
    for ($i = 0; $i -lt $count; $i++) {
        $p = 6 + 16 * $i
        $w = [int]$bytes[$p]; if ($w -eq 0) { $w = 256 }
        $h = [int]$bytes[$p + 1]; if ($h -eq 0) { $h = 256 }
        $length = [BitConverter]::ToUInt32($bytes, $p + 8)
        $offset = [BitConverter]::ToUInt32($bytes, $p + 12)
        if ($offset + $length -gt $bytes.Length) { throw 'Invalid ICO file: frame data out of range.' }
        $isPng = ($length -ge 8 -and $bytes[$offset] -eq 0x89 -and $bytes[$offset + 1] -eq 0x50)
        $frames += [pscustomobject]@{
            width = $w; height = $h; bytes = [int]$length
            format = $(if ($isPng) { 'png' } else { 'dib' })
        }
    }
    return [pscustomobject]@{
        path = (Get-Item -LiteralPath $Path -Force).FullName
        type = 'ico'
        frameCount = $count
        frames = $frames
    }
}
