// A deleted song takes its Song Lab and audio with it, but only once Undo can
// no longer bring the song back.

const assert = require("node:assert/strict");
const admin = require("firebase-admin");
const functionsTestFactory = require("firebase-functions-test");

const projectId = "repsync-app-callable-test";
process.env.GCLOUD_PROJECT = process.env.GCLOUD_PROJECT || projectId;
process.env.FIREBASE_CONFIG = process.env.FIREBASE_CONFIG ||
  JSON.stringify({ projectId });

const functionsTest = functionsTestFactory({ projectId });
const cleanup = require("../src/song_cleanup");
const index = require("../index");
const db = admin.firestore();

const url = (path) =>
  `https://firebasestorage.googleapis.com/v0/b/x/o/${encodeURIComponent(path)}?alt=media&token=t`;

describe("a deleted song", function () {
  this.timeout(20000);

  const production = { ...cleanup.songCleanup };
  let files;
  let folders;

  beforeEach(async () => {
    files = [];
    folders = [];
    cleanup.songCleanup.delayMs = 0;
    cleanup.songCleanup.getBucket = () => ({
      file: (path) => ({ delete: async () => files.push(path) }),
      deleteFiles: async ({ prefix }) => folders.push(prefix),
    });
    await db.recursiveDelete(db.collection("users"));
    await db.recursiveDelete(db.collection("bands"));
  });

  after(async () => {
    Object.assign(cleanup.songCleanup, production);
    await db.recursiveDelete(db.collection("users"));
    await db.recursiveDelete(db.collection("bands"));
    functionsTest.cleanup();
  });

  async function seed(path, song = { title: "Song" }) {
    const ref = db.doc(path);
    await ref.set(song);
    await ref.collection("labEntries").doc("e1").set({ type: "note" });
    await ref.collection("tasks").doc("t1").set({ title: "Practise" });
    await ref.collection("versions").doc("v1").set({ name: "Live" });
    await ref.collection("commits").doc("c1").set({ operation: "create" });
    return ref;
  }

  /** Runs the trigger for a change made by [write]. */
  async function trigger(ref, write) {
    const before = await ref.get();
    await write();
    const fn = ref.path.startsWith("bands/")
      ? index.onBandSongWritten
      : index.onUserSongWritten;
    return functionsTest.wrap(fn)({ before, after: await ref.get() }, { params: {} });
  }

  const left = async (ref) =>
    (await ref.listCollections()).map((col) => col.id).sort();

  for (const [path, folder] of [
    ["users/u1/songs/s1", "lab_audio/user/u1/s1/"],
    ["bands/b1/songs/s1", "lab_audio/band/b1/s1/"],
  ]) {
    it(`leaves nothing behind: ${path}`, async () => {
      const ref = await seed(path);
      const other = await seed(path.replace("s1", "s2"));
      await trigger(ref, () => ref.delete());
      assert.deepEqual(await left(ref), []);
      assert.deepEqual(folders, [folder]);
      assert.equal((await left(other)).length, 4);
    });

    it(`marked as deleted keeps its history only: ${path}`, async () => {
      const ref = await seed(path, { schemaVersion: 2, deletedAt: null });
      await trigger(ref, () => ref.update({ deletedAt: "2026-01-01T00:00:00.000" }));
      assert.deepEqual(await left(ref), ["commits"]);
      assert.deepEqual(folders, [folder]);
      assert.equal((await ref.get()).exists, true);
    });
  }

  it("keeps everything when Undo brings the song back", async () => {
    cleanup.songCleanup.delayMs = 1000;
    const ref = await seed("users/u1/songs/s1");
    const run = trigger(ref, () => ref.delete());
    await new Promise((resolve) => setTimeout(resolve, 500));
    await ref.set({ title: "Song" });
    await run;
    assert.equal((await left(ref)).length, 4);
    assert.deepEqual(folders, []);
  });

  it("waits longer than the app offers Undo", () => {
    assert.ok(production.delayMs >= 30 * 1000);
  });

  it("is not cleaned up after an ordinary edit", async () => {
    const ref = await seed("users/u1/songs/s1");
    await trigger(ref, () => ref.update({ title: "New" }));
    assert.equal((await left(ref)).length, 4);
  });

  it("removes its files from the idea inbox, unless something still plays them", async () => {
    const ref = await seed("users/u1/songs/s1");
    await ref.collection("labEntries").doc("e2").set({
      type: "recording",
      attachmentIds: [
        url("lab_audio/user/u1/_inbox/mine.m4a"),
        url("lab_audio/user/u1/_inbox/shared.m4a"),
        url("lab_audio/user/u2/_inbox/foreign.m4a"),
        "not a url",
      ],
      midiSong: { fileUrl: url("lab_audio/user/u1/s1/song.mid") },
    });
    // The inbox has no song document of its own.
    await db.doc("users/u1/songs/_inbox/labEntries/e3").set({
      type: "recording",
      attachmentIds: [url("lab_audio/user/u1/_inbox/shared.m4a")],
    });
    await trigger(ref, () => ref.delete());
    assert.deepEqual(files, ["lab_audio/user/u1/_inbox/mine.m4a"]);
    assert.deepEqual(folders, ["lab_audio/user/u1/s1/"]);
  });
});
