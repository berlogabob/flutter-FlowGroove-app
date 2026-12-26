/**
 * Clears what a deleted song leaves behind: its Song Lab (entries, tasks,
 * versions) and the audio of it. Firestore never cascades a delete.
 *
 * A trigger rather than code in the delete paths: the app has several of them,
 * works offline, and older versions must be cleaned up after too. A song linked
 * to the catalog is not removed but marked with `deletedAt`; that counts as
 * deleted here, and its history stays with it.
 */
const functionsV1 = require("firebase-functions/v1");
const admin = require("firebase-admin");

if (!admin.apps.length) {
  admin.initializeApp();
}

const db = admin.firestore();
const LAB_COLLECTIONS = ["labEntries", "tasks", "versions"];

/**
 * Undo writes back only the song, so its Lab must still be there then: wait as
 * long as a deleted setlist does (setlistPurge in events.js), then check that
 * the song is still deleted. An object so tests can change both.
 */
const songCleanup = {
  delayMs: 60 * 1000,
  getBucket: () => admin.storage().bucket(),
};

function isDeleted(snapshot) {
  return !snapshot.exists || snapshot.data().deletedAt != null;
}

/** What is to go: everything under a removed song, the Lab of a marked one. */
async function leftovers(songRef, snapshot) {
  const collections = snapshot.exists
    ? LAB_COLLECTIONS.map((name) => songRef.collection(name))
    : await songRef.listCollections();
  const filled = await Promise.all(
    collections.map(async (col) => !(await col.limit(1).get()).empty),
  );
  return collections.filter((_, i) => filled[i]);
}

/** The Storage path in a download URL, or null. */
function storagePath(url) {
  const match = /\/o\/([^?#]+)/.exec(typeof url === "string" ? url : "");
  if (!match) return null;
  try {
    return decodeURIComponent(match[1]);
  } catch (e) {
    return null;
  }
}

function filesOf(entry) {
  const urls = [
    ...(Array.isArray(entry.attachmentIds) ? entry.attachmentIds : []),
    entry.midiSong && entry.midiSong.fileUrl,
  ];
  return urls.map(storagePath).filter(Boolean);
}

/** Files that any Lab entry of this library still plays. */
async function filesInUse(songsCol) {
  const songs = await songsCol.listDocuments();
  const used = new Set();
  for (const song of songs) {
    const entries = await song.collection("labEntries").get();
    for (const doc of entries.docs) filesOf(doc.data()).forEach((f) => used.add(f));
  }
  return used;
}

/** Runs once the Undo time is over. Repeating it is harmless. */
async function purgeDeletedSong(songRef) {
  const song = await songRef.get();
  if (!isDeleted(song)) return false;

  const [ownerCollection, ownerId, , songId] = songRef.path.split("/");
  const ownerFolder =
    `lab_audio/${ownerCollection === "bands" ? "band" : "user"}/${ownerId}/`;
  const songFolder = `${ownerFolder}${songId}/`;
  // A recording linked from the idea inbox keeps its file there. Entries are
  // written by the app, so a file outside the owner's folder is not touched.
  const entries = await songRef.collection("labEntries").get();
  const elsewhere = new Set(
    entries.docs.flatMap((doc) => filesOf(doc.data())).filter((file) =>
      file.startsWith(ownerFolder) && !file.startsWith(songFolder)),
  );

  for (const col of await leftovers(songRef, song)) {
    await db.recursiveDelete(col);
  }

  try {
    const bucket = songCleanup.getBucket();
    await bucket.deleteFiles({ prefix: songFolder });
    if (elsewhere.size > 0) {
      const used = await filesInUse(songRef.parent);
      for (const file of elsewhere) {
        if (!used.has(file)) {
          await bucket.file(file).delete({ ignoreNotFound: true });
        }
      }
    }
  } catch (e) {
    // A leftover file is recoverable by hand; failing the trigger is not useful.
    console.warn(`purgeDeletedSong: storage cleanup failed: ${e.message}`);
  }
  return true;
}

async function onSongWritten(change) {
  if (!isDeleted(change.after)) return;
  if (change.before.exists && isDeleted(change.before) && change.after.exists) return;
  // Most songs have no Lab: nothing to wait for.
  if ((await leftovers(change.after.ref, change.after)).length === 0) return;
  await new Promise((resolve) => setTimeout(resolve, songCleanup.delayMs));
  await purgeDeletedSong(change.after.ref);
}

const options = { timeoutSeconds: 300 };
exports.onUserSongWritten = functionsV1.runWith(options).firestore
  .document("users/{uid}/songs/{songId}")
  .onWrite(onSongWritten);
exports.onBandSongWritten = functionsV1.runWith(options).firestore
  .document("bands/{bandId}/songs/{songId}")
  .onWrite(onSongWritten);

// Exported for tests.
exports.songCleanup = songCleanup;
