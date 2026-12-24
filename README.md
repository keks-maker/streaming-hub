# Streaming Hub

🇩🇪 [Deutsch](#deutsch) · 🇬🇧 [English](#english)

## Deutsch

Zentrale Streaming-Anwendung mit Widevine-DRM-Unterstützung. Bündelt Streaming-Dienste, Mediatheken, Live-TV, Online-Radio und Podcasts in einer einheitlichen Oberfläche. Verfügbar für macOS (Apple Silicon und Intel) und Linux (x86_64).

Dieses Repository enthält die fertigen Releases und den Installer. Der Quellcode ist nicht öffentlich.

Ausführliche Funktionsbeschreibung: [Webseite](https://keks-maker.github.io/streaming-hub/).

<picture>
  <source media="(prefers-color-scheme: light)" srcset="assets/screenshots/startseite-light.png">
  <img src="assets/screenshots/startseite-dark.png" alt="Start-Dashboard mit den Bereichen Live-TV, Radio, Podcasts, Streaming, Mediatheken und Einstellungen" width="800">
</picture>

### Funktionen

- **Live-TV** mit Senderkacheln, Favoriten, Programmführer (EPG), Aufnahmen und Zeitversetztem Fernsehen; zweite Senderliste „Free TV“ mit 35 deutschen Sendern
- **Radio** mit rund 250 deutschen Sendern, eigenen Sendern, Mini-Player und Steuerung aus dem Menüzeilensymbol
- **Podcasts** suchen, abonnieren, Hörstatus und Fortsetzen
- **Mediatheken** ARD, ZDF und ARTE direkt in der App, mit Kategorien über alle Sender („Beliebt bei …“), „Nächste Folge“ mit Autoplay, Jugendschutz-PIN (ZDF) und Downloads für den privaten Gebrauch
- **Streaming-Dienste** mit Widevine (Netflix, Disney+, Prime Video) und YouTube mit Mini-Player
- **Bedienung mit Pfeiltasten** auf der Startseite, in LiveTV, EPG, Radio, Podcasts und Mediathek, dazu die **Größe der App** (100 bis 200 %, Cmd/Strg + Plus, Minus, 0)
- **Bild-in-Bild**, Verlauf, Backup/Restore, Hell- und Dunkel-Design
- **Auto-Update** direkt aus der App

### Installation

Unter Linux und macOS erkennt der Installer Betriebssystem und Architektur automatisch:

```bash
curl -fsSL https://raw.githubusercontent.com/keks-maker/streaming-hub/main/install.sh | bash
```

| Voraussetzung | Unterstützung |
|---|---|
| **Node.js** | >= 22.12 (nur für die Release-Auswahl des Installers) |
| **Linux** | x86_64; Paketmanager apt, dnf, pacman oder zypper |
| **macOS** | Intel (x64) und Apple Silicon (arm64) |

Der Installer lädt das passende Release-Paket und installiert es:

- **Linux**: nach `~/.local/share/streaming-hub`, mit Eintrag im Anwendungsmenü.
- **macOS**: App-Dateien unter `~/Library/Application Support/Streaming Hub`, App-Bundle unter `~/Applications/Streaming Hub.app`.

Ein abweichender Installationspfad kann über `INSTALL_DIR` gesetzt werden. Auf macOS nutzt der Installer Homebrew, falls Node.js fehlt oder zu alt ist. Windows wird nicht unterstützt.

Auf Linux-Systemen, die User-Namespaces einschränken (Ubuntu 24.04+), richtet der Installer nach Rückfrage ein AppArmor-Profil ein; ohne Rückfrage mit `--apparmor`.

#### Manueller Download

Alternativ gibt es unter [Releases](https://github.com/keks-maker/streaming-hub/releases) die Pakete zum Download: `vX.Y.Z` (macOS Apple Silicon), `vX.Y.Z-x64` (macOS Intel) und `vX.Y.Z-linux` (Linux x86_64).

### Auto-Update

Der Update-Button in der Navigationsleiste zeigt den Status: grüner Haken (aktuell) oder roter Pfeil (Update verfügbar). Ein Klick lädt die neue Version und startet die App neu. Laufende Aufnahmen vorher beenden.

### Hinweise

Die Aufnahme- und Download-Funktion nutzt die mitgelieferten Programme ffmpeg und ffprobe (Version 7.1.6, Eigenbau unter der LGPL, kein GPL- oder nonfree-Material) als eigene Prozesse. Quelltext, Prüfsumme und Build-Konfiguration stehen im Paket unter `bin/ffmpeg-legal/NOTICE.txt`; der Quelltext liegt auf https://ffmpeg.org/releases/ffmpeg-7.1.6.tar.xz.

### Lizenz

Proprietär, alle Rechte vorbehalten – siehe [LICENSE](LICENSE).

## English

A central streaming application with Widevine DRM support. It brings streaming services, public broadcaster media libraries, live TV, online radio and podcasts together in one unified interface. Available for macOS (Apple Silicon and Intel) and Linux (x86_64).

This repository contains the finished releases and the installer. The source code is not public.

Full feature description: [website](https://keks-maker.github.io/streaming-hub/en/).

<picture>
  <source media="(prefers-color-scheme: light)" srcset="assets/screenshots/startseite-light.png">
  <img src="assets/screenshots/startseite-dark.png" alt="Home dashboard with the areas Live TV, Radio, Podcasts, Streaming, Media libraries and Settings" width="800">
</picture>

### Features

- **Live TV** with channel tiles, favorites, program guide (EPG), recordings and time-shifted viewing; a second channel list, "Free TV", with 35 German channels
- **Radio** with around 250 German stations, custom stations, mini player and control from the menu bar icon
- **Podcasts**: search, subscribe, listening progress and resume
- **Media libraries** ARD, ZDF and ARTE directly in the app, with categories across all broadcasters ("Popular on ..."), "Next episode" with autoplay, parental-control PIN (ZDF) and downloads for private use
- **Streaming services** with Widevine (Netflix, Disney+, Prime Video) and YouTube with mini player
- **Arrow-key control** on the home page, in Live TV, EPG, radio, podcasts and media libraries, plus **app size** (100 to 200 %, Cmd/Ctrl + Plus, Minus, 0)
- **Picture-in-picture**, history, backup/restore, light and dark theme
- **Auto-update** directly from the app

### Installation

On Linux and macOS the installer detects the operating system and architecture automatically:

```bash
curl -fsSL https://raw.githubusercontent.com/keks-maker/streaming-hub/main/install.sh | bash
```

| Requirement | Support |
|---|---|
| **Node.js** | >= 22.12 (only for the installer's release selection) |
| **Linux** | x86_64; package manager apt, dnf, pacman or zypper |
| **macOS** | Intel (x64) and Apple Silicon (arm64) |

The installer downloads the matching release package and installs it:

- **Linux**: to `~/.local/share/streaming-hub`, with an entry in the application menu.
- **macOS**: app files under `~/Library/Application Support/Streaming Hub`, app bundle under `~/Applications/Streaming Hub.app`.

A different installation path can be set via `INSTALL_DIR`. On macOS the installer uses Homebrew if Node.js is missing or too old. Windows is not supported.

On Linux systems that restrict user namespaces (Ubuntu 24.04+), the installer sets up an AppArmor profile after asking for confirmation; without asking, use `--apparmor`.

#### Manual download

Alternatively, the packages are available for download under [Releases](https://github.com/keks-maker/streaming-hub/releases): `vX.Y.Z` (macOS Apple Silicon), `vX.Y.Z-x64` (macOS Intel) and `vX.Y.Z-linux` (Linux x86_64).

### Auto-update

The update button in the navigation bar shows the status: green check mark (up to date) or red arrow (update available). One click downloads the new version and restarts the app. Stop any running recordings first.

### Notes

The recording and download features use the bundled ffmpeg and ffprobe programs (version 7.1.6, own build under the LGPL, no GPL or nonfree code) as separate processes. Source, checksum and build configuration are listed in the package at `bin/ffmpeg-legal/NOTICE.txt`; the source is available at https://ffmpeg.org/releases/ffmpeg-7.1.6.tar.xz.

### License

Proprietary, all rights reserved – see [LICENSE](LICENSE).
