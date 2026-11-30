import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/app_links.dart';
import '../../core/auth/sign_in_gate.dart';
import '../../core/share/share_sheet.dart';
import '../../core/theme/app_colors.dart';
import '../../core/theme/app_palette.dart';
import '../../core/theme/app_text_styles.dart';
import '../../core/utils/app_motion.dart';
import '../../core/utils/arabic_numerals.dart';
import '../../core/widgets/app_snack.dart';
import '../../core/widgets/asset_helper.dart';
import '../../core/widgets/entrance.dart';
import '../../core/widgets/like_counter.dart';
import '../../core/widgets/parchment_card.dart';
import '../../core/widgets/smooth_page_route.dart';
import '../../core/widgets/tap_target.dart';
import '../../data/journey/journey_repository.dart';
import '../../data/models/hadith.dart';
import '../../data/models/insight.dart';
import '../../data/repositories/hadith_repository.dart';
import '../../data/services/daily_tip_service.dart';
import '../../data/services/message_like_service.dart';
import '../hadith/hadith_detail_screen.dart';

/// One message plus the hadith it hangs off, if that hadith resolved
/// locally.
@immutable
class DailyMessageEntry {
  const DailyMessageEntry({required this.insight, this.hadith});

  final Insight insight;
  final Hadith? hadith;
}

/// The message card and the controls that act on it — bookmark, share, copy
/// and, where the insight has a backing doc, the like counter.
///
/// Lives here rather than inside a message screen because there are two
/// places a message is shown: today's window (the day's set, opened from the
/// home emblem) and its own screen (a bookmarked one, from favourites). One
/// implementation so the two cannot drift apart.
class DailyMessageCard extends StatefulWidget {
  const DailyMessageCard({
    super.key,
    required this.entry,
    this.heroTag,
    this.footer,
    this.fillHeight = false,
    this.countsAsRead = true,
  });

  final DailyMessageEntry entry;

  /// Fill the height given instead of sizing to the message.
  ///
  /// This is what keeps the screen still. Sized to content, a short message
  /// and a long one produce cards of very different heights, so the toolbar
  /// and the day's button move up and down as the reader moves through the
  /// day, and a long message pushes both off the bottom into a scroll. Told
  /// to fill instead, the card takes all the room left over, the controls
  /// sit at fixed positions under it, and the message text is fitted to the
  /// space rather than the space to the text.
  final bool fillHeight;

  /// Hero tag for the emblem at the top of the card, when this card is the
  /// destination of a flight. Null where there is no flight — notably a
  /// message that arrived by "رسالة أخرى" rather than from the home emblem,
  /// and two live Heroes sharing a tag would assert.
  final String? heroTag;

  /// Shown under the controls. Today's window puts the day's next step here.
  final Widget? footer;

  /// Whether staying with this message counts as the day's first step. False
  /// for a saved message reopened from favourites, which is not today's.
  final bool countsAsRead;

  /// How long a message must stay open to count as read.
  static const readDelay = Duration(seconds: 4);

  @override
  State<DailyMessageCard> createState() => _DailyMessageCardState();
}

class _DailyMessageCardState extends State<DailyMessageCard> {
  final HadithRepository _repo = HadithRepository();

  Insight get _insight => widget.entry.insight;
  Hadith? get _hadith => widget.entry.hadith;

  // Read live rather than cached: the account's favourites can land after
  // the card is built (right after signing in).
  bool get _isBookmarked => _repo.isInsightFavorite(_insight);

  Timer? _readTimer;

  void _markRead() {
    final insight = _insight;
    JourneyRepository().recordMessageRead(
      insight.id.isNotEmpty ? insight.id : 'hadith-${insight.hadithNumber}',
      hadithNumber: insight.hadithNumber,
    );
  }

  @override
  void initState() {
    super.initState();
    _repo.favoritesListenable.addListener(_onFavoritesChanged);
    if (widget.countsAsRead) {
      _readTimer = Timer(DailyMessageCard.readDelay, _markRead);
    }
  }

