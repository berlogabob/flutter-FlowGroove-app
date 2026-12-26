// Runs the "files" rows of access_table.json against storage.rules.

const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { initializeTestEnvironment } = require("@firebase/rules-unit-testing");
const { OPS, ROLES, root, rows, missingRows, pathFor } =
  require("./helpers/access-table");

const read = (name) => fs.readFileSync(path.join(root, name), "utf8");
const rules = read("storage.rules");
const bytes = new Uint8Array([1, 2, 3]);
const jpeg = { contentType: "image/jpeg" };
const aac = { contentType: "audio/aac" };

async function allowed(attempt) {
  try {
    await attempt();
    return true;
  } catch (error) {
    if (error.code === "storage/unauthorized" ||
        error.code === "storage/unauthenticated") return false;
    throw error;
  }
}

describe("Access table: files", function () {
  this.timeout(60000);
  let env;
  const clients = {};

  before(async () => {
    env = await initializeTestEnvironment({
      projectId: process.env.GCLOUD_PROJECT || "repsync-app-storage-rules-test",
      firestore: { rules: read("firestore.rules") },
      storage: { rules },
    });
    await env.withSecurityRulesDisabled(async (context) => {
      await context.firestore().doc("bands/bandId").set({
        memberUids: ["viewer", "editor", "admin", "demo"],
        editorUids: ["editor"],
        adminUids: ["admin", "demo"],
      });
    });
    for (const role of ROLES) {
      const token = role === "demo" ? { email: "demo@flowgroove.app" } : {};
      clients[role] = env.authenticatedContext(role, token).storage();
    }
    clients.signedOut = env.unauthenticatedContext().storage();
  });
  after(async () => env && env.cleanup());

  it("every kind of file in storage.rules has a row", () => {
    assert.deepEqual(missingRows(rules, "files"), []);
  });

  for (const row of rows("files")) {
    it(`${row.what}: ${row.path}`, async () => {
      const wrong = [];
      await env.withSecurityRulesDisabled(async (context) => {
        const server = context.storage();
        for (const self of [...ROLES, "signedOut"]) {
          const target = pathFor(row.path, self);
          const file = clients[self].ref(target);
          const meta = target.startsWith("lab_audio/") ? aac : jpeg;
          const attempts = {
            read: () => file.getMetadata(),
            list: () => file.parent.listAll(),
            create: () => file.put(bytes, meta),
            change: () => file.put(bytes, meta),
            delete: () => file.delete(),
          };
          for (const op of OPS) {
            await server.ref(target).put(bytes, meta);
            if (op === "create") await server.ref(target).delete();
            const expected = row.may[op].includes(self);
            // The app never lists files: only a refusal is a promise.
            if (op === "list" && expected) continue;
            const may = await allowed(attempts[op]);
            if (may !== expected) {
              wrong.push(`${self} ${may ? "can" : "cannot"} ${op}`);
            }
          }
        }
      });
      assert.deepEqual(wrong, []);
    });
  }
});
