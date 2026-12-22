# Build-Exe.ps1 - one-click build of MacShell.exe (free tool: the "ps2exe" module from the PowerShell Gallery).
# Run:  powershell -ExecutionPolicy Bypass -File Build-Exe.ps1      (needs internet once, no admin)
$ErrorActionPreference = 'Stop'
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$src  = Join-Path $here 'MacShell.ps1'
$out  = Join-Path $here 'MacShell.exe'
$ico  = Join-Path $here 'MacShell.ico'

Add-Type -AssemblyName System.Drawing
# draw the icon (64x64 PNG inside an .ico)
$bmp = New-Object System.Drawing.Bitmap 64, 64
$g = [System.Drawing.Graphics]::FromImage($bmp); $g.SmoothingMode = 'AntiAlias'
$gp = New-Object System.Drawing.Drawing2D.GraphicsPath
$gp.AddArc(0, 0, 24, 24, 180, 90); $gp.AddArc(39, 0, 24, 24, 270, 90); $gp.AddArc(39, 39, 24, 24, 0, 90); $gp.AddArc(0, 39, 24, 24, 90, 90); $gp.CloseFigure()
$br = New-Object System.Drawing.Drawing2D.LinearGradientBrush ((New-Object System.Drawing.Point 0, 0), (New-Object System.Drawing.Point 0, 64), ([System.Drawing.Color]::FromArgb(255, 58, 64, 78)), ([System.Drawing.Color]::FromArgb(255, 18, 20, 26)))
$g.FillPath($br, $gp)
$wb = New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::FromArgb(235, 255, 255, 255))
foreach ($r in @(@(16, 16), @(34, 16), @(16, 34), @(34, 34))) { $g.FillRectangle($wb, $r[0], $r[1], 14, 14) }
$g.Dispose()
$ms = New-Object System.IO.MemoryStream
$bmp.Save($ms, [System.Drawing.Imaging.ImageFormat]::Png)
$png = $ms.ToArray()
$fs = [System.IO.File]::Create($ico)
$bw = New-Object System.IO.BinaryWriter $fs
$bw.Write([uint16]0); $bw.Write([uint16]1); $bw.Write([uint16]1)
$bw.Write([byte]64); $bw.Write([byte]64); $bw.Write([byte]0); $bw.Write([byte]0)
$bw.Write([uint16]1); $bw.Write([uint16]32); $bw.Write([uint32]$png.Length); $bw.Write([uint32]22)
$bw.Write($png); $bw.Close(); $fs.Close()

if (-not (Get-Module -ListAvailable -Name ps2exe)) {
    Write-Host 'Installing ps2exe (current user only)...'
    Install-PackageProvider -Name NuGet -MinimumVersion 2.8.5.201 -Scope CurrentUser -Force | Out-Null
    Install-Module -Name ps2exe -Scope CurrentUser -Force
}
Import-Module ps2exe
Invoke-ps2exe -inputFile $src -outputFile $out -noConsole -STA -iconFile $ico -title 'MacShell' -product 'MacShell' -version '1.0.0.0'
Write-Host "Built: $out"
Write-Host 'Double-click MacShell.exe to start. Keep MacShell.ps1 as the editable source.'
