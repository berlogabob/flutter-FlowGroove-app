const assert = require("node:assert/strict");
const admin = require("firebase-admin");

const projectId = "repsync-app-callable-test";
process.env.GCLOUD_PROJECT = process.env.GCLOUD_PROJECT || projectId;
process.env.FIREBASE_CONFIG =
  process.env.FIREBASE_CONFIG || JSON.stringify({ projectId });

const { runEventLiveLinked, liveText } = require("../src/telegram/live_notify");
const db = admin.firestore();

describe("Telegram ping when a band event goes live", function () {
  this.timeout(20000);
  let sent;
  const send = async (telegramId, text) => sent.push({ telegramId, text });
  const run = (before, after) =>
    runEventLiveLinked({ bandId: "live-b", setlistId: "gig", before, after, send });

  beforeEach(async () => {
    sent = [];
    await db.recursiveDelete(db.doc("bands/live-b"));
    await db.doc("bands/live-b").set({
      name: "The Band",
      memberUids: ["host", "drummer", "quiet"],
      members: [{ uid: "host", displayName: "Keys" }, { uid: "drummer", displayName: "Drums" }],
    });
    await db.doc("bands/live-b/setlists/gig").set({ name: "Jam night" });
    await db.doc("users/host").set({ telegramId: "1", telegramConsent: true });
    await db.doc("users/drummer").set({ telegramId: "2", telegramConsent: true });
    await db.doc("users/quiet").set({ telegramId: "3", telegramConsent: false });
  });

  it("pings consented members but not the host when a session is linked", async () => {
    const count = await run(null, { sessionId: "s1", hostUid: "host" });
    assert.equal(count, 1);
    assert.equal(sent[0].telegramId, "2");
    assert.match(sent[0].text, /Keys is live/);
    assert.match(sent[0].text, /Jam night · The Band/);
    assert.match(sent[0].text, /https:\/\/app\.flowgroove\.app\/#\/live\?s=s1/);
  });

  it("pings again for a new session, not for a rewrite or a cleared link", async () => {
    assert.equal(await run({ sessionId: "s1" }, { sessionId: "s1", hostUid: "host" }), 0);
    assert.equal(await run({ sessionId: "s1" }, null), 0);
    assert.equal(await run({ sessionId: "s1" }, { sessionId: "s2", hostUid: "host" }), 1);
  });

  it("escapes Markdown in names", () => {
    const text = liveText({ setlistName: "a_b*", bandName: "", hostName: "", sessionId: "x" });
    assert.match(text, /a\\_b\\\*/);
    assert.match(text, /Live now/);
  });
});
