import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../providers/auth/auth_provider.dart';
import '../repositories/waiting_edits.dart';
import '../utils/confirmed_write.dart';
import '../utils/snackbar.dart';
import '../utils/user_message.dart';

export '../utils/confirmed_write.dart' show allWrites;

/// Where the user's change is now.
enum SaveState {
  /// In Firestore's queue; it goes out by itself when there is a connection.
  onThisPhone,

  /// The server has it.
  synced,

  /// The server refused it. The text is kept, see [Saves].
  notSaved,
}

/// What became of one [Saves.save].
class SaveResult {
  const SaveResult(this.state, this.what, [this.error, this.stackTrace]);

  final SaveState state;
  final String what;

  /// Why it was refused; null unless [state] is [SaveState.notSaved].
  final Object? error;
  final StackTrace? stackTrace;

  /// The sentence to show to the user.
  String get message => switch (state) {
    SaveState.onThisPhone =>
      '$what is saved on this phone. It will sync when you are online.',
    SaveState.synced => '$what is synced',
    SaveState.notSaved => userMessage(
      error!,
      what: '$what is not saved.',
      stackTrace: stackTrace,
    ),
  };
}

/// A text the server refused, kept on this phone for its author.
class UnsavedText {
  const UnsavedText({required this.id, required this.what, required this.text});

  factory UnsavedText.fromJson(Map<String, dynamic> json) => UnsavedText(
    id: json['id'] as String,
    what: json['what'] as String,
    text: json['text'] as String,
  );

  final String id;

  /// What it belongs to, as the user knows it: `Setlist "Friday"`.
  final String what;
  final String text;

  Map<String, dynamic> toJson() => {'id': id, 'what': what, 'text': text};
}

/// The signed-in account's saves that are not synced.
class SavesState {
  const SavesState({this.waiting = const {}, this.refused = const []});

  /// Ids of the saves that are on this phone only.
  final Set<String> waiting;
  final List<UnsavedText> refused;

  /// Refused texts to show: one that is being tried again is only waiting.
  List<UnsavedText> get unsaved => [
    for (final item in refused)
      if (!waiting.contains(item.id)) item,
  ];
}

/// The one way to save something the user typed. It says where the change is
/// ([SaveState]), keeps watching after the form is gone, and keeps the text
/// when the server refuses it, also over a restart. `OfflineIndicator.banner`
/// shows both on every page.
///
/// ```dart
/// final result = await ref.read(savesProvider.notifier).save(
///   account: uid,
///   id: _saveId, // one per opened form: `final _saveId = Uuid().v4();`
///   what: 'Setlist "$name"',
///   text: '$name\n$notes', // everything typed, as the user would copy it
///   write: () => repository.saveSetlist(setlist, uid: uid),
/// );
/// if (!mounted) return;
/// showAppSnackBar(context, result.message);
/// if (result.state != SaveState.notSaved) Navigator.pop(context);
/// ```
///
/// [save] never throws. `write` may run again after the form is closed (Try
/// again), so it must not use the form's `ref` or controllers: read them
/// before. Several writes for one save go through [allWrites]. A repository
/// with its own deadline must use `withFirestoreTimeout`, or a late answer
/// cannot be seen.
///
/// Not a sync engine: Firestore queues the writes. After a restart it still
/// sends them, but no longer tells us the answer. For edits made with
/// `savePatch` [resendWaitingEdits] then looks what became of them; a refused
/// write of another kind is not noticed here.
class Saves extends Notifier<SavesState> {
  static String _key(String account) => 'unsaved_texts.$account';

  String? _account;
  final _writes = <String, Future<void> Function()>{};
  final _attempts = <String, int>{};

  /// Per account, once read. The only copy where the phone cannot store it.
  final _refused = <String, List<UnsavedText>>{};

  @override
  SavesState build() {
    final account = _account = ref.watch(
      currentUserProvider.select((user) => user.value?.uid),
    );
    if (account != null) {
      unawaited(_load(account));
      unawaited(_resend(account));
    }
    return const SavesState();
  }

  final _resending = <String>{};

  /// Edits from before the app was closed. Tried until there is a connection.
  Future<void> _resend(String account) async {
    bool signedIn() => ref.mounted && account == _account;
    if (!_resending.add(account)) return;
    try {
      while (signedIn()) {
        try {
          return await resendWaitingEdits(
            account: account,
            firestore: () => ref.read(firebaseFirestoreProvider),
            signedIn: signedIn,
            handOver: ({required id, required what, required text}) => _edit(
              account,
              (items) => [
                for (final item in items)
                  if (item.id != id) item,
                UnsavedText(id: id, what: what, text: text),
              ],
            ),
          );
        } catch (e) {
          debugPrint('[Saves] waiting edits are tried again: $e');
        }
        await Future<void>.delayed(const Duration(minutes: 1));
      }
    } finally {
      _resending.remove(account);
    }
  }