  @override
  void dispose() {
    _readTimer?.cancel();
    _repo.favoritesListenable.removeListener(_onFavoritesChanged);
    super.dispose();
  }

  void _onFavoritesChanged() {
    if (mounted) setState(() {});
  }

  String get _shareText {
    final link = AppLinks.storeLink;
    return '« ${_insight.displayMessage} »\n\n'
        'المرتبط بـ: ${_hadith?.title ?? 'حديث نبوي شريف'}\n'
        'من تطبيق: طيّب قلبك - هدي النبوة'
        '${link == null ? '' : '\n$link'}';
  }

  void _copyMessageText() {
    Clipboard.setData(ClipboardData(text: _shareText));
    showAppSnack(context, 'تم نسخ نص الرسالة', tone: SnackTone.success);
  }

  Future<void> _toggleBookmark() async {
    if (!await requireSignIn(context, reason: kFavoritesSignInReason)) return;
    if (!mounted) return;
    AppHaptics.toggle();
    setState(() => _repo.toggleFavoriteInsight(_insight));

    showAppSnack(
      context,
      _isBookmarked ? 'تم حفظ الرسالة في المفضلة' : 'تمت الإزالة من المفضلة',
      tone: _isBookmarked ? SnackTone.success : SnackTone.neutral,
      action: _isBookmarked ? null : undoAction(context, _toggleBookmark),
    );
  }

  void _showSharePreview() {
    showShareSheet(
      context: context,
      message: _insight.displayMessage,
      hadithTitle: _hadith?.title,
      hadithNumber: _hadith == null ? null : toArabicDigits(_hadith!.number),
      category: _insight.category,
    );
  }

  Widget get _toolbar => _insight.isLikeable
      ? _LiveMessageToolbar(
          insight: _insight,
          isBookmarked: _isBookmarked,
          onBookmark: _toggleBookmark,
          onShare: _showSharePreview,
          onCopy: _copyMessageText,
        )
      : _MessageToolbar(
          isBookmarked: _isBookmarked,
          likes: null,
          isLiked: false,
          onBookmark: _toggleBookmark,
          onShare: _showSharePreview,
          onCopy: _copyMessageText,
          onLike: null,
        );

  @override
  Widget build(BuildContext context) {
    if (!widget.fillHeight) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _buildCard(),
          const SizedBox(height: 14),
          _toolbar,
          if (widget.footer != null) ...[
            const SizedBox(height: 16),
            widget.footer!,
          ],
        ],
      );
    }

    // The controls are laid out last and keep their own height, so whatever
    // is left goes to the card. Their distance from the bottom of the screen
    // is then the same on every message.
    return Column(
      children: [
        Expanded(child: _buildCard()),
        const SizedBox(height: 14),
        _toolbar,
        if (widget.footer != null) ...[
          const SizedBox(height: 14),
          widget.footer!,
        ],
      ],
    );
  }

  Widget _buildCard() {
    final palette = context.palette;

    final emblem = Container(
      width: 56,
      height: 56,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: palette.surface,
        border: Border.all(color: palette.cardBorderStrong, width: 1.5),
      ),
      child: Center(
        child: AssetHelper.assetOrFallback(
          assetPath: 'assets/images/heart_leaf_emblem.png',
          width: 34,
          height: 34,
          fallback: const Icon(
            Icons.favorite_rounded,
            color: AppColors.primaryGreen,
            size: 26,
          ),
        ),
      ),
    );

    final messageStyle = TextStyle(
      fontFamily: kSans,
      fontSize: 20,
      height: AppLeading.scripture,
      fontWeight: FontWeight.w800,
      color: palette.bodyText,
    );

    return Entrance(
      child: ParchmentCard(
        elevated: true,
        showBotanicals: true,
        padding: EdgeInsets.all(widget.fillHeight ? 18 : 22),
        child: Column(
          mainAxisSize: widget.fillHeight ? MainAxisSize.max : MainAxisSize.min,
          children: [
            widget.heroTag == null
                ? emblem
                : Hero(tag: widget.heroTag!, child: emblem),
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
              decoration: BoxDecoration(
                color: palette.surface,
                borderRadius: BorderRadius.circular(AppRadii.pill),
                border: Border.all(color: palette.cardBorder, width: 1.1),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  AssetHelper.assetOrFallback(
                    assetPath: 'assets/images/leaf_accent.png',
                    width: 14,
                    height: 14,
                    fallback: Icon(
                      Icons.eco_rounded,
                      size: 14,
                      color: palette.goldText,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    _insight.category,
                    style: TextStyle(
                      fontFamily: kSans,
                      fontSize: 12.5,
                      height: AppLeading.chrome,
                      fontWeight: FontWeight.w700,
                      color: palette.goldText,
                    ),
                  ),
                ],
              ),
            ),
            GoldDivider(compact: widget.fillHeight),
            if (widget.fillHeight)
              Expanded(
                child: Center(
                  child: _FittedMessage(
                    text: '« ${_insight.displayMessage} »',
                    style: messageStyle,
                  ),
                ),
              )
            else
              Text(
                '« ${_insight.displayMessage} »',
                textAlign: TextAlign.center,
                style: messageStyle,
              ),
            GoldDivider(compact: widget.fillHeight),
            const SizedBox(height: 2),
            if (_hadith != null) ...[
              _HadithLinkPill(
                hadith: _hadith!,
                onTap: () => Navigator.push(
                  context,
                  appPageRoute(child: HadithDetailScreen(hadith: _hadith!)),
                ),
              ),
              const SizedBox(height: 4),
            ],
          ],
        ),
      ),
    );
  }
}

