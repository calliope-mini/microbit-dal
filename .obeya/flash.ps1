# Flashes a hex onto the Calliope mini 2 attached over USB and records its serial output.
#
#   pwsh -File .obeya/flash.ps1                                   # build/obeya/*-combined.hex, 15 s of serial
#   pwsh -File .obeya/flash.ps1 -Hex <file> -Seconds 30 -Log build/obeya/serial.log
#
# The mini 2 (nRF51, DAL) has a SEGGER J-Link OB interface: its USB drive is labelled MINI
# and its DETAILS.TXT names J-Link; its serial port is the USB device with VID 1366.
# A Calliope mini 3 (DAPLink, VID 0D28) is also labelled MINI: it is left alone.
param(
  [string]$Hex = "",
  [int]$Seconds = 15,
  [int]$Baud = 115200,
  [string]$Log = "build/obeya/serial.log"
)
$ErrorActionPreference = "Stop"

if (-not $Hex) {
  $Hex = (Get-ChildItem "build/obeya/*-combined.hex" | Select-Object -First 1).FullName
  if (-not $Hex) { throw "No build/obeya/*-combined.hex: run .obeya/build-hex.sh first." }
}

$drive = Get-Volume | Where-Object { $_.FileSystemLabel -eq "MINI" -and $_.DriveLetter } |
  Where-Object { (Get-Content "$($_.DriveLetter):\DETAILS.TXT" -Raw -ErrorAction SilentlyContinue) -match "J-Link" } |
  Select-Object -First 1
if (-not $drive) { throw "No Calliope mini 2 drive (MINI with a J-Link DETAILS.TXT) attached." }

$port = Get-CimInstance Win32_SerialPort | Where-Object { $_.PNPDeviceID -match "VID_1366" } | Select-Object -First 1
if (-not $port) { throw "No serial port of a Calliope mini 2 (USB VID 1366) found." }

Write-Host "Flashing $Hex onto the Calliope mini 2 at $($drive.DriveLetter): ..."
Copy-Item $Hex "$($drive.DriveLetter):\"
# The J-Link programs the board and restarts it; its serial port drops out meanwhile.
Start-Sleep -Seconds 6
Write-Host "Flashed: the mini 2 restarted with $(Split-Path $Hex -Leaf)."

$sp = New-Object System.IO.Ports.SerialPort $port.DeviceID, $Baud, "None", 8, "One"
$sp.ReadTimeout = 500
$sp.DtrEnable = $true
$opened = $false
for ($i = 0; $i -lt 20 -and -not $opened; $i++) {
  try { $sp.Open(); $opened = $true } catch { Start-Sleep -Milliseconds 500 }
}
if (-not $opened) {
  # The flash itself went through; only the serial output is missing.
  Write-Host "Serial output not read: $($port.DeviceID) is held open by another program (a serial monitor, a browser tab with Web Serial or WebUSB)."
  exit 3
}
New-Item -ItemType Directory -Force (Split-Path $Log) | Out-Null
$out = New-Object System.Text.StringBuilder
$end = (Get-Date).AddSeconds($Seconds)
Write-Host "Serial output of $($port.DeviceID) at $Baud baud for $Seconds s:"
while ((Get-Date) -lt $end) {
  try {
    $chunk = $sp.ReadExisting()
    if ($chunk) { [void]$out.Append($chunk); Write-Host -NoNewline $chunk }
  } catch {}
  Start-Sleep -Milliseconds 200
}
$sp.Close()
Set-Content -Path $Log -Value $out.ToString() -NoNewline
Write-Host ""
Write-Host "Serial output saved to $Log"
