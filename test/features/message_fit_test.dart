import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hadith_app/features/messages/daily_message_card.dart';

/// How the daily message is sized inside its card: a short ladder of sizes,
/// room left around it, a ceiling on the reading-size setting, and lines
/// evened out.
void main() {
  const style = TextStyle(fontSize: 20, height: 2, fontWeight: FontWeight.w800);

  const short = '« ابدأ يومك بنية طيبة »';
  const medium = '« إذا ضاق صدرك فتذكّر أن الله أقرب إليك من همّك، وأن '
      'الكلمة الطيبة صدقة، وأن ابتسامتك في وجه أخيك صدقة »';
  final long =
      '« ${List.filled(14, 'كن رحيماً بمن حولك فالراحمون يرحمهم الرحمن').join('، ')} »';

  MessageFit fit(
    String text, {
    double width = 300,
    double height = 300,
    double scale = 1,
  }) =>
      MessageFit.choose(
        text: text,
        style: style,
        maxWidth: width,
        maxHeight: height,
        direction: TextDirection.rtl,
        scaler: TextScaler.linear(scale),
      );

  double heightOf(String text, MessageFit fit, {double scale = 1}) {
    final painter = TextPainter(
      text: TextSpan(
        text: text,
        style: style.copyWith(
          fontSize: fit.fontSize,
          fontWeight: fit.fontWeight,
        ),
      ),
      textDirection: TextDirection.rtl,
      textAlign: TextAlign.center,
      textScaler: TextScaler.linear(scale),
    )..layout(maxWidth: fit.width);
    final height = painter.height;
    painter.dispose();
    return height;
  }

  test('a short message is set at the top of the ladder, not past it', () {
    final result = fit(short);
    expect(result.fontSize, MessageFit.sizes.first);
    expect(result.fontSize, lessThan(28), reason: 'below a screen title');
    expect(result.fontWeight, FontWeight.w700);
    expect(result.scrolls, isFalse);
  });

  test('every message lands on a size from the ladder', () {
    for (final height in [120.0, 180.0, 240.0, 300.0, 420.0]) {
      for (final text in [short, medium]) {
        expect(MessageFit.sizes, contains(fit(text, height: height).fontSize),
            reason: '$height: $text');
      }
    }
  });

  test('a message that fits leaves air around it', () {
    for (final height in [180.0, 240.0, 300.0]) {
      final result = fit(medium, height: height);
      if (result.fontSize == MessageFit.sizes.last) continue;
      expect(
        heightOf(medium, result),
        lessThanOrEqualTo(height * MessageFit.fillShare),
        reason: 'at $height',
      );
    }
  });

  test('a longer message steps down rather than filling the room', () {
    expect(fit(medium, height: 200).fontSize,
        lessThan(fit(short, height: 200).fontSize));
  });

  test('the reading-size setting cannot draw a message past the ceiling', () {
    for (final scale in [1.0, 1.25, 1.6]) {
      final result = fit(short, scale: scale);
      expect(
        TextScaler.linear(scale).scale(result.fontSize),
        lessThanOrEqualTo(MessageFit.maxRenderedSize + 0.001),
        reason: 'at ${scale}x',
      );
    }
    // And it still makes the text larger.
    expect(
      const TextScaler.linear(1.25).scale(fit(short, scale: 1.25).fontSize),
      greaterThan(fit(short).fontSize),
    );
  });

  test('a genuinely long message scrolls at the smallest size', () {
    final result = fit(long, height: 200);
    expect(result.fontSize, MessageFit.sizes.last);
    expect(result.scrolls, isTrue);
    expect(result.width, 300, reason: 'a scrolling message is not narrowed');
  });

  test('lines are evened out without adding a line', () {
    final result = fit(medium);
    expect(result.width, lessThanOrEqualTo(300));

    int linesAt(double width) {
      final painter = TextPainter(
        text: TextSpan(
          text: medium,
          style: style.copyWith(
            fontSize: result.fontSize,
            fontWeight: result.fontWeight,
          ),
        ),
        textDirection: TextDirection.rtl,
        textAlign: TextAlign.center,
      )..layout(maxWidth: width);
      final lines = painter.computeLineMetrics().length;
      painter.dispose();
      return lines;
    }

    expect(linesAt(result.width), linesAt(300));
  });

  test('a one-line message keeps the full width', () {
    expect(fit(short, width: 700).width, 700);
  });
}
