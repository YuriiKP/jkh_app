# Jkh — Xray VPN client for Android and Windows

Desktop and mobile VPN client on Xray-core, written in Flutter: subscription
import, automatic selection of the fastest server, kill switch, and a parchment
"old letter" interface.

[Русская версия](README.md)

## Features

- Subscriptions in **Xray JSON**: one line per profile exactly as the provider sent
  it; profiles with routing (`rules`, `dns`, `balancers`) get their own balancer
  entries (auto-select, torrent).
- `sniffing` is carried over to the TUN interface so domain-based rules work.
- **Import** from a subscription URL, a `.json`/`.txt` file, the clipboard, manual
  input, or the `jkh://import?url=…` deep link.
- **Server list** grouped by provider: header from `Profile-Title`, provider notice
  or error, per-subscription ping and refresh, one search field, collapsible
  blocks.
- **Auto-select** — the fastest server across all subscriptions.
- **Export** a single server back to a URI (`vless://`, `trojan://`,
  `hysteria2://`, `vmess://`, `ss://`) to move it to another app.
- Per-server **JSON config viewer**.
- **Kill switch**, theme, refresh interval, provider management, update checks.
- Signed update feed and a static download page.

## Platforms

| Platform | Implementation |
| --- | --- |
| Android | `JkhVpnService` (VpnService) + `libXray`, arm64-v8a only |
| Windows | Flutter runner with a bundled `xray.exe` + `wintun.dll`, Inno Setup installer |

The subscription User-Agent is `Happ/3.0;Jkh/<version>;<platform>` — Pasarguard
answers with Xray JSON only when the string starts with `Happ`.

## Tech stack

- Flutter / Dart
- Xray-core (`libXray.aar` on Android, `xray.exe` on Windows)
- Inno Setup for the Windows installer
- Python helper scripts for assets and the release feed

## Building

```powershell
flutter pub get
powershell -ExecutionPolicy Bypass -File scripts/lib/fetch-core.ps1 all
powershell -ExecutionPolicy Bypass -File scripts/build-windows-release.ps1
powershell -ExecutionPolicy Bypass -File scripts/build-android-release.ps1
```

`fetch-core.ps1` downloads `vendor/android/libXray.aar` and the geodata for
Android, and `vendor/windows/xray.exe`, `wintun.dll`, and geodata for Windows;
these files are not in git, so the native build needs them first. Release builds
require `android/key.properties` for APK signing.

## Repository layout

| Directory | Purpose |
| --- | --- |
| `lib/` | application: UI, subscription parser, Xray config generation, VPN contract |
| `android/` | Android client: `MainActivity`, `JkhVpnService` |
| `windows/runner/` | Windows runner and `xray/` bundling |
| `assets/` | fonts, parchment textures, flags, update public key |
| `installer/` | Inno Setup script |
| `scripts/` | build entry points and service scripts |
| `website/`, `deploy/` | download page and hosting configuration |

Design preview and test instructions are in [README.md](README.md) (Russian).

## Third-party assets

Fonts are distributed under the SIL Open Font License, country flags come from
flag-icons (MIT); see the license files next to the assets.

## License

MIT — see [LICENSE](LICENSE).
