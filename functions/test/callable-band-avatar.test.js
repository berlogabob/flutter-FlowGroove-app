const assert = require("node:assert/strict");
const admin = require("firebase-admin");
const functionsTestFactory = require("firebase-functions-test");

const projectId = "repsync-app-callable-test";
process.env.GCLOUD_PROJECT = process.env.GCLOUD_PROJECT || projectId;
process.env.FIREBASE_CONFIG =
  process.env.FIREBASE_CONFIG || JSON.stringify({ projectId });

const functionsTest = functionsTestFactory({ projectId });
const { makeSetBandAvatar, makeRemoveBandAvatar } = require("../src/band_avatar");
const db = admin.firestore();

const b64 = (s) => Buffer.from(s).toString("base64");

// Build a gen-2 CallableRequest ({ data, auth }); omit auth for unauthenticated.
const req = (data, uid) => (uid ? { data, auth: { uid } } : { data });

function buildSet() {
  const saved = [];
  const fakeBucket = {
    name: "test-bucket",
    file: () => ({ save: async (buf, opts) => saved.push({ buf, opts }) }),
  };
  return {
    fn: functionsTest.wrap(makeSetBandAvatar({ getBucket: () => fakeBucket })),
    saved,
  };
}

function buildRemove() {
  const deleted = [];
  const fakeBucket = {
    name: "test-bucket",
    file: (p) => ({ delete: async () => deleted.push(p) }),
  };
  return {
    fn: functionsTest.wrap(makeRemoveBandAvatar({ getBucket: () => fakeBucket })),
    deleted,
  };
}

async function clearBands() {
  const snap = await db.collection("bands").get();
  await Promise.all(snap.docs.map((d) => d.ref.delete()));
}

describe("setBandAvatar / removeBandAvatar callables", function () {
  this.timeout(20000);
  beforeEach(clearBands);
  after(async () => {
    await clearBands();
    functionsTest.cleanup();
  });

  for (const operation of ["set", "remove"]) {
    for (const demoSource of ["token", "profile"]) {
      it(`${operation} rejects ${demoSource} demo admins before any mutation`, async () => {
        const band = { adminUids: ["demo-admin"], photoURL: "https://example.com/old" };
        await db.doc("bands/b1").set(band);
        await db.doc("users/demo-admin").set({
          accessRole: demoSource === "profile" ? "demo" : "member",
        });
        let bucketCalls = 0;
        const factory = operation === "set" ? makeSetBandAvatar : makeRemoveBandAvatar;
        const fn = functionsTest.wrap(factory({ getBucket: () => {
          bucketCalls++;
          throw new Error("Storage must not be reached");
        } }));
        try {
          await assert.rejects(
            () => fn({
              data: { bandId: "b1", imageBase64: b64("img") },
              auth: { uid: "demo-admin", token: { demo: demoSource === "token" } },
            }),
            (e) => e.code === "failed-precondition",
          );
          assert.equal(bucketCalls, 0);
          assert.deepEqual((await db.doc("bands/b1").get()).data(), band);
        } finally {
          await db.doc("users/demo-admin").delete();
        }
      });
    }
  }

  it("rejects unauthenticated callers", async () => {
    const { fn } = buildSet();
    await assert.rejects(
      () => fn(req({ bandId: "b1", imageBase64: b64("x") })),
      (e) => e.code === "unauthenticated",
    );
  });

  it("rejects a non-admin with permission-denied", async () => {
    await db.collection("bands").doc("b1").set({ adminUids: ["admin1"] });
    const { fn } = buildSet();
    await assert.rejects(
      () => fn(req({ bandId: "b1", imageBase64: b64("img") }, "nope")),
      (e) => e.code === "permission-denied",
    );
  });

  it("requires bandId and imageBase64", async () => {
    const { fn } = buildSet();
    await assert.rejects(
      () => fn(req({ bandId: "b1" }, "admin1")),
      (e) => e.code === "invalid-argument",
    );
  });

  it("uploads for a band admin and writes photoURL", async () => {
    await db.collection("bands").doc("b1").set({ adminUids: ["admin1"] });
    const { fn, saved } = buildSet();
    const result = await fn(
      req({ bandId: "b1", imageBase64: b64("imagedata") }, "admin1"),
    );
    assert.match(result.photoURL, /firebasestorage\.googleapis\.com/);
    assert.equal(saved.length, 1);
    const doc = await db.collection("bands").doc("b1").get();
    assert.equal(doc.data().photoURL, result.photoURL);
  });

  it("removeBandAvatar clears photoURL for an admin", async () => {
    await db.collection("bands").doc("b1").set({
      adminUids: ["admin1"],
      photoURL: "https://example.com/old",
    });
    const { fn } = buildRemove();
    const result = await fn(req({ bandId: "b1" }, "admin1"));
    assert.deepEqual(result, { ok: true });
    const doc = await db.collection("bands").doc("b1").get();
    assert.equal(doc.data().photoURL, null);
  });

  it("keeps the picture when its file could not be deleted", async () => {
    const photoURL = "https://example.com/old";
    await db.collection("bands").doc("b1").set({ adminUids: ["admin1"], photoURL });
    const fn = functionsTest.wrap(makeRemoveBandAvatar({ getBucket: () => ({
      file: () => ({ delete: async () => { throw new Error("storage is down"); } }),
    }) }));
    await assert.rejects(() => fn(req({ bandId: "b1" }, "admin1")));
    assert.equal((await db.doc("bands/b1").get()).data().photoURL, photoURL);
  });
});
