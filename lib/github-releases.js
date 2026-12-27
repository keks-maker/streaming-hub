'use strict';

const RELEASES_API_URL = 'https://api.github.com/repos/keks-maker/streaming-hub/releases';
const SEMVER = '(\\d+\\.\\d+\\.\\d+)';

// Release-Kategorien: je Plattform+Architektur ein eigenes GitHub-Release.
// Schluessel = `${platform}-${arch}` (process.platform / process.arch).
// arm64 bleibt unveraendert (aeltere Clients kennen nur ^vX.Y.Z$ und ignorieren damit alle anderen Tags).
// Linux: nur x64, entpacktes App-Verzeichnis als tar.gz (kein AppImage). Jede Version hat genau drei Releases
// (vX.Y.Z, vX.Y.Z-x64, vX.Y.Z-linux; Pruefung: scripts/check-release-set.js).
const RELEASE_TARGETS = {
  'darwin-arm64': { tag: new RegExp(`^v${SEMVER}$`), asset: version => `Streaming.Hub-${version}-mac.zip` },
  'darwin-x64': { tag: new RegExp(`^v${SEMVER}-x64$`), asset: version => `Streaming.Hub-${version}-mac-x64.zip` },
  'linux-x64': { tag: new RegExp(`^v${SEMVER}-linux$`), asset: version => `Streaming.Hub-${version}-linux-x64.tar.gz` },
  'win32-x64': { tag: new RegExp(`^v${SEMVER}-win$`), asset: version => `Streaming.Hub-${version}-win-x64.zip`, verified: true },
};
const DEFAULT_TARGET = 'darwin-arm64';

// Ziele mit `verified` (Windows, gleiche Regeln wie install.ps1): nur die eigene Release-Adresse, dazu SHA-256
// (asset.digest) und Größe. Ohne das gibt es kein Update.
const DOWNLOAD_PREFIX = 'https://github.com/keks-maker/streaming-hub/releases/download/';
const LOCAL_DOWNLOAD = /^http:\/\/127\.0\.0\.1:\d{1,5}\/[A-Za-z0-9._/-]*$/;

// Mac-Helfer für den iCloud-Abgleich (D10): eigenes Release `sync-helper-v<Helfer-Version>` mit genau einem Asset
// StreamingHubSync-<Version>.zip (Version = Helfer-Version, nicht App-Version). Nie "Latest". Die App-Release-Tags oben
// sind verankert (^v...$) und ignorieren diesen Tag; App-Releases tragen weiter genau ein Asset (v0.14.0-Clients verlangen das).
const SYNC_HELPER_TAG = new RegExp(`^sync-helper-v${SEMVER}$`);
const SYNC_HELPER_ASSET = /^StreamingHubSync-(\d+\.\d+\.\d+)\.zip$/;

// Kategorie des laufenden Builds (Architektur der App, nicht der Hardware: eine unter Rosetta laufende
// x64-App aktualisiert sich mit dem x64-Release, damit Architektur und Update zusammenpassen).
function targetKey(platform = process.platform, arch = process.arch) {
  return `${platform}-${arch}`;
}

function resolveTarget(target = DEFAULT_TARGET, targets = RELEASE_TARGETS) {
  const spec = typeof target === 'string' ? targets[target] : target;
  if (!spec || !(spec.tag instanceof RegExp) || typeof spec.asset !== 'function') {
    throw new Error(`Keine Release-Kategorie für ${typeof target === 'string' ? target : 'unbekanntes Ziel'}`);
  }
  return spec;
}

// Rueckwaertskompatibel: ohne Ziel gilt arm64 (Dateiname ohne Arch-Suffix).
const ASSET_NAME = (version, target = DEFAULT_TARGET) => resolveTarget(target).asset(version);

// Passt das Release nach Tag und Asset-Name zur Kategorie? { version, tagName, asset } oder null.
function matchRelease(release, spec) {
  if (!release || release.draft !== false || release.prerelease !== false) return null;
  const tag = typeof release.tag_name === 'string' ? release.tag_name.match(spec.tag) : null;
  if (!tag || !Array.isArray(release.assets)) return null;
  const version = tag[1];
  if (release.assets.length !== 1) return null;
  const asset = release.assets[0];
  if (!asset || asset.name !== spec.asset(version) || typeof asset.browser_download_url !== 'string') return null;
  return { version, tagName: tag[0], asset };
}

