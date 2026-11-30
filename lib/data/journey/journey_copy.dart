/// Every word the journey says to a reader, in one place, so a person can
/// edit them without touching any logic.
///
/// The voice is one person talking to one person: a real detail from their
/// reading, one idea, no exclamation marks and no emoji. Past verbs without
/// vowels and «نكمل» include women readers, where «واصل» would not. Religious
/// wording here needs a qualified reviewer before release. The reading
/// milestone messages are the one exception: see [JourneyCopy.milestone].
library;

import '../../core/utils/arabic_numerals.dart';
import '../notifications/notification_catalog.dart';
import '../notifications/notification_texts.dart';
import 'journey_points.dart';

class JourneyMessage {
  const JourneyMessage({required this.title, required this.body});

  final String title;
  final String body;
}

class JourneyCopy {
  const JourneyCopy._();

  /// Shown after a hadith is finished, to open the writing screen.
  static const writePrompt =
      'ما أكثر جملة بقيت معك من هذا الحديث؟ اكتبها بكلماتك، فقد تنفع غيرك.';

  static const signInReason = 'سجّل الدخول لتبقى شجرتك معك على أي جهاز.';

  /// On every poster. A Status or a Story drops the caption and its link, so
  /// the image has to say how to find the app by itself.
  static const posterFindUs = 'ابحث عن «طيّب قلبك» في متجر التطبيقات';

  static const posterInvitation = 'اقرأ معي الأربعين النووية';

  static String treeCaption(int count, String? link) {
    final progress = count == 0
        ? 'بدأت قراءة الأربعين النووية'
        : 'قرأت ${toArabicDigits(count)} من ٤٢ حديثاً من الأربعين النووية';
    return '$progress في تطبيق «طيّب قلبك»، فاقرأ معي.${_linkLine(link)}';
  }

  /// Sent beside a milestone poster: the milestone's own message, exactly as
  /// the reader saw it, and the way to the app.
  static String milestoneCaption(int milestone, String? link) {
    final message = JourneyCopy.milestone(milestone);
    return '${message.title}\n${message.body}${_linkLine(link)}';
  }

  static String _linkLine(String? link) => link == null ? '' : '\n$link';

  /// The message for [milestone] hadiths.
  ///
  /// These five are the owner's own words, kept letter for letter, emoji and
  /// exclamation marks included. The voice rules above do not apply to them,
  /// and the static checks exempt exactly these strings.
  static JourneyMessage milestone(int milestone) => switch (milestone) {
        5 => const JourneyMessage(
            title: '🌱 بداية جميلة!',
            body: 'أتممت قراءة أول خمسة أحاديث! بدأت رحلتك مع الأربعين '
                'النووية، وكل حديث تقرؤه يفتح لك باباً جديداً من الفهم '
                'والعمل. واصل رحلتك!',
          ),
        10 => const JourneyMessage(
            title: '🌿 خطواتك تصنع أثراً!',
            body: 'أتممت قراءة 10 أحاديث! عشرة أحاديث أصبحت جزءاً من رحلتك. '
                'اجعل ما تعلمته نوراً تسترشد به في حياتك، واستمر في اكتشاف '
                'المزيد.',
          ),
        20 => const JourneyMessage(
            title: '💚 وصلت إلى منتصف الرحلة!',
            body: 'أتممت قراءة 20 حديثاً من الأربعين النووية! قطعت شوطاً '
                'جميلاً، وما زالت أمامك معانٍ كثيرة تستحق أن تكتشفها '
                'وتتدبرها وتعمل بها.',
          ),
        30 => const JourneyMessage(
            title: '🌸 اقتربت من إتمام الرحلة!',
            body: 'أتممت قراءة 30 حديثا! ثلاثون خطوة في رحلتك مع هدي النبي ﷺ، '
                'ولم يتبقَّ سوى 12 حديثاً لتكمل هذه الرحلة الجميلة. واصل، '
                'فأنت تقترب!',
          ),
        _ => const JourneyMessage(
            title: '✨ أتممت الرحلة!',
            body: 'أكملت قراءة الأحاديث الاثنين والأربعين! اثنان وأربعون '
                'حديثاً، ومعانٍ كثيرة تستحق أن تصحبك في حياتك. نسأل الله أن '
                'ينفعك بما قرأت، وأن يجعلها علماً نافعاً وعملاً صالحاً.',
          ),
      };

