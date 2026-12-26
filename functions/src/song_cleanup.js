/**
 * Clears what a deleted song leaves behind: its Song Lab (entries, tasks,
 * versions) and the audio of it. Firestore never cascades a delete. It stays
 * for KEEP_DAYS, so that a song deleted by mistake can still be repaired; the
 * privacy page (site/content/privacy.md) names the same number.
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
const KEEP_DAYS = 30;
/** One mark per deleted song: { path, due }. Read and written here only. */
const WAITING = "songCleanups";

/** An object so tests can change it. */
const songCleanup = { getBucket: () => admin.storage().bucket() };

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

/** Runs once the time is over. Repeating it is harmless. */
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
  return true;
}

async function onSongWritten(change) {
  if (!isDeleted(change.after)) return;
  if (change.before.exists && isDeleted(change.before) && change.after.exists) return;
  // Most songs have no Lab: nothing to wait for.
  if ((await leftovers(change.after.ref, change.after)).length === 0) return;
  const { path } = change.after.ref;
  await db.collection(WAITING).doc(encodeURIComponent(path)).set({
    path,
    due: admin.firestore.Timestamp.fromMillis(
      Date.now() + KEEP_DAYS * 24 * 60 * 60 * 1000,
    ),
  });
}

/**
 * Clears the songs whose time is over. A song that is back only loses its mark;
 * one that fails keeps it and is tried again the next day.
 */
async function purgeDueSongs(now = new Date()) {
  const due = await db.collection(WAITING)
    .where("due", "<=", now).orderBy("due").limit(200).get();
  for (const mark of due.docs) {
    try {
      await purgeDeletedSong(db.doc(mark.data().path));
      await mark.ref.delete();
    } catch (e) {
      console.error(`purgeDueSongs: ${mark.id}: ${e.message}`);
    }
  }
}

exports.purgeDeletedSongs = functionsV1.runWith({ timeoutSeconds: 540 }).pubsub
  .schedule("every 24 hours")
  .onRun(() => purgeDueSongs());
exports.onUserSongWritten = functionsV1.firestore
  .document("users/{uid}/songs/{songId}")
  .onWrite(onSongWritten);
exports.onBandSongWritten = functionsV1.firestore
  .document("bands/{bandId}/songs/{songId}")
  .onWrite(onSongWritten);

exports.storagePath = storagePath;
// Exported for tests.
exports.songCleanup = songCleanup;
exports.purgeDueSongs = purgeDueSongs;
