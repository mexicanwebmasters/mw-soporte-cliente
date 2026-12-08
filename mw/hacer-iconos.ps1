# Genera los íconos de la app a partir del logo transparente de la marca.
#   powershell -File mw\hacer-iconos.ps1 -Fuente C:\ruta\logo-transparente.png
# El logo fuente no se guarda en el repo (puede traer metadatos del autor); los íconos que
# salen de aquí se dibujan de cero y no llevan metadatos.
# Salida: icon.png (128), icono-app.png (512), app_icon.ico y tray-icon.ico (16 a 256).
param(
  [Parameter(Mandatory = $true)][string]$Fuente,
  [string]$Carpeta = (Join-Path $PSScriptRoot 'assets')
)
Add-Type -AssemblyName System.Drawing

$fuente = [System.Drawing.Bitmap]::FromFile($Fuente)

# Recorte al contenido visible, centrado en un cuadrado con un margen pequeño.
$minX = $fuente.Width; $minY = $fuente.Height; $maxX = 0; $maxY = 0
for ($y = 0; $y -lt $fuente.Height; $y++) {
  for ($x = 0; $x -lt $fuente.Width; $x++) {
    if ($fuente.GetPixel($x, $y).A -gt 8) {
      if ($x -lt $minX) { $minX = $x }; if ($x -gt $maxX) { $maxX = $x }
      if ($y -lt $minY) { $minY = $y }; if ($y -gt $maxY) { $maxY = $y }
    }
  }
}
$ancho = $maxX - $minX + 1; $alto = $maxY - $minY + 1
$lado = [int]([Math]::Max($ancho, $alto) * 1.04)
$cuadro = New-Object System.Drawing.Bitmap $lado, $lado
$g = [System.Drawing.Graphics]::FromImage($cuadro)
$g.Clear([System.Drawing.Color]::Transparent)
$g.DrawImage($fuente, (New-Object System.Drawing.Rectangle ([int](($lado - $ancho) / 2)), ([int](($lado - $alto) / 2)), $ancho, $alto),
  (New-Object System.Drawing.Rectangle $minX, $minY, $ancho, $alto), [System.Drawing.GraphicsUnit]::Pixel)
$g.Dispose(); $fuente.Dispose()

function Escalar([int]$n) {
  $b = New-Object System.Drawing.Bitmap $n, $n
  $g = [System.Drawing.Graphics]::FromImage($b)
  $g.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
  $g.PixelOffsetMode = [System.Drawing.Drawing2D.PixelOffsetMode]::HighQuality
  $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::HighQuality
  $g.Clear([System.Drawing.Color]::Transparent)
  $g.DrawImage($cuadro, 0, 0, $n, $n)
  $g.Dispose()
  return $b
}

function BytesPng([int]$n) {
  $b = Escalar $n; $ms = New-Object System.IO.MemoryStream
  $b.Save($ms, [System.Drawing.Imaging.ImageFormat]::Png); $b.Dispose()
  return ,$ms.ToArray()
}

# Entrada clásica del .ico: BMP de 32 bits con alfa, de abajo hacia arriba, más máscara AND vacía.
function BytesDib([int]$n) {
  $b = Escalar $n; $ms = New-Object System.IO.MemoryStream; $w = New-Object System.IO.BinaryWriter $ms
  $filaMascara = [int][Math]::Ceiling($n / 32) * 4
  $w.Write([uint32]40); $w.Write([int32]$n); $w.Write([int32]($n * 2)); $w.Write([uint16]1); $w.Write([uint16]32)
  $w.Write([uint32]0); $w.Write([uint32]($n * $n * 4 + $filaMascara * $n)); $w.Write([int32]0); $w.Write([int32]0)
  $w.Write([uint32]0); $w.Write([uint32]0)
  for ($y = $n - 1; $y -ge 0; $y--) {
    for ($x = 0; $x -lt $n; $x++) {
      $c = $b.GetPixel($x, $y); $w.Write([byte]$c.B); $w.Write([byte]$c.G); $w.Write([byte]$c.R); $w.Write([byte]$c.A)
    }
  }
  $w.Write((New-Object byte[] ($filaMascara * $n)))
  $b.Dispose(); $w.Flush()
  return ,$ms.ToArray()
}

function GuardarIco([string]$ruta, [int[]]$tamanos) {
  $imagenes = foreach ($n in $tamanos) { if ($n -ge 256) { ,(BytesPng $n) } else { ,(BytesDib $n) } }
  $fs = [System.IO.File]::Create($ruta); $w = New-Object System.IO.BinaryWriter $fs
  $w.Write([uint16]0); $w.Write([uint16]1); $w.Write([uint16]$tamanos.Count)
  $offset = 6 + 16 * $tamanos.Count
  for ($i = 0; $i -lt $tamanos.Count; $i++) {
    $n = $tamanos[$i]; $d = if ($n -ge 256) { 0 } else { $n }
    $w.Write([byte]$d); $w.Write([byte]$d); $w.Write([byte]0); $w.Write([byte]0)
    $w.Write([uint16]1); $w.Write([uint16]32)
    $w.Write([uint32]$imagenes[$i].Length); $w.Write([uint32]$offset)
    $offset += $imagenes[$i].Length
  }
  foreach ($img in $imagenes) { $w.Write($img) }
  $w.Close()
}

(Escalar 128).Save((Join-Path $Carpeta 'icon.png'), [System.Drawing.Imaging.ImageFormat]::Png)
(Escalar 512).Save((Join-Path $Carpeta 'icono-app.png'), [System.Drawing.Imaging.ImageFormat]::Png)
GuardarIco (Join-Path $Carpeta 'app_icon.ico') @(16, 20, 24, 32, 40, 48, 64, 128, 256)
GuardarIco (Join-Path $Carpeta 'tray-icon.ico') @(16, 20, 24, 32, 48, 64)
$cuadro.Dispose()
"Íconos generados en $Carpeta"
