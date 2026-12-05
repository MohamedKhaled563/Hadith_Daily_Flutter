import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import '../../core/theme/app_palette.dart';
import '../../core/theme/app_text_styles.dart';
import '../../core/utils/arabic_numerals.dart';
import '../../core/widgets/app_background.dart';
import '../../core/widgets/app_empty_state.dart';
import '../../core/widgets/circle_icon_button.dart';
import '../../core/widgets/parchment_card.dart';
import '../../data/services/daily_pool_version.dart';

/// A submitter's own feedback loop: every message they've ever sent to the
/// community feed, whatever its current status, so approval/rejection is
/// something they can check rather than something that happens silently.
/// An approval also raises a local notification, which lands here when tapped
/// (SubmissionApprovalWatcher); a rejection is only ever seen on this screen.
/// No push notifications — the app has no server component (Spark plan,
/// no Cloud Functions), so this reads the same `communityMessages` docs
/// the rest of the app already does, filtered to `authorUid == me`.
class MySubmissionsScreen extends StatelessWidget {
  const MySubmissionsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final uid = FirebaseAuth.instance.currentUser?.uid;

    return AppScreen(
      child: Column(
        children: [
          const SizedBox(height: 8),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                CircleIconButton(
                  icon: Icons.chevron_right_rounded,
                  semanticLabel: 'رجوع',
                  onTap: () => Navigator.maybePop(context),
                ),
                Text('مشاركاتي',
                    style: textTheme.titleMedium?.copyWith(fontSize: 18)),
                const SizedBox(width: CircleIconButton.slot),
              ],
            ),
          ),
          const SizedBox(height: 16),
          Expanded(
            child: uid == null
                ? const AppEmptyState(
                    icon: Icons.person_off_rounded,
                    title: 'سجّل الدخول لعرض مشاركاتك',
                    subtitle: '',
                  )
                // No orderBy here on purpose — combining it with the
                // authorUid equality filter needs a composite index this
                // service account isn't provisioned to create, and a
                // client-side sort is plenty for one person's own message
                // count. Same approach the community feed already uses for
                // its "most liked" sort.
                : StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                    stream: FirebaseFirestore.instance
                        .collection('communityMessages')
                        .where('authorUid', isEqualTo: uid)
                        .snapshots(),
                    builder: (context, snapshot) {
                      if (snapshot.hasError) {
                        return const AppEmptyState(
                          icon: Icons.wifi_off_rounded,
                          title: 'تعذّر تحميل مشاركاتك',
                          subtitle: 'تحقق من الاتصال بالإنترنت وحاول مرة أخرى.',
                        );
                      }
                      if (!snapshot.hasData) {
                        return const Center(child: CircularProgressIndicator());
                      }
                      final docs = List<
                          QueryDocumentSnapshot<Map<String, dynamic>>>.from(
                        snapshot.data!.docs,
                      )..sort((a, b) {
                          final ta = a.data()['createdAt'] as Timestamp?;
                          final tb = b.data()['createdAt'] as Timestamp?;
                          if (ta == null || tb == null) return 0;
                          return tb.compareTo(ta);
                        });
                      if (docs.isEmpty) {
                        return const AppEmptyState(
                          icon: Icons.edit_note_rounded,
                          title: 'لم تشارك رسالة بعد',
                          subtitle: 'أول مشاركة منك ستظهر هنا بمجرد إرسالها.',
                        );
                      }
                      return ListView.separated(
                        padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
                        itemCount: docs.length,
                        separatorBuilder: (_, __) => const SizedBox(height: 14),
                        itemBuilder: (context, index) {
                          final data = docs[index].data();
                          return _SubmissionCard(
                            message: data['message'] as String? ?? '',
                            hadithNumber: data['hadithNumber'] as int? ?? 0,
                            status: data['status'] as String? ?? 'pending',
                            createdAt:
                                (data['createdAt'] as Timestamp?)?.toDate(),
                            timesShown:
                                (data['timesShown'] as num?)?.toInt() ?? 0,
                            likeCount:
                                (data['likeCount'] as num?)?.toInt() ?? 0,
                            inDailyMessages:
                                data[DailyPoolVersion.inDailyField] == true,
                          );
                        },
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

class _SubmissionCard extends StatelessWidget {
  const _SubmissionCard({
    required this.message,
    required this.hadithNumber,
    required this.status,
    required this.createdAt,
    this.timesShown = 0,
    this.likeCount = 0,
    this.inDailyMessages = false,
  });

  final String message;
  final int hadithNumber;
  final String status;
  final DateTime? createdAt;

  /// How many readers it reached as a daily message, and how many liked it.
  /// Shown, never scored: any signed-in device can raise timesShown.
  final int timesShown;
  final int likeCount;

  /// A moderator also made it one of رسائل اليوم, so every reader may get
  /// it, rather than only those who open the community's shares.
  final bool inDailyMessages;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;

    return ParchmentCard(
      showCornerOrnaments: false,
      showWatermark: false,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Flexible(
                child: Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    _StatusBadge(status: status),
                    if (status == 'approved' && inDailyMessages)
                      const _DailyBadge(),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Text(
                'الحديث ${toArabicDigits(hadithNumber)}',
                style: TextStyle(
                  fontFamily: kSans,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: palette.mutedText,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            message,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontFamily: kSans,
              fontSize: 14,
              height: 1.5,
              color: palette.bodyText,
            ),
          ),
          if (status == 'approved') ...[
            const SizedBox(height: 10),
            Text(
              reachLine(
                timesShown: timesShown,
                likeCount: likeCount,
                inDailyMessages: inDailyMessages,
              ),
              style: TextStyle(
                fontFamily: kSans,
                fontSize: 12.5,
                height: 1.4,
                fontWeight: FontWeight.w700,
                color: palette.goldText,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// How far an approved message has gone, in words.
///
/// [timesShown] counts only its turns as one of رسائل اليوم, so a post that
/// is a share only, and was never one of them, is spoken of as a share.
@visibleForTesting
String reachLine({
  required int timesShown,
  required int likeCount,
  required bool inDailyMessages,
}) {
  final likes = likeCount == 0 ? '' : ' · أعجبت ${toArabicDigits(likeCount)}';
  if (timesShown == 0) {
    return inDailyMessages
        ? 'لم تصل إلى أحد بعد، وستأخذ دورها بين رسائل اليوم$likes'
        : 'منشورة بين مشاركات مجتمع الحديث$likes';
  }
  final readers = timesShown == 1
      ? 'وصلت إلى قارئ واحد'
      : 'وصلت إلى ${toArabicDigits(timesShown)} قارئ';
  return '$readers$likes';
}

/// «ضمن رسائل اليوم», beside «مقبولة», on a post a moderator also made one
/// of the daily messages.
class _DailyBadge extends StatelessWidget {
  const _DailyBadge();

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final fg = palette.goldText;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: palette.goldWash,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: fg.withValues(alpha: 0.35)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.wb_sunny_outlined, size: 13, color: fg),
          const SizedBox(width: 5),
          Text(
            'ضمن رسائل اليوم',
            style: TextStyle(
              fontFamily: kSans,
              fontSize: 11.5,
              fontWeight: FontWeight.w700,
              color: fg,
            ),
          ),
        ],
      ),
    );
  }
}

class _StatusBadge extends StatelessWidget {
  const _StatusBadge({required this.status});

  final String status;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;

    // Was one hardcoded colour per status on a 12%-alpha wash of itself, with
    // no dark variant: 2.02:1 at the worst. Now the semantic roles, which
    // carry a legible pair per theme. The leading icon is there so status
    // does not rest on hue alone.
    late final Color bg;
    late final Color fg;
    late final IconData icon;
    late final String label;

    switch (status) {
      case 'approved':
        bg = palette.successWash;
        fg = palette.success;
        icon = Icons.check_circle_outline_rounded;
        label = 'مقبولة';
      case 'rejected':
        bg = palette.dangerWash;
        fg = palette.danger;
        icon = Icons.cancel_outlined;
        label = 'غير مقبولة';
      default:
        bg = palette.warningWash;
        fg = palette.warning;
        icon = Icons.hourglass_empty_rounded;
        label = 'قيد المراجعة';
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(20),
        // The wash alone is close in luminance to the card behind it; the rim
        // is what makes the badge read as its own object.
        border: Border.all(color: fg.withValues(alpha: 0.35)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: fg),
          const SizedBox(width: 5),
          Text(
            label,
            style: TextStyle(
              fontFamily: kSans,
              fontSize: 11.5,
              fontWeight: FontWeight.w700,
              color: fg,
            ),
          ),
        ],
      ),
    );
  }
}
