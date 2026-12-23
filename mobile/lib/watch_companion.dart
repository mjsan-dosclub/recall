import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'local_reminders.dart';
import 'recall_api.dart';

class WatchNote {
  final String id, text;
  const WatchNote(this.id, this.text);
}

/// The Watch gets display data and a random session scope, never a login token.
/// Mutations reuse the phone's durable notification intents. Dictated notes
/// remain drafts for the existing review/save flow, keyed by command UUID.
class WatchCompanion extends ChangeNotifier {
  final FlutterSecureStorage storage;
  final LocalReminders reminders;
  final MethodChannel channel;
  final String? Function() activeAccount;
  final Future<void> Function() onChanged;
  final bool enabled;
  String? _account, _epoch;
  List<RecallAction> _actions = [];
  List<WatchNote> _notes = [];
  List<WatchNote> get notes =>
      activeAccount() == _account ? List.unmodifiable(_notes) : const [];
  Future<void> _tail = Future.value();
  bool _disposed = false;
  WatchCompanion({
    required this.storage,
    required this.reminders,
    required this.activeAccount,
    required this.onChanged,
    this.channel = const MethodChannel('recall/watch'),
    bool? enabled,
  }) : enabled =
           enabled ?? (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS);

  Future<T> _serial<T>(Future<T> Function() work) {
    final result = _tail.catchError((_) {}).then((_) => work());
    _tail = result.then<void>(
      (_) {},
      onError: (Object error, StackTrace stack) {},
    );
    return result;
  }

  void start() {
    if (!enabled) return;
    channel.setMethodCallHandler((call) async {
      if (_disposed) return {'retry': true};
      if (call.method == 'processWatchCommand') {
        return _serial(
          () => _process(Map<String, dynamic>.from(call.arguments as Map)),
        );
      }
      if (call.method == 'refreshWatch') {
        unawaited(onChanged().catchError((_) {}));
      }
      return null;
    });
  }

  String _notePrefix(String account) =>
      'watch_note_${Uri.encodeComponent(account)}_';
  Future<void> synchronize(
    String account,
    List<RecallAction> actions,
  ) => _serial(() async {
    if (!enabled || _disposed || activeAccount() != account) return;
    if (_account != account) {
      final raw = await storage.read(key: 'watch_scope');
      final saved = raw == null ? <String, dynamic>{} : jsonDecode(raw) as Map;
      _epoch = saved['account'] == account ? saved['epoch'] as String? : null;
      _epoch ??= base64UrlEncode(
        List.generate(24, (_) => Random.secure().nextInt(256)),
      );
      await storage.write(
        key: 'watch_scope',
        value: jsonEncode({'account': account, 'epoch': _epoch}),
      );
      _account = account;
      final all = await storage.readAll();
      _notes = all.entries
          .where((entry) => entry.key.startsWith(_notePrefix(account)))
          .map((entry) {
            final note = jsonDecode(entry.value) as Map;
            return WatchNote('${note['id']}', '${note['text']}');
          })
          .toList();
      notifyListeners();
    }
    if (_disposed || activeAccount() != account) return;
    _actions = List.of(actions);
    await _publish();
    try {
      await channel.invokeMethod<void>('drain');
    } on MissingPluginException {
      /* Android/test hosts have no Watch channel. */
    }
  });

  Future<void> _publish() async {
    if (!enabled || _disposed) return;
    final account = _account;
    if (account != null && activeAccount() != account) return;
    final states = account == null
        ? <String, Map<String, dynamic>>{}
        : await reminders.actionStore.records(account);
    final now = DateTime.now().toUtc().add(
      const Duration(hours: 5, minutes: 30),
    );
    final today = DateTime.utc(
      now.year,
      now.month,
      now.day,
    ).subtract(const Duration(hours: 5, minutes: 30));
    int priority(RecallAction a) {
      final due = a.dueAt;
      if (due == null) return 3;
      if (!due.isBefore(today) &&
          due.isBefore(today.add(const Duration(days: 1)))) {
        return 0;
      }
      return due.isAfter(today) ? 1 : 2;
    }

    final pending =
        _actions
            .where(
              (a) => a.status == 'pending' && states[a.id]?['done'] != true,
            )
            .toList()
          ..sort((a, b) {
            final group = priority(a).compareTo(priority(b));
            return group != 0
                ? group
                : (a.dueAt ?? DateTime(9999)).compareTo(
                    b.dueAt ?? DateTime(9999),
                  );
          });
    final snapshot = {
      'version': 1,
      'revision': 0,
      'accountId': account,
      'epoch': _epoch,
      'updatedAt': DateTime.now().millisecondsSinceEpoch / 1000,
      'receipts': <Object>[],
      'actions': pending
          .take(40)
          .map(
            (a) => {
              'id': a.id,
              'title': a.title,
              'contactName': String.fromCharCodes(a.contactName.runes.take(40)),
              'dueAt': a.dueAt?.toUtc().toIso8601String(),
              'timeSpecified': a.timeSpecified,
              'alertAt':
                  states[a.id]?['snoozeAt'] ??
                  (a.timeSpecified
                      ? a.dueAt
                            ?.subtract(Duration(minutes: a.reminderMinutes))
                            .toUtc()
                            .toIso8601String()
                      : null),
            },
          )
          .toList(),
    };
    // Keep full action text, trimming the list only if it exceeds WCSession's packet budget.
    final displayed = snapshot['actions'] as List;
    while (utf8.encode(jsonEncode(snapshot)).length > 50000 &&
        displayed.isNotEmpty) {
      displayed.removeLast();
    }
    try {
      await channel.invokeMethod<void>('publish', jsonEncode(snapshot));
    } on PlatformException {
      /* Phone remains usable if Watch sync must retry. */
    } on MissingPluginException {
      /* Available after installing the new iPhone build. */
    }
  }

