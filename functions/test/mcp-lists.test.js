// A list that is cut says so and tells how to get the rest.

const assert = require("node:assert/strict");
const { runTool } = require("../src/mcp/tools");
const { fakeDb, song, UID } = require("./helpers/mcp_fake_db");

const many = (n, make) => Object.fromEntries(
  Array.from({ length: n }, (_, i) => make(`x${String(i).padStart(3, "0")}`)),
);

describe("MCP lists say when they are cut", () => {
  const band = { name: "B", memberUids: [UID] };
  for (const [tool, args, key, size, make] of [
    ["list_songs", {}, "songs", 200, song],
    ["list_band_songs", { bandId: "b" }, "songs", 200, (id) => [`bands/b/songs/${id}`, { title: id }]],
    ["list_bands", {}, "bands", 100, (id) => [`bands/${id}`, band]],
    ["list_setlists", {}, "setlists", 100, (id) => [`users/${UID}/setlists/${id}`, { name: id }]],
    ["list_personal_setlists", {}, "setlists", 100,
      (id) => [`users/${UID}/setlists/${id}`, { name: id }]],
  ]) {
    const seed = (n) => fakeDb({
      ...(tool === "list_band_songs" ? { "bands/b": band } : {}),
      ...many(n, make),
    });
    it(`${tool}: ${size} is all, ${size + 1} has more`, async () => {
      const all = (await runTool(seed(size), UID, "read", tool, args)).result;
      assert.equal(all[key].length, size);
      assert.deepEqual(Object.keys(all), [key]);

      const db = seed(size + 1);
      const first = (await runTool(db, UID, "read", tool, args)).result;
      assert.equal(first[key].length, size);
      assert.equal(first.more, true);
      const rest = (await runTool(db, UID, "read", tool, { ...args, after: first.next })).result;
      assert.equal(rest[key].length, 1);
      assert.equal("more" in rest, false);
    });
  }

  it("a place in the list that cannot exist is an error", async () => {
    const out = await runTool(fakeDb(), UID, "read", "list_songs", { after: "a/b" });
    assert.equal(out.status, 400);
  });
});
