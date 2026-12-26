const assert = require("node:assert/strict");
const projectId = process.env.GCLOUD_PROJECT || "repsync-app-storage-test";
const admin = require("firebase-admin");
const functionsTest = require("firebase-functions-test")({ projectId });
const { makeDeleteAccount } = require("../src/account");

// Against the real Storage emulator, not a fake bucket.
describe("deleteAccount and stored files", function () {
  this.timeout(30000);
  after(() => functionsTest.cleanup());

  it("leaves no file of the account, and keeps everybody else's", async () => {
    const bucket = admin.storage().bucket(`${projectId}.appspot.com`);
    const own = ["profile_pictures/gone.jpg", "lab_audio/user/gone/s1/a.m4a",
      "lab_audio/user/gone/_inbox/b.wav"];
    const others = ["profile_pictures/gone2.jpg", "lab_audio/user/gone2/s1/a.m4a",
      "lab_audio/band/b1/s1/a.m4a"];
    for (const path of [...own, ...others]) await bucket.file(path).save("x");
    await admin.firestore().doc("users/gone").set({ name: "G" });

    const deleteAccount = functionsTest.wrap(
      makeDeleteAccount({
        getAuth: () => ({ deleteUser: async () => {} }),
        getBucket: () => bucket,
      }));
    assert.deepEqual(await deleteAccount({ auth: { uid: "gone", token: {} } }), { ok: true });

    for (const path of own) assert.equal((await bucket.file(path).exists())[0], false, path);
    for (const path of others) assert.equal((await bucket.file(path).exists())[0], true, path);
  });
});
