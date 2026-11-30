import 'dart:async';

import 'package:audio_session/audio_session.dart';
import 'package:flutter/foundation.dart';
import 'package:just_audio/just_audio.dart';
import 'package:just_audio_background/just_audio_background.dart';

import '../../core/crash_reporter.dart';
import '../models/hadith.dart';

/// The recited hadith: one player for the whole app, so two screens never
/// talk over each other.
///
/// The recordings are bundled (assets/audio/hadith_NN.mp3, made by
/// tool/encode_hadith_audio.py), so they play offline and at once. Playback
/// goes on with the screen off and can be paused from the lock screen, but
/// it belongs to the screens showing the hadith: a screen [attach]es while
/// it is open and [detach]es when it closes, and once the last one for the
/// playing hadith has closed the recording stops. Nothing keeps playing
/// after the reader has left the hadith.
///
/// Listening does not count toward رحلتي by itself; the reader still says
/// «قرأت الحديث ونويت العمل به». It only keeps the reading screen from
/// deciding the phone was put down (see HadithDetailScreen._onTick).
class HadithAudio {
  HadithAudio._();
  static final HadithAudio _instance = HadithAudio._();
  factory HadithAudio() => _instance;

  /// One recording per hadith of the Forty.
  static const count = 42;

  static bool hasAudio(int number) => number >= 1 && number <= count;

  static String assetFor(int number) =>
      'assets/audio/hadith_${number.toString().padLeft(2, '0')}.mp3';

  /// The playback speeds the memorize screen offers.
  static const speeds = [0.75, 1.0];

  /// Sets up the lock-screen controls. Once, in main(), before runApp.
  static Future<void> init() async {
    try {
      await JustAudioBackground.init(
        androidNotificationChannelId: 'com.prodktstudio.tayebqalbak.audio',
        androidNotificationChannelName: 'الاستماع إلى الحديث',
        androidNotificationIcon: 'drawable/ic_stat_notify',
        androidNotificationOngoing: true,
      );
      final session = await AudioSession.instance;
      // Speech: other apps duck under it, and a call pauses it.
      await session.configure(const AudioSessionConfiguration.speech());
    } catch (error, stack) {
      CrashReporter.recordError(error, stack, reason: 'audio init failed');
    }
  }

  AudioPlayer? _playerOrNull;
  AudioPlayer get _player => _playerOrNull ??= AudioPlayer();

  final ValueNotifier<int?> _current = ValueNotifier(null);

  /// The hadith whose recording is loaded, playing or not.
  ValueListenable<int?> get current => _current;

  final Map<int, int> _owners = {};

  Stream<PlayerState> get playerStateStream => _player.playerStateStream;
  Stream<Duration> get positionStream => _player.positionStream;
  Stream<Duration?> get durationStream => _player.durationStream;
  Stream<double> get speedStream => _player.speedStream;
  Stream<LoopMode> get loopModeStream => _player.loopModeStream;

  PlayerState get playerState => _player.playerState;
  Duration get position => _player.position;
  Duration? get duration => _player.duration;
  double get speed => _player.speed;
  LoopMode get loopMode => _player.loopMode;

  /// Whether [number] is the hadith being heard right now.
  bool isPlaying(int number) =>
      _current.value == number &&
      _player.playing &&
      _player.processingState != ProcessingState.completed;

  /// A screen showing [number] has opened.
  void attach(int number) => _owners[number] = (_owners[number] ?? 0) + 1;

  /// A screen showing [number] has closed. The last one stops its recording.
  void detach(int number) {
    final left = (_owners[number] ?? 1) - 1;
    if (left > 0) {
      _owners[number] = left;
      return;
    }
    _owners.remove(number);
    if (_current.value == number) unawaited(stop());
  }

  /// Play, pause, or play again from the start once it has finished.
  Future<void> toggle(Hadith hadith) async {
    if (!hasAudio(hadith.number)) return;
    try {
      if (_current.value != hadith.number) {
        await _load(hadith);
      } else if (_player.processingState == ProcessingState.completed) {
        await _player.seek(Duration.zero);
      } else if (_player.playing) {
        await _player.pause();
        return;
      }
      // Not awaited: play() completes only when playback stops.
      unawaited(_player.play().catchError(_onError));
    } catch (error, stack) {
      _onError(error, stack);
    }
  }

  Future<void> _load(Hadith hadith) async {
    await _player.stop();
    _current.value = hadith.number;
    await _player.setAudioSource(
      AudioSource.asset(
        assetFor(hadith.number),
        tag: MediaItem(
          id: 'hadith_${hadith.number}',
          title: hadith.title,
          album: 'الأربعون النووية',
        ),
      ),
    );
  }

  /// Pauses [number] if it is the one playing.
  Future<void> pauseIfPlaying(int number) async {
    if (_current.value == number && _player.playing) await _player.pause();
  }

  Future<void> seek(Duration to) => _player.seek(to);

  /// Back to the start, playing or not.
  Future<void> restart() => _player.seek(Duration.zero);

  Future<void> setSpeed(double speed) => _player.setSpeed(speed);

  /// Play this hadith over and over, for memorizing.
  Future<void> setRepeat(bool on) =>
      _player.setLoopMode(on ? LoopMode.one : LoopMode.off);

  /// Normal speed and no repeat, for when the memorize screen closes and
  /// the reading screen underneath takes over the same recording.
  Future<void> resetPractice() async {
    await _player.setSpeed(1);
    await _player.setLoopMode(LoopMode.off);
  }

  Future<void> stop() async {
    _current.value = null;
    await _player.stop();
    await resetPractice();
  }

  void _onError(Object error, [StackTrace? stack]) {
    _current.value = null;
    CrashReporter.recordError(error, stack, reason: 'hadith audio failed');
  }
}
