# Streaming Hub

Zentrale Streaming-Anwendung mit Widevine-DRM-Unterstützung. Bündelt Streaming-Dienste, Mediatheken, Live-TV, Online-Radio und Podcasts in einer einheitlichen Oberfläche. Verfügbar für macOS (Apple Silicon und Intel) und Linux (x86_64).

Dieses Repository enthält die fertigen Releases und den Installer. Der Quellcode ist nicht öffentlich.

![Start-Dashboard mit den Bereichen Live-TV, Radio, Streaming, Mediatheken und Einstellungen](assets/screenshots/startseite.png)

## Funktionen

- **Live-TV** mit Senderkacheln, Favoriten, Programmführer (EPG), Aufnahmen und Zeitversetztem Fernsehen
- **Radio** mit rund 250 deutschen Sendern, eigenen Sendern, Mini-Player und Steuerung aus dem Menüzeilensymbol
- **Podcasts** suchen, abonnieren, Hörstatus und Fortsetzen
- **Mediatheken** ARD, ZDF und ARTE
- **Streaming-Dienste** mit Widevine (Netflix, Disney+, Prime Video) und YouTube mit Mini-Player
- **Bild-in-Bild**, Verlauf, Backup/Restore, Hell- und Dunkel-Design
- **Auto-Update** direkt aus der App

## Installation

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

### Manueller Download

Alternativ gibt es unter [Releases](https://github.com/keks-maker/streaming-hub/releases) die Pakete zum Download: `vX.Y.Z` (macOS Apple Silicon), `vX.Y.Z-x64` (macOS Intel) und `vX.Y.Z-linux` (Linux x86_64).

## Auto-Update

Der Update-Button in der Navigationsleiste zeigt den Status: grüner Haken (aktuell) oder roter Pfeil (Update verfügbar). Ein Klick lädt die neue Version und startet die App neu. Laufende Aufnahmen vorher beenden.

## Hinweise

Die Aufnahme-Funktion nutzt gebündelte ffmpeg/ffprobe-Programme als eigene Prozesse (GPL-Builds). Quellcode und Lizenztexte stehen bei den jeweiligen Anbietern (osxexperts.net, evermeet.cx, johnvansickle.com).

## Lizenz

MIT
