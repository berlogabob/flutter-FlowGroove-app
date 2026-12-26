// Band invites: a code ends after a week, wrong codes are limited, and coming
// back to a band never gives more rights than before.
const assert = require("node:assert/strict");
const admin = require("firebase-admin");
const functionsTestFactory = require("firebase-functions-test");

const projectId = "repsync-app-callable-test";
process.env.GCLOUD_PROJECT = process.env.GCLOUD_PROJECT || projectId;
process.env.FIREBASE_CONFIG =
  process.env.FIREBASE_CONFIG || JSON.stringify({ projectId });

const functionsTest = functionsTestFactory({ projectId });
const bands = require("../src/bands");
const db = admin.firestore();

const join = functionsTest.wrap(bands.joinBand);
const update = functionsTest.wrap(bands.updateBandMember);
const lookUp = functionsTest.wrap(bands.getBandInviteInfo);
const as = (uid, data) => ({ data, auth: { uid, token: {} } });
const from = (ip, code) => ({
  data: { code }, rawRequest: { headers: { "x-forwarded-for": ip } },
});

const DAY = 24 * 60 * 60 * 1000;
const bandRef = db.collection("bands").doc("b1");
const band = async () => (await bandRef.get()).data();

async function clearAll() {
  for (const c of ["users", "bands", "joinAttempts"]) {
    const snap = await db.collection(c).get();
    await Promise.all(snap.docs.map((d) => db.recursiveDelete(d.ref)));
  }
}

