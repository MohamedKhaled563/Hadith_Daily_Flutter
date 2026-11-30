import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hadith_app/data/notifications/notification_catalog.dart';
import 'package:hadith_app/data/notifications/notification_texts.dart';
import 'package:hadith_app/features/dashboard/notification_texts_page.dart';

/// settings/notificationTexts in memory, applying writes the way Firestore
/// would and emitting the result.
class _FakeAdmin implements NotificationTextsAdmin {
  _FakeAdmin([Map<String, Map<String, Object>> stored = const {}])
      : _stored = {
          for (final e in stored.entries) e.key: {...e.value}
        };

  final Map<String, Map<String, Object>> _stored;
  final _controller = StreamController<NotificationTexts>.broadcast();
  final saves = <(String, String?, String?, String?)>[];
  final switches = <(String, bool)>[];

  NotificationTexts get _texts =>
      NotificationTexts.fromJson({'version': saves.length, 'texts': _stored});

  @override
  Stream<NotificationTexts> watch() async* {
    yield _texts;
    yield* _controller.stream;
  }

  @override
  Future<void> saveWords(
    String key, {
    required String? title,
    required String? body,
    required String? editor,
  }) async {
    saves.add((key, title, body, editor));
    final entry = _stored.putIfAbsent(key, () => {});
    title == null ? entry.remove('title') : entry['title'] = title;
    body == null ? entry.remove('body') : entry['body'] = body;
    entry['updatedBy'] = editor ?? '';
    _controller.add(_texts);
  }

  @override
  Future<void> setEnabled(
    String key,
    bool enabled, {
    required String? editor,
  }) async {
    switches.add((key, enabled));
    _stored.putIfAbsent(key, () => {})['enabled'] = enabled;
    _controller.add(_texts);
  }
}

