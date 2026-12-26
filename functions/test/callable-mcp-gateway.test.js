const assert = require("node:assert/strict");
const admin = require("firebase-admin");
const functionsTestFactory = require("firebase-functions-test");

const projectId = "repsync-app-callable-test";
process.env.GCLOUD_PROJECT = process.env.GCLOUD_PROJECT || projectId;
process.env.FIREBASE_CONFIG =
  process.env.FIREBASE_CONFIG || JSON.stringify({ projectId });

const functionsTest = functionsTestFactory({ projectId });
const gateway = require("../src/mcp/gateway");
const keys = require("../src/mcp/keys");
const db = admin.firestore();

function mockRes() {
  return {
    _s: 200,
    _j: null,
    status(c) {
      this._s = c;
      return this;
    },
    json(p) {
      this._j = p;
      return this;
    },
  };
}
function mockReq(token, tool, args) {
  return {
    method: "POST",
    body: tool ? { tool, args: args || {} } : {},
    get(h) {
      return h.toLowerCase() === "authorization" && token
        ? `Bearer ${token}`
        : undefined;
    },
  };
}
async function seedKey(uid, scope) {
  const token = `fg_test_${uid}_${scope}`;
  await db.collection("users").doc(uid).set({ accessRole: "member" }, { merge: true });
  await db.collection("apiKeys").doc(keys._hashToken(token)).set({ uid, scope });
  return token;
}
async function clear() {
  const ak = await db.collection("apiKeys").get();
  await Promise.all(ak.docs.map((d) => d.ref.delete()));
  const us = await db.collection("users").get();
  await Promise.all(us.docs.map((d) => db.recursiveDelete(d.ref)));
}

describe("MCP gateway", function () {
  this.timeout(20000);
  beforeEach(clear);
  after(async () => {
    await clear();
    functionsTest.cleanup();
  });

  it("401 without a valid key", async () => {
    const res = mockRes();
    await gateway.handle(mockReq(null, "list_songs"), res);
    assert.equal(res._s, 401);
  });

  it("read key: list is empty, create is forbidden", async () => {
    const token = await seedKey("u1", "read");
    let res = mockRes();
    await gateway.handle(mockReq(token, "list_songs"), res);
    assert.equal(res._s, 200);
    assert.deepEqual(res._j.songs, []);

    res = mockRes();
    await gateway.handle(mockReq(token, "create_song", { song: { title: "X" } }), res);
    assert.equal(res._s, 403);
  });

  it("write key: create validates + writes; list/get reflect it", async () => {
    const token = await seedKey("u2", "write");

    // invalid BPM rejected
    let res = mockRes();
    await gateway.handle(
      mockReq(token, "create_song", { song: { title: "Bad", ourBPM: 500 } }),
      res,
    );
    assert.equal(res._j.error, "invalid");

    // valid create
    res = mockRes();
    await gateway.handle(
      mockReq(token, "create_song", {
        song: {
          title: "Zombie",
          ourKey: "Em",
          sections: [{ name: "Verse", chordChart: "[Em]hi" }],
        },
      }),
      res,
    );
    assert.equal(res._s, 200);
    const id = res._j.id;
    assert.ok(id);

    // list reflects it
    res = mockRes();
    await gateway.handle(mockReq(token, "list_songs"), res);
    assert.equal(res._j.songs.length, 1);
    assert.equal(res._j.songs[0].title, "Zombie");

    // get returns the chord chart
    res = mockRes();
    await gateway.handle(mockReq(token, "get_song", { id }), res);
    assert.equal(res._j.song.sections[0].chordChart, "[Em]hi");

    // stored section carries an id (Flutter Section model requires it)
    const doc = await db.collection("users").doc("u2").collection("songs").doc(id).get();
    assert.ok(doc.data().sections[0].id);
  });

  it("unknown tool → 400", async () => {
    const token = await seedKey("u1", "read");
    const res = mockRes();
    await gateway.handle(mockReq(token, "nuke_everything"), res);
    assert.equal(res._s, 400);
  });

  const send = async (token, tool, args) => {
    const res = mockRes();
    await gateway.handle(mockReq(token, tool, args), res);
    return { status: res._s, body: res._j };
  };
  const songsOf = (uid) => db.collection("users").doc(uid).collection("songs");

  it("a missing song is an error answer", async () => {
    const token = await seedKey("u3", "write");
    for (const [tool, args] of [
      ["get_song", { id: "nope" }],
      ["export_song", { id: "nope" }],
      ["update_song", { id: "nope", song: { ourKey: "C" } }],
    ]) {
      assert.deepEqual(
        await send(token, tool, args),
        { status: 400, body: { error: "not_found" } },
        tool,
      );
    }
  });

  it("a refused song is an error answer that says what is wrong", async () => {
    const token = await seedKey("u3", "write");
    const out = await send(token, "create_song", { song: { title: "Bad", ourBPM: 500 } });
    assert.equal(out.status, 400);
    assert.equal(out.body.error, "invalid");
    assert.match(out.body.errors.join(" "), /ourBPM/);
  });

  it("201 songs: the list says there is more, and gives the rest", async () => {
    const token = await seedKey("u4", "read");
    const batch = db.batch();
    for (let i = 0; i < 201; i++) {
      const id = `s${String(i).padStart(3, "0")}`;
      batch.set(songsOf("u4").doc(id), { id, title: id });
    }
    await batch.commit();
    const first = (await send(token, "list_songs")).body;
    assert.equal(first.songs.length, 200);
    assert.equal(first.more, true);
    const rest = (await send(token, "list_songs", { after: first.next })).body;
    assert.deepEqual(rest.songs.map((s) => s.id), ["s200"]);
    assert.equal("more" in rest, false);
  });

  it("songs added to one setlist at the same moment all stay", async () => {
    const token = await seedKey("u5", "write");
    const ids = ["a", "b", "c", "d"];
    await Promise.all(ids.map((id) => songsOf("u5").doc(id).set({ id, title: id })));
    const setlist = db.collection("users").doc("u5").collection("setlists").doc("sl");
    await setlist.set({ id: "sl", songIds: [], items: [] });
    await Promise.all(
      ids.map((id) => send(token, "add_songs_to_setlist", { id: "sl", songIds: [id, "ghost"] })),
    );
    const saved = (await setlist.get()).data();
    assert.deepEqual([...saved.songIds].sort(), ids);
    assert.deepEqual(saved.items.map((i) => i.songId).sort(), ids);
  });

  it("too many calls in a minute are refused, for that user only", async () => {
    const token = await seedKey("u6", "read");
    let last;
    let calls = 0;
    do {
      last = await send(token, "validate_song", { song: { title: "X" } });
      calls += 1;
    } while (last.status === 200 && calls < 70);
    assert.equal(last.status, 429);
    assert.equal(calls, 61);
    const other = await seedKey("u7", "read");
    assert.equal((await send(other, "list_songs")).status, 200);
  });

  it("a fault inside does not show its details", async () => {
    const token = await seedKey("u8", "read");
    assert.deepEqual(
      await send(token, "get_song", { id: "a/b" }),
      { status: 500, body: { error: "internal" } },
    );
  });
});
