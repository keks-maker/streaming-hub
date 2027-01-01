# Streaming Hub Installer fuer Windows (x64)
# =========================================
# Installiert oder aktualisiert Streaming Hub fuer den aktuellen Benutzer (ohne Administratorrechte).
#
# Aufruf (PowerShell 5.1 oder 7):
#   irm https://raw.githubusercontent.com/keks-maker/streaming-hub/main/install.ps1 | iex
# Mit Optionen:
#   & ([scriptblock]::Create((irm https://raw.githubusercontent.com/keks-maker/streaming-hub/main/install.ps1))) -Force
#
# Optionen:
#   -Version X.Y.Z    bestimmte Version statt der neuesten
#   -AllowDowngrade   erlaubt mit -Version eine aeltere Version als die installierte
#   -Force            beendet die laufende App (nur Prozesse aus dem Installationsordner) und installiert dieselbe Version neu (Reparatur)
#   -InstallDir PFAD  anderer Installationsordner (Standard: %LOCALAPPDATA%\Programs\Streaming Hub)
#   -NoShortcut       keine Startmenue-Verknuepfung anlegen
#   -NoRegistry       keinen Eintrag unter "Apps und Features" (HKCU) anlegen
#
# Vertrauen: Das Paket wird nur von github.com/keks-maker/streaming-hub/releases/download/ geladen. Das Release muss eine
# SHA-256-Pruefsumme (asset.digest) und die gleiche Groesse nennen; ohne beides wird nicht installiert. Danach werden
# ZIP-Pfade, Version, EXE (x64) und Pflichtdateien geprueft, der Tausch laeuft mit Rollback.
# Die Marke "X.Y.Z unbestaetigt" (Update aus der App, neue Version noch nie gestartet) gilt als ungeprueft: Gibt es den Rollback,
# wird er zuerst zurueckgeholt und nie vorher geloescht. Ein Mutex je Zielordner verhindert parallele Laeufe.
# Grenze: kein Schutz gegen ein uebernommenes GitHub-Konto.
# Kodierung: Diese Datei bleibt reines ASCII (kein BOM, keine Umlaute), weil "irm | iex" eine Datei mit BOM nicht ausfuehrt.
# uninstall.ps1 laeuft nur per -File und ist deshalb UTF-8 mit BOM (Windows PowerShell 5.1 liest sonst falsch).
# uninstall.ps1 kommt aus dem geprueften Paket (resources\app\uninstall.ps1), nicht aus einem getrennten Download.
param(
  [string]$Version = '',
  [switch]$AllowDowngrade,
  [switch]$Force,
  [string]$InstallDir = '',
  [switch]$NoShortcut,
  [switch]$NoRegistry
)

