import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/auth/sign_in_gate.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_palette.dart';
import '../../core/theme/app_text_styles.dart';
import '../../core/utils/app_motion.dart';
import '../../core/utils/arabic_numerals.dart';
import '../../core/widgets/app_background.dart';
import '../../core/widgets/app_empty_state.dart';
import '../../core/widgets/app_snack.dart';
import '../../core/widgets/asset_helper.dart';
import '../../core/widgets/bottom_navigation.dart';
import '../../core/widgets/circle_icon_button.dart';
import '../../core/widgets/parchment_card.dart';
import '../../core/widgets/smooth_page_route.dart';
import '../../core/widgets/tap_target.dart';
import '../../data/models/hadith.dart';
import '../../data/models/insight.dart';
import '../../data/repositories/hadith_repository.dart';
import '../hadith/hadith_detail_screen.dart';
import '../messages/daily_message_screen.dart';

/// The saved list as a page of its own, opened from «محفوظاتي» in the
/// drawer. That counter used to be a number with nothing behind it, while
/// «مشاركاتي» beside it opened its list (QA PT-021 / ISSUE-005).
class SavedItemsPage extends StatelessWidget {
  const SavedItemsPage({super.key});

  @override
  Widget build(BuildContext context) => AppScreen(
        child: FavoritesScreen(onBack: () => Navigator.maybePop(context)),
      );
}

/// A tab inside [HomeScreen]'s IndexedStack — the host supplies the Scaffold
/// and the background. [SavedItemsPage] hosts it as a page of its own.
class FavoritesScreen extends StatefulWidget {
  const FavoritesScreen({
    super.key,
    this.onOpenDrawer,
    this.onBack,
    this.showHeader = true,
  });

  final VoidCallback? onOpenDrawer;

  /// Shows a back button in the header instead of the menu, for the page
  /// opened from «محفوظاتي» in the drawer.
  final VoidCallback? onBack;

  /// False inside the journey tab, which supplies the title itself.
  final bool showHeader;

  @override
  State<FavoritesScreen> createState() => _FavoritesScreenState();
}

class _FavoritesScreenState extends State<FavoritesScreen> {
  final HadithRepository _repo = HadithRepository();

  /// Which list is showing. Deliberately not just 0: the screen used to open
  /// on "today's messages" whether or not it had any, so a reader with three
  /// saved hadiths and no saved messages landed on an empty tab.
  int? _selectedCategory;

  int _resolvedCategory(int insights, int hadiths) {
    final chosen = _selectedCategory;
    if (chosen != null) return chosen;
    return insights == 0 && hadiths > 0 ? 1 : 0;
  }

  @override
  void initState() {
    super.initState();
    // Kept mounted in HomeScreen's IndexedStack, so it has to hear about
    // favourites changing elsewhere — including the account's list arriving
    // after sign-in, or clearing on sign-out.
    _repo.favoritesListenable.addListener(_onFavoritesChanged);
  }

  @override
  void dispose() {
    _repo.favoritesListenable.removeListener(_onFavoritesChanged);
    super.dispose();
  }

  void _onFavoritesChanged() {
    if (mounted) setState(() {});
  }