describe("band invites", function () {
  this.timeout(30000);
  beforeEach(async () => {
    await clearAll();
    await bandRef.set({
      name: "B", inviteCode: "ABC123",
      members: [{ uid: "own", role: "admin" }, { uid: "vi", role: "viewer" }, { uid: "ed", role: "editor" }],
      memberUids: ["own", "vi", "ed"], adminUids: ["own"], editorUids: ["ed"],
    });
  });
  after(async () => { await clearAll(); functionsTest.cleanup(); });

  describe("wrong codes", () => {
    it("refuses the sixth in 15 minutes, signed out", async () => {
      for (let i = 0; i < 5; i += 1) {
        await assert.rejects(lookUp(from("192.0.2.1", `WRONG${i}`)), { code: "not-found" });
      }
      await assert.rejects(lookUp(from("192.0.2.1", "WRONG5")), { code: "resource-exhausted" });
      // A right code is not answered either, or it would tell itself apart.
      await assert.rejects(lookUp(from("192.0.2.1", "ABC123")), { code: "resource-exhausted" });
      assert.equal((await lookUp(from("192.0.2.2", "ABC123"))).name, "B");
    });

    it("refuses the sixth in 15 minutes, signed in, on both callables together", async () => {
      for (let i = 0; i < 5; i += 1) {
        await assert.rejects((i % 2 ? join : lookUp)(as("new", { code: `WRONG${i}` })), { code: "not-found" });
      }
      await assert.rejects(join(as("new", { code: "ABC123" })), { code: "resource-exhausted" });
      assert.ok(!(await band()).memberUids.includes("new"));
    });

    it("answers no more than five when they come all at once", async () => {
      const out = await Promise.allSettled(Array.from({ length: 12 }, (_, i) =>
        lookUp(from("192.0.2.3", `WRONG${i}`))));
      assert.ok(out.filter((r) => r.reason.code === "not-found").length <= 5);
    });

    it("lets a whole band open the right link together", async () => {
      const out = await Promise.all(Array.from({ length: 6 }, () =>
        lookUp(from("192.0.2.4", "ABC123"))));
      assert.ok(out.every((info) => info.bandId === "b1"));
    });

    it("starts again after 15 minutes", async () => {
      for (let i = 0; i < 5; i += 1) {
        await assert.rejects(lookUp(from("192.0.2.5", `WRONG${i}`)));
      }
      const attempts = await db.collection("joinAttempts").get();
      await Promise.all(attempts.docs.map((d) => d.ref.update({ resetAt: Date.now() - 1 })));
      assert.equal((await lookUp(from("192.0.2.5", "ABC123"))).name, "B");
    });

    it("takes the address the platform added, and one network for IPv6", () => {
      const net = (xff) => bands.callerNetwork({ headers: { "x-forwarded-for": xff } });
      assert.equal(net("203.0.113.9, 192.0.2.1"), "192.0.2.1");
      assert.equal(net("::ffff:192.0.2.1"), "192.0.2.1");
      assert.equal(net("2001:db8:1:2:3:4:5:6"), net("2001:db8:1:2::9"));
      assert.notEqual(net("2001:db8:1:2::9"), net("2001:db8:1:3::9"));
      assert.equal(net("2001:db8::1"), "2001:db8:0:0");
      assert.equal(bands.callerNetwork(undefined), "");
    });
  });

  describe("a code ends", () => {
    it("works for a week, then the band has a new one", async () => {
      const start = Date.now();
      await bands.renewInviteCodes(start);
      assert.equal((await band()).inviteCode, "ABC123");
      await bands.renewInviteCodes(start + 5 * DAY);
      assert.equal((await band()).inviteCode, "ABC123");
      await bands.renewInviteCodes(start + 6.5 * DAY);
      const { inviteCode } = await band();
      assert.notEqual(inviteCode, "ABC123");
      await assert.rejects(join(as("new", { code: "ABC123" })), { code: "not-found" });
      assert.equal((await join(as("new", { code: inviteCode }))).bandId, "b1");
    });

    it("is refused when its week is over, also before the band has a new one", async () => {
      await bands.renewInviteCodes(Date.now() - 8 * DAY);
      await assert.rejects(join(as("new", { code: "ABC123" })), { code: "not-found" });
      await assert.rejects(lookUp(as("new", { code: "ABC123" })), { code: "not-found" });
    });

    it("stays ended when an older app saves the old code back", async () => {
      const start = Date.now();
      await bands.renewInviteCodes(start - 7 * DAY);
      await bands.renewInviteCodes(start);
      const { inviteCode } = await band();
      await bandRef.update({ inviteCode: "ABC123" });
      await assert.rejects(join(as("new", { code: "ABC123" })), { code: "not-found" });
      await bands.renewInviteCodes(start);
      assert.equal((await band()).inviteCode, inviteCode);
    });

    it("ends when an admin removes a member, and the new code works", async () => {
      await bands.renewInviteCodes();
      await update(as("own", { bandId: "b1", targetUid: "ed", action: "remove" }));
      await assert.rejects(join(as("new", { code: "ABC123" })), { code: "not-found" });
      await join(as("new", { code: (await band()).inviteCode }));
    });

    it("leaves a band without a code alone and clears old attempts", async () => {
      await bandRef.update({ inviteCode: null });
      await db.doc("joinAttempts/old").set({ count: 5, resetAt: Date.now() - 1 });
      await db.doc("joinAttempts/fresh").set({ count: 1, resetAt: Date.now() + DAY });
      await bands.renewInviteCodes();
      assert.equal((await band()).inviteCode, null);
      const left = await db.collection("joinAttempts").get();
      assert.deepEqual(left.docs.map((d) => d.id), ["fresh"]);
    });
  });

  describe("coming back", () => {
    const again = async (uid) => {
      await join(as(uid, { code: (await band()).inviteCode }));
      const { members, adminUids, editorUids, memberUids } = await band();
      assert.ok(memberUids.includes(uid));
      return {
        role: members.find((m) => m.uid === uid).role,
        admin: adminUids.includes(uid), editor: editorUids.includes(uid),
      };
    };
    const viewer = { role: "viewer", admin: false, editor: false };
    const editor = { role: "editor", admin: false, editor: true };

    it("a viewer who left is a viewer", async () => {
      await update(as("vi", { bandId: "b1", targetUid: "vi", action: "remove" }));
      assert.deepEqual(await again("vi"), viewer);
    });

    it("a viewer an admin removed is a viewer", async () => {
      await update(as("own", { bandId: "b1", targetUid: "vi", action: "remove" }));
      assert.deepEqual(await again("vi"), viewer);
    });

    it("an editor is an editor, also one who was a viewer before", async () => {
      await update(as("vi", { bandId: "b1", targetUid: "vi", action: "remove" }));
      await again("vi");
      await update(as("own", { bandId: "b1", targetUid: "vi", action: "setRole", role: "editor" }));
      await update(as("vi", { bandId: "b1", targetUid: "vi", action: "remove" }));
      assert.deepEqual(await again("vi"), editor);
    });

    it("an admin who left is an editor", async () => {
      await update(as("own", { bandId: "b1", targetUid: "ed", action: "setRole", role: "admin" }));
      await update(as("own", { bandId: "b1", targetUid: "own", action: "remove" }));
      assert.deepEqual(await again("own"), editor);
    });
  });
});