void main() {
  Future<_FakeAdmin> open(
    WidgetTester tester, {
    bool isAdmin = true,
    Map<String, Map<String, Object>> stored = const {},
  }) async {
    tester.view.physicalSize = const Size(1400, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final admin = _FakeAdmin(stored);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: NotificationsTab(
          isAdmin: isAdmin,
          editorEmail: 'admin@example.com',
          admin: admin,
          slotsPage: const Text('POOL PAGE'),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    return admin;
  }

  Future<void> openTag(WidgetTester tester, NotificationTag tag) async {
    await tester.tap(find.byKey(ValueKey('tag-${tag.name}')));
    await tester.pumpAndSettle();
  }

  String previewBody(WidgetTester tester, String key) => tester
      .widget<Text>(find.descendant(
        of: find.byKey(ValueKey(key)),
        matching: find.byKey(const ValueKey('preview-body')),
      ))
      .data!;

  testWidgets('«الكل» lists every notification, with what is off or changed',
      (tester) async {
    await open(tester, stored: {
      NotificationKeys.reach: {'enabled': false},
      NotificationKeys.readingToday: {'title': 'صباح الحديث'},
    });

    for (final kind in kNotificationKinds) {
      await tester.scrollUntilVisible(
        find.byKey(ValueKey('overview-${kind.key}')),
        200,
      );
    }
    expect(find.text('موقوف'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('صباح الحديث'), -200);
    expect(find.text('معدّل'), findsOneWidget);
  });

  testWidgets('a tag shows only its own notifications', (tester) async {
    await open(tester);
    await openTag(tester, NotificationTag.review);

    expect(find.text('مراجعة حان موعدها'), findsOneWidget);
    expect(find.text('مراجعة متأخرة'), findsOneWidget);
    expect(find.text('عدة مراجعات في يوم'), findsOneWidget);
    expect(find.text('حديث اليوم'), findsNothing);
  });

  testWidgets('«الصباح والمساء» keeps the pool page, beside the slot titles',
      (tester) async {
    await open(tester);
    await openTag(tester, NotificationTag.slots);

    expect(find.text('POOL PAGE'), findsOneWidget);
    expect(find.text('«رسالة الصباح» · «تأمل المساء»'), findsOneWidget);
    await tester.tap(find.text('عنوانا التنبيهين'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('title-slot_morning')), findsOneWidget);
    // The slot titles have no switch: the reminders themselves are the
    // reader's to turn off.
    expect(find.byKey(const ValueKey('switch-slot_morning')), findsNothing);
  });

  testWidgets('an admin saves new words, and the preview fills them in',
      (tester) async {
    final admin = await open(tester);
    await openTag(tester, NotificationTag.reading);

    await tester.enterText(
      find.byKey(const ValueKey('body-reading_today')),
      '{المدة} مع «{الحديث}».',
    );
    await tester.pump();
    expect(
      previewBody(tester, NotificationKeys.readingToday),
      'دقيقتان مع «إنما الأعمال بالنيات».',
    );

    await tester.tap(find.byKey(const ValueKey('save-reading_today')));
    await tester.pumpAndSettle();

    expect(admin.saves, [
      (
        NotificationKeys.readingToday,
        null,
        '{المدة} مع «{الحديث}».',
        'admin@example.com',
      ),
    ]);
    expect(find.text('معدّل'), findsOneWidget);
  });

  testWidgets(
      'a broken template cannot be saved, and the preview shows '
      'what readers would get instead', (tester) async {
    final admin = await open(tester);
    await openTag(tester, NotificationTag.reading);

    await tester.enterText(
      find.byKey(const ValueKey('body-reading_today')),
      'اقرأ «{title}»',
    );
    await tester.pump();

    expect(find.text('العنصر {title} غير معروف لهذا التنبيه'), findsOneWidget);
    final save = tester.widget<ButtonStyleButton>(
      find.byKey(const ValueKey('save-reading_today')),
    );
    expect(save.enabled, isFalse);
    expect(
      previewBody(tester, NotificationKeys.readingToday),
      '«إنما الأعمال بالنيات»، دقيقتان تقريباً.',
    );
    expect(admin.saves, isEmpty);
  });

  testWidgets('a placeholder chip inserts at the cursor', (tester) async {
    await open(tester);
    await openTag(tester, NotificationTag.reading);

    final field = find.byKey(const ValueKey('body-reading_place_kept'));
    await tester.enterText(field, 'نكمل ');
    await tester.tap(
      find.byKey(const ValueKey('chip-reading_place_kept-الحديث')),
    );
    await tester.pump();

    expect(
      tester.widget<TextField>(field).controller!.text,
      'نكمل {الحديث}',
    );
  });

  testWidgets('an admin switches one off for everyone', (tester) async {
    final admin = await open(tester);
    await openTag(tester, NotificationTag.submissions);

    await tester.tap(find.byKey(const ValueKey('switch-reach_100')));
    await tester.pumpAndSettle();

    expect(admin.switches, [(NotificationKeys.reach, false)]);
    expect(find.text('معاينة — موقوف، لا يصل لأحد'), findsOneWidget);
  });

  testWidgets('restoring the default clears the words', (tester) async {
    final admin = await open(tester, stored: {
      NotificationKeys.reach: {'title': 'مئة قارئ'},
    });
    await openTag(tester, NotificationTag.submissions);

    await tester.tap(find.byKey(const ValueKey('restore-reach_100')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('استعادة'));
    await tester.pumpAndSettle();

    expect(admin.saves.single.$2, isNull);
    expect(admin.saves.single.$3, isNull);
    expect(find.text('معدّل'), findsNothing);
  });

  testWidgets('a moderator sees every text but changes none', (tester) async {
    await open(tester, isAdmin: false);
    await openTag(tester, NotificationTag.reading);

    expect(
        find.textContaining('تعديل النصوص للمشرف العام فقط'), findsOneWidget);
    expect(find.byKey(const ValueKey('save-reading_today')), findsNothing);
    final field = tester.widget<TextField>(
      find.byKey(const ValueKey('body-reading_today')),
    );
    expect(field.readOnly, isTrue);
    final toggle = tester.widget<Switch>(
      find.byKey(const ValueKey('switch-reading_today')),
    );
    expect(toggle.onChanged, isNull);
  });

  testWidgets('the built-in messages are shown, not editable', (tester) async {
    await open(tester);
    await openTag(tester, NotificationTag.bundled);

    expect(find.byKey(const ValueKey('save-bundled_1')), findsNothing);
    expect(
      tester
          .widget<TextField>(find.byKey(const ValueKey('body-bundled_1')))
          .readOnly,
      isTrue,
    );
  });
}
