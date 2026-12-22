import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:timezone/data/latest.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;
import 'package:recall_mobile/action_view.dart';
import 'package:recall_mobile/local_reminders.dart';
import 'package:recall_mobile/main.dart';
import 'package:recall_mobile/recall_api.dart';

class ManualApi extends RecallApi {
  final List<(String, Map<String, dynamic>)> requests = [];
  ManualApi() : super(null);
  @override
  Future<Map<String, dynamic>> post(
    String route,
    Map<String, dynamic> body,
  ) async {
    requests.add((route, body));
    return {'ok': true};
  }
}

void main() {
  setUpAll(tz_data.initializeTimeZones);
  for (final dateOnly in [false, true]) {
    testWidgets(
      dateOnly
          ? 'Review preserves a date-only follow-up'
          : 'Watch-style review saves an undated follow-up for Today without an alert',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(430, 1250));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final api = ManualApi();
        final now = DateTime.now();
        final ist = tz.getLocation('Asia/Kolkata');
        final today = tz.TZDateTime.from(now, ist);
        final expectedDate = tz.TZDateTime(
          ist,
          today.year,
          today.month,
          today.day + (dateOnly ? 1 : 0),
        ).toUtc();
        await tester.pumpWidget(
          MaterialApp(
            home: ReviewPage(
              api: api,
              transcript: 'Follow up with Richard',
              extracted: {
                'summary': 'Follow up with Richard',
                'actions': [
                  {
                    'kind': 'follow_up',
                    'title': 'Follow up with Richard',
                    'dueAt': dateOnly ? expectedDate.toIso8601String() : null,
                    'timeSpecified': false,
                  },
                ],
              },
              contacts: const [],
              onSaved: () async {},
            ),
          ),
        );
        final label = find.text(
          dateOnly ? 'Tomorrow · Any time' : 'Today · Any time',
        );
        await tester.ensureVisible(label);
        expect(label, findsOneWidget);
        expect(find.text('No alert'), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('save-note')));
        await tester.pumpAndSettle();
        final (route, body) = api.requests.single;
        expect(route, 'save');
        final payload = Map<String, dynamic>.from(
          (body['actions'] as List).single as Map,
        );
        expect(
          DateTime.parse(payload['dueAt']).isAtSameMomentAs(expectedDate),
          isTrue,
        );
        expect(payload['timeSpecified'], isFalse);
        final saved = RecallAction(payload);
        expect(ActionFilter.today.matches(saved, now), !dateOnly);
        expect(ActionFilter.overdue.matches(saved, now), isFalse);
        expect(planReminders([saved], now), isEmpty);
      },
    );
  }
  for (final existing in [false, true]) {
    testWidgets(
      existing
          ? 'An older untimed action can be repaired without creating a duplicate'
          : 'Manual reminders require a real time and saves without speech or extraction',
      (tester) async {
        final api = ManualApi();
        final record = existing
            ? RecallAction({
                'id': 'old',
                'title': 'Send the report',
                'kind': 'follow_up',
                'status': 'pending',
                'timeSpecified': false,
              })
            : null;
        await tester.pumpWidget(
          MaterialApp(
            home: ReviewPage(
              api: api,
              manual: true,
              existingAction: record,
              transcript: '',
              extracted: {
                'contactName': '',
                'summary': '',
                'actions': [
                  {
                    'kind': existing ? 'follow_up' : 'reminder',
                    'title': existing ? 'Send the report' : '',
                    'dueAt': null,
                    'timeSpecified': false,
                  },
                ],
              },
              contacts: const [],
              onSaved: () async {},
            ),
          ),
        );
        await tester.enterText(
          find.byKey(const ValueKey('manual-title')),
          'Send the report',
        );
        if (!existing) {
          await tester.tap(find.byKey(const ValueKey('save-note')));
          await tester.pumpAndSettle();
          expect(api.requests, isEmpty);
        }
        final time = find.text(
          existing ? 'Today · Any time' : 'Set reminder time',
        );
        await tester.ensureVisible(time);
        await tester.pumpAndSettle();
        await tester.tap(time);
        await tester.pumpAndSettle();
        await tester.tap(find.text('OK'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('OK'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('save-note')));
        await tester.pumpAndSettle();
        expect(api.requests.length, 1);
        expect(api.requests.single.$1, existing ? 'action' : 'save');
        final body = api.requests.single.$2;
        final action = existing
            ? body
            : (body['actions'] as List).single as Map;
        expect(action['timeSpecified'], isTrue);
        expect(DateTime.parse(action['dueAt']).isAfter(DateTime.now()), isTrue);
        if (existing) {
          expect(body['id'], 'old');
        } else {
          expect(body['contactName'], '');
          expect(body['transcript'], 'Send the report');
        }
      },
    );
  }
}
