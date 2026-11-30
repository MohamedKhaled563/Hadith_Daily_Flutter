import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hadith_app/core/theme/app_theme.dart';
import 'package:hadith_app/data/notifications/notification_catalog.dart';
import 'package:hadith_app/data/notifications/notification_texts_store.dart';
import 'package:hadith_app/data/services/notification_data_source.dart';
import 'package:hadith_app/data/services/notification_planner.dart';
import 'package:hadith_app/data/services/notification_schedule.dart';
import 'package:hadith_app/data/services/notification_scheduler.dart';
import 'package:hadith_app/features/home/reminder_offer.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/data/latest.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;

/// The notification suite lives here rather than directly in a `_test.dart`
/// file so the *same* body can run from two entry points:
///
///   * `test/data/services/notification_scheduler_test.dart` — the ordinary
///     host run (`flutter test`), for CI and any machine where that works.
///   * `integration_test/notification_scheduler_test.dart` — the same tests
///     inside a real app process on a real device/emulator
///     (`flutter test integration_test/... -d <id>`).
///
/// The second entry point is not a nicety here: this development machine's
/// Application Control policy refuses to launch `flutter_tester.exe`, so the
/// host run cannot execute at all. It is also the stronger signal for a
/// feature that is mostly platform-channel work — the device run exercises
/// the real SharedPreferences store and the real timezone database.
class _MockPlugin extends Mock implements FlutterLocalNotificationsPlugin {}

class _MockAndroidPlugin extends Mock
    implements AndroidFlutterLocalNotificationsPlugin {}

/// In-memory stand-in for Firestore — lets tests control the pool
/// directly, and simulate a read failure, without a network dependency.
class _FakeDataSource implements NotificationDataSource {
  _FakeDataSource({
    this.messages = const [],
    this.messagesError,
    this.schedule = const {},
    this.scheduleError,
    this.poolVersion = 0,
  });

  List<Map<String, dynamic>> messages;
  Map<String, dynamic> schedule;
  Exception? scheduleError;
  Exception? messagesError;

  /// What [loadPoolVersion] answers. Null is "the server cannot be reached".
  int? poolVersion;

  /// How many times the whole pool was read — each of those is a bill for
  /// every message in it, which is what the version check exists to avoid.
  int fetchCount = 0;

  /// When set, [loadActiveMessages] blocks on it. Lets a test park one `reschedule()`
  /// mid-flight — deterministically, at a known point — and run a second one
  /// to completion behind it, which is how the concurrent-reschedule race is
  /// reproduced without depending on timing.
  Completer<void>? messagesGate;

  @override
  Future<List<Map<String, dynamic>>> loadActiveMessages() async {
    fetchCount++;
    final gate = messagesGate;
    if (gate != null) await gate.future;
    if (messagesError != null) throw messagesError!;
    return messages;
  }

  @override
  Future<int?> loadPoolVersion() async => poolVersion;

  @override
  Future<Map<String, dynamic>> loadSchedule() async {
    if (scheduleError != null) throw scheduleError!;
    return schedule;
  }
}

/// settings/notificationTexts from memory.
class _FakeTexts implements NotificationTextsSource {
  _FakeTexts(this.data, {this.fail = false});

  final Map<String, dynamic>? data;
  final bool fail;

  @override
  Future<Map<String, dynamic>?> load() async {
    if (fail) throw Exception('offline');
    return data;
  }
}

