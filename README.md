# Streaming Hub

🇩🇪 [Deutsch](#deutsch) · 🇬🇧 [English](#english)

## Deutsch

Kostenlose zentrale Streaming-Anwendung mit Widevine-DRM-Unterstützung. Bündelt Streaming-Dienste, Mediatheken, Live-TV, Online-Radio und Podcasts in einer einheitlichen Oberfläche. Verfügbar für macOS (Apple Silicon und Intel), Linux (x86_64) und Windows 10/11 (x64).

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
- **Mediatheken** ARD, ZDF und ARTE sowie 3sat, KiKA, phoenix, funk und ONE direkt in der App, dazu die ARD-Sender (BR, hr, MDR, NDR, Radio Bremen, rbb, SR, SWR, WDR, ARD alpha, tagesschau24), mit Senderauswahl, Kategorien über alle Sender („Beliebt bei …“), eigenen Reihen für 3sat, KiKA, phoenix, funk und ONE, Senderseiten mit nur eigenen Inhalten, „Weiterschauen“ mit einem Klick, Gesehen-Kennzeichen in den Folgenlisten, Hinweisen auf neue und bald ablaufende Folgen (auf Wunsch mit Mitteilung), Karte „Nächste Folge“ mit Autoplay, Jugendschutz-PIN (ARD, ZDF) und Downloads für den privaten Gebrauch
- **Streaming-Dienste** mit Widevine (Netflix, Disney+, Prime Video) und YouTube mit Mini-Player; wer einen Dienst verlässt, hält dessen Video an und findet es bei der Rückkehr an derselben Stelle (Musik läuft weiter)
- **Bedienung mit Pfeiltasten** auf der Startseite, in LiveTV, EPG, Radio, Podcasts und Mediathek, dazu die **Anzeigegröße der App** (100 bis 200 %, Cmd/Strg + Plus, Minus, 0)
- **iCloud-Abgleich** (nur macOS ab Version 14, zunächst ausgeschaltet; Einstellungen → Allgemein → iCloud, iCloud-Konto nötig): gemerkte Serien, Folgenstand, YouTube-Fortschritt und Warteschlange, auf Wunsch auch die Mediatheken-Anmeldungen (verschlüsselt), mit Streaming Hub auf iPad und Apple TV
- **Bild-in-Bild**, Verlauf, Backup/Restore, Hell- und Dunkel-Design
- **Auto-Update** direkt aus der App

### Installation

Unter Linux und macOS erkennt der Installer Betriebssystem und Architektur automatisch:

```bash
curl -fsSL https://raw.githubusercontent.com/keks-maker/streaming-hub/main/install.sh | bash
```

| Voraussetzung | Unterstützung |
|---|---|
| **Node.js** | >= 22.12 (nur Linux, für die Release-Auswahl) |
| **Linux** | x86_64; Paketmanager apt, dnf, pacman oder zypper |
| **macOS** | Intel (x64) und Apple Silicon (arm64) |
| **Windows** | Windows 10 ab Version 1803 und Windows 11, x64 (nicht ARM) |

Der Installer lädt das passende Release-Paket und installiert es:

- **Linux**: nach `~/.local/share/streaming-hub`, mit Eintrag im Anwendungsmenü.
- **macOS**: als `~/Applications/Streaming Hub.app`; liegt die App nur unter `/Applications`, wird sie dort aktualisiert. Die App ist von Apple notarisiert. Node.js ist nicht nötig.
- **macOS mit Homebrew**: `brew install --cask keks-maker/tap/streaming-hub` installiert nach `/Applications`. Liegt die App schon unter `~/Applications`, entstünde so eine zweite Kopie.

`INSTALL_DIR` ändert den Installationspfad nur unter Linux.

#### Windows

**ZIP zum Entpacken.** Am schnellsten geht es ohne Installation:

1. `Streaming.Hub-X.Y.Z-win-x64.zip` aus dem neuesten Release mit der Endung `-win` unter [Releases](https://github.com/keks-maker/streaming-hub/releases) laden.
2. Rechtsklick auf die Datei ▸ „Alle extrahieren…“, in einen eigenen Ordner, in dem du schreiben darfst (z. B. unter „Dokumente“, nicht unter „Programme“).
3. `Streaming Hub.exe` im entpackten Ordner starten. Meldet Windows „Der Computer wurde durch Windows geschützt“, geht es über „Weitere Informationen“ ▸ „Trotzdem ausführen“ weiter.

So gibt es keinen Eintrag im Startmenü und unter „Installierte Apps“; zum Entfernen die App beenden und den Ordner löschen. Einstellungen und Daten liegen getrennt davon und bleiben erhalten. Updates kommen auch hier aus der App.

**Mit Installation** (Startmenü und Eintrag unter „Installierte Apps“). In PowerShell, ohne Administratorrechte und ohne Node.js:

```powershell
irm https://raw.githubusercontent.com/keks-maker/streaming-hub/main/install.ps1 | iex
```

Mit Optionen (hier: laufende App beenden):

```powershell
& ([scriptblock]::Create((irm https://raw.githubusercontent.com/keks-maker/streaming-hub/main/install.ps1))) -Force
```

Installiert wird nach `%LOCALAPPDATA%\Programs\Streaming Hub`, mit Startmenü-Verknüpfung. Aktualisiert wird in der App oder mit demselben Befehl; er stellt auch eine abgebrochene Installation wieder her. Fehlen Programmdateien oder sind sie beschädigt, installiert `-Force` dieselbe Version neu.

Deinstalliert wird unter Einstellungen ▸ Apps; die Daten in `%APPDATA%\streaming-hub` bleiben erhalten. Sollen auch die Daten weg, nimm **statt** der Deinstallation über „Apps“ den folgenden Befehl und beende die App vorher (er entfernt das Programm sowie `%APPDATA%\streaming-hub` und `%APPDATA%\Streaming Hub`, nie Aufnahmen und Downloads):

```powershell
powershell -ExecutionPolicy Bypass -File "$env:LOCALAPPDATA\Programs\.Streaming Hub.setup\uninstall.ps1" -RemoveUserData
```

Die App hat keine Windows-Code-Signatur. Beim manuellen Download aus dem Browser kann SmartScreen warnen („Weitere Informationen“ → „Trotzdem ausführen“). Ist unter Windows 11 Smart App Control eingeschaltet, blockiert es die App; eine Ausnahme je App gibt es nicht.

Auf Linux-Systemen, die User-Namespaces einschränken (Ubuntu 24.04+), richtet der Installer nach Rückfrage ein AppArmor-Profil ein; ohne Rückfrage mit `--apparmor`.

#### Manueller Download

Alternativ gibt es unter [Releases](https://github.com/keks-maker/streaming-hub/releases) die Pakete zum Download: `vX.Y.Z` (macOS Apple Silicon), `vX.Y.Z-x64` (macOS Intel), `vX.Y.Z-linux` (Linux x86_64) und `vX.Y.Z-win` (Windows x64).

### Auto-Update

Der Update-Button in der Navigationsleiste zeigt den Status: grüner Haken (aktuell) oder roter Pfeil (Update verfügbar). Ein Klick lädt die neue Version und startet die App neu. Läuft eine Aufnahme oder beginnt eine geplante in weniger als 15 Minuten, wird das Update abgelehnt. Startet eine neue Version nicht, kommt unter macOS und Windows automatisch die vorherige zurück.

### Hinweise

Die Aufnahme- und Download-Funktion nutzt die mitgelieferten Programme ffmpeg und ffprobe (Version 7.1.6, Eigenbau unter der LGPL, kein GPL- oder nonfree-Material) als eigene Prozesse. Quelltext, Prüfsumme und Build-Konfiguration stehen im Paket unter `bin/ffmpeg-legal/NOTICE.txt`; der Quelltext liegt auf https://ffmpeg.org/releases/ffmpeg-7.1.6.tar.xz.

### Lizenz

Kostenlos, aber proprietär, alle Rechte vorbehalten – siehe [LICENSE](LICENSE).

## English

A free central streaming application with Widevine DRM support. It brings streaming services, public broadcaster media libraries, live TV, online radio and podcasts together in one unified interface. Available for macOS (Apple Silicon and Intel), Linux (x86_64) and Windows 10/11 (x64).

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
- **Media libraries** ARD, ZDF and ARTE plus 3sat, KiKA, phoenix, funk and ONE directly in the app, along with the ARD broadcasters (BR, hr, MDR, NDR, Radio Bremen, rbb, SR, SWR, WDR, ARD alpha, tagesschau24), with a channel picker, categories across all broadcasters ("Popular on ..."), separate rows for 3sat, KiKA, phoenix, funk and ONE, channel pages with only their own content, one-click "Continue watching", watched markers in episode lists, hints for new and expiring episodes (with optional notifications), a "Next episode" card with autoplay, parental-control PIN (ARD, ZDF) and downloads for private use
- **Streaming services** with Widevine (Netflix, Disney+, Prime Video) and YouTube with mini player; leaving a service pauses its video, and you find it at the same spot when you return (music keeps playing)
- **Arrow-key control** on the home page, in Live TV, EPG, radio, podcasts and media libraries, plus **app size** (100 to 200 %, Cmd/Ctrl + Plus, Minus, 0)
- **iCloud sync** (macOS 14 or later only, off by default; Settings → General → iCloud, requires an iCloud account): saved series, episode progress, YouTube progress and queue, optionally also the media library sign-ins (encrypted), with Streaming Hub on iPad and Apple TV
- **Picture-in-picture**, history, backup/restore, light and dark theme
- **Auto-update** directly from the app

### Installation

On Linux and macOS the installer detects the operating system and architecture automatically:

```bash
curl -fsSL https://raw.githubusercontent.com/keks-maker/streaming-hub/main/install.sh | bash
```

| Requirement | Support |
|---|---|
| **Node.js** | >= 22.12 (Linux only, for the release selection) |
| **Linux** | x86_64; package manager apt, dnf, pacman or zypper |
| **macOS** | Intel (x64) and Apple Silicon (arm64) |
| **Windows** | Windows 10 version 1803 or later and Windows 11, x64 (not ARM) |

The installer downloads the matching release package and installs it:

- **Linux**: to `~/.local/share/streaming-hub`, with an entry in the application menu.
- **macOS**: as `~/Applications/Streaming Hub.app`; if the app is only present under `/Applications`, it is updated there. The app is notarized by Apple. Node.js is not needed.
- **macOS with Homebrew**: `brew install --cask keks-maker/tap/streaming-hub` installs to `/Applications`. If the app is already in `~/Applications`, this would create a second copy.

`INSTALL_DIR` changes the installation path on Linux only.

#### Windows

**ZIP to extract.** The quickest way, without installation:

1. Download `Streaming.Hub-X.Y.Z-win-x64.zip` from the latest release ending in `-win` under [Releases](https://github.com/keks-maker/streaming-hub/releases).
2. Right-click the file ▸ "Extract All…", into a folder of its own that you can write to (e.g. in "Documents", not in "Program Files").
3. Start `Streaming Hub.exe` in the extracted folder. If Windows says "Windows protected your PC", continue with "More info" ▸ "Run anyway".

There is no Start menu entry and no entry under "Installed apps" this way; to remove the app, close it and delete the folder. Settings and data are stored separately and are kept. Updates also come from within the app.

**With installation** (Start menu and entry under "Installed apps"). In PowerShell, without administrator rights and without Node.js:

```powershell
irm https://raw.githubusercontent.com/keks-maker/streaming-hub/main/install.ps1 | iex
```

With options (here: close the running app):

```powershell
& ([scriptblock]::Create((irm https://raw.githubusercontent.com/keks-maker/streaming-hub/main/install.ps1))) -Force
```

The app is installed to `%LOCALAPPDATA%\Programs\Streaming Hub`, with a Start menu shortcut. Update it from within the app or with the same command, which also recovers an interrupted installation. If program files are missing or damaged, `-Force` reinstalls the same version.

Uninstall it under Settings ▸ Apps; your data in `%APPDATA%\streaming-hub` is kept. To delete the data as well, use the following command **instead of** uninstalling via "Apps", and close the app first (it removes the program plus `%APPDATA%\streaming-hub` and `%APPDATA%\Streaming Hub`, never recordings or downloads):

```powershell
powershell -ExecutionPolicy Bypass -File "$env:LOCALAPPDATA\Programs\.Streaming Hub.setup\uninstall.ps1" -RemoveUserData
```

The app has no Windows code signature. After a manual browser download, SmartScreen may warn you ("More info" → "Run anyway"). If Smart App Control is turned on in Windows 11, it blocks the app; there is no per-app exception.

On Linux systems that restrict user namespaces (Ubuntu 24.04+), the installer sets up an AppArmor profile after asking for confirmation; without asking, use `--apparmor`.

#### Manual download

Alternatively, the packages are available for download under [Releases](https://github.com/keks-maker/streaming-hub/releases): `vX.Y.Z` (macOS Apple Silicon), `vX.Y.Z-x64` (macOS Intel), `vX.Y.Z-linux` (Linux x86_64) and `vX.Y.Z-win` (Windows x64).

### Auto-update

The update button in the navigation bar shows the status: green check mark (up to date) or red arrow (update available). One click downloads the new version and restarts the app. The update is refused while a recording is running or a scheduled one starts in less than 15 minutes. If a new version fails to start, the previous one is restored automatically on macOS and Windows.

### Notes

The recording and download features use the bundled ffmpeg and ffprobe programs (version 7.1.6, own build under the LGPL, no GPL or nonfree code) as separate processes. Source, checksum and build configuration are listed in the package at `bin/ffmpeg-legal/NOTICE.txt`; the source is available at https://ffmpeg.org/releases/ffmpeg-7.1.6.tar.xz.

### License

Free of charge but proprietary, all rights reserved – see [LICENSE](LICENSE).
