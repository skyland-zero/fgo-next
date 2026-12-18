# convert_cards.ps1 — 把 games/fgo/assets/cards-src/*.png 转成 games/fgo/assets/cards/*.jpg（宽 >360 等比缩小，JPEG 质量 85），成功后删源 PNG。
# 源图：Atlas Academy JP CharaGraph（见 dev/download_cards.mjs）。可重复执行：已有 jpg 跳过。
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing
$srcDir = 'games/fgo/assets/cards-src'
$dstDir = 'games/fgo/assets/cards'
New-Item -ItemType Directory -Force $dstDir | Out-Null
$enc = [System.Drawing.Imaging.ImageCodecInfo]::GetImageEncoders() | Where-Object { $_.MimeType -eq 'image/jpeg' } | Select-Object -First 1
$params = New-Object System.Drawing.Imaging.EncoderParameters(1)
$params.Param[0] = New-Object System.Drawing.Imaging.EncoderParameter([System.Drawing.Imaging.Encoder]::Quality, [int64]85)
$files = Get-ChildItem $srcDir -Filter *.png -File -ErrorAction SilentlyContinue
$ok = 0; $skip = 0; $fail = @()
foreach ($f in $files) {
  $dst = Join-Path $dstDir ($f.BaseName + '.jpg')
  if (Test-Path $dst) { $skip++; continue }
  try {
    $img = [System.Drawing.Image]::FromFile($f.FullName)
    try {
      $w = $img.Width; $h = $img.Height; $nw = $w; $nh = $h
      if ($w -gt 360) { $nw = 360; $nh = [int]($h * 360 / $w) }
      $bmp = New-Object System.Drawing.Bitmap($nw, $nh)
      try {
        $g = [System.Drawing.Graphics]::FromImage($bmp)
        try {
          $g.Clear([System.Drawing.Color]::White)
          $g.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
          $g.DrawImage($img, 0, 0, $nw, $nh)
        } finally { $g.Dispose() }
        $bmp.Save($dst, $enc, $params)
      } finally { $bmp.Dispose() }
    } finally { $img.Dispose() }
    Remove-Item $f.FullName -Force
    $ok++
  } catch { $fail += $f.Name }
}
Write-Host "converted=$ok skip=$skip fail=$($fail.Count) $($fail -join ',')"