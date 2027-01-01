#!/bin/bash
# v0.3.7.
#
# Streaming Hub Installer
# =======================
# Installiert Streaming Hub (Castlabs Electron + Widevine) auf Linux und macOS.
#
# Aufruf:
#   curl -fsSL https://raw.githubusercontent.com/keks-maker/streaming-hub/main/install.sh | bash
#
# Optional: Installationsverzeichnis via INSTALL_DIR=/pfad setzen
#
# --source=git (Entwickleroption) klont das Repo aus STREAMING_HUB_REPO_URL (Zugriff aufs private
# Quell-Repo nötig); normale Nutzer verwenden das Release-Paket.

set -euo pipefail

REPO_URL="${STREAMING_HUB_REPO_URL:-}"
RAW_BASE="${STREAMING_HUB_RAW_BASE:-https://raw.githubusercontent.com/keks-maker/streaming-hub/main}"
RELEASES_API_URL="${STREAMING_HUB_RELEASES_API_URL:-https://api.github.com/repos/keks-maker/streaming-hub/releases}"
INSTALL_SOURCE="${STREAMING_HUB_SOURCE:-release}"
MIN_NODE_MAJOR=22
MIN_NODE_MINOR=12

RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; CYAN='\033[0;36m'; NC='\033[0m'
info()  { echo -e "${GREEN}→${NC} $*"; }
warn()  { echo -e "${YELLOW}⚠${NC} $*"; }
error() { echo -e "${RED}✗${NC} $*"; exit 1; }
header(){ echo -e "${CYAN}==${NC} $* ${CYAN}==${NC}"; }

for arg in "$@"; do
  case "$arg" in
    --source=git) INSTALL_SOURCE="git" ;;
    --source=release) INSTALL_SOURCE="release" ;;
    --apparmor) STREAMING_HUB_APPARMOR=1 ;;
    *) error "Unbekannte Option: $arg (verwende --source=git (nur mit Zugriff auf das private Quell-Repo), --source=release oder --apparmor)." ;;
  esac
done
case "$INSTALL_SOURCE" in
  release|git) ;;
  *) error "Ungültige Quelle: $INSTALL_SOURCE (erlaubt: release, git)." ;;
esac

# ------------------------------------------------------------------
# Sudo / Root-Erkennung
# ------------------------------------------------------------------
SUDO_CMD=""
if [ "$(id -u)" != "0" ]; then
  if command -v sudo &>/dev/null; then
    SUDO_CMD="sudo"
  elif command -v doas &>/dev/null; then
    SUDO_CMD="doas"
  else
    # Weder root noch sudo/doas – die Paketinstallation wird später fehlschlagen,
    # aber wir lassen es erstmal laufen (der User kann abbrechen).
    warn "Weder root noch sudo/doas gefunden – Paketinstallation wird vermutlich fehlschlagen."
  fi
fi

header "Streaming Hub Installer"

# ------------------------------------------------------------------
# OS / Arch
# ------------------------------------------------------------------
# >>> mac-bundle-install (von tests/install-bundle.test.js extrahiert und ausgefuehrt)
# Nutzerdateien, deren Umzug in den Benutzerordner die App abwartet (Liste und Muster in mac_legacy_unmigrated = lib/data/data-inventory.js, vom Test abgeglichen).
MAC_USER_FILES="history.json tvsources-state.json recording-settings.json epg-view-settings.json ui-zoom-settings.json youtube-mini-settings.json youtube-playlist.json youtube-progress.json icloud-sync-settings.json icloud-sync-state.json icloud-helper-check.json wake-schedule.json radiosources-base.json radio-settings.json radio-stream-refresh.json podcasts.json podcast-state.json podcast-episodes.json podcast-settings.json mediathek-favorites.json mediathek-favorites-sync.json mediathek-remote-resume.json mediathek-watched.json mediathek-resume-hidden.json mediathek-availability.json mediathek-settings.json download-settings.json downloads.json subscriptions.json schedules.json"

# Ort der App: STREAMING_HUB_APPLICATIONS_DIR (Test), sonst /Applications, wenn die App dort liegt (z. B. Homebrew-Cask) und nicht
# zugleich im Benutzerordner, sonst ~/Applications.
mac_app_path() {
  local dir="${STREAMING_HUB_APPLICATIONS_DIR:-}"
  if [ -z "$dir" ]; then
    if [ -d "/Applications/Streaming Hub.app" ] && [ ! -d "$HOME/Applications/Streaming Hub.app" ]; then
      dir="/Applications"
    else
      dir="$HOME/Applications"
    fi
  fi
  echo "$dir/Streaming Hub.app"
}

mac_user_data_dir() {
  echo "${STREAMING_HUB_USER_DATA:-$HOME/Library/Application Support/streaming-hub}"
}

# Schreibtest im Zielordner (legt ihn bei Bedarf an, soweit das ohne Rechte moeglich ist).
mac_app_writable() {
  mkdir -p "$1" 2>/dev/null || return 1
  local probe="$1/.streaming-hub-schreibtest.$$"
  : > "$probe" 2>/dev/null || return 1
  rm -f "$probe"
}

# 0 = Altlayout (Resources/app ist ein Verweis) mit Nutzerdateien im alten Programmordner, die noch nicht in den Benutzerordner
# umgezogen sind (Datenumzug steht aus): dort darf der Installer nichts ersetzen.
mac_legacy_unmigrated() {
  local app="$1" userdata="$2" legacy f
  [ -L "$app/Contents/Resources/app" ] || return 1
  [ -f "$userdata/.data-location.json" ] && return 1
  legacy="$(readlink "$app/Contents/Resources/app")"
  for f in $MAC_USER_FILES; do
    if [ -f "$legacy/$f" ] && [ ! -f "$userdata/$f" ]; then return 0; fi
  done
  # Weitere YouTube-Einstellungsdateien per Muster; ohne Treffer bleibt das Muster stehen und besteht -f nicht.
  for f in "$legacy"/youtube-*-settings.json; do
    if [ -f "$f" ] && [ ! -f "$userdata/${f##*/}" ]; then return 0; fi
  done
  return 1
}

# Legt das unveraenderte Bundle $1 als $2 an: neben dem Ziel kopieren (gleicher Datentraeger), pruefen, per mv tauschen.
# Das Siegel wird nie angefasst. Scheitert etwas, bleibt die bestehende Installation (oder kommt sofort zurueck).
# Ein Rest des alten Layouts (Support-Ordner) bleibt liegen; die neue App benennt ihn nach dem ersten Start als Reserve um.
install_mac_bundle() {
  local src="$1" dest="$2" parent stage rollback
  parent="$(dirname "$dest")"
  stage="$parent/.$(basename "$dest").stage.$$"
  rollback="$parent/.$(basename "$dest").rollback"
  mkdir -p "$parent" || return 1
  rm -rf "$stage"
  # Rest eines unterbrochenen Austauschs (Ziel fehlt, Rollback da): zuerst zurueckholen, damit die App nie fehlt
  if [ ! -e "$dest" ] && [ -e "$rollback" ]; then mv "$rollback" "$dest" || true; fi
  ditto "$src" "$stage" || { rm -rf "$stage"; return 1; }
  # Quarantaene nur entfernen, wenn gesetzt (sie veraendert das Siegel nicht)
  if xattr -p com.apple.quarantine "$stage" >/dev/null 2>&1; then xattr -dr com.apple.quarantine "$stage" || true; fi
  if ! codesign --verify --deep --strict "$stage" >/dev/null 2>&1; then rm -rf "$stage"; return 1; fi
  rm -rf "$rollback"
  if [ -e "$dest" ]; then
    mv "$dest" "$rollback" || { rm -rf "$stage"; return 1; }
  fi
  if ! mv "$stage" "$dest"; then
    rm -rf "$stage"
    [ -e "$rollback" ] && mv "$rollback" "$dest"
    return 1
  fi
  if ! codesign --verify --deep --strict "$dest" >/dev/null 2>&1; then
    rm -rf "$dest"
    [ -e "$rollback" ] && mv "$rollback" "$dest"
    return 1
  fi
  rm -rf "$rollback"
  return 0
}
# <<< mac-bundle-install

