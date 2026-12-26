const fs = require("node:fs");
const path = require("node:path");
const {
  assertFails,
  assertSucceeds,
  initializeTestEnvironment,
} = require("@firebase/rules-unit-testing");

const projectId = "repsync-app-tuner-presets-rules-test";
const rules = fs.readFileSync(
  path.resolve(__dirname, "../../firestore.rules"),
  "utf8",
);

describe("Tuner preset song questions", function () {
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
      await db.collection("users").doc("member").set({ uid: "member", accessRole: "member" });
      await db.collection("bands").doc("band").set({ memberUids: ["member"] });
      const preset = (id, ownerId, bandId) =>
        db.collection("tunerPresets").doc(id)
          .set({ id, ownerId, bandId, scope: "song", songId: "song" });
      await preset("own", "member", null);
      await preset("bands", "other", "band");
      await preset("strangers", "other", null);
    });
  });

  const songPresets = () =>
    testEnv.authenticatedContext("member").firestore()
      .collection("tunerPresets")
      .where("scope", "==", "song")
      .where("songId", "==", "song");

  it("allows the question for your own song tunings", async () => {
    await assertSucceeds(songPresets().where("ownerId", "==", "member").get());
  });

  it("allows the question for the band's song tunings", async () => {
    await assertSucceeds(songPresets().where("bandId", "==", "band").get());
  });

  it("refuses a question that names neither", async () => {
    await assertFails(songPresets().get());
  });
});
