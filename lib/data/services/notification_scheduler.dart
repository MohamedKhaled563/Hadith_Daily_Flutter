import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/data/latest.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;

import '../models/insight.dart';
import '../notifications/notification_catalog.dart';
import '../notifications/notification_texts_store.dart';
import 'notification_data_source.dart';
import 'notification_planner.dart';
import 'notification_pool_version.dart';
import 'notification_schedule.dart';

/// Outcome of a [NotificationScheduler.reschedule] call — lets callers (and
/// tests) tell "nothing to schedule" apart from "tried and failed", which
/// the previous fire-and-forget version couldn't distinguish.
@immutable
class NotificationScheduleResult {
  const NotificationScheduleResult({
    required this.scheduledCount,
    required this.usedExactAlarms,
    this.permissionGranted = true,
    this.superseded = false,
    this.error,
  });

  final int scheduledCount;
  final bool usedExactAlarms;

  /// Whether the OS will actually display any of what was just scheduled.
  /// Without this a denied POST_NOTIFICATIONS grant still reports a healthy
  /// `scheduledCount: 28, succeeded: true` — 28 notifications the OS drops
  /// on the floor, with nothing anywhere in the app able to tell.
  final bool permissionGranted;

  /// Whether a newer [NotificationScheduler.reschedule] started while this
  /// one was still in flight, so this run deliberately stopped rather than
  /// writing its now-stale settings over the newer ones.
  final bool superseded;

  final Object? error;

  bool get succeeded => error == null;
}

/// A reminder tap that opens hadith [number], or its review when [review].
/// A new object per tap, so tapping the same reminder twice still notifies.
class HadithReminderTap {
  HadithReminderTap(this.number, {this.review = false});
  final int number;
  final bool review;
}

/// Schedules the morning/evening reminder notifications from
/// notificationMessages — entirely on-device, no server push (Spark plan,
/// see the roadmap). Each device seeds its own `Random` once (persisted
/// locally) and mixes that seed with the date, so the same device always
/// picks the same message for a given future date (stable across repeated
/// rescheduling) while different devices likely diverge — acceptable
/// per-device personalisation that still needs no server component.
///
/// On top of that, an admin can pin a message to a given day's morning or
/// evening from the dashboard calendar (`settings/notificationSchedule`, see
/// notification_schedule.dart). A pinned slot goes out to every device as
/// chosen; only the unpinned ones are drawn at random — see
/// [pickDayMessages]. This replaced a dashboard-wide 'manual' mode
/// (`settings/notificationMode`) that walked the whole pool in `order`.
///
/// Notifications are scheduled `_daysAhead` days out at a time and
/// refreshed on every app start (and whenever the reminder settings
/// change), which is what keeps the rolling window populated without any
/// background execution beyond what the OS already does for a scheduled
/// local notification.
///
/// On Android 12+ an *inexact* alarm is not delivered at its requested time
/// — the OS batches it into a maintenance window that can be minutes to
/// hours later depending on the app's standby bucket. [reschedule] uses
/// `exactAllowWhileIdle` where the platform reports exact alarms are
/// available and `inexactAllowWhileIdle` otherwise.
///
/// The app does NOT declare SCHEDULE_EXACT_ALARM: Google Play restricts that
/// permission to alarm-clock/timer/calendar apps, so declaring it invites a
/// policy rejection. In practice that means the inexact path is the one
/// taken on Android 12+, which is what a reader on a device that declined
/// the grant was already getting.
class NotificationScheduler {
  NotificationScheduler._internal({
    FlutterLocalNotificationsPlugin? plugin,
    NotificationDataSource? dataSource,
    NotificationTextsStore? texts,
    DateTime Function()? clock,
  })  : _plugin = plugin ?? FlutterLocalNotificationsPlugin(),
        _dataSource = dataSource ?? FirestoreNotificationDataSource(),
        _texts = texts ?? NotificationTextsStore.instance,
        _clock = clock ?? DateTime.now;

  static final NotificationScheduler instance =
      NotificationScheduler._internal();
  factory NotificationScheduler() => instance;

  /// Test-only seam: build an isolated instance with fakes instead of the
  /// real plugin/Firestore, so unit tests never touch a platform channel or
  /// a live project.
  ///
  /// [clock] pins what this instance believes "now" is. Without it every
  /// assertion about how many slots get scheduled depends on the wall clock
  /// at the moment the suite runs — "23:59 is still ahead unless it happens
  /// to execute at 23:59" — which is a test that quietly changes meaning
  /// overnight rather than one that fails honestly.
  ///
  /// [texts] defaults to the catalog's words, read from nowhere.
  @visibleForTesting
  factory NotificationScheduler.test({
    required FlutterLocalNotificationsPlugin plugin,
    required NotificationDataSource dataSource,
    NotificationTextsStore? texts,
    DateTime Function()? clock,
  }) =>
      NotificationScheduler._internal(
        plugin: plugin,
        dataSource: dataSource,
        texts: texts ?? NotificationTextsStore(source: _NoTexts()),
        clock: clock,
      );

  static const _daysAhead = 14;
  static const _randomSeedKey = 'notificationScheduler.randomSeed';
  static const _cachedPoolKey = 'notificationScheduler.cachedPool';
  static const _cachedScheduleKey = 'notificationScheduler.cachedSchedule';
  static const _askedKey = 'notificationScheduler.askedForPermission';
  static const _offeredKey = 'notificationScheduler.offeredReminders';

  // Which NotificationPoolVersion the cached pool was fetched at, and when.
  // Together they decide whether it can stand in for a fresh read — see
  // _poolIsCurrent.
  static const _poolSyncedVersionKey =
      'notificationScheduler.poolSyncedVersion';
  static const _poolSyncedAtKey = 'notificationScheduler.poolSyncedAt';

