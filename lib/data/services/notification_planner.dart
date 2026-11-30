/// Decides what each reminder says, from what the reader has actually done.
///
/// Reading needs the app open, and every open rebuilds the schedule. So a
/// future slot only has to be written for the case where the reader does not
/// come back: if they do, it gets replaced. That single idea is what gives
/// personal reminders with no server, and they work offline.
///
/// Pure Dart, so every state can be tested without a device.
library;

import '../journey/journey_copy.dart';
import '../journey/journey_engine.dart';
import '../journey/journey_models.dart';
import '../journey/journey_points.dart';
import '../journey/memorization.dart';
import '../notifications/notification_catalog.dart';
import '../notifications/notification_texts.dart';

/// The day's two reminders.
enum ReminderSlot { morning, evening }

/// A reminder with words of its own. Null from [planReminder] means the slot
/// keeps its message from the shared pool.
class PlannedReminder {
  const PlannedReminder({
    required this.title,
    required this.body,
    required this.payload,
  });

  final String title;
  final String body;

  /// Where a tap leads — see [hadithPayload].
  final String payload;
}

/// What the planner needs to know about the reader.
class ReminderFacts {
  const ReminderFacts({
    required this.signedIn,
    required this.data,
    required this.hadithTitle,
    required this.hadithMinutes,
    this.today,
    this.texts = NotificationTexts.defaults,
  });

  /// A guest always gets the pool: their reading stays on one phone, and a
  /// shared phone must not put someone's progress on the lock screen.
  final bool signedIn;
  final JourneyData data;
  final String? Function(int number) hadithTitle;
  final int Function(int number) hadithMinutes;

  /// The reading day the plan is made on, which a review long overdue is
  /// treated as due on (see [planReviewReminder]). Null leaves every review
  /// on its own date.
  final String? today;

  /// What each reminder says, and which are switched off, as the dashboard
  /// last set them. A switched-off line leaves its slot as if it were not
  /// there: the next line that fits, or the pool.
  final NotificationTexts texts;
}

const _hadithPrefix = 'hadith:';

/// The payload of the Friday harvest, which opens the journey tab.
const harvestPayload = 'harvest';

const _reviewPrefix = 'review:';

/// The payload of a reminder that opens the review of hadith [number].
String reviewPayload(int number) => '$_reviewPrefix$number';

/// The hadith whose review [payload] opens, or null.
int? reviewOfPayload(String? payload) {
  if (payload == null || !payload.startsWith(_reviewPrefix)) return null;
  return int.tryParse(payload.substring(_reviewPrefix.length));
}

/// The payload of a reminder that opens hadith [number].
String hadithPayload(int number) => '$_hadithPrefix$number';

/// The hadith [payload] opens, or null for a reminder that opens today's
/// message. A pool message's payload is its document id, which never starts
/// with this prefix.
int? hadithOfPayload(String? payload) {
  if (payload == null || !payload.startsWith(_hadithPrefix)) return null;
  return int.tryParse(payload.substring(_hadithPrefix.length));
}

/// How long a reader can be gone before the reminders stop mentioning their
/// reading. Past this it is pressure, not an invitation.
const kGentleAwayDays = 7;

/// The latest day with a reading, up to and including [day].
String? _lastPresent(JourneyData data, String day) {
  String? last;
  for (final entry in data.days.entries) {
    if (!entry.value.isPresent || entry.key.compareTo(day) > 0) continue;
    if (last == null || entry.key.compareTo(last) > 0) last = entry.key;
  }
  return last;
}

/// Whole days with no reading between the last reading and [day]. Zero when
/// the reader read yesterday, which makes today an ordinary day.
int _missedBefore(String lastPresent, String day) {
  var missed = 0;
  for (var next = dayKeyPlus(lastPresent, 1);
      next.compareTo(day) < 0;
      next = dayKeyPlus(next, 1)) {
    missed++;
  }
  return missed;
}

PlannedReminder? _forHadith(
  ReminderFacts facts,
  String day,
  String key,
  JourneyMessage Function(String title, int number) message,
) {
  if (!facts.texts.isEnabled(key)) return null;
  final number = nextHadith(facts.data, day);
  if (number == null) return null;
  final title = facts.hadithTitle(number);
  if (title == null) return null;
  final words = message(title, number);
  return PlannedReminder(
    title: words.title,
    body: words.body,
    payload: hadithPayload(number),
  );
}

