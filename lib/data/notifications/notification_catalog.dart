/// Every notification the app can put on a reader's lock screen, in one
/// list the app and the dashboard both read.
///
/// The words here are the defaults. An admin can change a notification's
/// title and body, or switch it off for everyone, from the dashboard's
/// «التنبيهات» tab. Those changes live in `settings/notificationTexts` (see
/// NotificationTexts) and fall back to what is written here.
///
/// The voice rules in journey_copy.dart apply to these defaults, and the
/// static checks hold them to it. They do not apply to what an admin types.
library;

/// The tags the dashboard filters notifications by.
enum NotificationTag {
  slots('الصباح والمساء'),
  reading('تقدّم القراءة'),
  harvest('حصاد الأسبوع'),
  review('المراجعة'),
  submissions('المشاركات'),
  bundled('مدمجة');

  const NotificationTag(this.label);

  /// The tag as the dashboard shows it.
  final String label;
}

/// A value the app fills into a notification's words, as `{key}`.
class TextPlaceholder {
  const TextPlaceholder(this.key, this.label, this.sample);

  final String key;

  /// What it stands for, in the dashboard.
  final String label;

  /// What it looks like, for the dashboard's preview.
  final String sample;
}

/// One kind of notification.
class NotificationKind {
  const NotificationKind({
    required this.key,
    required this.tag,
    required this.label,
    required this.when,
    required this.channel,
    required this.title,
    this.body,
    this.bodyNote,
    this.placeholders = const [],
    this.canDisable = true,
    this.editable = true,
  });

  /// Stable id, stored in `settings/notificationTexts`. Never rename one.
  final String key;
  final NotificationTag tag;

  /// Its name in the dashboard.
  final String label;

  /// When it is sent and to whom, in the dashboard.
  final String when;

  /// The Android notification channel it goes out on, as the reader sees it
  /// in the phone's settings.
  final String channel;

  /// The default title.
  final String title;

  /// The default body, or null when the body is not this list's to say:
  /// a message from the pool, or the reader's own words.
  final String? body;

  /// Where the body comes from when [body] is null.
  final String? bodyNote;

  /// The values its words may use.
  final List<TextPlaceholder> placeholders;

  /// Whether an admin may switch it off for everyone.
  final bool canDisable;

  /// Whether an admin may change its words. The built-in messages are only
  /// used by a phone that has never reached the server, so no change made
  /// from the dashboard could reach them.
  final bool editable;

  bool get hasBody => body != null;
}

/// The Android channels, as named in NotificationScheduler.
const kChannelDaily = 'تذكيرات يومية';
const kChannelProgress = 'تقدّم القراءة';
const kChannelReviews = 'مراجعة المحفوظ';
const kChannelSubmissions = 'مشاركاتك';

/// The names of the values a notification's words may use, in Arabic so
/// they read naturally inside the Arabic text an admin edits.
abstract final class Placeholders {
  static const hadith = 'الحديث';
  static const readingTime = 'المدة';
  static const streak = 'الاستمرارية';
  static const weekDays = 'أيام القراءة';
  static const weekMinutes = 'دقائق الأسبوع';
  static const lastWeekMinutes = 'دقائق الأسبوع الماضي';
  static const count = 'العدد';
  static const first = 'أولها';
}

const _hadith = TextPlaceholder(
  Placeholders.hadith,
  'عنوان الحديث',
  'إنما الأعمال بالنيات',
);
const _weekDays = TextPlaceholder(
  Placeholders.weekDays,
  'أيام القراءة هذا الأسبوع',
  '٤ أيام',
);
const _weekMinutes = TextPlaceholder(
  Placeholders.weekMinutes,
  'دقائق القراءة هذا الأسبوع',
  '١٢ دقيقة',
);

/// The keys, so code never spells one by hand.
abstract final class NotificationKeys {
  static const slotMorning = 'slot_morning';
  static const slotEvening = 'slot_evening';
  static const readingToday = 'reading_today';
  static const readingEveningStreak = 'reading_evening_streak';
  static const readingGrace = 'reading_grace';
  static const readingPlaceKept = 'reading_place_kept';
  static const harvest = 'harvest';
  static const harvestFirstWeek = 'harvest_first_week';
  static const reviewDue = 'review_due';
  static const reviewLate = 'review_late';
  static const reviewsDue = 'reviews_due';
  static const approvalOne = 'approval_one';
  static const approvalMany = 'approval_many';
  static const reach = 'reach_100';
}

/// The three messages a phone falls back to when it has never reached the
/// server, so has no pool of its own yet.
const _bundled1 =
    'خذ لحظة اليوم لتتذكر نعم الله عليك، فالشكر يزيد القلب طمأنينة.';
const _bundled2 =
    'ابتسامة، كلمة طيبة، أو دعوة صادقة — كلها صدقات في متناول يدك اليوم.';
const _bundled3 =
    'إن مع العسر يسراً — قف قليلاً وتنفّس، فالفرج قريب بإذن الله.';

