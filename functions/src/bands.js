const crypto = require("node:crypto");
const functions = require("firebase-functions");
const functionsV1 = require("firebase-functions/v1");
const admin = require("firebase-admin");

if (!admin.apps.length) {
  admin.initializeApp();
}

const db = admin.firestore();

function cleanString(value) {
  return typeof value === "string" ? value.trim() : "";
}

async function isDemoUser(uid, token) {
  if (token && token.demo === true) return true;
  const userDoc = await db.collection("users").doc(uid).get();
  return userDoc.exists && userDoc.data().accessRole === "demo";
}

// Same alphabet and length as Band.generateUniqueInviteCode in the app.
const CODE_CHARS = "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789";
function newInviteCode() {
  return Array.from({ length: 6 }, () => CODE_CHARS[crypto.randomInt(36)]).join("");
}

const DAY_MS = 24 * 60 * 60 * 1000;
const INVITE_TTL_MS = 7 * DAY_MS;
// The daily run replaces a code that would end before the next run, so the
// code on the band, which every app version shows, always works.
const INVITE_RENEW_MS = DAY_MS + 60 * 60 * 1000;

const MAX_WRONG_CODES = 5;
const WRONG_CODE_WINDOW_MS = 15 * 60 * 1000;

/**
 * { code, expiresAt }: the code the band has now and when it ends. Kept beside
 * the band document, not on it: apps write that one, and an old copy of a code
 * saved back there must not make it work again.
 */
function inviteStateRef(bandRef) {
  return bandRef.collection("serverState").doc("invite");
}

/** What a former member may be when they come back. Only viewers have one. */
function formerBandRef(uid, bandId) {
  return db.collection("users").doc(uid).collection("formerBands").doc(bandId);
}

/** The band this code opens now. Unknown, replaced and ended codes look alike. */
async function findInvitedBand(database, code) {
  const snapshot = await database
    .collection("bands")
    .where("inviteCode", "==", code)
    .limit(1)
    .get();
  if (!snapshot.empty) {
    const doc = snapshot.docs[0];
    const state = await inviteStateRef(doc.ref).get();
    // No state yet: the next daily run starts this code's week.
    if (!state.exists || (state.data().code === code &&
        state.data().expiresAt > Date.now())) return doc;
  }
  throw new functions.https.HttpsError("not-found", "Invalid invite code.");
}

/**
 * The caller's address, or "" when unknown. The last entry is the one the
 * platform added; the ones before it are whatever the caller sent. An IPv6
 * customer has a whole /64, so that counts as one caller.
 */
function callerNetwork(rawRequest) {
  const forwarded = cleanString(
    ((rawRequest && rawRequest.headers) || {})["x-forwarded-for"]);
  const ip = (forwarded.split(",").pop().trim() ||
    cleanString(rawRequest && rawRequest.ip)).replace(/^::ffff:(?=\d+\.)/i, "");
  if (!ip.includes(":")) return ip;
  const [head, tail] = ip.split("::").map((part) => part.split(":").filter(Boolean));
  const zeros = tail ? Array(Math.max(0, 8 - head.length - tail.length)).fill("0") : [];
  return [...head, ...zeros, ...(tail || [])].slice(0, 4).join(":");
}

/** Where wrong codes are counted; `key` is `uid:<uid>` or `net:<network>`. */
function joinAttemptRef(key) {
  return db.collection("joinAttempts")
    .doc(crypto.createHash("sha256").update(key).digest("hex"));
}

/**
 * Runs `lookup` and counts a not-found as a wrong code, per account and per
 * network. After MAX_WRONG_CODES in the window nothing is looked up at all.
 */
async function withWrongCodeLimit(request, lookup) {
  const network = callerNetwork(request.rawRequest);
  const keys = [
    ...(request.auth ? [`uid:${request.auth.uid}`] : []),
    ...(network ? [`net:${network}`] : []),
  ];
  const refs = (keys.length ? keys : ["unknown"]).map(joinAttemptRef);
  const { found, miss } = await db.runTransaction(async (transaction) => {
    const now = Date.now();
    const attempts = (await transaction.getAll(...refs)).map((doc) =>
      doc.exists && doc.data().resetAt > now ?
        doc.data() : { count: 0, resetAt: now + WRONG_CODE_WINDOW_MS });
    if (attempts.some((a) => a.count >= MAX_WRONG_CODES)) {
      throw new functions.https.HttpsError(
        "resource-exhausted",
        "Too many wrong codes. Wait 15 minutes and try again.",
      );
    }
    const result = {};
    try {
      result.found = await lookup();
    } catch (e) {
      if (e.code !== "not-found") throw e;
      result.miss = e;
    }
    // Written for a right code too: tries sent at the same moment then run one
    // after another, and none of them slips past the count.
    refs.forEach((ref, i) => transaction.set(ref, {
      count: attempts[i].count + (result.miss ? 1 : 0),
      resetAt: attempts[i].resetAt,
    }));
    return result;
  }, { maxAttempts: 10 });
  if (miss) throw miss;
  return found;
}