/// What the [slot] reminder firing at [at] should say, or null for the pool.
///
/// Four situations: an ordinary day, a streak worth keeping, a short absence,
/// and a long one, which goes quiet about progress altogether.
PlannedReminder? planReminder(
  ReminderFacts facts, {
  required DateTime at,
  required ReminderSlot slot,
}) {
  if (!facts.signedIn) return null;
  final data = facts.data;
  final day = journeyDayKey(at);

  // Today already counts, so there is nothing to ask for.
  if (data.days[day]?.isPresent ?? false) return null;

  final last = _lastPresent(data, day);
  if (last == null) return null;
  final missed = _missedBefore(last, day);

  // Friday morning sums up the week, if there is a week to sum up. Fridays
  // ahead are planned from what is known now, so a reader who stops before
  // one gets the ordinary lines instead of an empty harvest, and so does a
  // Friday whose harvest the dashboard has switched off.
  if (slot == ReminderSlot.morning &&
      _isFriday(day) &&
      missed <= kGentleAwayDays) {
    final harvest = harvestFor(data, day);
    final key = JourneyCopy.harvestKey(harvest.lastWeekMinutes);
    if (harvest.days > 0 && facts.texts.isEnabled(key)) {
      final words = JourneyCopy.harvest(
        days: harvest.days,
        minutes: harvest.minutes,
        lastWeekMinutes: harvest.lastWeekMinutes,
        texts: facts.texts,
      );
      return PlannedReminder(
        title: words.title,
        body: words.body,
        payload: harvestPayload,
      );
    }
  }

  if (missed == 0) {
    // Reviews are not asked for here: they have a reminder of their own, see
    // [planReviewReminder]. Taking this slot used to cost the reader their
    // morning message, and tied every review to the state of their streak.
    return switch (slot) {
      ReminderSlot.morning => _forHadith(
          facts,
          day,
          NotificationKeys.readingToday,
          (title, number) => JourneyCopy.todaysHadith(
            title,
            facts.hadithMinutes(number),
            facts.texts,
          ),
        ),
      ReminderSlot.evening => _eveningStreak(facts, day),
    };
  }

  if (slot == ReminderSlot.evening || missed > kGentleAwayDays) return null;
  if (missed != 1 && missed != 3 && missed != kGentleAwayDays) return null;

  final streak = computeStreak(data.days, day);
  if (missed == 1 && streak.current > 0) {
    return _forHadith(
      facts,
      day,
      NotificationKeys.readingGrace,
      (_, __) => JourneyCopy.graceUsed(facts.texts),
    );
  }
  return _forHadith(
    facts,
    day,
    NotificationKeys.readingPlaceKept,
    (title, _) => JourneyCopy.placeKept(title, facts.texts),
  );
}

/// What the review reminder firing at [at] should say, or null when no
/// review calls for one that day.
///
/// Its own reminder, apart from the morning and evening ones, so it needs
/// nothing else to be true: not a reading the day before, not a day without
/// one, not a weekday other than Friday. Review dates are known well in
/// advance, so every day in the window can be planned now, and a reader who
/// does not open the app before a review still hears about it.
///
/// A review is mentioned on its due day and once more the day after. Past
/// that the reader knows, and the journey tab still lists it: a daily nag
/// would only turn a gentle habit into a debt.
///
/// A review already overdue when the plan is made counts as due
/// [ReminderFacts.today]: a reader back after a week hears about it today
/// and tomorrow, rather than never. Someone who stays away still hears about
/// it at most twice after their last visit.
PlannedReminder? planReviewReminder(
  ReminderFacts facts, {
  required DateTime at,
}) {
  // The same rule as the other personal reminders: what someone memorizes
  // stays off a lock screen that a shared phone shows to everyone.
  if (!facts.signedIn) return null;
  final day = journeyDayKey(at);
  final yesterday = dayKeyPlus(day, -1);
  final memo = facts.data.memo;
  final today = facts.today;

  String dueOf(int number) {
    final due = memo[number]!.due!;
    return today != null && due.compareTo(today) < 0 ? today : due;
  }

  final due = [
    for (final number in dueReviews(memo, day))
      if (dueOf(number).compareTo(yesterday) >= 0) number,
  ];
  if (due.isEmpty) return null;

  // The longest waiting first, which is the one a tap opens.
  final first = due.first;
  final title = facts.hadithTitle(first);
  final late = dueOf(first) != day;
  final texts = facts.texts;
  final single =
      late ? NotificationKeys.reviewLate : NotificationKeys.reviewDue;
  // With several due and that line switched off from the dashboard, the
  // first one is named alone. With its own line off too, nothing goes out.
  final JourneyMessage words;
  if (due.length > 1 && texts.isEnabled(NotificationKeys.reviewsDue)) {
    words = JourneyCopy.reviewsDue(title, due.length, texts);
  } else if (texts.isEnabled(single)) {
    words = late
        ? JourneyCopy.reviewLate(title, texts)
        : JourneyCopy.reviewDue(title, texts);
  } else {
    return null;
  }
  return PlannedReminder(
    title: words.title,
    body: words.body,
    payload: reviewPayload(first),
  );
}

bool _isFriday(String day) {
  final parts = day.split('-').map(int.parse).toList();
  return DateTime.utc(parts[0], parts[1], parts[2]).weekday == DateTime.friday;
}

PlannedReminder? _eveningStreak(ReminderFacts facts, String day) {
  final streak = computeStreak(facts.data.days, day).current;
  if (streak < 3) return null;
  return _forHadith(
    facts,
    day,
    NotificationKeys.readingEveningStreak,
    (_, __) => JourneyCopy.eveningStreak(streak, facts.texts),
  );
}

/// Changes exactly when a reminder's words could change, so the schedule is
/// rebuilt after a reading that matters and left alone otherwise.
String reminderPlanKey(ReminderFacts facts, String today) {
  if (!facts.signedIn) return 'guest';
  final data = facts.data;
  return [
    today,
    _lastPresent(data, today) ?? '-',
    nextHadith(data, today) ?? '-',
    computeStreak(data.days, today).current,
    // When each review falls, which decides the review reminders.
    [
      for (final entry in data.memo.entries)
        if (entry.value.due != null) '${entry.key}@${entry.value.due}',
    ].join(','),
  ].join('|');
}
