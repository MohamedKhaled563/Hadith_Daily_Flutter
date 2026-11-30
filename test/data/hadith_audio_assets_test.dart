import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hadith_app/data/services/hadith_audio.dart';

/// Every bundled hadith has its recording, under the name the player asks
/// for, in a folder the app actually bundles.
void main() {
  final hadiths = (jsonDecode(
    File('assets/data/hadiths.json').readAsStringSync(),
  ) as List)
      .cast<Map<String, dynamic>>();

  test('each hadith has a recording', () {
    expect(hadiths, hasLength(HadithAudio.count));
    for (final hadith in hadiths) {
      final number = hadith['number'] as int;
      expect(HadithAudio.hasAudio(number), isTrue, reason: '#$number');
      final file = File(HadithAudio.assetFor(number));
      expect(file.existsSync(), isTrue, reason: file.path);
      // A recording under ~10 KB is a broken export, not a recitation.
      expect(file.lengthSync(), greaterThan(10 * 1024), reason: file.path);
    }
  });

  test('no recording for a number outside the Forty', () {
    expect(HadithAudio.hasAudio(0), isFalse);
    expect(HadithAudio.hasAudio(HadithAudio.count + 1), isFalse);
  });

  test('the audio folder is bundled', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    expect(pubspec, contains('    - assets/audio/'));
  });
}
