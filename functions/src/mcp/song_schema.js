/**
 * Server-side validator for FlowGroove Song JSON (see SONG_JSON_SCHEMA.md at repo root).
 * Mirrors the Dart client validator (lib/services/json/song_json_codec.dart) against
 * the same documented schema. song_fields.json at the repo root lists the fields
 * and limits; tests on both sides fail when a validator leaves one out.
 */
const SCHEMA_VERSION = 1;
// Case-insensitive on purpose. The old anchored /^[A-G][#b]?m?$/ required an
// uppercase root, which meant the Flutter form's own output was rejected here:
// SongFormData._buildKey used to emit lowercase minors ("dm"), so the app failed
// its own server-side validator. Normalising instead of rejecting also converges
// the four independent key conventions in this repo (form, CSV schema, filter
// chips, this file) on one stored spelling.
const KEY_RE = /^([A-G])([#b]?)(m?)$/i;
const KNOWN = new Set([
  "id", "title", "artist", "originalKey", "ourKey", "originalBPM", "ourBPM",
  "capo",
  "notes", "tags", "spotifyUrl", "links", "youtubeUrl", "sections",
  "spotifyId", "musicbrainzId", "isrc", "album", "durationMs",
  "accentBeats", "regularBeats", "beatModes", "deezerId",
  "defaultTuningPresetId", "variantType", "variantOf",
]);
const LIMITS = { bpm: [1, 400], beats: [1, 64], capo: [0, 12] };
const BEAT_MODES = ["normal", "accent", "silent"]; // lib/models/beat_mode.dart

// NaN for anything that is not a number or a number written as text: Number()
// alone turns null, "" and [] into 0.
function toNumber(value) {
  if (typeof value === "string" && value.trim()) return Number(value);
  return typeof value === "number" ? value : NaN;
}

/**
 * The beat pattern as it is stored, { "beat-subdivision": mode }, from that or
 * from rows of modes. Firestore cannot hold nested arrays.
 */
function beatPattern(value) {
  const cells = Array.isArray(value)
    ? value.flatMap((row, i) => (Array.isArray(row) ? row : [])
      .map((mode, j) => [`${i}-${j}`, mode]))
    : Object.entries(typeof value === "object" && value !== null ? value : {});
  const good = cells.filter(([key, mode]) => {
    const [, beat, sub] = /^(\d{1,2})-(\d{1,2})$/.exec(key) || [];
    return beat < LIMITS.beats[1] && sub < LIMITS.beats[1] && BEAT_MODES.includes(mode);
  });
  return { cells: Object.fromEntries(good), dropped: cells.length - good.length };
}

/**
 * Canonical spelling for a musical key, or null if it is not one.
 *
 * Uppercase root, lowercase accidental, lowercase minor marker: "dm" -> "Dm",
 * "ABM" -> "Abm", "c#M" -> "C#m". Enharmonics are deliberately preserved — Ab
 * and G# are the same pitch but not the same notation choice, so folding them
 * would overwrite the writer's intent.
 */
function normalizeKey(value) {
  if (typeof value !== "string") return null;
  const match = KEY_RE.exec(value.trim());
  if (!match) return null;
  const root = match[1].toUpperCase();
  const accidental = match[2] === "" ? "" : (match[2] === "#" ? "#" : "b");
  const minor = match[3] === "" ? "" : "m";
  return `${root}${accidental}${minor}`;
}

/**
 * Validates one raw song object. Returns { valid, errors, warnings, song }.
 * `song` is a normalized, storable subset (no id/timestamps) when valid.
 */
function validateSong(raw) {
  const errors = [];
  const warnings = [];

  if (typeof raw !== "object" || raw === null || Array.isArray(raw)) {
    return { valid: false, errors: ["song must be an object"], warnings, song: null };
  }

  const title = typeof raw.title === "string" ? raw.title.trim() : "";
  if (!title) errors.push("title is required");

  const key = (field) => {
    const v = raw[field];
    if (v == null) return null;
    const normalized = normalizeKey(v);
    if (normalized === null) {
      // A warning, not an error. An unusable key should not sink an otherwise
      // good song — an AI or ChordPro import that sends "Cmaj7" is better served
      // by storing the rest of the song and saying so.
      warnings.push(`ignored unparseable ${field} "${v}" (expected like C, G#, Am, Bbm)`);
      return null;
    }
    if (normalized !== v) {
      warnings.push(`normalized ${field} "${v}" to "${normalized}"`);
    }
    return normalized;
  };
  const whole = (field, [min, max]) => {
    const v = raw[field];
    if (v == null) return null;
    const n = Math.round(toNumber(v));
    if (!(n >= min && n <= max)) {
      errors.push(`invalid ${field} "${v}" (expected ${min}-${max})`);
      return null;
    }
    return n;
  };

  const originalKey = key("originalKey");
  const ourKey = key("ourKey");
  const originalBPM = whole("originalBPM", LIMITS.bpm);
  const ourBPM = whole("ourBPM", LIMITS.bpm);
  const capo = whole("capo", LIMITS.capo);
  const accentBeats = whole("accentBeats", LIMITS.beats);
  const regularBeats = whole("regularBeats", LIMITS.beats);
  const beatModes = beatPattern(raw.beatModes);
  if (beatModes.dropped) {
    warnings.push(`ignored ${beatModes.dropped} unusable cell(s) in beatModes`);
  }
  const durationMs = Math.round(toNumber(raw.durationMs));
  const hasDuration = Number.isFinite(durationMs) && durationMs > 0;
  if (raw.durationMs != null && !hasDuration) {
    warnings.push(`ignored durationMs "${raw.durationMs}" (expected a number above 0)`);
  }

  const tags = Array.isArray(raw.tags)
    ? raw.tags.filter((t) => typeof t === "string")
    : [];
  const sections = Array.isArray(raw.sections)
    ? raw.sections
        .filter((s) => s && typeof s === "object")
        .map((s) => ({
          // Identity and colour pass through; tools.js decides whether the id
          // belongs to a section the song already has.
          ...(typeof s.id === "string" && s.id ? { id: s.id } : {}),
          ...(Number.isInteger(s.colorValue) ? { colorValue: s.colorValue } : {}),
          name: typeof s.name === "string" && s.name.trim() ? s.name.trim() : "Section",
          duration: Number.isFinite(Number(s.duration))
            ? Math.max(1, Math.round(Number(s.duration)))
            : 1,
          notes: typeof s.notes === "string" ? s.notes : "",
          ...(typeof s.chordChart === "string" && s.chordChart
            ? { chordChart: s.chordChart }
            : {}),
        }))
    : [];

  // Links per lib/models/link.dart: { type, url, title? }, type defaults "other".
  // A bare `youtubeUrl` (what LLMs volunteer) folds in as a youtube_original link.
  const links = (Array.isArray(raw.links) ? raw.links : [])
    .filter((l) => l && typeof l === "object" && typeof l.url === "string" && l.url.trim())
    .map((l) => ({
      type: typeof l.type === "string" && l.type ? l.type : "other",
      url: l.url.trim(),
      ...(typeof l.title === "string" && l.title ? { title: l.title } : {}),
    }));
  if (typeof raw.youtubeUrl === "string" && raw.youtubeUrl.trim() &&
      !links.some((l) => l.url === raw.youtubeUrl.trim())) {
    links.push({ type: "youtube_original", url: raw.youtubeUrl.trim() });
  }

  const unknown = Object.keys(raw).filter((k) => !KNOWN.has(k));
  if (unknown.length) warnings.push(`ignored unknown field(s): ${unknown.join(", ")}`);

  if (errors.length) return { valid: false, errors, warnings, song: null };

  const str = (f) => (typeof raw[f] === "string" && raw[f] ? raw[f] : undefined);
  const song = {
    title,
    artist: typeof raw.artist === "string" ? raw.artist.trim() : "",
  };
  if (originalKey) song.originalKey = originalKey;
  if (ourKey) song.ourKey = ourKey;
  if (originalBPM != null) song.originalBPM = originalBPM;
  if (ourBPM != null) song.ourBPM = ourBPM;
  if (capo != null) song.capo = capo;
  if (str("notes")) song.notes = raw.notes;
  if (tags.length) song.tags = tags;
  if (str("spotifyUrl")) song.spotifyUrl = raw.spotifyUrl;
  if (links.length) song.links = links;
  if (sections.length) song.sections = sections;
  if (str("album")) song.album = raw.album;
  if (str("spotifyId")) song.spotifyId = raw.spotifyId;
  if (str("musicbrainzId")) song.musicbrainzId = raw.musicbrainzId;
  if (str("isrc")) song.isrc = raw.isrc;
  if (hasDuration) song.durationMs = durationMs;
  if (accentBeats != null) song.accentBeats = accentBeats;
  if (regularBeats != null) song.regularBeats = regularBeats;
  if (Object.keys(beatModes.cells).length) song.beatModes = beatModes.cells;
  for (const f of ["deezerId", "defaultTuningPresetId", "variantType", "variantOf"]) {
    if (str(f)) song[f] = raw[f];
  }

  return { valid: true, errors, warnings, song };
}

module.exports = { validateSong, normalizeKey, SCHEMA_VERSION, LIMITS };
