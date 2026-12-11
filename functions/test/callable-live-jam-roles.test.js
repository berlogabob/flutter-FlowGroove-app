// The live jam test roles (docs/testing/live-jam-test-roles.md) on the event
// page: the organizer links the session to the band's event, the drummer sees
// "Join live" there, and a newcomer outside the band only gets in by link.
const assert = require("node:assert/strict");
const admin = require("firebase-admin");
const functionsTestFactory = require("firebase-functions-test");

const projectId = "repsync-app-live-jam-roles-test";
process.env.GCLOUD_PROJECT = process.env.GCLOUD_PROJECT || projectId;
process.env.FIREBASE_CONFIG = process.env.FIREBASE_CONFIG || JSON.stringify({ projectId });
const functionsTest = functionsTestFactory({ projectId });
const events = require("../src/events");
const db = admin.firestore();
const call = (fn, data, uid) => functionsTest.wrap(fn)({ data, auth: { uid } });
const denied = (promise, code) => assert.rejects(promise, (e) => e.code === code);

const ORGANIZER = "role-organizer";
const DRUMMER = "role-drummer";
const NEWCOMER = "role-newcomer";
const SESSION = "role-session";
const event = { bandId: "role-band", setlistId: "role-gig" };

describe("live jam test roles on the event page", function () {
  this.timeout(20000);
  beforeEach(async () => {
    await db.recursiveDelete(db.doc("bands/role-band"));
    await db.doc("bands/role-band").set({
      memberUids: [ORGANIZER, DRUMMER], adminUids: [ORGANIZER], editorUids: [],
    });
    await db.doc("bands/role-band/setlists/role-gig").set({ name: "Gig", items: [] });
    await db.doc(`liveSessions/${SESSION}`).set({
      hostUid: ORGANIZER, status: "live",
      heartbeatAt: admin.firestore.Timestamp.now(),
    });
  });
  after(() => functionsTest.cleanup());

  it("organizer links the session and the drummer is offered Join live", async () => {
    await call(events.setEventLive, { ...event, sessionId: SESSION }, ORGANIZER);
    const view = await call(events.getEventView, event, DRUMMER);
    assert.equal(view.liveSessionId, SESSION);
  });

  it("drummer cannot link the organizer's session", async () => {
    await denied(call(events.setEventLive, { ...event, sessionId: SESSION }, DRUMMER), "permission-denied");
  });

  it("newcomer outside the band sees no event page, so needs the live link", async () => {
    await call(events.setEventLive, { ...event, sessionId: SESSION }, ORGANIZER);
    await denied(call(events.getEventView, event, NEWCOMER), "permission-denied");
  });

  it("Join live disappears when the organizer ends", async () => {
    await call(events.setEventLive, { ...event, sessionId: SESSION }, ORGANIZER);
    await db.doc(`liveSessions/${SESSION}`).update({ status: "ended" });
    const view = await call(events.getEventView, event, DRUMMER);
    assert.equal(Object.hasOwn(view, "liveSessionId"), false);
  });
});