  Future<Map<String, dynamic>> _process(Map<String, dynamic> command) async {
    final account = _account, id = command['id'];
    if (account == null ||
        activeAccount() != account ||
        command['accountId'] != account ||
        command['epoch'] != _epoch) {
      return {
        'error': 'This change belongs to an old sign-in. Sync Recall again.',
      };
    }
    if (id is! String || !RegExp(r'^[0-9a-fA-F-]{36}$').hasMatch(id)) {
      return {'error': 'Invalid Watch change.'};
    }
    final processedKey =
        'watch_processed_${Uri.encodeComponent(account)}_$_epoch';
    final raw = await storage.read(key: processedKey);
    final processed = raw == null
        ? <String>[]
        : List<String>.from(jsonDecode(raw) as List);
    if (processed.contains(id)) return {'accepted': true};
    try {
      if (command['kind'] == 'note') {
        final text = command['text'];
        if (text is! String ||
            text.trim().runes.length < 3 ||
            text.runes.length > 1000) {
          return {'error': 'Note must contain 3–1,000 characters.'};
        }
        await storage.write(
          key: '${_notePrefix(account)}$id',
          value: jsonEncode({'id': id, 'text': text.trim()}),
        );
        if (!_notes.any((note) => note.id == id)) {
          _notes.add(WatchNote(id, text.trim()));
        }
      } else {
        final requested = command['requestedAt'];
        if (requested is! num || !requested.isFinite) {
          return {'error': 'Invalid Watch time. Sync and retry.'};
        }
        final matches = _actions.where(
          (action) => action.id == command['actionId'],
        );
        if (matches.isEmpty) {
          return {
            'error': 'This action is no longer pending. Sync your Watch.',
          };
        }
        if (matches.first.status != 'pending' &&
            command['kind'] != 'complete') {
          return {
            'error': 'This action is no longer pending. Sync your Watch.',
          };
        }
        if (!['complete', 'snooze'].contains(command['kind'])) {
          return {'error': 'Unsupported Watch change.'};
        }
        await reminders.applyWatchAction(
          account,
          matches.first,
          command['kind'] as String,
          DateTime.fromMillisecondsSinceEpoch((requested * 1000).round()),
        );
      }
      processed.add(id);
      if (activeAccount() != account) {
        return {'error': 'Sign-in changed. Sync your Watch again.'};
      }
      await storage.write(
        key: processedKey,
        value: jsonEncode(
          processed.skip(max(0, processed.length - 100)).toList(),
        ),
      );
      await _publish();
      notifyListeners();
      unawaited(onChanged().catchError((_) {}));
      return {'accepted': true};
    } on StateError catch (error) {
      return {'error': error.message};
    } catch (_) {
      return {'retry': true}; // The native queue retains this command.
    }
  }

  Future<void> removeNote(String id) => _serial(() async {
    if (_account == null) return;
    await storage.delete(key: '${_notePrefix(_account!)}$id');
    _notes.removeWhere((note) => note.id == id);
    notifyListeners();
  });
  Future<void> deleteAccountData() => _serial(() async {
    if (!enabled || _account == null) return;
    final account = _account!;
    final processedPrefix = 'watch_processed_${Uri.encodeComponent(account)}_';
    for (final key in (await storage.readAll()).keys.toList()) {
      if (key.startsWith(_notePrefix(account)) ||
          key.startsWith(processedPrefix)) {
        await storage.delete(key: key);
      }
    }
    _account = null;
    _epoch = null;
    _actions = [];
    _notes = [];
    await storage.delete(key: 'watch_scope');
    await _publish();
    notifyListeners();
  });
  Future<void> disconnect() => _serial(() async {
    if (!enabled) return;
    _account = null;
    _epoch = null;
    _actions = [];
    _notes = [];
    await storage.delete(key: 'watch_scope');
    await _publish();
    notifyListeners();
  });
  @override
  void dispose() {
    _disposed = true;
    if (enabled) channel.setMethodCallHandler(null);
    super.dispose();
  }
}