  /// How old the cached pool may get before it is refetched even though the
  /// version never moved — the backstop for an edit made straight in the
  /// Firebase console, or a writer that forgot to bump.
  static const poolMaxAge = Duration(days: 7);

  /// iOS/macOS init settings, named rather than inline so a test can assert
  /// on them — see the notification suite's "iOS initialization settings"
  /// group.
  ///
  /// All three request flags are off *on purpose*. They default to true,
  /// which makes `initialize()` itself fire the iOS system permission
  /// prompt — and since initialization is lazy (first [_ensureInitialized]),
  /// that lands on the very first frame of Home on a new install, before the
  /// reader has seen a single hadith. That is exactly the ambush
  /// NotificationReliabilityTip was already changed to avoid. Asking is
  /// [requestPermission]'s job, which every caller reaches deliberately.
  static const darwinInitSettings = DarwinInitializationSettings(
    requestAlertPermission: false,
    requestSoundPermission: false,
    requestBadgePermission: false,
  );

  /// Used only when the live Firestore fetch fails *and* there's no cached
  /// pool yet — a first-ever launch with no connectivity at all, which the
  /// SharedPreferences cache alone can't help with. Reminders are meant to
  /// feel fully on-device (see the class doc), so scheduling something
  /// generic beats reporting "check your internet" for a feature the reader
  /// never associated with the network in the first place.
  static final _bundledFallbackPool = <PoolMessage>[
    for (var i = 0; i < kBundledReminderTexts.length; i++)
      PoolMessage(
          id: 'bundled-${i + 1}', text: kBundledReminderTexts[i], order: i),
  ];

  final FlutterLocalNotificationsPlugin _plugin;
  final NotificationDataSource _dataSource;

  /// What the dashboard says the reminders say. Loaded on every [reschedule],
  /// which is also what the [planner] reads them from.
  final NotificationTextsStore _texts;
  final DateTime Function() _clock;
  Future<void>? _initFuture;

  /// Gives a slot words of its own instead of a pool message, or null to keep
  /// the pool. Set once at app start, and every [reschedule] asks it, whoever
  /// called: the settings drawer re-lays the window too, and must not put the
  /// generic text back.
  PlannedReminder? Function(DateTime at, ReminderSlot slot)? planner;

  /// What the review reminder firing at a given moment says, or null when no
  /// review is due then. Set once at app start, like [planner]. Without it
  /// no review reminder is ever scheduled, and any left queued are cleared.
  PlannedReminder? Function(DateTime at)? reviewPlanner;

  /// Fires whenever the reader taps a reminder while the app is running
  /// (foreground or backgrounded) — a plain tap signal, not the tapped
  /// notification's own text: the reminder pool (`notificationMessages`) is
  /// a separate, generic set of blurbs curated only to fill the notification
  /// body, not "today's message", so tapping must not reopen that text.
  /// Listeners instead re-fetch today's actual message (DailyTipService,
  /// same source the home screen's heart button uses). Incremented rather
  /// than a bool so two taps in a row (value already `true`) still notify.
  /// A cold start from a terminated state instead goes through
  /// [wasLaunchedByNotification], which SplashScreen checks once at launch.
  static final ValueNotifier<int> notificationTapped = ValueNotifier<int>(0);

  /// [notificationTapped]'s counterpart for a "your message was approved"
  /// notification, kept apart because a reader tapping that one wants their
  /// own submissions, not today's message. A cold start instead goes through
  /// [wasLaunchedBySubmissionApproval].
  static final ValueNotifier<int> submissionApprovalTapped =
      ValueNotifier<int>(0);

  /// A reminder about a hadith was tapped while the app was running. A cold
  /// start instead goes through [launchedHadith].
  static final ValueNotifier<HadithReminderTap?> hadithTapped =
      ValueNotifier<HadithReminderTap?>(null);

  /// The Friday harvest was tapped while the app was running: open the
  /// journey. A cold start goes through [wasLaunchedByHarvest].
  static final ValueNotifier<int> harvestTapped = ValueNotifier<int>(0);

  /// How a tap tells an approval from a reminder — a reminder's payload is a
  /// `notificationMessages` doc id, which this can't be mistaken for.
  @visibleForTesting
  static const submissionApprovedPayload = 'submission-approved';

  /// Clear of the reminder window's ids (0 to `_daysAhead * 2 - 1`), so the
  /// rolling [reschedule] can never cancel it out of the shade. One fixed id:
  /// a later approval replaces an earlier one rather than stacking up.
  @visibleForTesting
  static const submissionApprovedId = 1000;

  /// The review reminders' ids: one per day of the window, this plus the
  /// day's offset. Clear of the daily slots and of [submissionApprovedId],
  /// so laying one never cancels the other.
  @visibleForTesting
  static const reviewIdBase = 2000;

  /// The review reminder's time until the reader picks one: after the
  /// morning message rather than on top of it.
  static const defaultReviewTime = TimeOfDay(hour: 9, minute: 0);

  static void _onNotificationResponse(NotificationResponse response) {
    if (response.payload == submissionApprovedPayload) {
      submissionApprovalTapped.value++;
      return;
    }
    final hadith = hadithOfPayload(response.payload);
    if (hadith != null) {
      hadithTapped.value = HadithReminderTap(hadith);
      return;
    }
    final review = reviewOfPayload(response.payload);
    if (review != null) {
      hadithTapped.value = HadithReminderTap(review, review: true);
      return;
    }
    if (response.payload == harvestPayload) {
      harvestTapped.value++;
      return;
    }
    notificationTapped.value++;
  }

