// Runs every row of access_table.json against firestore.rules: each role tries
// each action, and the outcome must be the one in the table.

const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { initializeTestEnvironment } = require("@firebase/rules-unit-testing");
const { OPS, ROLES, root, rows, missingRows, pathFor } =
  require("./helpers/access-table");

const rules = fs.readFileSync(path.join(root, "firestore.rules"), "utf8");
const BAND = "bandId";
const OTHER = "other";
const SIGNED_OUT = "signedOut";

const profile = (uid) => ({
  uid,
  accessRole: uid === "demo" ? "demo" : "member",
  displayName: uid,
});

const band = (over = {}) => ({
  id: BAND,
  name: "Band",
  createdBy: OTHER,
  memberUids: [OTHER, "viewer", "editor", "admin", "demo"],
  editorUids: ["editor"],
  adminUids: [OTHER, "admin", "demo"],
  ...over,
});

const setlist = (over = {}) => ({
  id: "setlistId",
  bandId: BAND,
  name: "Gig",
  eventKit: { stage: {}, rider: [], people: [] },
  ...over,
});

const grant = (uid) => ({ uid, canSuggest: true, access: { stage: "edit" } });

const commit = (authorId) => ({
  id: "commitId",
  canonicalSongId: "canonical",
  baseRevision: 1,
  delta: {},
  operation: "create",
  authorId,
  clientMutationId: "mutation",
});

/**
 * What is stored, what a new record looks like and which changes are tried.
 * A change counts as allowed when any of them goes through.
 */
function records(rowPath, self) {
  const parts = rowPath.split("/");
  const kind = parts.at(-2);
  const id = pathFor(parts.at(-1), self);
  const named = { change: [{ name: "Changed" }] };
  switch (kind) {
    case "users":
      return { stored: profile(id), created: { ...profile(id), accessRole: "member" },
        change: [{ displayName: "Changed" }] };
    case "bands":
      return parts.length > 2 ? { stored: { bandId: BAND }, ...named } : {
        ...named, stored: band(),
        created: band({ createdBy: self, memberUids: [self], editorUids: [], adminUids: [self] }),
      };
    case "commits":
      return { stored: commit(OTHER), created: commit(self), change: [{ message: "Changed" }] };
    case "setlists":
      return { stored: setlist(),
        change: [{ name: "Changed" }, { "eventKit.stage": { "mid-center": [] } }] };
    case "grants":
      // Only a guest has a grant: with one, a stranger would be a guest.
      return { stored: id === "guest" || id === OTHER ? grant(id) : null,
        created: grant(id), change: [{ "access.rider": "edit" }] };
    case "suggestions": {
      const suggestion = (authorUid) =>
        ({ id, type: "note", text: "Swap", status: "open", authorUid });
      return { stored: suggestion(OTHER), created: suggestion(self),
        change: [{ status: "accepted" }] };
    }
    case "labEntries":
      return { stored: { id, authorId: id === self ? self : OTHER },
        created: { id, authorId: self }, change: [{ body: "Changed" }] };
    case "liveSessions":
      return { stored: { hostUid: id, status: "active" }, change: [{ status: "ended" }] };
    case "players":
      return { stored: { name: id, role: "Drums" }, change: [{ role: "Bass" }] };
    case "tunerPresets": {
      const own = id === self || id === OTHER;
      const preset = (ownerId) => ({
        id, ownerId, name: "Preset",
        scope: own ? "account" : id === "bandPreset" ? "band" : "song",
        bandId: own ? null : BAND,
        songId: id === "bandSongPreset" ? "songId" : null,
      });
      return { ...named, stored: preset(id === self ? self : OTHER),
        created: preset(id === OTHER ? OTHER : self),
        list: (col) => own ?
          col.where("ownerId", "==", id).where("scope", "==", "account") :
          col.where("bandId", "==", BAND).where("scope", "==", preset().scope) };
    }
    default:
      return { stored: { id }, change: [{ value: "changed" }] };
  }
}

/** Seeing nothing counts as refused, an unexpected error fails the test. */
async function allowed(attempt) {
  try {
    return (await attempt()) !== false;
  } catch (error) {
    if (error.code === "permission-denied") return false;
    throw error;
  }
}

describe("Access table: database", function () {
  this.timeout(60000);
  let env;
  const clients = {};

  before(async () => {
    env = await initializeTestEnvironment({
      projectId: "repsync-app-access-table-test",
      firestore: { rules },
    });
    for (const role of ROLES) {
      clients[role] = env.authenticatedContext(role).firestore();
    }
    clients[SIGNED_OUT] = env.unauthenticatedContext().firestore();
  });
  after(async () => env && env.cleanup());

  async function seed(db) {
    const writes = [...ROLES, OTHER].map((uid) =>
      db.doc(`users/${uid}`).set(profile(uid)));
    writes.push(db.doc(`bands/${BAND}`).set(band()));
    for (const owner of [`bands/${BAND}`, `users/${OTHER}`]) {
      writes.push(db.doc(`${owner}/setlists/setlistId`).set(setlist()));
      writes.push(db.doc(`${owner}/setlists/setlistId/grants/guest`).set(grant("guest")));
    }
    // A jam part is written only under a session that exists.
    writes.push(db.doc(`liveSessions/${OTHER}`).set({ hostUid: OTHER, status: "active" }));
    await Promise.all(writes);
  }

  async function tryOut(op, db, target, record, rowPath, self) {
    const doc = db.doc(target);
    switch (op) {
      case "read":
        return allowed(async () => (await doc.get()).exists);
      case "list": {
        const query = rowPath === "bands/{bandId}" ?
          doc.parent.where("memberUids", "array-contains", self) :
          record.list ? record.list(doc.parent) : doc.parent;
        return allowed(async () =>
          (await query.get()).docs.some((d) => d.ref.path === target));
      }
      case "create":
        return allowed(() => doc.set(record.created || record.stored));
      case "delete":
        return allowed(() => doc.delete());
      default:
        for (const change of record.change) {
          if (await allowed(() => doc.update(change))) return true;
        }
        return false;
    }
  }

  it("every kind of data in firestore.rules has a row", () => {
    assert.deepEqual(missingRows(rules, "database"), []);
  });

  for (const row of rows("database")) {
    it(`${row.what}: ${row.path}`, async () => {
      const wrong = [];
      await env.clearFirestore();
      await env.withSecurityRulesDisabled(async (context) => {
        const server = context.firestore();
        await seed(server);
        for (const self of [...ROLES, SIGNED_OUT]) {
          const target = pathFor(row.path, self);
          const record = records(row.path, self);
          for (const op of OPS) {
            if (op === "create" || !record.stored) {
              await server.doc(target).delete();
            } else {
              await server.doc(target).set(record.stored);
            }
            const may = await tryOut(op, clients[self], target, record, row.path, self);
            if (may !== row.may[op].includes(self)) {
              wrong.push(`${self} ${may ? "can" : "cannot"} ${op}`);
            }
          }
        }
      });
      assert.deepEqual(wrong, []);
    });
  }
});
