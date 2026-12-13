import 'dart:async';
import 'package:app_settings/app_settings.dart';
import 'package:flutter/material.dart';

import '../../core/app_info.dart';
import '../../core/auth/sign_in_gate.dart';
import '../../core/crash_reporter.dart';
import '../../core/legal/legal_documents.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_palette.dart';
import '../../core/theme/app_state_controller.dart';
import '../../core/theme/app_text_styles.dart';
import '../../core/utils/app_motion.dart';
import '../../core/utils/arabic_numerals.dart';
import '../../core/utils/notification_reliability_tip.dart';
import '../../core/widgets/app_button.dart';
import '../../core/widgets/app_snack.dart';
import '../../core/widgets/botanical_sheet.dart';
import '../../core/widgets/smooth_page_route.dart';
import '../../core/widgets/tap_target.dart';
import '../../data/repositories/hadith_repository.dart';
import '../../data/services/community_service.dart';
import '../../data/services/feedback_service.dart';
import '../../data/services/moderation_service.dart';
import '../../data/services/notification_scheduler.dart';
import '../auth/login_screen.dart';
import '../community/my_submissions_screen.dart';
import '../community/report_sheet.dart';
import '../favorites/favorites_screen.dart';
import '../legal/legal_document_screen.dart';
import 'account_screen.dart';
import 'delete_account_sheet.dart';

class SettingsDrawer extends StatefulWidget {
  const SettingsDrawer({super.key});

  @override
  State<SettingsDrawer> createState() => _SettingsDrawerState();
}

class _SettingsDrawerState extends State<SettingsDrawer> {
  final AppStateController _state = AppStateController();
  final HadithRepository _repo = HadithRepository();
  final ModerationService _moderation = ModerationService();

  String _formatTime(TimeOfDay time) {
    final hour = time.hourOfPeriod == 0 ? 12 : time.hourOfPeriod;
    final period = time.period == DayPeriod.am ? 'ص' : 'م';
    return '$hour:${time.minute.toString().padLeft(2, '0')} $period';
  }

  void _toast(String message, {SnackTone tone = SnackTone.neutral}) {
    showAppSnack(context, message, tone: tone);
  }

  // ------------------------------------------------------------- account ----

