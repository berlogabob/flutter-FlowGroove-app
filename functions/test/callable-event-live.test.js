const assert = require("node:assert/strict");
const admin = require("firebase-admin");
const functionsTestFactory = require("firebase-functions-test");

const projectId = "repsync-app-event-live-test";
process.env.GCLOUD_PROJECT = process.env.GCLOUD_PROJECT || projectId;
process.env.FIREBASE_CONFIG = process.env.FIREBASE_CONFIG || JSON.stringify({ projectId });
const functionsTest = functionsTestFactory({ projectId });
const events = require("../src/events");
const db = admin.firestore();
const req = (data, uid) => (uid ? { data, auth: { uid } } : { data });
const call = (fn) => functionsTest.wrap(fn);
const personal = { ownerUid: "owner", setlistId: "event" };
const band = { bandId: "band", setlistId: "event" };
const live = (scope, sessionId, uid) => call(events.setEventLive)(req({ ...scope, sessionId }, uid));
const endLive = (scope, endedSessionId, uid) =>
  call(events.setEventLive)(req({ ...scope, sessionId: null, endedSessionId }, uid));
const denied = (promise, code) => assert.rejects(promise, (e) => e.code === code);

describe("event live session callables", function () {
  this.timeout(20000);
  beforeEach(async () => {
    await db.recursiveDelete(db.doc("users/owner"));
    await db.recursiveDelete(db.doc("bands/band"));
    await db.doc("bands/band").set({ memberUids: ["member", "editor"], editorUids: ["editor"] });
    await db.doc("bands/band/setlists/event").set({ name: "Event", items: [] });
    await db.doc("users/owner/setlists/event").set({ name: "Event", items: [] });
    await db.doc("liveSessions/owner-session").set({ hostUid: "owner", status: "live" });
    await db.doc("liveSessions/editor-session").set({ hostUid: "editor", status: "live" });
  });
  after(() => functionsTest.cleanup());

  it("lets a personal owner link and clear a hosted session", async () => {
    assert.deepEqual(await live(personal, "owner-session", "owner"), { sessionId: "owner-session" });
    const ref = db.doc("users/owner/setlists/event/eventPublication/live");
    const data = (await ref.get()).data();
    assert.equal(data.sessionId, "owner-session");
    assert.equal(data.hostUid, "owner");
    assert.equal(new Date(data.updatedAt).toISOString(), data.updatedAt);
    assert.deepEqual(await live(personal, null, "owner"), { sessionId: null });
    assert.equal((await ref.get()).exists, false);
  });

  it("allows an editor but denies members, outsiders, demos and other hosts", async () => {
    await live(band, "editor-session", "editor");
    for (const uid of ["member", "outsider"]) await denied(live(band, "editor-session", uid), "permission-denied");
    await denied(live(personal, "owner-session", "outsider"), "permission-denied");
    await denied(live(band, "owner-session", "editor"), "permission-denied");
    await denied(live(band, "missing", "editor"), "permission-denied");
    await denied(call(events.setEventLive)({ data: { ...band, sessionId: "editor-session" },
      auth: { uid: "editor", token: { demo: true } } }), "failed-precondition");
  });

  it("validates IDs and requires an existing event", async () => {
    for (const sessionId of [undefined, "", "a/b", "a\\b", "x".repeat(129)]) {
      await denied(live(personal, sessionId, "owner"), "invalid-argument");
    }
    await denied(live({ ...personal, setlistId: "missing" }, null, "owner"), "not-found");
    await denied(live({ ...personal, setlistId: "a/b" }, null, "owner"), "invalid-argument");
  });

  it("shows a live session to an event guest and omits ended or missing sessions", async () => {
    await db.doc("users/owner/setlists/event/grants/guest").set({ access: { eventInfo: "view" } });
    await live(personal, "owner-session", "owner");
    const view = () => call(events.getEventView)(req(personal, "guest"));
    assert.equal((await view()).liveSessionId, "owner-session");
    await db.doc("liveSessions/owner-session").update({ status: "ended" });
    assert.equal(Object.hasOwn(await view(), "liveSessionId"), false);
    await db.doc("liveSessions/owner-session").delete();
    assert.equal(Object.hasOwn(await view(), "liveSessionId"), false);
  });

  it("ending a session leaves another host's newer link in place", async () => {
    const ref = db.doc("bands/band/setlists/event/eventPublication/live");
    await db.doc("liveSessions/editor-old").set({ hostUid: "editor", status: "live" });
    await live(band, "editor-session", "editor");
    // The old session ends after the new one went live: its link is gone already.
    await endLive(band, "editor-old", "editor");
    assert.equal((await ref.get()).data().sessionId, "editor-session");
    // An older app sends no endedSessionId: only the linking host clears it.
    await db.doc("bands/band").update({ editorUids: ["editor", "member"] });
    await live(band, null, "member");
    assert.equal((await ref.get()).data().sessionId, "editor-session");
    await endLive(band, "editor-session", "editor");
    assert.equal((await ref.get()).exists, false);
    await denied(endLive(band, "a/b", "editor"), "invalid-argument");
  });

  it("stops offering a session whose host has gone quiet", async () => {
    await db.doc("users/owner/setlists/event/grants/guest").set({ access: { eventInfo: "view" } });
    await live(personal, "owner-session", "owner");
    const view = () => call(events.getEventView)(req(personal, "guest"));
    const beat = (msAgo) => db.doc("liveSessions/owner-session").update({
      heartbeatAt: admin.firestore.Timestamp.fromMillis(Date.now() - msAgo),
    });
    await beat(30 * 1000);
    assert.equal((await view()).liveSessionId, "owner-session");
    await beat(10 * 60 * 1000);
    assert.equal(Object.hasOwn(await view(), "liveSessionId"), false);
  });

  it("isSessionLive reads status and heartbeat", () => {
    const at = (ms) => ({ toMillis: () => ms });
    assert.equal(events.isSessionLive({ status: "live" }, 0), true);
    assert.equal(events.isSessionLive({ status: "ended" }, 0), false);
    assert.equal(events.isSessionLive({ status: "live", heartbeatAt: at(0) }, 3 * 60 * 1000), true);
    assert.equal(events.isSessionLive({ status: "live", heartbeatAt: at(0) }, 3 * 60 * 1000 + 1), false);
  });
});
