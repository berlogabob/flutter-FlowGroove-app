import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/tuner_preset.dart';

class TunerPresetRepository {
  TunerPresetRepository({FirebaseFirestore? firestore, FirebaseAuth? auth})
    : _firestoreOverride = firestore,
      _authOverride = auth;
  static const _localPresetsKey = 'tuner.custom_presets';
  final FirebaseFirestore? _firestoreOverride;
  final FirebaseAuth? _authOverride;

  FirebaseFirestore get _firestore =>
      _firestoreOverride ?? FirebaseFirestore.instance;
  FirebaseAuth get _auth => _authOverride ?? FirebaseAuth.instance;
  bool get _hasFirebase =>
      _firestoreOverride != null ||
      _authOverride != null ||
      Firebase.apps.isNotEmpty;

  Future<List<TunerPreset>> loadLocal() async {
    final preferences = await SharedPreferences.getInstance();
    final encoded = preferences.getStringList(_localPresetsKey) ?? const [];
    return [for (final value in encoded) ?_decodeLocal(value)];
  }

  TunerPreset? _decodeLocal(String value) {
    try {
      return _decode(Map<String, dynamic>.from(jsonDecode(value) as Map));
    } catch (error) {
      debugPrint('Skipping a damaged tuner preset: $error');
      return null;
    }
  }

  TunerPreset? _decode(Map<String, dynamic> data) {
    try {
      return TunerPreset.fromJson(data);
    } catch (error) {
      debugPrint('Skipping a damaged tuner preset: $error');
      return null;
    }
  }

  /// Puts [preset] in the place of [id], or takes [id] out. Entries that do not
  /// decode are written back as they are.
  Future<void> _writeLocal(String id, TunerPreset? preset) async {
    final preferences = await SharedPreferences.getInstance();
    final stored = preferences.getStringList(_localPresetsKey) ?? const [];
    var added = preset == null;
    final result = <String>[];
    for (final value in stored) {
      if (_decodeLocal(value)?.id != id) {
        result.add(value);
      } else if (!added) {
        result.add(jsonEncode(preset!.toJson()));
        added = true;
      }
    }
    if (!added) result.add(jsonEncode(preset!.toJson()));
    await preferences.setStringList(_localPresetsKey, result);
  }

  Future<void> save(TunerPreset preset) async {
    _validate(preset);
    if (preset.scope == TunerPresetScope.local) {
      await _writeLocal(preset.id, preset);
      return;
    }

    if (!_hasFirebase) {
      throw StateError('Firebase must be initialized before syncing presets');
    }
    final uid = _auth.currentUser?.uid;
    if (uid == null) throw StateError('Sign in before syncing a tuner preset');
    final synced = preset.copyWith(ownerId: preset.ownerId ?? uid);
    await _firestore
        .collection('tunerPresets')
        .doc(synced.id)
        .set(synced.toJson(), SetOptions(merge: true));
  }

  Future<void> delete(TunerPreset preset) async {
    if (preset.scope == TunerPresetScope.local) {
      await _writeLocal(preset.id, null);
      return;
    }
    if (!_hasFirebase) {
      throw StateError('Firebase must be initialized before syncing presets');
    }
    await _firestore.collection('tunerPresets').doc(preset.id).delete();
  }

  Future<List<TunerPreset>> loadSynced({
    String? bandId,
    String? songId,
    void Function(TunerPresetScope scope)? onFailed,
  }) async {
    if (!_hasFirebase) return const [];
    final uid = _auth.currentUser?.uid;
    if (uid == null) return const [];
    // Each question names what the rules check, and fails on its own.
    Future<List<TunerPreset>> query(
      TunerPresetScope scope,
      Map<String, String> filters,
    ) async {
      try {
        Query<Map<String, dynamic>> query = _firestore
            .collection('tunerPresets')
            .where('scope', isEqualTo: scope.name);
        for (final MapEntry(:key, :value) in filters.entries) {
          query = query.where(key, isEqualTo: value);
        }
        final snapshot = await query.get();
        return [
          for (final document in snapshot.docs) ?_decode(document.data()),
        ];
      } catch (error) {
        debugPrint('Unable to load ${scope.name} tuner presets: $error');
        onFailed?.call(scope);
        return const [];
      }
    }

    final answers = await Future.wait([
      query(TunerPresetScope.account, {'ownerId': uid}),
      if (bandId != null) query(TunerPresetScope.band, {'bandId': bandId}),
      if (songId != null)
        query(TunerPresetScope.song, {'songId': songId, 'ownerId': uid}),
      if (songId != null && bandId != null)
        query(TunerPresetScope.song, {'songId': songId, 'bandId': bandId}),
    ]);
    return {
      for (final answer in answers)
        for (final preset in answer) preset.id: preset,
    }.values.toList();
  }

  void _validate(TunerPreset preset) {
    if (preset.name.trim().isEmpty) {
      throw ArgumentError.value(preset.name, 'name', 'Must not be empty');
    }
    if (preset.referenceHz < 415 || preset.referenceHz > 466) {
      throw ArgumentError.value(
        preset.referenceHz,
        'referenceHz',
        'Must be between 415 and 466 Hz',
      );
    }
    if (preset.centsTolerance < 1 || preset.centsTolerance > 20) {
      throw ArgumentError.value(
        preset.centsTolerance,
        'centsTolerance',
        'Must be between 1 and 20 cents',
      );
    }
    if (preset.scope == TunerPresetScope.band && preset.bandId == null) {
      throw ArgumentError('Band presets require bandId');
    }
    if (preset.scope == TunerPresetScope.song && preset.songId == null) {
      throw ArgumentError('Song presets require songId');
    }
  }
}