void notificationSchedulerSuite() {
  tz_data.initializeTimeZones();

  setUpAll(() {
    registerFallbackValue(const InitializationSettings(
      android: AndroidInitializationSettings('@mipmap/ic_launcher'),
      iOS: DarwinInitializationSettings(),
    ));
    registerFallbackValue(const NotificationDetails());
    registerFallbackValue(tz.TZDateTime.now(tz.UTC));
    registerFallbackValue(AndroidScheduleMode.inexactAllowWhileIdle);
    registerFallbackValue(UILocalNotificationDateInterpretation.absoluteTime);
  });

  late _MockPlugin plugin;
  late _MockAndroidPlugin androidPlugin;

  /// Wires the mock plugin with the "happy path" stubs every reschedule()
  /// call needs, then lets each test override the specific behaviour (exact
  /// alarm availability, permission grants, ...) it cares about.
  void stubPluginDefaults({
    bool canScheduleExact = true,
    List<PendingNotificationRequest> pending = const [],
  }) {
    when(() => plugin.initialize(
          any(),
          onDidReceiveNotificationResponse:
              any(named: 'onDidReceiveNotificationResponse'),
        )).thenAnswer((_) async => true);
    when(() => plugin.cancel(any(), tag: any(named: 'tag')))
        .thenAnswer((_) async {});
    when(() => plugin.resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin>()).thenReturn(androidPlugin);
    when(() => plugin.zonedSchedule(
          any(),
          any(),
          any(),
          any(),
          any(),
          androidScheduleMode: any(named: 'androidScheduleMode'),
          uiLocalNotificationDateInterpretation:
              any(named: 'uiLocalNotificationDateInterpretation'),
          payload: any(named: 'payload'),
        )).thenAnswer((_) async {});
    when(() => plugin.pendingNotificationRequests())
        .thenAnswer((_) async => pending);
    when(() => plugin.cancelAll()).thenAnswer((_) async {});
    when(() => androidPlugin.requestNotificationsPermission())
        .thenAnswer((_) async => true);
    when(() => androidPlugin.areNotificationsEnabled())
        .thenAnswer((_) async => true);
    when(() => androidPlugin.requestExactAlarmsPermission())
        .thenAnswer((_) async => true);
    when(() => androidPlugin.canScheduleExactNotifications())
        .thenAnswer((_) async => canScheduleExact);
  }

  /// Asserts how many notifications actually reached the platform. Split on
  /// [count] because mocktail's `verify()` throws outright when nothing
  /// matched, rather than reporting a count of zero.
  void expectZonedScheduleCount(int count, {String? reason}) {
    if (count == 0) {
      verifyNever(() => plugin.zonedSchedule(
            any(),
            any(),
            any(),
            any(),
            any(),
            androidScheduleMode: any(named: 'androidScheduleMode'),
            uiLocalNotificationDateInterpretation:
                any(named: 'uiLocalNotificationDateInterpretation'),
            payload: any(named: 'payload'),
          ));
      return;
    }
    verify(() => plugin.zonedSchedule(
          any(),
          any(),
          any(),
          any(),
          any(),
          androidScheduleMode: any(named: 'androidScheduleMode'),
          uiLocalNotificationDateInterpretation:
              any(named: 'uiLocalNotificationDateInterpretation'),
          payload: any(named: 'payload'),
        )).called(count);
  }

  /// What every scheduler built here believes "now" is: a fixed mid-morning
  /// instant, so "23:59 is still ahead" and "00:00 has already passed" are
  /// facts rather than things that happen to be true most of the day. These
  /// assertions used to ride the real wall clock and would have quietly
  /// changed meaning — or failed — on a late-night run.
  final pinnedNow = DateTime(2026, 9, 21, 10, 30);
  DateTime clock() => pinnedNow;

  NotificationScheduler schedulerWith(NotificationDataSource dataSource) =>
      NotificationScheduler.test(
        plugin: plugin,
        dataSource: dataSource,
        clock: clock,
      );

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    plugin = _MockPlugin();
    androidPlugin = _MockAndroidPlugin();
    stubPluginDefaults();
  });

  const activePool = [
    {'text': 'رسالة أولى', 'order': 2, 'active': true},
    {'text': 'رسالة ثانية', 'order': 1, 'active': true},
  ];

  group('buildPool', () {
    test('sorts by order and drops blank/whitespace-only text', () {
      final pool = buildPool([
        {'text': '  ', 'order': 0},
        {'text': 'ثانية', 'order': 2},
        {'text': 'أولى', 'order': 1},
      ]);

      expect(pool.map((m) => m.text).toList(), ['أولى', 'ثانية']);
    });

    test('treats a missing order as 0 rather than throwing', () {
      final pool = buildPool([
        {'text': 'بدون ترتيب'},
      ]);

      expect(pool, hasLength(1));
      expect(pool.single.order, 0);
    });

    test('returns an empty pool for an empty input', () {
      expect(buildPool(const []), isEmpty);
    });
  });

  group('pickMessageForDay', () {
    final pool = buildPool(activePool); // ['رسالة ثانية', 'رسالة أولى']
    final day = tz.TZDateTime.utc(2026, 1, 15);

    test('is stable for the same device seed and day', () {
      final a = pickMessageForDay(pool, day, 42);
      final b = pickMessageForDay(pool, day, 42);

      expect(a, b);
    });

    test('can diverge for a different device seed', () {
      // Not a mathematical guarantee for every seed pair, but true for this
      // pinned pool/day/seed combination — pins the "different devices can
      // see different picks" behaviour the design relies on.
      final a = pickMessageForDay(pool, day, 1);
      final b = pickMessageForDay(pool, day, 2);

      expect(a == b, isFalse);
    });

    test('the evening never repeats the morning while the pool allows it', () {
      for (var seed = 0; seed < 200; seed++) {
        expect(
          pickMessageForDay(pool, day, seed, slot: 1),
          isNot(same(pickMessageForDay(pool, day, seed))),
          reason: 'seed $seed',
        );
      }
    });

    test('a one-message pool serves both slots', () {
      final single = pool.take(1).toList();

      expect(pickMessageForDay(single, day, 7), same(single.first));
      expect(pickMessageForDay(single, day, 7, slot: 1), same(single.first));
    });

    test('ignores the time-of-day component of the given day', () {
      final midnight = DateTime(2026, 1, 15);
      final lateEvening = DateTime(2026, 1, 15, 23, 30);

      expect(
        pickMessageForDay(pool, midnight, 5),
        same(pickMessageForDay(pool, lateEvening, 5)),
      );
    });
  });

  group('parseNotificationSchedule', () {
    test('keeps well-formed pins and drops everything malformed', () {
      final parsed = parseNotificationSchedule({
        '2026-09-27': {
          'morning': {'messageId': 'a', 'text': 'x'},
          'evening': {'text': 'no id'},
        },
        '2026-09-28': 'not a map',
        '2026-09-29': {
          'evening': {'messageId': ''}
        },
      });

      expect(parsed, {
        '2026-09-27': {'morning': 'a'},
      });
    });

    test('tolerates a missing or non-map doc', () {
      expect(parseNotificationSchedule(null), isEmpty);
      expect(parseNotificationSchedule('oops'), isEmpty);
    });
  });

  group('pickDayMessages', () {
    const pool = [
      PoolMessage(id: 'a', text: 'أ', order: 0),
      PoolMessage(id: 'b', text: 'ب', order: 1),
      PoolMessage(id: 'c', text: 'ج', order: 2),
    ];
    final day = DateTime(2026, 9, 27);

    test('with no pins, both slots are the plain random picks', () {
      final picks = pickDayMessages(pool, day, 9, null);

      expect(picks.morning, same(pickMessageForDay(pool, day, 9)));
      expect(picks.evening, same(pickMessageForDay(pool, day, 9, slot: 1)));
    });

    test('a pinned slot goes out exactly as chosen, on every device', () {
      for (var seed = 0; seed < 50; seed++) {
        final picks = pickDayMessages(pool, day, seed, {'evening': 'c'});
        expect(picks.evening.id, 'c', reason: 'seed $seed');
      }
    });

    test('the random slot never repeats a pinned one', () {
      for (var seed = 0; seed < 200; seed++) {
        final m = pickDayMessages(pool, day, seed, {'morning': 'b'});
        expect(m.morning.id, 'b');
        expect(m.evening.id, isNot('b'), reason: 'seed $seed');

        final e = pickDayMessages(pool, day, seed, {'evening': 'a'});
        expect(e.evening.id, 'a');
        expect(e.morning.id, isNot('a'), reason: 'seed $seed');
      }
    });

    test('a pin whose message is no longer active falls back to random', () {
      final picks = pickDayMessages(pool, day, 9, {'morning': 'gone'});

      expect(picks.morning, same(pickMessageForDay(pool, day, 9)));
    });

    test('both slots pinned to the same message are honoured as-is', () {
      final picks =
          pickDayMessages(pool, day, 9, {'morning': 'a', 'evening': 'a'});

      expect(picks.morning.id, 'a');
      expect(picks.evening.id, 'a');
    });
  });

  group('resolveScheduledTime / isInPast', () {
    // Deliberately plain (non-UTC, non-TZDateTime) DateTimes: reschedule()
    // now does all of its local-time arithmetic this way on purpose — see
    // its doc comment — specifically to stay correct even when the
    // `timezone` package's bundled offset table for the device's zone is
    // wrong (as it was for Africa/Cairo, the bug these two tests are named
    // after). Mixing in a UTC TZDateTime here would silently reintroduce
    // exactly that class of bug into the test itself on any machine whose
    // local offset isn't zero.
    test('reproduces the reported bug window: set for one minute ahead', () {
      final now = DateTime(2026, 9, 5, 11, 53);
      final day = DateTime(2026, 9, 5);
      final scheduled =
          resolveScheduledTime(day, const TimeOfDay(hour: 11, minute: 54));

      expect(isInPast(scheduled, now), isFalse,
          reason: '11:54 is one minute after 11:53 and must still be '
              'scheduleable');
    });

    test('a time already passed today is treated as in the past', () {
      final now = DateTime(2026, 9, 5, 11, 55);
      final day = DateTime(2026, 9, 5);
      final scheduled =
          resolveScheduledTime(day, const TimeOfDay(hour: 11, minute: 54));

      expect(isInPast(scheduled, now), isTrue);
    });
  });

  group('NotificationScheduler.reschedule', () {
    test('schedules nothing and succeeds when both reminders are disabled',
        () async {
      final scheduler = schedulerWith(_FakeDataSource(messages: activePool));

      final result = await scheduler.reschedule(
        morningEnabled: false,
        morningTime: const TimeOfDay(hour: 8, minute: 0),
        eveningEnabled: false,
        eveningTime: const TimeOfDay(hour: 20, minute: 0),
      );

      expect(result.succeeded, isTrue);
      expect(result.scheduledCount, 0);
      expectZonedScheduleCount(0);
    });

    test(
        'clears every future slot (but never a past one) when both '
        'reminders are disabled — using per-id cancel rather than '
        'cancelAll(), which would also dismiss whatever is currently '
        'showing in the notification shade', () async {
      final scheduler = schedulerWith(_FakeDataSource(messages: activePool));

      await scheduler.reschedule(
        morningEnabled: false,
        morningTime: const TimeOfDay(hour: 8, minute: 0),
        eveningEnabled: false,
        eveningTime: const TimeOfDay(hour: 20, minute: 0),
      );

      // 14 days ahead, two slots/day = up to 28 cancels; at least the 13
      // guaranteed-future days' worth (today's own two slots may or may not
      // have already passed depending on wall-clock time when this runs).
      verify(() => plugin.cancel(any(), tag: any(named: 'tag')))
          .called(greaterThanOrEqualTo(26));
      expectZonedScheduleCount(0);
    });

    test(
        'falls back to the bundled pool when the live fetch succeeds but '
        'comes back empty — this used to schedule nothing at all, so '
        'deactivating every message from the dashboard silently stopped '
        "every reader's reminders with succeeded: true and no signal",
        () async {
      final scheduler = schedulerWith(_FakeDataSource());

      final result = await scheduler.reschedule(
        morningEnabled: true,
        morningTime: const TimeOfDay(hour: 23, minute: 59),
        eveningEnabled: false,
        eveningTime: const TimeOfDay(hour: 20, minute: 0),
      );

      expect(result.succeeded, isTrue);
      expect(result.scheduledCount, 14);
    });

    // ---- Bug 2 -----------------------------------------------------------
    test(
        'still clears every future slot when the pool is empty — switching '
        'reminders off must take effect even if nothing can be scheduled, '
        'or the reader turns them off and keeps getting yesterday\'s queue',
        () async {
      final scheduler = schedulerWith(_FakeDataSource());

      final result = await scheduler.reschedule(
        morningEnabled: false,
        morningTime: const TimeOfDay(hour: 8, minute: 0),
        eveningEnabled: false,
        eveningTime: const TimeOfDay(hour: 20, minute: 0),
      );

      expect(result.succeeded, isTrue);
      verify(() => plugin.cancel(any(), tag: any(named: 'tag')))
          .called(greaterThanOrEqualTo(26));
    });

    test(
        'falls back to the bundled pool instead of failing when the data '
        'source errors and nothing is cached yet (a first-ever launch with '
        'no connectivity at all) — reminders are meant to feel fully '
        'on-device, so this schedules something generic rather than '
        'reporting "check your internet" for a feature that was never '
        'supposed to depend on the network', () async {
      final scheduler = schedulerWith(
        _FakeDataSource(
            messagesError: Exception('offline, no cached Firestore data')),
      );

      final result = await scheduler.reschedule(
        morningEnabled: true,
        morningTime: const TimeOfDay(hour: 23, minute: 59),
        eveningEnabled: false,
        eveningTime: const TimeOfDay(hour: 20, minute: 0),
      );

      expect(result.succeeded, isTrue);
      expect(result.error, isNull);
      expect(result.scheduledCount, greaterThan(0));
    });

    // ---- Bug 8 -----------------------------------------------------------
    test(
        'falls back to the bundled pool when the cached pool is corrupt — a '
        'truncated SharedPreferences value used to throw straight past the '
        'fallback and surface as "تعذّر جدولة التذكيرات: FormatException"',
        () async {
      SharedPreferences.setMockInitialValues({
        'notificationScheduler.cachedPool': '[{"id":"a","text":"ب"',
      });
      final scheduler =
          schedulerWith(_FakeDataSource(messagesError: Exception('offline')));

      final result = await scheduler.reschedule(
        morningEnabled: true,
        morningTime: const TimeOfDay(hour: 23, minute: 59),
        eveningEnabled: false,
        eveningTime: const TimeOfDay(hour: 20, minute: 0),
      );

      expect(result.succeeded, isTrue);
      expect(result.error, isNull);
      expect(result.scheduledCount, greaterThan(0));
    });

    test('reads the cached pool back when the live fetch fails', () async {
      final scheduler = schedulerWith(_FakeDataSource(messages: activePool));

      // Populate the cache from a successful run...
      await scheduler.reschedule(
        morningEnabled: true,
        morningTime: const TimeOfDay(hour: 23, minute: 59),
        eveningEnabled: false,
        eveningTime: const TimeOfDay(hour: 20, minute: 0),
      );
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('notificationScheduler.cachedPool'), isNotNull);

      // ...then fail the live fetch and confirm the cache carried it. The
      // version has moved, or the unchanged pool would never be fetched.
      final offline = schedulerWith(_FakeDataSource(
        messagesError: Exception('offline'),
        poolVersion: 1,
      ));
      final result = await offline.reschedule(
        morningEnabled: true,
        morningTime: const TimeOfDay(hour: 23, minute: 59),
        eveningEnabled: false,
        eveningTime: const TimeOfDay(hour: 20, minute: 0),
      );

      expect(result.succeeded, isTrue);
      expect(result.scheduledCount, 14);
    });

    group('pool version', () {
      // Moved forward by the age test; reset for each test by the setUp below.
      var now = DateTime(2026, 9, 27, 9);

      setUp(() => now = DateTime(2026, 9, 27, 9));

      NotificationScheduler schedulerAt(NotificationDataSource dataSource) =>
          NotificationScheduler.test(
            plugin: plugin,
            dataSource: dataSource,
            clock: () => now,
          );

      Future<NotificationScheduleResult> refresh(
        NotificationScheduler scheduler,
      ) =>
          scheduler.reschedule(
            morningEnabled: true,
            morningTime: const TimeOfDay(hour: 23, minute: 59),
            eveningEnabled: false,
            eveningTime: const TimeOfDay(hour: 20, minute: 0),
          );

      /// The body of everything scheduled since the last clearInteractions.
      List<String?> scheduledBodies() => verify(() => plugin.zonedSchedule(
            any(),
            any(),
            captureAny(),
            any(),
            any(),
            androidScheduleMode: any(named: 'androidScheduleMode'),
            uiLocalNotificationDateInterpretation:
                any(named: 'uiLocalNotificationDateInterpretation'),
            payload: any(named: 'payload'),
          )).captured.cast<String?>();

      test('an unchanged version does not read the pool again', () async {
        final dataSource = _FakeDataSource(messages: activePool);
        final scheduler = schedulerAt(dataSource);

        await refresh(scheduler);
        final second = await refresh(scheduler);

        expect(dataSource.fetchCount, 1);
        expect(second.scheduledCount, 14);
      });

      test('a moved version reads the pool and schedules the new text',
          () async {
        final dataSource = _FakeDataSource(messages: activePool);
        final scheduler = schedulerAt(dataSource);
        await refresh(scheduler);
        clearInteractions(plugin);
        stubPluginDefaults();

        dataSource
          ..messages = const [
            {'text': 'رسالة جديدة', 'order': 0, 'active': true},
          ]
          ..poolVersion = 1;
        await refresh(scheduler);

        expect(dataSource.fetchCount, 2);
        expect(scheduledBodies(), everyElement('رسالة جديدة'));
      });

      test(
          'a message switched off reaches the schedule once the version '
          'moves, and not before — the bump is what the dashboard switch '
          'relies on', () async {
        final dataSource = _FakeDataSource(messages: [
          const {'text': 'تبقى', 'order': 0, 'active': true},
          const {'text': 'تُوقَف', 'order': 1, 'active': true},
        ]);
        final scheduler = schedulerAt(dataSource);
        await refresh(scheduler);
        dataSource.messages = const [
          {'text': 'تبقى', 'order': 0, 'active': true},
        ];

        await refresh(scheduler);
        expect(dataSource.fetchCount, 1, reason: 'no bump, no read');

        clearInteractions(plugin);
        stubPluginDefaults();
        dataSource.poolVersion = 1;
        await refresh(scheduler);

        expect(scheduledBodies(), everyElement('تبقى'));
      });

      test('an unreadable version settles for the cached pool', () async {
        final dataSource = _FakeDataSource(messages: activePool);
        final scheduler = schedulerAt(dataSource);
        await refresh(scheduler);

        dataSource.poolVersion = null;
        final result = await refresh(scheduler);

        expect(dataSource.fetchCount, 1);
        expect(result.scheduledCount, 14);
      });

      test('with no cached pool an unreadable version still tries the fetch',
          () async {
        final dataSource =
            _FakeDataSource(messages: activePool, poolVersion: null);

        final result = await refresh(schedulerAt(dataSource));

        expect(dataSource.fetchCount, 1);
        expect(result.scheduledCount, 14);
      });

      test('a fetch with no readable version earns no stamp', () async {
        final dataSource =
            _FakeDataSource(messages: activePool, poolVersion: null);
        final scheduler = schedulerAt(dataSource);
        await refresh(scheduler);

        dataSource.poolVersion = 0;
        await refresh(scheduler);
        await refresh(scheduler);

        expect(dataSource.fetchCount, 2,
            reason: 'one unstamped read, then one stamped, then none');
      });

      test('a pool older than poolMaxAge is read again without a bump',
          () async {
        final dataSource = _FakeDataSource(messages: activePool);
        final scheduler = schedulerAt(dataSource);
        await refresh(scheduler);

        now = now.add(
          NotificationScheduler.poolMaxAge - const Duration(minutes: 1),
        );
        await refresh(scheduler);
        expect(dataSource.fetchCount, 1);

        now = now.add(const Duration(minutes: 2));
        await refresh(scheduler);
        expect(dataSource.fetchCount, 2);
      });

      test('a clock set back past the last fetch forces a read', () async {
        final dataSource = _FakeDataSource(messages: activePool);
        final scheduler = schedulerAt(dataSource);
        await refresh(scheduler);

        now = now.subtract(const Duration(days: 1));
        await refresh(scheduler);

        expect(dataSource.fetchCount, 2);
      });

      test('an install upgrading with a pool but no stamp reads once',
          () async {
        SharedPreferences.setMockInitialValues({
          'notificationScheduler.cachedPool':
              '[{"id":"a","text":"رسالة قديمة","order":0}]',
        });
        final dataSource = _FakeDataSource(messages: activePool);
        final scheduler = schedulerAt(dataSource);

        await refresh(scheduler);
        await refresh(scheduler);

        expect(dataSource.fetchCount, 1);
      });

      test('an empty server pool keeps the cached one and earns no stamp',
          () async {
        final dataSource = _FakeDataSource(messages: activePool);
        final scheduler = schedulerAt(dataSource);
        await refresh(scheduler);
        clearInteractions(plugin);
        stubPluginDefaults();

        dataSource
          ..messages = const []
          ..poolVersion = 1;
        await refresh(scheduler);
        final fetchesAfterEmpty = dataSource.fetchCount;

        expect(scheduledBodies(), isNot(contains('')));
        expect(fetchesAfterEmpty, 2);

        dataSource.messages = activePool;
        await refresh(scheduler);
        expect(dataSource.fetchCount, 3,
            reason: 'the empty answer must not look like a finished sync');
      });
    });

    test(
        'skips today when the requested time already passed, but still '
        'queues the remaining days ahead', () async {
      final scheduler = schedulerWith(_FakeDataSource(messages: activePool));

      // Midnight is behind the pinned clock (10:30), so offset 0 (today)
      // must be skipped.
      final result = await scheduler.reschedule(
        morningEnabled: true,
        morningTime: const TimeOfDay(hour: 0, minute: 0),
        eveningEnabled: false,
        eveningTime: const TimeOfDay(hour: 20, minute: 0),
      );

      expect(result.succeeded, isTrue);
      expect(result.scheduledCount, 13); // 14 days ahead minus today
      // id 0 is today's morning slot (offset 0 * 2) — its time (midnight)
      // is already past AND nothing is pending under that id, so it must be
      // left completely untouched: no cancel, no reschedule. This is what
      // stops a reminder that already fired (and may still be sitting in
      // the shade) from being wiped out by the very next reschedule() call,
      // e.g. when the reader opens the app to check whether it arrived.
      verifyNever(() => plugin.cancel(0, tag: any(named: 'tag')));
    });

    // ---- Bug 1 -----------------------------------------------------------
    test(
        'cancels a still-pending alarm for today even when the newly chosen '
        'time has already passed — moving a reminder earlier must not leave '
        'the old, later alarm armed for tonight', () async {
      // Simulates "morning was 21:00 (still queued as id 0), reader moves it
      // to 07:00 at 09:00". The new time is in the past, but id 0 is still
      // *pending*, which by definition means it has not fired yet — so it is
      // a stale alarm to clear, not a delivered notification to protect.
      stubPluginDefaults(pending: const [
        PendingNotificationRequest(0, 'رسالة الصباح', 'قديم', 'p'),
      ]);
      final scheduler = schedulerWith(_FakeDataSource(messages: activePool));

      await scheduler.reschedule(
        morningEnabled: true,
        morningTime: const TimeOfDay(hour: 0, minute: 0), // already past
        eveningEnabled: false,
        eveningTime: const TimeOfDay(hour: 20, minute: 0),
      );

      verify(() => plugin.cancel(0, tag: any(named: 'tag'))).called(1);
    });

    test(
        'a past slot with nothing pending is still left alone — an already '
        'delivered reminder stays in the shade', () async {
      stubPluginDefaults(pending: const [
        PendingNotificationRequest(2, 'غداً', 'نص', 'p'),
      ]);
      final scheduler = schedulerWith(_FakeDataSource(messages: activePool));

      await scheduler.reschedule(
        morningEnabled: true,
        morningTime: const TimeOfDay(hour: 0, minute: 0),
        eveningEnabled: false,
        eveningTime: const TimeOfDay(hour: 20, minute: 0),
      );

      verifyNever(() => plugin.cancel(0, tag: any(named: 'tag')));
    });

    test('schedules today too when the requested time is still ahead',
        () async {
      final scheduler = schedulerWith(_FakeDataSource(messages: activePool));

      // 23:59 is ahead of the pinned clock (10:30), so today counts too.
      final result = await scheduler.reschedule(
        morningEnabled: true,
        morningTime: const TimeOfDay(hour: 23, minute: 59),
        eveningEnabled: false,
        eveningTime: const TimeOfDay(hour: 20, minute: 0),
      );

      expect(result.scheduledCount, 14);
    });

    test('morning and evening both enabled schedule twice as many entries',
        () async {
      final scheduler = schedulerWith(_FakeDataSource(messages: activePool));

      final result = await scheduler.reschedule(
        morningEnabled: true,
        morningTime: const TimeOfDay(hour: 23, minute: 58),
        eveningEnabled: true,
        eveningTime: const TimeOfDay(hour: 23, minute: 59),
      );

      expect(result.scheduledCount, 28);
    });

    // ---- Design observation: morning/evening shared one body -------------
    test('a day pinned from the dashboard is scheduled with the pinned text',
        () async {
      const pinnedPool = [
        {'id': 'm1', 'text': 'رسالة أولى', 'order': 0, 'active': true},
        {'id': 'm2', 'text': 'رسالة ثانية', 'order': 1, 'active': true},
        {'id': 'm3', 'text': 'رسالة ثالثة', 'order': 2, 'active': true},
      ];
      // pinnedNow is 2026-09-21, so offset 1 (ids 2 and 3) is the 22nd.
      final scheduler = schedulerWith(_FakeDataSource(
        messages: pinnedPool,
        schedule: {
          '2026-09-22': {
            'morning': {'messageId': 'm3', 'text': 'رسالة ثالثة'},
            'evening': {'messageId': 'm1', 'text': 'رسالة أولى'},
          },
        },
      ));

      await scheduler.reschedule(
        morningEnabled: true,
        morningTime: const TimeOfDay(hour: 8, minute: 0),
        eveningEnabled: true,
        eveningTime: const TimeOfDay(hour: 20, minute: 0),
      );

      final captured = verify(() => plugin.zonedSchedule(
            captureAny(),
            any(),
            captureAny(),
            any(),
            any(),
            androidScheduleMode: any(named: 'androidScheduleMode'),
            uiLocalNotificationDateInterpretation:
                any(named: 'uiLocalNotificationDateInterpretation'),
            payload: any(named: 'payload'),
          )).captured;
      final byId = <int, String>{};
      for (var i = 0; i < captured.length; i += 2) {
        byId[captured[i] as int] = captured[i + 1] as String;
      }

      expect(byId[2], 'رسالة ثالثة');
      expect(byId[3], 'رسالة أولى');
    });

    test('an unreadable schedule does not stop reminders from scheduling',
        () async {
      final scheduler = schedulerWith(_FakeDataSource(
        messages: activePool,
        scheduleError: Exception('offline'),
      ));

      final result = await scheduler.reschedule(
        morningEnabled: true,
        morningTime: const TimeOfDay(hour: 23, minute: 59),
        eveningEnabled: false,
        eveningTime: const TimeOfDay(hour: 20, minute: 0),
      );

      expect(result.succeeded, isTrue);
      expect(result.scheduledCount, 14);
    });

    test('the morning and evening slots carry different text on a given day',
        () async {
      final scheduler = schedulerWith(_FakeDataSource(messages: activePool));

      await scheduler.reschedule(
        morningEnabled: true,
        morningTime: const TimeOfDay(hour: 23, minute: 58),
        eveningEnabled: true,
        eveningTime: const TimeOfDay(hour: 23, minute: 59),
      );

      final bodies = verify(() => plugin.zonedSchedule(
            captureAny(),
            any(),
            captureAny(),
            any(),
            any(),
            androidScheduleMode: any(named: 'androidScheduleMode'),
            uiLocalNotificationDateInterpretation:
                any(named: 'uiLocalNotificationDateInterpretation'),
            payload: any(named: 'payload'),
          )).captured;

      // captured comes back flat: [id0, body0, id1, body1, ...]
      final byId = <int, String>{};
      for (var i = 0; i < bodies.length; i += 2) {
        byId[bodies[i] as int] = bodies[i + 1] as String;
      }

      expect(byId[0], isNotNull);
      expect(byId[1], isNotNull);
      expect(byId[0], isNot(byId[1]),
          reason: "today's evening reminder repeated the morning's text "
              'verbatim');
    });

    test(
        'uses exact alarms when the OS reports them available — the fix for '
        'reminders being silently delayed/dropped', () async {
      stubPluginDefaults();
      final scheduler = schedulerWith(_FakeDataSource(messages: activePool));

      final result = await scheduler.reschedule(
        morningEnabled: true,
        morningTime: const TimeOfDay(hour: 23, minute: 59),
        eveningEnabled: false,
        eveningTime: const TimeOfDay(hour: 20, minute: 0),
      );

      expect(result.usedExactAlarms, isTrue);
      final captured = verify(() => plugin.zonedSchedule(
            any(),
            any(),
            any(),
            any(),
            any(),
            androidScheduleMode: captureAny(named: 'androidScheduleMode'),
            uiLocalNotificationDateInterpretation:
                any(named: 'uiLocalNotificationDateInterpretation'),
            payload: any(named: 'payload'),
          )).captured;
      expect(captured, isNotEmpty);
      expect(captured, everyElement(AndroidScheduleMode.exactAllowWhileIdle));
    });

    test(
        'falls back to inexact alarms when exact-alarm permission is not '
        'available', () async {
      stubPluginDefaults(canScheduleExact: false);
      final scheduler = schedulerWith(_FakeDataSource(messages: activePool));

      final result = await scheduler.reschedule(
        morningEnabled: true,
        morningTime: const TimeOfDay(hour: 23, minute: 59),
        eveningEnabled: false,
        eveningTime: const TimeOfDay(hour: 20, minute: 0),
      );

      expect(result.usedExactAlarms, isFalse);
      final captured = verify(() => plugin.zonedSchedule(
            any(),
            any(),
            any(),
            any(),
            any(),
            androidScheduleMode: captureAny(named: 'androidScheduleMode'),
            uiLocalNotificationDateInterpretation:
                any(named: 'uiLocalNotificationDateInterpretation'),
            payload: any(named: 'payload'),
          )).captured;
      expect(captured, everyElement(AndroidScheduleMode.inexactAllowWhileIdle));
    });

    test('the device seed is generated once and reused on later calls',
        () async {
      final scheduler = schedulerWith(_FakeDataSource(messages: activePool));

      await scheduler.reschedule(
        morningEnabled: true,
        morningTime: const TimeOfDay(hour: 8, minute: 0),
        eveningEnabled: false,
        eveningTime: const TimeOfDay(hour: 20, minute: 0),
      );
      final prefs = await SharedPreferences.getInstance();
      final firstSeed = prefs.getInt('notificationScheduler.randomSeed');
      expect(firstSeed, isNotNull);

      await scheduler.reschedule(
        morningEnabled: true,
        morningTime: const TimeOfDay(hour: 8, minute: 0),
        eveningEnabled: false,
        eveningTime: const TimeOfDay(hour: 20, minute: 0),
      );
      final secondSeed = prefs.getInt('notificationScheduler.randomSeed');

      expect(secondSeed, firstSeed);
    });

    // ---- Bug 5 -----------------------------------------------------------
    test(
        'reports the notification permission back to the caller, so a denied '
        'grant cannot be presented as a healthy 28-notification schedule',
        () async {
      when(() => androidPlugin.areNotificationsEnabled())
          .thenAnswer((_) async => false);
      final scheduler = schedulerWith(_FakeDataSource(messages: activePool));

      final result = await scheduler.reschedule(
        morningEnabled: true,
        morningTime: const TimeOfDay(hour: 23, minute: 59),
        eveningEnabled: false,
        eveningTime: const TimeOfDay(hour: 20, minute: 0),
      );

      expect(result.permissionGranted, isFalse,
          reason: 'the OS will never show any of these, and the caller has '
              'no other way to find out');
    });

    test('reports a granted permission when the OS allows notifications',
        () async {
      final scheduler = schedulerWith(_FakeDataSource(messages: activePool));

      final result = await scheduler.reschedule(
        morningEnabled: true,
        morningTime: const TimeOfDay(hour: 23, minute: 59),
        eveningEnabled: false,
        eveningTime: const TimeOfDay(hour: 20, minute: 0),
      );

      expect(result.permissionGranted, isTrue);
    });

    // ---- Bug 3 -----------------------------------------------------------
    test(
        'a reschedule superseded by a newer one does not write its stale '
        'settings to the platform — turning a reminder off while the '
        'start-up reschedule is still in flight must stay off', () async {
      final dataSource = _FakeDataSource(messages: activePool);
      final scheduler = schedulerWith(dataSource);

      // Park run A right before it starts laying out its window.
      final gate = Completer<void>();
      dataSource.messagesGate = gate;
      final runA = scheduler.reschedule(
        morningEnabled: true,
        morningTime: const TimeOfDay(hour: 23, minute: 59),
        eveningEnabled: true,
        eveningTime: const TimeOfDay(hour: 23, minute: 59),
      );

      // Let A actually reach the gate before B starts.
      await Future<void>.delayed(const Duration(milliseconds: 20));

      // B is the reader switching both reminders off. It runs to completion.
      dataSource.messagesGate = null;
      final resultB = await scheduler.reschedule(
        morningEnabled: false,
        morningTime: const TimeOfDay(hour: 23, minute: 59),
        eveningEnabled: false,
        eveningTime: const TimeOfDay(hour: 23, minute: 59),
      );

      gate.complete();
      final resultA = await runA;

      expect(resultB.succeeded, isTrue);
      expect(resultA.superseded, isTrue);
      // Run A was started with both reminders on and finished last — without
      // a guard it re-arms 28 notifications the reader just switched off.
      expectZonedScheduleCount(0);
    });

    test('a lone reschedule is never reported as superseded', () async {
      final scheduler = schedulerWith(_FakeDataSource(messages: activePool));

      final result = await scheduler.reschedule(
        morningEnabled: true,
        morningTime: const TimeOfDay(hour: 23, minute: 59),
        eveningEnabled: false,
        eveningTime: const TimeOfDay(hour: 20, minute: 0),
      );

      expect(result.superseded, isFalse);
      expect(result.scheduledCount, 14);
    });
  });

  group('reminders with words of their own', () {
    const morningLine = PlannedReminder(
      title: 'حديث اليوم',
      body: '«لا تغضب»، دقيقتان تقريباً.',
      payload: 'hadith:16',
    );

    Future<NotificationScheduleResult> layDay(
      NotificationScheduler scheduler,
    ) =>
        scheduler.reschedule(
          morningEnabled: true,
          morningTime: const TimeOfDay(hour: 23, minute: 50),
          eveningEnabled: true,
          eveningTime: const TimeOfDay(hour: 23, minute: 55),
        );

    /// Every (id, title, body, details, payload) that reached the platform.
    List<List<Object?>> captured() {
      final calls = verify(() => plugin.zonedSchedule(
            captureAny(),
            captureAny(),
            captureAny(),
            any(),
            captureAny(),
            androidScheduleMode: any(named: 'androidScheduleMode'),
            uiLocalNotificationDateInterpretation:
                any(named: 'uiLocalNotificationDateInterpretation'),
            payload: captureAny(named: 'payload'),
          )).captured;
      return [
        for (var i = 0; i < calls.length; i += 5) calls.sublist(i, i + 5),
      ];
    }

    test('a planned slot goes out with its words, payload and channel',
        () async {
      final scheduler = schedulerWith(_FakeDataSource(messages: activePool))
        ..planner =
            (at, slot) => slot == ReminderSlot.morning ? morningLine : null;

      await layDay(scheduler);

      final today = captured().where((c) => c[0] == 0).single;
      expect(today[1], 'حديث اليوم');
      expect(today[2], '«لا تغضب»، دقيقتان تقريباً.');
      expect(today[4], 'hadith:16');
      final details = today[3]! as NotificationDetails;
      expect(details.android?.channelId, 'reading_journey');
    });

    test('a slot the planner leaves alone keeps the pool and its channel',
        () async {
      final scheduler = schedulerWith(_FakeDataSource(messages: activePool))
        ..planner =
            (at, slot) => slot == ReminderSlot.morning ? morningLine : null;

      await layDay(scheduler);

      final tonight = captured().where((c) => c[0] == 1).single;
      expect(tonight[1], 'تأمل المساء');
      expect(['رسالة أولى', 'رسالة ثانية'], contains(tonight[2]));
      final details = tonight[3]! as NotificationDetails;
      expect(details.android?.channelId, 'daily_reminders');
    });

    test('the planner is asked about the moment each slot fires', () async {
      final asked = <(DateTime, ReminderSlot)>[];
      final scheduler = schedulerWith(_FakeDataSource(messages: activePool))
        ..planner = (at, slot) {
          asked.add((at, slot));
          return null;
        };

      await layDay(scheduler);

      expect(asked, hasLength(28));
      expect(
          asked.first, (DateTime(2026, 9, 21, 23, 50), ReminderSlot.morning));
      expect(asked[1], (DateTime(2026, 9, 21, 23, 55), ReminderSlot.evening));
    });

    test('with no planner set the schedule is the pool, as before', () async {
      final scheduler = schedulerWith(_FakeDataSource(messages: activePool));

      await layDay(scheduler);

      expect(
        captured()
            .every((c) => c[1] == 'رسالة الصباح' || c[1] == 'تأمل المساء'),
        isTrue,
      );
    });

    test('a planned reminder still goes out with an empty pool', () async {
      final scheduler = schedulerWith(_FakeDataSource())
        ..planner = (at, slot) => morningLine;

      final result = await layDay(scheduler);

      expect(result.scheduledCount, 28);
    });

    group('a pinned message', () {
      const pool = [
        {'id': 'm1', 'text': 'رسالة أولى', 'order': 0, 'active': true},
        {'id': 'm2', 'text': 'رسالة ثانية', 'order': 1, 'active': true},
      ];

      NotificationScheduler pinnedTomorrow(String messageId) =>
          schedulerWith(_FakeDataSource(
            messages: pool,
            // pinnedNow is 2026-09-21, so tomorrow is ids 2 and 3.
            schedule: {
              '2026-09-22': {
                'morning': {'messageId': messageId, 'text': ''},
              },
            },
          ))
            ..planner = (at, slot) => morningLine;

      test('reaches every reader: the personal line steps aside that day',
          () async {
        await layDay(pinnedTomorrow('m2'));

        final byId = {for (final c in captured()) c[0]: c};
        expect(byId[2]![1], 'رسالة الصباح');
        expect(byId[2]![2], 'رسالة ثانية');
        expect(
          (byId[2]![3]! as NotificationDetails).android?.channelId,
          'daily_reminders',
        );
        // The evening that day, and every other day, keep the planner.
        expect(byId[3]![1], 'حديث اليوم');
        expect(byId[0]![1], 'حديث اليوم');
        expect(byId[4]![1], 'حديث اليوم');
      });

      test('to a message since switched off does not hold', () async {
        await layDay(pinnedTomorrow('gone'));

        final byId = {for (final c in captured()) c[0]: c};
        expect(byId[2]![1], 'حديث اليوم');
      });
    });

    test("the slot titles are the dashboard's", () async {
      final scheduler = NotificationScheduler.test(
        plugin: plugin,
        dataSource: _FakeDataSource(messages: activePool),
        texts: NotificationTextsStore(
          source: _FakeTexts({
            'texts': {
              NotificationKeys.slotMorning: {'title': 'صباح الخير'},
              NotificationKeys.slotEvening: {'title': 'قبل النوم'},
            },
          }),
        ),
        clock: clock,
      );

      await layDay(scheduler);

      final byId = {for (final c in captured()) c[0]: c};
      expect(byId[0]![1], 'صباح الخير');
      expect(byId[1]![1], 'قبل النوم');
    });

    test('texts that cannot be read fall back to the default titles', () async {
      final scheduler = NotificationScheduler.test(
        plugin: plugin,
        dataSource: _FakeDataSource(messages: activePool),
        texts: NotificationTextsStore(source: _FakeTexts(null, fail: true)),
        clock: clock,
      );

      final result = await layDay(scheduler);

      expect(result.scheduledCount, 28);
      final byId = {for (final c in captured()) c[0]: c};
      expect(byId[0]![1], 'رسالة الصباح');
    });
  });

  group('the review reminder', () {
    const reviewLine = PlannedReminder(
      title: 'مراجعة قصيرة',
      body: 'هل ما زلت تذكر «لا تغضب»؟ دقيقة واحدة تكفي.',
      payload: 'review:16',
    );
    const base = NotificationScheduler.reviewIdBase;

    Future<NotificationScheduleResult> lay(
      NotificationScheduler scheduler, {
      bool reviewEnabled = true,
      TimeOfDay reviewTime = const TimeOfDay(hour: 23, minute: 0),
    }) =>
        scheduler.reschedule(
          morningEnabled: true,
          morningTime: const TimeOfDay(hour: 23, minute: 50),
          eveningEnabled: true,
          eveningTime: const TimeOfDay(hour: 23, minute: 55),
          reviewEnabled: reviewEnabled,
          reviewTime: reviewTime,
        );

    List<List<Object?>> captured() {
      final calls = verify(() => plugin.zonedSchedule(
            captureAny(),
            captureAny(),
            captureAny(),
            any(),
            captureAny(),
            androidScheduleMode: any(named: 'androidScheduleMode'),
            uiLocalNotificationDateInterpretation:
                any(named: 'uiLocalNotificationDateInterpretation'),
            payload: captureAny(named: 'payload'),
          )).captured;
      return [
        for (var i = 0; i < calls.length; i += 5) calls.sublist(i, i + 5),
      ];
    }

    test('goes out on its own id and channel, beside the morning message',
        () async {
      final scheduler = schedulerWith(_FakeDataSource(messages: activePool))
        ..reviewPlanner = (at) => at.day == pinnedNow.day ? reviewLine : null;

      final result = await lay(scheduler);

      final calls = captured();
      final today = calls.where((c) => c[0] == base).single;
      expect(today[1], 'مراجعة قصيرة');
      expect(today[4], 'review:16');
      expect((today[3]! as NotificationDetails).android?.channelId,
          'memo_reviews');

      // The morning message is still there, with its own words.
      final morning = calls.where((c) => c[0] == 0).single;
      expect(morning[1], 'رسالة الصباح');
      expect((morning[3]! as NotificationDetails).android?.channelId,
          'daily_reminders');

      expect(result.scheduledCount, 29);
    });

    test('is asked about the moment it fires, every day of the window',
        () async {
      final asked = <DateTime>[];
      final scheduler = schedulerWith(_FakeDataSource(messages: activePool))
        ..reviewPlanner = (at) {
          asked.add(at);
          return reviewLine;
        };

      await lay(scheduler);

      expect(asked, hasLength(14));
      expect(asked.first, DateTime(2026, 9, 21, 23));
      expect(asked.last, DateTime(2026, 10, 4, 23));
      expect(captured().where((c) => c[0]! as int >= base), hasLength(14));
    });

    test('does not need the morning or evening reminder to be on', () async {
      final scheduler = schedulerWith(_FakeDataSource(messages: activePool))
        ..reviewPlanner = (at) => reviewLine;

      final result = await scheduler.reschedule(
        morningEnabled: false,
        morningTime: const TimeOfDay(hour: 23, minute: 50),
        eveningEnabled: false,
        eveningTime: const TimeOfDay(hour: 23, minute: 55),
        reviewEnabled: true,
        reviewTime: const TimeOfDay(hour: 23, minute: 0),
      );

      expect(result.scheduledCount, 14);
      expect(captured().every((c) => c[0]! as int >= base), isTrue);
    });

    test('switched off, nothing is laid and the queued ones come out',
        () async {
      final asked = <DateTime>[];
      final scheduler = schedulerWith(_FakeDataSource(messages: activePool))
        ..reviewPlanner = (at) {
          asked.add(at);
          return reviewLine;
        };

      await lay(scheduler, reviewEnabled: false);

      expect(asked, isEmpty);
      expect(captured().where((c) => c[0]! as int >= base), isEmpty);
      for (var offset = 0; offset < 14; offset++) {
        verify(() => plugin.cancel(base + offset, tag: any(named: 'tag')))
            .called(1);
      }
    });

    test('done today, the one already shown is taken out of the shade',
        () async {
      // 09:00 has passed at the pinned 10:30, and nothing is queued: today's
      // review was delivered. With nothing due any more it comes out.
      final scheduler = schedulerWith(_FakeDataSource(messages: activePool))
        ..reviewPlanner = (at) => null;

      await lay(scheduler, reviewTime: const TimeOfDay(hour: 9, minute: 0));

      verify(() => plugin.cancel(base, tag: any(named: 'tag'))).called(1);
    });

    test('still due today, the one already shown stays', () async {
      final scheduler = schedulerWith(_FakeDataSource(messages: activePool))
        ..reviewPlanner = (at) => reviewLine;

      await lay(scheduler, reviewTime: const TimeOfDay(hour: 9, minute: 0));

      verifyNever(() => plugin.cancel(base, tag: any(named: 'tag')));
      // Tomorrow's is laid as usual.
      expect(captured().where((c) => c[0] == base + 1), hasLength(1));
    });

    test('a delivered daily message is still left alone', () async {
      final scheduler = schedulerWith(_FakeDataSource(messages: activePool))
        ..reviewPlanner = (at) => null;

      await scheduler.reschedule(
        morningEnabled: true,
        morningTime: const TimeOfDay(hour: 8, minute: 0),
        eveningEnabled: false,
        eveningTime: const TimeOfDay(hour: 20, minute: 0),
        reviewEnabled: true,
        // The review time is the default, 09:00: past at the pinned 10:30.
      );

      verifyNever(() => plugin.cancel(0, tag: any(named: 'tag')));
    });
  });

  group('asking for permission', () {
    Future<void> lay(NotificationScheduler scheduler) => scheduler.reschedule(
          morningEnabled: true,
          morningTime: const TimeOfDay(hour: 23, minute: 59),
          eveningEnabled: true,
          eveningTime: const TimeOfDay(hour: 20, minute: 0),
        );

    test('laying out the window never puts up the system dialog', () async {
      await lay(schedulerWith(_FakeDataSource(messages: activePool)));

      verifyNever(() => androidPlugin.requestNotificationsPermission());
    });

    test('askOnce asks a reader who has not answered, a single time', () async {
      when(() => androidPlugin.areNotificationsEnabled())
          .thenAnswer((_) async => false);
      final scheduler = schedulerWith(_FakeDataSource(messages: activePool));

      await scheduler.askOnce();
      await scheduler.askOnce();

      verify(() => androidPlugin.requestNotificationsPermission()).called(1);
    });

    test('askOnce stays quiet when the permission is already held', () async {
      await schedulerWith(_FakeDataSource(messages: activePool)).askOnce();

      verifyNever(() => androidPlugin.requestNotificationsPermission());
    });

    test('askOnce survives a platform that throws', () async {
      when(() => androidPlugin.areNotificationsEnabled())
          .thenThrow(Exception('OEM build'));

      await expectLater(
        schedulerWith(_FakeDataSource(messages: activePool)).askOnce(),
        completes,
      );
    });
  });

  group('offering reminders at the start', () {
    void notAllowedYet() => when(() => androidPlugin.areNotificationsEnabled())
        .thenAnswer((_) async => false);

    test('a new reader is offered them once', () async {
      notAllowedYet();
      final scheduler = schedulerWith(_FakeDataSource());

      expect(await scheduler.claimReminderOffer(), isTrue);
      expect(await scheduler.claimReminderOffer(), isFalse);
    });

    test('making the offer shows nothing from the system', () async {
      notAllowedYet();

      await schedulerWith(_FakeDataSource()).claimReminderOffer();

      verifyNever(() => androidPlugin.requestNotificationsPermission());
    });

    test('a reader who is already allowed is not offered them', () async {
      expect(
        await schedulerWith(_FakeDataSource()).claimReminderOffer(),
        isFalse,
      );
    });

    test('a reader who was already asked is not offered them', () async {
      notAllowedYet();
      final scheduler = schedulerWith(_FakeDataSource());
      await scheduler.askOnce();

      expect(await scheduler.claimReminderOffer(), isFalse);
    });

    test('yes goes straight on to the system dialog, once', () async {
      notAllowedYet();
      final scheduler = schedulerWith(_FakeDataSource());
      await scheduler.claimReminderOffer();

      await scheduler.acceptReminderOffer();
      await scheduler.askOnce();

      verify(() => androidPlugin.requestNotificationsPermission()).called(1);
    });

    test('no keeps the real question for after the first reading', () async {
      notAllowedYet();
      final scheduler = schedulerWith(_FakeDataSource());
      await scheduler.claimReminderOffer();

      await scheduler.askOnce();

      verify(() => androidPlugin.requestNotificationsPermission()).called(1);
    });

    test('a platform that throws skips the offer', () async {
      when(() => androidPlugin.areNotificationsEnabled())
          .thenThrow(Exception('OEM build'));

      expect(
        await schedulerWith(_FakeDataSource()).claimReminderOffer(),
        isFalse,
      );
    });

    Future<void> openOffer(
      WidgetTester tester, {
      bool offered = true,
      VoidCallback? onAccept,
    }) async {
      tester.view.physicalSize = const Size(1080, 2340);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => offerReminders(
                context,
                claim: () async => offered,
                accept: () async => onAccept?.call(),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
    }

    testWidgets('the sheet asks in the app\'s own words', (tester) async {
      await openOffer(tester);

      expect(find.text('نذكّرك بحديث كل يوم؟'), findsOneWidget);
      expect(find.text('نعم، ذكّرني'), findsOneWidget);
      expect(find.text('ليس الآن'), findsOneWidget);
    });

    testWidgets('nothing appears when there is nothing to offer',
        (tester) async {
      await openOffer(tester, offered: false);

      expect(find.text('نذكّرك بحديث كل يوم؟'), findsNothing);
    });

    testWidgets('yes accepts', (tester) async {
      var accepted = false;
      await openOffer(tester, onAccept: () => accepted = true);

      await tester.tap(find.text('نعم، ذكّرني'));
      await tester.pumpAndSettle();

      expect(accepted, isTrue);
    });

    testWidgets('no does not', (tester) async {
      var accepted = false;
      await openOffer(tester, onAccept: () => accepted = true);

      await tester.tap(find.text('ليس الآن'));
      await tester.pumpAndSettle();

      expect(accepted, isFalse);
      expect(find.text('نذكّرك بحديث كل يوم؟'), findsNothing);
    });
  });

  group('tapping a reminder', () {
    void launchedWith(String? payload) {
      when(() => plugin.getNotificationAppLaunchDetails()).thenAnswer(
        (_) async => NotificationAppLaunchDetails(
          payload != null,
          notificationResponse: payload == null
              ? null
              : NotificationResponse(
                  notificationResponseType:
                      NotificationResponseType.selectedNotification,
                  payload: payload,
                ),
        ),
      );
    }

    test('a cold start from a hadith reminder opens that hadith', () async {
      launchedWith('hadith:16');
      final scheduler = schedulerWith(_FakeDataSource());

      expect(await scheduler.launchedHadith(), 16);
      expect(await scheduler.wasLaunchedByNotification(), isFalse,
          reason: 'it must not also count as opening today\'s message');
    });

    test('a cold start from a pool reminder still opens today\'s message',
        () async {
      launchedWith('some-message-id');
      final scheduler = schedulerWith(_FakeDataSource());

      expect(await scheduler.launchedHadith(), isNull);
      expect(await scheduler.wasLaunchedByNotification(), isTrue);
    });

    test('an ordinary launch opens nothing', () async {
      launchedWith(null);

      expect(await schedulerWith(_FakeDataSource()).launchedHadith(), isNull);
    });

    Future<void Function(NotificationResponse)> tapHandler() async {
      await schedulerWith(_FakeDataSource(messages: activePool)).pendingCount();
      final captured = verify(() => plugin.initialize(
            any(),
            onDidReceiveNotificationResponse:
                captureAny(named: 'onDidReceiveNotificationResponse'),
          )).captured;
      return captured.last as void Function(NotificationResponse);
    }

    NotificationResponse tap(String payload) => NotificationResponse(
          notificationResponseType:
              NotificationResponseType.selectedNotification,
          payload: payload,
        );

    test('a live tap on a hadith reminder names the hadith, every time',
        () async {
      final onTap = await tapHandler();
      final numbers = <int?>[];
      void listener() =>
          numbers.add(NotificationScheduler.hadithTapped.value?.number);
      NotificationScheduler.hadithTapped.addListener(listener);
      addTearDown(
        () => NotificationScheduler.hadithTapped.removeListener(listener),
      );

      onTap(tap('hadith:16'));
      onTap(tap('hadith:16'));

      expect(numbers, [16, 16]);
    });

    test('a live tap on a pool reminder opens today\'s message', () async {
      final onTap = await tapHandler();
      final before = NotificationScheduler.notificationTapped.value;

      onTap(tap('some-message-id'));

      expect(NotificationScheduler.notificationTapped.value, before + 1);
    });

    test('a cold start from the Friday harvest opens the journey only',
        () async {
      launchedWith(harvestPayload);
      final scheduler = schedulerWith(_FakeDataSource());

      expect(await scheduler.wasLaunchedByHarvest(), isTrue);
      expect(await scheduler.wasLaunchedByNotification(), isFalse,
          reason: 'it must not also open today\'s message');
      expect(await scheduler.launchedHadith(), isNull);
    });

    test('other launches are not the harvest', () async {
      launchedWith('hadith:16');
      expect(await schedulerWith(_FakeDataSource()).wasLaunchedByHarvest(),
          isFalse);
    });

    test('a cold start from a review reminder opens that review only',
        () async {
      launchedWith(reviewPayload(13));
      final scheduler = schedulerWith(_FakeDataSource());

      expect(await scheduler.launchedReview(), 13);
      expect(await scheduler.launchedHadith(), isNull);
      expect(await scheduler.wasLaunchedByNotification(), isFalse,
          reason: 'it must not also open today\'s message');
    });

    test('a live tap on a review reminder names the review', () async {
      final onTap = await tapHandler();
      final message = NotificationScheduler.notificationTapped.value;

      onTap(tap(reviewPayload(13)));

      final tapped = NotificationScheduler.hadithTapped.value!;
      expect(tapped.number, 13);
      expect(tapped.review, isTrue);
      expect(NotificationScheduler.notificationTapped.value, message);
    });

    test('a live tap on the harvest opens the journey, not a message',
        () async {
      final onTap = await tapHandler();
      final harvest = NotificationScheduler.harvestTapped.value;
      final message = NotificationScheduler.notificationTapped.value;

      onTap(tap(harvestPayload));

      expect(NotificationScheduler.harvestTapped.value, harvest + 1);
      expect(NotificationScheduler.notificationTapped.value, message);
    });
  });

  group('NotificationScheduler.requestPermission', () {
    test('requests the notification permission, and never the exact-alarm one',
        () async {
      final scheduler = schedulerWith(_FakeDataSource(messages: activePool));

      final granted = await scheduler.requestPermission();

      expect(granted, isTrue);
      verify(() => androidPlugin.requestNotificationsPermission()).called(1);
      // The app no longer declares SCHEDULE_EXACT_ALARM — Google Play
      // restricts it to alarm-clock/timer/calendar apps, and asking for a
      // permission the manifest doesn't declare is exactly what a policy
      // review looks for. Scheduling still checks
      // canScheduleExactNotifications() and falls back to inexact, which is
      // covered by the reschedule tests above.
      verifyNever(() => androidPlugin.requestExactAlarmsPermission());
    });

    test('reports ungranted when the notification permission is denied',
        () async {
      when(() => androidPlugin.requestNotificationsPermission())
          .thenAnswer((_) async => false);
      final scheduler = schedulerWith(_FakeDataSource(messages: activePool));

      expect(await scheduler.requestPermission(), isFalse);
    });
  });

  // ---- Bug 6 -------------------------------------------------------------
  group('iOS initialization settings', () {
    test(
        'never requests notification permission from initialize() — on iOS '
        'that fires the system prompt on the first frame of Home, before a '
        'new reader has seen anything', () {
      const settings = NotificationScheduler.darwinInitSettings;

      expect(settings.requestAlertPermission, isFalse);
      expect(settings.requestSoundPermission, isFalse);
      expect(settings.requestBadgePermission, isFalse);
    });
  });
}
