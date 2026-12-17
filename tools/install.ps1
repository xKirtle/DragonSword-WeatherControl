# Copies the WeatherControl mod into the game's UE4SS Mods folder. The native part (dlls/main.dll, controller
# support) is copied when it has been built (WeatherControl/native/build); the game must be closed for that.
# -Probe also installs WeatherControlProbe (development only); -RemoveProbe takes it out again.
param(
  [string]$GameDir = 'C:\Program Files (x86)\Steam\steamapps\common\DragonSword  Awakening',
  [switch]$Probe,
  [switch]$RemoveProbe
)
$ErrorActionPreference = 'Stop'
$mods = Join-Path $GameDir 'DS\Binaries\Win64\ue4ss\Mods'
if (-not (Test-Path $mods)) { throw "UE4SS Mods folder not found: $mods (is UE4SS installed?)" }

function Install-LuaMod([string]$Name) {
  $src = Join-Path $PSScriptRoot "..\$Name\Scripts\main.lua"
  $dst = Join-Path $mods $Name
  New-Item -ItemType Directory -Force (Join-Path $dst 'Scripts') | Out-Null
  Copy-Item $src (Join-Path $dst 'Scripts\main.lua') -Force
  $icons = Join-Path $PSScriptRoot "..\$Name\icons"
  if (Test-Path $icons) {
    New-Item -ItemType Directory -Force (Join-Path $dst 'icons') | Out-Null
    Copy-Item (Join-Path $icons 'T_*.png') (Join-Path $dst 'icons') -Force
  }
  if (-not (Test-Path (Join-Path $dst 'enabled.txt'))) { New-Item -ItemType File (Join-Path $dst 'enabled.txt') | Out-Null }
  Write-Host "Installed $Name to $dst"
}

if ($RemoveProbe) {
  $p = Join-Path $mods 'WeatherControlProbe'
  if (Test-Path $p) { Remove-Item -Recurse -Force $p; Write-Host "Removed $p" }
}
Install-LuaMod 'WeatherControl'

$dll = Get-ChildItem (Join-Path $PSScriptRoot '..\WeatherControl\native\build') -Recurse -Filter 'main.dll' -ErrorAction SilentlyContinue |
       Where-Object { $_.FullName -match 'Game__Shipping__Win64' } | Sort-Object LastWriteTime -Descending | Select-Object -First 1
if ($dll) {
  $target = Join-Path $mods 'WeatherControl\dlls\main.dll'
  if ((Test-Path $target) -and ((Get-FileHash $target).Hash -eq (Get-FileHash $dll.FullName).Hash)) {
    Write-Host 'Native part already up to date'
  } elseif (Get-Process DSClient-Win64-Shipping -ErrorAction SilentlyContinue) {
    Write-Warning 'The game is running: close it, then run this again to install the native part'
  } else {
    New-Item -ItemType Directory -Force (Split-Path $target) | Out-Null
    Copy-Item $dll.FullName $target -Force
    Write-Host "Installed the native part to $target"
  }
}
if ($Probe) { Install-LuaMod 'WeatherControlProbe' }
