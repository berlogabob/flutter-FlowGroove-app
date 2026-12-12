// The three live jam test roles (docs/testing/live-jam-test-roles.md) walked
// through the liveSessions rules: the organizer hosts, the drummer and a
// brand-new user follow by link, and only the organizer can steer or end.
const assert = require("node:assert");
const fs = require("node:fs");
const path = require("node:path");
const {
  assertFails,
  assertSucceeds,
  initializeTestEnvironment,
} = require("@firebase/rules-unit-testing");

const projectId = "repsync-app-live-jam-roles-test";
const rules = fs.readFileSync(
  path.resolve(__dirname, "../../firestore.rules"),
  "utf8",
);

const ORGANIZER = "role-organizer";
const DRUMMER = "role-drummer";
// Signed up a minute ago: an auth account but no users/{uid} profile yet.
const NEWCOMER = "role-newcomer";
// Variant: uses the app already, but is not in the band.
const OUTSIDER = "role-outsider";
const BAND = "role-band";

describe("Live jam test roles", function () {
  this.timeout(20000);
  let testEnv;

  before(async () => {
    testEnv = await initializeTestEnvironment({ projectId, firestore: { rules } });
  });
  after(async () => testEnv && testEnv.cleanup());

  beforeEach(async () => {
    await testEnv.clearFirestore();
    await testEnv.withSecurityRulesDisabled(async (context) => {
      const db = context.firestore();
      for (const uid of [ORGANIZER, DRUMMER, OUTSIDER]) {
        await db.collection("users").doc(uid).set({ uid, accessRole: "member" });
      }
      await db.collection("bands").doc(BAND).set({
        name: "Role band",
        memberUids: [ORGANIZER, DRUMMER],
        adminUids: [ORGANIZER],
        editorUids: [],
      });
    });
  });

  const as = (uid) => testEnv.authenticatedContext(uid).firestore();
  const session = (uid, id) => as(uid).collection("liveSessions").doc(id);

  async function organizerGoesLive() {
    const ref = as(ORGANIZER).collection("liveSessions").doc();
    await assertSucceeds(ref.set({
      hostUid: ORGANIZER,
      status: "live",
      song: { title: "Jam", artist: "", bpm: 100, beatsPerBar: 4, sections: [], spans: [] },
      transport: { playing: false, bpm: 100, beatsPerBar: 4, anchorBar: 0, anchorServerMs: 0 },
    }));
    return ref.id;
  }

  it("organizer goes live, steers and ends the session", async () => {
    const id = await organizerGoesLive();
    await assertSucceeds(session(ORGANIZER, id).update({ "transport.playing": true }));
    await assertSucceeds(session(ORGANIZER, id).update({ status: "ended" }));
  });

  it("drummer follows by link but cannot steer or end", async () => {
    const id = await organizerGoesLive();
    const snap = await assertSucceeds(session(DRUMMER, id).get());
    if (snap.data().hostUid !== ORGANIZER) throw new Error("wrong host");
    await assertFails(session(DRUMMER, id).update({ "transport.playing": true }));
    await assertFails(session(DRUMMER, id).update({ status: "ended" }));
    await assertFails(session(DRUMMER, id).delete());
  });

  it("newcomer follows right after signing up, with no profile yet", async () => {
    const id = await organizerGoesLive();
    await assertSucceeds(session(NEWCOMER, id).get());
    await assertFails(session(NEWCOMER, id).update({ status: "ended" }));
  });

  it("newcomer must sign up first: the link alone does not open the session", async () => {
    const id = await organizerGoesLive();
    const anon = testEnv.unauthenticatedContext().firestore();
    await assertFails(anon.collection("liveSessions").doc(id).get());
  });

  it("app user outside the band follows by link, but cannot find sessions", async () => {
    const id = await organizerGoesLive();
    await assertSucceeds(session(OUTSIDER, id).get());
    await assertFails(as(OUTSIDER).collection("liveSessions").get());
  });

  it("nobody but the organizer can host as the organizer", async () => {
    for (const uid of [DRUMMER, NEWCOMER, OUTSIDER]) {
      await assertFails(as(uid).collection("liveSessions").doc(`fake-${uid}`)
        .set({ hostUid: ORGANIZER, status: "live" }));
    }
  });

  it("jam: each role picks a part and everyone sees who plays what", async () => {
    const id = await organizerGoesLive();
    await assertSucceeds(session(ORGANIZER, id).update({ hostRole: "Keys" }));
    const parts = { [DRUMMER]: "Drums", [NEWCOMER]: "Vocals", [OUTSIDER]: "Guitar" };
    for (const [uid, role] of Object.entries(parts)) {
      await assertSucceeds(
        session(uid, id).collection("players").doc(uid).set({ name: uid, role }),
      );
    }
    for (const uid of [ORGANIZER, DRUMMER, NEWCOMER, OUTSIDER]) {
      const roster = await assertSucceeds(session(uid, id).collection("players").get());
      assert.strictEqual(roster.size, 3);
    }
    // Nobody can change another player's part or the host's.
    await assertFails(
      session(DRUMMER, id).collection("players").doc(OUTSIDER).set({ name: "x", role: "Bass" }),
    );
    await assertFails(session(DRUMMER, id).update({ hostRole: "Drums" }));
    // Leaving takes the drummer off the roster.
    await assertSucceeds(session(DRUMMER, id).collection("players").doc(DRUMMER).delete());
  });
});
