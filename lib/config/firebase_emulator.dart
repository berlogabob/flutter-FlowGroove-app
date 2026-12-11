import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter/foundation.dart';

/// Local test runs against the Firebase emulators, for the seeded test
/// accounts in `scripts/seed_live_jam_roles.js`. Off unless the build passes
/// `--dart-define=USE_FIREBASE_EMULATOR=true`; an Android emulator also needs
/// `--dart-define=FIREBASE_EMULATOR_HOST=10.0.2.2`.
const useFirebaseEmulator = bool.fromEnvironment('USE_FIREBASE_EMULATOR');
const firebaseEmulatorHost = String.fromEnvironment(
  'FIREBASE_EMULATOR_HOST',
  defaultValue: '127.0.0.1',
);

/// Points Auth, Firestore, Functions and Storage at the emulators when
/// [useFirebaseEmulator] is set. Call once, after Firebase is initialized and
/// before anything reads or writes. Ports match `firebase.json`.
Future<void> connectFirebaseEmulatorsIfAsked() async {
  if (!useFirebaseEmulator) return;
  const host = firebaseEmulatorHost;
  await FirebaseAuth.instance.useAuthEmulator(host, 9099);
  FirebaseFirestore.instance.useFirestoreEmulator(host, 8080);
  FirebaseFunctions.instance.useFunctionsEmulator(host, 5001);
  await FirebaseStorage.instance.useStorageEmulator(host, 9199);
  debugPrint('Using Firebase emulators on $host');
}