# >>> release-helpers (von tests/install-release.test.js extrahiert und ausgefuehrt)
# Erlaubte Download-Adressen: immer https; http nur mit STREAMING_HUB_ALLOW_LOCAL_HTTP=1 und nur fuer 127.0.0.1/localhost (Tests,
# analog STREAMING_HUB_UPDATE_URL). Eine Adresse mit Benutzerangabe (user@host) wird nie als lokal gewertet.
release_url_allowed() {
  case "$1" in https://*) return 0 ;; esac
  [ "${STREAMING_HUB_ALLOW_LOCAL_HTTP:-0}" = "1" ] || return 1
  case "$1" in http://*) ;; *) return 1 ;; esac
  local authority="${1#http://}"
  authority="${authority%%[/?#]*}"
  case "$authority" in
    127.0.0.1|localhost|127.0.0.1:[0-9]*|localhost:[0-9]*) ;;
    *) return 1 ;;
  esac
  case "$authority" in *[!0-9a-z.:]*) return 1 ;; esac
  return 0
}

# Protokollliste fuer curl --proto zur Adresse (nur nach release_url_allowed aufrufen).
release_curl_proto() {
  case "$1" in http://*) echo '=http' ;; *) echo '=https' ;; esac
}

# python3 aus /usr/bin ist auf einem Mac ohne Command Line Tools ein Stub, dessen Aufruf den Installationsdialog oeffnet:
# unter macOS nur nutzen, wenn ein Developer-Verzeichnis eingerichtet ist (xcode-select -p oeffnet keinen Dialog).
system_python3() {
  if [ "$(uname -s)" = "Darwin" ] && ! xcode-select -p >/dev/null 2>&1; then return 0; fi
  command -v python3 || true
}

# JXA-Skript (osascript -l JavaScript) fuer die Release-Auswahl unter macOS ohne Node.js. Gleiche Regeln wie lib/github-releases.js
# (Tag je Plattform, kein Draft/Prerelease, genau ein Asset mit erwartetem Namen, hoechste Version).
# Modi: "count <datei>" gibt die Anzahl der Eintraege einer Seite aus; "select <ziel> <datei>..." gibt Version, Download-URL und
# Dateiname je eine Zeile aus (leer = kein gueltiges Release).
write_release_jxa() {
  cat > "$1" <<'JXA'
ObjC.import('Foundation');
function run(argv) {
  var read = function (f) {
    return JSON.parse(ObjC.unwrap($.NSString.stringWithContentsOfFileEncodingError($(f), $.NSUTF8StringEncoding, $())));
  };
  if (argv[0] === 'count') {
    var page = read(argv[1]);
    return Array.isArray(page) ? String(page.length) : 'invalid';
  }
  var SEMVER = '(\\d+\\.\\d+\\.\\d+)';
  var specs = {
    'darwin-arm64': { tag: new RegExp('^v' + SEMVER + '$'), asset: function (v) { return 'Streaming.Hub-' + v + '-mac.zip'; } },
    'darwin-x64': { tag: new RegExp('^v' + SEMVER + '-x64$'), asset: function (v) { return 'Streaming.Hub-' + v + '-mac-x64.zip'; } }
  };
  var spec = specs[argv[1]];
  if (!spec) throw new Error('Keine Release-Kategorie fuer ' + argv[1]);
  var cmp = function (a, b) {
    var pa = a.split('.').map(Number), pb = b.split('.').map(Number);
    for (var i = 0; i < 3; i++) if (pa[i] !== pb[i]) return pa[i] - pb[i];
    return 0;
  };
  var best = null;
  for (var f = 2; f < argv.length; f++) {
    var releases = read(argv[f]);
    if (!Array.isArray(releases)) throw new Error('GitHub Releases API lieferte keine Release-Liste');
    releases.forEach(function (r) {
      if (!r || r.draft !== false || r.prerelease !== false || typeof r.tag_name !== 'string' || !Array.isArray(r.assets)) return;
      var m = r.tag_name.match(spec.tag);
      if (!m || r.assets.length !== 1) return;
      var a = r.assets[0];
      if (!a || a.name !== spec.asset(m[1]) || typeof a.browser_download_url !== 'string') return;
      if (!best || cmp(m[1], best.version) > 0) best = { version: m[1], url: a.browser_download_url, name: a.name };
    });
  }
  return best ? best.version + '\n' + best.url + '\n' + best.name : '';
}
JXA
}

# Neuestes gueltiges Release (macOS): select_release_mac <api-url> <ziel> <arbeitsordner>; Ausgabe Version/URL/Name je Zeile,
# leer = keines. Rueckgabe 1 bei Netz-/Formatfehler.
select_release_mac() {
  local api="$1" target="$2" work="$3" proto sep page=1 count files=()
  release_url_allowed "$api" || return 1
  proto="$(release_curl_proto "$api")"
  case "$api" in *\?*) sep='&' ;; *) sep='?' ;; esac
  write_release_jxa "$work/select-release.js" || return 1
  while :; do
    curl -fsSL --proto "$proto" --tlsv1.2 --connect-timeout 15 --max-time 60 -H 'Accept: application/vnd.github+json' -H 'User-Agent: Streaming-Hub' "${api}${sep}per_page=100&page=${page}" -o "$work/releases-$page.json" || return 1
    files+=("$work/releases-$page.json")
    count="$(/usr/bin/osascript -l JavaScript "$work/select-release.js" count "$work/releases-$page.json")" || return 1
    case "$count" in ''|*[!0-9]*) return 1 ;; esac
    [ "$count" -lt 100 ] && break
    page=$((page + 1))
    [ "$page" -le 50 ] || return 1
  done
  /usr/bin/osascript -l JavaScript "$work/select-release.js" select "$target" "${files[@]}"
}
# <<< release-helpers

# >>> arch-helpers (von tests/install-arch.test.js extrahiert und ausgefuehrt)
# Normalisiert Architektur-Namen auf arm64 | x64; leer bei unbekanntem Wert.
normalize_arch() {
  case "$1" in
    arm64|aarch64) echo "arm64" ;;
    x64|x86_64|amd64) echo "x64" ;;
    *) echo "" ;;
  esac
}

# Architektur des Macs (Hardware, nicht der Shell). In einer Rosetta-Shell meldet uname -m
# x86_64 auf Apple-Silicon-Hardware; hw.optional.arm64 ist dort trotzdem 1 und korrigiert das.
# Override fuer Tests: STREAMING_HUB_ARCH=arm64|x64.
detect_mac_arch() {
  local raw arch
  if [ -n "${STREAMING_HUB_ARCH:-}" ]; then
    arch="$(normalize_arch "$STREAMING_HUB_ARCH")"
    [ -n "$arch" ] || return 1
    echo "$arch"
    return 0
  fi
  raw="$(uname -m)"
  arch="$(normalize_arch "$raw")"
  [ -n "$arch" ] || return 1
  if [ "$arch" = "x64" ] && [ "$(sysctl -n hw.optional.arm64 2>/dev/null || true)" = "1" ]; then
    arch="arm64"
  fi
  echo "$arch"
}

# Prueft, ob die Mach-O-Datei $1 (thin oder universal) Code fuer die Architektur $2 (arm64|x64) enthaelt.
macho_matches_arch() {
  local info token
  case "$2" in
    arm64) token="arm64" ;;
    x64) token="x86_64" ;;
    *) return 1 ;;
  esac
  [ -f "$1" ] || return 1
  info="$(file -b "$1" 2>/dev/null || true)"
  case "$info" in
    *Mach-O*) ;;
    *) return 1 ;;
  esac
  case "$info" in
    *"$token"*) return 0 ;;
    *) return 1 ;;
  esac
}
# <<< arch-helpers

