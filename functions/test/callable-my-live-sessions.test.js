// "Live now" for band members: getMyLiveSessions lists the live sessions
// linked to events of the caller's bands (docs/testing/live-jam-test-roles.md).
const assert = require("node:assert/strict");
const admin = require("firebase-admin");
const functionsTestFactory = require("firebase-functions-test");

const projectId = "repsync-app-my-live-test";
process.env.GCLOUD_PROJECT = process.env.GCLOUD_PROJECT || projectId;
process.env.FIREBASE_CONFIG = process.env.FIREBASE_CONFIG || JSON.stringify({ projectId });
const functionsTest = functionsTestFactory({ projectId });
const events = require("../src/events");
const db = admin.firestore();
const call = (fn, data, uid) => functionsTest.wrap(fn)({ data, auth: uid ? { uid } : undefined });
const mine = async (uid) => (await call(events.getMyLiveSessions, {}, uid)).sessions;
const now = () => admin.firestore.Timestamp.now();

describe("getMyLiveSessions", function () {
  this.timeout(20000);
  beforeEach(async () => {
    for (const band of ["jam-band", "other-band"]) await db.recursiveDelete(db.doc(`bands/${band}`));
    await db.doc("bands/jam-band").set({
      name: "Jam band",
      memberUids: ["organizer", "drummer"], adminUids: ["organizer"], editorUids: [],
      members: [{ uid: "organizer", displayName: "Keys" }, { uid: "drummer", displayName: "Drums" }],
    });
    await db.doc("bands/jam-band/setlists/gig").set({ name: "Jam night", items: [] });
    await db.doc("bands/other-band").set({ name: "Other", memberUids: ["outsider"], adminUids: ["outsider"] });
    await db.doc("bands/other-band/setlists/gig").set({ name: "Other gig", items: [] });
    await db.doc("liveSessions/jam-live").set({ hostUid: "organizer", status: "live", heartbeatAt: now() });
    await db.doc("liveSessions/other-live").set({ hostUid: "outsider", status: "live", heartbeatAt: now() });
  });
  after(() => functionsTest.cleanup());

  const goLive = (bandId, sessionId, uid) =>
    call(events.setEventLive, { bandId, setlistId: "gig", sessionId }, uid);

  it("shows the drummer the organizer's live gig", async () => {
    await goLive("jam-band", "jam-live", "organizer");
    await goLive("other-band", "other-live", "outsider");
    const [live, ...rest] = await mine("drummer");
    assert.equal(rest.length, 0);
    assert.equal(live.sessionId, "jam-live");
    assert.equal(live.bandName, "Jam band");
    assert.equal(live.setlistName, "Jam night");
    assert.equal(live.hostName, "Keys");
    assert.equal(live.isHost, false);
    assert.equal((await mine("organizer"))[0].isHost, true);
  });

  it("is empty for a newcomer with no band, and when nothing is live", async () => {
    await goLive("jam-band", "jam-live", "organizer");
    assert.deepEqual(await mine("newcomer"), []);
    await db.doc("liveSessions/jam-live").update({ status: "ended" });
    assert.deepEqual(await mine("drummer"), []);
  });

  it("drops a session whose host went quiet", async () => {
    await goLive("jam-band", "jam-live", "organizer");
    await db.doc("liveSessions/jam-live").update({
      heartbeatAt: admin.firestore.Timestamp.fromMillis(Date.now() - 10 * 60 * 1000),
    });
    assert.deepEqual(await mine("drummer"), []);
  });

  it("lists a single band-song session with no event, but not a stranger's claim", async () => {
    await db.doc("liveSessions/song-live").set({
      hostUid: "organizer", status: "live", heartbeatAt: now(), bandId: "jam-band",
      song: { title: "Blue Bossa", artist: "" },
    });
    await db.doc("liveSessions/fake-live").set({
      hostUid: "outsider", status: "live", heartbeatAt: now(), bandId: "jam-band",
      song: { title: "Spam", artist: "" },
    });
    const sessions = await mine("drummer");
    assert.deepEqual(sessions.map((s) => s.sessionId), ["song-live"]);
    assert.equal(sessions[0].setlistId, "");
    assert.equal(sessions[0].setlistName, "Blue Bossa");
    assert.equal(sessions[0].hostName, "Keys");
    await db.doc("liveSessions/song-live").update({ status: "ended" });
    assert.deepEqual(await mine("drummer"), []);
    await db.recursiveDelete(db.doc("liveSessions/song-live"));
    await db.recursiveDelete(db.doc("liveSessions/fake-live"));
  });

  it("requires sign-in", async () => {
    await assert.rejects(call(events.getMyLiveSessions, {}, null), (e) => e.code === "unauthenticated");
  });
});