const kBundledReminderTexts = [_bundled1, _bundled2, _bundled3];

const _bundledWhen = 'فقط على جهاز لم يتصل بالخادم قط، فلا رسائل تنبيه عنده '
    'بعد. تتغيّر مع تحديث التطبيق، لا من لوحة التحكم.';
const _bundledTitle = 'رسالة الصباح / تأمل المساء';

/// Every notification, in the order the dashboard lists them.
const kNotificationKinds = <NotificationKind>[
  NotificationKind(
    key: NotificationKeys.slotMorning,
    tag: NotificationTag.slots,
    label: 'عنوان رسالة الصباح',
    when:
        'كل صباح في الوقت الذي يختاره القارئ (٨:٣٠ صباحاً مبدئياً)، لكل من فعّل '
        'تذكير الصباح، ما لم يحل محلها تنبيه من «تقدّم القراءة» أو «حصاد '
        'الأسبوع». في اليوم الذي تثبّت فيه رسالة تصل للجميع.',
    channel: kChannelDaily,
    title: 'رسالة الصباح',
    bodyNote: 'النص من رسائل التنبيه أدناه: المثبتة لذلك اليوم، أو واحدة '
        'عشوائية من المفعّلة.',
    canDisable: false,
  ),
  NotificationKind(
    key: NotificationKeys.slotEvening,
    tag: NotificationTag.slots,
    label: 'عنوان تأمل المساء',
    when: 'كل مساء في الوقت الذي يختاره القارئ (٨ مساءً مبدئياً)، لكل من فعّل '
        'تذكير المساء، ما لم يحل محلها تنبيه «لم نقرأ اليوم بعد». في اليوم '
        'الذي تثبّت فيه رسالة تصل للجميع.',
    channel: kChannelDaily,
    title: 'تأمل المساء',
    bodyNote: 'النص من رسائل التنبيه أدناه: المثبتة لذلك اليوم، أو واحدة '
        'عشوائية من المفعّلة.',
    canDisable: false,
  ),
  NotificationKind(
    key: NotificationKeys.readingToday,
    tag: NotificationTag.reading,
    label: 'حديث اليوم',
    when: 'مكان رسالة الصباح، لقارئ مسجّل قرأ أمس ولم يقرأ اليوم بعد.',
    channel: kChannelProgress,
    title: 'حديث اليوم',
    body: '«{الحديث}»، {المدة} تقريباً.',
    placeholders: [
      _hadith,
      TextPlaceholder(Placeholders.readingTime, 'مدة قراءته', 'دقيقتان'),
    ],
  ),
  NotificationKind(
    key: NotificationKeys.readingEveningStreak,
    tag: NotificationTag.reading,
    label: 'استمرارية المساء',
    when: 'مكان تأمل المساء، لقارئ مسجّل استمر ٣ أيام أو أكثر ولم يقرأ '
        'اليوم بعد.',
    channel: kChannelProgress,
    title: 'لم نقرأ اليوم بعد',
    body: '{الاستمرارية}. حديث قصير قبل النوم؟',
    placeholders: [
      TextPlaceholder(
        Placeholders.streak,
        'أيام الاستمرارية',
        '٥ أيام متتالية',
      ),
    ],
  ),
  NotificationKind(
    key: NotificationKeys.readingGrace,
    tag: NotificationTag.reading,
    label: 'يوم فائت محسوب',
    when: 'مكان رسالة الصباح، صباح اليوم التالي ليوم فاته، وما زالت '
        'استمراريته قائمة.',
    channel: kChannelProgress,
    title: 'لا بأس',
    body: 'فاتك أمس، واستمراريتك كما هي. نكمل اليوم؟',
  ),
  NotificationKind(
    key: NotificationKeys.readingPlaceKept,
    tag: NotificationTag.reading,
    label: 'مكانك محفوظ',
    when: 'مكان رسالة الصباح، لقارئ غاب يوماً أو ٣ أيام أو ٧. بعد الأسبوع لا '
        'يذكّره التطبيق بقراءته.',
    channel: kChannelProgress,
    title: 'مكانك محفوظ',
    body: 'توقفنا عند «{الحديث}». نكمل حين يناسبك.',
    placeholders: [_hadith],
  ),
  NotificationKind(
    key: NotificationKeys.harvest,
    tag: NotificationTag.harvest,
    label: 'حصاد الأسبوع',
    when: 'مكان رسالة الصباح يوم الجمعة، لقارئ مسجّل قرأ هذا الأسبوع وقرأ '
        'الأسبوع الماضي أيضاً.',
    channel: kChannelProgress,
    title: 'حصاد الأسبوع',
    body: '{أيام القراءة} و{دقائق الأسبوع} مع الحديث. الأسبوع الماضي كانت '
        '{دقائق الأسبوع الماضي}.',
    placeholders: [
      _weekDays,
      _weekMinutes,
      TextPlaceholder(
        Placeholders.lastWeekMinutes,
        'دقائق القراءة الأسبوع الماضي',
        '٩ دقائق',
      ),
    ],
  ),
  NotificationKind(
    key: NotificationKeys.harvestFirstWeek,
    tag: NotificationTag.harvest,
    label: 'حصاد أول أسبوع',
    when: 'مثل حصاد الأسبوع، حين لا يكون للقارئ أسبوع ماضٍ يُقارن به.',
    channel: kChannelProgress,
    title: 'حصاد الأسبوع',
    body: '{أيام القراءة} و{دقائق الأسبوع} مع الحديث.',
    placeholders: [_weekDays, _weekMinutes],
  ),
  NotificationKind(
    key: NotificationKeys.reviewDue,
    tag: NotificationTag.review,
    label: 'مراجعة حان موعدها',
    when: 'في وقت تذكير المراجعة (٩ صباحاً مبدئياً)، يوم يحين موعد مراجعة حديث '
        'حفظه قارئ مسجّل.',
    channel: kChannelReviews,
    title: 'مراجعة قصيرة',
    body: 'هل ما زلت تذكر «{الحديث}»؟ دقيقة واحدة تكفي.',
    placeholders: [_hadith],
  ),
  NotificationKind(
    key: NotificationKeys.reviewLate,
    tag: NotificationTag.review,
    label: 'مراجعة متأخرة',
    when: 'مرة واحدة في اليوم التالي، إن لم يراجع القارئ الحديث في موعده.',
    channel: kChannelReviews,
    title: 'مراجعة تنتظرك',
    body: 'ما زالت مراجعة «{الحديث}» تنتظرك. دقيقة واحدة تكفي.',
    placeholders: [_hadith],
  ),
  NotificationKind(
    key: NotificationKeys.reviewsDue,
    tag: NotificationTag.review,
    label: 'عدة مراجعات في يوم',
    when: 'بدل التنبيهين السابقين، يوم يحين موعد مراجعة أكثر من حديث.',
    channel: kChannelReviews,
    title: 'مراجعات اليوم',
    body: 'حان موعد مراجعة {العدد}، {أولها} «{الحديث}».',
    placeholders: [
      TextPlaceholder(Placeholders.count, 'عدد الأحاديث', 'حديثين'),
      TextPlaceholder(Placeholders.first, 'أولهما أو أولها', 'أولهما'),
      _hadith,
    ],
  ),
  NotificationKind(
    key: NotificationKeys.approvalOne,
    tag: NotificationTag.submissions,
    label: 'قبول رسالة',
    when: 'فور قبول رسالة أرسلها القارئ، أو حين يفتح التطبيق بعد قبولها.',
    channel: kChannelSubmissions,
    title: 'قُبلت رسالتك، جزاك الله خيراً',
    bodyNote: 'النص هو رسالة القارئ نفسها.',
  ),
  NotificationKind(
    key: NotificationKeys.approvalMany,
    tag: NotificationTag.submissions,
    label: 'قبول عدة رسائل',
    when: 'مثل قبول رسالة، حين تُقبل أكثر من رسالة للقارئ معاً.',
    channel: kChannelSubmissions,
    title: 'قُبلت رسائلك، جزاك الله خيراً',
    body: 'عدد الرسائل المقبولة: {العدد}',
    placeholders: [TextPlaceholder(Placeholders.count, 'عدد الرسائل', '٣')],
  ),
  NotificationKind(
    key: NotificationKeys.reach,
    tag: NotificationTag.submissions,
    label: 'وصول رسالة إلى ١٠٠ قارئ',
    when: 'حين تصل رسالة كتبها القارئ إلى ١٠٠ قارئ.',
    channel: kChannelSubmissions,
    title: 'وصلت رسالتك إلى ١٠٠ قارئ',
    body: 'كلمة كتبتها في دقيقة، وما زالت تصل.',
  ),
  NotificationKind(
    key: 'bundled_1',
    tag: NotificationTag.bundled,
    label: 'رسالة مدمجة 1',
    when: _bundledWhen,
    channel: kChannelDaily,
    title: _bundledTitle,
    body: _bundled1,
    canDisable: false,
    editable: false,
  ),
  NotificationKind(
    key: 'bundled_2',
    tag: NotificationTag.bundled,
    label: 'رسالة مدمجة 2',
    when: _bundledWhen,
    channel: kChannelDaily,
    title: _bundledTitle,
    body: _bundled2,
    canDisable: false,
    editable: false,
  ),
  NotificationKind(
    key: 'bundled_3',
    tag: NotificationTag.bundled,
    label: 'رسالة مدمجة 3',
    when: _bundledWhen,
    channel: kChannelDaily,
    title: _bundledTitle,
    body: _bundled3,
    canDisable: false,
    editable: false,
  ),
];

/// [kNotificationKinds] by key.
final Map<String, NotificationKind> kNotificationCatalog = {
  for (final kind in kNotificationKinds) kind.key: kind,
};

/// The keys an admin may change. firestore.rules lists the same keys.
final List<String> kEditableNotificationKeys = [
  for (final kind in kNotificationKinds)
    if (kind.editable) kind.key,
];
