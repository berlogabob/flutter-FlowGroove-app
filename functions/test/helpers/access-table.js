// Shared by the two access-table suites: reads access_table.json and finds the
// kinds of data that a rules file names but the table does not.

const fs = require("node:fs");
const path = require("node:path");

const root = path.resolve(__dirname, "../../..");
const table = JSON.parse(
  fs.readFileSync(path.join(root, "access_table.json"), "utf8"),
);

const OPS = ["read", "list", "create", "change", "delete"];
const ROLES = table.groups.everyone;

/** The roles in one cell, with group names replaced by their members. */
function rolesIn(cell) {
  const roles = cell.flatMap((name) => table.groups[name] || [name]);
  for (const role of roles) {
    if (!ROLES.includes(role)) throw new Error(`Unknown role "${role}"`);
  }
  return roles;
}

/** One entry per path: { what, path, may: { read: [...roles], ... } }. */
function rows(store) {
  return table[store].flatMap((row) => row.paths.map((rowPath) => ({
    what: row.what,
    path: rowPath,
    may: Object.fromEntries(OPS.map((op) => {
      if (!Array.isArray(row[op])) {
        throw new Error(`"${row.what}" has no column "${op}"`);
      }
      return [op, rolesIn(row[op])];
    })),
  })));
}

/** Every path in a rules file that has at least one `allow`. */
function rulePaths(rules) {
  const text = rules.replace(/\/\/.*$/gm, "");
  const stack = [];
  const found = new Set();
  for (const [token, matched] of
    text.matchAll(/\bmatch\s+(\/\S+)\s*\{|\{|\}|\ballow\b/g)) {
    if (token === "}") {
      stack.pop();
    } else if (token === "allow") {
      found.add(stack.filter(Boolean).join("")
        .replace("/databases/{database}/documents", "")
        .replace("/b/{bucket}/o", "")
        .slice(1));
    } else {
      stack.push(matched || null);
    }
  }
  return [...found].flatMap((found) => {
    // `match /{kind}/{id}` limited by `kind in [...]` is several kinds of data.
    const kind = /\/\{(\w+)\}\/\{\w+\}$/.exec(found);
    const names = kind &&
      new RegExp(`\\b${kind[1]} in \\[([^\\]]+)\\]`).exec(text);
    if (!names) return [found];
    return [...names[1].matchAll(/'(\w+)'/g)]
      .map((name) => found.replace(`{${kind[1]}}`, name[1]));
  });
}

/** Rule paths without a row. Personal data needs a row for both sides. */
function missingRows(rules, store) {
  const have = rows(store).map((row) => row.path);
  const wanted = rulePaths(rules).flatMap((p) =>
    p.startsWith("users/{userId}") ?
      ["{self}", "{other}"].map((who) => p.replace("{userId}", who)) : [p]);
  return wanted.filter((want) => !have.some((row) => covers(row, want)));
}

function covers(row, want) {
  const a = row.split("/");
  const b = want.split("/");
  if (b.at(-1).endsWith("=**}")) return a.length >= b.length;
  return a.length === b.length && b.every((part, i) =>
    part === a[i] || (/^\{\w+\}$/.test(part) &&
      part !== "{self}" && part !== "{other}"));
}

/** The real path of a row for the person asking. */
function pathFor(rowPath, self) {
  return rowPath.replace("{self}", self).replaceAll(/\{(\w+)\}/g, "$1");
}

module.exports = { OPS, ROLES, root, rows, rulePaths, missingRows, pathFor };
