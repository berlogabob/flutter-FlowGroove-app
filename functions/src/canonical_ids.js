/**
 * How catalog songs are told apart: one spelling for titles, artists and
 * external ids. Shared by the callables and the migration scripts. Pure, and
 * apart from canonical.js, which connects to the default project when loaded.
 */

function cleanString(value) {
  return typeof value === "string" ? value.trim() : "";
}

// Unicode-aware: an ASCII-only filter normalized every Cyrillic title AND artist
// to "", so all of them collapsed onto one canonical id (and the app then showed
// the first such song's title/artist for every one of them).
function normalize(value) {
  return cleanString(value)
    .toLowerCase()
    .replace(/[^\p{L}\p{N}\s]/gu, "")
    .replace(/\s+/g, " ")
    .trim();
}

function normalizeMusicBrainzId(value) {
  return cleanString(value).toLowerCase();
}

function normalizeIsrc(value) {
  return cleanString(value).replace(/[^a-z0-9]/gi, "").toUpperCase();
}

function normalizeSpotifyId(value) {
  const cleaned = cleanString(value);
  if (!cleaned) return "";

  const uriMatch = cleaned.match(/^spotify:track:([^:?/#]+)/i);
  if (uriMatch) return uriMatch[1].trim();

  if (/^https?:\/\//i.test(cleaned)) {
    try {
      const url = new URL(cleaned);
      const segments = url.pathname.split("/").filter(Boolean);
      const trackIndex = segments.findIndex((segment) => {
        return segment.toLowerCase() === "track";
      });
      if (trackIndex >= 0 && segments[trackIndex + 1]) {
        return segments[trackIndex + 1].trim();
      }
    } catch {
      return cleaned;
    }
  }

  return cleaned.replace(/[?#].*$/, "").trim();
}

/** By field of a catalog song, in the order they are looked up. */
const EXTERNAL_IDS = {
  musicBrainzId: normalizeMusicBrainzId,
  isrc: normalizeIsrc,
  spotifyId: normalizeSpotifyId,
};

/** The spellings of one id that catalog songs may be stored with. */
function storedSpellings(field, value) {
  const id = EXTERNAL_IDS[field](value);
  const older = {
    musicBrainzId: [id.toUpperCase()],
    isrc: [
      id.toLowerCase(),
      id.replace(/^(..)(...)(..)(.{5})$/, "$1-$2-$3-$4"),
    ],
    spotifyId: [`spotify:track:${id}`, `https://open.spotify.com/track/${id}`],
  }[field];
  return [...new Set([id, cleanString(value), ...older])];
}

/** A merged or hidden catalog song takes no part in matching. */
function isActive(doc) {
  return ((doc.data() || {}).status || "active") === "active";
}

module.exports = {
  EXTERNAL_IDS,
  cleanString,
  isActive,
  normalize,
  normalizeIsrc,
  normalizeMusicBrainzId,
  normalizeSpotifyId,
  storedSpellings,
};
