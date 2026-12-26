// users/{uid}: who may read it, and which fields the owner may NOT write.
//
// 1. The app-admin read check used to look up the role of the account being
//    read instead of the reader, so every signed-in account could read the
//    profile and library of any admin/owner account.
// 2. The Telegram link fields are written only by the bot after a single-use
//    link token proves ownership. A client that could set telegramId itself
//    could squat anyone's Telegram id and import their photo.

const fs = require("node:fs");
const path = require("node:path");
const {
  assertFails,
  assertSucceeds,
  initializeTestEnvironment,
} = require("@firebase/rules-unit-testing");

const projectId = "repsync-app-user-profile-rules-test";
const rules = fs.readFileSync(
  path.resolve(__dirname, "../../firestore.rules"),
  "utf8",
);

describe("User profile rules", function () {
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
      await db.doc("users/boss").set({ uid: "boss", accessRole: "owner" });
      await db.doc("users/boss/songs/s1").set({ title: "Private" });
      await db.doc("users/member").set({ uid: "member", accessRole: "member" });
      await db.doc("users/member/songs/s1").set({ title: "Mine" });
      await db.doc("users/linked").set({
        uid: "linked",
        accessRole: "member",
        telegramId: "111",
      });
    });
  });

  const as = (uid) => testEnv.authenticatedContext(uid).firestore();

  describe("app-admin read", () => {
    it("does not let a member read an owner's profile or songs", async () => {
      await assertFails(as("member").doc("users/boss").get());
      await assertFails(as("member").doc("users/boss/songs/s1").get());
    });

    it("still lets the owner role read another account", async () => {
      await assertSucceeds(as("boss").doc("users/member").get());
      await assertSucceeds(as("boss").doc("users/member/songs/s1").get());
    });

    it("lets everyone read their own profile", async () => {
      await assertSucceeds(as("member").doc("users/member").get());
    });
  });

  describe("a profile stored without accessRole", () => {
    beforeEach(async () => {
      await testEnv.withSecurityRulesDisabled(async (context) => {
        await context.firestore().doc("users/old").set({ uid: "old" });
      });
    });

    it("can save name, photo and music roles", async () => {
      await assertSucceeds(
        as("old").doc("users/old").set(
          { displayName: "New", photoURL: null, musicRoles: ["drums"] },
          { merge: true },
        ),
      );
    });

    it("can only ever become a member", async () => {
      await assertFails(as("old").doc("users/old").update({ accessRole: "admin" }));
      await assertSucceeds(as("old").doc("users/old").update({ accessRole: "member" }));
    });
  });

  describe("server-owned Telegram fields", () => {
    it("refuses setting telegramId on an existing profile", async () => {
      await assertFails(
        as("member").doc("users/member").set({ telegramId: "999" }, { merge: true }),
      );
    });

    it("refuses changing or removing an existing link", async () => {
      await assertFails(as("linked").doc("users/linked").update({ telegramId: "999" }));
      await assertFails(as("linked").doc("users/linked").update({ telegramConsent: true }));
    });

    it("refuses creating a profile that already carries a link", async () => {
      await assertFails(
        as("fresh").doc("users/fresh").set({
          uid: "fresh",
          accessRole: "member",
          telegramId: "999",
        }),
      );
    });

    it("refuses creating a profile with consent already granted", async () => {
      await assertFails(
        as("fresh").doc("users/fresh").set({
          uid: "fresh",
          accessRole: "member",
          telegramConsent: true,
        }),
      );
    });

    it("accepts the unlinked default telegramConsent: false on create", async () => {
      await assertSucceeds(
        as("fresh").doc("users/fresh").set({
          uid: "fresh",
          accessRole: "member",
          telegramConsent: false,
        }),
      );
    });

    it("still allows ordinary profile edits", async () => {
      await assertSucceeds(
        as("linked").doc("users/linked").set({ displayName: "New" }, { merge: true }),
      );
      await assertSucceeds(
        as("fresh").doc("users/fresh").set({ uid: "fresh", accessRole: "member" }),
      );
    });
  });
});