  /// Runs [write] and reports where the change is after at most 10 seconds.
  /// A second save with the same [id] replaces the first one's kept text.
  Future<SaveResult> save({
    required String account,
    required String id,
    required String what,
    required String text,
    required Future<void> Function() write,
  }) async {
    final attempt = _attempts[id] = (_attempts[id] ?? 0) + 1;

    SaveResult settle(Object? error, StackTrace? stack) {
      // A newer save of the same form decides what is shown and kept.
      if (_attempts[id] == attempt) {
        _setWaiting(account, id, waiting: false);
        if (error == null) {
          _writes.remove(id);
        } else {
          _writes[id] = write;
        }
        // Not awaited: slow storage must not hold up the answer.
        unawaited(
          _edit(
            account,
            (items) => [
              for (final item in items)
                if (item.id != id) item,
              if (error != null) UnsavedText(id: id, what: what, text: text),
            ],
          ),
        );
      }
      return error == null
          ? SaveResult(SaveState.synced, what)
          : SaveResult(SaveState.notSaved, what, error, stack);
    }

    try {
      final ack = await awaitServerAck(
        Future.sync(write),
        onLate: (error, stack) {
          final result = settle(error, stack);
          if (ref.mounted && account == _account) _say(result);
        },
      );
      if (ack == WriteAck.confirmed) return settle(null, null);
      if (_attempts[id] == attempt) _setWaiting(account, id, waiting: true);
      return SaveResult(SaveState.onThisPhone, what);
    } catch (error, stack) {
      return settle(error, stack);
    }
  }

  /// False after a restart: only the text is kept, not how to save it.
  bool canRetry(UnsavedText item) => _writes.containsKey(item.id);

  Future<void> retry(UnsavedText item) async {
    final account = _account;
    final write = _writes[item.id];
    if (account == null || write == null) return;
    final result = await save(
      account: account,
      id: item.id,
      what: item.what,
      text: item.text,
      write: write,
    );
    if (ref.mounted && account == _account) _say(result);
  }

  Future<void> remove(UnsavedText item) async {
    final account = _account;
    if (account == null) return;
    await _edit(
      account,
      (items) => [
        for (final other in items)
          if (other.id != item.id) other,
      ],
    );
  }

  /// Puts a removed text back.
  Future<void> restore(UnsavedText item) async {
    final account = _account;
    if (account == null) return;
    await _edit(account, (items) => [...items, item]);
  }

  void _say(SaveResult result) => showGlobalSnackBar(
    result.message,
    error: result.state == SaveState.notSaved,
  );

  void _setWaiting(String account, String id, {required bool waiting}) {
    if (!ref.mounted || account != _account) return;
    state = SavesState(
      waiting: {
        for (final other in state.waiting)
          if (other != id) other,
        if (waiting) id,
      },
      refused: state.refused,
    );
  }

  Future<void> _load(String account) async {
    if (_refused[account] == null) {
      var items = const <UnsavedText>[];
      try {
        final prefs = await SharedPreferences.getInstance();
        final stored = prefs.getString(_key(account));
        if (stored != null) {
          items = [
            for (final item in jsonDecode(stored) as List)
              UnsavedText.fromJson(item as Map<String, dynamic>),
          ];
        }
      } catch (e) {
        debugPrint('[Saves] kept texts cannot be read: $e');
      }
      _refused[account] ??= items;
    }
    _show(account);
  }

  /// Shown at once; the returned future ends when it is stored.
  Future<void> _edit(
    String account,
    List<UnsavedText> Function(List<UnsavedText> items) change,
  ) async {
    await _load(account);
    // Read after the wait: another change may have come first.
    final before = _refused[account]!;
    final items = change(before);
    if (items.isEmpty && before.isEmpty) return;
    _refused[account] = items;
    _show(account);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _key(account),
        jsonEncode([for (final item in items) item.toJson()]),
      );
    } catch (e) {
      debugPrint('[Saves] text held in memory only: $e');
    }
  }

  void _show(String account) {
    if (!ref.mounted || account != _account) return;
    state = SavesState(waiting: state.waiting, refused: _refused[account]!);
  }
}

final savesProvider = NotifierProvider<Saves, SavesState>(Saves.new);
