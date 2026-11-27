param(
  [switch]$Clean
)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
Push-Location $root
try {
  # Без key.properties release-APK нечем подписывать, а неподписанный не ставится.
  if (!(Test-Path 'android/key.properties')) {
    throw 'Нет android/key.properties. Настройте подпись APK — README, «Настройка подписи APK».'
  }

  if ($Clean) { & flutter clean }

  # libXray.aar + geodata для Android
  if (!(Test-Path 'vendor/android/libXray.aar')) {
    Write-Host 'Скачиваю Xray-core для Android...'
    & powershell -ExecutionPolicy Bypass -File scripts/lib/fetch-core.ps1 android
    if ($LASTEXITCODE) { throw 'fetch-core.ps1 failed' }
  }

  & flutter pub get
  if ($LASTEXITCODE) { throw 'flutter pub get failed' }
  & flutter build apk --release
  if ($LASTEXITCODE) { throw 'flutter build apk --release failed' }

  # Версия и versionCode из pubspec.yaml (`version: 1.0.0+1`).
  $pubspec = Get-Content pubspec.yaml -Raw
  $match = [regex]::Match($pubspec, '(?m)^version:\s*([0-9]+\.[0-9]+\.[0-9]+)(?:\+([0-9]+))?')
  $version = if ($match.Success) { $match.Groups[1].Value } else { '1.0.0' }
  $code = if ($match.Success -and $match.Groups[2].Success) { $match.Groups[2].Value } else { '1' }

  # Имя файла для фида обновлений — см. scripts/lib/release-feed.py.
  New-Item -ItemType Directory -Force dist | Out-Null
  $apk = "dist\Jkh-$version-Android.apk"
  Copy-Item 'build\app\outputs\flutter-apk\app-release.apk' $apk -Force

  Write-Host "APK: $apk (versionCode $code)"
} finally {
  Pop-Location
}
