import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../providers/auth/auth_provider.dart';

class LastPracticeContext {
  const LastPracticeContext({
    required this.songId,
    required this.title,
    required this.updatedAt,
    this.bandId,
    this.bpm,
  });

  final String songId;
  final String? bandId;
  final String title;
  final int? bpm;
  final DateTime updatedAt;

  Map<String, dynamic> toJson() => {
    'songId': songId,
    'bandId': bandId,
    'title': title,
    'bpm': bpm,
    'updatedAt': updatedAt.toIso8601String(),
  };
}

/// One record per device. It names the account it belongs to, so the next
/// account on the device does not see it.
class LastPracticeContextStore {
  LastPracticeContextStore({this.uid});

  static const key = 'practice.last_context';

  final String? uid;

  Future<LastPracticeContext?> load() async {
    try {
      final raw = (await SharedPreferences.getInstance()).getString(key);
      if (raw == null) return null;
      final json = jsonDecode(raw) as Map<String, dynamic>;
      if (json['uid'] != uid) return null;
      final songId = json['songId'] as String;
      final title = json['title'] as String;
      if (songId.trim().isEmpty || title.trim().isEmpty) return null;
      return LastPracticeContext(
        songId: songId,
        title: title,
        bandId: json['bandId'] as String?,
        bpm: json['bpm'] as int?,
        updatedAt: DateTime.parse(json['updatedAt'] as String),
      );
    } catch (_) {
      return null;
    }
  }

  Future<void> save(LastPracticeContext context) async {
    await (await SharedPreferences.getInstance()).setString(
      key,
      jsonEncode({...context.toJson(), 'uid': uid}),
    );
  }
}

/// The store of the signed-in account.
final lastPracticeContextStoreProvider = Provider<LastPracticeContextStore>(
  (ref) => LastPracticeContextStore(
    uid: ref.watch(currentUserProvider.select((user) => user.value?.uid)),
  ),
);

final lastPracticeContextProvider =
    FutureProvider.autoDispose<LastPracticeContext?>(
      (ref) => ref.watch(lastPracticeContextStoreProvider).load(),
    );
