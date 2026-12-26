const assert = require("node:assert/strict");
const admin = require("firebase-admin");
const functionsTestFactory = require("firebase-functions-test");

const projectId = "repsync-app-callable-test";
process.env.GCLOUD_PROJECT = process.env.GCLOUD_PROJECT || projectId;
process.env.FIREBASE_CONFIG = process.env.FIREBASE_CONFIG ||
  JSON.stringify({ projectId });

const functionsTest = functionsTestFactory({ projectId });
const canonical = require("../src/canonical");
const wrappedEnsureCanonicalSong = functionsTest.wrap(
  canonical.ensureCanonicalSong,
);
const db = admin.firestore();
const duplicateCanonicalMessage = "Duplicate canonical song matches found.";

describe("ensureCanonicalSong callable", function () {
  this.timeout(20000);

  after(async () => {
    await clearUsers();
    await clearCanonicalSongs();
    functionsTest.cleanup();
  });

  beforeEach(async () => {
    await clearUsers();
    await clearCanonicalSongs();
  });

  it("rejects unauthenticated callers", async () => {
    await assert.rejects(
      () => wrappedEnsureCanonicalSong({ data: { title: "Song", artist: "Artist" } }),
      (error) => error.code === "unauthenticated",
    );
  });

  it("rejects demo users", async () => {
    await assert.rejects(
      () => wrappedEnsureCanonicalSong({
        data: { title: "Song", artist: "Artist" },
        ...authContext("demo-user", { demo: true }),
      }),
      (error) => error.code === "failed-precondition",
    );
  });

  it("rejects users with demo accessRole in Firestore", async () => {
    await db.collection("users").doc("demo-user").set({ accessRole: "demo" });

    await assert.rejects(
      () => wrappedEnsureCanonicalSong({
        data: { title: "Song", artist: "Artist" },
        ...authContext("demo-user"),
      }),
      (error) => error.code === "failed-precondition",
    );
  });

  it("looks up exact external ids in MusicBrainz, ISRC, then Spotify order", async () => {
    await seedCanonicalSong("canonical-mb", {
      musicBrainzId: "mb-1",
      canonicalRevision: 3,
    });
    await seedCanonicalSong("canonical-isrc", {
      isrc: "isrc-1",
      canonicalRevision: 4,
    });
    await seedCanonicalSong("canonical-spotify", {
      spotifyId: "spotify-1",
      canonicalRevision: 5,
    });

    assert.deepEqual(
      await callEnsure({
        title: "Different",
        artist: "Different",
        musicBrainzId: "mb-1",
        isrc: "isrc-1",
        spotifyId: "spotify-1",
      }),
      { canonicalSongId: "canonical-mb", canonicalRevision: 3 },
    );
    assert.deepEqual(
      await callEnsure({ title: "Different", artist: "Different", isrc: "isrc-1" }),
      { canonicalSongId: "canonical-isrc", canonicalRevision: 4 },
    );
    assert.deepEqual(
      await callEnsure({
        title: "Different",
        artist: "Different",
        spotifyId: "spotify-1",
      }),
      { canonicalSongId: "canonical-spotify", canonicalRevision: 5 },
    );
  });

  it("rejects ambiguous external id matches", async () => {
    await seedCanonicalSong("canonical-mb-1", { musicBrainzId: "mb-dupe" });
    await seedCanonicalSong("canonical-mb-2", { musicBrainzId: "mb-dupe" });

    await assert.rejects(
      () => callEnsure({
        title: "Different",
        artist: "Different",
        musicBrainzId: "mb-dupe",
      }),
      isDuplicateCanonicalError,
    );
  });

  it("gives one entry to people who add one recording at the same moment", async () => {
    // The titles differ, so only the id says that it is the same recording.
    const added = await Promise.all(
      ["Song", "Song (Live)", "Song - Remastered"].map((title) =>
        callEnsure({ title, artist: "Artist", isrc: "USRC17607839" })),
    );

    assert.equal(await canonicalSongCount(), 1);
    assert.equal(new Set(added.map((song) => song.canonicalSongId)).size, 1);
  });

  for (const [field, stored, sent] of [
    ["isrc", "USRC17607839", " us-rc1-76-07839 "],
    ["isrc", "US-RC1-76-07839", "USRC17607839"],
    ["musicBrainzId", "550e8400-e29b-41d4-a716-446655440000",
      "550E8400-E29B-41D4-A716-446655440000"],
    ["spotifyId", "4uLU6hMCjMI75M1A2tKUQC",
      "https://open.spotify.com/track/4uLU6hMCjMI75M1A2tKUQC?si=abc"],
  ]) {
    it(`knows ${stored} written as ${sent}`, async () => {
      await seedCanonicalSong("known", { [field]: stored });
      const song = await callEnsure({
        title: "Different", artist: "Different", [field]: sent,
      });
      assert.equal(song.canonicalSongId, "known");
    });
  }

  it("stores external ids in one spelling", async () => {
    const { canonicalSongId } = await callEnsure({
      title: "Song",
      artist: "Artist",
      isrc: "us-rc1-76-07839",
      spotifyId: "spotify:track:4uLU6hMCjMI75M1A2tKUQC",
    });
    const doc = await db.collection("canonical_songs").doc(canonicalSongId).get();
    assert.equal(doc.data().isrc, "USRC17607839");
    assert.equal(doc.data().spotifyId, "4uLU6hMCjMI75M1A2tKUQC");
  });

  it("ignores a non-active canonical when deduping by external id", async () => {
    // Prod shape: an orphaned pre-Unicode-fix artifact shared MBID edf8d9b5 with
    // the real canonical, so every ensure for that recording threw. Retiring the
    // artifact to status "merged" has to make the lookup unambiguous again.
    await seedCanonicalSong("artifact", {
      musicBrainzId: "mb-shared",
      status: "merged",
      canonicalRevision: 1,
    });
    await seedCanonicalSong("real", {
      musicBrainzId: "mb-shared",
      canonicalRevision: 9,
    });

    assert.deepEqual(
      await callEnsure({ title: "Whatever", artist: "Whoever", musicBrainzId: "mb-shared" }),
      { canonicalSongId: "real", canonicalRevision: 9 },
    );
  });

  it("ignores a non-active canonical when deduping by normalized name", async () => {
    await seedCanonicalSong("artifact", {
      normalizedTitle: "shared song",
      normalizedArtist: "shared artist",
      status: "merged",
    });
    await seedCanonicalSong("real", {
      normalizedTitle: "shared song",
      normalizedArtist: "shared artist",
      canonicalRevision: 4,
    });

    assert.deepEqual(
      await callEnsure({ title: "Shared Song", artist: "Shared Artist" }),
      { canonicalSongId: "real", canonicalRevision: 4 },
    );
  });

  it("refuses a title or artist that normalizes to nothing", async () => {
    // Guards the root cause of the prod artifact: an empty normalization makes
    // the doc id degenerate to sha256("\n"), collecting unrelated songs.
    for (const payload of [
      { title: "!!!", artist: "Real Artist" },
      { title: "Real Title", artist: "???" },
      { title: "...", artist: "---" },
    ]) {
      await assert.rejects(
        () => callEnsure(payload),
        (error) => error.code === "invalid-argument" &&
          /at least one letter or digit/.test(error.message),
        `expected rejection for ${JSON.stringify(payload)}`,
      );
    }
    assert.equal(await canonicalSongCount(), 0);
  });

  it("accepts the rich metadata fields it used to hardcode as null", async () => {
    const result = await callEnsure({
      title: "Rich Song",
      artist: "Rich Artist",
      musicBrainzId: "mb-rich",
      musicBrainzWorkId: "work-rich",
      iswc: "T-123.456.789-0",
      album: "Rich Album",
      releaseYear: 1974,
      durationMs: 283000,
      genres: ["rock", "southern rock"],
      baseKey: "G",
      baseBpm: 98,
    });

    const data = (await db.collection("canonical_songs")
      .doc(result.canonicalSongId).get()).data();
    assert.equal(data.musicBrainzWorkId, "work-rich");
    assert.equal(data.iswc, "T-123.456.789-0");
    assert.equal(data.releaseYear, 1974);
    assert.deepEqual(data.genres, ["rock", "southern rock"]);
    assert.equal(data.baseKey, "G");
    assert.equal(data.baseBpm, 98);
  });

  it("falls back to normalized title and artist lookup", async () => {
    await seedCanonicalSong("canonical-normalized", {
      title: "Bohemian Rhapsody",
      artist: "Queen",
      normalizedTitle: "bohemian rhapsody",
      normalizedArtist: "queen",
      canonicalRevision: 8,
    });

    const result = await callEnsure({
      title: "  Bohemian Rhapsody!!! ",
      artist: " Queen ",
    });

    assert.deepEqual(result, {
      canonicalSongId: "canonical-normalized",
      canonicalRevision: 8,
    });
    assert.equal(await canonicalSongCount(), 1);
  });

  it("rejects ambiguous normalized title and artist matches", async () => {
    await seedCanonicalSong("canonical-normalized-1", {
      title: "Song",
      artist: "Artist",
      normalizedTitle: "same song",
      normalizedArtist: "same artist",
    });
    await seedCanonicalSong("canonical-normalized-2", {
      title: "Song",
      artist: "Artist",
      normalizedTitle: "same song",
      normalizedArtist: "same artist",
    });

    await assert.rejects(
      () => callEnsure({
        title: "Same Song",
        artist: "Same Artist",
      }),
      isDuplicateCanonicalError,
    );
  });

  it("keeps non-Latin songs on distinct canonical ids", async () => {
    const first = await callEnsure({
      title: "День рождения",
      artist: "Ленинград",
    });
    const second = await callEnsure({
      title: "День рождения",
      artist: "Ногу Свело!",
    });

    assert.notEqual(first.canonicalSongId, second.canonicalSongId);
    assert.equal(await canonicalSongCount(), 2);

    const created = await db
      .collection("canonical_songs")
      .doc(first.canonicalSongId)
      .get();
    assert.equal(created.data().normalizedTitle, "день рождения");
    assert.equal(created.data().normalizedArtist, "ленинград");
  });

  it("uses the transaction create path idempotently for normalized matches", async () => {
    const payload = {
      title: "  Concurrent Song! ",
      artist: " Concurrent Artist ",
      durationMs: 90000,
    };

    const results = await Promise.all([
      callEnsure(payload),
      callEnsure(payload),
      callEnsure(payload),
      callEnsure(payload),
    ]);

    assert.equal(new Set(results.map((result) => result.canonicalSongId)).size, 1);
    assert.deepEqual(
      results.map((result) => result.canonicalRevision),
      [1, 1, 1, 1],
    );
    assert.equal(await canonicalSongCount(), 1);
  });

  it("creates a canonical song with Dart-compatible schema defaults", async () => {
    const result = await callEnsure({
      title: "  New Song! ",
      artist: " New Artist ",
      musicBrainzId: "mb-new",
      album: "First Album",
      durationMs: 123456,
    });

    assert.equal(result.canonicalRevision, 1);
    assert.ok(result.canonicalSongId);

    const created = await db
      .collection("canonical_songs")
      .doc(result.canonicalSongId)
      .get();
    assert.equal(created.exists, true);
    assert.deepEqual(created.data(), {
      id: result.canonicalSongId,
      title: "New Song!",
      artist: "New Artist",
      artists: ["New Artist"],
      album: "First Album",
      releaseYear: null,
      durationMs: 123456,
      isrc: null,
      spotifyId: null,
      musicBrainzId: "mb-new",
      musicBrainzWorkId: null,
      iswc: null,
      normalizedTitle: "new song",
      normalizedArtist: "new artist",
      genres: [],
      disambiguation: null,
      schemaVersion: 1,
      canonicalRevision: 1,
      source: "musicbrainz",
      status: "active",
      createdBy: "user-1",
      baseKey: null,
      baseBpm: null,
      baseSections: [],
      baseAccentBeats: 4,
      baseRegularBeats: 1,
      baseBeatModes: [],
      baseLinks: [],
      createdAt: created.data().createdAt,
      updatedAt: created.data().updatedAt,
    });
  });
});