  /// The words of notification [key] with [values] filled in. Their
  /// defaults live in notification_catalog.dart, and an admin may change
  /// them from the dashboard: pass the reader's [texts] to say what the
  /// dashboard says. Whether one goes out at all is the planner's to ask.
  static JourneyMessage _notification(
    NotificationTexts texts,
    String key, [
    Map<String, String> values = const {},
  ]) =>
      JourneyMessage(
        title: texts.title(key, values),
        body: texts.body(key, values) ?? '',
      );

  /// The morning reminder of a reader who has not read today.
  static JourneyMessage todaysHadith(
    String title,
    int minutes, [
    NotificationTexts texts = NotificationTexts.defaults,
  ]) =>
      _notification(texts, NotificationKeys.readingToday, {
        Placeholders.hadith: title,
        Placeholders.readingTime: arabicMinuteCount(minutes),
      });

  /// The evening reminder of a reader with a streak to keep.
  static JourneyMessage eveningStreak(
    int days, [
    NotificationTexts texts = NotificationTexts.defaults,
  ]) =>
      _notification(texts, NotificationKeys.readingEveningStreak, {
        Placeholders.streak: arabicDayCount(days, consecutive: true),
      });

  /// The morning after a missed day that a grace day covered.
  static JourneyMessage graceUsed([
    NotificationTexts texts = NotificationTexts.defaults,
  ]) =>
      _notification(texts, NotificationKeys.readingGrace);

  /// A reader who has been away, with no mention of what they missed.
  static JourneyMessage placeKept(
    String title, [
    NotificationTexts texts = NotificationTexts.defaults,
  ]) =>
      _notification(texts, NotificationKeys.readingPlaceKept, {
        Placeholders.hadith: title,
      });

  /// Which Friday reminder a week gets: against the last one, or on its own
  /// when there is no last week to compare with.
  static String harvestKey(int lastWeekMinutes) => lastWeekMinutes > 0
      ? NotificationKeys.harvest
      : NotificationKeys.harvestFirstWeek;

  /// The Friday morning reminder: the week so far, against the last.
  static JourneyMessage harvest({
    required int days,
    required int minutes,
    required int lastWeekMinutes,
    NotificationTexts texts = NotificationTexts.defaults,
  }) =>
      _notification(texts, harvestKey(lastWeekMinutes), {
        Placeholders.weekDays: arabicDayCount(days),
        Placeholders.weekMinutes: arabicMinuteCount(minutes),
        if (lastWeekMinutes > 0)
          Placeholders.lastWeekMinutes: arabicMinuteCount(lastWeekMinutes),
      });

  static const harvestInvitation = 'حصاد أسبوعي مع الحديث';

  static String harvestCaption(Harvest harvest, String? link) =>
      'هذا الأسبوع: حضرت ${toArabicDigits(harvest.days)} من ٧ أيام، '
      'وجمعت ${toArabicDigits(harvest.points)} نقطة مع الأربعين النووية في تطبيق '
      '«طيّب قلبك»، فاقرأ معي.${_linkLine(link)}';

  /// Sent beside the journey's harvest: the three numbers رحلتي shows for
  /// the whole journey, memorized only once there is one.
  static String journeyCaption({
    required int bestStreak,
    required int points,
    required int memorized,
    String? link,
  }) {
    final held = memorized == 0
        ? ''
        : '، وحفظت ${toArabicDigits(memorized)} من ٤٢ حديثاً';
    return 'حصادي مع الأربعين النووية حتى الآن: أفضل استمرارية '
        '${arabicDayCount(bestStreak)}، و${toArabicDigits(points)} نقطة$held، '
        'في تطبيق «طيّب قلبك»، فاقرأ معي.${_linkLine(link)}';
  }

  /// Sent beside the weekly board's poster.
  static String boardCaption(String week, String? link) =>
      'لوحة أسبوع $week في تطبيق «طيّب قلبك»: قراء يجتمعون على الأربعين '
      'النووية كل أسبوع. اقرأ معنا.${_linkLine(link)}';

