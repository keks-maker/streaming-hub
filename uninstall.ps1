# Streaming Hub Deinstallation für Windows
# ==========================================
# Entfernt Streaming Hub für den aktuellen Benutzer: Installationsordner, Reste des Updates (".Streaming Hub.*" neben dem
# Installationsordner), die Startmenü-Verknüpfung (nur wenn sie auf diese EXE zeigt) und die Einträge unter HKCU.
# Nutzerdaten (%APPDATA%\streaming-hub, dazu %APPDATA%\Streaming Hub) bleiben, außer mit -RemoveUserData. Aufnahmen und Downloads (z. B. Videos\Streaming Hub
# oder ein gewählter Aufnahmeordner) werden nie angefasst.
#
# Kodierung: UTF-8 mit BOM (Windows PowerShell 5.1 liest sonst Umlaute falsch). Läuft nur per -File, nie per irm | iex.
#
# Optionen:
#   -InstallDir PFAD   Installationsordner (Standard: %LOCALAPPDATA%\Programs\Streaming Hub)
#   -Force             beendet die laufende App (nur Prozesse aus dem Installationsordner)
#   -RemoveUserData    löscht zusätzlich %APPDATA%\streaming-hub (Einstellungen, Verlauf, Abos)
#                      und %APPDATA%\Streaming Hub (Widevine, Cache), genau diese beiden Ordner. Bricht ab, wenn der
#                      Aufnahme- oder Download-Ordner in einem der beiden liegt; ein anderer Datenordner laut
#                      .data-location.json wird nie gelöscht, nur genannt.
#   -NoShortcut        Verknüpfung nicht anfassen
#   -NoRegistry        Registry nicht anfassen
param(
  [string]$InstallDir = '',
  [switch]$Force,
  [switch]$RemoveUserData,
  [switch]$NoShortcut,
  [switch]$NoRegistry
)

