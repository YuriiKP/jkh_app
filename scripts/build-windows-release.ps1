param(
  [switch]$Clean,
  [switch]$SkipInstaller,
  [string]$Iscc = $env:JKH_ISCC
)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
Push-Location $root
try {
  if ($Clean) { & flutter clean }

  # Ядро Xray (xray.exe + wintun.dll + geodata)
  if (!(Test-Path 'vendor/windows/xray.exe')) {
    Write-Host 'Скачиваю Xray-core для Windows...'
    & powershell -ExecutionPolicy Bypass -File scripts/lib/fetch-core.ps1 windows
    if ($LASTEXITCODE) { throw 'fetch-core.ps1 failed' }
  }

  & flutter pub get
  if ($LASTEXITCODE) { throw 'flutter pub get failed' }
  & flutter build windows --release
  if ($LASTEXITCODE) { throw 'flutter build windows --release failed' }

  # Версия из pubspec.yaml
  $pubspec = Get-Content pubspec.yaml -Raw
  $match = [regex]::Match($pubspec, '(?m)^version:\s*([0-9]+\.[0-9]+\.[0-9]+)')
  $version = if ($match.Success) { $match.Groups[1].Value } else { '1.0.0' }

  if ($SkipInstaller) {
    Write-Host "Релиз готов: build\windows\x64\runner\Release (v$version)"
    return
  }

  # ISCC.exe: реестр (любая версия Inno Setup 6, 7, …), затем стандартные пути.
  $candidates = @($Iscc)
  $candidates += @(
    'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall',
    'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall',
    'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall'
  ) | ForEach-Object {
    Get-ChildItem $_ -ErrorAction SilentlyContinue |
      Where-Object PSChildName -like 'Inno Setup*' |
      ForEach-Object { (Get-ItemProperty $_.PSPath -ErrorAction SilentlyContinue).InstallLocation } |
      Where-Object { $_ } |
      ForEach-Object { Join-Path $_ 'ISCC.exe' }
  }
  foreach ($dir in @("${env:ProgramFiles(x86)}", $env:ProgramFiles, "$env:LOCALAPPDATA\Programs")) {
    foreach ($v in 7, 6) { $candidates += Join-Path $dir "Inno Setup $v\ISCC.exe" }
  }
  $iscc = $candidates | Where-Object { $_ -and (Test-Path $_) } | Select-Object -First 1

  if (!$iscc) {
    Write-Warning 'ISCC.exe не найден. Установите Inno Setup 7 — https://jrsoftware.org/isdl.php'
    Write-Warning 'или укажите путь: -Iscc "D:\prog\Inno Setup 7\ISCC.exe" (или JKH_ISCC).'
    Write-Host "Пока доступен релиз: build\windows\x64\runner\Release (v$version)"
    return
  }

  Write-Host "Собираю установщик (v$version) через $iscc..."
  Push-Location installer
  try {
    & $iscc "/DAppVersion=$version" 'jkh.iss'
    if ($LASTEXITCODE) { throw 'ISCC failed' }
  } finally { Pop-Location }

  # Имя файла для фида обновлений — см. scripts/lib/release-feed.py.
  $setup = "installer\Output\Jkh-$version-Setup.exe"
  New-Item -ItemType Directory -Force dist | Out-Null
  Copy-Item $setup "dist\Jkh-$version-Windows-x64.exe" -Force

  Write-Host "Установщик: $setup"
  Write-Host "Для фида:    dist\Jkh-$version-Windows-x64.exe"
} finally {
  Pop-Location
}
