import 'dart:async';

import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flowgroove/models/user_error.dart';
import 'package:flowgroove/utils/user_message.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const what = 'Could not save.';

  test('offline', () {
    expect(
      userMessage(
        FirebaseException(plugin: 'cloud_firestore', code: 'unavailable'),
        what: what,
      ),
      '$what Check your internet connection and try again.',
    );
  });

  test('timeout', () {
    expect(
      userMessage(TimeoutException('x'), what: what),
      '$what It took too long. Please try again.',
    );
  });

  test('permission', () {
    expect(
      userMessage(
        FirebaseException(plugin: 'cloud_firestore', code: 'permission-denied'),
        what: what,
      ),
      '$what You do not have permission to do this.',
    );
  });

  test('not found', () {
    expect(
      userMessage(
        FirebaseException(plugin: 'cloud_firestore', code: 'not-found'),
        what: what,
      ),
      '$what It could not be found. It may have been deleted.',
    );
  });

  test('signed out', () {
    expect(
      userMessage(
        FirebaseException(plugin: 'cloud_firestore', code: 'unauthenticated'),
        what: what,
      ),
      '$what Please sign in again.',
    );
  });

  test('a text written for people is kept', () {
    expect(
      userMessage(const UserException('The file is too large.')),
      'The file is too large.',
    );
    expect(
      userMessage(
        FirebaseFunctionsException(
          code: 'failed-precondition',
          message: 'This band is full.',
        ),
        what: what,
      ),
      '$what This band is full.',
    );
  });

  test('an unknown error shows none of the exception text', () {
    expect(
      userMessage(StateError('secret internals'), what: what),
      '$what Please try again.',
    );
    expect(
      userMessage(Exception('secret internals')),
      'Something went wrong. Please try again.',
    );
  });
}
