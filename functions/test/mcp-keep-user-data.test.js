// The MCP tools add to what people already wrote; they must not drop it.
// Pure functions of (db, uid, args), so a fake db is enough: no emulator.

const assert = require("node:assert/strict");
const { runTool } = require("../src/mcp/tools");

const UID = "u1";

// users/{uid}/{songs,setlists} with real merge semantics, so a test can read
// the document that ends up stored rather than only the last write.
function fakeDb({ songs = [], setlists = [] } = {}) {
  const store = {
    songs: new Map(songs.map((s) => [s.id, s])),
    setlists: new Map(setlists.map((s) => [s.id, s])),
  };
  const col = (name) => {
    store[name] ??= new Map();
    const docs = store[name];
    const snap = () => ({ docs: [...docs].map(([id, d]) => ({ id, data: () => d })) });
    return {
      doc: (id = "commit") => ({
        id,
        set: async (v, opts) => {
          docs.set(id, opts && (opts.merge || opts.mergeFields) ? { ...docs.get(id), ...v } : v);
        },
        get: async () => ({ id, exists: docs.has(id), data: () => docs.get(id) }),
        collection: (sub) => col(`${name}/${sub}`),
      }),
      limit: () => ({ get: async () => snap() }),
    };
  };
  const db = {
    collection: () => ({
      doc: () => ({ get: async () => ({ exists: false }), collection: col }),
    }),
    batch: () => {
      const ops = [];
      return {
        set: (ref, v, opts) => ops.push(() => ref.set(v, opts)),
        commit: async () => { for (const op of ops) await op(); },
      };
    },
  };
  return { db, store };
}

const linked = (fields) => ({
  id: "s1",
  schemaVersion: 2,
  canonicalSongId: "c1",
  baseRevision: 1,
  delta: { ...fields },
  materialized: { id: "s1", title: "Venus", artist: "Shocking Blue", ...fields },
});
const flat = (fields) => ({ id: "s1", title: "Venus", artist: "Shocking Blue", ...fields });
const shown = (store) => store.songs.get("s1").materialized || store.songs.get("s1");

