const fs = require("node:fs");
const path = require("node:path");
const { assertFails, assertSucceeds, initializeTestEnvironment } =
  require("@firebase/rules-unit-testing");

describe("Storage rules: band lab audio", function () {
  this.timeout(30000);
  let env;
  before(async () => {
    env = await initializeTestEnvironment({
      projectId: process.env.GCLOUD_PROJECT || "repsync-app-storage-rules-test",
      firestore: { rules: fs.readFileSync(path.resolve(__dirname, "../../firestore.rules"), "utf8") },
      storage: { rules: fs.readFileSync(path.resolve(__dirname, "../../storage.rules"), "utf8") },
    });
    await env.withSecurityRulesDisabled(async (ctx) => {
      await ctx.firestore().doc("bands/b1").set({ memberUids: ["member"] });
    });
  });
  after(async () => env && env.cleanup());

  const ref = (uid) => env.authenticatedContext(uid).storage().ref("lab_audio/band/b1/s1/a.m4a");
  const bytes = new Uint8Array([1, 2, 3]);

  it("member can write and delete", async () => {
    await assertSucceeds(ref("member").put(bytes));
    await assertSucceeds(ref("member").delete());
  });
  describe("profile pictures", () => {
    const avatar = (uid, file) =>
      env.authenticatedContext(uid).storage().ref(`profile_pictures/${file}`);
    const jpeg = { contentType: "image/jpeg" };

    it("owner can upload a small image", async () => {
      await assertSucceeds(avatar("member", "member.jpg").put(bytes, jpeg));
    });
    it("rejects non-image content", async () => {
      await assertFails(avatar("member", "member.jpg").put(bytes, { contentType: "application/zip" }));
    });
    it("rejects anything over 5 MB", async () => {
      const big = new Uint8Array(5 * 1024 * 1024 + 1);
      await assertFails(avatar("member", "member.jpg").put(big, jpeg));
    });
    it("rejects another user's slot", async () => {
      await assertFails(avatar("member", "outsider.jpg").put(bytes, jpeg));
    });
  });

  it("only members can read and list", async () => {
    await env.withSecurityRulesDisabled(async (ctx) => { await ctx.storage().ref("lab_audio/band/b1/s1/a.m4a").put(bytes); });
    await assertSucceeds(ref("member").getMetadata());
    await assertFails(ref("outsider").getMetadata());
    await assertFails(ref("outsider").parent.listAll());
  });

  it("non-member cannot write or delete", async () => {
    await assertFails(ref("outsider").put(bytes));
    await env.withSecurityRulesDisabled(async (ctx) => { await ctx.storage().ref("lab_audio/band/b1/s1/a.m4a").put(bytes); });
    await assertFails(ref("outsider").delete());
  });
});
