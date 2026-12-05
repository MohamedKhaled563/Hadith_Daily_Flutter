import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:just_audio/just_audio.dart';

import '../../core/theme/app_palette.dart';
import '../../core/theme/app_text_styles.dart';
import '../../core/utils/app_motion.dart';
import '../../core/utils/arabic_numerals.dart';
import '../../core/widgets/tap_target.dart';
import '../../data/models/hadith.dart';
import '../../data/services/hadith_audio.dart';

/// Play and pause for one hadith's recording, sitting with its text, with a
/// ring round the button that fills as it plays. With [practice], also repeat and a slower speed, for learning
/// it by heart.
///
/// It only draws and forwards taps: the screen around it decides when the
/// recording should stop (see [HadithAudio.attach]).
class HadithAudioPlayer extends StatelessWidget {
  const HadithAudioPlayer({
    super.key,
    required this.hadith,
    this.practice = false,
  });

  final Hadith hadith;
  final bool practice;

  @override
  Widget build(BuildContext context) {
    if (!HadithAudio.hasAudio(hadith.number)) return const SizedBox.shrink();
    final palette = context.palette;
    final audio = HadithAudio();

    return Container(
      padding: const EdgeInsetsDirectional.fromSTEB(4, 4, 14, 4),
      decoration: BoxDecoration(
        color: palette.surfaceSunken,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: palette.cardBorder),
      ),
      child: ValueListenableBuilder<int?>(
        valueListenable: audio.current,
        builder: (context, current, _) {
          final mine = current == hadith.number;
          return Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  _PlayButton(hadith: hadith, mine: mine),
                  const SizedBox(width: 10),
                  Expanded(
                    child: mine
                        ? const _Times()
                        // The button already says this to a screen reader.
                        : ExcludeSemantics(
                            child: Text(
                              'استمع إلى الحديث',
                              style: TextStyle(
                                fontFamily: kSans,
                                fontSize: 14.5,
                                height: AppLeading.chrome,
                                fontWeight: FontWeight.w600,
                                color: palette.bodyText,
                              ),
                            ),
                          ),
                  ),
                ],
              ),
              if (practice) ...[
                const SizedBox(height: 4),
                const _PracticeRow(),
              ],
            ],
          );
        },
      ),
    );
  }
}

class _PlayButton extends StatelessWidget {
  const _PlayButton({required this.hadith, required this.mine});

  final Hadith hadith;
  final bool mine;

