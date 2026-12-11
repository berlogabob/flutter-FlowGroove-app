// The remote MCP server picks the Firebase account by EMAIL, so the email is the
// whole authorization decision. An unverified address (someone signed up at the
// identity provider with an email they do not own) must never select an account.

const assert = require("node:assert/strict");
const { verifiedEmail } = require("../src/mcp/remote");

const lookupOf = (user) => async () => user;
const noLookup = async () => {
  throw new Error("lookup should not be called");
};

describe("mcpRemote verifiedEmail", () => {
  it("uses a token email claim only when it is verified", async () => {
    assert.equal(
      await verifiedEmail({ sub: "u1", email: "a@example.com", email_verified: true }, noLookup),
      "a@example.com",
    );
  });

  it("ignores an unverified token email and falls back to the provider record", async () => {
    assert.equal(
      await verifiedEmail(
        { sub: "u1", email: "victim@example.com" },
        lookupOf({ email: "victim@example.com", email_verified: false }),
      ),
      null,
    );
    assert.equal(
      await verifiedEmail(
        { sub: "u1", email: "victim@example.com", email_verified: false },
        lookupOf({ email: "me@example.com", email_verified: true }),
      ),
      "me@example.com",
    );
  });

  it("rejects a provider user whose email is not verified", async () => {
    assert.equal(
      await verifiedEmail({ sub: "u1" }, lookupOf({ email: "victim@example.com", email_verified: false })),
      null,
    );
    assert.equal(
      await verifiedEmail({ sub: "u1" }, lookupOf({ email: "victim@example.com" })),
      null,
    );
  });

  it("accepts a provider user with a verified email", async () => {
    assert.equal(
      await verifiedEmail({ sub: "u1" }, lookupOf({ email: "me@example.com", email_verified: true })),
      "me@example.com",
    );
  });

  it("fails closed when the lookup finds nothing", async () => {
    assert.equal(await verifiedEmail({ sub: "u1" }, lookupOf(null)), null);
  });
});