// Vertrauensprüfung für `verified`-Ziele: { error } oder { digest, size }. allowLocalHttp nur für Tests
// (lokaler Server auf 127.0.0.1 mit demselben Pfadende /<Tag>/<Asset>).
function verifyAsset(asset, tagName, { allowLocalHttp = false } = {}) {
  const url = asset.browser_download_url;
  const local = allowLocalHttp && LOCAL_DOWNLOAD.test(url) && url.endsWith(`/${tagName}/${asset.name}`);
  if (url !== `${DOWNLOAD_PREFIX}${tagName}/${asset.name}` && !local) {
    return { error: `Die Download-Adresse im Release ist nicht erlaubt (nur ${DOWNLOAD_PREFIX}).` };
  }
  const digest = typeof asset.digest === 'string' ? asset.digest.match(/^sha256:([0-9a-fA-F]{64})$/) : null;
  if (!digest) return { error: 'Das Release nennt keine gültige SHA-256-Prüfsumme (digest).' };
  if (!Number.isSafeInteger(asset.size) || asset.size <= 0) return { error: 'Das Release nennt keine gültige Größe des Pakets.' };
  return { digest: digest[1].toLowerCase(), size: asset.size };
}

function parseReleaseCandidate(release, target = DEFAULT_TARGET, options = {}) {
  const spec = resolveTarget(target);
  const match = matchRelease(release, spec);
  if (!match) return null;
  const asset = { name: match.asset.name, browserDownloadUrl: match.asset.browser_download_url };
  if (spec.verified) {
    const checked = verifyAsset(match.asset, match.tagName, options);
    if (checked.error) return null;
    asset.digest = checked.digest;
    asset.size = checked.size;
  }
  return {
    version: match.version,
    tagName: match.tagName,
    name: typeof release.name === 'string' ? release.name : '',
    body: typeof release.body === 'string' ? release.body : '',
    asset,
  };
}

// Neuestes passendes Release, das an der Vertrauensprüfung scheitert, als Fehler; null, wenn es keines gibt oder ein
// gültiges mindestens gleich neu ist.
function untrustedReleaseError(releases, spec, candidates, options) {
  if (!spec.verified) return null;
  const newest = releases
    .map(release => matchRelease(release, spec))
    .filter(Boolean)
    .sort((a, b) => compareVersions(a.version, b.version))
    .at(-1);
  if (!newest || candidates.some(candidate => compareVersions(candidate.version, newest.version) >= 0)) return null;
  const error = new Error(`Update v${newest.version} nicht möglich: ${verifyAsset(newest.asset, newest.tagName, options).error}`);
  error.code = 'UNTRUSTED_RELEASE';
  return error;
}

/** Helfer-Release (nicht Draft/Prerelease, Tag sync-helper-vX.Y.Z, genau ein Asset StreamingHubSync-X.Y.Z.zip) oder null. */
function parseSyncHelperRelease(release) {
  if (!release || release.draft !== false || release.prerelease !== false) return null;
  const tag = typeof release.tag_name === 'string' ? release.tag_name.match(SYNC_HELPER_TAG) : null;
  if (!tag || !Array.isArray(release.assets) || release.assets.length !== 1) return null;
  const asset = release.assets[0];
  if (!asset || asset.name !== `StreamingHubSync-${tag[1]}.zip` || typeof asset.browser_download_url !== 'string') return null;
  return { version: tag[1], tagName: tag[0], asset: { name: asset.name, browserDownloadUrl: asset.browser_download_url } };
}

/** Alle gültigen Helfer-Releases, aufsteigend nach Version. */
function findSyncHelperReleases(releases) {
  if (!Array.isArray(releases)) return [];
  return releases.map(parseSyncHelperRelease).filter(Boolean).sort((a, b) => compareVersions(a.version, b.version));
}

function findReleaseCandidates(releases, target = DEFAULT_TARGET, options = {}) {
  resolveTarget(target);
  if (!Array.isArray(releases)) return [];
  return releases.map(release => parseReleaseCandidate(release, target, options)).filter(Boolean).sort((a, b) => compareVersions(a.version, b.version));
}

function compareVersions(a, b) {
  const pa = a.split('.').map(Number);
  const pb = b.split('.').map(Number);
  for (let i = 0; i < Math.max(pa.length, pb.length); i++) {
    const va = pa[i] || 0;
    const vb = pb[i] || 0;
    if (va !== vb) return va - vb;
  }
  return 0;
}

const NO_DETAILS = 'Keine Details';

function toNote(version, name, body) {
  const text = typeof body === 'string' ? body.trim() : '';
  return { version, name: typeof name === 'string' ? name : '', body: text || NO_DETAILS };
}

// Release-Notes aller Kandidaten, die neuer als die installierte Version sind (bis einschliesslich
// der neuesten), neueste zuerst. Kandidaten stammen aus findReleaseCandidates (Draft/Prerelease schon gefiltert).
function selectReleaseNotes(candidates, currentVersion) {
  if (!Array.isArray(candidates)) return [];
  const current = String(currentVersion || '0.0.0');
  return candidates
    .filter(candidate => candidate && compareVersions(candidate.version, current) > 0)
    .sort((a, b) => compareVersions(b.version, a.version))
    .map(candidate => toNote(candidate.version, candidate.name, candidate.body));
}