function authContext(uid, token = {}) {
  return { auth: { uid, token } };
}

function callEnsure(payload) {
  return wrappedEnsureCanonicalSong({ data: payload, ...authContext("user-1") });
}

function isDuplicateCanonicalError(error) {
  return error.code === "failed-precondition" &&
    error.message === duplicateCanonicalMessage;
}

async function seedCanonicalSong(id, values = {}) {
  await db.collection("canonical_songs").doc(id).set({
    id,
    title: values.title || "Song",
    artist: values.artist || "Artist",
    artists: [values.artist || "Artist"],
    album: null,
    durationMs: null,
    musicBrainzId: values.musicBrainzId || null,
    isrc: values.isrc || null,
    spotifyId: values.spotifyId || null,
    normalizedTitle: values.normalizedTitle || "song",
    normalizedArtist: values.normalizedArtist || "artist",
    schemaVersion: 1,
    canonicalRevision: values.canonicalRevision || 1,
    source: "manual",
    status: values.status || "active",
    createdBy: "seed",
    baseKey: null,
    baseBpm: null,
    baseSections: [],
    baseAccentBeats: 4,
    baseRegularBeats: 1,
    baseBeatModes: [],
    baseLinks: [],
    createdAt: admin.firestore.FieldValue.serverTimestamp(),
    updatedAt: admin.firestore.FieldValue.serverTimestamp(),
  });
}

async function clearCanonicalSongs() {
  const snapshot = await db.collection("canonical_songs").get();
  await Promise.all(snapshot.docs.map((doc) => doc.ref.delete()));
}

async function clearUsers() {
  const snapshot = await db.collection("users").get();
  await Promise.all(snapshot.docs.map((doc) => doc.ref.delete()));
}

async function canonicalSongCount() {
  const snapshot = await db.collection("canonical_songs").get();
  return snapshot.size;
}