  void _confirmLogout() {
    showBotanicalSheet<void>(
      context: context,
      title: 'تسجيل الخروج',
      subtitle: 'هل تريد الخروج من حسابك؟ ستبقى محفوظاتك كما هي.',
      child: Builder(
        builder: (sheetContext) => Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AppButton(
              text: 'تسجيل الخروج',
              icon: Icons.logout_rounded,
              onPressed: () {
                Navigator.pop(sheetContext);
                _logout();
              },
            ),
            const SizedBox(height: 10),
            AppButton(
              text: 'إلغاء',
              isSecondary: true,
              onPressed: () => Navigator.pop(sheetContext),
            ),
          ],
        ),
      ),
    );
  }

  /// Account deletion, required in-app by Play's Data Deletion policy and
  /// App Store 5.1.1(v). The sheet owns the confirmation, the
  /// re-authentication and the progress; this only reacts to it succeeding.
  Future<void> _confirmDeleteAccount() async {
    final deleted = await showDeleteAccountSheet(context);
    if (!deleted || !mounted) return;

    // Same as sign-out: there is nothing behind this screen to come back to.
    Navigator.of(context).pushAndRemoveUntil(
      appPageRoute(child: const LoginScreen()),
      (route) => false,
    );
  }

  /// The drawer's own way in for a guest who wants an account without first
  /// bumping into a gate.
  Future<void> _promptSignIn() async {
    await requireSignIn(
      context,
      reason: 'لمشاركة رسالتك والإعجاب بما يلمس قلبك',
    );
    if (mounted) setState(() {});
  }

  void _logout() {
    _state.logout();

    // Drop the whole stack: there is nothing to come back to once signed out.
    Navigator.of(context).pushAndRemoveUntil(
      appPageRoute(child: const LoginScreen()),
      (route) => false,
    );
  }

  // -------------------------------------------------------------- dialogs ----

  void _showAboutSheet() {
    showBotanicalSheet<void>(
      context: context,
      title: 'عن تطبيق «طيّب قلبك»',
      child: Builder(
        builder: (sheetContext) {
          final palette = sheetContext.palette;
          final textTheme = Theme.of(sheetContext).textTheme;

          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '«طيّب قلبك» تطبيق روحي وتأملي يقرّب أحاديث الأربعين النووية '
                'لحياتنا اليومية، ويستخلص الهدايات والرسائل القلبية التي تبث '
                'السكينة والنور في النفوس.',
                style: textTheme.bodyMedium,
              ),
              const SizedBox(height: 16),
              Text(
                'المصادر والتوثيق',
                style: textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                  color: palette.goldText,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                '• متن الأربعين النووية للإمام يحيى بن شرف النووي.\n'
                '• شرح الأربعين حديثاً النووية للإمام ابن دقيق العيد.',
                style: textTheme.bodySmall,
              ),
              const SizedBox(height: 20),
              AppButton(
                text: 'إغلاق',
                isSecondary: true,
                onPressed: () => Navigator.pop(sheetContext),
              ),
            ],
          );
        },
      ),
    );
  }

  void _showFeedbackSheet() {
    final msgCtrl = TextEditingController();

    showBotanicalSheet<void>(
      context: context,
      title: 'تواصل معنا واقترح',
      subtitle: 'يسعدنا سماع رأيك — اكتب ملاحظتك وسيصل فريق الإشراف إليها',
      child: Builder(
        builder: (sheetContext) {
          final palette = sheetContext.palette;
          String? error;
          bool sending = false;

          return StatefulBuilder(
            builder: (_, setFieldState) => Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: palette.surface,
                    borderRadius: BorderRadius.circular(AppRadii.listItem),
                    border: Border.all(
                      color: error != null
                          ? const Color(0xFFB3261E)
                          : palette.cardBorder,
                    ),
                  ),
                  child: TextField(
                    controller: msgCtrl,
                    maxLines: 4,
                    enabled: !sending,
                    onChanged: (_) {
                      if (error != null) setFieldState(() => error = null);
                    },
                    style: TextStyle(
                      fontFamily: kSans,
                      fontSize: 13.5,
                      height: AppLeading.body,
                      color: palette.bodyText,
                    ),
                    decoration: InputDecoration(
                      hintText: 'اكتب رسالتك أو اقتراحك هنا...',
                      hintStyle: TextStyle(
                        fontFamily: kSans,
                        fontSize: 12.5,
                        color: palette.mutedText,
                      ),
                      border: InputBorder.none,
                    ),
                  ),
                ),
                if (error != null) ...[
                  const SizedBox(height: 8),
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: Text(
                      error!,
                      style: const TextStyle(
                        fontFamily: kSans,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: Color(0xFFB3261E),
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 20),
                AppButton(
                  text: sending ? 'جارِ الإرسال...' : 'إرسال الاقتراح',
                  icon: Icons.send_rounded,
                  onPressed: () {
                    if (sending) return;
                    () async {
                      final text = msgCtrl.text.trim();
                      if (text.isEmpty) {
                        setFieldState(
                          () => error = 'اكتب ملاحظتك أولاً لتتمكن من إرسالها',
                        );
                        return;
                      }
                      setFieldState(() {
                        sending = true;
                        error = null;
                      });
                      try {
                        final delivery = await FeedbackService.instance.submit(
                          message: text,
                          userName: _state.userName,
                          userEmail: _state.userEmail,
                        );
                        if (sheetContext.mounted) {
                          Navigator.pop(sheetContext);
                        }
                        if (!mounted) return;
                        if (delivery == MessageDelivery.confirmed) {
                          _toast('تم إرسال رسالتك، شكراً لتواصلك معنا');
                        } else {
                          // Already in Firestore's queue: it goes by itself
                          // once the connection is back, so the sheet closes
                          // rather than inviting a second send.
                          _toast(
                            'الاتصال ضعيف الآن، فحفظنا رسالتك وسنرسلها وحدها '
                            'عند عودته، فلا داعي لكتابتها مرة أخرى',
                            tone: SnackTone.warning,
                          );
                        }
                      } catch (_) {
                        setFieldState(() {
                          sending = false;
                          error = 'تعذّر الإرسال، تحقق من اتصالك وحاول مجدداً';
                        });
                      }
                    }();
                  },
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Future<void> _pickTime(_Reminder reminder) async {
    final picked = await showTimePicker(
      context: context,
      initialTime: switch (reminder) {
        _Reminder.morning => _state.morningReminderTime,
        _Reminder.evening => _state.eveningReminderTime,
        _Reminder.review => _state.reviewReminderTime,
      },
    );

    if (picked == null || !mounted) return;

    switch (reminder) {
      case _Reminder.morning:
        _state.setMorningReminderTime(picked);
      case _Reminder.evening:
        _state.setEveningReminderTime(picked);
      case _Reminder.review:
        _state.setReviewReminderTime(picked);
    }

    setState(() {});
    final name = switch (reminder) {
      _Reminder.morning => 'تذكير الصباح',
      _Reminder.evening => 'تذكير المساء',
      _Reminder.review => 'تذكير المراجعة',
    };
    _toast('تم حفظ وقتك المفضل لـ $name (${_formatTime(picked)})');
    unawaited(_syncNotifications());
  }

  // Per-slot generation counters: guard against a rapid flip-flop (toggle
  // on, then off again before requestPermission()'s async round trip
  // resolves) applying its state update out of order. Without this, the
  // slower first call's continuation can land after the faster second
  // call's, clobbering the user's actual latest choice with a stale one.
  final Map<_Reminder, int> _toggleGen = {};

  /// Re-lays the on-device notification schedule from the current reminder
  /// settings — cheap to call after every toggle/time change since
  /// NotificationScheduler.reschedule() always starts by cancelling
  /// whatever it previously queued.
  Future<void> _toggleReminder(_Reminder reminder, bool value) async {
    final myGen = _toggleGen[reminder] = (_toggleGen[reminder] ?? 0) + 1;

    var granted = true;
    if (value) {
      granted = await NotificationScheduler.instance.requestPermission();
    }

    if (!mounted) return;
    // A newer toggle of this same slot has since started — let it own the
    // final state instead of this now-stale call clobbering it.
    if (_toggleGen[reminder] != myGen) return;

    // Switching on without the OS permission used to still persist the
    // setting as enabled: the switch sat there looking on, nothing could
    // ever be delivered, and a transient toast was the only hint. A reminder
    // the OS will never show is not an enabled reminder, so the toggle goes
    // back to off and the reader is pointed at the one place that can fix
    // it. Turning a reminder *off* never needs a permission.
    final effective = value && granted;
    switch (reminder) {
      case _Reminder.morning:
        _state.toggleMorningReminder(effective);
      case _Reminder.evening:
        _state.toggleEveningReminder(effective);
      case _Reminder.review:
        _state.toggleReviewReminder(effective);
    }
    setState(() {});
    unawaited(_syncNotifications());

    if (value && !granted) {
      _promptForNotificationPermission();
      return;
    }

    // Switching a reminder on is the one moment the reliability advice is
    // about something the reader just did, so it skips the launch-count wait
    // that keeps it off a new install's first screen. Still once ever.
    if (effective && mounted) {
      unawaited(NotificationReliabilityTip.maybeShow(
        context,
        anyReminderEnabled: true,
        force: true,
      ));
    }
  }

  /// A refused notification permission can only be undone from the OS's own
  /// settings — on Android 13+ a second `requestNotificationsPermission()`
  /// after two refusals returns false without even showing a prompt — so a
  /// toast the reader cannot act on is a dead end. This offers the one
  /// action that actually resolves it.
  void _promptForNotificationPermission() {
    showBotanicalSheet<void>(
      context: context,
      title: 'الإشعارات معطّلة',
      subtitle: 'لا يمكن تفعيل التذكير بدون إذن الإشعارات',
      child: Builder(
        builder: (sheetContext) => Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'أذونات الإشعارات لهذا التطبيق مرفوضة من نظام الجهاز، '
              'ولا يمكن تفعيلها من داخل التطبيق. افتح إعدادات الإشعارات '
              'وفعّلها، ثم عد لتشغيل التذكير.',
            ),
            const SizedBox(height: 20),
            AppButton(
              text: 'فتح إعدادات الإشعارات',
              onPressed: () => AppSettings.openAppSettings(
                type: AppSettingsType.notification,
              ),
            ),
            const SizedBox(height: 8),
            AppButton(
              text: 'ليس الآن',
              isSecondary: true,
              onPressed: () => Navigator.maybePop(sheetContext),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _syncNotifications() async {
    final enabled = _state.anyReminderEnabled;
    final result = await NotificationScheduler.instance.reschedule(
      morningEnabled: _state.morningReminderEnabled,
      morningTime: _state.morningReminderTime,
      eveningEnabled: _state.eveningReminderEnabled,
      eveningTime: _state.eveningReminderTime,
      reviewEnabled: _state.reviewReminderEnabled,
      reviewTime: _state.reviewReminderTime,
    );
    // A run that was overtaken by a newer one reports nothing of its own —
    // the newer one owns the outcome, including any error worth showing.
    if (result.superseded) return;
    // Scheduling can "succeed" into a void: without the OS permission every
    // one of these is dropped silently. Worth saying so rather than letting
    // the reader wait for a reminder that cannot arrive.
    if (enabled && result.succeeded && !result.permissionGranted && mounted) {
      _toast('التذكيرات مجدولة، لكن إذن الإشعارات مرفوض من إعدادات الجهاز');
      return;
    }
    if (enabled && !result.succeeded && mounted) {
      // The bundled fallback pool means a content-fetch failure alone
      // should no longer ever reach here — so if this does still fire,
      // the real cause is something else entirely (a plugin/platform
      // exception, not connectivity), and blaming "your internet" would
      // be actively misleading. Surfacing the actual error is what makes
      // that other cause diagnosable instead of a dead end.
      debugPrint('NotificationScheduler.reschedule failed: ${result.error}');
      CrashReporter.recordError(result.error, null,
          reason: 'reminder reschedule failed from settings');
      _toast('تعذّر جدولة التذكيرات: ${result.error}');
    }
  }

  // ---------------------------------------------------------------- build ----

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _state,
      builder: (context, _) {
        final palette = context.palette;
        final isDark = context.isDarkMode;

        return Drawer(
          backgroundColor:
              isDark ? AppColors.backgroundDark : AppColors.background,
          child: SafeArea(
            child: Column(
              children: [
                if (_state.isLoggedIn)
                  _ProfileHeader(state: _state, repo: _repo)
                else
                  _GuestHeader(onSignIn: _promptSignIn),
                Expanded(
                  child: ListView(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    children: [
                      const _SectionHeader('المظهر والقراءة'),
                      _SettingsCard(
                        children: [
                          _ThemeModeTile(state: _state),
                          _Divider(),
                          // The reading-size control this app was missing: the
                          // state existed but nothing exposed or consumed it.
                          _FontSizeTile(state: _state),
                        ],
                      ),

                      const SizedBox(height: 14),

                      const _SectionHeader('مواعيد التنبيهات اليومية'),
                      Padding(
                        padding: const EdgeInsetsDirectional.only(
                          start: 6,
                          bottom: 8,
                        ),
                        child: Text(
                          'رسالة تذكير قصيرة تصلك على جهازك في الوقت الذي تختاره',
                          style: TextStyle(
                            fontFamily: kSans,
                            fontSize: 11.5,
                            height: AppLeading.body,
                            color: palette.mutedText,
                          ),
                        ),
                      ),
                      _SettingsCard(
                        children: [
                          _TimeTile(
                            icon: Icons.wb_sunny_outlined,
                            title: 'تذكير رسالة الصباح',
                            time: _formatTime(_state.morningReminderTime),
                            isEnabled: _state.morningReminderEnabled,
                            onToggle: (value) =>
                                _toggleReminder(_Reminder.morning, value),
                            onTapTime: () => _pickTime(_Reminder.morning),
                          ),
                          _Divider(),
                          _TimeTile(
                            icon: Icons.nights_stay_outlined,
                            title: 'تذكير تأمل المساء',
                            time: _formatTime(_state.eveningReminderTime),
                            isEnabled: _state.eveningReminderEnabled,
                            onToggle: (value) =>
                                _toggleReminder(_Reminder.evening, value),
                            onTapTime: () => _pickTime(_Reminder.evening),
                          ),
                          // Reviews belong to an account (see
                          // planReviewReminder), so a guest is not offered a
                          // switch that could never fire.
                          if (_state.isLoggedIn) ...[
                            _Divider(),
                            _TimeTile(
                              icon: Icons.autorenew_rounded,
                              title: 'تذكير مراجعة المحفوظ',
                              subtitle: 'حين يحين موعد مراجعة فقط',
                              time: _formatTime(_state.reviewReminderTime),
                              isEnabled: _state.reviewReminderEnabled,
                              onToggle: (value) =>
                                  _toggleReminder(_Reminder.review, value),
                              onTapTime: () => _pickTime(_Reminder.review),
                            ),
                          ],
                        ],
                      ),

                      const SizedBox(height: 14),

                      // The privacy policy promises this switch, so it stays
                      // visible to guests too — reports are not tied to an
                      // account either way.
                      const _SectionHeader('الخصوصية'),
                      _SettingsCard(
                        children: [
                          _SwitchTile(
                            icon: Icons.bug_report_outlined,
                            title: 'إرسال تقارير الأعطال',
                            subtitle:
                                'تقارير تقنية تساعدنا على إصلاح المشكلات، '
                                'لا تتضمن اسمك ولا بريدك ولا ما تكتبه',
                            value: CrashReporter.enabled,
                            // setEnabled flips the flag before its first
                            // await, so the switch can move right away.
                            onChanged: (value) {
                              CrashReporter.setEnabled(value);
                              setState(() {});
                            },
                          ),
                        ],
                      ),

                      const SizedBox(height: 14),

                      const _SectionHeader('المعلومات والتواصل'),
                      _SettingsCard(
                        children: [
                          _NavTile(
                            icon: Icons.info_outline_rounded,
                            title: 'من نحن وعن التطبيق',
                            onTap: _showAboutSheet,
                          ),
                          _Divider(),
                          _NavTile(
                            icon: Icons.chat_bubble_outline_rounded,
                            title: 'تواصل معنا واقترح فكرة',
                            onTap: _showFeedbackSheet,
                          ),
                          // Only when there is something to manage. An
                          // always-present row would ask most readers to
                          // reason about a list they have never added to,
                          // and the feed's empty state links here by name
                          // exactly when it is not empty.
                          if (_moderation.blockedAuthors.isNotEmpty) ...[
                            _Divider(),
                            _NavTile(
                              icon: Icons.visibility_off_outlined,
                              title: 'الكُتّاب المخفيون '
                                  '(${toArabicDigits(_moderation.blockedAuthors.length)})',
                              onTap: () async {
                                await showBlockedAuthorsSheet(context);
                                if (mounted) setState(() {});
                              },
                            ),
                          ],
                          _Divider(),
                          // Both stores expect a reachable privacy policy,
                          // and sign-up asks the reader to agree to these two
                          // before they have anywhere to read them.
                          _NavTile(
                            icon: Icons.shield_outlined,
                            title: LegalDocuments.privacyTitle,
                            onTap: () =>
                                LegalDocumentScreen.openPrivacy(context),
                          ),
                          _Divider(),
                          _NavTile(
                            icon: Icons.gavel_rounded,
                            title: LegalDocuments.termsTitle,
                            onTap: () => LegalDocumentScreen.openTerms(context),
                          ),
                        ],
                      ),

                      const SizedBox(height: 14),

                      // Sign-out lives here rather than behind the profile
                      // name: tapping your own name should show you your
                      // account, not offer to end the session.
                      if (_state.isLoggedIn) ...[
                        const _SectionHeader('الحساب'),
                        _SettingsCard(
                          children: [
                            _NavTile(
                              icon: Icons.manage_accounts_outlined,
                              title: 'تعديل بيانات الحساب',
                              onTap: () => Navigator.push(
                                context,
                                appPageRoute(child: const AccountScreen()),
                              ),
                            ),
                            _Divider(),
                            _NavTile(
                              icon: Icons.logout_rounded,
                              title: 'تسجيل الخروج',
                              onTap: _confirmLogout,
                              destructive: true,
                            ),
                            _Divider(),
                            _NavTile(
                              icon: Icons.delete_outline_rounded,
                              title: 'حذف الحساب نهائياً',
                              onTap: _confirmDeleteAccount,
                              destructive: true,
                            ),
                          ],
                        ),
                      ],

                      const SizedBox(height: 24),

                      Center(
                        child: Column(
                          children: [
                            Text(
                              '«طِبْ نفساً واستبشر بنور النبوة»',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontFamily: kNaskh,
                                fontSize: 15,
                                height: AppLeading.body,
                                color: palette.goldText,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              'إصدار ${AppInfo.version} — الأربعون النووية',
                              style: Theme.of(context)
                                  .textTheme
                                  .bodySmall
                                  ?.copyWith(fontSize: 11),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 20),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

// ------------------------------------------------------------- fragments ----

/// What a guest sees in place of the profile card.
///
/// A guest has no favourites — they belong to an account — so this card
/// only says what signing in adds, and offers it.
class _GuestHeader extends StatelessWidget {
  const _GuestHeader({required this.onSignIn});

  final VoidCallback onSignIn;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final textTheme = Theme.of(context).textTheme;

    return Container(
      margin: const EdgeInsets.fromLTRB(16, 8, 16, 4),
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(AppRadii.card),
        border: Border.all(color: palette.cardBorder),
        boxShadow: AppElevation.card,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: 52,
                height: 52,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: palette.surfaceSunken,
                  border: Border.all(
                    color: palette.cardBorderStrong,
                    width: 1.5,
                  ),
                ),
                child: Icon(
                  Icons.person_outline_rounded,
                  color: palette.goldText,
                  size: 26,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'زائر كريم',
                      style: textTheme.titleMedium?.copyWith(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'سجّل الدخول لتحفظ مفضلتك في حسابك',
                      style: textTheme.bodySmall?.copyWith(
                        color: palette.mutedText,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          AppButton(
            text: 'تسجيل الدخول',
            icon: Icons.login_rounded,
            onPressed: onSignIn,
          ),
        ],
      ),
    );
  }
}

class _ProfileHeader extends StatelessWidget {
  const _ProfileHeader({required this.state, required this.repo});

  final AppStateController state;
  final HadithRepository repo;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final textTheme = Theme.of(context).textTheme;

    // Real counts rather than the placeholder figures that used to sit on the
    // state controller.
    final saved =
        repo.favoriteHadithNumbers.length + repo.favoriteInsightTexts.length;

    return Container(
      margin: const EdgeInsets.fromLTRB(16, 8, 16, 4),
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(AppRadii.card),
        border: Border.all(color: palette.cardBorder),
        boxShadow: AppElevation.card,
      ),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 14),
            child: Row(
              children: [
                Container(
                  width: 52,
                  height: 52,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: palette.surfaceSunken,
                    border: Border.all(
                      color: palette.cardBorderStrong,
                      width: 1.5,
                    ),
                  ),
                  child: Text(
                    firstInitial(state.userName),
                    style: TextStyle(
                      fontFamily: kSans,
                      fontSize: 22,
                      height: AppLeading.chrome,
                      fontWeight: FontWeight.w900,
                      color: palette.goldText,
                    ),
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        state.userName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: textTheme.bodyMedium?.copyWith(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        state.userEmail,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: textTheme.bodySmall?.copyWith(
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          Divider(height: 1, color: palette.cardBorder),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Row(
              children: [
                Expanded(
                  child: _Stat(
                    icon: Icons.bookmark_rounded,
                    value: saved,
                    label: 'محفوظاتي',
                    onTap: () => Navigator.push(
                      context,
                      appPageRoute(child: const SavedItemsPage()),
                    ),
                  ),
                ),
                Container(
                  width: 1,
                  height: 28,
                  color: palette.cardBorder,
                ),
                Expanded(
                  child: StreamBuilder<int>(
                    stream: CommunityService().myContributionsCount(),
                    builder: (context, snapshot) => _Stat(
                      icon: Icons.edit_note_rounded,
                      value: snapshot.data ?? 0,
                      label: 'مشاركاتي',
                      onTap: () => Navigator.push(
                        context,
                        appPageRoute(child: const MySubmissionsScreen()),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Stat extends StatelessWidget {
  const _Stat({
    required this.icon,
    required this.value,
    required this.label,
    this.onTap,
  });

  final IconData icon;
  final int value;
  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;

    final content = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 15, color: palette.goldText),
            const SizedBox(width: 6),
            Text(
              toArabicDigits(value),
              style: TextStyle(
                fontFamily: kSans,
                fontSize: 17,
                height: AppLeading.chrome,
                fontWeight: FontWeight.w900,
                color: palette.bodyText,
              ),
            ),
          ],
        ),
        const SizedBox(height: 2),
        Text(
          label,
          style: TextStyle(
            fontFamily: kSans,
            fontSize: 11.5,
            height: AppLeading.chrome,
            fontWeight: FontWeight.w600,
            color: palette.mutedText,
          ),
        ),
      ],
    );

    if (onTap == null) return content;

    return TapTarget(
      onTap: onTap!,
      semanticLabel: label,
      minSize: 44,
      child: content,
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader(this.title);

  final String title;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsetsDirectional.only(start: 6, bottom: 6),
      child: Semantics(
        header: true,
        child: Text(
          title,
          style: TextStyle(
            fontFamily: kSans,
            fontSize: 12.5,
            height: AppLeading.chrome,
            fontWeight: FontWeight.w700,
            color: context.palette.goldText,
          ),
        ),
      ),
    );
  }
}

class _SettingsCard extends StatelessWidget {
  const _SettingsCard({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;

    return Container(
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(AppRadii.listItem),
        border: Border.all(color: palette.cardBorder),
      ),
      child: Column(children: children),
    );
  }
}

class _Divider extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return Divider(height: 1, color: context.palette.cardBorder);
  }
}

/// Light / dark / follow-the-phone.
///
/// Was a two-state switch, so [ThemeMode.system] — which is what most readers
/// expect an app to do — could not be chosen at all. Built from the same
/// segmented shape the reading-size control below already uses, so the two
/// settings look like siblings instead of two different ideas.
class _ThemeModeTile extends StatelessWidget {
  const _ThemeModeTile({required this.state});

  final AppStateController state;

  static const _options = <(ThemeMode, String, IconData)>[
    (ThemeMode.light, 'فاتح', Icons.light_mode_rounded),
    (ThemeMode.dark, 'ليلي', Icons.dark_mode_rounded),
    // "تلقائي" rather than "حسب الجهاز": the segment is a third of the
    // control's width and the longer phrase ellipsised to "حسب الجهـ" on a
    // 1080p phone. The handset icon carries the "follows your device" half.
    (ThemeMode.system, 'تلقائي', Icons.smartphone_rounded),
  ];

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final textTheme = Theme.of(context).textTheme;

    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                context.isDarkMode
                    ? Icons.dark_mode_rounded
                    : Icons.light_mode_rounded,
                color: palette.goldText,
                size: 22,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  'المظهر',
                  style: textTheme.bodyMedium?.copyWith(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(
              color: palette.surfaceSunken,
              borderRadius: BorderRadius.circular(AppRadii.pill),
              border: Border.all(color: palette.cardBorder),
            ),
            child: Row(
              children: [
                for (final (mode, label, icon) in _options)
                  Expanded(
                    child: _ThemeModeOption(
                      label: label,
                      icon: icon,
                      selected: state.themeMode == mode,
                      onTap: () {
                        AppHaptics.selection();
                        state.setThemeMode(mode);
                      },
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ThemeModeOption extends StatelessWidget {
  const _ThemeModeOption({
    required this.label,
    required this.icon,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;

    return TapTarget(
      onTap: onTap,
      semanticLabel: label,
      selected: selected,
      minSize: 40,
      pressScale: AppPress.cardScale,
      child: AnimatedContainer(
        duration: context.motion(AppDurations.control),
        curve: AppDurations.curve,
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
        decoration: BoxDecoration(
          color: selected ? palette.surface : Colors.transparent,
          borderRadius: BorderRadius.circular(AppRadii.pill),
          border: Border.all(
            color: selected ? palette.cardBorderStrong : Colors.transparent,
            width: 1.1,
          ),
          boxShadow: selected ? AppElevation.card : const [],
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 16,
              color: selected ? palette.goldText : palette.mutedText,
            ),
            const SizedBox(height: 3),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontFamily: kSans,
                fontSize: 11.5,
                height: AppLeading.chrome,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                color: selected ? palette.goldText : palette.mutedText,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _FontSizeTile extends StatelessWidget {
  const _FontSizeTile({required this.state});

  final AppStateController state;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final textTheme = Theme.of(context).textTheme;
    const steps = AppStateController.fontSizeSteps;

    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.format_size_rounded,
                color: palette.goldText,
                size: 22,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  'حجم النص',
                  style: textTheme.bodyMedium?.copyWith(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(
              color: palette.surfaceSunken,
              borderRadius: BorderRadius.circular(AppRadii.pill),
              border: Border.all(color: palette.cardBorder),
            ),
            child: Row(
              children: [
                for (final entry in steps.entries)
                  Expanded(
                    child: _FontSizeOption(
                      label: entry.key,
                      selected:
                          (state.fontSizeScale - entry.value).abs() < 0.001,
                      onTap: () => state.setFontSizeScale(entry.value),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _FontSizeOption extends StatelessWidget {
  const _FontSizeOption({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;

    return TapTarget(
      onTap: onTap,
      semanticLabel: 'حجم النص: $label',
      selected: selected,
      minSize: 44,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        width: double.infinity,
        padding: const EdgeInsets.symmetric(vertical: 10),
        decoration: BoxDecoration(
          color: selected ? palette.surface : Colors.transparent,
          borderRadius: BorderRadius.circular(AppRadii.pill),
          boxShadow: selected ? AppElevation.card : null,
        ),
        child: Text(
          label,
          textAlign: TextAlign.center,
          style: TextStyle(
            fontFamily: kSans,
            fontSize: 12.5,
            height: AppLeading.chrome,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            color: selected ? palette.goldText : palette.mutedText,
          ),
        ),
      ),
    );
  }
}

/// The reminders the drawer sets.
enum _Reminder { morning, evening, review }

class _TimeTile extends StatelessWidget {
  const _TimeTile({
    required this.icon,
    required this.title,
    this.subtitle,
    required this.time,
    required this.isEnabled,
    required this.onToggle,
    required this.onTapTime,
  });

  final IconData icon;
  final String title;

  /// A line under the title, for a reminder that needs one to make sense.
  final String? subtitle;
  final String time;
  final bool isEnabled;
  final ValueChanged<bool> onToggle;
  final VoidCallback onTapTime;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final textTheme = Theme.of(context).textTheme;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
      child: Row(
        children: [
          Icon(icon, color: palette.goldText, size: 22),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: textTheme.bodyMedium?.copyWith(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                if (subtitle case final subtitle?)
                  Text(
                    subtitle,
                    style: TextStyle(
                      fontFamily: kSans,
                      fontSize: 11,
                      height: AppLeading.body,
                      color: palette.mutedText,
                    ),
                  ),
                TapTarget(
                  onTap: onTapTime,
                  semanticLabel: '$title — الوقت الحالي $time، اضغط للتغيير',
                  minSize: 44,
                  child: Container(
                    margin: const EdgeInsets.only(top: 3),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: palette.surfaceSunken,
                      borderRadius: BorderRadius.circular(AppRadii.pill),
                      border: Border.all(color: palette.cardBorder),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          time,
                          style: TextStyle(
                            fontFamily: kSans,
                            fontSize: 11.5,
                            height: AppLeading.chrome,
                            fontWeight: FontWeight.w700,
                            color: palette.goldText,
                          ),
                        ),
                        const SizedBox(width: 4),
                        Icon(
                          Icons.edit,
                          size: 11,
                          color: palette.goldText,
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
          Switch.adaptive(
            value: isEnabled,
            activeThumbColor: AppColors.primaryGreen,
            onChanged: onToggle,
          ),
        ],
      ),
    );
  }
}

class _SwitchTile extends StatelessWidget {
  const _SwitchTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final textTheme = Theme.of(context).textTheme;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      child: Row(
        children: [
          Icon(icon, color: palette.goldText, size: 22),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: textTheme.bodyMedium?.copyWith(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: TextStyle(
                    fontFamily: kSans,
                    fontSize: 11.5,
                    height: AppLeading.body,
                    color: palette.mutedText,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Switch.adaptive(
            value: value,
            activeThumbColor: AppColors.primaryGreen,
            onChanged: onChanged,
          ),
        ],
      ),
    );
  }
}

class _NavTile extends StatelessWidget {
  const _NavTile({
    required this.icon,
    required this.title,
    required this.onTap,
    this.destructive = false,
  });

  final IconData icon;
  final String title;
  final VoidCallback onTap;

  /// Sign-out and anything else that ends or removes something. Colours the
  /// row so it cannot be mistaken for another navigation item.
  final bool destructive;

  static const _destructive = Color(0xFFB3261E);

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;

    return Semantics(
      button: true,
      label: title,
      child: ExcludeSemantics(
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(AppRadii.listItem),
          child: Container(
            constraints: const BoxConstraints(minHeight: 48),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            child: Row(
              children: [
                Icon(
                  icon,
                  color: destructive ? _destructive : palette.goldText,
                  size: 20,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    title,
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                          fontSize: 13.5,
                          fontWeight:
                              destructive ? FontWeight.w700 : FontWeight.w600,
                          color: destructive ? _destructive : null,
                        ),
                  ),
                ),
                if (!destructive)
                  // chevron_left points "forward" under RTL.
                  Icon(
                    Icons.chevron_left_rounded,
                    size: 20,
                    color: palette.mutedText,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
