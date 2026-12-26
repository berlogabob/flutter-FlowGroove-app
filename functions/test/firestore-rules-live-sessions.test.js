const fs = require("node:fs");
const path = require("node:path");
const {
  assertFails,
  assertSucceeds,
  initializeTestEnvironment,
} = require("@firebase/rules-unit-testing");

const projectId = "repsync-app-live-session-rules-test";
const rules = fs.readFileSync(
  path.resolve(__dirname, "../../firestore.rules"),
  "utf8",
);

const SESSION = "session-1";
const sessionRef = (db) => db.collection("liveSessions").doc(SESSION);

describe("Live session Firestore rules", function () {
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
      await db.collection("users").doc("host").set({ uid: "host", accessRole: "member" });
      await db.collection("users").doc("stranger").set({ uid: "stranger", accessRole: "member" });
      await db.collection("users").doc("demo").set({ uid: "demo", accessRole: "demo" });
      await sessionRef(db).set({ hostUid: "host", status: "active" });
    });
  });

  const as = (uid) => testEnv.authenticatedContext(uid).firestore();

  it("lets a signed-in stranger get a session", async () => {
    await assertSucceeds(sessionRef(as("stranger")).get());
  });

  it("denies listing live sessions", async () => {
    await assertFails(as("host").collection("liveSessions").get());
  });

  it("denies unauthenticated session reads", async () => {
    await assertFails(sessionRef(testEnv.unauthenticatedContext().firestore()).get());
  });

  it("lets a host create and update a session", async () => {
    const ref = as("host").collection("liveSessions").doc("session-2");
    await assertSucceeds(ref.set({ hostUid: "host", status: "active" }));
    await assertSucceeds(ref.update({ status: "ended" }));
  });

  it("denies a non-host update", async () => {
    await assertFails(sessionRef(as("stranger")).update({ status: "ended" }));
  });

  it("does not let the host change hostUid", async () => {
    await assertFails(sessionRef(as("host")).update({ hostUid: "stranger" }));
  });

  it("does not let a demo user create a session", async () => {
    await assertFails(
      as("demo").collection("liveSessions").doc("session-2")
        .set({ hostUid: "demo", status: "active" }),
    );
  });

  const playerRef = (db, uid) => sessionRef(db).collection("players").doc(uid);

  it("lets a follower set and remove their own jam part", async () => {
    const ref = playerRef(as("stranger"), "stranger");
    await assertSucceeds(ref.set({ name: "S", role: "Drums" }));
    await assertSucceeds(ref.set({ name: "S", role: "Bass" }));
    await assertSucceeds(ref.delete());
  });

  it("lets a signed-in user read the jam roster", async () => {
    await assertSucceeds(sessionRef(as("host")).collection("players").get());
    await assertFails(
      sessionRef(testEnv.unauthenticatedContext().firestore()).collection("players").get(),
    );
  });

  it("denies writing someone else's jam part or extra fields", async () => {
    await assertFails(playerRef(as("stranger"), "host").set({ name: "H", role: "Keys" }));
    await assertFails(playerRef(as("host"), "stranger").delete());
    await assertFails(
      playerRef(as("stranger"), "stranger").set({ name: "S", role: "Keys", admin: true }),
    );
  });

  it("denies a jam part on a session that does not exist", async () => {
    await assertFails(
      as("stranger").doc("liveSessions/nowhere/players/stranger").set({ name: "S", role: "Keys" }),
    );
  });

  it("denies a jam part with a name or role that is not a short string", async () => {
    const ref = playerRef(as("stranger"), "stranger");
    await assertFails(ref.set({ name: 7, role: "Keys" }));
    await assertFails(ref.set({ name: "n".repeat(201), role: "Keys" }));
    await assertFails(ref.set({ name: "S", role: "r".repeat(41) }));
    await assertFails(ref.set({ name: "S", role: ["Keys"] }));
    await assertFails(ref.set({ role: "Keys" }));
    await assertSucceeds(ref.set({ name: "", role: "Vocals" }));
  });

  it("lets the host set their jam part on the session", async () => {
    await assertSucceeds(sessionRef(as("host")).update({ hostRole: "Keys" }));
  });
});