/**
 * Daily: starts the week of codes that have none yet, replaces the ones about
 * to end, and clears old wrong-code counts. Reads every band.
 */
async function renewInviteCodes(now = Date.now()) {
  const bands = await db.collection("bands").select("inviteCode").get();
  for (const { ref: bandRef } of bands.docs) {
    try {
      await db.runTransaction(async (transaction) => {
        const stateRef = inviteStateRef(bandRef);
        const [bandDoc, stateDoc] = await transaction.getAll(bandRef, stateRef);
        const current = bandDoc.exists && bandDoc.data().inviteCode;
        if (!current) return;
        const endsSoon = (time) => time - now <= INVITE_RENEW_MS;
        let state = stateDoc.data();
        if (!state) {
          // A new band's week began with the band. Codes from before this rule
          // get a full week from now.
          const fromStart = bandDoc.createTime.toMillis() + INVITE_TTL_MS;
          state = {
            code: current,
            expiresAt: endsSoon(fromStart) ?
              now + INVITE_TTL_MS : Math.min(fromStart, now + INVITE_TTL_MS),
          };
        } else if (endsSoon(state.expiresAt)) {
          state = { code: newInviteCode(), expiresAt: now + INVITE_TTL_MS };
        }
        transaction.set(stateRef, state);
        if (state.code !== current) {
          transaction.update(bandRef, { inviteCode: state.code });
        }
      });
    } catch (e) {
      console.error(`renewInviteCodes ${bandRef.id}: ${e.message}`);
    }
  }
  const old = await db.collection("joinAttempts").where("resetAt", "<=", now).get();
  await Promise.all(old.docs.map((doc) => doc.ref.delete()));
}

// Exported for tests.
exports.callerNetwork = callerNetwork;
exports.joinAttemptRef = joinAttemptRef;
exports.renewInviteCodes = renewInviteCodes;
exports.renewBandInvites = functionsV1.runWith({ timeoutSeconds: 540 }).pubsub
  .schedule("every 24 hours")
  .onRun(() => renewInviteCodes());

/**
 * Supplies legacy defaults only when a permission array is missing or invalid.
 */
function deriveUidArrays(members) {
  const memberUids = members.map((m) => m.uid);
  const adminUids = members
    .filter((m) => m.role === "admin")
    .map((m) => m.uid);
  const editorUids = members
    .filter((m) => m.role === "editor")
    .map((m) => m.uid);
  return { memberUids, adminUids, editorUids };
}

function effectiveUidArrays(band, members) {
  const arrays = {};
  let fallback;
  for (const field of ["memberUids", "adminUids", "editorUids"]) {
    if (Array.isArray(band[field])) {
      arrays[field] = [...band[field]];
    } else {
      fallback = fallback || deriveUidArrays(members);
      arrays[field] = fallback[field];
    }
  }
  return arrays;
}

/**
 * Public invite lookup for the join Welcome screen. Callable WITHOUT auth so a
 * brand-new (logged-out) recipient can see which band they were invited to
 * before signing in. Returns only a public-safe subset — never members, songs,
 * or emails. The invite code is already the shared secret.
 */
// Pure handler (injectable db) so it can be unit-tested without the emulator.
async function bandInviteInfo(database, rawCode) {
  const code = cleanString(rawCode).toUpperCase();
  if (!code) {
    throw new functions.https.HttpsError(
      "invalid-argument",
      "An invite code is required.",
    );
  }
  const doc = await findInvitedBand(database, code);
  const band = doc.data() || {};
  const members = Array.isArray(band.members) ? band.members : [];
  // Best-effort "invited by": the code is band-wide, so we can't know the actual
  // sharer — surface the admin's DISPLAY NAME only (never email) as a soft hint.
  const adminMember = members.find((m) => m && m.role === "admin");
  const adminName = cleanString(adminMember && adminMember.displayName) || null;
  return {
    bandId: doc.id,
    name: band.name || "",
    memberCount: members.length,
    adminName,
  };
}

exports.bandInviteInfo = bandInviteInfo;
exports.getBandInviteInfo = functions.https.onCall((request) =>
  withWrongCodeLimit(request, () => bandInviteInfo(db, (request.data || {}).code)),
);