  // requestPermission() and reschedule() can both fire in close succession
  // (e.g. toggling a reminder switch right after app start) — without
  // memoising the in-flight Future, each call would race to invoke
  // _plugin.initialize() a second time on the same platform channel. If
  // init fails, drop the cached Future so the next call retries instead of
  // replaying the same failure forever.
  Future<void> _ensureInitialized() {
    final future = _initFuture ??= _doInitialize();
    future.catchError((_) => _initFuture = null);
    return future;
  }

  Future<void> _doInitialize() async {
    // Deliberately NOT using flutter_timezone + tz.setLocalLocation(named
    // IANA zone) here — see reschedule()'s doc comment for why: the
    // `timezone` package's bundled DST rules for a volatile zone
    // (Africa/Cairo, for the reader who reported this) can disagree with
    // the phone's own current offset, and flutter_local_notifications'
    // Android side re-derives the alarm time from a TZDateTime's *wall-clock
    // digits* — which inherit whatever offset the named zone's (possibly
    // wrong) rule assigns — rather than from its underlying instant. Only
    // tz_data.initializeTimeZones() is needed here; _deviceLocation() below
    // builds a location from the OS's own reported offset instead.
    tz_data.initializeTimeZones();

    // A dedicated white-silhouette drawable, not @mipmap/ic_launcher: that's
    // the full-color adaptive launcher icon, and Android's notification
    // shade either renders it as a blank white/gray block or forces its own
    // fallback glyph instead — see drawable/ic_stat_notify.xml.
    const androidInit =
        AndroidInitializationSettings('@drawable/ic_stat_notify');
    await _plugin.initialize(
      const InitializationSettings(
        android: androidInit,
        iOS: darwinInitSettings,
      ),
      onDidReceiveNotificationResponse: _onNotificationResponse,
    );
  }

  /// Whether the app was launched by tapping a reminder while fully
  /// terminated, checked once at startup since a cold start never fires
  /// [_onNotificationResponse]. Safe to call before [_ensureInitialized]:
  /// this reads native launch state directly, no plugin init required.
  ///
  /// False for an approval notification, which opens the reader's submissions,
  /// and for a reminder about a hadith, which opens that hadith. Neither counts
  /// as having opened today's message.
  Future<bool> wasLaunchedByNotification() async {
    final details = await _plugin.getNotificationAppLaunchDetails();
    if (!(details?.didNotificationLaunchApp ?? false)) return false;
    final payload = details?.notificationResponse?.payload;
    return payload != submissionApprovedPayload &&
        payload != harvestPayload &&
        hadithOfPayload(payload) == null &&
        reviewOfPayload(payload) == null;
  }

  /// The hadith whose review to open, when the app was launched by tapping
  /// a review reminder while fully terminated.
  Future<int?> launchedReview() async {
    final details = await _plugin.getNotificationAppLaunchDetails();
    if (!(details?.didNotificationLaunchApp ?? false)) return null;
    return reviewOfPayload(details?.notificationResponse?.payload);
  }

  /// Whether the app was launched by tapping the Friday harvest.
  Future<bool> wasLaunchedByHarvest() async {
    final details = await _plugin.getNotificationAppLaunchDetails();
    if (!(details?.didNotificationLaunchApp ?? false)) return false;
    return details?.notificationResponse?.payload == harvestPayload;
  }

  /// The hadith to open, when the app was launched by tapping a reminder about
  /// one while fully terminated — the cold-start half of [hadithTapped].
  Future<int?> launchedHadith() async {
    final details = await _plugin.getNotificationAppLaunchDetails();
    if (!(details?.didNotificationLaunchApp ?? false)) return null;
    return hadithOfPayload(details?.notificationResponse?.payload);
  }

  /// Whether the app was launched by tapping an approval notification while
  /// fully terminated — the cold-start half of [submissionApprovalTapped].
  Future<bool> wasLaunchedBySubmissionApproval() async {
    final details = await _plugin.getNotificationAppLaunchDetails();
    if (!(details?.didNotificationLaunchApp ?? false)) return false;
    return details?.notificationResponse?.payload == submissionApprovedPayload;
  }

  AndroidFlutterLocalNotificationsPlugin? get _android =>
      _plugin.resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin>();

  /// Android 13+/iOS need an explicit runtime grant before any notification
  /// can show — call this once, e.g. the first time a reminder is enabled.
  /// Returns whether the notification permission was granted.
  ///
  /// This used to also call `requestExactAlarmsPermission()`. It no longer
  /// does: the app does not declare SCHEDULE_EXACT_ALARM (see the class doc
  /// and AndroidManifest.xml), so that request had nothing to grant, and
  /// asking for a permission the manifest doesn't declare is exactly the
  /// signal a Play policy review looks for.
  Future<bool> requestPermission() async {
    await _ensureInitialized();
    final android = _android;
    if (android != null) {
      return await android.requestNotificationsPermission() ?? false;
    }
    final ios = _plugin.resolvePlatformSpecificImplementation<
        IOSFlutterLocalNotificationsPlugin>();
    if (ios != null) {
      return await ios.requestPermissions(
              alert: true, badge: true, sound: true) ??
          false;
    }
    return true;
  }

  /// Whether the OS will show what gets scheduled, without asking the reader.
  /// Scheduling never prompts: the question belongs to [acceptReminderOffer]
  /// and [askOnce], which come at moments the reader can make sense of it.
  Future<bool> hasPermission() async {
    await _ensureInitialized();
    final android = _android;
    if (android != null) {
      return await android.areNotificationsEnabled() ?? false;
    }
    final ios = _plugin.resolvePlatformSpecificImplementation<
        IOSFlutterLocalNotificationsPlugin>();
    if (ios != null) {
      return (await ios.checkPermissions())?.isEnabled ?? false;
    }
    return true;
  }