/// Streams the live like count + this device's own like status from
/// [MessageLikeService] and feeds them into [_MessageToolbar] — split out
/// from it so a non-likeable insight (see [Insight.isLikeable]) never has to
/// touch Firestore at all.
class _LiveMessageToolbar extends StatefulWidget {
  const _LiveMessageToolbar({
    required this.insight,
    required this.isBookmarked,
    required this.onBookmark,
    required this.onShare,
    required this.onCopy,
  });

  final Insight insight;
  final bool isBookmarked;
  final VoidCallback onBookmark;
  final VoidCallback onShare;
  final VoidCallback onCopy;

  @override
  State<_LiveMessageToolbar> createState() => _LiveMessageToolbarState();
}

class _LiveMessageToolbarState extends State<_LiveMessageToolbar> {
  final _likeService = MessageLikeService();

  // Made once per message, not in build: a stream built in build
  // re-subscribes on every setState — and the like tap itself is a setState
  // — so the toolbar briefly read "not liked, 0 likes" between the tap and
  // the new subscription's first answer.
  late Stream<int> _likeCount;
  late Stream<bool> _likeStatus;

  @override
  void initState() {
    super.initState();
    _subscribe();
  }

  @override
  void didUpdateWidget(_LiveMessageToolbar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.insight.id != widget.insight.id ||
        oldWidget.insight.sourceCollection != widget.insight.sourceCollection) {
      _subscribe();
      _optimisticLiked = null;
    }
  }

  void _subscribe() {
    final collection = widget.insight.sourceCollection;
    final id = widget.insight.id;
    _likeCount = _likeService.likeCount(collection, id);
    _likeStatus = _likeService.likeStatus(collection, id);
  }

  // Optimistic "have I liked this". MessageLikeService.setLiked is a plain
  // batch, which the likeStatus()/likeCount() streams below echo from the
  // local cache almost at once — this only bridges the frame or two before
  // they do. (It used to cover a whole server round trip, back when likes
  // were a transaction, which is never applied locally ahead of the
  // server.) Cleared once the live stream confirms the same value, so a
  // like from another device still always wins.
  bool? _optimisticLiked;

  Future<void> _handleLike(bool serverLiked) async {
    // Liking is one of the three things that needs to know who you are — the
    // like doc is keyed by uid so it follows the reader between devices.
    if (!await requireSignIn(
      context,
      reason: 'سجّل الدخول ليبقى إعجابك محفوظاً على كل أجهزتك',
    )) {
      return;
    }
    if (!mounted) return;
    final next = !(_optimisticLiked ?? serverLiked);
    setState(() => _optimisticLiked = next);
    // Issued, not awaited: the batch is in the local cache already and the
    // streams echo it within a frame; offline it waits for the connection.
    // The future only settles on the server's verdict, so it is watched
    // for a rejection rather than held behind.
    unawaited(_likeService
        .setLiked(
      widget.insight.sourceCollection,
      widget.insight.id,
      liked: next,
    )
        .catchError((Object error) {
      if (!mounted) return;
      setState(() => _optimisticLiked = null);
      // Removed from the dashboard after today's messages were chosen. Trying
      // again would only fail again, so say what happened and replace it.
      final gone = error is FirebaseException && error.code == 'not-found';
      if (gone) unawaited(DailyTipService().repairToday());
      showAppSnack(
        context,
        gone
            ? 'لم تعد هذه الرسالة متاحة، وستجد غيرها مكانها في المرة القادمة'
            : 'تعذّر تسجيل الإعجاب، حاول مجدداً',
        tone: gone ? SnackTone.warning : SnackTone.danger,
      );
    }));
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<int>(
      stream: _likeCount,
      builder: (context, likeCountSnap) {
        return StreamBuilder<bool>(
          stream: _likeStatus,
          builder: (context, likedSnap) {
            final serverLiked = likedSnap.data ?? false;
            if (_optimisticLiked != null && _optimisticLiked == serverLiked) {
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted && _optimisticLiked == serverLiked) {
                  setState(() => _optimisticLiked = null);
                }
              });
            }
            final isLiked = _optimisticLiked ?? serverLiked;
            final serverCount = likeCountSnap.data ?? 0;
            final displayedLikes = serverCount +
                (_optimisticLiked != null && _optimisticLiked != serverLiked
                    ? (_optimisticLiked! ? 1 : -1)
                    : 0);

            return _MessageToolbar(
              isBookmarked: widget.isBookmarked,
              likes: displayedLikes,
              isLiked: isLiked,
              onBookmark: widget.onBookmark,
              onShare: widget.onShare,
              onCopy: widget.onCopy,
              onLike: () => _handleLike(serverLiked),
            );
          },
        );
      },
    );
  }
}

