/**
 * Tells the app whether a recording it is about to remove is still played by
 * a Song Lab entry somewhere.
 *
 * On the server, because the answer needs every library: a recording taken in
 * the idea inbox keeps its file there when it is linked to a band song. Rules
 * cannot allow a phone to search all of them.
 */
const functions = require("firebase-functions");
const admin = require("firebase-admin");
const { storagePath } = require("./song_cleanup");

if (!admin.apps.length) {
  admin.initializeApp();
}

const db = admin.firestore();
const { HttpsError } = functions.https;

/** The same people who may delete the file (storage.rules). */
async function mayDelete(path, uid) {
  const [root, kind, ownerId] = path.split("/");
  if (root !== "lab_audio" || !ownerId) return false;
  if (kind === "user") return ownerId === uid;
  if (kind !== "band") return false;
  const band = (await db.collection("bands").doc(ownerId).get()).data() || {};
  return [...(band.adminUids || []), ...(band.editorUids || [])].includes(uid);
}

exports.isRecordingUsed = functions.https.onCall(async (request) => {
  if (!request.auth) {
    throw new HttpsError("unauthenticated", "Request must be authenticated.");
  }
  const url = (request.data || {}).url;
  const path = storagePath(url);
  if (!path) throw new HttpsError("invalid-argument", "url is required.");
  if (!(await mayDelete(path, request.auth.uid))) {
    throw new HttpsError("permission-denied", "Not your recording.");
  }
  const entries = db.collectionGroup("labEntries");
  const found = await Promise.all([
    entries.where("attachmentIds", "array-contains", url).limit(1).get(),
    entries.where("midiSong.fileUrl", "==", url).limit(1).get(),
  ]);
  return { used: found.some((snapshot) => !snapshot.empty) };
});