  /// Asks for the notification permission if it has not been asked here
  /// before and is not already held. Never throws.
  Future<void> askOnce() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getBool(_askedKey) ?? false) return;
      await prefs.setBool(_askedKey, true);
      if (await hasPermission()) return;
      await requestPermission();
    } catch (error) {
      debugPrint('NotificationScheduler.askOnce failed: $error');
    }
  }

  /// Whether a new reader should see the app's own offer of reminders. True
  /// once at most, and only for someone the OS would otherwise keep silent.
  /// Never throws: a platform that cannot answer simply skips the offer.
  Future<bool> claimReminderOffer() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getBool(_offeredKey) ?? false) return false;
      if (prefs.getBool(_askedKey) ?? false) return false;
      await prefs.setBool(_offeredKey, true);
      return !await hasPermission();
    } catch (error) {
      debugPrint('NotificationScheduler.claimReminderOffer failed: $error');
      return false;
    }
  }

  /// The reader said yes to the offer, so the system dialog follows, and
  /// [askOnce] has nothing left to do. Never throws.
  Future<void> acceptReminderOffer() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_askedKey, true);
      await requestPermission();
    } catch (error) {
      debugPrint('NotificationScheduler.acceptReminderOffer failed: $error');
    }
  }

  /// Takes everything out of the notification shade and the queue, for when
  /// the person holding the phone may have changed. [reschedule] leaves a
  /// delivered reminder alone on purpose, but one that names someone's reading
  /// must not outlive their sign-out.
  Future<void> clearAll() async {
    await _ensureInitialized();
    await _plugin.cancelAll();
  }

  /// Shows the "your message was approved" notification right away. Unlike
  /// the reminders this isn't gated on the reminder switches: it only ever
  /// fires for something the reader submitted, and has its own Android
  /// channel, so they can silence it in the OS without losing their reminders.
  Future<void> showSubmissionApproved({
    required String title,
    required String body,
  }) async {
    await _ensureInitialized();
    await _plugin.show(
      submissionApprovedId,
      title,
      body,
      const NotificationDetails(
        android: AndroidNotificationDetails(
          'submission_updates',
          'مشاركاتك',
          channelDescription: 'إشعار عند قبول رسالة أرسلتها',
          importance: Importance.high,
          priority: Priority.high,
        ),
        iOS: DarwinNotificationDetails(),
      ),
      payload: submissionApprovedPayload,
    );
  }

  /// Re-lays the future `_daysAhead`-day window from today, honouring which
  /// of the two slots are enabled and at what time. Safe to call as often as
  /// needed — e.g. on every app start and every time a reminder setting
  /// changes.
  ///
  /// Deliberately never touches a slot that has already *fired* today (see
  /// [_syncOne]): an earlier version called `_plugin.cancelAll()` up front,
  /// which on Android also dismisses whatever is *currently showing* in the
  /// notification shade, not just pending alarms — so opening the app
  /// shortly after a reminder fired (e.g. to check whether it arrived) would
  /// silently wipe it out again via this same rolling reschedule. That is
  /// what made reminders look like they fired "randomly": they fired every
  /// time, but reopening the app right after often erased the evidence.
  ///
  /// Never throws: a Firestore/plugin failure is reported through the
  /// returned [NotificationScheduleResult] instead, so a transient offline
  /// error can't silently leave the user with zero scheduled reminders and
  /// no indication why.
  Future<NotificationScheduleResult> reschedule({
    required bool morningEnabled,
    required TimeOfDay morningTime,
    required bool eveningEnabled,
    required TimeOfDay eveningTime,
    bool reviewEnabled = false,
    TimeOfDay reviewTime = defaultReviewTime,
  }) async {
    final myGeneration = ++_rescheduleGeneration;
    bool superseded() => _rescheduleGeneration != myGeneration;
    const supersededResult = NotificationScheduleResult(
      scheduledCount: 0,
      usedExactAlarms: false,
      superseded: true,
    );

    try {
      await _ensureInitialized();

      var permissionGranted = true;
      if (morningEnabled || eveningEnabled || reviewEnabled) {
        // Only reads the permission. This used to request it, which put the
        // system dialog on a new install's first screen, before the reader
        // had seen any reason to say yes. See [askOnce].
        //
        // Guarded on its own: some OEM builds throw from the underlying
        // platform call itself (rather than just returning false) — that
        // must not abort scheduling outright and get blamed on connectivity
        // by the generic catch below, when it has nothing to do with it.
        try {
          permissionGranted = await hasPermission();
        } catch (error) {
          debugPrint('NotificationScheduler.hasPermission threw: $error');
        }
      }

      final pool = await _loadPool();
      final schedule = await _loadSchedule();
      final texts = await _texts.load();
      final seed = await _deviceSeed();
      // A newer reschedule() overtook this one while it was waiting on the
      // permission prompt / Firestore / prefs above. Its settings are the
      // reader's actual latest choice, so stopping here is what keeps this
      // run's now-stale `morningEnabled`/`eveningEnabled` from being written
      // over them — see [NotificationScheduleResult.superseded].
      if (superseded()) return supersededResult;
      // Deliberately the device's own local clock, not
      // tz.TZDateTime.now(a named IANA zone): the `timezone` package's
      // bundled IANA data has repeatedly lagged Egypt's actual
      // (frequently-reversed) DST policy, which made Africa/Cairo resolve
      // up to an hour ahead of the phone's real clock — silently skipping
      // reminders that were still minutes away as "already past", and (once
      // that comparison was fixed here) still scheduling at the wrong
      // instant regardless, because flutter_local_notifications' Android
      // side re-derives the AlarmManager target from a TZDateTime's
      // wall-clock digits rather than its underlying instant, inheriting
      // whichever offset the zone's rule assigned to them. _syncOne works
      // around that by tagging the instant with _deviceLocation(now) — a
      // location built from this DateTime's own offset, with no DST rule to
      // disagree with the phone — instead of a named zone. None of this
      // depends on which real-world zone the device is in or whether its
      // clock is zone-synced or set manually: it only ever asks the OS what
      // time it is right now, which is also all the reader is looking at.
      final now = _clock();
      bool useExact;
      try {
        useExact = (await _android?.canScheduleExactNotifications()) ?? false;
      } catch (error) {
        // Some OEM builds throw here rather than just returning false/null
        // — falls back to inexact rather than failing the whole reschedule
        // over what's ultimately a "nice to have" scheduling precision.
        debugPrint('canScheduleExactNotifications threw: $error');
        useExact = false;
      }
      final scheduleMode = useExact
          ? AndroidScheduleMode.exactAllowWhileIdle
          : AndroidScheduleMode.inexactAllowWhileIdle;

      // Which ids still have an alarm queued. A pending id has by definition
      // not fired yet, which is what lets [_syncOne] tell a stale alarm it
      // must clear apart from a delivered notification it must not touch.
      // Read once per run rather than per slot — it's a platform round trip.
      final pending = await _pendingIds();
      if (superseded()) return supersededResult;

      var scheduledCount = 0;
      for (var offset = 0; offset < _daysAhead; offset++) {
        if (superseded()) return supersededResult;

        final day =
            DateTime(now.year, now.month, now.day).add(Duration(days: offset));
        // A pool this far down should never be empty (_loadPool falls back
        // to the bundled messages), but if it somehow were, indexing into it
        // would throw — and an exception here would abort the run *and* the
        // cancellation pass with it, which is the shape of the bug this
        // whole loop was moved out from behind. Cancel-only instead.
        final pins = schedule[notificationDateKey(day)];
        final picks =
            pool.isEmpty ? null : pickDayMessages(pool, day, seed, pins);
        final morning = picks?.morning;
        final evening = picks?.evening;
        // A message the dashboard pinned to this slot goes to every reader,
        // so the planner's personal line steps aside for it that day.
        final pinned = pinnedSlots(pool, pins);
        final plannedMorning = pinned.contains('morning')
            ? null
            : planner?.call(
                resolveScheduledTime(day, morningTime), ReminderSlot.morning);
        final plannedEvening = pinned.contains('evening')
            ? null
            : planner?.call(
                resolveScheduledTime(day, eveningTime), ReminderSlot.evening);

        final morningScheduled = await _syncOne(
          id: offset * 2,
          day: day,
          time: morningTime,
          enabled:
              morningEnabled && (plannedMorning != null || morning != null),
          title: plannedMorning?.title ??
              texts.title(NotificationKeys.slotMorning),
          body: plannedMorning?.body ?? displayMessageText(morning?.text ?? ''),
          payload: plannedMorning?.payload ?? morning?.id ?? '',
          details: plannedMorning != null ? progressDetails : _dailyDetails,
          now: now,
          scheduleMode: scheduleMode,
          pending: pending,
        );
        if (morningScheduled) scheduledCount++;

        final eveningScheduled = await _syncOne(
          id: offset * 2 + 1,
          day: day,
          time: eveningTime,
          enabled:
              eveningEnabled && (plannedEvening != null || evening != null),
          title: plannedEvening?.title ??
              texts.title(NotificationKeys.slotEvening),
          body: plannedEvening?.body ?? displayMessageText(evening?.text ?? ''),
          payload: plannedEvening?.payload ?? evening?.id ?? '',
          details: plannedEvening != null ? progressDetails : _dailyDetails,
          now: now,
          scheduleMode: scheduleMode,
          pending: pending,
        );
        if (eveningScheduled) scheduledCount++;

        // Walked even when switched off, so switching off takes the queued
        // ones back out.
        final review = reviewEnabled
            ? reviewPlanner?.call(resolveScheduledTime(day, reviewTime))
            : null;
        final reviewScheduled = await _syncOne(
          id: reviewIdBase + offset,
          day: day,
          time: reviewTime,
          enabled: review != null,
          title: review?.title ?? '',
          body: review?.body ?? '',
          payload: review?.payload ?? '',
          details: reviewDetails,
          now: now,
          scheduleMode: scheduleMode,
          pending: pending,
          // Today's review, once done (or switched off), has nothing left to
          // ask: take it out of the shade too, not only out of the queue.
          clearDelivered: offset == 0 && review == null,
        );
        if (reviewScheduled) scheduledCount++;
      }

      return NotificationScheduleResult(
        scheduledCount: scheduledCount,
        usedExactAlarms: useExact,
        permissionGranted: permissionGranted,
      );
    } catch (error) {
      return NotificationScheduleResult(
        scheduledCount: 0,
        usedExactAlarms: false,
        error: error,
      );
    }
  }

  /// Monotonic run counter behind [NotificationScheduleResult.superseded].
  ///
  /// `reschedule()` is called from app start (fire-and-forget) and from every
  /// settings change, with nothing serialising them. Two runs interleaving
  /// their ~56 platform calls over the same ids means the *older* one's
  /// writes can land last — re-arming reminders the reader just switched
  /// off. Rather than serialise (which would make the newer, correct run
  /// wait on the stale one), the older run notices it has been overtaken and
  /// stops.
  int _rescheduleGeneration = 0;

  Future<Set<int>> _pendingIds() async {
    try {
      final requests = await _plugin.pendingNotificationRequests();
      return requests.map((r) => r.id).toSet();
    } catch (error) {
      // Treated as "nothing pending", which preserves the old, more
      // conservative behaviour: past slots are left alone.
      debugPrint('pendingNotificationRequests threw: $error');
      return const <int>{};
    }
  }

  /// Brings a single day/slot id in line with the current settings, and
  /// reports whether it ended up scheduled.
  ///
  /// A slot whose time has already passed today *and* has nothing queued
  /// under its id is left completely alone — no cancel, no reschedule —
  /// specifically so a reminder that already fired (and may still be sitting
  /// in the notification shade) survives the next [reschedule] call instead
  /// of being wiped by it. Every other slot is cancelled first (clearing any
  /// stale alarm/shown notification for that id) and then re-scheduled only
  /// if [enabled].
  ///
  /// The "nothing queued" half of that condition is load-bearing. Skipping
  /// on time alone left a real hole: move the morning reminder from 21:00 to
  /// 07:00 at 09:00, and the new time is in the past, so this returned
  /// before cancelling — leaving the old 21:00 alarm armed to fire tonight,
  /// at a time the reader had just changed away from. A *pending* id has not
  /// fired yet, so cancelling it cannot dismiss anything from the shade;
  /// a delivered one is no longer pending, so it still stays untouched.
  ///
  /// [clearDelivered] is the one exception: a delivered notification whose
  /// reason is gone (today's review, once done) is taken out of the shade.
  Future<bool> _syncOne({
    required int id,
    required DateTime day,
    required TimeOfDay time,
    required bool enabled,
    required String title,
    required String body,
    required String payload,
    required NotificationDetails details,
    required DateTime now,
    required AndroidScheduleMode scheduleMode,
    required Set<int> pending,
    bool clearDelivered = false,
  }) async {
    final scheduled = resolveScheduledTime(day, time);
    if (isInPast(scheduled, now)) {
      if (!pending.contains(id) && !clearDelivered) return false;
      // A stale alarm from a previous, later time for this same slot, or a
      // delivered one with nothing left to say.
      await _plugin.cancel(id);
      return false;
    }

    await _plugin.cancel(id);
    if (!enabled) return false;

    // Tagged with a location built from the device's own live offset
    // (_deviceLocation), not a named IANA zone: flutter_local_notifications'
    // Android side re-derives the actual AlarmManager target from this
    // TZDateTime's *wall-clock digits*, re-interpreted through whatever
    // offset its location reports — so a named zone whose bundled DST rule
    // disagrees with the phone's real current offset (see reschedule()'s
    // doc) would still schedule at the wrong instant even though `scheduled`
    // itself is correct. A location with no DST rule to get wrong avoids
    // that regardless of the device's real-world zone, and works the same
    // way whether the OS clock is zone-synced or set manually.
    await _plugin.zonedSchedule(
      id,
      title,
      body,
      tz.TZDateTime.from(scheduled, _deviceLocation(now)),
      details,
      androidScheduleMode: scheduleMode,
      uiLocalNotificationDateInterpretation:
          UILocalNotificationDateInterpretation.absoluteTime,
      // A planned reminder's says which hadith a tap opens. A pool message's
      // is only its notificationMessages id, which nothing reads: tapping one
      // opens today's message — see notificationTapped for why.
      payload: payload,
    );
    return true;
  }

  static const _dailyDetails = NotificationDetails(
    android: AndroidNotificationDetails(
      'daily_reminders',
      'تذكيرات يومية',
      channelDescription: 'تذكير برسالة الصباح وتأمل المساء',
      importance: Importance.high,
      priority: Priority.high,
    ),
    iOS: DarwinNotificationDetails(),
  );

  /// Reviews of memorized hadiths, on a channel of their own: a reader can
  /// mute these, or the progress lines, in the OS without losing the other,
  /// and neither costs them their daily messages.
  @visibleForTesting
  static const reviewDetails = NotificationDetails(
    android: AndroidNotificationDetails(
      'memo_reviews',
      'مراجعة المحفوظ',
      channelDescription: 'تذكير حين يحين موعد مراجعة حديث حفظته',
      importance: Importance.high,
      priority: Priority.high,
    ),
    iOS: DarwinNotificationDetails(),
  );

  // Its own channel for lines about the reader's progress, so someone can
  // mute those in the OS and keep their daily messages.
  @visibleForTesting
  static const progressDetails = NotificationDetails(
    android: AndroidNotificationDetails(
      'reading_journey',
      'تقدّم القراءة',
      channelDescription: 'تذكير بحديث اليوم وبسلسلة قراءتك',
      importance: Importance.high,
      priority: Priority.high,
    ),
    iOS: DarwinNotificationDetails(),
  );

  /// The reader thinks of reminders as a fully on-device feature (see the
  /// class doc) — a scheduled alarm does live entirely on the phone — but
  /// the message *content* is admin-curated in Firestore, so refreshing it
  /// still needs a network round trip every time this runs (app start,
  /// every reminder-setting change). Rather than let a momentary offline
  /// blip fail the whole reschedule with a "check your internet" error,
  /// this falls back to the last successfully fetched pool — cached
  /// locally — so a flaky connection degrades to "today's messages might
  /// be a little stale" instead of "reminders stopped working."
  ///
  /// That same cached pool is also what makes a refresh cheap. Each message
  /// is a billed read, and this runs up to once per resume every six hours,
  /// so the collection is only read when [NotificationPoolVersion] says it
  /// changed: one doc read in place of the whole pool.
  Future<List<PoolMessage>> _loadPool() async {
    final prefs = await SharedPreferences.getInstance();
    final version = await _dataSource.loadPoolVersion();
    final cached = _cachedPool(prefs);
    if (cached != null && _poolIsCurrent(prefs, version)) return cached;

    try {
      final docs = await _dataSource.loadActiveMessages();
      final pool = buildPool(docs);
      if (pool.isNotEmpty) {
        await prefs.setString(
          _cachedPoolKey,
          jsonEncode(pool
              .map((m) => {'id': m.id, 'text': m.text, 'order': m.order})
              .toList()),
        );
        // Only a fetch made against a known version earns the stamp. Without
        // one this read may have come from Firestore's offline cache, which
        // proves nothing about how current the pool is.
        if (version != null) {
          await Future.wait([
            prefs.setInt(_poolSyncedVersionKey, version),
            prefs.setInt(_poolSyncedAtKey, _clock().millisecondsSinceEpoch),
          ]);
        }
        return pool;
      }
      // A successful fetch that came back empty (every message deactivated
      // from the dashboard, say) used to return the empty pool as-is, which
      // stopped reminders dead with `succeeded: true` and no way for anyone
      // to notice. Treated the same as a failed fetch instead: the reader's
      // reminders are theirs to switch off, not something an empty
      // collection should silently do for them.
      return cached ?? _bundledFallbackPool;
    } catch (_) {
      return cached ?? _bundledFallbackPool;
    }
  }

  /// Whether the cached pool can stand in for a fresh read.
  ///
  /// An unreadable version (offline) also settles for the cached copy: a read
  /// of the whole pool would only hit the same wall a second time.
  bool _poolIsCurrent(SharedPreferences prefs, int? version) {
    if (version == null) return true;
    final syncedAt = prefs.getInt(_poolSyncedAtKey);
    if (syncedAt == null || prefs.getInt(_poolSyncedVersionKey) != version) {
      return false;
    }
    final age = _clock().millisecondsSinceEpoch - syncedAt;
    return age >= 0 && age < poolMaxAge.inMilliseconds;
  }

  /// The dashboard's per-day pins, parsed to dateKey → slot → messageId.
  /// Cached like the pool, so an offline reschedule keeps honouring pins it
  /// already knew about instead of quietly reverting those days to random.
  Future<Map<String, Map<String, String>>> _loadSchedule() async {
    final prefs = await SharedPreferences.getInstance();
    try {
      final schedule =
          parseNotificationSchedule(await _dataSource.loadSchedule());
      await prefs.setString(_cachedScheduleKey, jsonEncode(schedule));
      return schedule;
    } catch (_) {
      try {
        return parseNotificationSchedule(
          jsonDecode(prefs.getString(_cachedScheduleKey) ?? '{}'),
        );
      } catch (error) {
        debugPrint(
            'NotificationScheduler: dropping corrupt cached schedule: $error');
        unawaited(prefs.remove(_cachedScheduleKey));
        return const {};
      }
    }
  }

  /// The last successfully fetched pool, or null when there is none to use.
  ///
  /// The decode is guarded: a truncated or otherwise corrupt cache value
  /// used to throw straight out of the `catch` that called this, past the
  /// bundled fallback entirely, and surface to the reader as
  /// "تعذّر جدولة التذكيرات: FormatException" — the exact dead end the
  /// fallback exists to prevent.
  List<PoolMessage>? _cachedPool(SharedPreferences prefs) {
    final cached = prefs.getString(_cachedPoolKey);
    if (cached == null) return null;
    try {
      final decoded = jsonDecode(cached) as List;
      final pool = decoded
          .map((e) => PoolMessage(
                id: (e as Map)['id'] as String? ?? '',
                text: e['text'] as String? ?? '',
                order: (e['order'] as num?)?.toInt() ?? 0,
              ))
          .where((m) => m.text.isNotEmpty)
          .toList();
      return pool.isEmpty ? null : pool;
    } catch (error) {
      debugPrint('NotificationScheduler: dropping corrupt cached pool: $error');
      unawaited(prefs.remove(_cachedPoolKey));
      return null;
    }
  }

  /// How many notifications are currently queued — used to confirm
  /// scheduling actually worked (tool/verify_rules.py-style manual check,
  /// no automated test harness for platform channels in this project).
  Future<int> pendingCount() async {
    await _ensureInitialized();
    return (await _plugin.pendingNotificationRequests()).length;
  }

  Future<int> _deviceSeed() async {
    final prefs = await SharedPreferences.getInstance();
    var seed = prefs.getInt(_randomSeedKey);
    if (seed == null) {
      seed = Random().nextInt(1 << 31);
      await prefs.setInt(_randomSeedKey, seed);
    }
    return seed;
  }
}

