// The AI connector's side of song_fields.json: a full song is stored, read back,
// changed and exported without losing a field. The app's side runs in
// test/services/song_fields_test.dart.

const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { validateSong, LIMITS } = require("../src/mcp/song_schema");
const { runTool } = require("../src/mcp/tools");
const { fakeDb, UID } = require("./helpers/mcp_fake_db");

const { kept, limits } = JSON.parse(
  fs.readFileSync(path.resolve(__dirname, "../../song_fields.json"), "utf8"),
);
const path1 = `users/${UID}/songs/s1`;
// Fields a song that is linked to the catalog reads from the catalog.
const CATALOG_OWNED = ["title", "artist", "album", "durationMs", "isrc", "spotifyId", "musicbrainzId"];

const withoutIds = (field, value) => (field === "sections"
  ? value.map(({ id: _id, ...section }) => section) : value);
function assertFull(song, fields = Object.keys(kept)) {
  for (const field of fields) {
    assert.deepEqual(withoutIds(field, song[field]), withoutIds(field, kept[field]), field);
  }
}
const read = async (db, id) =>
  (await runTool(db, UID, "read", "get_song", { id })).result.song;

describe("song_fields.json and the AI connector", () => {
  it("uses the limits of the list", () => {
    assert.deepEqual(LIMITS, limits);
  });

  it("accepts every field without a warning", () => {
    const { valid, warnings, song } = validateSong(kept);
    assert.equal(valid, true);
    assert.deepEqual(warnings, []);
    assertFull(song);
  });

  it("creates a song and gives every field back", async () => {
    const db = fakeDb();
    const { result } = await runTool(db, UID, "write", "create_song", { song: kept });
    assertFull(await read(db, result.id));
  });

  for (const linked of [false, true]) {
    it(`changes every field of a ${linked ? "linked" : "plain"} song`, async () => {
      const old = {
        id: "s1", title: "Old", artist: "Old", accentBeats: 4, regularBeats: 1,
        beatModes: { "0-0": "accent", "3-0": "normal" },
      };
      const db = fakeDb({
        [path1]: linked
          ? {
            id: "s1", schemaVersion: 2, canonicalSongId: "c1",
            delta: { beatModes: old.beatModes }, materialized: old,
          }
          : old,
      });
      await runTool(db, UID, "write", "update_song", { id: "s1", song: kept });
      const fields = Object.keys(kept).filter((f) => !linked || !CATALOG_OWNED.includes(f));
      assertFull(await read(db, "s1"), fields);
      if (linked) assertFull(db.docs.get(path1).delta, fields);
    });
  }

  it("an import fills a beat pattern whole or not at all", async () => {
    const run = async (current) => {
      const db = fakeDb({
        [path1]: { id: "s1", title: kept.title, artist: kept.artist, ...current },
      });
      await runTool(db, UID, "write", "create_setlist_with_songs", {
        name: "Gig", entries: [{ type: "song", ...kept }],
      });
      const { accentBeats, regularBeats, beatModes } = await read(db, "s1");
      return { accentBeats, regularBeats, beatModes };
    };
    const { accentBeats, regularBeats, beatModes } = kept;
    assert.deepEqual(
      await run({ accentBeats: 4, regularBeats: 1, beatModes: {} }),
      { accentBeats, regularBeats, beatModes },
    );
    const own = { accentBeats: 5, regularBeats: 1, beatModes: {} };
    assert.deepEqual(await run(own), own);
  });
});
