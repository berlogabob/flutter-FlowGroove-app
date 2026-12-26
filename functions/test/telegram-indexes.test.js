const assert = require("node:assert/strict");
const { fieldOverrides } = require("../../firestore.indexes.json");

describe("Firestore indexes for the daily reminder", () => {
  // The emulator does not enforce indexes, so the file itself is checked.
  it("lists the rehearsal status index", () => {
    const entry = fieldOverrides.find(
      (o) => o.collectionGroup === "rehearsals" && o.fieldPath === "status",
    );
    assert.ok(entry, "rehearsals.status is missing");
    const has = (want) =>
      entry.indexes.some((i) => Object.keys(want).every((k) => i[k] === want[k]));
    assert.ok(has({ order: "ASCENDING", queryScope: "COLLECTION_GROUP" }));
    // An override replaces the automatic indexes, so these must be listed too.
    assert.ok(has({ order: "ASCENDING", queryScope: "COLLECTION" }));
    assert.ok(has({ order: "DESCENDING", queryScope: "COLLECTION" }));
    assert.ok(has({ arrayConfig: "CONTAINS", queryScope: "COLLECTION" }));
  });
});
