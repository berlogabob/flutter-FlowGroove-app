// Seed the three live jam test roles into the LOCAL Firebase emulators.
// See docs/testing/live-jam-test-roles.md for who they are and what to test.
//
//   firebase emulators:start --only auth,firestore      (in one terminal)
//   FIRESTORE_EMULATOR_HOST=127.0.0.1:8080 \
//   FIREBASE_AUTH_EMULATOR_HOST=127.0.0.1:9099 \
//     node scripts/seed_live_jam_roles.js
//
// Creates the organizer and the drummer (both already use the app and share a
// band with a song and a gig), plus the "outsider" variant (uses the app, not
// in the band). The newcomer is deliberately NOT created: signing up is part of
// their path. Re-running resets these accounts and documents.
//
// Refuses to run without both emulator variables, so it can never write to a
// real project.
const path = require("node:path");

if (!process.env.FIRESTORE_EMULATOR_HOST || !process.env.FIREBASE_AUTH_EMULATOR_HOST) {
  console.error("Set FIRESTORE_EMULATOR_HOST and FIREBASE_AUTH_EMULATOR_HOST: emulators only.");
  process.exit(1);
}

const admin = require(path.resolve(__dirname, "../functions/node_modules/firebase-admin"));

const projectId = process.env.GCLOUD_PROJECT || "repsync-app-8685c";
admin.initializeApp({ projectId });
const auth = admin.auth();
const db = admin.firestore();

// Test-only credentials for the local emulator; they exist nowhere else.
const PASSWORD = "jam-test-1234";
const NOW = new Date().toISOString();
const BAND = "live-jam-band";
const SONG = "live-jam-song";
const GIG = "live-jam-gig";
const INVITE = "JAM123";

const roles = [
  { uid: "live-jam-organizer", email: "organizer@jam.test", displayName: "Organizer (keys)",
    musicRoles: ["keyboardist"], bandRole: "admin" },
  { uid: "live-jam-drummer", email: "drummer@jam.test", displayName: "Drummer",
    musicRoles: ["drummer"], bandRole: "member" },
  { uid: "live-jam-outsider", email: "outsider@jam.test", displayName: "Outsider (guitar)",
    musicRoles: ["guitarist"], bandRole: null },
];
const inBand = roles.filter((r) => r.bandRole);

const sections = [
  { id: "intro", name: "Intro", notes: "", duration: 4, chordChart: "[C] [G] [Am] [F]" },
  { id: "verse", name: "Verse", notes: "", duration: 8, chordChart: "[C]Play it [G]slow, [Am]let it [F]grow" },
  { id: "chorus", name: "Chorus", notes: "", duration: 8, chordChart: "[F]All to[G]gether [C]now" },
  { id: "outro", name: "Outro", notes: "", duration: 4, chordChart: "[F] [G] [C]" },
];

async function resetUser(role) {
  await auth.deleteUser(role.uid).catch(() => {});
  await auth.createUser({
    uid: role.uid, email: role.email, password: PASSWORD,
    displayName: role.displayName, emailVerified: true,
  });
  await db.doc(`users/${role.uid}`).set({
    uid: role.uid, email: role.email, displayName: role.displayName,
    photoURL: null, musicRoles: role.musicRoles,
    bandIds: role.bandRole ? [BAND] : [], systemTags: ["test", "live_jam_role"],
    accessRole: "member", createdAt: NOW,
  });
}

async function main() {
  for (const role of roles) await resetUser(role);

  await db.recursiveDelete(db.doc(`bands/${BAND}`));
  await db.doc(`bands/${BAND}`).set({
    id: BAND, name: "Live Jam Test Band", description: "Seeded for live jam role tests",
    tags: ["test"], inviteCode: INVITE, photoURL: null,
    createdAt: NOW, createdBy: roles[0].uid,
    memberUids: inBand.map((r) => r.uid),
    adminUids: inBand.filter((r) => r.bandRole === "admin").map((r) => r.uid),
    editorUids: [],
    members: inBand.map((r) => ({
      uid: r.uid, role: r.bandRole, displayName: r.displayName,
      email: r.email, musicRoles: r.musicRoles,
    })),
  });
  await db.doc(`bands/${BAND}/songs/${SONG}`).set({
    id: SONG, bandId: BAND, title: "Jam In C", artist: "Test Band", tags: ["test"],
    originalBPM: 100, ourBPM: 100, originalKey: "C", ourKey: "C",
    accentBeats: 4, regularBeats: 1, beatModes: {},
    album: null, notes: null, links: [], sections,
    spotifyId: null, spotifyUrl: null, isFromMusicBrainz: false,
    isCopy: false, contributedBy: roles[0].displayName, contributedAt: NOW,
    originalOwnerId: null, originalSongId: null, createdAt: NOW, updatedAt: NOW,
  });
  const when = new Date(Date.now() + 2 * 60 * 60 * 1000).toISOString();
  await db.doc(`bands/${BAND}/setlists/${GIG}`).set({
    id: GIG, bandId: BAND, name: "Jam night", description: "Live jam role test",
    eventLocation: "Rehearsal room", eventDateTime: when,
    songIds: [SONG], items: [{ id: `${GIG}-item-1`, songId: SONG }],
    assignments: {}, totalDuration: null, createdAt: NOW, updatedAt: NOW,
  });

  console.log("Seeded live jam roles (password for all: %s)", PASSWORD);
  for (const r of roles) console.log("  %s  %s", r.email.padEnd(20), r.displayName);
  console.log("  newcomer: not created, signs up in the app during the test");
  console.log("Band invite code: %s", INVITE);
}

main().then(() => process.exit(0), (error) => {
  console.error(error);
  process.exit(1);
});