  /// Memorizing. Plain about what the app can know: the reader says whether
  /// they had it, and the app keeps the dates.
  static JourneyMessage memoMilestone(int count, {required String lastTitle}) =>
      switch (count) {
        1 => JourneyMessage(
            title: 'أول حديث في حفظك',
            body: '«$lastTitle» معك الآن. نراجعه غداً، ثم تتباعد المراجعة.',
          ),
        5 => const JourneyMessage(
            title: 'خمسة أحاديث في حفظك',
            body: 'مراجعة قصيرة حين يحين موعدها تكفي لتبقى معك.',
          ),
        10 => JourneyMessage(
            title: 'عشرة أحاديث في حفظك',
            body: 'آخرها «$lastTitle». ما تكرره يبقى.',
          ),
        20 => const JourneyMessage(
            title: 'عشرون حديثاً في حفظك',
            body: 'قرابة نصف الأربعين، حديثاً بعد حديث.',
          ),
        _ => const JourneyMessage(
            title: 'حفظت الأحاديث كلها',
            body: 'اثنان وأربعون حديثاً. المراجعات تتباعد الآن حتى تثبت.',
          ),
      };

  /// A new hadith on a day one was already started (see kNewMemoPerDay).
  static const memoStartTomorrow = 'بدأت اليوم حفظ حديث جديد، فنبدأ هذا غداً.';

  /// After learning a hadith's last part, without a milestone.
  static JourneyMessage memorized(String title) => JourneyMessage(
        title: 'حفظت «$title»',
        body: 'نراجعه غداً، ثم تتباعد المراجعة شيئاً فشيئاً.',
      );

  /// After one part of a longer hadith.
  static JourneyMessage partLearned(int learned, int total) => JourneyMessage(
        title:
            'حفظت الجزء ${toArabicDigits(learned)} من ${toArabicDigits(total)}',
        body: 'نكمل الجزء التالي في جلسة أخرى، اليوم أو غداً.',
      );

  /// After a review. [days] is null once the hadith is kept.
  static String reviewed({required bool remembered, int? days}) {
    if (days == null) return 'ثبت في حفظك، ولا مراجعة له بعد اليوم.';
    final when = days == 1 ? 'غداً' : 'بعد ${arabicDayCount(days)}';
    return remembered
        ? 'تذكرته. المراجعة القادمة $when.'
        : 'لا بأس، لهذا وُضعت المراجعة. نعود إليه $when.';
  }

  /// The review reminder on the day a review is due. [title] is null when
  /// the hadith cannot be named, which still leaves something worth saying.
  static JourneyMessage reviewDue(
    String? title, [
    NotificationTexts texts = NotificationTexts.defaults,
  ]) =>
      title == null
          ? JourneyMessage(
              title: texts.title(NotificationKeys.reviewDue),
              body: 'حان موعد مراجعة حديث حفظته. دقيقة واحدة تكفي.',
            )
          : _notification(texts, NotificationKeys.reviewDue, {
              Placeholders.hadith: title,
            });

  /// The one follow-up, the day after a review that was not done. Says
  /// nothing of when it fell due, which may be longer ago than yesterday.
  static JourneyMessage reviewLate(
    String? title, [
    NotificationTexts texts = NotificationTexts.defaults,
  ]) =>
      title == null
          ? JourneyMessage(
              title: texts.title(NotificationKeys.reviewLate),
              body: 'ما زالت مراجعة حديث حفظته تنتظرك. دقيقة واحدة تكفي.',
            )
          : _notification(texts, NotificationKeys.reviewLate, {
              Placeholders.hadith: title,
            });

  /// Several reviews on one day, in a single reminder. [title] is the one a
  /// tap opens.
  static JourneyMessage reviewsDue(
    String? title,
    int count, [
    NotificationTexts texts = NotificationTexts.defaults,
  ]) {
    if (title == null) {
      return JourneyMessage(
        title: texts.title(NotificationKeys.reviewsDue),
        body: 'حان موعد مراجعة ${arabicHadithCount(count)} مما حفظته.',
      );
    }
    return _notification(texts, NotificationKeys.reviewsDue, {
      Placeholders.count: arabicHadithCount(count),
      Placeholders.first: count == 2 ? 'أولهما' : 'أولها',
      Placeholders.hadith: title,
    });
  }

  /// The weekly board. Joining is optional and off until the reader turns it
  /// on, so every line here says what will be shown, and to whom.
  static const boardSignInReason =
      'سجّل الدخول لتظهر في لوحة الأسبوع باسم مستعار تختاره.';
  static const boardNote = 'النقاط تحسب نشاطك في التطبيق، لا أكثر.';
  static const boardNotYet =
      'لم تُنشر لوحة بعد. تُنشر يوم الجمعة حين يكثر القراء.';
  static const boardOff = 'اسمك لا يظهر لأحد ما دام هذا مغلقاً.';
  static const boardOn = 'يظهر اسمك المستعار إن كان بين العشرة الأوائل '
      'حين تُنشر اللوحة يوم الجمعة. تستطيع الخروج متى شئت.';

