// serverTime returns the server's current Unix time in milliseconds and no
// additional fields. Pure handler, so no emulator is needed.

const assert = require("node:assert/strict");
const { serverTimeHandler } = require("../src/time");

describe("serverTimeHandler", () => {
  it("returns the current time in milliseconds and no other keys", () => {
    const before = Date.now();
    const out = serverTimeHandler();
    const after = Date.now();

    assert.equal(typeof out.ms, "number");
    assert.ok(out.ms >= before - 1000 && out.ms <= after + 1000);
    assert.deepEqual(Object.keys(out).sort(), ["ms"]);
  });
});
