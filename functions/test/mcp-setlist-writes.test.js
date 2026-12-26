// Adding songs to a setlist keeps what somebody else adds, and reads only the
// songs it was given.

const assert = require("node:assert/strict");
const { runTool } = require("../src/mcp/tools");
const { fakeDb, song, UID } = require("./helpers/mcp_fake_db");

describe("MCP setlist writes", () => {
  it("keep a song somebody else adds at the same moment", async () => {
    const path = `users/${UID}/setlists/sl`;
    const db = fakeDb({
      ...Object.fromEntries([song("mine")]),
      [path]: { songIds: ["old"], items: [{ id: "i0", songId: "old" }] },
    });
    db.onRead = (read) => {
      if (read !== path) return;
      db.onRead = null;
      db.write(path, {
        songIds: ["old", "theirs"],
        items: [{ id: "i0", songId: "old" }, { id: "i1", songId: "theirs" }],
      });
    };
    const out = await runTool(db, UID, "write", "add_songs_to_setlist", {
      id: "sl", songIds: ["mine"],
    });
    assert.deepEqual(db.docs.get(path).songIds, ["old", "theirs", "mine"]);
    assert.deepEqual(db.docs.get(path).items.map((i) => i.songId), ["old", "theirs", "mine"]);
    assert.equal(out.result.songCount, 3);
  });

  for (const [tool, args] of [
    ["create_setlist", { name: "Gig" }],
    ["add_songs_to_setlist", { id: "sl" }],
  ]) {
    it(`${tool} looks up only the songs it was given`, async () => {
      const db = fakeDb({
        ...Object.fromEntries([song("a"), song("b")]),
        [`users/${UID}/setlists/sl`]: { songIds: [], items: [] },
      });
      const out = await runTool(db, UID, "write", tool, {
        ...args, songIds: ["b", "ghost", "a", "b", "x/y"],
      });
      assert.deepEqual(db.scans, []);
      assert.equal(out.result.songCount, 3);
      assert.deepEqual(out.result.ignoredSongIds, ["ghost", "x/y"]);
    });
  }
});