/**
 * Idempotent, server-authoritative band join.
 *
 * Input: { code } (invite code) or { bandId }.
 * - Validates the invite code / band id.
 * - If the caller is already a member, returns { alreadyMember: true } (no error).
 * - Otherwise atomically appends the caller as an `editor` member, or as a
 *   `viewer` when that is what they were when they left, and adds their UID to the permission arrays, then registers the band
 *   under users/{uid}/bands/{bandId}.
 * - Demo users are rejected.
 */
exports.joinBand = functions.https.onCall(async (request) => {
  const data = request.data || {};
  const context = { auth: request.auth };
  if (!context.auth) {
    throw new functions.https.HttpsError(
      "unauthenticated",
      "Request must be authenticated.",
    );
  }

  const uid = context.auth.uid;
  if (await isDemoUser(uid, context.auth.token || {})) {
    throw new functions.https.HttpsError(
      "failed-precondition",
      "Demo users cannot join bands.",
    );
  }

  const payload = data || {};
  const code = cleanString(payload.code).toUpperCase();
  const bandId = cleanString(payload.bandId);

  // A valid invite code is mandatory: a bare band id (a UUID that leaks via
  // shared links) must never be enough to become a member. bandId, when sent,
  // only has to agree with the code.
  if (!code) {
    throw new functions.https.HttpsError(
      "invalid-argument",
      "An invite code is required.",
    );
  }

  const { ref: bandRef } = await withWrongCodeLimit(request, () =>
    findInvitedBand(db, code));
  if (bandId && bandId !== bandRef.id) {
    throw new functions.https.HttpsError(
      "invalid-argument",
      "Invite code does not match this band.",
    );
  }

  const token = context.auth.token || {};
  const userRef = db.collection("users").doc(uid).collection("bands")
    .doc(bandRef.id);
  const formerRef = formerBandRef(uid, bandRef.id);

  const result = await db.runTransaction(async (transaction) => {
    const [bandDoc, former] = await transaction.getAll(bandRef, formerRef);
    if (!bandDoc.exists) {
      throw new functions.https.HttpsError("not-found", "Band not found.");
    }

    const band = bandDoc.data() || {};
    // The lookup ran outside the transaction: the code may have been replaced.
    if (band.inviteCode !== code) {
      throw new functions.https.HttpsError("not-found", "Invalid invite code.");
    }
    const members = Array.isArray(band.members) ? band.members : [];
    const bandName = band.name || "";

    const arrays = effectiveUidArrays(band, members);
    const existingMember = members.find((m) => m && m.uid === uid);
    const joinRole = existingMember ? existingMember.role :
      former.exists ? "viewer" : "editor";
    if (!arrays.memberUids.includes(uid)) arrays.memberUids.push(uid);
    if (joinRole === "admin" && !arrays.adminUids.includes(uid)) {
      arrays.adminUids.push(uid);
    }
    if (joinRole === "editor" && !arrays.editorUids.includes(uid)) {
      arrays.editorUids.push(uid);
    }
    if (existingMember) {
      transaction.set(bandRef, arrays, { merge: true });
      transaction.set(
        userRef,
        { bandId: bandRef.id, joinedAt: admin.firestore.FieldValue.serverTimestamp() },
        { merge: true },
      );
      return { alreadyMember: true, bandId: bandRef.id, bandName };
    }

    const newMember = {
      uid,
      role: joinRole,
      displayName: token.name || null,
      email: token.email || null,
      musicRoles: [],
    };
    const newMembers = [...members, newMember];

    transaction.set(
      bandRef,
      { members: newMembers, ...arrays },
      { merge: true },
    );
    transaction.delete(formerRef);
    transaction.set(
      userRef,
      { bandId: bandRef.id, joinedAt: admin.firestore.FieldValue.serverTimestamp() },
      { merge: true },
    );

    return { alreadyMember: false, bandId: bandRef.id, bandName };
  });

  return result;
});

const VALID_ROLES = ["admin", "editor", "viewer"];

/**
 * Admin-only band member management.
 *
 * Input: { bandId, targetUid, action, role?, musicRoles? }
 *   action = "setRole"        -> set targetUid's permission role (requires role)
 *   action = "setMusicRoles"  -> replace targetUid's musicRoles (requires musicRoles[])
 *   action = "remove"         -> remove targetUid from the band; an admin
 *                                removing someone else also replaces the
 *                                invite code, which that person has seen
 *
 * The caller must be an effective admin, except for self-removal. Members and
 * affected permission array entries are updated atomically; removing a
 * member also deletes their users/{uid}/bands/{bandId} reference.
 */