@immutable
class PoolMessage {
  const PoolMessage(
      {required this.id, required this.text, required this.order});
  final String id;
  final String text;
  final int order;
}

/// Filters out inactive/blank-text docs and sorts by `order` — pulled out
/// of the Firestore call so it can be unit tested with plain maps.
List<PoolMessage> buildPool(List<Map<String, dynamic>> docs) {
  final pool = docs
      .map((data) => PoolMessage(
            id: data['id'] as String? ?? '',
            text: (data['text'] as String?)?.trim() ?? '',
            order: (data['order'] as num?)?.toInt() ?? 0,
          ))
      .where((m) => m.text.isNotEmpty)
      .toList()
    ..sort((a, b) => a.order.compareTo(b.order));
  return pool;
}

/// A [tz.Location] with a single, permanent [tz.TimeZone] fixed at [now]'s
/// own `timeZoneOffset` — i.e. whatever the OS/Dart says the device's UTC
/// offset actually is *right now*, with no DST rule (or IANA zone
/// identity) attached at all. Building this fresh from the live device
/// clock, instead of looking up a named zone via flutter_timezone +
/// tz.getLocation(), is what makes zonedSchedule's target immune to a
/// bundled-tzdata/real-world mismatch for any zone, on Android or iOS,
/// whether the OS clock is zone-synced or set manually — see
/// [NotificationScheduler.reschedule]'s doc for the bug this replaced.
///
/// Named as a `+HH:MM`/`-HH:MM` offset string rather than an arbitrary
/// label: flutter_local_notifications' Android side re-resolves this
/// [tz.Location]'s *name* through `java.time.ZoneId.of(...)` when it builds
/// the actual AlarmManager target, so an arbitrary name (tried first, and
/// it doesn't get simpler than "local") throws `Unknown time-zone ID` and
/// silently drops the whole reschedule — `ZoneId.of` does, however, accept
/// a fixed-offset string like `"+02:00"` directly, with no IANA lookup
/// involved, which is exactly the "no DST rule to get wrong" guarantee this
/// needs.
tz.Location _deviceLocation(DateTime now) {
  final offset = now.timeZoneOffset;
  final totalMinutes = offset.inMinutes;
  final sign = totalMinutes < 0 ? '-' : '+';
  final absMinutes = totalMinutes.abs();
  final hours = (absMinutes ~/ 60).toString().padLeft(2, '0');
  final minutes = (absMinutes % 60).toString().padLeft(2, '0');
  final name = '$sign$hours:$minutes';
  return tz.Location(
    name,
    const [],
    const [],
    [tz.TimeZone(offset.inMilliseconds, isDst: false, abbreviation: name)],
  );
}