  /// Above the nickname field.
  static const boardNicknameHint =
      'اسم مستعار يراه الجميع في اللوحة، لا يكشف من أنت.';

  /// For a reader still on the board as «فاعل خير», from before nicknames.
  static const boardPickNickname =
      'اختر اسماً مستعاراً تظهر به، بدل «فاعل خير».';

  /// The reading week starting [saturday], as «٧ – ١٣ نوفمبر».
  static String boardWeek(String saturday) {
    final parts = saturday.split('-').map(int.parse).toList();
    final start = DateTime.utc(parts[0], parts[1], parts[2]);
    final end = start.add(const Duration(days: 6));
    final from = start.month == end.month
        ? toArabicDigits(start.day)
        : '${toArabicDigits(start.day)} ${_months[start.month - 1]}';
    return '$from – ${toArabicDigits(end.day)} ${_months[end.month - 1]}';
  }

  static const _months = [
    'يناير',
    'فبراير',
    'مارس',
    'أبريل',
    'مايو',
    'يونيو',
    'يوليو',
    'أغسطس',
    'سبتمبر',
    'أكتوبر',
    'نوفمبر',
    'ديسمبر',
  ];

  /// A streak line for the completion sheet.
  static String streakLine(int current, int best) {
    if (current <= 1) return 'بداية طيبة، ونلتقي غداً إن شاء الله.';
    final line = '${arabicDayCount(current, consecutive: true)}.';
    if (best > current) {
      return '$line أفضل استمرارية لك ${toArabicDigits(best)}.';
    }
    return line;
  }

  /// Top of the day's steps, before anything counts: one step is enough,
  /// and it has to be a reading, since writing alone does not count a day.
  static const stepsHowToCount =
      'اقرأ الرسالة أو الحديث، فيُحسب يومك. وما بعدها زيادة خير.';

  /// Once today counts, and steps are left.
  static const stepsDayCounted = 'حُسب يومك. وما بقي زيادة خير لمن أراد.';

  /// All three steps done.
  static const stepsAllDone = 'أتممت خطوات اليوم. نلقاك غداً.';
}

/// [count] minutes in the form that number takes: دقيقة واحدة، دقيقتان،
/// ٣ دقائق، ١١ دقيقة.
String arabicMinuteCount(int count) {
  if (count == 1) return 'دقيقة واحدة';
  if (count == 2) return 'دقيقتان';
  final tail = count % 100;
  final noun = tail >= 3 && tail <= 10 ? 'دقائق' : 'دقيقة';
  return '${toArabicDigits(count)} $noun';
}

/// [count] days with the Arabic counted noun in the form that number takes:
/// يوم واحد، يومان، ٣ أيام، ١١ يوماً، ١٠٠ يوم.
String arabicDayCount(int count, {bool consecutive = false}) {
  if (count == 1) return 'يوم واحد';
  if (count == 2) return consecutive ? 'يومان متتاليان' : 'يومين';
  final tail = count % 100;
  final noun = switch (tail) {
    >= 3 && <= 10 => 'أيام',
    >= 11 => 'يوماً',
    _ => 'يوم',
  };
  final suffix = consecutive ? ' متتالية' : '';
  return '${toArabicDigits(count)} $noun$suffix';
}

/// [count] hadiths as the object of a phrase («مراجعة …»): حديث واحد،
/// حديثين، ٣ أحاديث، ١١ حديثاً، ١٠٠ حديث.
String arabicHadithCount(int count) {
  if (count == 1) return 'حديث واحد';
  if (count == 2) return 'حديثين';
  final tail = count % 100;
  final noun = switch (tail) {
    >= 3 && <= 10 => 'أحاديث',
    >= 11 => 'حديثاً',
    _ => 'حديث',
  };
  return '${toArabicDigits(count)} $noun';
}

/// [count] messages in the form that number takes: رسالة واحدة، رسالتان،
/// ٣ رسائل، ١١ رسالة.
String arabicMessageCount(int count) {
  if (count == 1) return 'رسالة واحدة';
  if (count == 2) return 'رسالتان';
  final tail = count % 100;
  final noun = tail >= 3 && tail <= 10 ? 'رسائل' : 'رسالة';
  return '${toArabicDigits(count)} $noun';
}
