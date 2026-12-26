// appConfig holds settings every signed-in app reads, such as the lowest build
// still allowed. Only the owner changes it, in the console.

const fs = require("node:fs");
const path = require("node:path");
const {
  assertFails,
  assertSucceeds,
  initializeTestEnvironment,
} = require("@firebase/rules-unit-testing");

const projectId = "repsync-app-rules-test";
const rules = fs.readFileSync(
  path.resolve(__dirname, "../../firestore.rules"),
  "utf8",
);

describe("appConfig Firestore rules", function () {
  this.timeout(20000);

  let testEnv;

  before(async () => {
    testEnv = await initializeTestEnvironment({ projectId, firestore: { rules } });
  });

  after(async () => {
    if (testEnv) await testEnv.cleanup();
  });

  beforeEach(async () => {
    await testEnv.clearFirestore();
    await testEnv.withSecurityRulesDisabled((ctx) =>
      ctx.firestore().doc("appConfig/minVersion").set({ minBuild: 1 }));
  });

  it("lets a signed-in user read", async () => {
    const db = testEnv.authenticatedContext("user-1").firestore();
    await assertSucceeds(db.doc("appConfig/minVersion").get());
  });

  it("denies reads before signing in", async () => {
    const db = testEnv.unauthenticatedContext().firestore();
    await assertFails(db.doc("appConfig/minVersion").get());
  });

  it("denies every write", async () => {
    const db = testEnv.authenticatedContext("user-1").firestore();
    await assertFails(db.doc("appConfig/other").set({ minBuild: 1 }));
    await assertFails(db.doc("appConfig/minVersion").update({ minBuild: 2 }));
    await assertFails(db.doc("appConfig/minVersion").delete());
  });
});