/// The exact instant a reminder for [day] at [time] should fire, as a plain
/// (device-local) [DateTime] — pulled out so tests can construct one
/// directly. Deliberately not a [tz.TZDateTime]: see [NotificationScheduler
/// .reschedule]'s doc for why local-time arithmetic here avoids the
/// `timezone` package's offset tables entirely.
DateTime resolveScheduledTime(DateTime day, TimeOfDay time) {
  return DateTime(
    day.year,
    day.month,
    day.day,
    time.hour,
    time.minute,
  );
}

/// Whether [scheduled] has already passed [now] — a reminder in this state
/// is skipped rather than fired immediately/in the past. This is the exact
/// boundary check involved when a reminder set for "one minute from now"
/// does or doesn't go out.
bool isInPast(DateTime scheduled, DateTime now) => scheduled.isBefore(now);

/// Which pool message a given calendar day resolves to on this device —
/// pulled out of the class so it can be unit tested without any
/// platform/Firestore dependency.
///
/// [slot] distinguishes the day's two reminders (0 = morning, 1 = evening).
/// Both come from one day-seeded `Random`: the morning takes the first draw,
/// and the evening draws from the *rest* of the pool, so the two never
/// repeat each other's text on the same day while the pool has more than
/// one message. (Seeding each slot separately, as this once did, let them
/// collide about half the time on a two-message pool.)
PoolMessage pickMessageForDay(
  List<PoolMessage> pool,
  DateTime day,
  int deviceSeed, {
  int slot = 0,
}) {
  final random = Random(deviceSeed ^ calendarDayNumber(day));
  final first = random.nextInt(pool.length);
  if (slot == 0 || pool.length == 1) return pool[first];
  final other = random.nextInt(pool.length - 1);
  return pool[other >= first ? other + 1 : other];
}

