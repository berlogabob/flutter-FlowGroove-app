// A recording may be removed only when no Song Lab entry plays it any more, in
// any library, and only the people who may delete the file can ask.

const assert = require("node:assert/strict");
const admin = require("firebase-admin");
const functionsTestFactory = require("firebase-functions-test");

const projectId = "repsync-app-callable-test";
process.env.GCLOUD_PROJECT = process.env.GCLOUD_PROJECT || projectId;
process.env.FIREBASE_CONFIG = process.env.FIREBASE_CONFIG ||
  JSON.stringify({ projectId });

const functionsTest = functionsTestFactory({ projectId });
const { isRecordingUsed } = require("../index");
const { fieldOverrides } = require("../../firestore.indexes.json");
const db = admin.firestore();

const url = (path) =>
  `https://firebasestorage.googleapis.com/v0/b/x/o/${encodeURIComponent(path)}?alt=media&token=t`;
const mine = url("lab_audio/user/u1/_inbox/take.aac");
const bandTake = url("lab_audio/band/b1/s1/take.aac");

describe("isRecordingUsed callable", function () {
  this.timeout(20000);

  const clear = async () => {
    await db.recursiveDelete(db.collection("users"));
    await db.recursiveDelete(db.collection("bands"));
  };
  beforeEach(async () => {
    await clear();
    await db.doc("bands/b1").set({
      adminUids: ["boss"], editorUids: ["editor"], memberUids: ["boss", "editor", "viewer"],
    });
  });
  after(async () => {
    await clear();
    functionsTest.cleanup();
  });

  const ask = (value, uid) => functionsTest.wrap(isRecordingUsed)({
    data: { url: value }, ...(uid ? { auth: { uid, token: {} } } : {}),
  });

  it("is not used when no entry plays it", async () => {
    await db.doc("users/u1/songs/s1/labEntries/e1").set({ attachmentIds: ["other"] });
    assert.deepEqual(await ask(mine, "u1"), { used: false });
  });

  it("is used when a song of a band plays a personal recording", async () => {
    await db.doc("bands/b1/songs/s1/labEntries/e1").set({ attachmentIds: [mine] });
    assert.deepEqual(await ask(mine, "u1"), { used: true });
  });

  it("is used as the MIDI file of an entry", async () => {
    await db.doc("bands/b1/songs/s1/labEntries/e1").set({ midiSong: { fileUrl: bandTake } });
    assert.deepEqual(await ask(bandTake, "editor"), { used: true });
    assert.deepEqual(await ask(bandTake, "boss"), { used: true });
  });

  for (const [name, value, uid, code] of [
    ["someone signed out", mine, null, "unauthenticated"],
    ["another person", mine, "u2", "permission-denied"],
    ["a band viewer", bandTake, "viewer", "permission-denied"],
    ["a file that is not a recording", url("profile_pictures/u1.jpg"), "u1", "permission-denied"],
    ["a missing address", undefined, "u1", "invalid-argument"],
  ]) {
    it(`refuses ${name}`, () => assert.rejects(
      () => ask(value, uid), (e) => e.code === code,
    ));
  }

  // The emulator does not enforce indexes, so the file itself is checked.
  for (const [fieldPath, wanted] of [
    ["attachmentIds", { arrayConfig: "CONTAINS" }],
    ["midiSong.fileUrl", { order: "ASCENDING" }],
  ]) {
    it(`has the index for ${fieldPath}`, () => {
      const entry = fieldOverrides.find(
        (o) => o.collectionGroup === "labEntries" && o.fieldPath === fieldPath,
      );
      assert.deepEqual(entry.indexes, [
        // An override replaces the automatic indexes, so these are listed too.
        { order: "ASCENDING", queryScope: "COLLECTION" },
        { order: "DESCENDING", queryScope: "COLLECTION" },
        { arrayConfig: "CONTAINS", queryScope: "COLLECTION" },
        { ...wanted, queryScope: "COLLECTION_GROUP" },
      ]);
    });
  }
});