# >>> apparmor-helpers (von tests/install-apparmor.test.js extrahiert und ausgeführt)
# Ubuntu ab 24.04: kernel.apparmor_restrict_unprivileged_userns=1 verbietet der Chromium-Sandbox User-Namespaces.
# Abhilfe: ein AppArmor-Profil für den stabilen Programmpfad (überlebt In-App-Updates, anders als SUID chrome-sandbox).
# Überschreibbar für Tests: SH_PROC_SYS, SH_APPARMOR_DIR, SH_APPARMOR_ABI, SH_APPARMOR_PARSER, SH_APPARMOR_POLICY, SH_SUDO, SH_ASK_TTY, SH_ASK_OUT.
userns_apparmor_restricted() {
  local proc="${SH_PROC_SYS:-/proc/sys}"
  [ "$(cat "$proc/kernel/apparmor_restrict_unprivileged_userns" 2>/dev/null || echo 0)" = "1" ]
}

# Debian-Kernel-Sperre: ein AppArmor-Profil hebt sie nicht auf, nur SUID-root chrome-sandbox hilft.
userns_clone_disabled() {
  local proc="${SH_PROC_SYS:-/proc/sys}"
  [ "$(cat "$proc/kernel/unprivileged_userns_clone" 2>/dev/null || echo 1)" = "0" ]
}

suid_hint() {
  local sandbox
  sandbox="$(dirname "$1")/chrome-sandbox"
  warn "Dieser Kernel verbietet unprivilegierte User-Namespaces (kernel.unprivileged_userns_clone=0); ein AppArmor-Profil hilft hier nicht."
  warn "Abhilfe: sudo chown root:root \"$sandbox\" && sudo chmod 4755 \"$sandbox\""
  warn "Dieser Schritt ist nach jedem In-App-Update erneut nötig; der Updater hält Updates deshalb zurück, solange das SUID-Bit gesetzt ist."
}