/// A day's two reminder bodies: whatever the dashboard pinned for [day]
/// (`pins`, slot → messageId, from notification_schedule.dart), and a random
/// pick from [pool] for each slot left unpinned.
///
/// A pin only counts while its message is in [pool] — i.e. still active. A
/// message switched off (or deleted) after being pinned falls back to a
/// random pick rather than going out anyway, which is what the dashboard's
/// on/off switch promises.
///
/// When exactly one slot is pinned, the random other slot steps to the next
/// pool entry if it happens to draw the same message, so a day never
/// repeats itself unless an admin pinned the same message twice on purpose.
({PoolMessage morning, PoolMessage evening}) pickDayMessages(
  List<PoolMessage> pool,
  DateTime day,
  int deviceSeed,
  Map<String, String>? pins,
) {
  PoolMessage? pinned(String slot) {
    final id = pins?[slot];
    if (id == null) return null;
    for (final m in pool) {
      if (m.id == id) return m;
    }
    return null;
  }

  PoolMessage nextAfter(PoolMessage m) =>
      pool[(pool.indexOf(m) + 1) % pool.length];

  final pinnedMorning = pinned('morning');
  final pinnedEvening = pinned('evening');
  var morning = pinnedMorning ?? pickMessageForDay(pool, day, deviceSeed);
  var evening =
      pinnedEvening ?? pickMessageForDay(pool, day, deviceSeed, slot: 1);

  if (pool.length > 1 && identical(morning, evening)) {
    if (pinnedEvening == null) {
      evening = nextAfter(evening);
    } else if (pinnedMorning == null) {
      morning = nextAfter(morning);
    }
  }
  return (morning: morning, evening: evening);
}

