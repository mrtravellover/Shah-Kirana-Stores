import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/firebase/app_action.dart';
import '../../core/session/session.dart';
import '../../core/widgets/common.dart';
import 'bill_model.dart';
import 'bill_repository.dart';
import 'entry_draft.dart';

/// Drafts live only on this device (shared_preferences), one per business and entry mode,
/// so typing survives the app being closed.
class DraftStore {
  DraftStore(this._prefs);
  final SharedPreferences _prefs;

  String _key(String b, EntryMode m) => 'draft.$b.${m.name}';
  String _outboxKey(String b) => 'outbox.$b';

  EntryDraft load(String b, EntryMode mode) {
    final raw = _prefs.getString(_key(b, mode));
    if (raw != null) {
      try {
        return EntryDraft.fromJson(Map<String, dynamic>.from(jsonDecode(raw) as Map));
      } catch (_) {
        // A damaged draft is replaced by a fresh one rather than blocking entry.
      }
    }
    return EntryDraft(mode: mode, entryDate: todayInIndia());
  }

  Future<void> save(String b, EntryDraft d) => _prefs.setString(_key(b, d.mode), jsonEncode(d.toJson()));
  Future<void> clear(String b, EntryMode mode) => _prefs.remove(_key(b, mode));

  List<EntryDraft> outbox(String b) {
    final raw = _prefs.getStringList(_outboxKey(b)) ?? const [];
    return [
      for (final s in raw)
        try_(() => EntryDraft.fromJson(Map<String, dynamic>.from(jsonDecode(s) as Map))),
    ].whereType<EntryDraft>().toList();
  }

  Future<void> setOutbox(String b, List<EntryDraft> list) =>
      _prefs.setStringList(_outboxKey(b), [for (final d in list) jsonEncode(d.toJson())]);

  static T? try_<T>(T Function() f) {
    try {
      return f();
    } catch (_) {
      return null;
    }
  }
}

final draftStoreProvider = Provider<DraftStore>((ref) => DraftStore(ref.watch(sharedPrefsProvider)));

/// Saves that could not reach the server yet ("Waiting to sync"). They are sent again
/// automatically when the device is back online. Bill ids are fixed, so a resend never
/// creates a bill twice.
class OutboxState {
  const OutboxState({this.waiting = const [], this.sending = false, this.lastError});
  final List<EntryDraft> waiting;
  final bool sending;
  final String? lastError;

  int get billCount => waiting.fold(0, (s, d) => s + d.totals.$1);
}

class Outbox extends Notifier<OutboxState> {
  @override
  OutboxState build() {
    final b = ref.watch(sessionProvider.select((s) => s.membership?.businessId));
    if (b == null) return const OutboxState();
    ref.listen(onlineProvider, (_, next) {
      if (next.value == true) unawaited(flush());
    });
    final waiting = ref.read(draftStoreProvider).outbox(b);
    if (waiting.isNotEmpty) Future.microtask(flush);
    return OutboxState(waiting: waiting);
  }

  String? get _b => ref.read(sessionProvider).membership?.businessId;

  Future<void> add(EntryDraft d) async {
    final b = _b;
    if (b == null) return;
    d.sending = true; // whatever happened, check the server before sending again
    final list = [...state.waiting.where((x) => x.draftId != d.draftId), d];
    await ref.read(draftStoreProvider).setOutbox(b, list);
    state = OutboxState(waiting: list, sending: state.sending);
  }

  /// Send everything waiting. Returns true if the outbox is empty afterwards.
  Future<bool> flush() async {
    final b = _b;
    if (b == null || state.sending || state.waiting.isEmpty) return state.waiting.isEmpty;
    state = OutboxState(waiting: state.waiting, sending: true);
    final left = <EntryDraft>[];
    String? error;
    for (final d in state.waiting) {
      try {
        await ref.read(billRepositoryProvider).saveDraft(b, d);
      } on AppActionError catch (e) {
        left.add(d);
        error = e.message;
      } catch (_) {
        left.add(d);
        error = 'Could not send. Will try again.';
      }
    }
    await ref.read(draftStoreProvider).setOutbox(b, left);
    state = OutboxState(waiting: left, lastError: error);
    return left.isEmpty;
  }
}

final outboxProvider = NotifierProvider<Outbox, OutboxState>(Outbox.new);
