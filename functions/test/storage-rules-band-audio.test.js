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
      await ctx.firestore().doc("bands/b1").set({
        memberUids: ["member", "editor", "admin", "demo"],
        editorUids: ["editor", "demo"],
        adminUids: ["admin"],
      });
      // A band document with no role lists at all.
      await ctx.firestore().doc("bands/old").set({ memberUids: ["member"] });
    });
  });
  after(async () => env && env.cleanup());

  const ref = (uid, token) =>
    env.authenticatedContext(uid, token).storage().ref("lab_audio/band/b1/s1/a.m4a");
  const bytes = new Uint8Array([1, 2, 3]);
  const aac = { contentType: "audio/aac" };
  const seed = (path) => env.withSecurityRulesDisabled(async (ctx) => {
    await ctx.storage().ref(path).put(bytes);
  });

  for (const uid of ["editor", "admin"]) {
    it(`${uid} can write, overwrite and delete`, async () => {
      await assertSucceeds(ref(uid).put(bytes, aac));
      await assertSucceeds(ref(uid).put(bytes, aac));
      await assertSucceeds(ref(uid).delete());
    });
  }
  it("a member who is not an editor can read but not write, overwrite or delete", async () => {
    await assertFails(ref("member").parent.child("new.m4a").put(bytes, aac));
    await seed("lab_audio/band/b1/s1/a.m4a");
    await assertSucceeds(ref("member").getMetadata());
    await assertFails(ref("member").put(bytes, aac));
    await assertFails(ref("member").delete());
  });
  it("a band without role lists lets members read only", async () => {
    await seed("lab_audio/band/old/s1/a.m4a");
    const old = env.authenticatedContext("member").storage().ref("lab_audio/band/old/s1/a.m4a");
    await assertSucceeds(old.getMetadata());
    await assertFails(old.put(bytes, aac));
  });

  describe("the demo account", () => {
    const tokens = {
      "demo email": { email: "demo@flowgroove.app" },
      "demo claim": { demo: true },
    };
    for (const [label, token] of Object.entries(tokens)) {
      it(`cannot write or delete anywhere (${label})`, async () => {
        const storage = env.authenticatedContext("demo", token).storage();
        const jpeg = { contentType: "image/jpeg" };
        for (const [path, meta] of [
          ["lab_audio/band/b1/s1/demo.m4a", aac],
          ["lab_audio/user/demo/s1/a.m4a", aac],
          ["profile_pictures/demo.jpg", jpeg],
        ]) {
          await assertFails(storage.ref(path).put(bytes, meta));
          await seed(path);
          await assertFails(storage.ref(path).delete());
        }
        await assertSucceeds(storage.ref("lab_audio/band/b1/s1/demo.m4a").getMetadata());
      });
    }
    it("does not affect other accounts, with or without an email", async () => {
      for (const token of [{ email: "someone@example.com" }, {}]) {
        const own = env.authenticatedContext("solo", token).storage()
          .ref("lab_audio/user/solo/s1/a.m4a");
        await assertSucceeds(own.put(bytes, aac));
        await assertSucceeds(own.delete());
      }
    });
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
    await env.withSecurityRulesDisabled(async (ctx) => { await ctx.storage().ref("lab_audio/band/b1/s1/a.m4a").put(bytes, aac); });
    await assertSucceeds(ref("member").getMetadata());
    await assertFails(ref("outsider").getMetadata());
    await assertFails(ref("outsider").parent.listAll());
  });

  it("non-member cannot write or delete", async () => {
    await assertFails(ref("outsider").put(bytes, aac));
    await env.withSecurityRulesDisabled(async (ctx) => { await ctx.storage().ref("lab_audio/band/b1/s1/a.m4a").put(bytes, aac); });
    await assertFails(ref("outsider").delete());
  });

  it("accepts only audio as a recording", async () => {
    for (const path of ["lab_audio/band/b1/s1/x.m4a", "lab_audio/user/editor/s1/x.m4a"]) {
      const file = env.authenticatedContext("editor").storage().ref(path);
      await assertFails(file.put(bytes, { contentType: "application/zip" }));
      await assertFails(file.put(bytes));
      for (const contentType of ["audio/mp4", "audio/aac", "audio/wav", "audio/midi", "audio/mpeg"]) {
        await assertSucceeds(file.put(bytes, { contentType }));
      }
    }
  });
});