/// The slots of a day whose pin holds: pinned in `pins` to a message still
/// in [pool]. Those go to every reader as pinned, rather than giving way to
/// the planner's personal lines.
Set<String> pinnedSlots(List<PoolMessage> pool, Map<String, String>? pins) {
  if (pins == null || pins.isEmpty) return const {};
  final live = {for (final m in pool) m.id};
  return {
    for (final entry in pins.entries)
      if (live.contains(entry.value)) entry.key,
  };
}

/// [day]'s calendar date as a day number, read from its *calendar fields*
/// rather than its instant.
///
/// [NotificationScheduler.reschedule] builds each day as a local midnight,
/// whose `millisecondsSinceEpoch` lands on the previous UTC day anywhere
/// east of Greenwich. Dividing that raw value by a day — which this used to
/// do — therefore made the day number depend on the device's timezone, and
/// shifted a date's pick whenever the reader travelled. Re-anchoring the
/// same y/m/d in UTC removes the offset entirely, and makes the result
/// independent of what time of day [day] happens to carry.
int calendarDayNumber(DateTime day) =>
    DateTime.utc(day.year, day.month, day.day).millisecondsSinceEpoch ~/
    Duration.millisecondsPerDay;

/// The test seam's texts: nothing stored, so the catalog's own words.
class _NoTexts implements NotificationTextsSource {
  @override
  Future<Map<String, dynamic>?> load() async => null;
}
