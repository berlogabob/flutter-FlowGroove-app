// A service that does not answer cannot keep an AI client waiting.

const assert = require("node:assert/strict");
const { workosUser } = require("../src/mcp/remote");

describe("MCP time limits", () => {
  const realFetch = global.fetch;
  // A service that never answers; only a time limit ends the wait.
  const silent = (url, { signal } = {}) => new Promise((resolve, reject) => {
    if (signal) signal.addEventListener("abort", () => reject(signal.reason));
  });
  let warn;
  let key;
  beforeEach(() => {
    global.fetch = silent;
    warn = console.warn;
    console.warn = () => {};
    key = process.env.WORKOS_API_KEY;
    process.env.WORKOS_API_KEY = "test-key";
  });
  afterEach(() => {
    global.fetch = realFetch;
    console.warn = warn;
    if (key === undefined) delete process.env.WORKOS_API_KEY;
    else process.env.WORKOS_API_KEY = key;
  });

  it("the sign-in lookup gives up", async () => {
    assert.equal(await workosUser("user_1", 20), null);
  });

  it("the local server gives up, and warns when something may be saved", async () => {
    const { callGateway } = await import("../../mcp/call_gateway.js");
    const call = (readOnly) => callGateway({
      url: "https://gateway.example", key: "k", tool: "t", args: {}, readOnly, timeoutMs: 20,
    });
    const write = await call(false);
    assert.equal(write.isError, true);
    assert.match(write.content[0].text, /may have been saved/);
    const read = await call(true);
    assert.equal(read.isError, true);
    assert.doesNotMatch(read.content[0].text, /may have been saved/);
  });
});
