import 'package:flutter/material.dart';
import 'package:just_audio/just_audio.dart';

import '../../core/theme/app_palette.dart';
import '../../core/theme/app_text_styles.dart';
import '../../core/utils/app_motion.dart';
import '../../core/utils/arabic_numerals.dart';
import '../../core/widgets/tap_target.dart';
import '../../data/models/hadith.dart';
import '../../data/services/hadith_audio.dart';

/// Play, pause and a progress bar for one hadith's recording, sitting with
/// its text. With [practice], also repeat and a slower speed, for learning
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
      padding: const EdgeInsetsDirectional.fromSTEB(6, 6, 14, 6),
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
                        ? const _Progress()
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
          child: Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(color: green, shape: BoxShape.circle),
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
        );
      },
    );
  }
}

/// The bar and the two times. Dragging moves only the bar until let go, so
/// the recording is not sent to every point the finger passes.
class _Progress extends StatefulWidget {
  const _Progress();

  @override
  State<_Progress> createState() => _ProgressState();
}

class _ProgressState extends State<_Progress> {
  double? _dragging;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final audio = HadithAudio();
    final timeStyle = TextStyle(
      fontFamily: kSans,
      fontSize: 12,
      height: 1,
      fontWeight: FontWeight.w600,
      color: palette.mutedText,
    );

    return StreamBuilder<Duration?>(
      stream: audio.durationStream,
      initialData: audio.duration,
      builder: (context, durationSnap) {
        final total = durationSnap.data ?? Duration.zero;
        return StreamBuilder<Duration>(
          stream: audio.positionStream,
          initialData: audio.position,
          builder: (context, positionSnap) {
            final totalMs = total.inMilliseconds;
            final heard = positionSnap.data ?? Duration.zero;
            final value = _dragging ??
                (totalMs == 0
                    ? 0.0
                    : (heard.inMilliseconds / totalMs).clamp(0.0, 1.0));
            final shown = Duration(milliseconds: (value * totalMs).round());

            return Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SliderTheme(
                  data: SliderTheme.of(context).copyWith(
                    trackHeight: 3,
                    activeTrackColor: palette.goldText,
                    inactiveTrackColor: palette.cardBorder,
                    thumbColor: palette.goldText,
                    overlayColor: palette.goldText.withValues(alpha: .12),
                    thumbShape:
                        const RoundSliderThumbShape(enabledThumbRadius: 6),
                    overlayShape:
                        const RoundSliderOverlayShape(overlayRadius: 16),
                  ),
                  child: SizedBox(
                    height: 28,
                    child: Slider(
                      value: value,
                      padding: EdgeInsets.zero,
                      semanticFormatterCallback: (_) =>
                          '${_clock(shown)} من ${_clock(total)}',
                      onChanged: totalMs == 0
                          ? null
                          : (v) => setState(() => _dragging = v),
                      onChangeEnd: (v) {
                        audio.seek(
                          Duration(milliseconds: (v * totalMs).round()),
                        );
                        setState(() => _dragging = null);
                      },
                    ),
                  ),
                ),
                // The slider reads out both times already.
                ExcludeSemantics(
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(_clock(shown), style: timeStyle),
                      Text(_clock(total), style: timeStyle),
                    ],
                  ),
                ),
              ],
            );
          },
        );
      },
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