function Invoke-StreamingHubInstall {
  param(
    [string]$Version,
    [bool]$AllowDowngrade,
    [bool]$Force,
    [string]$InstallDir,
    [bool]$NoShortcut,
    [bool]$NoRegistry,
    [hashtable]$Lock
  )
  $ErrorActionPreference = 'Stop'
  $ProgressPreference = 'SilentlyContinue'
  try { [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12 } catch { }

  $ApiUrl = 'https://api.github.com/repos/keks-maker/streaming-hub/releases'
  $DownloadPrefix = 'https://github.com/keks-maker/streaming-hub/releases/download/'
  $ExeName = 'Streaming Hub.exe'
  $MarkName = '.install-verified'
  $RegKey = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\StreamingHub'
  $LocalHttp = '^http://127\.0\.0\.1:\d{1,5}(/|$)'

  # Testschalter wirken nur mit STREAMING_HUB_INSTALL_TEST=1 und nur fuer http://127.0.0.1:<Port>/
  $testMode = ($env:STREAMING_HUB_INSTALL_TEST -eq '1')
  $tries = 10
  if ($testMode) {
    foreach ($name in 'STREAMING_HUB_RELEASES_API_URL') {
      $value = [Environment]::GetEnvironmentVariable($name)
      if ($value -and $value -notmatch $LocalHttp) { throw "Testschalter $name erlaubt nur http://127.0.0.1:<Port>/." }
    }
    if ($env:STREAMING_HUB_RELEASES_API_URL) { $ApiUrl = $env:STREAMING_HUB_RELEASES_API_URL }
    if ($env:STREAMING_HUB_INSTALL_TRIES -match '^\d{1,2}$') { $tries = [int]$env:STREAMING_HUB_INSTALL_TRIES }
  }

  function Write-Step([string]$Text) { Write-Host ('-> ' + $Text) -ForegroundColor Green }
  function Write-Warn([string]$Text) { Write-Host ('Warnung: ' + $Text) -ForegroundColor Yellow }

  if ($env:OS -ne 'Windows_NT') { throw 'Dieses Skript installiert Streaming Hub nur unter Windows. Fuer macOS und Linux gibt es install.sh.' }
  if (-not [Environment]::Is64BitOperatingSystem) { throw 'Streaming Hub gibt es nur fuer 64-Bit-Windows (x64).' }
  if ($Version -and $Version -notmatch '^\d+\.\d+\.\d+$') { throw "Ungueltige Version '$Version' (erwartet X.Y.Z)." }

  # ---- Pfade ---------------------------------------------------------------------------------------------------------
  if (-not $InstallDir) {
    if (-not $env:LOCALAPPDATA) { throw 'LOCALAPPDATA ist nicht gesetzt.' }
    $InstallDir = Join-Path $env:LOCALAPPDATA 'Programs\Streaming Hub'
  }
  if (-not [System.IO.Path]::IsPathRooted($InstallDir) -or $InstallDir.StartsWith('\\')) { throw "Der Installationsordner muss ein lokaler absoluter Pfad sein: $InstallDir" }
  $dest = [System.IO.Path]::GetFullPath($InstallDir).TrimEnd('\')
  $parent = [System.IO.Path]::GetDirectoryName($dest)
  $leaf = [System.IO.Path]::GetFileName($dest)
  if (-not $parent -or -not $leaf) { throw "Ungueltiger Installationsordner: $InstallDir" }
  $rollback = Join-Path $parent ".$leaf.rollback"
  $stage = Join-Path $parent ".$leaf.update-$PID"
  $work = Join-Path $parent ".$leaf.download-$PID"
  $setupDir = Join-Path $parent ".$leaf.setup"
  # Solange diese Datei die ID eines lebenden Prozesses nennt, laesst die App Marke und Rollback in Ruhe.
  $installing = Join-Path $parent ".$leaf.installing"

  # ---- Hilfsfunktionen -----------------------------------------------------------------------------------------------
  # Prozesse aus dem Installationsordner. Get-Process statt WMI (Win32_Process braucht auf manchen PCs rund 30 s); WMI nur als
  # Rueckfall, wenn Get-Process selbst scheitert. Ist .Path leer (kein Zugriff), wird MainModule geschuetzt geprueft.
  function Get-InstallProcesses {
    $prefix = $dest + '\'
    $all = $null
    try { $all = @(Get-Process -ErrorAction Stop) } catch { $all = $null }
    if ($null -ne $all) {
      $found = @()
      foreach ($p in $all) {
        $path = $null
        try { $path = $p.Path } catch { }
        if (-not $path) { try { $path = $p.MainModule.FileName } catch { } }
        if ($path -and $path.StartsWith($prefix, [System.StringComparison]::OrdinalIgnoreCase)) { $found += [pscustomobject]@{ ProcessId = $p.Id } }
      }
      return @($found)
    }
    @(Get-CimInstance -ClassName Win32_Process | Where-Object { $_.ExecutablePath -and $_.ExecutablePath.StartsWith($prefix, [System.StringComparison]::OrdinalIgnoreCase) })
  }

  function Stop-InstallProcesses {
    $procs = @(Get-InstallProcesses)
    if (-not $procs.Count) { return }
    if (-not $Force) { throw 'Streaming Hub laeuft noch. Bitte die App beenden (auch im Infobereich der Taskleiste) oder das Skript mit -Force starten.' }
    Write-Step 'Beende laufende Streaming-Hub-Prozesse (-Force)'
    foreach ($p in $procs) { try { Stop-Process -Id $p.ProcessId -Force -ErrorAction Stop } catch { } }
    for ($i = 0; $i -lt 15; $i++) {
      if (-not @(Get-InstallProcesses).Count) { return }
      Start-Sleep -Seconds 1
    }
    throw 'Streaming Hub liess sich nicht beenden.'
  }

  # Sperre: Geloescht wird nur unterhalb ausdruecklich uebergebener Wurzeln (hier immer der Ordner ueber dem Installationsordner).
  # Ziel und Wurzel werden vorher aufgeloest (".." und Junctions/Symlinks). Im Testmodus muss alles unter der Sandbox-Wurzel
  # liegen (STREAMING_HUB_TEST_SANDBOX oder Temp-Ordner), und die Sandbox darf weder das echte Profil noch %APPDATA% /
  # %LOCALAPPDATA% sein oder enthalten (nach den Windows-Ordnern gefragt, nicht nach den Umgebungsvariablen).
  function Get-RealPath([string]$Path) {
    $full = [System.IO.Path]::GetFullPath($Path)
    for ($round = 0; $round -lt 32; $round++) {
      $root = [System.IO.Path]::GetPathRoot($full)
      $parts = @($full.Substring($root.Length).Split('\') | Where-Object { $_ })
      $cur = $root
      $moved = $false
      for ($i = 0; $i -lt $parts.Count; $i++) {
        $next = Join-Path $cur $parts[$i]
        $target = $null
        if (Test-Path -LiteralPath $next) {
          $item = Get-Item -LiteralPath $next -Force
          if ($item.Attributes -band [System.IO.FileAttributes]::ReparsePoint) { $target = @($item.Target)[0] }
        }
        if ($target) {
          $target = [string]$target
          if ($target.StartsWith('\??\')) { $target = $target.Substring(4) }
          if (-not [System.IO.Path]::IsPathRooted($target)) { $target = Join-Path $cur $target }
          if ($i + 1 -lt $parts.Count) { $target = Join-Path $target ($parts[($i + 1)..($parts.Count - 1)] -join '\') }
          $full = [System.IO.Path]::GetFullPath($target)
          $moved = $true
          break
        }
        $cur = $next
      }
      if (-not $moved) { return $full.TrimEnd('\') }
    }
    throw "Pfad liess sich nicht aufloesen (zu viele Verknuepfungen): $Path"
  }
  function Test-IsBelow([string]$Path, [string]$Root) { $Path.StartsWith($Root.TrimEnd('\') + '\', [System.StringComparison]::OrdinalIgnoreCase) }

  $sandbox = $null
  if ($testMode) {
    $sb = $env:STREAMING_HUB_TEST_SANDBOX
    if (-not $sb) { $sb = [System.IO.Path]::GetTempPath() }
    if (-not [System.IO.Path]::IsPathRooted($sb) -or $sb.StartsWith('\\')) { throw "Testmodus: Die Sandbox-Wurzel muss ein lokaler absoluter Pfad sein: $sb" }
    $sandbox = Get-RealPath $sb
    if ($sandbox.Length -le 3) { throw "Testmodus: Die Sandbox-Wurzel darf kein Laufwerk sein: $sandbox" }
    foreach ($kind in 'UserProfile', 'ApplicationData', 'LocalApplicationData') {
      $realDir = [Environment]::GetFolderPath($kind)
      if (-not $realDir) { continue }
      $realDir = Get-RealPath $realDir
      if ($sandbox -ieq $realDir -or (Test-IsBelow $sandbox $realDir) -or (Test-IsBelow $realDir $sandbox)) {
        throw "Testmodus: Die Sandbox-Wurzel $sandbox liegt im echten Profil ($realDir) oder enthaelt es. Es wird nichts geloescht. TEMP/TMP oder STREAMING_HUB_TEST_SANDBOX auf einen Ordner ausserhalb des Profils setzen."
      }
    }
  }
  function Assert-DeleteAllowed([string]$Path, [string[]]$Roots) {
    $real = Get-RealPath $Path
    $allowed = $false
    foreach ($r in $Roots) {
      $rr = Get-RealPath $r
      if ($testMode -and -not ($rr -ieq $sandbox -or (Test-IsBelow $rr $sandbox))) { throw "Testmodus: Die Wurzel $rr liegt ausserhalb der Sandbox $sandbox. Es wird nichts geloescht." }
      if (Test-IsBelow $real $rr) { $allowed = $true }
    }
    if (-not $allowed) { throw "Das Ziel $Path (aufgeloest: $real) liegt nicht unterhalb der erlaubten Wurzel ($($Roots -join '; ')). Es wird nichts geloescht." }
    if ($testMode -and -not (Test-IsBelow $real $sandbox)) { throw "Testmodus: Das Ziel $real liegt ausserhalb der Sandbox $sandbox. Es wird nichts geloescht." }
  }
  # Im Testmodus vor dem ersten Schritt pruefen: Installationsordner und Elternordner muessen in der Sandbox liegen.
  if ($testMode) { Assert-DeleteAllowed $dest @($parent) }

  function Remove-Tree([string]$Path, [string[]]$Roots) {
    Assert-DeleteAllowed $Path $Roots
    for ($i = 1; $i -le 5; $i++) {
      if (-not (Test-Path -LiteralPath $Path)) { return }
      try { Remove-Item -LiteralPath $Path -Recurse -Force -ErrorAction Stop; return } catch { if ($i -eq 5) { throw }; Start-Sleep -Seconds 1 }
    }
  }

  function Move-Dir([string]$From, [string]$To) {
    for ($i = 1; $i -le $tries; $i++) {
      try { [System.IO.Directory]::Move($From, $To); return } catch {
        if ($i -eq $tries) { throw "Ordner liess sich nicht umbenennen (Datei gesperrt?): $From -> $To ($($_.Exception.Message))" }
        Start-Sleep -Seconds 1
      }
    }
  }

  function Get-FileTree([string]$Root) {
    $rootFull = [System.IO.Path]::GetFullPath($Root).TrimEnd('\') + '\'
    foreach ($item in (Get-ChildItem -LiteralPath $Root -Recurse -Force)) {
      if ($item.Attributes -band [System.IO.FileAttributes]::ReparsePoint) { throw "Verknuepfung (Reparse-Punkt) im Paket: $($item.FullName.Substring($rootFull.Length))" }
      if (-not $item.PSIsContainer) { [pscustomobject]@{ Rel = $item.FullName.Substring($rootFull.Length).Replace('\', '/'); Full = $item.FullName; Size = $item.Length } }
    }
  }

  function Get-Manifest([string]$Root) {
    $manifest = @{}
    foreach ($f in @(Get-FileTree $Root)) {
      $manifest[$f.Rel] = '{0}:{1}' -f $f.Size, (Get-FileHash -LiteralPath $f.Full -Algorithm SHA256).Hash
    }
    $manifest
  }

  function Compare-Manifest($Expected, [string]$Root) {
    $actual = Get-Manifest $Root
    $diff = @()
    foreach ($k in $Expected.Keys) { if (-not $actual.ContainsKey($k)) { $diff += "fehlt: $k" } elseif ($actual[$k] -ne $Expected[$k]) { $diff += "abweichend: $k" } }
    foreach ($k in $actual.Keys) { if (-not $Expected.ContainsKey($k)) { $diff += "zusaetzlich: $k" } }
    $diff
  }

  function Get-PackageVersion([string]$Root) {
    $file = Join-Path $Root 'resources\app\package.json'
    if (-not (Test-Path -LiteralPath $file -PathType Leaf)) { return $null }
    try {
      $v = (Get-Content -LiteralPath $file -Raw -Encoding UTF8 | ConvertFrom-Json).version
      if ($v -match '^\d+\.\d+\.\d+$') { return $v }
    } catch { }
    $null
  }

  # Version fuer die Downgrade-Sperre bei ungeprueftem eigenem Ordner: wie Get-PackageVersion, aber eine Vorabversion X.Y.Z-... zaehlt als X.Y.Z.
  function Get-LooseVersion([string]$Root) {
    $file = Join-Path $Root 'resources\app\package.json'
    if (-not (Test-Path -LiteralPath $file -PathType Leaf)) { return $null }
    try {
      $v = (Get-Content -LiteralPath $file -Raw -Encoding UTF8 | ConvertFrom-Json).version
      if ($v -is [string] -and $v -match '^(\d+\.\d+\.\d+)(-[0-9A-Za-z.-]+)?(\+[0-9A-Za-z.-]+)?$') { return $Matches[1] }
    } catch { }
    $null
  }

  # Brauchbar ist nur eine Installation mit Marke: Die Marke steht erst nach bestandener Manifest-Pruefung im Zielordner und
  # nennt die Version. Eine blosse package.json reicht nicht (sie kann von einer durchgefallenen Kopie stammen).
  function Get-VerifiedVersion([string]$Root) {
    $v = Get-PackageVersion $Root
    if (-not $v) { return $null }
    try { if ((Get-Content -LiteralPath (Join-Path $Root $MarkName) -Raw -Encoding UTF8).Trim() -ceq $v) { return $v } } catch { }
    $null
  }

  # Marke atomar schreiben: Temporaerdatei im selben Ordner, Inhalt auf den Datentraeger, dann umbenennen. Nie eine halbe Marke.
  function Write-MarkAtomic([string]$Dir, [string]$Text) {
    $tmp = Join-Path $Dir ($MarkName + '.tmp-' + $PID)
    $bytes = [System.Text.Encoding]::UTF8.GetBytes($Text)
    $fs = [System.IO.File]::Open($tmp, 'CreateNew', 'Write', 'None')
    try { $fs.Write($bytes, 0, $bytes.Length); $fs.Flush($true) } finally { $fs.Dispose() }
    if ($testMode -and $env:STREAMING_HUB_INSTALL_TEST_ABORT -eq 'mark-temp') { [Environment]::Exit(3) }
    [System.IO.File]::Move($tmp, (Join-Path $Dir $MarkName))
  }

  function Read-Exact($Stream, [int]$Count) {
    $buf = New-Object byte[] $Count
    $got = 0
    while ($got -lt $Count) {
      $n = $Stream.Read($buf, $got, $Count - $got)
      if ($n -le 0) { throw 'ZIP ist abgeschnitten.' }
      $got += $n
    }
    , $buf
  }

  function Get-UnsafeZipName([string]$Name) {
    $rel = if ($Name.EndsWith('/')) { $Name.Substring(0, $Name.Length - 1) } else { $Name }
    if (-not $rel) { return 'leerer Name' }
    if ($rel.Contains('\')) { return 'Rueckwaerts-Schraegstrich' }
    if ($rel.StartsWith('/') -or $rel -match '^[a-zA-Z]:') { return 'absoluter Pfad' }
    foreach ($part in $rel.Split('/')) {
      if ($part -eq '' -or $part -eq '.' -or $part -eq '..') { return 'unzulaessiger Pfadteil' }
      if ($part -match '[\x00-\x1f<>:"|?*]') { return 'unter Windows verbotenes Zeichen' }
      if ($part -match '[. ]$') { return 'Punkt oder Leerzeichen am Ende' }
      if ($part -match '^(?i:con|prn|aux|nul|conin\$|conout\$|com[0-9\u00b9\u00b2\u00b3]|lpt[0-9\u00b9\u00b2\u00b3])(\.|$)') { return 'reservierter Geraetename' }
    }
    $null
  }

  # Liest das zentrale ZIP-Verzeichnis und vergleicht die Namen mit den lokalen Koepfen (ohne Zip64).
  function Read-ZipEntries([string]$Path) {
    $fs = [System.IO.File]::Open($Path, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::Read)
    try {
      $len = $fs.Length
      if ($len -lt 22) { throw 'kein ZIP-Archiv' }
      $tailLen = [int][Math]::Min($len, 22 + 65535)
      $fs.Position = $len - $tailLen
      $tail = Read-Exact $fs $tailLen
      $end = -1
      for ($i = $tailLen - 22; $i -ge 0; $i--) {
        if ($tail[$i] -eq 0x50 -and $tail[$i + 1] -eq 0x4B -and $tail[$i + 2] -eq 5 -and $tail[$i + 3] -eq 6) { $end = $i; break }
      }
      if ($end -lt 0) { throw 'kein ZIP-Archiv (Ende-Verzeichnis fehlt)' }
      $count = [int][BitConverter]::ToUInt16($tail, $end + 10)
      $cdSize = [int64][BitConverter]::ToUInt32($tail, $end + 12)
      $cdOff = [int64][BitConverter]::ToUInt32($tail, $end + 16)
      if ($count -eq 0xFFFF -or $cdOff -eq 0xFFFFFFFF) { throw 'Zip64 wird nicht unterstuetzt' }
      if ($cdSize -gt 16MB -or $cdOff + $cdSize -gt $len) { throw 'ZIP-Verzeichnis unplausibel' }
      $fs.Position = $cdOff
      $cd = Read-Exact $fs ([int]$cdSize)
      $utf8 = New-Object System.Text.UTF8Encoding($false)
      $entries = @()
      $at = 0
      for ($n = 0; $n -lt $count; $n++) {
        if ($at + 46 -gt $cd.Length -or [BitConverter]::ToUInt32($cd, $at) -ne 0x02014B50) { throw 'ZIP-Verzeichnis beschaedigt' }
        $nameLen = [int][BitConverter]::ToUInt16($cd, $at + 28)
        $extraLen = [int][BitConverter]::ToUInt16($cd, $at + 30)
        $commentLen = [int][BitConverter]::ToUInt16($cd, $at + 32)
        if ($at + 46 + $nameLen -gt $cd.Length) { throw 'ZIP-Verzeichnis beschaedigt' }
        $host_ = [int]($cd[$at + 5])
        $mode = [int]([BitConverter]::ToUInt32($cd, $at + 38) -shr 16)
        $entry = [pscustomobject]@{
          Name = $utf8.GetString($cd, $at + 46, $nameLen)
          Flags = [int][BitConverter]::ToUInt16($cd, $at + 8)
          Method = [int][BitConverter]::ToUInt16($cd, $at + 10)
          Size = [int64][BitConverter]::ToUInt32($cd, $at + 24)
          Offset = [int64][BitConverter]::ToUInt32($cd, $at + 42)
          Symlink = ($host_ -eq 3 -and ($mode -band 0xF000) -eq 0xA000)
          LocalName = $null
        }
        if ($entry.Offset + 30 -le $len) {
          $fs.Position = $entry.Offset
          $head = Read-Exact $fs 30
          if ([BitConverter]::ToUInt32($head, 0) -eq 0x04034B50) {
            $ln = [int][BitConverter]::ToUInt16($head, 26)
            $entry.LocalName = $utf8.GetString((Read-Exact $fs $ln))
          }
        }
        $entries += $entry
        $at += 46 + $nameLen + $extraLen + $commentLen
      }
      $entries
    } finally { $fs.Dispose() }
  }

  function Test-ZipEntries($Entries) {
    $errors = @()
    $seen = @{}
    $total = [int64]0
    foreach ($e in $Entries) {
      $bad = Get-UnsafeZipName $e.Name
      if ($bad) { $errors += "ZIP-Eintrag '$($e.Name)': $bad" }
      if ($e.LocalName -cne $e.Name) { $errors += "ZIP-Eintrag '$($e.Name)': lokaler Kopf passt nicht" }
      if ($e.Symlink) { $errors += "ZIP-Eintrag '$($e.Name)': Symlink" }
      if ($e.Flags -band 1) { $errors += "ZIP-Eintrag '$($e.Name)': verschluesselt" }
      if ($e.Method -ne 0 -and $e.Method -ne 8) { $errors += "ZIP-Eintrag '$($e.Name)': Kompressionsverfahren $($e.Method)" }
      $key = $e.Name.TrimEnd('/').ToLowerInvariant()
      if ($seen.ContainsKey($key)) { $errors += "ZIP-Eintrag '$($e.Name)': doppelt" }
      $seen[$key] = $true
      $total += $e.Size
    }
    if ($total -gt 4GB) { $errors += 'ZIP entpackt unplausibel gross' }
    $errors
  }

  function Test-PeX64([string]$Path) {
    $fs = [System.IO.File]::Open($Path, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::Read)
    try {
      if ($fs.Length -lt 64) { return $false }
      $dos = Read-Exact $fs 64
      if ($dos[0] -ne 0x4D -or $dos[1] -ne 0x5A) { return $false }
      $pe = [int64][BitConverter]::ToUInt32($dos, 0x3C)
      if ($pe + 6 -gt $fs.Length) { return $false }
      $fs.Position = $pe
      $sig = Read-Exact $fs 6
      return ($sig[0] -eq 0x50 -and $sig[1] -eq 0x45 -and $sig[2] -eq 0 -and $sig[3] -eq 0 -and [BitConverter]::ToUInt16($sig, 4) -eq 0x8664)
    } finally { $fs.Dispose() }
  }

  # Pflichtdateien eines Pakets (auch einer installierten Kopie): liefert die Fehlermeldungen, leer = vollstaendig.
  function Get-MissingFiles([string]$Root) {
    $errors = @()
    foreach ($rel in $ExeName, 'resources\app\main.js', 'resources\app\preload.js', 'resources\app\updater.js', 'resources\app\uninstall.ps1', 'resources\app\bin\ffmpeg.exe', 'resources\app\bin\ffprobe.exe', 'icudtl.dat') {
      if (-not (Test-Path -LiteralPath (Join-Path $Root $rel) -PathType Leaf)) { $errors += "Datei fehlt im Paket: $rel" }
    }
    $sig = Join-Path $Root "$ExeName.sig"
    if (-not (Test-Path -LiteralPath $sig -PathType Leaf) -or (Get-Item -LiteralPath $sig).Length -eq 0) { $errors += "Signaturdatei fehlt oder ist leer: $ExeName.sig" }
    if (-not @(Get-ChildItem -LiteralPath $Root -Filter '*.pak' -File).Count) { $errors += 'Keine .pak-Datei im Paket' }
    $errors
  }

  # Unser Ordner? EXE, Marke oder resources\app\package.json mit name = streaming-hub. Die EXE kann fehlen (Virenscanner).
  function Test-OwnFolder([string]$Root) {
    if (Test-Path -LiteralPath (Join-Path $Root $ExeName) -PathType Leaf) { return $true }
    if (Test-Path -LiteralPath (Join-Path $Root $MarkName) -PathType Leaf) { return $true }
    $file = Join-Path $Root 'resources\app\package.json'
    if (Test-Path -LiteralPath $file -PathType Leaf) {
      try { if ((Get-Content -LiteralPath $file -Raw -Encoding UTF8 | ConvertFrom-Json).name -ceq 'streaming-hub') { return $true } } catch { }
    }
    $false
  }

  function Test-Package([string]$Root, [string]$Expected) {
    $errors = @(Get-MissingFiles $Root)
    $exe = Join-Path $Root $ExeName
    if ((Test-Path -LiteralPath $exe -PathType Leaf) -and -not (Test-PeX64 $exe)) { $errors += "$ExeName ist keine x64-Windows-EXE" }
    $v = Get-PackageVersion $Root
    if ($v -ne $Expected) { $errors += "Version im Paket ($v) passt nicht zum Release ($Expected)" }
    $errors
  }

  function Invoke-Download([string]$Url, [string]$OutFile) {
    $args_ = @{ Uri = $Url; OutFile = $OutFile; UseBasicParsing = $true; UserAgent = 'Streaming-Hub-Installer'; TimeoutSec = 900 }
    Invoke-WebRequest @args_ | Out-Null
  }

  # Gemeinsame Sperre mit dem Update-Helfer und uninstall.ps1: ein Mutex je Zielordner (abgebrochene Laeufe geben ihn frei).
  $sha = [System.Security.Cryptography.SHA256]::Create()
  try { $hash = $sha.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($dest.ToLowerInvariant())) } finally { $sha.Dispose() }
  $mutex = $null
  $owned = $false
  try {
    $mutex = New-Object System.Threading.Mutex($false, ('Global\StreamingHub-Install-' + [System.BitConverter]::ToString($hash).Replace('-', '').ToLowerInvariant().Substring(0, 32)))
    $owned = $mutex.WaitOne(0)
  } catch [System.Threading.AbandonedMutexException] { $owned = $true }
  catch { $owned = $false }  # Zugriff verweigert = belegt
  if (-not $owned) { if ($mutex) { $mutex.Dispose() }; throw 'Streaming Hub wird gerade aktualisiert, installiert oder deinstalliert. Bitte warten, bis das fertig ist, und das Skript erneut starten.' }
  $Lock['mutex'] = $mutex

  # ---- Release waehlen -----------------------------------------------------------------------------------------------
  Write-Step 'Streaming Hub Installer (Windows x64)'

  $installedVersion = $null
  $hasInstall = Test-Path -LiteralPath $dest
  if ($hasInstall) {
    if (-not (Test-Path -LiteralPath $dest -PathType Container)) { throw "Der Installationsordner ist eine Datei: $dest" }
    $foreign = (@(Get-ChildItem -LiteralPath $dest -Force).Count -gt 0) -and -not (Test-OwnFolder $dest)
    if ($foreign) { throw "Der Ordner $dest ist nicht leer und enthaelt kein Streaming Hub. Bitte einen anderen Ordner mit -InstallDir angeben." }
    $installedVersion = Get-VerifiedVersion $dest
  }
  # Rest eines unterbrochenen oder fehlgeschlagenen Tauschs: Ziel fehlt oder ist unbrauchbar (keine Marke "geprueft"),
  # Rollback da -> alte Version zuerst zurueckholen. Der Rollback ist dann die einzige gute Kopie und wird nie geloescht.
  if ((Test-Path -LiteralPath $rollback) -and (-not $hasInstall -or -not $installedVersion)) {
    Write-Step 'Stelle die vorherige Installation aus einem unterbrochenen Tausch wieder her'
    if ($hasInstall) {
      $broken = Join-Path $parent ".$leaf.failed-$PID"
      Stop-InstallProcesses
      try { Move-Dir $dest $broken } catch {
        throw "Die unbrauchbare Installation in $dest liess sich nicht wegschieben (Datei gesperrt, z. B. durch einen Virenscanner oder die App). Die vorherige Installation bleibt unveraendert in $rollback. Bitte die Sperre loesen und das Skript erneut starten. ($($_.Exception.Message))"
      }
    }
    Move-Dir $rollback $dest
    if ($hasInstall) { try { Remove-Tree $broken @($parent) } catch { Write-Warn "Unbrauchbarer Ordner nicht entfernt (wird beim naechsten Lauf aufgeraeumt): $broken" } }
    $hasInstall = $true
    $installedVersion = Get-VerifiedVersion $dest
  }
  # Reste fruherer Laeufe (Download-/Staging-Ordner ohne laufenden Prozess)
  foreach ($old in @(Get-ChildItem -LiteralPath $parent -Directory -Force -ErrorAction SilentlyContinue | Where-Object { $_.Name -match ('^' + [regex]::Escape(".$leaf") + '\.(update|download|failed)-(\d+)$') })) {
    $oldPid = [int]($old.Name -replace '^.*-', '')
    if ($oldPid -ne $PID -and -not (Get-Process -Id $oldPid -ErrorAction SilentlyContinue)) { try { Remove-Tree $old.FullName @($parent) } catch { Write-Warn "Alter Ordner nicht entfernt: $($old.FullName)" } }
  }

  if ($hasInstall -and @(Get-InstallProcesses).Count -and -not $Force) {
    throw 'Streaming Hub laeuft noch. Bitte die App beenden (auch im Infobereich der Taskleiste) oder das Skript mit -Force starten.'
  }

  Write-Step 'Suche Release'
  $releases = @()
  for ($page = 1; $page -le 20; $page++) {
    $sep = if ($ApiUrl.Contains('?')) { '&' } else { '?' }
    $resp = Invoke-WebRequest -Uri "$ApiUrl${sep}per_page=50&page=$page" -UseBasicParsing -UserAgent 'Streaming-Hub-Installer' -Headers @{ Accept = 'application/vnd.github+json' } -TimeoutSec 30
    $batch = @($resp.Content | ConvertFrom-Json | ForEach-Object { $_ })  # Windows PowerShell 5.1 liefert ein Array sonst als ein Element
    if (-not $batch.Count) { break }
    $releases += $batch
    if ($batch.Count -lt 50) { break }
  }
  $candidates = @()
  foreach ($r in $releases) {
    if ($r.draft -ne $false -or $r.prerelease -ne $false) { continue }
    if ($r.tag_name -isnot [string]) { continue }
    if ($r.tag_name -cmatch '^v(\d+\.\d+\.\d+)-win$') { $ver = $Matches[1] } else { continue }
    $assets = @($r.assets)
    if ($assets.Count -ne 1 -or $assets[0].name -cne "Streaming.Hub-$ver-win-x64.zip") { continue }
    $candidates += [pscustomobject]@{ Version = $ver; Tag = $r.tag_name; Asset = $assets[0] }
  }
  if (-not $candidates.Count) { throw 'Kein Windows-Release gefunden.' }
  $candidates = @($candidates | Sort-Object { [version]$_.Version })
  if ($Version) {
    $pick = $candidates | Where-Object { $_.Version -eq $Version } | Select-Object -First 1
    if (-not $pick) { throw "Version $Version ist als Windows-Release nicht vorhanden." }
  } else {
    $pick = $candidates[-1]
  }

  # Entscheidung vor jedem Loeschen oder Tauschen. Beschaedigt: Marke da, aber eine Pflichtdatei fehlt (z. B. vom Virenscanner entfernt).
  # Der Versionsvergleich und die Downgrade-Sperre gelten immer, auch bei beschaedigter Installation.
  if ($installedVersion) {
    $damaged = $false
    $missing = @(Get-MissingFiles $dest)
    if ($missing.Count) { $damaged = $true; $damagedText = "Die Installation ist beschaedigt ($(($missing | Select-Object -First 3) -join '; '))." }
    $cmp = ([version]$pick.Version).CompareTo([version]$installedVersion)
    if ($cmp -eq 0) {
      if ($damaged) { Write-Warn "$damagedText Sie wird durch dieselbe Version ersetzt." }
      elseif (-not $Force) { Write-Step "Streaming Hub $installedVersion ist bereits installiert."; return }
      else { Write-Step "Installiere Streaming Hub $installedVersion neu (-Force)" }
    }
    if ($cmp -gt 0 -and $damaged) { Write-Warn "$damagedText Sie wird durch $($pick.Version) ersetzt." }
    if ($cmp -lt 0) {
      if (-not $Version) {
        if (-not $damaged) { Write-Step "Installiert ist $installedVersion, neuer als die neueste Windows-Version $($pick.Version). Nichts zu tun."; return }
        $hint = "Zum Herabstufen -Version $($pick.Version) -AllowDowngrade angeben."
        throw "$damagedText Das neueste Windows-Release ($($pick.Version)) ist aelter als die installierte Version $installedVersion, es gibt keine passende Version zum Reparieren. Es wurde nichts geaendert. $hint"
      }
      if (-not $AllowDowngrade) { throw "Version $($pick.Version) ist aelter als die installierte $installedVersion. Zum Herabstufen zusaetzlich -AllowDowngrade angeben." }
      if ($damaged) { Write-Warn $damagedText }
      Write-Warn "Stufe von $installedVersion auf $($pick.Version) herab."
    }
  }

  elseif ($hasInstall -and @(Get-ChildItem -LiteralPath $dest -Force).Count -gt 0) {
    # Eigener, aber ungepruefter Ordner (Marke fehlt oder passt nicht zur Version): die Downgrade-Sperre gilt mit der Version aus package.json.
    $looseVersion = Get-LooseVersion $dest
    if ($looseVersion) {
      $cmp = ([version]$pick.Version).CompareTo([version]$looseVersion)
      if ($cmp -lt 0) {
        if (-not $Version) { throw "Die Installation in $dest ist ungeprueft (keine passende Marke), ihre Version $looseVersion ist neuer als das neueste Windows-Release ($($pick.Version)). Es wurde nichts geaendert. Zum Herabstufen -Version $($pick.Version) -AllowDowngrade angeben." }
        if (-not $AllowDowngrade) { throw "Version $($pick.Version) ist aelter als die ungeprueft installierte $looseVersion. Es wurde nichts geaendert. Zum Herabstufen zusaetzlich -AllowDowngrade angeben." }
        Write-Warn "Stufe von ungeprueft installierter $looseVersion auf $($pick.Version) herab."
      } else { Write-Warn "Die Installation in $dest ist ungeprueft (Version $looseVersion). Sie wird durch $($pick.Version) ersetzt." }
    } else { Write-Warn "Die Installation in $dest ist ungeprueft und ihre Version ist nicht lesbar. Sie wird durch $($pick.Version) ersetzt." }
  }

  # ---- Vertrauen: Adresse, Pruefsumme, Groesse -----------------------------------------------------------------------
  $asset = $pick.Asset
  $url = $asset.browser_download_url
  $okUrl = $false
  if ($url -is [string]) {
    if ($url -ceq "$DownloadPrefix$($pick.Tag)/$($asset.name)") { $okUrl = $true }
    elseif ($testMode -and $url -cmatch ('^http://127\.0\.0\.1:\d{1,5}/[A-Za-z0-9._/-]*' + [regex]::Escape("/$($pick.Tag)/$($asset.name)") + '$')) { $okUrl = $true }
  }
  if (-not $okUrl) { throw "Die Download-Adresse im Release ist nicht erlaubt (nur https://github.com/keks-maker/streaming-hub/releases/download/): $url" }
  $expectedHash = $null
  if ($asset.digest -is [string] -and $asset.digest -cmatch '^sha256:([0-9a-fA-F]{64})$') { $expectedHash = $Matches[1].ToUpperInvariant() }
  if (-not $expectedHash) { throw 'Das Release nennt keine SHA-256-Pruefsumme (digest). Aus Sicherheitsgruenden wird nicht installiert.' }
  $expectedSize = [int64]0
  if (-not ([int64]::TryParse([string]$asset.size, [ref]$expectedSize)) -or $expectedSize -le 0) { throw 'Das Release nennt keine gueltige Groesse des Pakets.' }

  # ---- Laden und pruefen ---------------------------------------------------------------------------------------------
  $lockHandle = $null
  try {
    if (-not (Test-Path -LiteralPath $parent)) { [System.IO.Directory]::CreateDirectory($parent) | Out-Null }
    Remove-Tree $work @($parent)
    [System.IO.Directory]::CreateDirectory($work) | Out-Null
    $zip = Join-Path $work $asset.name
    Write-Step "Lade Streaming Hub $($pick.Version) ($([math]::Round($expectedSize / 1MB)) MB)"
    Invoke-Download $url $zip
    $actualSize = (Get-Item -LiteralPath $zip).Length
    if ($actualSize -ne $expectedSize) { throw "Groesse des Downloads ($actualSize) weicht vom Release ($expectedSize) ab." }
    $actualHash = (Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash.ToUpperInvariant()
    if ($actualHash -ne $expectedHash) { throw 'Die SHA-256-Pruefsumme des Downloads stimmt nicht mit dem Release ueberein.' }

    Write-Step 'Pruefe Paket'
    $entries = @(Read-ZipEntries $zip)
    $zipErrors = @(Test-ZipEntries $entries)
    if ($zipErrors.Count) { throw ('Unsicheres ZIP: ' + (($zipErrors | Select-Object -First 5) -join '; ')) }
    $tar = Join-Path $env:SystemRoot 'System32\tar.exe'
    if (-not (Test-Path -LiteralPath $tar)) { throw 'tar.exe fehlt (ab Windows 10 Version 1803 Bestandteil von Windows).' }
    Remove-Tree $stage @($parent)
    [System.IO.Directory]::CreateDirectory($stage) | Out-Null
    & $tar -xf $zip -C $stage
    if ($LASTEXITCODE -ne 0) { throw "Entpacken fehlgeschlagen (tar.exe, Code $LASTEXITCODE)." }
    $tree = @(Get-FileTree $stage)
    $want = @{}
    foreach ($e in $entries) { if (-not $e.Name.EndsWith('/')) { $want[$e.Name.ToLowerInvariant()] = $e.Size } }
    foreach ($f in $tree) {
      $key = $f.Rel.ToLowerInvariant()
      if (-not $want.ContainsKey($key)) { throw "Entpackt wurde eine Datei, die nicht im ZIP steht: $($f.Rel)" }
      if ($want[$key] -ne $f.Size) { throw "Dateigroesse nach dem Entpacken weicht vom ZIP ab: $($f.Rel)" }
      $want.Remove($key)
    }
    if ($want.Count) { throw "Nicht entpackt: $(@($want.Keys)[0])" }
    $pkgErrors = @(Test-Package $stage $pick.Version)
    if ($pkgErrors.Count) { throw ('Paket unvollstaendig oder falsch: ' + ($pkgErrors -join '; ')) }
    Remove-Tree $work @($parent)
    $manifest = Get-Manifest $stage

    # ---- Tausch mit Rollback ----------------------------------------------------------------------------------------
    Stop-InstallProcesses
    Write-Step 'Installiere'
    $hadOld = Test-Path -LiteralPath $dest
    # Eine vorhandene Installation ohne Marke (z. B. das Testpaket W0) gilt als vorhanden, aber ungeprueft: ersetzen ja, ihren Rollback nach Erfolg behalten.
    $oldVerified = $hadOld -and [bool](Get-VerifiedVersion $dest)
    if (Test-Path -LiteralPath $rollback) {
      # Der Rollback darf nur weg, wenn $dest eine brauchbare Installation ist; sonst waere er die einzige gute Kopie.
      if (-not $hadOld -or -not (Get-VerifiedVersion $dest)) { throw "Ein Rollback-Ordner ist vorhanden, aber $dest ist nicht brauchbar. Die vorherige Installation bleibt unveraendert in $rollback." }
      Remove-Tree $rollback @($parent)
    }
    try { [System.IO.File]::WriteAllText($installing, "$PID"); $Lock['installing'] = $installing } catch { Write-Warn "Hinweisdatei nicht geschrieben: $installing" }
    if ($hadOld) { Move-Dir $dest $rollback }
    try { Move-Dir $stage $dest } catch {
      if ($hadOld -and -not (Test-Path -LiteralPath $dest)) { Move-Dir $rollback $dest }
      throw
    }
    if ($testMode -and $env:STREAMING_HUB_INSTALL_TEST_TAMPER) {
      # Nur Test: veraendert eine Datei nach dem Tausch; 'lock' haelt zusaetzlich eine Datei offen (wie ein Virenscanner).
      [System.IO.File]::AppendAllText((Join-Path $dest "only-$($pick.Version).txt"), 'x')
      if ($env:STREAMING_HUB_INSTALL_TEST_TAMPER -eq 'lock') { $lockHandle = [System.IO.File]::Open((Join-Path $dest 'icudtl.dat'), 'Open', 'Read', 'Read') }
      if ($env:STREAMING_HUB_INSTALL_TEST_TAMPER -eq 'lockpkg') { $lockHandle = [System.IO.File]::Open((Join-Path $dest 'resources\app\package.json'), 'Open', 'Read', 'Read') }
    }
    $diff = @(Compare-Manifest $manifest $dest)
    if (-not $diff.Count) {
      # Erst jetzt gilt die Installation als geprueft. Bricht der Lauf vorher ab, bleibt der Rollback die gute Kopie.
      try {
        if ($testMode -and $env:STREAMING_HUB_INSTALL_TEST_ABORT -eq 'before-mark') { [Environment]::Exit(3) }
        Write-MarkAtomic $dest $pick.Version
      } catch { $diff = @("Marke 'geprueft' nicht schreibbar: $($_.Exception.Message)") }
    }
    if ($diff.Count) {
      $detail = ($diff | Select-Object -First 3) -join '; '
      $failed = Join-Path $parent ".$leaf.failed-$PID"
      $moved = $false
      try { Move-Dir $dest $failed; $moved = $true } catch { }
      if (-not $moved) {
        # Die fehlerhafte Installation laesst sich nicht wegschieben (Datei gesperrt?): package.json entfernen (die Marke fehlt ohnehin), damit der naechste Lauf neu installiert.
        $marked = $false
        try { Remove-Item -LiteralPath (Join-Path $dest 'resources\app\package.json') -Force -ErrorAction Stop; $marked = $true } catch { }
        $left = if ($hadOld) { " Die vorherige Installation liegt unveraendert in $rollback." } else { '' }
        $next = if ($marked) { 'Der naechste Lauf installiert neu.' } else { "Bitte $dest loeschen und das Skript erneut starten." }
        throw ("Die Pruefung nach dem Tausch ist fehlgeschlagen ($detail) und die fehlerhafte Installation liess sich nicht entfernen (Datei gesperrt, z. B. durch einen Virenscanner).$left $next")
      }
      $restored = $false
      if ($hadOld) { try { Move-Dir $rollback $dest; $restored = $true } catch { Write-Warn "Die vorherige Installation liess sich nicht zurueckholen: $($_.Exception.Message)" } }
      try { Remove-Tree $failed @($parent) } catch { Write-Warn "Fehlerhafter Ordner nicht entfernt (wird beim naechsten Lauf aufgeraeumt): $failed" }
      if ($restored) { throw "Die Pruefung nach dem Tausch ist fehlgeschlagen, die vorherige Installation wurde wiederhergestellt: $detail" }
      if ($hadOld) { throw "Die Pruefung nach dem Tausch ist fehlgeschlagen und die vorherige Installation liess sich nicht zurueckholen; sie liegt in $rollback (Ordner nach $dest verschieben): $detail" }
      throw "Die Pruefung nach dem Tausch ist fehlgeschlagen, es ist nichts installiert: $detail"
    }
    if ($hadOld -and $oldVerified) { try { Remove-Tree $rollback @($parent) } catch { Write-Warn "Rollback-Ordner nicht entfernt: $rollback" } }
    elseif ($hadOld) { Write-Warn "Die vorherige Installation hatte keine Marke 'geprueft' und bleibt als Rollback erhalten: $rollback (wird beim naechsten erfolgreichen Update oder bei der Deinstallation entfernt)." }
  } finally {
    if ($lockHandle) { $lockHandle.Dispose() }
    foreach ($p in $work, $stage) { try { Remove-Tree $p @($parent) } catch { } }
  }

  # ---- Verknuepfung und Eintrag in "Apps und Features" ---------------------------------------------------------------
  $exe = Join-Path $dest $ExeName
  if (-not $NoShortcut) {
    Write-Step 'Lege Startmenue-Verknuepfung an'
    try {
      $proc = Start-Process -FilePath $exe -ArgumentList '--register-shortcut' -PassThru -WindowStyle Hidden
      if (-not $proc.WaitForExit(30000)) { try { $proc.Kill() } catch { }; Write-Warn 'Die Verknuepfung wurde nicht rechtzeitig angelegt.' }
      elseif ($proc.ExitCode -ne 0) { Write-Warn "Die Verknuepfung konnte nicht angelegt werden (Code $($proc.ExitCode))." }
    } catch { Write-Warn "Die Verknuepfung konnte nicht angelegt werden: $($_.Exception.Message)" }
  }
  if (-not $NoRegistry) {
    Write-Step 'Trage die Deinstallation ein'
    try {
      # uninstall.ps1 stammt aus dem geprueften Paket (Teil des Manifests), es wird nichts nachgeladen.
      $uninstaller = Join-Path $setupDir 'uninstall.ps1'
      try {
        [System.IO.Directory]::CreateDirectory($setupDir) | Out-Null
        Copy-Item -LiteralPath (Join-Path $dest 'resources\app\uninstall.ps1') -Destination $uninstaller -Force
      } catch { try { Remove-Tree $setupDir @($parent) } catch { }; throw }
      $ps = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
      $size = [int](($manifest.Values | ForEach-Object { [int64]($_ -replace ':.*', '') } | Measure-Object -Sum).Sum / 1KB)
      New-Item -Path $RegKey -Force | Out-Null
      $values = @{
        DisplayName = 'Streaming Hub'; DisplayVersion = $pick.Version; Publisher = 'keks-maker'; InstallLocation = $dest
        DisplayIcon = $exe; InstallDate = (Get-Date -Format 'yyyyMMdd')
        UninstallString = ('"{0}" -NoProfile -ExecutionPolicy Bypass -File "{1}" -InstallDir "{2}" -Force' -f $ps, $uninstaller, $dest)
      }
      foreach ($k in $values.Keys) { New-ItemProperty -Path $RegKey -Name $k -Value $values[$k] -PropertyType String -Force | Out-Null }
      foreach ($k in 'NoModify', 'NoRepair') { New-ItemProperty -Path $RegKey -Name $k -Value 1 -PropertyType DWord -Force | Out-Null }
      New-ItemProperty -Path $RegKey -Name 'EstimatedSize' -Value $size -PropertyType DWord -Force | Out-Null
    } catch { Write-Warn "Der Eintrag fuer die Deinstallation fehlt: $($_.Exception.Message)" }
  }
  Write-Step "Streaming Hub $($pick.Version) ist installiert: $dest"
}

$shFailed = $false
$shLock = @{}
try { Invoke-StreamingHubInstall -Lock $shLock -Version $Version -AllowDowngrade ([bool]$AllowDowngrade) -Force ([bool]$Force) -InstallDir $InstallDir -NoShortcut ([bool]$NoShortcut) -NoRegistry ([bool]$NoRegistry) }
catch { Write-Host ('FEHLER: ' + $_.Exception.Message) -ForegroundColor Red; $shFailed = $true }
finally { if ($shLock['installing']) { Remove-Item -LiteralPath $shLock['installing'] -Force -ErrorAction SilentlyContinue }
  if ($shLock['mutex']) { $shLock['mutex'].ReleaseMutex(); $shLock['mutex'].Dispose() } }
Remove-Item -Path Function:\Invoke-StreamingHubInstall -ErrorAction SilentlyContinue
if ($shFailed) {
  # Als Datei gestartet: Exit-Code 1. Per iex/Skriptblock nur Code setzen (exit wuerde die Sitzung des Nutzers schliessen).
  if ($PSCommandPath) { exit 1 } else { $global:LASTEXITCODE = 1 }
}