/// A floating toolbar below the message card: the like counter on the right
/// (omitted when [likes] is null — the insight has nothing to like against,
/// see [Insight.isLikeable]), bookmark/share/copy grouped on the left,
/// separated by a hairline divider.
class _MessageToolbar extends StatelessWidget {
  const _MessageToolbar({
    required this.isBookmarked,
    required this.likes,
    required this.isLiked,
    required this.onBookmark,
    required this.onShare,
    required this.onCopy,
    required this.onLike,
  });

  final bool isBookmarked;
  final int? likes;
  final bool isLiked;
  final VoidCallback onBookmark;
  final VoidCallback onShare;
  final VoidCallback onCopy;
  final VoidCallback? onLike;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: palette.surface,
        borderRadius: BorderRadius.circular(AppRadii.pill),
        border: Border.all(color: palette.cardBorder),
        boxShadow: AppElevation.card,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          // First child sits at the START edge — the right, in RTL — which
          // is where the like counter belongs.
          if (likes != null && onLike != null) ...[
            LikeCounter(likes: likes!, isLiked: isLiked, onTap: onLike!),
            const SizedBox(width: 14),
            Container(width: 1, height: 22, color: palette.cardBorder),
            const SizedBox(width: 14),
          ],
          _CardActionIcon(
            icon: isBookmarked
                ? Icons.bookmark_rounded
                : Icons.bookmark_border_rounded,
            semanticLabel: 'حفظ الرسالة في المفضلة',
            toggled: isBookmarked,
            onTap: onBookmark,
          ),
          const SizedBox(width: 10),
          _CardActionIcon(
            icon: Icons.ios_share_rounded,
            semanticLabel: 'مشاركة البطاقة كصورة',
            onTap: onShare,
          ),
          const SizedBox(width: 10),
          _CardActionIcon(
            icon: Icons.copy_rounded,
            semanticLabel: 'نسخ نص الرسالة',
            onTap: onCopy,
          ),
        ],
      ),
    );
  }
}