  @override
  Widget build(BuildContext context) {
    final audio = HadithAudio();
    final green = Theme.of(context).colorScheme.primary;
    final onGreen = Theme.of(context).colorScheme.onPrimary;

    return StreamBuilder<PlayerState>(
      stream: audio.playerStateStream,
      initialData: audio.playerState,
      builder: (context, snapshot) {
        final state = snapshot.data;
        final processing = state?.processingState;
        final done = processing == ProcessingState.completed;
        final playing = mine && (state?.playing ?? false) && !done;
        final loading = mine &&
            (processing == ProcessingState.loading ||
                processing == ProcessingState.buffering);

        return TapTarget(
          semanticLabel: playing ? 'إيقاف مؤقت' : 'استمع إلى الحديث',
          onTap: () {
            AppHaptics.tap();
            audio.toggle(hadith);
          },
          child: SizedBox.square(
            dimension: _ringSize,
            child: Stack(
              alignment: Alignment.center,
              children: [
                // Shown only while this hadith is the one playing, so a
                // button at rest stays a plain green circle.
                AnimatedOpacity(
                  opacity: mine ? 1 : 0,
                  duration: AppDurations.control,
                  child: const _Ring(),
                ),
                Container(
                  width: 44,
                  height: 44,
                  decoration:
                      BoxDecoration(color: green, shape: BoxShape.circle),
                  child: loading
                      ? Padding(
                          padding: const EdgeInsets.all(13),
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: onGreen,
                          ),
                        )
                      : Icon(
                          playing
                              ? Icons.pause_rounded
                              : done && mine
                                  ? Icons.replay_rounded
                                  : Icons.play_arrow_rounded,
                          color: onGreen,
                          size: 26,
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

/// The button (44) with a 2dp gap and a 3dp ring on each side.
const double _ringSize = 54;

/// Hands [builder] how far the recording has played and how long it is.
class _Position extends StatelessWidget {
  const _Position({required this.builder});

  final Widget Function(BuildContext, Duration heard, Duration total) builder;

  @override
  Widget build(BuildContext context) {
    final audio = HadithAudio();
    return StreamBuilder<Duration?>(
      stream: audio.durationStream,
      initialData: audio.duration,
      builder: (context, durationSnap) {
        final total = durationSnap.data ?? Duration.zero;
        return StreamBuilder<Duration>(
          stream: audio.positionStream,
          initialData: audio.position,
          builder: (context, positionSnap) {
            final heard = positionSnap.data ?? Duration.zero;
            return builder(context, heard > total ? total : heard, total);
          },
        );
      },
    );
  }
}

/// The ring round the play button: a faint track, and a gold arc from the
/// top, going clockwise, as far as the recording has played.
class _Ring extends StatelessWidget {
  const _Ring();

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return _Position(
      builder: (context, heard, total) {
        final totalMs = total.inMilliseconds;
        final value = totalMs == 0 ? 0.0 : heard.inMilliseconds / totalMs;
        // The position arrives a few times a second; easing between the
        // steps keeps the arc moving smoothly instead of ticking.
        return TweenAnimationBuilder<double>(
          tween: Tween(end: value.clamp(0.0, 1.0)),
          duration: const Duration(milliseconds: 220),
          builder: (context, v, _) => CustomPaint(
            size: const Size.square(_ringSize),
            painter: _RingPainter(
              value: v,
              track: palette.cardBorder,
              arc: palette.goldText,
            ),
          ),
        );
      },
    );
  }
}

class _RingPainter extends CustomPainter {
  _RingPainter({required this.value, required this.track, required this.arc});

  final double value;
  final Color track;
  final Color arc;

  static const _stroke = 3.0;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = (Offset.zero & size).deflate(_stroke / 2);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = _stroke;
    canvas.drawOval(rect, paint..color = track);
    if (value <= 0) return;
    canvas.drawArc(
      rect,
      -math.pi / 2,
      2 * math.pi * value,
      false,
      paint
        ..color = arc
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(_RingPainter old) =>
      old.value != value || old.track != track || old.arc != arc;
}

/// How far it has played, out of how long it is, beside the button.
class _Times extends StatelessWidget {
  const _Times();

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return _Position(
      builder: (context, heard, total) => Text(
        '${_clock(heard)} من ${_clock(total)}',
        style: TextStyle(
          fontFamily: kSans,
          fontSize: 14.5,
          height: AppLeading.chrome,
          fontWeight: FontWeight.w600,
          color: palette.mutedText,
        ),
      ),
    );
  }
}

/// Repeat and speed, for the memorize screen.
class _PracticeRow extends StatelessWidget {
  const _PracticeRow();

  @override
  Widget build(BuildContext context) {
    final audio = HadithAudio();
    return Row(
      mainAxisAlignment: MainAxisAlignment.end,
      children: [
        StreamBuilder<LoopMode>(
          stream: audio.loopModeStream,
          initialData: audio.loopMode,
          builder: (context, snap) {
            final on = snap.data == LoopMode.one;
            return _Chip(
              icon: Icons.repeat_rounded,
              label: 'كرّره',
              semanticLabel: 'تكرار الحديث',
              on: on,
              onTap: () => audio.setRepeat(!on),
            );
          },
        ),
        const SizedBox(width: 8),
        StreamBuilder<double>(
          stream: audio.speedStream,
          initialData: audio.speed,
          builder: (context, snap) {
            final speed = snap.data ?? 1;
            final slow = speed < 1;
            return _Chip(
              icon: Icons.speed_rounded,
              label: slow ? '٠٫٧٥×' : '١×',
              semanticLabel: slow ? 'السرعة أبطأ' : 'السرعة عادية',
              on: slow,
              onTap: () => audio.setSpeed(
                slow ? HadithAudio.speeds.last : HadithAudio.speeds.first,
              ),
            );
          },
        ),
      ],
    );
  }
}

class _Chip extends StatelessWidget {
  const _Chip({
    required this.icon,
    required this.label,
    required this.semanticLabel,
    required this.on,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final String semanticLabel;
  final bool on;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final color = on ? palette.goldText : palette.mutedText;

    return TapTarget(
      semanticLabel: semanticLabel,
      toggled: on,
      onTap: () {
        AppHaptics.toggle();
        onTap();
      },
      child: AnimatedContainer(
        duration: AppDurations.control,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: on ? palette.goldWash : Colors.transparent,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: on ? palette.goldText : palette.cardBorder),
        ),
        child: ExcludeSemantics(
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 18, color: color),
              const SizedBox(width: 6),
              Text(
                label,
                style: TextStyle(
                  fontFamily: kSans,
                  fontSize: 13,
                  height: 1,
                  fontWeight: FontWeight.w700,
                  color: color,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// m:ss in Arabic-Indic digits.
String _clock(Duration d) {
  final seconds = d.inSeconds;
  final m = toArabicDigits(seconds ~/ 60);
  final s = toArabicDigits(seconds % 60).padLeft(2, '٠');
  return '$m:$s';
}