for (const [kind, make] of [["plain", flat], ["linked", linked]]) {
  const update = (db, song) => runTool(db, UID, "write", "update_song", { id: "s1", song });

  describe(`create_setlist_with_songs on an existing ${kind} song`, () => {
    const importList = (db, ...entries) => runTool(db, UID, "write", "create_setlist_with_songs", {
      name: "Gig",
      entries: entries.map((e) => ({ type: "song", title: "Venus", artist: "Shocking Blue", ...e })),
    });
    const written = {
      ourKey: "Em",
      ourBPM: 120,
      notes: "Watch the drummer",
      tags: ["ready"],
      links: [{ type: "tabs", url: "https://tabs.example/x" }],
      sections: [{ id: "sec1", name: "Verse", duration: 4, notes: "", chordChart: "[Em]A goddess" }],
    };

    it("replaces nothing that is already written", async () => {
      const { db, store } = fakeDb({ songs: [make(written)] });
      const out = await importList(db, {
        ourKey: "Am",
        ourBPM: 90,
        notes: "rough",
        tags: ["import"],
        links: [{ url: "https://other.example" }],
        sections: [{ name: "A", chordChart: "Am" }],
      });
      for (const [field, value] of Object.entries(written)) {
        assert.deepEqual(shown(store)[field], value, field);
      }
      assert.equal(out.result.songsUpdated, 0);
      assert.match(out.result.warnings.join(" "), /Venus.*ourKey/);
    });

    it("fills empty fields, and the first entry wins for a song listed twice", async () => {
      const { db, store } = fakeDb({ songs: [make({ ourKey: "Em", notes: "", sections: [] })] });
      await importList(
        db,
        { ourKey: "Am", ourBPM: 90, sections: [{ name: "Verse", chordChart: "Em" }] },
        { ourBPM: 200 },
      );
      assert.equal(shown(store).ourKey, "Em");
      assert.equal(shown(store).ourBPM, 90);
      assert.equal(shown(store).sections[0].chordChart, "Em");
      assert.ok(shown(store).sections[0].id);
    });
  });

  if (kind === "linked") {
    it("an import says which fields a linked song cannot take", async () => {
      const { db, store } = fakeDb({ songs: [make({})] });
      const out = await runTool(db, UID, "write", "create_setlist_with_songs", {
        name: "Gig",
        entries: [{ title: "Venus", artist: "Shocking Blue", ourKey: "Em", isrc: "X1" }],
      });
      assert.equal(shown(store).ourKey, "Em");
      assert.equal(shown(store).isrc, undefined);
      assert.match(out.result.warnings.join(" "), /not saved: Venus \(isrc\)/);
    });
  }

  describe(`section identity on a ${kind} song`, () => {
    const sections = [
      { id: "i", name: "Intro", duration: 2, notes: "", colorValue: 4283215696 },
      { id: "v1", name: "Solo", duration: 4, notes: "" },
      { id: "v2", name: "Solo", duration: 4, notes: "" },
    ];

    it("enrich_song keeps ids and colours when it adds lyrics", async () => {
      const { db, store } = fakeDb({ songs: [make({ sections })] });
      await runTool(db, UID, "write", "enrich_song", { id: "s1" }, {
        resolveTrack: async () => ({
          found: true,
          title: "Venus",
          artist: "Shocking Blue",
          sections: [{ name: "Verse 1", chart: "A goddess" }],
        }),
      });
      const saved = shown(store).sections;
      assert.deepEqual(saved.slice(0, 3), sections);
      assert.equal(saved.length, 4);
      assert.ok(saved[3].id);
    });

    it("a song read with get_song can be sent back without changing its sections", async () => {
      const { db, store } = fakeDb({ songs: [make({ sections })] });
      const got = await runTool(db, UID, "read", "get_song", { id: "s1" });
      await update(db, { sections: got.result.song.sections });
      assert.deepEqual(shown(store).sections, sections);
    });

    it("matches sections sent without an id by name, in order", async () => {
      const { db, store } = fakeDb({ songs: [make({ sections })] });
      await update(db, {
        sections: [
          { name: "Solo", chordChart: "Em" },
          { name: "Bridge" },
          { name: "intro" },
          { name: "Solo" },
        ],
      });
      const saved = shown(store).sections;
      assert.equal(saved[0].id, "v1");
      assert.ok(!["i", "v1", "v2"].includes(saved[1].id));
      assert.equal(saved[2].id, "i");
      assert.equal(saved[2].colorValue, 4283215696);
      assert.equal(saved[3].id, "v2");
    });

    it("a section that names its id wins over one matched by name", async () => {
      const { db, store } = fakeDb({ songs: [make({ sections })] });
      await update(db, { sections: [{ name: "Solo" }, { id: "v1", name: "Big solo" }] });
      assert.deepEqual(shown(store).sections.map((s) => s.id), ["v2", "v1"]);
    });

    it("gives an unknown or repeated id a new one", async () => {
      const { db, store } = fakeDb({ songs: [make({ sections })] });
      await update(db, {
        sections: [{ id: "i", name: "X" }, { id: "i", name: "Y" }, { id: "1", name: "Z" }],
      });
      const ids = shown(store).sections.map((s) => s.id);
      assert.equal(ids[0], "i");
      assert.equal(new Set(ids).size, 3);
      assert.ok(!ids.includes("1"));
    });
  });

  describe(`youtubeUrl on a ${kind} song`, () => {
    const links = [{ type: "tabs", url: "https://tabs.example/x", title: "Tabs" }];
    const video = { type: "youtube_original", url: "https://youtu.be/a" };

    it("is added to the links already stored, once", async () => {
      const { db, store } = fakeDb({ songs: [make({ links })] });
      await update(db, { youtubeUrl: video.url });
      await update(db, { youtubeUrl: video.url });
      assert.deepEqual(shown(store).links, [...links, video]);
    });

    it("still replaces the list when links is sent too", async () => {
      const { db, store } = fakeDb({ songs: [make({ links })] });
      await update(db, { youtubeUrl: video.url, links: [] });
      assert.deepEqual(shown(store).links, [video]);
    });
  });
}