/// A small round icon action clustered on the message toolbar — copy, share,
/// bookmark, all together rather than split between the card and the screen
/// header.
class _CardActionIcon extends StatelessWidget {
  const _CardActionIcon({
    required this.icon,
    required this.semanticLabel,
    required this.onTap,
    this.toggled = false,
  });

  final IconData icon;
  final String semanticLabel;
  final VoidCallback onTap;
  final bool toggled;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;

    return TapTarget(
      onTap: onTap,
      semanticLabel: semanticLabel,
      toggled: toggled,
      child: Container(
        padding: const EdgeInsets.all(7),
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: toggled ? palette.surfaceSunken : palette.surface,
          border: Border.all(
            color: toggled ? palette.cardBorderStrong : palette.cardBorder,
            width: 1.1,
          ),
        ),
        child: Icon(icon, size: 17, color: palette.goldText),
      ),
    );
  }
}

/// How a message is set inside the card: its size and weight, the width its
/// lines are evened out to, and whether it is long enough to scroll.
///
/// The messages are reader-submitted and admin-curated, so their length is
/// not controlled: some are a line, some are a short paragraph. The card
/// fills a set height so the controls under it never move, and the message
/// is fitted to that space rather than the space to the message.
///
/// It used to be fitted as tightly as it would go: started at 30 and shrunk
/// in half-point steps until it filled the room. Every message came out at a
/// size of its own, most of them at the top of the range, and a medium one
/// grew until it pressed against the dividers. It looked like a poster, and
/// a different poster on every message. Now it steps down a short ladder of
/// sizes, stops while there is still air around it, and evens its lines out
/// so a word is not left alone on the last one.
@immutable
class MessageFit {
  const MessageFit({
    required this.fontSize,
    required this.fontWeight,
    required this.width,
    required this.scrolls,
  });

  final double fontSize;
  final FontWeight? fontWeight;

  /// Narrower than the room available when that evens the lines out.
  final double width;

  /// Still too tall at the smallest size: a genuinely long message, which
  /// scrolls inside the card rather than shrinking past readability.
  final bool scrolls;

  /// The sizes a message may be set at, largest first. A message takes the
  /// first one that fits, so every message lands on one of these and the
  /// card reads the same from one message to the next.
  ///
  /// The top sits between a section title (22) and a screen title (28): the
  /// message is the most important line on the card, but it is not a
  /// headline.
  static const sizes = [24.0, 21.0, 18.0, 16.0];

  /// How much of the room a message may fill before it steps down a size,
  /// so there is always air between it and the dividers.
  static const fillShare = 0.8;

  /// The most a message is ever drawn at once the reading-size setting is
  /// applied. The setting still makes the text larger; it just cannot turn a
  /// short message into a poster.
  static const maxRenderedSize = 30.0;

  /// From this drawn size up, extra-bold stops reading as emphasis and
  /// starts reading as shouting, so the weight comes down a step.
  static const lighterFrom = 21.0;