function Invoke-StreamingHubUninstall {
  param([string]$InstallDir, [bool]$Force, [bool]$RemoveUserData, [bool]$NoShortcut, [bool]$NoRegistry, [hashtable]$Lock)
  $ErrorActionPreference = 'Stop'
  $ExeName = 'Streaming Hub.exe'
  $RegKey = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\StreamingHub'
  $RunOnceKey = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\RunOnce'
  $RunOnceName = 'StreamingHubUpdateResume'

  function Write-Step([string]$Text) { Write-Host ('-> ' + $Text) -ForegroundColor Green }
  function Write-Warn([string]$Text) { Write-Host ('Warnung: ' + $Text) -ForegroundColor Yellow }

  if ($env:OS -ne 'Windows_NT') { throw 'Dieses Skript gilt nur für Windows.' }
  if (-not $InstallDir) {
    if (-not $env:LOCALAPPDATA) { throw 'LOCALAPPDATA ist nicht gesetzt.' }
    $InstallDir = Join-Path $env:LOCALAPPDATA 'Programs\Streaming Hub'
  }
  if (-not [System.IO.Path]::IsPathRooted($InstallDir) -or $InstallDir.StartsWith('\\')) { throw "Der Installationsordner muss ein lokaler absoluter Pfad sein: $InstallDir" }
  $dest = [System.IO.Path]::GetFullPath($InstallDir).TrimEnd('\')
  $parent = [System.IO.Path]::GetDirectoryName($dest)
  $leaf = [System.IO.Path]::GetFileName($dest)
  if (-not $parent -or -not $leaf) { throw "Ungültiger Installationsordner: $InstallDir" }
  $exe = Join-Path $dest $ExeName

  # Gemeinsame Sperre mit dem Update-Helfer und install.ps1: ein Mutex je Zielordner (abgebrochene Läufe geben ihn frei).
  $sha = [System.Security.Cryptography.SHA256]::Create()
  try { $hash = $sha.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($dest.ToLowerInvariant())) } finally { $sha.Dispose() }
  $mutex = $null
  $owned = $false
  try {
    $mutex = New-Object System.Threading.Mutex($false, ('Global\StreamingHub-Install-' + [System.BitConverter]::ToString($hash).Replace('-', '').ToLowerInvariant().Substring(0, 32)))
    $owned = $mutex.WaitOne(0)
  } catch [System.Threading.AbandonedMutexException] { $owned = $true }
  catch { $owned = $false }  # Zugriff verweigert = belegt
  if (-not $owned) { if ($mutex) { $mutex.Dispose() }; throw 'Streaming Hub wird gerade aktualisiert, installiert oder deinstalliert. Es wird nichts gelöscht; bitte warten und das Skript erneut starten.' }
  $Lock['mutex'] = $mutex

  # Nutzerordner: userData liegt unter Windows in %APPDATA%\streaming-hub (package.json "name"; electron-builder übernimmt productName
  # nicht), %APPDATA%\Streaming Hub enthält Daten der App (Widevine, Cache). Genau diese zwei Ordner, nie mehr.
  # Testschalter STREAMING_HUB_APPDATA_DIR (ersetzt %APPDATA%) nur mit STREAMING_HUB_INSTALL_TEST=1; im Testmodus ist er Pflicht,
  # damit ein Testlauf nie auf den echten Ordner zurückfällt.
  if ($env:STREAMING_HUB_INSTALL_TEST -eq '1' -and -not $env:STREAMING_HUB_APPDATA_DIR) { throw 'Testmodus: STREAMING_HUB_APPDATA_DIR fehlt. Es wird nichts gelöscht.' }
  $appData = $env:APPDATA
  if ($env:STREAMING_HUB_INSTALL_TEST -eq '1' -and $env:STREAMING_HUB_APPDATA_DIR) { $appData = $env:STREAMING_HUB_APPDATA_DIR }
  $userDataDirs = @()
  $appDataFull = $null
  if ($appData -and [System.IO.Path]::IsPathRooted($appData) -and -not $appData.StartsWith('\\')) {
    $appDataFull = [System.IO.Path]::GetFullPath($appData).TrimEnd('\')
    $userDataDirs = @((Join-Path $appDataFull 'streaming-hub'), (Join-Path $appDataFull 'Streaming Hub'))
  }
  if ($RemoveUserData -and -not $userDataDirs.Count) { throw 'Nutzerordner nicht bestimmbar (APPDATA fehlt oder ist kein lokaler Pfad).' }

  # Nur einen Ordner entfernen, der nach Streaming Hub aussieht: EXE, Marke ".install-verified" oder resources\app\package.json mit
  # name = streaming-hub. Die EXE kann fehlen (z. B. von einem Virenscanner entfernt); der Ordner gilt dann trotzdem als unser eigener.
  function Test-OwnFolder([string]$Root) {
    if (Test-Path -LiteralPath (Join-Path $Root $ExeName) -PathType Leaf) { return $true }
    if (Test-Path -LiteralPath (Join-Path $Root '.install-verified') -PathType Leaf) { return $true }
    $file = Join-Path $Root 'resources\app\package.json'
    if (Test-Path -LiteralPath $file -PathType Leaf) {
      try { if ((Get-Content -LiteralPath $file -Raw -Encoding UTF8 | ConvertFrom-Json).name -ceq 'streaming-hub') { return $true } } catch { }
    }
    $false
  }
  $exists = Test-Path -LiteralPath $dest
  if ($exists) {
    if (-not (Test-Path -LiteralPath $dest -PathType Container)) { throw "Der Installationsordner ist eine Datei: $dest" }
    if ((@(Get-ChildItem -LiteralPath $dest -Force).Count -gt 0) -and -not (Test-OwnFolder $dest)) {
      throw "Der Ordner $dest enthält kein Streaming Hub und wird nicht gelöscht."
    }
  }

  # ---- Sperre: Löschen nur unterhalb ausdrücklich übergebener Wurzeln ----------------------------------------------------
  # Jedes Ziel und jede Wurzel wird vorher aufgelöst (".." und Junctions/Symlinks), erst dann wird verglichen. Im Testmodus
  # (STREAMING_HUB_INSTALL_TEST=1) muss alles unter der Sandbox-Wurzel liegen (STREAMING_HUB_TEST_SANDBOX oder der Temp-Ordner),
  # und die Sandbox darf weder das echte Profil noch %APPDATA%/%LOCALAPPDATA% sein oder enthalten (nach den Windows-Ordnern,
  # nicht nach den Umgebungsvariablen gefragt).
  $testMode = ($env:STREAMING_HUB_INSTALL_TEST -eq '1')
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
    throw "Pfad ließ sich nicht auflösen (zu viele Verknüpfungen): $Path"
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
        throw "Testmodus: Die Sandbox-Wurzel $sandbox liegt im echten Profil ($realDir) oder enthält es. Es wird nichts gelöscht. TEMP/TMP oder STREAMING_HUB_TEST_SANDBOX auf einen Ordner außerhalb des Profils setzen."
      }
    }
  }
  function Assert-DeleteAllowed([string]$Path, [string[]]$Roots) {
    $real = Get-RealPath $Path
    $allowed = $false
    foreach ($r in $Roots) {
      $rr = Get-RealPath $r
      if ($testMode -and -not ($rr -ieq $sandbox -or (Test-IsBelow $rr $sandbox))) { throw "Testmodus: Die Wurzel $rr liegt außerhalb der Sandbox $sandbox. Es wird nichts gelöscht." }
      if (Test-IsBelow $real $rr) { $allowed = $true }
    }
    if (-not $allowed) { throw "Das Ziel $Path (aufgelöst: $real) liegt nicht unterhalb der erlaubten Wurzel ($($Roots -join '; ')). Es wird nichts gelöscht." }
    if ($testMode -and -not (Test-IsBelow $real $sandbox)) { throw "Testmodus: Das Ziel $real liegt außerhalb der Sandbox $sandbox. Es wird nichts gelöscht." }
  }
  function Remove-Tree([string]$Path, [string[]]$Roots) {
    Assert-DeleteAllowed $Path $Roots
    for ($i = 1; $i -le 5; $i++) {
      if (-not (Test-Path -LiteralPath $Path)) { return }
      try { Remove-Item -LiteralPath $Path -Recurse -Force -ErrorAction Stop; return } catch { if ($i -eq 5) { throw }; Start-Sleep -Seconds 1 }
    }
  }

  # ---- Vorprüfung: alles, was gelöscht würde, wird geprüft, bevor irgendetwas geschieht ---------------------------------------
  $leafPattern = [regex]('^' + [regex]::Escape(".$leaf") + '\..+')
  $siblings = @()
  if (Test-Path -LiteralPath $parent) { $siblings = @(Get-ChildItem -LiteralPath $parent -Directory -Force | Where-Object { $leafPattern.IsMatch($_.Name) } | ForEach-Object { $_.FullName }) }
  if ($exists) { Assert-DeleteAllowed $dest @($parent) }
  foreach ($sib in $siblings) { Assert-DeleteAllowed $sib @($parent) }
  if ($testMode -and -not $NoRegistry) { throw 'Testmodus: Die Registry wird nur mit -NoRegistry angefasst (HKCU gehört nicht zur Sandbox).' }
  $lnk = $null
  if (-not $NoShortcut -and $env:APPDATA) {
    $lnk = Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs\Streaming Hub.lnk'
    if (Test-Path -LiteralPath $lnk) { Assert-DeleteAllowed $lnk @($env:APPDATA) }
  }
  if ($RemoveUserData) {
    foreach ($ud in $userDataDirs) { if (Test-Path -LiteralPath $ud) { Assert-DeleteAllowed $ud @($appDataFull) } }
    # Aufnahme- und Download-Ordner dürfen nie in einem der beiden Ordner liegen. Ihr Ort steht in recording-settings.json und
    # download-settings.json im userData-Ordner (Feld storageRoot; lib/recorder/recording-settings.js, lib/download/download-settings.js).
    $udReal = @($userDataDirs | ForEach-Object { Get-RealPath $_ })
    foreach ($ud in $userDataDirs) {
      foreach ($name in 'recording-settings.json', 'download-settings.json') {
        $file = Join-Path $ud $name
        if (-not (Test-Path -LiteralPath $file -PathType Leaf)) { continue }
        try { $cfg = Get-Content -LiteralPath $file -Raw -Encoding UTF8 | ConvertFrom-Json } catch { throw "$file lässt sich nicht lesen, der Speicherort von Aufnahmen/Downloads ist nicht prüfbar. Es wird nichts gelöscht. ($($_.Exception.Message))" }
        $dir = $null
        if ($cfg) { $dir = $cfg.storageRoot }
        if ($dir -isnot [string] -or -not $dir.Trim()) { continue }
        $dir = $dir.Trim()
        # \\?\C:\… und \\.\C:\… sind lokale Pfade: Präfix entfernen und normal prüfen. Andere \\-Pfade (UNC, auch
        # \\localhost\C$\…) lassen sich nicht sicher zuordnen: abbrechen statt überspringen.
        if ($dir -match '^\\\\[?.]\\([A-Za-z]:\\.*)$') { $dir = $Matches[1] }
        elseif ($dir.StartsWith('\\') -or $dir.StartsWith('//')) { throw "In $file steht ein Netzwerk- oder Gerätepfad als Speicherort ($dir). Ob er in den Nutzerordnern liegt, ist nicht sicher prüfbar. Es wird nichts gelöscht; bitte den Speicherort zuerst auf einen lokalen Ordner stellen oder die Nutzerordner von Hand entfernen." }
        if (-not [System.IO.Path]::IsPathRooted($dir)) { throw "In $file steht ein unklarer Speicherort ($dir). Es wird nichts gelöscht." }
        $realDirPath = Get-RealPath $dir
        foreach ($u in $udReal) {
          if ($realDirPath -ieq $u -or (Test-IsBelow $realDirPath $u)) {
            throw "Der Speicherort für Aufnahmen/Downloads ($dir, in $file) liegt innerhalb von $u. Es wird nichts gelöscht; bitte den Ordner zuerst verschieben."
          }
        }
      }
    }
    # .data-location.json: nennt der Marker einen anderen Datenordner, wird er nie gelöscht, nur genannt.
    foreach ($ud in $userDataDirs) {
      $marker = Join-Path $ud '.data-location.json'
      if (-not (Test-Path -LiteralPath $marker -PathType Leaf)) { continue }
      try { $m = Get-Content -LiteralPath $marker -Raw -Encoding UTF8 | ConvertFrom-Json } catch { throw "$marker lässt sich nicht lesen. Es wird nichts gelöscht. ($($_.Exception.Message))" }
      $from = $null
      if ($m) { $from = $m.from }
      if ($from -isnot [string] -or -not $from.Trim()) { continue }
      $from = $from.Trim()
      # wie bei storageRoot: \\?\ / \\.\ vor lokalen Pfaden entfernen, andere Netzwerk-/Gerätepfade führen zum Abbruch
      if ($from -match '^\\\\[?.]\\([A-Za-z]:\\.*)$') { $from = $Matches[1] }
      elseif ($from.StartsWith('\\') -or $from.StartsWith('//')) { throw "Laut $marker liegt ein weiterer Datenordner unter einem Netzwerk- oder Gerätepfad ($from). Ob er mitgelöscht würde, ist nicht sicher prüfbar. Es wird nichts gelöscht." }
      if (-not [System.IO.Path]::IsPathRooted($from)) { continue }
      $fromReal = Get-RealPath $from
      if (@($udReal | Where-Object { $fromReal -ieq $_ -or (Test-IsBelow $fromReal $_) }).Count) { continue }
      $willGo = @((@($dest) + $siblings) | Where-Object { $_ -and ($fromReal -ieq $_ -or (Test-IsBelow $fromReal $_)) })
      if ($willGo.Count) { throw "Laut $marker liegt ein weiterer Datenordner in $fromReal, der mit $($willGo[0]) gelöscht würde. Es wird nichts gelöscht; bitte den Ordner zuerst sichern." }
      Write-Step "Anderer Datenordner laut ${marker}: $fromReal (wird nicht gelöscht)"
    }
    Write-Step 'Mit -RemoveUserData werden genau diese beiden Ordner gelöscht (Aufnahme- und Download-Ordner bleiben unberührt):'
    foreach ($ud in $userDataDirs) { Write-Step ('   ' + $ud + $(if (Test-Path -LiteralPath $ud) { '' } else { ' (nicht vorhanden)' })) }
  }

  # Arbeitsordner der Updates dieser Installation (lib/win-bundle-update.js): %LOCALAPPDATA%\Streaming Hub Update\<8 Hex des Pfads>.
  # Die Sperre ist gehalten, es läuft also kein Update-Helfer.
  $workRoot = $null
  $workDir = $null
  if ($env:LOCALAPPDATA) {
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try { $hash = $sha.ComputeHash([System.Text.Encoding]::UTF8.GetBytes($dest.ToLowerInvariant())) } finally { $sha.Dispose() }
    $workRoot = Join-Path $env:LOCALAPPDATA 'Streaming Hub Update'
    $workDir = Join-Path $workRoot ([System.BitConverter]::ToString($hash).Replace('-', '').ToLowerInvariant().Substring(0, 8))
    if (Test-Path -LiteralPath $workDir) { Assert-DeleteAllowed $workDir @($workRoot) }
  }
  # Get-Process statt WMI (Win32_Process braucht auf manchen PCs rund 30 s); WMI nur als Rückfall, wenn Get-Process scheitert.
  # Ist .Path leer (kein Zugriff), wird MainModule geschützt geprüft.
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

  Write-Step 'Streaming Hub Deinstallation'
  $procs = @(Get-InstallProcesses)
  if ($procs.Count) {
    if (-not $Force) { throw 'Streaming Hub läuft noch. Bitte die App beenden (auch im Infobereich der Taskleiste) oder -Force angeben.' }
    Write-Step 'Beende laufende Streaming-Hub-Prozesse (-Force)'
    foreach ($p in $procs) { try { Stop-Process -Id $p.ProcessId -Force -ErrorAction Stop } catch { } }
    for ($i = 0; $i -lt 15 -and @(Get-InstallProcesses).Count; $i++) { Start-Sleep -Seconds 1 }
    if (@(Get-InstallProcesses).Count) { throw 'Streaming Hub ließ sich nicht beenden.' }
  }

  if ($lnk -and (Test-Path -LiteralPath $lnk -PathType Leaf)) {
    try {
      $shell = New-Object -ComObject WScript.Shell
      $target = $shell.CreateShortcut($lnk).TargetPath
      if ($target -and ($target -ieq $exe)) { Assert-DeleteAllowed $lnk @($env:APPDATA); Remove-Item -LiteralPath $lnk -Force; Write-Step 'Verknüpfung entfernt' }
      else { Write-Warn "Die Verknüpfung zeigt nicht auf diese Installation und bleibt: $lnk" }
    } catch { Write-Warn "Die Verknüpfung ließ sich nicht prüfen und bleibt: $($_.Exception.Message)" }
  }

  if (-not $NoRegistry) {
    if (Test-Path -Path $RegKey) {
      $loc = (Get-ItemProperty -Path $RegKey -ErrorAction SilentlyContinue).InstallLocation
      if ($loc -and ([string]$loc).TrimEnd('\') -ieq $dest) { Remove-Item -Path $RegKey -Recurse -Force; Write-Step 'Eintrag unter "Apps und Features" entfernt' }
      else { Write-Warn 'Der Deinstallationseintrag gehört zu einem anderen Ordner und bleibt.' }
    }
    if (Get-ItemProperty -Path $RunOnceKey -Name $RunOnceName -ErrorAction SilentlyContinue) { Remove-ItemProperty -Path $RunOnceKey -Name $RunOnceName -ErrorAction SilentlyContinue }
  }

  # Dieses Skript liegt im Setup-Ordner (".Streaming Hub.setup"); PowerShell hat es vollständig gelesen und hält es nicht offen.
  if ($exists) { Write-Step "Entferne $dest"; Remove-Tree $dest @($parent) }
  foreach ($sib in $siblings) {
    Write-Step "Entferne $sib"
    try { Remove-Tree $sib @($parent) } catch { Write-Warn "Nicht entfernt: $sib ($($_.Exception.Message))" }
  }

  if ($workDir -and (Test-Path -LiteralPath $workDir)) {
    Write-Step "Entferne $workDir"
    try { Remove-Tree $workDir @($workRoot) } catch { Write-Warn "Nicht entfernt: $workDir ($($_.Exception.Message))" }
  }

  foreach ($ud in $userDataDirs) {
    if (-not (Test-Path -LiteralPath $ud)) { continue }
    if ($RemoveUserData) { Write-Step "Entferne Nutzerdaten: $ud"; Remove-Tree $ud @($appDataFull) }
    else { Write-Step "Nutzerdaten bleiben erhalten: $ud (mit -RemoveUserData löschen)" }
  }
  Write-Step 'Streaming Hub ist entfernt.'
}

$shFailed = $false
$shLock = @{}
try { Invoke-StreamingHubUninstall -Lock $shLock -InstallDir $InstallDir -Force ([bool]$Force) -RemoveUserData ([bool]$RemoveUserData) -NoShortcut ([bool]$NoShortcut) -NoRegistry ([bool]$NoRegistry) }
catch { Write-Host ('FEHLER: ' + $_.Exception.Message) -ForegroundColor Red; $shFailed = $true }
finally { if ($shLock['mutex']) { $shLock['mutex'].ReleaseMutex(); $shLock['mutex'].Dispose() } }
Remove-Item -Path Function:\Invoke-StreamingHubUninstall -ErrorAction SilentlyContinue
if ($shFailed) { if ($PSCommandPath) { exit 1 } else { $global:LASTEXITCODE = 1 } }
