// What an AI client is told: errors are errors, and too many calls are refused.
// callable-mcp-gateway.test.js runs the same through the gateway.

const assert = require("node:assert/strict");
const tools = require("../src/mcp/tools");
const { fakeDb, song, UID } = require("./helpers/mcp_fake_db");

const { runTool } = tools;

describe("MCP errors are errors", () => {
  for (const [tool, args, error] of [
    ["get_song", { id: "nope" }, /not_found/],
    ["get_song", {}, /id is required/],
    ["export_song", { id: "nope" }, /not_found/],
    ["export_song", {}, /id is required/],
    ["update_song", { id: "nope", song: { ourKey: "C" } }, /not_found/],
    ["create_song", { song: { ourKey: "C" } }, /invalid/],
  ]) {
    it(`${tool} ${JSON.stringify(args)}`, async () => {
      const out = await runTool(fakeDb(), UID, "write", tool, args);
      assert.match(String(out.error), error);
      assert.equal(out.status, 400);
      assert.equal(out.result, undefined);
    });
  }

  for (const [tool, args] of [
    ["create_song", { song: { title: "A", ourBPM: 500 } }],
    ["update_song", { id: "a", song: { ourBPM: 500 } }],
  ]) {
    it(`${tool} still says which field is wrong`, async () => {
      const db = fakeDb(Object.fromEntries([song("a")]));
      const { status, body } = await tools.answerCall(db, UID, "write", tool, args);
      assert.equal(status, 400);
      assert.equal(body.error, "invalid");
      assert.match(body.errors.join(" "), /ourBPM/);
    });
  }

  it("a check that finds a bad song is still a good answer", async () => {
    const out = await runTool(fakeDb(), UID, "read", "validate_song", { song: {} });
    assert.equal(out.result.valid, false);
  });

  it("a fault inside is logged, not shown", async () => {
    const db = fakeDb();
    db.runTransaction = async () => { throw new Error("secret detail"); };
    const logged = [];
    const log = console.error;
    console.error = (...args) => logged.push(args.map(String).join(" "));
    try {
      const out = await tools.answerCall(db, UID, "read", "list_songs", {});
      assert.deepEqual(out, { status: 500, body: { error: "internal" } });
    } finally {
      console.error = log;
    }
    assert.match(logged.join("\n"), /secret detail/);
  });
});

describe("MCP limit on calls", () => {
  it("refuses the 61st call in a minute, then lets the user go on", async () => {
    const db = fakeDb();
    const at = (now, uid = UID) => tools.takeCall(db, uid, now);
    for (let i = 0; i < 60; i++) assert.equal(await at(1000 + i), null);
    const refused = await at(31000);
    assert.equal(refused.status, 429);
    assert.match(refused.error, /30 seconds/);
    assert.equal(await at(31000, "u2"), null);
    assert.equal(await at(61000), null);
  });

  it("a refused call does nothing", async () => {
    const db = fakeDb({
      [`users/${UID}/mcpUsage/calls`]: { windowStart: Date.now(), count: 60 },
    });
    const { status } = await tools.answerCall(db, UID, "write", "create_song", {
      song: { title: "A" },
    });
    assert.equal(status, 429);
    assert.equal([...db.docs.keys()].some((p) => p.includes("/songs/")), false);
  });
});
