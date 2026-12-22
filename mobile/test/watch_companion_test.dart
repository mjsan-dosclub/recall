import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:recall_mobile/local_reminders.dart';
import 'package:recall_mobile/recall_api.dart';
import 'package:recall_mobile/watch_companion.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const watchChannel = MethodChannel('recall/watch');
  const alerts = MethodChannel('dexterous.com/flutter/local_notifications');
  const storage = FlutterSecureStorage();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late LocalReminders reminders;
  late WatchCompanion watch;
  late String? account;
  late List<Map<String, dynamic>> snapshots;
  late Map<int, Map<String, dynamic>> pending;
  late bool permission;
  var serial = 0;
  RecallAction task({
    String id = 'task',
    bool timed = true,
    String? title,
    DateTime? due,
  }) => RecallAction({
    'id': id,
    'title': title ?? 'Prepare presentation with Arumugam',
    'contactName': 'Arumugam',
    'kind': 'meeting',
    'dueAt': (due ?? DateTime.now().add(const Duration(hours: 1)))
        .toUtc()
        .toIso8601String(),
    'timeSpecified': timed,
    'reminderMinutes': 15,
  });
  Future<Map> command(
    String kind, {
    String? id,
    String? epoch,
    String? owner,
    String? text,
    DateTime? at,
    String actionId = 'task',
  }) async {
    final result = Completer<Map>();
    final data = {
      'id':
          id ??
          '00000000-0000-4000-8000-${(++serial).toString().padLeft(12, '0')}',
      'accountId': owner ?? account,
      'epoch': epoch ?? snapshots.last['epoch'],
      'kind': kind,
      'actionId': actionId,
      'text': text,
      'requestedAt': (at ?? DateTime.now()).millisecondsSinceEpoch / 1000,
    };
    // Exercise the real Dart handler as an incoming native command.
    // ignore: deprecated_member_use
    await messenger.handlePlatformMessage(
      watchChannel.name,
      watchChannel.codec.encodeMethodCall(
        MethodCall('processWatchCommand', data),
      ),
      (reply) =>
          result.complete(watchChannel.codec.decodeEnvelope(reply!) as Map),
    );
    return result.future;
  }

  setUp(() async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    IOSFlutterLocalNotificationsPlugin.registerWith();
    FlutterSecureStorage.setMockInitialValues({});
    account = 'account-a';
    snapshots = [];
    pending = {};
    permission = true;
    messenger.setMockMethodCallHandler(alerts, (call) async {
      switch (call.method) {
        case 'initialize':
          return true;
        case 'checkPermissions':
          return {'isEnabled': permission, 'isAlertEnabled': permission};
        case 'pendingNotificationRequests':
          return pending.values.toList();
        case 'zonedSchedule':
          final args = Map<String, dynamic>.from(call.arguments as Map);
          pending[args['id'] as int] = args;
          return null;
        case 'cancel':
          pending.remove(call.arguments as int);
          return null;
        case 'cancelAll':
          pending.clear();
          return null;
      }
      return null;
    });
    messenger.setMockMethodCallHandler(watchChannel, (call) async {
      if (call.method == 'publish') {
        snapshots.add(
          Map<String, dynamic>.from(
            jsonDecode(call.arguments as String) as Map,
          ),
        );
      }
      return null;
    });
    reminders = LocalReminders();
    await reminders.initialize();
    watch = WatchCompanion(
      storage: storage,
      reminders: reminders,
      activeAccount: () => account,
      onChanged: () async {},
      enabled: true,
    );
    watch.start();
  });
  tearDown(() {
    watch.dispose();
    reminders.dispose();
    messenger.setMockMethodCallHandler(watchChannel, null);
    messenger.setMockMethodCallHandler(alerts, null);
    debugDefaultTargetPlatformOverride = null;
  });
  Future<void> sync(List<RecallAction> tasks) async {
    await reminders.sync(account!, tasks);
    await watch.synchronize(account!, tasks);
  }

  test(
    'preserves full titles, names, dates and separate alert time without credentials',
    () async {
      await storage.write(key: 'token', value: 'never-send-this-session');
      final title = List.filled(
        20,
        'Discuss the proposal with Arumugam.',
      ).join(' ');
      final a = task(title: title);
      await sync([a, task(id: 'date-only', timed: false)]);
      final payload = snapshots.last;
      final items = payload['actions'] as List;
      expect(payload['accountId'], account);
      expect(payload['epoch'], isNotEmpty);
      expect(items.first['title'], title);
      expect(items.first['contactName'], 'Arumugam');
      expect(
        DateTime.parse(items.first['alertAt']).difference(a.dueAt!).inMinutes,
        -15,
      );
      expect(items.last['alertAt'], isNull);
      expect(jsonEncode(payload), isNot(contains('never-send-this-session')));
    },
  );
  test(
    'today and upcoming are not starved by overdue tasks; packet is bounded',
    () async {
      await sync([
        for (var i = 0; i < 60; i++)
          task(
            id: 'old-$i',
            due: DateTime.now().subtract(Duration(days: i + 3)),
          ),
        task(id: 'today'),
      ]);
      expect((snapshots.last['actions'] as List).first['id'], 'today');
      expect((snapshots.last['actions'] as List).length, 40);
      expect(utf8.encode(jsonEncode(snapshots.last)).length, lessThan(60000));
    },
  );
  test(
    'dictated notes survive reload and duplicate delivery creates one draft',
    () async {
      await sync([]);
      const id = '00000000-0000-4000-8000-000000000099';
      expect(await command('note', id: id, text: 'Call Arumugam tomorrow'), {
        'accepted': true,
      });
      expect(await command('note', id: id, text: 'Call Arumugam tomorrow'), {
        'accepted': true,
      });
      expect(watch.notes.single.text, 'Call Arumugam tomorrow');
      await watch.disconnect();
      await watch.synchronize(account!, []);
      expect(watch.notes.single.id, id);
      await watch.removeNote(id);
      expect(watch.notes, isEmpty);
    },
  );
  test(
    'logout and account switching reject queued commands and isolate notes',
    () async {
      await sync([task()]);
      final epoch = snapshots.last['epoch'] as String;
      await command('note', text: 'Private account A note');
      await watch.disconnect();
      expect(snapshots.last['accountId'], isNull);
      expect(snapshots.last['actions'], isEmpty);
      expect(watch.notes, isEmpty);
      account = 'account-b';
      expect(watch.notes, isEmpty);
      await sync([task()]);
      expect(watch.notes, isEmpty);
      expect(
        (await command('complete', owner: 'account-a', epoch: epoch))['error'],
        isNotNull,
      );
      expect(await reminders.actionStore.read('account-b', 'task'), isEmpty);
      await watch.disconnect();
      account = 'account-a';
      await sync([task()]);
      expect(watch.notes.single.text, 'Private account A note');
      expect((await command('complete', epoch: epoch))['error'], isNotNull);
    },
  );
  test(
    'account deletion purges phone Watch drafts and command history',
    () async {
      await sync([]);
      await command('note', text: 'A disposable Watch draft');
      expect(watch.notes, hasLength(1));
      await watch.deleteAccountData();
      expect(watch.notes, isEmpty);
      expect(snapshots.last['accountId'], isNull);
      expect(
        (await storage.readAll()).keys.where(
          (key) =>
              key.startsWith('watch_note_') ||
              key.startsWith('watch_processed_'),
        ),
        isEmpty,
      );
      await watch.synchronize(account!, []);
      expect(watch.notes, isEmpty);
    },
  );
  test(
    'completion persists offline, cancels alarm and duplicate is harmless',
    () async {
      final a = task();
      await sync([a]);
      expect(pending, hasLength(1));
      const id = '00000000-0000-4000-8000-000000000098';
      expect(await command('complete', id: id), {'accepted': true});
      expect(a.status, 'done');
      expect(pending, isEmpty);
      expect((await reminders.actionStore.read(account!, a.id))['done'], true);
      expect(snapshots.last['actions'], isEmpty);
      expect(await command('complete', id: id), {'accepted': true});
      expect((await command('snooze'))['error'], isNotNull);
    },
  );
  test(
    'old replay cannot complete a reopened action; a new Watch tap can',
    () async {
      final a = task();
      await sync([a]);
      const id = '00000000-0000-4000-8000-000000000097';
      expect(await command('complete', id: id), {'accepted': true});
      // Model an intentional reopening confirmed by the phone/backend.
      await reminders.actionStore.remove(account!, a.id);
      a.status = 'pending';
      await sync([a]);
      expect(await command('complete', id: id), {'accepted': true});
      expect(a.status, 'pending');
      expect(await command('complete'), {'accepted': true});
      expect(a.status, 'done');
    },
  );
  test(
    'snooze preserves due time and survives reminder reconciliation',
    () async {
      final a = task();
      await sync([a]);
      final original = a.dueAt;
      final tapped = DateTime.now();
      expect(await command('snooze', at: tapped), {'accepted': true});
      final saved = await reminders.actionStore.read(account!, a.id);
      expect(
        DateTime.parse(saved['snoozeAt']).difference(tapped).inMilliseconds,
        inInclusiveRange(299999, 300001),
      );
      expect(a.dueAt, original);
      await reminders.sync(account!, [a]);
      expect(pending, hasLength(1));
      expect(
        (await reminders.actionStore.read(account!, a.id))['snoozeAt'],
        saved['snoozeAt'],
      );
    },
  );
  test(
    'date-only follow-up can snooze without requiring an action time',
    () async {
      final a = task(timed: false);
      await sync([a]);
      expect(pending, isEmpty);
      expect(await command('snooze'), {'accepted': true});
      expect(pending, hasLength(1));
      expect(a.timeSpecified, false);
    },
  );
  test(
    'expired snooze, wrong clock and denied permission do not schedule',
    () async {
      await sync([task()]);
      expect(
        (await command(
          'snooze',
          at: DateTime.now().subtract(const Duration(minutes: 6)),
        ))['error'],
        contains('expired'),
      );
      expect(
        (await command(
          'snooze',
          at: DateTime.now().add(const Duration(minutes: 5)),
        ))['error'],
        contains('clocks'),
      );
      permission = false;
      expect((await command('snooze'))['error'], contains('notifications'));
      expect(await reminders.actionStore.read(account!, 'task'), isEmpty);
    },
  );
  test(
    'malformed commands and signed-out requests do not mutate actions',
    () async {
      await sync([task()]);
      expect((await command('complete', id: 'bad-id'))['error'], isNotNull);
      expect((await command('delete'))['error'], isNotNull);
      expect((await command('note', text: '  '))['error'], isNotNull);
      expect(
        (await command('note', text: List.filled(1001, 'a').join()))['error'],
        isNotNull,
      );
      account = null;
      expect(
        (await command('complete', owner: 'account-a'))['error'],
        isNotNull,
      );
      expect(await reminders.actionStore.read('account-a', 'task'), isEmpty);
    },
  );
}