# Pfade, die AppArmor als Muster deuten würde oder die das Profil sprengen, lehnen wir ab.
apparmor_path_ok() {
  case "$1" in
    /*) ;;
    *) return 1 ;;
  esac
  case "$1" in
    *[\"\\*?\[\]\{\}^]*|*$'\n'*) return 1 ;;
  esac
  return 0
}

# $1 = Programmpfad, $2 = Profilname (= Dateiname), Standard streaming-hub.
apparmor_profile_text() {
  local name="${2:-streaming-hub}"
  printf 'abi <abi/4.0>,\ninclude <tunables/global>\n\nprofile %s "%s" flags=(unconfined) {\n  userns,\n\n  # Site-spezifische Ergänzungen\n  include if exists <local/%s>\n}\n' "$name" "$1" "$name"
}

# Gibt den Profilnamen aus, dessen Datei /etc/apparmor.d/streaming-hub* den Pfad $1 nennt; Rückgabe 1 = keins.
apparmor_profile_present() {
  local dir="${SH_APPARMOR_DIR:-/etc/apparmor.d}" file
  for file in "$dir"/streaming-hub "$dir"/streaming-hub-*; do
    [ -f "$file" ] || continue
    case "$(basename "$file")" in streaming-hub) ;; streaming-hub-*[!0-9]*|streaming-hub-) continue ;; esac
    if grep -qF "\"$1\"" "$file" 2>/dev/null; then
      basename "$file"
      return 0
    fi
  done
  return 1
}

# Rückgabe 0, wenn das Profil $1 laut AppArmor-Policy geladen ist (Eintrag <name>.<Zahl>); 1 = nicht geladen oder Ordner nicht lesbar.
apparmor_profile_loaded() {
  local pdir="${SH_APPARMOR_POLICY:-/sys/kernel/security/apparmor/policy/profiles}" entry
  [ -d "$pdir" ] && [ -r "$pdir" ] || return 1
  for entry in $(ls "$pdir" 2>/dev/null); do
    case "$entry" in "$1".*[!0-9]*|"$1".) continue ;; "$1".*) return 0 ;; esac
  done
  return 1
}

# Freier Profilname für Pfad $1: streaming-hub, sonst (Datei belegt, anderer Pfad) streaming-hub-<Prüfsumme des Pfads>.
apparmor_profile_name_for() {
  local dir="${SH_APPARMOR_DIR:-/etc/apparmor.d}"
  if [ ! -e "$dir/streaming-hub" ]; then
    echo "streaming-hub"
  else
    echo "streaming-hub-$(printf '%s' "$1" | cksum | cut -d' ' -f1)"
  fi
}

# $1 = Programmpfad, $2 = Profilname
apparmor_manual_hint() {
  warn "AppArmor-Profil bitte manuell einrichten (als root), Datei /etc/apparmor.d/$2:"
  apparmor_profile_text "$1" "$2" | sed 's/^/    /'
  warn "  Laden:  sudo apparmor_parser -r /etc/apparmor.d/$2"
  warn "  Alternative (nach jedem In-App-Update erneut nötig): sudo chown root:root \"$(dirname "$1")/chrome-sandbox\" && sudo chmod 4755 \"$(dirname "$1")/chrome-sandbox\""
}

# $1 = Profilname (Datei existiert bereits, ist aber nicht geladen); kein Profiltext, nur Ladebefehl
apparmor_reload_hint() {
  warn "Ohne geladenes AppArmor-Profil startet die App nicht (Chromium-Sandbox)."
  warn "  Laden:  sudo apparmor_parser -r ${SH_APPARMOR_DIR:-/etc/apparmor.d}/$1"
}

# $1 = Programmpfad, $2 = Profilname, $3 = 1 beim Neuladen eines vorhandenen Profils
apparmor_fallback_hint() {
  if [ "${3:-0}" = 1 ]; then apparmor_reload_hint "$2"; else apparmor_manual_hint "$1" "$2"; fi
}

# $1 = optionale Rückfrage (Standard: Profil anlegen)
apparmor_confirm() {
  local answer="" prompt="${1:-Dafür ein AppArmor-Profil anlegen (sudo nötig)? [j/N] }"
  if [ "${STREAMING_HUB_APPARMOR:-}" = "1" ]; then return 0; fi
  local tty="${SH_ASK_TTY:-/dev/tty}"
  { [ -r "$tty" ] && [ -w "$tty" ]; } 2>/dev/null || return 1
  ( exec 3<"$tty" ) 2>/dev/null || return 1
  printf '%s' "$prompt" 2>/dev/null >"${SH_ASK_OUT:-$tty}" || return 1
  IFS= read -r answer 2>/dev/null <"$tty" || return 1
  case "$answer" in j|J|y|Y|ja|Ja|yes) return 0 ;; *) return 1 ;; esac
}

# $1 = Programmpfad (<INSTALL_DIR>/streaming-hub). Rückgabe 0 = Profil vorhanden/angelegt, 1 = nicht eingerichtet.
setup_apparmor_profile() {
  local exe="$1" dir="${SH_APPARMOR_DIR:-/etc/apparmor.d}" abi="${SH_APPARMOR_ABI:-/etc/apparmor.d/abi/4.0}"
  local parser="${SH_APPARMOR_PARSER:-apparmor_parser}" sudo_cmd="${SH_SUDO-sudo}" parser_path tmp name reload=0
  if name="$(apparmor_profile_present "$exe")"; then
    if apparmor_profile_loaded "$name"; then
      info "AppArmor-Profil $name für $exe ist bereits vorhanden."
      return 0
    fi
    reload=1
    warn "AppArmor-Profil $dir/$name ist vorhanden, aber nicht geladen."
  else
    name="$(apparmor_profile_name_for "$exe")"
  fi
  if [ "$reload" != 1 ]; then
    warn "Dieses System schränkt User-Namespaces per AppArmor ein (Ubuntu 24.04+); ohne Profil startet die Chromium-Sandbox nicht."
  fi
  if ! apparmor_path_ok "$exe"; then
    warn "Der Installationspfad enthält Zeichen, die in AppArmor-Profilen Sonderbedeutung haben."
    apparmor_fallback_hint "$exe" "$name" "$reload"
    return 1
  fi
  if [ ! -f "$abi" ] || ! parser_path="$(command -v "$parser" 2>/dev/null)" || [ -z "$parser_path" ]; then
    warn "AppArmor (abi 4.0 bzw. apparmor_parser) ist hier nicht verfügbar."
    apparmor_fallback_hint "$exe" "$name" "$reload"
    return 1
  fi
  if [ "$reload" = 1 ]; then
    if ! apparmor_confirm "AppArmor-Profil ist vorhanden, aber nicht geladen. Jetzt laden (sudo nötig)? [j/N] "; then
      apparmor_reload_hint "$name"
      return 1
    fi
  elif ! apparmor_confirm; then
    warn "Kein AppArmor-Profil angelegt bzw. geladen. Später nachholen: install.sh --apparmor (oder STREAMING_HUB_APPARMOR=1)."
    apparmor_manual_hint "$exe" "$name"
    return 1
  fi
  if [ "$reload" = 1 ]; then
    if $sudo_cmd "$parser_path" -r "$dir/$name"; then
      info "AppArmor-Profil $dir/$name neu geladen."
      return 0
    fi
    warn "AppArmor-Profil konnte nicht geladen werden. Manuell laden: sudo apparmor_parser -r $dir/$name"
    return 1
  fi
  tmp="$(mktemp)" || { apparmor_manual_hint "$exe" "$name"; return 1; }
  apparmor_profile_text "$exe" "$name" >"$tmp"
  if $sudo_cmd install -m 0644 "$tmp" "$dir/$name" && $sudo_cmd "$parser_path" -r "$dir/$name"; then
    rm -f "$tmp"
    info "AppArmor-Profil $dir/$name angelegt und geladen."
    return 0
  fi
  rm -f "$tmp"
  warn "AppArmor-Profil konnte nicht angelegt oder geladen werden (Laden manuell: sudo apparmor_parser -r $dir/$name)."
  apparmor_manual_hint "$exe" "$name"
  return 1
}
# <<< apparmor-helpers

OS="$(uname -s)"
MACHINE_ARCH="$(uname -m)"
PKG_MANAGER=""
INSTALL_CMD=""
UPDATE_CMD=""

case "$OS" in
  Linux)
    case "$MACHINE_ARCH" in
      x86_64|amd64) ELECTRON_ARCH="x64" ;;
      *) error "Unterstützt wird unter Linux nur x86_64 (Architektur: $MACHINE_ARCH)." ;;
    esac
    ELECTRON_PLATFORM="linux"
    ;;
  Darwin)
    ELECTRON_ARCH="$(detect_mac_arch)" || error "Nicht unterstützte macOS-Architektur: ${STREAMING_HUB_ARCH:-$MACHINE_ARCH} (erlaubt: arm64, x64)."
    ELECTRON_PLATFORM="darwin"
    ;;
  *)
    error "Nicht unterstütztes Betriebssystem: $OS (unterstützt: Linux, macOS)."
    ;;
esac

if [ "$OS" = "Linux" ]; then
  if command -v apt &>/dev/null; then
    PKG_MANAGER="apt"
    UPDATE_CMD="$SUDO_CMD apt update -y"
    INSTALL_CMD="$SUDO_CMD apt install -y"
  elif command -v dnf &>/dev/null; then
    PKG_MANAGER="dnf"
    UPDATE_CMD="$SUDO_CMD dnf makecache"
    INSTALL_CMD="$SUDO_CMD dnf install -y"
  elif command -v pacman &>/dev/null; then
    PKG_MANAGER="pacman"
    UPDATE_CMD="$SUDO_CMD pacman -Sy --noconfirm"
    INSTALL_CMD="$SUDO_CMD pacman -S --noconfirm"
  elif command -v zypper &>/dev/null; then
    PKG_MANAGER="zypper"
    UPDATE_CMD="$SUDO_CMD zypper refresh"
    INSTALL_CMD="$SUDO_CMD zypper install -y"
  else
    error "Kein unterstützter Paketmanager gefunden (apt, dnf, pacman, zypper)."
  fi
  info "Paketmanager: $PKG_MANAGER"
elif command -v brew &>/dev/null; then
  PKG_MANAGER="brew"
  info "Paketmanager: Homebrew"
else
  info "macOS erkannt; vorhandene Systemwerkzeuge werden verwendet."
fi

# ------------------------------------------------------------------
# curl installieren (für NodeSource-Setup)
# ------------------------------------------------------------------
if ! command -v curl &>/dev/null; then
  if [ "$OS" = "Linux" ]; then
    info "Installiere curl …"
    $UPDATE_CMD
    $INSTALL_CMD curl
  else
    error "curl fehlt. Bitte installiere die macOS Command Line Tools oder curl."
  fi
fi

# ------------------------------------------------------------------
# ca-certificates installieren (für HTTPS-Curls auf Minimal-Systemen)
# ------------------------------------------------------------------
if [ "$OS" = "Linux" ] && ! curl -fsSL --connect-timeout 5 "https://github.com" >/dev/null 2>&1; then
  info "Installiere ca-certificates für HTTPS …"
  case $PKG_MANAGER in
    apt|dnf) $INSTALL_CMD ca-certificates ;;
  esac
fi

# ------------------------------------------------------------------
# git installieren (nur im expliziten Entwicklungs-/Checkout-Modus)
# ------------------------------------------------------------------
if [ "$INSTALL_SOURCE" = "git" ] && ! command -v git &>/dev/null; then
  if [ "$OS" = "Linux" ]; then
    info "Installiere git …"
    $UPDATE_CMD
    $INSTALL_CMD git
  else
    error "git fehlt. Bitte installiere die macOS Command Line Tools."
  fi
fi

# ------------------------------------------------------------------
# unzip installieren (wird für Electron-Binary-Extraktion benötigt)
# ------------------------------------------------------------------
if [ "$OS" = "Linux" ] && [ "$INSTALL_SOURCE" = "git" ] && ! command -v unzip &>/dev/null; then
  info "Installiere unzip …"
  $UPDATE_CMD
  $INSTALL_CMD unzip
fi
if [ "$OS" = "Darwin" ] && ! command -v tar &>/dev/null; then
  error "tar fehlt; es wird für die Electron-Binary-Extraktion benötigt."
fi
if [ "$OS" = "Linux" ] && [ "$INSTALL_SOURCE" = "release" ] && ! command -v tar &>/dev/null; then
  info "Installiere tar …"
  $UPDATE_CMD
  $INSTALL_CMD tar
fi

# ------------------------------------------------------------------
# Node.js prüfen / installieren
# ------------------------------------------------------------------
install_nodejs() {
  case $PKG_MANAGER in
    apt)
      curl -fsSL https://deb.nodesource.com/setup_22.x | $SUDO_CMD bash -
      $SUDO_CMD apt install -y nodejs
      ;;
    dnf)
      curl -fsSL https://rpm.nodesource.com/setup_22.x | $SUDO_CMD bash -
      $SUDO_CMD dnf install -y nodejs
      ;;
    pacman)
      $INSTALL_CMD nodejs npm
      ;;
    zypper)
      $INSTALL_CMD nodejs22 nodejs22-npm
      ;;
    brew)
      if brew list --versions node >/dev/null 2>&1; then
        brew upgrade node
      else
        brew install node
      fi
      ;;
    *)
      error "Node.js >= $MIN_NODE_MAJOR.$MIN_NODE_MINOR wird benötigt. Installiere Node.js und starte den Installer erneut."
      ;;
  esac
}

# macOS-Release-Installation braucht kein Node.js (Release-Auswahl per osascript/JXA); frische Macs haben weder Node noch npm.
# Node.js brauchen nur Linux (Release-Auswahl) und --source=git (Build).
if [ "$OS" = "Linux" ] || [ "$INSTALL_SOURCE" = "git" ]; then
  if command -v node &>/dev/null; then
    NODE_VERSION=$(node -v | sed 's/^v//')
    NODE_MAJOR=${NODE_VERSION%%.*}
    NODE_MINOR=${NODE_VERSION#*.}
    NODE_MINOR=${NODE_MINOR%%.*}
    if [ "$NODE_MAJOR" -lt "$MIN_NODE_MAJOR" ] || { [ "$NODE_MAJOR" -eq "$MIN_NODE_MAJOR" ] && [ "$NODE_MINOR" -lt "$MIN_NODE_MINOR" ]; }; then
      warn "Node.js $(node -v) ist zu alt (>= $MIN_NODE_MAJOR.$MIN_NODE_MINOR benötigt). Führe Update durch …"
      if [ "$OS" = "Linux" ]; then
        $UPDATE_CMD
      fi
      install_nodejs
    else
      info "Node.js $(node -v) OK"
    fi
  else
    info "Installiere Node.js $MIN_NODE_MAJOR.$MIN_NODE_MINOR oder neuer …"
    if [ "$OS" = "Linux" ]; then
      $UPDATE_CMD
    fi
    install_nodejs
  fi
fi

# npm prüfen (nur --source=git; Release-Installationen brauchen kein npm)
if [ "$INSTALL_SOURCE" = "git" ] && ! command -v npm &>/dev/null; then
  warn "npm nicht gefunden – installiere nach …"
  case $PKG_MANAGER in
    apt|dnf|pacman) $INSTALL_CMD npm ;;
    zypper) $INSTALL_CMD nodejs22-npm ;;
    brew) brew install node ;;
    *) error "npm fehlt. Bitte Node.js inklusive npm installieren." ;;
  esac
fi

# ------------------------------------------------------------------
# Installationsverzeichnis
# ------------------------------------------------------------------
if [ -z "${INSTALL_DIR:-}" ]; then
  if [ "$OS" = "Darwin" ]; then
    INSTALL_DIR="$HOME/Library/Application Support/Streaming Hub"
  else
    INSTALL_DIR="$HOME/.local/share/streaming-hub"
  fi
fi

RELEASE_MODE=0
RELEASE_VERSION=""
RELEASE_APP=""
RELEASE_TMP=""
APP_BUNDLE_STAGE=""
LINUX_RELEASE=0
LINUX_STAGE=""
cleanup_staging() {
  if [ -n "${RELEASE_TMP:-}" ]; then rm -rf "$RELEASE_TMP"; fi
  if [ -n "${LINUX_STAGE:-}" ]; then rm -rf "$LINUX_STAGE"; fi
  if [ -n "${APP_BUNDLE_STAGE:-}" ]; then rm -rf "$APP_BUNDLE_STAGE"; fi
}
trap cleanup_staging EXIT
if [ "$INSTALL_SOURCE" = "git" ]; then
  if [ "$OS" = "Darwin" ]; then
    info "Entwicklungs-/Checkout-Modus aktiviert (--source=git, nur mit Zugriff auf das private Quell-Repo)."
  fi
  if [ -d "$INSTALL_DIR/.git" ]; then
    info "Aktualisiere vorhandene Git-Installation in $INSTALL_DIR …"
    cd "$INSTALL_DIR"
    git fetch --tags --force origin 2>/dev/null || git fetch --tags origin
    git stash --include-untracked 2>/dev/null || true
    git checkout --force master 2>/dev/null || git checkout --force main
    git pull --ff-only
    git stash pop 2>/dev/null || true
  else
    if [ -d "$INSTALL_DIR" ]; then
      warn "Verzeichnis $INSTALL_DIR existiert, ist aber kein Git-Repo."
      warn "Bitte entfernen oder leeren: rm -rf $INSTALL_DIR"
      exit 1
    fi
    info "Klone Repository nach $INSTALL_DIR …"
    mkdir -p "$(dirname "$INSTALL_DIR")"
    [ -n "$REPO_URL" ] || error "Für --source=git die Adresse des Quell-Repos in STREAMING_HUB_REPO_URL angeben; ohne Zugriff den Installer ohne diese Option verwenden."
    git clone "$REPO_URL" "$INSTALL_DIR" || error "Klonen fehlgeschlagen. --source=git funktioniert nur mit Zugriff auf das private Quell-Repo ($REPO_URL); ohne Zugriff den Installer ohne diese Option verwenden."
    cd "$INSTALL_DIR"
  fi
else
  if [ "$OS" = "Linux" ] && [ -d "$INSTALL_DIR/.git" ]; then
    error "In $INSTALL_DIR liegt eine Git-Installation. Aktualisieren mit: install.sh --source=git (oder Verzeichnis entfernen, um das Release-Paket zu installieren)."
  fi
  RELEASE_TMP="$(mktemp -d "${TMPDIR:-/tmp}/streaming-hub-release.XXXXXX")"
  RELEASE_TARGET="$ELECTRON_PLATFORM-$ELECTRON_ARCH"
  RELEASE_STATUS=0
  if [ "$OS" = "Darwin" ]; then
    # macOS: ohne Node.js (frische Macs haben keines): Auswahl per osascript/JXA, Regeln wie lib/github-releases.js
    release_url_allowed "$RELEASES_API_URL" || error "Die Release-Adresse muss https sein ($RELEASES_API_URL). Es wurde nichts installiert."
    RELEASE_SELECTED="$(select_release_mac "$RELEASES_API_URL" "$RELEASE_TARGET" "$RELEASE_TMP")" || RELEASE_STATUS=1
    [ "$RELEASE_STATUS" = "0" ] && [ -z "$RELEASE_SELECTED" ] && RELEASE_STATUS=2
    if [ "$RELEASE_STATUS" = "1" ]; then
      error "Die GitHub-Release-Liste konnte nicht geladen oder gelesen werden. Es wurde nichts installiert."
    fi
    RELEASE_VERSION="$(printf '%s\n' "$RELEASE_SELECTED" | sed -n 1p)"
    RELEASE_URL="$(printf '%s\n' "$RELEASE_SELECTED" | sed -n 2p)"
    RELEASE_ASSET_NAME="$(printf '%s\n' "$RELEASE_SELECTED" | sed -n 3p)"
  else
  RELEASE_LIB="$RELEASE_TMP/github-releases.js"
  RELEASE_HELPER="$RELEASE_TMP/select-release.js"
  curl -fsSL "$RAW_BASE/lib/github-releases.js" -o "$RELEASE_LIB" || error "Release-Kriterien konnten nicht geladen werden."
  cat > "$RELEASE_HELPER" <<'NODE'
'use strict';
const { fetchReleaseCandidates, resolveTarget } = require(process.argv[2]);
const apiUrl = process.argv[3];
const target = process.argv[4];
if (typeof resolveTarget !== 'function') {
  console.error('Release-Kriterien sind veraltet (keine Plattform-Kategorien).');
  process.exit(3);
}
fetchReleaseCandidates(fetch, apiUrl, target).then(candidates => {
  const candidate = candidates.at(-1);
  if (!candidate) process.exitCode = 2;
  else process.stdout.write(JSON.stringify(candidate));
}).catch(error => {
  console.error(error.message);
  process.exitCode = 1;
});
NODE
  RELEASE_JSON="$(node "$RELEASE_HELPER" "$RELEASE_LIB" "$RELEASES_API_URL" "$RELEASE_TARGET")" || RELEASE_STATUS=$?
  if [ "$RELEASE_STATUS" = "3" ]; then
    error "Die geladenen Release-Kriterien sind veraltet (keine Plattform-Kategorien). Es wurde nichts installiert."
  fi
  if [ "$RELEASE_STATUS" = "0" ]; then
    RELEASE_VERSION="$(node -p 'JSON.parse(process.argv[1]).version' "$RELEASE_JSON")"
    RELEASE_URL="$(node -p 'JSON.parse(process.argv[1]).asset.browserDownloadUrl' "$RELEASE_JSON")"
    RELEASE_ASSET_NAME="$(node -p 'JSON.parse(process.argv[1]).asset.name' "$RELEASE_JSON")"
  fi
  fi
  if [ "$RELEASE_STATUS" != "0" ]; then
    if [ "$RELEASE_STATUS" = "2" ] && [ "$ELECTRON_ARCH" = "x64" ] && [ "$OS" = "Darwin" ]; then
      error "Für Intel-Macs (x64) gibt es noch kein Release. Es wird bewusst kein arm64-Release installiert."
    fi
    RELEASE_OS_LABEL="macOS"
    [ "$OS" = "Linux" ] && RELEASE_OS_LABEL="Linux"
    error "Kein gültiges GitHub-Release für $RELEASE_OS_LABEL $ELECTRON_ARCH gefunden (draft/prerelease, Tag oder Asset fehlen). Es gibt keinen Fallback auf Git-Tags oder andere Architekturen."
  fi
  case "$RELEASE_ASSET_NAME" in ''|*/*|.*) error "Ungültiger Asset-Name im Release. Es wurde nichts installiert." ;; esac
  release_url_allowed "$RELEASE_URL" || error "Die Download-Adresse des Release-Assets muss https sein. Es wurde nichts installiert."
  RELEASE_ZIP="$RELEASE_TMP/$RELEASE_ASSET_NAME"
  RELEASE_STAGE="$RELEASE_TMP/extracted"
  info "Installiere GitHub-Release v$RELEASE_VERSION ($([ "$OS" = "Linux" ] && echo Linux || echo macOS) $ELECTRON_ARCH) …"
  curl -fL --retry 3 --proto "$(release_curl_proto "$RELEASE_URL")" --tlsv1.2 "$RELEASE_URL" -o "$RELEASE_ZIP" || error "Release-Asset konnte nicht geladen werden."
  mkdir -p "$RELEASE_STAGE"
  if [ "$OS" = "Linux" ]; then
    # >>> linux-release-install
    # Entpacktes App-Verzeichnis aus dem tar.gz: Staging neben dem Ziel (rename), Prüfung, dann Austausch
    # mit Rollback. Die bestehende Installation bleibt bei jedem Fehler unberührt.
    mkdir -p "$(dirname "$INSTALL_DIR")"
    LINUX_STAGE="$(mktemp -d "$(dirname "$INSTALL_DIR")/.streaming-hub-stage.XXXXXX")"
    if tar -tzf "$RELEASE_ZIP" 2>/dev/null | grep -Eq '(^/|(^|/)\.\.(/|$))'; then
      error "Release-Asset enthält unsichere Pfade. Es wurde nichts installiert."
    fi
    tar -xzf "$RELEASE_ZIP" -C "$LINUX_STAGE" --no-same-owner || error "Release-Asset ist kein gültiges tar.gz-Archiv."
    LINUX_APP_ROOT=""
    for candidate in "$LINUX_STAGE" "$LINUX_STAGE"/*/; do
      if [ -f "${candidate%/}/streaming-hub" ] && [ -d "${candidate%/}/resources/app" ]; then LINUX_APP_ROOT="${candidate%/}"; break; fi
    done
    [ -n "$LINUX_APP_ROOT" ] || error "Release-Asset enthält kein Linux-App-Verzeichnis (streaming-hub, resources/app)."
    chmod 755 "$LINUX_APP_ROOT/streaming-hub"
    [ -f "$LINUX_APP_ROOT/chrome_crashpad_handler" ] && chmod 755 "$LINUX_APP_ROOT/chrome_crashpad_handler"
    # x86-64-ELF (Magic + e_machine 0x3E), keine Symlinks, Version passt zum Release
    [ "$(head -c 4 "$LINUX_APP_ROOT/streaming-hub" | od -An -c | tr -d ' \n')" = "177ELF" ] || error "Das Release-Asset enthält kein ELF-Programm. Es wurde nichts installiert."
    [ "$(od -An -tx1 -j18 -N2 "$LINUX_APP_ROOT/streaming-hub" | tr -d ' \n')" = "3e00" ] || error "Das Release-Asset enthält kein Programm für x86_64. Es wurde nichts installiert."
    [ -z "$(find "$LINUX_APP_ROOT" -type l -print -quit)" ] || error "Release-Asset enthält unerwartete Symlinks. Es wurde nichts installiert."
    PKG_VERSION="$(node -p 'require(process.argv[1]).version' "$LINUX_APP_ROOT/resources/app/package.json" 2>/dev/null || true)"
    [ "$PKG_VERSION" = "$RELEASE_VERSION" ] || error "Version im Paket ($PKG_VERSION) passt nicht zum Release ($RELEASE_VERSION). Es wurde nichts installiert."
    # ffmpeg/ffprobe liegen fest im Paket; Binaries einer früheren Installation (alter Download) werden nicht übernommen
    LINUX_ROLLBACK="$INSTALL_DIR.install-rollback.$$"
    if [ -e "$INSTALL_DIR" ]; then mv "$INSTALL_DIR" "$LINUX_ROLLBACK" || error "Bestehende Installation konnte nicht gesichert werden."; fi
    if ! mv "$LINUX_APP_ROOT" "$INSTALL_DIR"; then
      [ -e "$LINUX_ROLLBACK" ] && mv "$LINUX_ROLLBACK" "$INSTALL_DIR"
      error "Installation fehlgeschlagen; die bisherige Installation wurde wiederhergestellt."
    fi
    rm -rf "${LINUX_ROLLBACK:-}"
    LINUX_RELEASE=1
    RELEASE_MODE=1
    # <<< linux-release-install
  else
  unzip -q "$RELEASE_ZIP" -d "$RELEASE_STAGE" || error "Release-Asset ist kein gültiges ZIP-Archiv."
  RELEASE_APP="$(find "$RELEASE_STAGE" -type d -name '*.app' -print -quit)"
  [ -n "$RELEASE_APP" ] || error "Release-Asset enthält kein macOS-App-Bundle."
  RELEASE_EXEC_NAME="$(plutil -extract CFBundleExecutable raw -o - "$RELEASE_APP/Contents/Info.plist" 2>/dev/null || true)"
  RELEASE_EXEC="$RELEASE_APP/Contents/MacOS/${RELEASE_EXEC_NAME:-Streaming Hub}"
  macho_matches_arch "$RELEASE_EXEC" "$ELECTRON_ARCH" || error "Das Release-Asset enthält kein Programm für diese Architektur ($ELECTRON_ARCH): $(file -b "$RELEASE_EXEC" 2>/dev/null || echo 'Hauptprogramm nicht lesbar'). Es wurde nichts installiert."

  EVS_PY="${EVS_PYTHON:-$HOME/evs-venv/bin/python3}"
  if [ ! -x "$EVS_PY" ]; then EVS_PY="$(system_python3)"; fi
  if [ -n "$EVS_PY" ] && "$EVS_PY" -c "import castlabs_evs" >/dev/null 2>&1; then
    info "Prüfe EVS/VMP-Signatur des Release-Assets …"
    "$EVS_PY" -m castlabs_evs.vmp verify-pkg "$(dirname "$RELEASE_APP")" || error "EVS-Signaturprüfung des Release-Assets fehlgeschlagen."
  else
    info "Prüfe codesign-Signatur des Release-Assets …"
    codesign --verify --deep --strict "$RELEASE_APP" || error "Keine gültige macOS-Signatur im Release-Asset."
  fi
  # Notarisiertes Release (Developer ID, Team LXXDCD6K7Z): wird unverändert installiert (kein Symlink, kein Neusignieren).
  # Prüfung: Team-Pin, Gatekeeper-Quelle "Notarized Developer ID" (offline dank gestapeltem Ticket) und gestapeltes Ticket.
  RELEASE_DEVID=0
  RELEASE_SIG_INFO="$(codesign -dvv "$RELEASE_APP" 2>&1 || true)"
  if printf '%s\n' "$RELEASE_SIG_INFO" | grep -q '^Authority=Developer ID Application:' \
     && ! printf '%s\n' "$RELEASE_SIG_INFO" | grep -q '^TeamIdentifier=LXXDCD6K7Z$'; then
    error "Das Release-Asset ist mit einem fremden Developer-ID-Team signiert (erwartet: LXXDCD6K7Z). Es wurde nichts installiert."
  fi
  if printf '%s\n' "$RELEASE_SIG_INFO" | grep -q '^Authority=Developer ID Application: .*(LXXDCD6K7Z)'; then
    printf '%s\n' "$RELEASE_SIG_INFO" | grep -q 'flags=0x[0-9a-f]*([^)]*runtime' || error "Im Release-Asset fehlt die Hardened Runtime. Es wurde nichts installiert."
    SPCTL_OUT="$(spctl -a -vv -t exec "$RELEASE_APP" 2>&1)" || error "Gatekeeper lehnt das Developer-ID-Release-Asset ab (nicht notarisiert?). Es wurde nichts installiert."
    printf '%s\n' "$SPCTL_OUT" | grep -q 'source=Notarized Developer ID' || error "Das Release-Asset ist nicht notarisiert. Es wurde nichts installiert."
    if xcode-select -p >/dev/null 2>&1 && xcrun --find stapler >/dev/null 2>&1; then
      xcrun stapler validate "$RELEASE_APP" >/dev/null 2>&1 || error "Das Notarisierungs-Ticket im Release-Asset fehlt oder ist ungültig. Es wurde nichts installiert."
    fi
    RELEASE_DEVID=1
    info "Release-Asset ist mit Developer ID signiert und notarisiert; es wird unverändert installiert."
  fi
  if [ "$RELEASE_DEVID" != "1" ] && [ "${STREAMING_HUB_TEST_BUILD:-0}" != "1" ]; then
    error "Das Release-Asset ist nicht mit Developer ID (Team LXXDCD6K7Z) signiert und notarisiert. Es wurde nichts installiert."
  fi

  # Das Paket ist ein vollständiges Bundle (Programmcode in Contents/Resources/app). Es wird 1:1 an den Installationsort gelegt.
  [ -d "$RELEASE_APP/Contents/Resources/app" ] || error "Release-App enthält kein Contents/Resources/app. Es wurde nichts installiert."
  MAC_APP="$(mac_app_path)"
  mac_app_writable "$(dirname "$MAC_APP")" || error "Für den Ordner $(dirname "$MAC_APP") fehlt die Berechtigung zum Schreiben. Es wurde nichts verändert."
  if mac_legacy_unmigrated "$MAC_APP" "$(mac_user_data_dir)"; then
    error "Auf diesem Mac liegen noch Einstellungen im alten Programmordner. Bitte aktualisiere Streaming Hub zuerst in der App und bestätige den Dialog zum neuen Speicherort (Einstellungen, Update). Es wurde nichts verändert."
  fi
  install_mac_bundle "$RELEASE_APP" "$MAC_APP" || error "Installation abgebrochen; die bestehende Installation bleibt erhalten."
  info "Streaming Hub installiert in $MAC_APP (unverändertes Bundle, Siegel bleibt gültig)."
  MAC_BUNDLE_INSTALLED=1
  RELEASE_MODE=1
  fi
fi

# ------------------------------------------------------------------
# npm-Abhängigkeiten und Build (nur Git-Quellmodus; Releases sind bereits gebaut)
# ------------------------------------------------------------------
if [ "$RELEASE_MODE" = "0" ]; then
  info "Installiere npm-Abhängigkeiten …"
  cd "$INSTALL_DIR"

  npm install --include=dev --ignore-scripts

  ELECTRON_DIR="node_modules/electron"
  DIST_DIR="$ELECTRON_DIR/dist"
  PATH_FILE="$ELECTRON_DIR/path.txt"
  if [ "$OS" = "Darwin" ]; then
    ELECTRON_EXECUTABLE="Electron.app/Contents/MacOS/Electron"
  else
    ELECTRON_EXECUTABLE="electron"
  fi

  if [ ! -f "$DIST_DIR/$ELECTRON_EXECUTABLE" ]; then
    info "Lade Electron-Binary (Castlabs, $ELECTRON_PLATFORM/$ELECTRON_ARCH) …"
    ZIP_PATH=$(node -e "
      const { downloadArtifact } = require('@electron/get');
      downloadArtifact({
        version: require('./$ELECTRON_DIR/package').version,
        artifactName: 'electron',
        mirrorOptions: { mirror: 'https://github.com/castlabs/electron-releases/releases/download/' },
        platform: '$ELECTRON_PLATFORM',
        arch: '$ELECTRON_ARCH'
      }).then(p => console.log(p));
    ") || true

    if [ -n "$ZIP_PATH" ] && [ -f "$ZIP_PATH" ]; then
      info "Extrahiere Electron-Binary …"
      mkdir -p "$DIST_DIR"
      if [ "$OS" = "Darwin" ]; then
        tar -xkf "$ZIP_PATH" -C "$DIST_DIR"
      else
        unzip -qo "$ZIP_PATH" -d "$DIST_DIR"
      fi
      printf "%s" "$ELECTRON_EXECUTABLE" > "$PATH_FILE"
      chmod +x "$DIST_DIR/$ELECTRON_EXECUTABLE" 2>/dev/null || true
      info "Electron-Binary bereit ($ZIP_PATH)"
    else
      error "Electron-Binary konnte nicht geladen werden.
  Siehe Fehlerausgabe oben. Mögliche Ursachen:
  - Keine Internetverbindung
  - Castlabs-Mirror nicht erreichbar (https://github.com/castlabs/electron-releases)
  - Netzwerk oder Zertifikate prüfen"
    fi
  fi

  info "Baue Laufzeitdateien …"
  npm run build:all

  # ------------------------------------------------------------------
  # ffmpeg/ffprobe (Aufnahme-Feature)
  # ------------------------------------------------------------------
  info "Baue ffmpeg/ffprobe aus dem Quelltext (gepinnte Version, LGPL) …"
  (cd "$INSTALL_DIR" && npm run ffmpeg:dev) || error "ffmpeg-Build fehlgeschlagen.

  Die Aufnahme-Funktion benötigt ffmpeg/ffprobe im App-Verzeichnis
  ($INSTALL_DIR/bin/). Der Build braucht eine C-Toolchain (macOS: Xcode Command Line
  Tools und nasm; Linux: gcc, make, perl, nasm, pkg-config). Ursache siehe Ausgabe oben.
  Besser: den Installer ohne --source=git verwenden, das Release-Paket bringt ffmpeg mit."
fi

# ------------------------------------------------------------------
# Desktop-Eintrag
# ------------------------------------------------------------------
LAUNCHER="$INSTALL_DIR/start.sh"
DESKTOP_ICON="$INSTALL_DIR/assets/icon.svg"
if [ "$LINUX_RELEASE" = "1" ]; then
  LAUNCHER="$INSTALL_DIR/streaming-hub"
  DESKTOP_ICON="$INSTALL_DIR/resources/app/assets/icon.svg"
fi
if [ "${MAC_BUNDLE_INSTALLED:-0}" = "1" ]; then
  LAUNCHER="$MAC_APP/Contents/MacOS/Streaming Hub"
fi
if [ "$OS" = "Linux" ]; then
  DESKTOP_FILE="$HOME/.local/share/applications/streaming-hub.desktop"
  mkdir -p "$(dirname "$DESKTOP_FILE")"

  cat > "$DESKTOP_FILE" << EOF
[Desktop Entry]
Name=Streaming Hub
Comment=Zentrale Streaming-Anwendung mit Widevine-DRM
Exec=$LAUNCHER
Icon=$DESKTOP_ICON
Terminal=false
Type=Application
Categories=AudioVideo;Network;
StartupWMClass=Streaming Hub
MimeType=x-scheme-handler/streaming-hub;
EOF

  if command -v update-desktop-database &>/dev/null; then
    update-desktop-database "$HOME/.local/share/applications/" &>/dev/null || true
  fi
  info "Desktop-Eintrag: $DESKTOP_FILE"
elif [ "${MAC_BUNDLE_INSTALLED:-0}" = "0" ]; then
  # macOS im Quellmodus (--source=git): Wrapper um das Electron-Binary, Resources/app zeigt auf das Checkout (nur Entwicklung).
  APP_BUNDLE="$HOME/Applications/Streaming Hub.app"
  APP_RESOURCES="$APP_BUNDLE/Contents/Resources"
  APP_VERSION=$(node -p "require('./package.json').version")
  mkdir -p "$HOME/Applications"
  APP_BUNDLE_STAGE="$HOME/Applications/.Streaming Hub.app.stage.$$"
  rm -rf "$APP_BUNDLE_STAGE"
  ditto "$DIST_DIR/Electron.app" "$APP_BUNDLE_STAGE"
  APP_LINK_TARGET="$INSTALL_DIR"
  APP_STAGE_RESOURCES="$APP_BUNDLE_STAGE/Contents/Resources"
  APP_STAGE_PLIST="$APP_BUNDLE_STAGE/Contents/Info.plist"
  plutil -replace CFBundleName -string "Streaming Hub" "$APP_STAGE_PLIST"
  plutil -replace CFBundleDisplayName -string "Streaming Hub" "$APP_STAGE_PLIST"
  plutil -replace CFBundleIdentifier -string "com.streaming-hub.app" "$APP_STAGE_PLIST"
  plutil -replace CFBundleVersion -string "$APP_VERSION" "$APP_STAGE_PLIST"
  plutil -replace CFBundleShortVersionString -string "$APP_VERSION" "$APP_STAGE_PLIST"
  plutil -replace LSApplicationCategoryType -string "public.app-category.video" "$APP_STAGE_PLIST"
  rm -rf "$APP_STAGE_RESOURCES/app"
  ln -s "$APP_LINK_TARGET" "$APP_STAGE_RESOURCES/app"
  # Icon-Konsistenz: CFBundleIconFile darf nur auf eine existierende Datei in
  # Resources zeigen. Die Logik (Quelle assets/icon.icns aus dem Install-Staging,
  # Fallback auf Builder-.icns, Pointer-Garantie) liegt testbar in
  # scripts/stage-mac-icon.js (Regressionstest: tests/mac-icon-consistency.test.js).
  # Wichtig: RELEASE_INSTALL_STAGE als Quelle — nicht $APP_LINK_TARGET/$INSTALL_DIR,
  # das wird erst NACH dem Signieren ersetzt (Regression aus v0.5.18, e5def7a).
  ICON_FILE="$(plutil -extract CFBundleIconFile raw -o - "$APP_STAGE_PLIST" 2>/dev/null || true)"
  ICON_FILE="${ICON_FILE%.icns}.icns"
  MAC_ICON_SCRIPT="$(pwd)/scripts/stage-mac-icon.js"
  [ -f "$MAC_ICON_SCRIPT" ] || MAC_ICON_SCRIPT="$INSTALL_DIR/scripts/stage-mac-icon.js"
  [ -f "$MAC_ICON_SCRIPT" ] || error "scripts/stage-mac-icon.js fehlt (erwartet: $MAC_ICON_SCRIPT); Installation abgebrochen, bestehende Installation bleibt erhalten."
  if ! node "$MAC_ICON_SCRIPT" "$APP_BUNDLE_STAGE" "$APP_LINK_TARGET"; then
    error "App-Icon konnte nicht konsistent ins Bundle gestagt werden; bestehende Installation bleibt erhalten."
  fi

  # ------------------------------------------------------------------
  # EVS/VMP-Signierung — die castlabs-Widevine-CDM registriert sich nur
  # in Bundles mit gültiger EVS-"streaming"-Signatur. Ohne sie: Netflix
  # E100, Disney+-Fehler 83, Prime 403 (CDM init fail).
  # Die Prüfung läuft auf dem vollständig veränderten Staging-Bundle,
  # bevor INSTALL_DIR oder das bestehende Finder-Bundle ersetzt werden.
  # ------------------------------------------------------------------
  EVS_PY="${EVS_PYTHON:-$HOME/evs-venv/bin/python3}"
  if [ ! -x "$EVS_PY" ]; then
    EVS_PY="$(system_python3)"
  fi
  if [ -n "$EVS_PY" ] && "$EVS_PY" -c "import castlabs_evs" >/dev/null 2>&1; then
    info "EVS/VMP-Signierung des App-Bundles (Widevine) …"
    EVS_STAGE="$(mktemp -d "${TMPDIR:-/tmp}/streaming-hub-evs.XXXXXX")"
    ln -sfn "$APP_BUNDLE_STAGE" "$EVS_STAGE/Streaming Hub.app"
    if ! "$EVS_PY" -m castlabs_evs.vmp sign-pkg "$EVS_STAGE"; then
      rm -rf "$EVS_STAGE"
      error "EVS sign-pkg fehlgeschlagen — Installation abgebrochen; bestehende Installation bleibt erhalten."
    fi
    if ! "$EVS_PY" -m castlabs_evs.vmp verify-pkg "$EVS_STAGE"; then
      rm -rf "$EVS_STAGE"
      error "EVS verify-pkg fehlgeschlagen — Installation abgebrochen; bestehende Installation bleibt erhalten."
    fi
    rm -rf "$EVS_STAGE"
    info "EVS-Signatur gültig (verify-pkg: streaming)."
  else
    warn "EVS (castlabs_evs) nicht verfügbar — DRM-Dienste (Netflix, Disney+, Prime Video) können eingeschränkt sein (Widevine benötigt EVS-Signatur)."
    if ! command -v codesign >/dev/null 2>&1; then
      error "Installation abgebrochen: weder castlabs-evs noch codesign verfügbar; bestehende Installation bleibt erhalten."
    fi
    # Die obigen Änderungen (Info.plist, Resources/app-Symlink, Icon) brechen das
    # Siegel des Release-Bundles. Wie die Release-Pipeline (afterPack-Hook)
    # daher ad-hoc neu signieren und erst danach verifizieren. Ohne --strict, da
    # Resources/app bewusst auf das Installationsverzeichnis außerhalb des Bundles
    # zeigt (--strict lehnt solche Symlinks ab; EVS verify-pkg tut das nicht).
    info "Signiere App-Bundle ad-hoc neu (codesign) …"
    if ! codesign --force --deep --sign - "$APP_BUNDLE_STAGE"; then
      error "Installation abgebrochen: ad-hoc codesign fehlgeschlagen; bestehende Installation bleibt erhalten."
    fi
    if ! codesign --verify --deep "$APP_BUNDLE_STAGE"; then
      error "Installation abgebrochen: finale codesign-Signatur ungültig; bestehende Installation bleibt erhalten."
    fi
    info "codesign-Signatur gültig."
  fi

  # Erst nach erfolgreicher Prüfung wird der Wrapper ersetzt. Bis hierhin wurde die bestehende Installation nicht verändert.
  rm -rf "$APP_BUNDLE"
  mv "$APP_BUNDLE_STAGE" "$APP_BUNDLE"
  APP_BUNDLE_STAGE=""
  APP_RESOURCES="$APP_BUNDLE/Contents/Resources"
fi

# ------------------------------------------------------------------
# PATH-Symlink
# ------------------------------------------------------------------
mkdir -p "$HOME/.local/bin"
SYMLINK="$HOME/.local/bin/streaming-hub"
if [ -L "$SYMLINK" ] && [ "$(readlink "$SYMLINK")" != "$LAUNCHER" ]; then
  rm "$SYMLINK"
fi
ln -sf "$LAUNCHER" "$SYMLINK"

if [[ ":$PATH:" != *":$HOME/.local/bin:"* ]]; then
  warn "$HOME/.local/bin ist nicht im PATH."
  warn '  Für die aktuelle Sitzung: export PATH="$HOME/.local/bin:$PATH"'
  if [ "$OS" = "Darwin" ]; then
    warn '  Für dauerhafte Einrichtung: echo '\''export PATH="$HOME/.local/bin:$PATH"'\'' >> ~/.zshrc'
  else
    warn '  Für dauerhafte Einrichtung: echo '\''export PATH="$HOME/.local/bin:$PATH"'\'' >> ~/.bashrc'
  fi
fi

# ------------------------------------------------------------------
# Fertig
# ------------------------------------------------------------------
echo ""
header "Installation abgeschlossen!"
echo ""
if [ "$LINUX_RELEASE" = "1" ]; then
  # Chromium-Sandbox: AppArmor-Einschränkung (Ubuntu 24.04+) per Profil, Kernel-Sperre (Debian) nur per SUID.
  if userns_clone_disabled; then
    suid_hint "$INSTALL_DIR/streaming-hub"
  elif userns_apparmor_restricted; then
    setup_apparmor_profile "$INSTALL_DIR/streaming-hub" || true
  fi
fi
if [ "${MAC_BUNDLE_INSTALLED:-0}" = "1" ]; then
  info "Streaming Hub ist installiert in:  $MAC_APP"
else
  info "Streaming Hub ist installiert in:  $INSTALL_DIR"
fi
info "Starten mit:                      streaming-hub"
if [ "${MAC_BUNDLE_INSTALLED:-0}" = "1" ]; then
  info "Oder über:                        $MAC_APP"
elif [ "$OS" = "Darwin" ]; then
  info "Oder über:                        $HOME/Applications/Streaming Hub.app"
else
  info "Oder über das Anwendungsmenü:     Streaming Hub"
fi
echo ""