exports.updateBandMember = functions.https.onCall(async (request) => {
  const data = request.data || {};
  const context = { auth: request.auth };
  if (!context.auth) {
    throw new functions.https.HttpsError(
      "unauthenticated",
      "Request must be authenticated.",
    );
  }

  const callerUid = context.auth.uid;
  if (await isDemoUser(callerUid, context.auth.token || {})) {
    throw new functions.https.HttpsError(
      "failed-precondition",
      "Demo users cannot manage band members.",
    );
  }

  const payload = data || {};
  const bandId = cleanString(payload.bandId);
  const targetUid = cleanString(payload.targetUid);
  const action = cleanString(payload.action);

  if (!bandId || !targetUid || !action) {
    throw new functions.https.HttpsError(
      "invalid-argument",
      "bandId, targetUid and action are required.",
    );
  }
  if (!["setRole", "setMusicRoles", "remove"].includes(action)) {
    throw new functions.https.HttpsError(
      "invalid-argument",
      `Unknown action "${action}".`,
    );
  }

  const role = cleanString(payload.role);
  if (action === "setRole" && !VALID_ROLES.includes(role)) {
    throw new functions.https.HttpsError(
      "invalid-argument",
      `Invalid role "${role}".`,
    );
  }
  const musicRoles = Array.isArray(payload.musicRoles)
    ? payload.musicRoles.filter((r) => typeof r === "string")
    : [];

  const bandRef = db.collection("bands").doc(bandId);
  const targetPersonalRef = db
    .collection("users")
    .doc(targetUid)
    .collection("bands")
    .doc(bandId);

  await db.runTransaction(async (transaction) => {
    const bandDoc = await transaction.get(bandRef);
    if (!bandDoc.exists) {
      throw new functions.https.HttpsError("not-found", "Band not found.");
    }

    const band = bandDoc.data() || {};
    const members = Array.isArray(band.members) ? [...band.members] : [];

    // Authorize: admins can manage any member. A non-admin member may still
    // remove *themselves* (leave the band) — the only self-service action.
    const arrays = effectiveUidArrays(band, members);
    const callerIsAdmin = arrays.adminUids.includes(callerUid);
    const isSelfRemoval = action === "remove" && targetUid === callerUid;
    if (!callerIsAdmin && !isSelfRemoval) {
      throw new functions.https.HttpsError(
        "permission-denied",
        "Only band admins can manage members.",
      );
    }

    const targetIndex = members.findIndex((m) => m && m.uid === targetUid);
    if (targetIndex === -1) {
      throw new functions.https.HttpsError(
        "not-found",
        "Target user is not a member of this band.",
      );
    }

    const adminCount = arrays.adminUids.length;
    const targetIsAdmin = arrays.adminUids.includes(targetUid);
    const target = { ...members[targetIndex] };

    if (action === "remove") {
      // Last member leaving dissolves the band: delete the band document and
      // the leaver's personal ref atomically. Without this a sole admin could
      // never get rid of their band — removeMember would hit the "last admin"
      // guard below forever, surfacing as an error on every leave attempt.
      // The band's subcollections, event links and Storage files are cascaded
      // by the onBandDeleted trigger (src/events.js).
      if (members.length === 1 && targetUid === callerUid) {
        transaction.delete(bandRef);
        transaction.delete(targetPersonalRef);
        return;
      }
      if (targetIsAdmin && adminCount <= 1) {
        throw new functions.https.HttpsError(
          "failed-precondition",
          "Cannot remove the last admin. Assign another admin first.",
        );
      }
      members.splice(targetIndex, 1);
      if (!targetIsAdmin && !arrays.editorUids.includes(targetUid)) {
        transaction.set(formerBandRef(targetUid, bandId), { role: "viewer" });
      }
      for (const field of ["memberUids", "adminUids", "editorUids"]) {
        arrays[field] = arrays[field].filter((uid) => uid !== targetUid);
      }
      transaction.delete(targetPersonalRef);
    } else if (action === "setRole") {
      if (
        targetIsAdmin &&
        role !== "admin" &&
        adminCount <= 1
      ) {
        throw new functions.https.HttpsError(
          "failed-precondition",
          "A band must keep at least one admin.",
        );
      }
      for (const [field, arrayRole] of [["adminUids", "admin"], ["editorUids", "editor"]]) {
        arrays[field] = arrays[field].filter((uid) => uid !== targetUid);
        if (role === arrayRole) arrays[field].push(targetUid);
      }
      target.role = role;
      members[targetIndex] = target;
    } else {
      target.musicRoles = musicRoles;
      members[targetIndex] = target;
    }

    const newCode = action === "remove" && !isSelfRemoval ? newInviteCode() : null;
    if (newCode) {
      transaction.set(inviteStateRef(bandRef), {
        code: newCode, expiresAt: Date.now() + INVITE_TTL_MS,
      });
    }
    transaction.set(
      bandRef,
      {
        members,
        ...arrays,
        ...(newCode ? { inviteCode: newCode } : {}),
      },
      { merge: true },
    );
  });

  return { ok: true };
});
