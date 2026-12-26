/**
 * Server-authoritative account deletion (Google Play data-deletion requirement).
 *
 * Runs entirely with the Admin SDK, so it deletes the Firebase Auth user
 * directly — no client `requires-recent-login` re-auth dance needed. It deletes
 * their files, detaches the user from every band, deletes all of their personal
 * data (users/{uid} + every subcollection), and finally the Auth account. Mirrors the server-authoritative pattern in
 * src/bands.js / src/band_avatar.js.
 */
const functions = require("firebase-functions");
const admin = require("firebase-admin");

if (!admin.apps.length) {
  admin.initializeApp();
}

const db = admin.firestore();
const { joinAttemptRef } = require("./bands");
const { purgeUserGrants, purgePersonalEventGrants } = require("./events");

async function isDemoUser(uid, token) {
  if (token && token.demo === true) return true;
  const userDoc = await db.collection("users").doc(uid).get();
  return userDoc.exists && userDoc.data().accessRole === "demo";
}

/**
 * Removes `uid` from every band. Per band, in a transaction:
 *  - drop them from members + all effective uid arrays;
 *  - if the band is left with no members or grants, delete it (its songs/setlists
 *    subcollections are cascaded afterwards with recursiveDelete; the
 *    onBandDeleted trigger also clears its event links and Storage files);
 *  - if the band is left with members but no admin, promote the first remaining
 *    member so the band is never orphaned.
 *    ponytail: promote-first-member is the simplest non-orphan rule; swap for an
 *    explicit owner-succession prompt if bands need a say in who inherits admin.
 */
async function removeFromAllBands(uid) {
  const fields = ["memberUids", "adminUids", "editorUids"];
  const snapshots = await Promise.all(fields.map((field) =>
    db.collection("bands").where(field, "array-contains", uid).get(),
  ));
  const bandRefs = new Map();
  for (const snap of snapshots) {
    for (const doc of snap.docs) bandRefs.set(doc.id, doc.ref);
  }
  const emptied = [];
  for (const bandRef of bandRefs.values()) {
    const wasEmptied = await db.runTransaction(async (tx) => {
      const bandDoc = await tx.get(bandRef);
      if (!bandDoc.exists) return false;
      const band = bandDoc.data() || {};
      const members = (Array.isArray(band.members) ? band.members : []).filter(
        (m) => m && m.uid !== uid,
      );
      const arrays = {};
      for (const field of fields) {
        arrays[field] = (Array.isArray(band[field]) ? band[field] : []).filter(
          (memberUid) => memberUid !== uid,
        );
      }
      if (members.length === 0 && fields.every((field) => arrays[field].length === 0)) {
        tx.delete(bandRef);
        return true;
      }
      if (members.length > 0 && arrays.adminUids.length === 0) {
        members[0] = { ...members[0], role: "admin" };
        arrays.adminUids.push(members[0].uid);
      }
      tx.set(bandRef, { members, ...arrays }, { merge: true });
      return false;
    });
    if (wasEmptied) emptied.push(bandRef);
  }
  for (const ref of emptied) {
    await db.recursiveDelete(ref);
  }
}

/** Builds the deleteAccount callable; getAuth/getBucket injectable for testing. */
function makeDeleteAccount({ getAuth, getBucket } = {}) {
  return functions.https.onCall(async (request) => {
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
        "Demo accounts cannot be deleted.",
      );
    }

    // 1. Files first, while everything else is still there: if Storage fails,
    //    the user keeps the account and can try again. Once the Auth account is
    //    gone nobody can read or remove these. Band audio is left alone: it
    //    belongs to the band, not the departing member.
    const bucket = (getBucket || (() => admin.storage().bucket()))();
    try {
      await bucket.file(`profile_pictures/${uid}.jpg`).delete().catch((e) => {
        if (e.code !== 404) throw e; // There never was a picture.
      });
      await bucket.deleteFiles({ prefix: `lab_audio/user/${uid}/` });
    } catch (e) {
      console.error(`deleteAccount ${uid}: files not deleted: ${e.message}`);
      throw new functions.https.HttpsError(
        "unavailable",
        "Could not delete your files. Please try again.",
      );
    }

    // 2. Detach from shared band data.
    await removeFromAllBands(uid);

    // 2b. Release grants held in other scopes, then clear owned personal
    // event grants, guests' invites and share links. The invite index and
    // personal setlists must still exist for cleanup to find those records.
    await purgeUserGrants(uid);
    await purgePersonalEventGrants(uid);

    // 3. Delete all personal data (user doc + every subcollection).
    await db.recursiveDelete(db.collection("users").doc(uid));

    // 3b. Revoke MCP API keys and pending Telegram link tokens (top-level
    // collections, so the recursive delete above never reaches them).
    for (const col of ["apiKeys", "telegramLinkTokens"]) {
      const snap = await db.collection(col).where("uid", "==", uid).get();
      await Promise.all(snap.docs.map((d) => d.ref.delete()));
    }
    // Personal tuner presets go; those shared with a band are the band's.
    const presets = await db.collection("tunerPresets")
      .where("ownerId", "==", uid).get();
    await Promise.all(presets.docs
      .filter((d) => !d.data().bandId)
      .map((d) => d.ref.delete()));
    await joinAttemptRef(`uid:${uid}`).delete();

    // 4. Delete the Auth account last, so a failure above leaves the user able
    //    to retry. Admin SDK delete bypasses the client recent-login rule.
    const auth = (getAuth || (() => admin.auth()))();
    await auth.deleteUser(uid);

    // 5. A device that was still signed in may have written the profile back.
    try {
      await db.recursiveDelete(db.collection("users").doc(uid));
    } catch (e) {
      // The account is gone, so there is no other try: say whose data is left.
      console.error(`deleteAccount ${uid}: last clean-up failed: ${e.message}`);
    }

    return { ok: true };
  });
}

exports.makeDeleteAccount = makeDeleteAccount;
exports.deleteAccount = makeDeleteAccount();