function headerValue(response, name) {
  const value = response.headers && typeof response.headers.get === 'function' ? response.headers.get(name) : null;
  return value === null || value === undefined ? '' : String(value).trim();
}

const RATE_LIMIT_MAX_WAIT_MS = 24 * 60 * 60 * 1000;

// Erschöpftes GitHub-Abfragelimit (403/429 mit x-ratelimit-remaining: 0 oder retry-after) als erkennbarer Fehler,
// sonst null. Uhrzeit lokal als HH:MM aus x-ratelimit-reset (Unix-Sekunden) bzw. retry-after (Sekunden).
function rateLimitError(response, now = Date.now()) {
  if (response.status !== 403 && response.status !== 429) return null;
  const retryAfter = headerValue(response, 'retry-after');
  const exhausted = headerValue(response, 'x-ratelimit-remaining') === '0';
  if (!exhausted && !retryAfter) return null;
  const retrySeconds = /^\d+$/.test(retryAfter) ? Number(retryAfter) : NaN;
  const retryDate = retryAfter && !/^\d+$/.test(retryAfter) ? Date.parse(retryAfter) : NaN;
  const resetSeconds = /^\d+$/.test(headerValue(response, 'x-ratelimit-reset')) ? Number(headerValue(response, 'x-ratelimit-reset')) : NaN;
  let candidate = null;
  if (Number.isFinite(retrySeconds)) candidate = new Date(now + retrySeconds * 1000);
  else if (Number.isFinite(retryDate)) candidate = new Date(retryDate);
  else if (Number.isFinite(resetSeconds)) candidate = new Date(resetSeconds * 1000);
  // Nur plausible Zeitpunkte (gueltig, nicht in der Vergangenheit, hoechstens 24 h voraus) werden genannt.
  const delta = candidate ? candidate.getTime() - now : NaN;
  const resetAt = Number.isFinite(delta) && delta >= 0 && delta <= RATE_LIMIT_MAX_WAIT_MS ? candidate : null;
  const time = resetAt ? resetAt.toLocaleTimeString('de-DE', { hour: '2-digit', minute: '2-digit', hour12: false }) : '';
  const error = new Error(`GitHub-Abfragelimit erreicht. Bitte ${time ? `ab ${time} Uhr` : 'später'} erneut versuchen.`);
  error.code = 'RATE_LIMIT';
  error.resetAt = resetAt;
  return error;
}

async function fetchReleases(fetchImpl = fetch, apiUrl = RELEASES_API_URL) {
  const releases = [];
  for (let page = 1; ; page += 1) {
    const separator = apiUrl.includes('?') ? '&' : '?';
    const response = await fetchImpl(`${apiUrl}${separator}per_page=100&page=${page}`, {
      headers: { Accept: 'application/vnd.github+json', 'User-Agent': 'Streaming-Hub' },
      signal: AbortSignal.timeout(15000),
    });
    if (!response.ok) throw rateLimitError(response) || new Error(`GitHub Releases API ${response.status}`);
    const pageReleases = await response.json();
    if (!Array.isArray(pageReleases)) throw new Error('GitHub Releases API lieferte keine Release-Liste');
    releases.push(...pageReleases);
    if (pageReleases.length < 100) break;
  }
  return releases;
}

/** Wirft bei Windows (Code UNTRUSTED_RELEASE), wenn das neueste Release die Vertrauensprüfung nicht besteht. */
async function fetchReleaseCandidates(fetchImpl = fetch, apiUrl = RELEASES_API_URL, target = DEFAULT_TARGET, options = {}) {
  const spec = resolveTarget(target);
  const releases = await fetchReleases(fetchImpl, apiUrl);
  const candidates = findReleaseCandidates(releases, target, options);
  const untrusted = untrustedReleaseError(releases, spec, candidates, options);
  if (untrusted) throw untrusted;
  return candidates;
}

/** Neuestes gültiges Helfer-Release oder null. */
async function fetchLatestSyncHelperRelease(fetchImpl = fetch, apiUrl = RELEASES_API_URL) {
  return findSyncHelperReleases(await fetchReleases(fetchImpl, apiUrl)).at(-1) || null;
}

module.exports = { SYNC_HELPER_ASSET, SYNC_HELPER_TAG, parseSyncHelperRelease, findSyncHelperReleases, fetchLatestSyncHelperRelease, fetchReleases, ASSET_NAME, DEFAULT_TARGET, RELEASE_TARGETS, resolveTarget, targetKey, RELEASES_API_URL, compareVersions, fetchReleaseCandidates, findReleaseCandidates, parseReleaseCandidate, selectReleaseNotes, rateLimitError };