  static MessageFit choose({
    required String text,
    required TextStyle style,
    required double maxWidth,
    required double maxHeight,
    required TextDirection direction,
    required TextScaler scaler,
  }) {
    final painter = TextPainter(
      textDirection: direction,
      textAlign: TextAlign.center,
      textScaler: scaler,
    );

    FontWeight? weightAt(double size) =>
        scaler.scale(size) >= lighterFrom ? FontWeight.w700 : style.fontWeight;

    double capped(double size) {
      final drawn = scaler.scale(size);
      return drawn > maxRenderedSize ? size * maxRenderedSize / drawn : size;
    }

    void layoutAt(double size, double width) {
      painter
        ..text = TextSpan(
          text: text,
          style: style.copyWith(fontSize: size, fontWeight: weightAt(size)),
        )
        ..layout(maxWidth: width);
    }

    try {
      double? chosen;
      for (final step in sizes) {
        final size = capped(step);
        layoutAt(size, maxWidth);
        if (painter.height <= maxHeight * fillShare) {
          chosen = size;
          break;
        }
      }
      // Nothing left room to spare: take the smallest size, which may still
      // fit the whole room without scrolling.
      if (chosen == null) {
        chosen = capped(sizes.last);
        layoutAt(chosen, maxWidth);
      }

      final scrolls = painter.height > maxHeight;
      var width = maxWidth;

      // Even the lines out: the narrowest width that keeps the same number
      // of lines. Same lines, same height, so the fit above still holds.
      final lines = painter.computeLineMetrics().length;
      if (!scrolls && lines > 1) {
        var low = maxWidth / 2;
        var high = maxWidth;
        while (high - low > 1) {
          final mid = (low + high) / 2;
          painter.layout(maxWidth: mid);
          if (painter.computeLineMetrics().length <= lines) {
            high = mid;
          } else {
            low = mid;
          }
        }
        width = high.ceilToDouble().clamp(0.0, maxWidth);
      }

      return MessageFit(
        fontSize: chosen,
        fontWeight: weightAt(chosen),
        width: width,
        scrolls: scrolls,
      );
    } finally {
      painter.dispose();
    }
  }
}

/// The message, set by [MessageFit] in the space the card gives it.
class _FittedMessage extends StatelessWidget {
  const _FittedMessage({required this.text, required this.style});

  final String text;
  final TextStyle style;

  @override
  Widget build(BuildContext context) {
    final direction = Directionality.of(context);
    // The app composes its own reading-size preference on top of the OS one
    // (see main.dart), so measuring has to use the same scaler Text will.
    final scaler = MediaQuery.textScalerOf(context);

    return LayoutBuilder(
      builder: (context, constraints) {
        final fit = MessageFit.choose(
          text: text,
          style: style,
          maxWidth: constraints.maxWidth,
          maxHeight: constraints.maxHeight,
          direction: direction,
          scaler: scaler,
        );

        final fitted = SizedBox(
          width: fit.width,
          child: Text(
            text,
            textAlign: TextAlign.center,
            style: style.copyWith(
              fontSize: fit.fontSize,
              fontWeight: fit.fontWeight,
            ),
          ),
        );

        return fit.scrolls ? SingleChildScrollView(child: fitted) : fitted;
      },
    );
  }
}

/// The gold flourish that separates the card's parts.
class GoldDivider extends StatelessWidget {
  const GoldDivider({super.key, this.compact = false});

  /// Tighter spacing where the card is filling a fixed height — the two
  /// dividers otherwise cost 72px of the room the message could have used.
  final bool compact;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.symmetric(vertical: compact ? 12 : 18),
      child: AssetHelper.assetOrFallback(
        assetPath: 'assets/images/golden_divider.png',
        width: 120,
        height: 15,
        fallback: Container(
          width: 80,
          height: 1.5,
          color: const Color(0xFFD6BE88),
        ),
      ),
    );
  }
}

class _HadithLinkPill extends StatelessWidget {
  const _HadithLinkPill({required this.hadith, required this.onTap});

  final Hadith hadith;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;

    return TapTarget(
      onTap: onTap,
      semanticLabel:
          'افتح الحديث ${toArabicDigits(hadith.number)}: ${hadith.title}',
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        decoration: BoxDecoration(
          color: palette.surface,
          borderRadius: BorderRadius.circular(AppRadii.pill),
          border: Border.all(color: palette.cardBorder, width: 1.1),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.auto_stories_rounded,
              size: 15,
              color: palette.goldText,
            ),
            const SizedBox(width: 7),
            Flexible(
              child: Text(
                'الحديث ${toArabicDigits(hadith.number)}: ${hadith.title}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontFamily: kSans,
                  fontSize: 12.5,
                  height: AppLeading.chrome,
                  fontWeight: FontWeight.w700,
                  color: palette.goldText,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