  void _copyText(String text) {
    Clipboard.setData(ClipboardData(text: text));
    showAppSnack(context, 'تم نسخ النص', tone: SnackTone.success);
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final textTheme = Theme.of(context).textTheme;

    final favoriteInsights = _repo.getFavoriteInsights();
    final favoriteHadiths = _repo.getFavoriteHadiths();
    final selected =
        _resolvedCategory(favoriteInsights.length, favoriteHadiths.length);

    return Column(
      children: [
        if (widget.showHeader) ...[
          const SizedBox(height: 6),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 6),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                if (widget.onBack != null)
                  CircleIconButton(
                    icon: Icons.chevron_right_rounded,
                    semanticLabel: 'رجوع',
                    onTap: widget.onBack!,
                  )
                else if (widget.onOpenDrawer != null)
                  CircleIconButton(
                    icon: Icons.menu_rounded,
                    semanticLabel: 'فتح قائمة الإعدادات',
                    onTap: widget.onOpenDrawer!,
                  )
                else
                  const SizedBox(width: CircleIconButton.slot),
                Flexible(
                  child: Semantics(
                    header: true,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          'المفضلة والمحفوظات',
                          textAlign: TextAlign.center,
                          style: textTheme.titleMedium?.copyWith(
                            fontSize: 18,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                        const SizedBox(height: 2),
                        AssetHelper.assetOrFallback(
                          assetPath: 'assets/images/golden_divider.png',
                          width: 80,
                          height: 10,
                          fallback: Container(
                            width: 40,
                            height: 1.5,
                            color: const Color(0xFFD6BE88),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: CircleIconButton.slot),
              ],
            ),
          ),
          const SizedBox(height: 12),
        ],

        // Favourites belong to an account, so a guest has none to list —
        // say why, and offer the way in, rather than an empty tab that tells
        // them to tap a bookmark that will only ask them to sign in anyway.
        if (!_repo.hasFavoritesAccount)
          Expanded(
            child: AppEmptyState(
              icon: Icons.bookmark_border_rounded,
              title: 'مفضلتك تُحفظ في حسابك',
              subtitle: 'سجّل الدخول لتحفظ الرسائل والأحاديث التي تلامس قلبك، '
                  'وتجدها على أي جهاز تدخل منه.',
              actionLabel: 'تسجيل الدخول',
              actionIcon: Icons.login_rounded,
              onAction: () =>
                  requireSignIn(context, reason: kFavoritesSignInReason),
            ),
          )
        else ...[
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Container(
              padding: const EdgeInsets.all(4),
              decoration: BoxDecoration(
                color: palette.surfaceSunken,
                borderRadius: BorderRadius.circular(AppRadii.pill),
                border: Border.all(color: palette.cardBorder),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: _CategoryTab(
                      // Not "رسائل اليوم": this list holds community
                      // reflections as well now, and calling them today's
                      // messages was only accurate while they were the only
                      // thing that could be saved.
                      title:
                          'الرسائل (${toArabicDigits(favoriteInsights.length)})',
                      // The leaf, which is what marks a message everywhere
                      // else in the app — paired against the book for the
                      // hadiths. Both concrete objects, like the tab beside
                      // it; a sparkle here said nothing about the contents.
                      icon: Icons.eco_rounded,
                      isSelected: selected == 0,
                      onTap: () => setState(() => _selectedCategory = 0),
                    ),
                  ),
                  Expanded(
                    child: _CategoryTab(
                      title:
                          'الأحاديث (${toArabicDigits(favoriteHadiths.length)})',
                      icon: Icons.menu_book_rounded,
                      isSelected: selected == 1,
                      onTap: () => setState(() => _selectedCategory = 1),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          Expanded(
            child: selected == 0
                ? _buildInsightsList(favoriteInsights)
                : _buildHadithsList(favoriteHadiths),
          ),
        ],
      ],
    );
  }

  Widget _buildInsightsList(List<Insight> items) {
    if (items.isEmpty) {
      return const AppEmptyState(
        title: 'لا توجد رسائل محفوظة بعد',
        subtitle:
            'اضغط على أيقونة الإشارة المرجعية في أي رسالة — من رسائل اليوم '
            'أو من مجتمع الحديث — لتحفظها هنا وترجع إليها متى شئت.',
      );
    }

    return ListView.separated(
      padding: EdgeInsets.fromLTRB(
        20,
        4,
        20,
        30 + BottomNavigation.reservedHeight(context),
      ),
      itemCount: items.length,
      separatorBuilder: (_, __) => const SizedBox(height: 16),
      itemBuilder: (context, index) {
        final insight = items[index];
        final hadith = _repo.getByNumber(insight.hadithNumber);
        final palette = context.palette;

        // The card itself opens the message, which is what tapping a saved
        // message is obviously meant to do. It used to do nothing at all —
        // the only way in was a 20px fullscreen glyph tucked between two
        // other icons — so the card looked interactive and was not.
        // The controls inside keep working: their own hit tests are opaque,
        // so they win the gesture arena before this one sees the tap.
        return PressableSurface(
          onTap: () => _openMessage(insight, hadith),
          semanticLabel: 'افتح الرسالة كاملة',
          child: ParchmentCard(
            padding: const EdgeInsets.all(18),
            showCornerOrnaments: false,
            showWatermark: false,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    _CategoryPill(label: insight.category),
                    TapTarget(
                      onTap: () {
                        AppHaptics.toggle();
                        setState(
                          () => _repo.toggleFavoriteInsight(insight),
                        );
                        // Removing something the reader deliberately saved is
                        // the one place in this screen worth an undo: it used
                        // to fire a one-second snack with nothing on it, and
                        // the only way back was to find the message again.
                        showAppSnack(
                          context,
                          'تمت الإزالة من المحفوظات',
                          action: undoAction(context, () {
                            setState(
                              () => _repo.toggleFavoriteInsight(insight),
                            );
                          }),
                        );
                      },
                      semanticLabel: 'إزالة الرسالة من المحفوظات',
                      toggled: true,
                      // Unsaving is reversible and low-stakes — the app's usual
                      // gold, not the red reserved for destructive actions like
                      // signing out.
                      child: Icon(
                        Icons.bookmark_remove_rounded,
                        size: 22,
                        color: palette.goldText,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Text(
                  '« ${insight.displayMessage} »',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontFamily: kSans,
                    fontSize: 16,
                    height: AppLeading.body,
                    fontWeight: FontWeight.w700,
                    color: palette.bodyText,
                  ),
                ),
                const SizedBox(height: 14),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    if (hadith != null)
                      TapTarget(
                        onTap: () => Navigator.push(
                          context,
                          appPageRoute(
                            child: HadithDetailScreen(hadith: hadith),
                          ),
                        ),
                        semanticLabel:
                            'افتح الحديث ${toArabicDigits(hadith.number)}',
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 6,
                          ),
                          decoration: BoxDecoration(
                            color: palette.surface,
                            borderRadius: BorderRadius.circular(AppRadii.pill),
                            border: Border.all(color: palette.cardBorder),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.menu_book_rounded,
                                size: 13,
                                color: palette.goldText,
                              ),
                              const SizedBox(width: 5),
                              Text(
                                'الحديث ${toArabicDigits(hadith.number)}',
                                style: TextStyle(
                                  fontFamily: kSans,
                                  fontSize: 11.5,
                                  height: AppLeading.chrome,
                                  fontWeight: FontWeight.w700,
                                  color: palette.goldText,
                                ),
                              ),
                            ],
                          ),
                        ),
                      )
                    else
                      const SizedBox.shrink(),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        // The fullscreen glyph that used to sit here is
                        // gone: the card itself now does what it did, and
                        // leaving it would be a second control for one action.
                        TapTarget(
                          onTap: () => _copyText(
                            '« ${insight.displayMessage} »\n— تطبيق «حدّثنا»',
                          ),
                          semanticLabel: 'نسخ الرسالة',
                          child: Icon(
                            Icons.copy_rounded,
                            size: 18,
                            color: palette.goldText,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  void _openMessage(Insight insight, Hadith? hadith) {
    Navigator.push(
      context,
      appMessageRoute(
        child: DailyMessageScreen(insight: insight, hadith: hadith),
      ),
    );
  }

  Widget _buildHadithsList(List<Hadith> items) {
    if (items.isEmpty) {
      return const AppEmptyState(
        icon: Icons.menu_book_rounded,
        title: 'لا توجد أحاديث محفوظة بعد',
        subtitle:
            'تصفح قائمة الأربعين النووية واضغط على علامة المفضلة لأي حديث لتحفظه هنا وتصل إليه سريعاً.',
      );
    }

    return ListView.separated(
      padding: EdgeInsets.fromLTRB(
        20,
        4,
        20,
        30 + BottomNavigation.reservedHeight(context),
      ),
      itemCount: items.length,
      separatorBuilder: (_, __) => const SizedBox(height: 14),
      itemBuilder: (context, index) {
        final hadith = items[index];
        final palette = context.palette;

        return ParchmentCard(
          padding: const EdgeInsets.all(16),
          showCornerOrnaments: false,
          showWatermark: false,
          onTap: () => Navigator.push(
            context,
            appPageRoute(child: HadithDetailScreen(hadith: hadith)),
          ),
          semanticLabel:
              'الحديث ${toArabicDigits(hadith.number)}: ${hadith.title}',
          child: Row(
            children: [
              Container(
                width: 44,
                height: 44,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: palette.surface,
                  border: Border.all(color: palette.cardBorderStrong),
                ),
                child: Text(
                  toArabicDigits(hadith.number),
                  style: TextStyle(
                    fontFamily: kSans,
                    fontSize: 16,
                    height: AppLeading.chrome,
                    fontWeight: FontWeight.w700,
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
                      hadith.title,
                      style: TextStyle(
                        fontFamily: kSans,
                        fontSize: 15,
                        height: AppLeading.chrome,
                        fontWeight: FontWeight.w700,
                        color: palette.bodyText,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      hadith.reference,
                      style: TextStyle(
                        fontFamily: kSans,
                        fontSize: 12,
                        height: AppLeading.chrome,
                        color: palette.mutedText,
                      ),
                    ),
                  ],
                ),
              ),
              TapTarget(
                onTap: () => setState(
                  () => _repo.toggleFavoriteHadith(hadith.number),
                ),
                semanticLabel: 'إزالة الحديث من المفضلة',
                toggled: true,
                child: const Icon(
                  Icons.bookmark_remove_rounded,
                  size: 22,
                  color: Color(0xFFB3261E),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _CategoryTab extends StatelessWidget {
  const _CategoryTab({
    required this.title,
    required this.icon,
    required this.isSelected,
    required this.onTap,
  });

  final String title;
  final IconData icon;
  final bool isSelected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;

    return TapTarget(
      onTap: onTap,
      semanticLabel: title,
      selected: isSelected,
      minSize: 44,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        width: double.infinity,
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 6),
        // The chosen tab as on رحلتي's own switch: raised, with a gold edge.
        decoration: BoxDecoration(
          color: isSelected ? palette.parchmentTop : Colors.transparent,
          borderRadius: BorderRadius.circular(AppRadii.pill),
          border: Border.all(
            color: isSelected
                ? palette.ornamentGold.withValues(alpha: .55)
                : Colors.transparent,
          ),
          boxShadow: isSelected
              ? [
                  BoxShadow(
                    color: palette.ornamentGold.withValues(alpha: .22),
                    blurRadius: 8,
                    offset: const Offset(0, 2),
                  ),
                ]
              : null,
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              icon,
              size: 16,
              color: isSelected ? palette.goldText : palette.mutedText,
            ),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontFamily: kSans,
                  fontSize: 13,
                  height: AppLeading.chrome,
                  fontWeight: isSelected ? FontWeight.w800 : FontWeight.w600,
                  color: isSelected ? palette.goldText : palette.mutedText,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CategoryPill extends StatelessWidget {
  const _CategoryPill({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(AppRadii.pill),
        border: Border.all(color: palette.cardBorder),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.eco_rounded, size: 12, color: palette.goldText),
          const SizedBox(width: 4),
          Text(
            label,
            style: TextStyle(
              fontFamily: kSans,
              fontSize: 11,
              height: AppLeading.chrome,
              fontWeight: FontWeight.w700,
              color: palette.goldText,
            ),
          ),
        ],
      ),
    );
  }
}
