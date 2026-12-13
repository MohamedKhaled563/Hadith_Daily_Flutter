import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hadith_app/data/notifications/notification_catalog.dart';
import 'package:hadith_app/data/notifications/notification_texts.dart';
import 'package:hadith_app/data/notifications/notification_texts_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeSource implements NotificationTextsSource {
  _FakeSource(this.data);

  Map<String, dynamic>? data;
  Exception? error;
  int loads = 0;

  @override
  Future<Map<String, dynamic>?> load() async {
    loads++;
    final error = this.error;
    if (error != null) throw error;
    return data;
  }
}

/// The catalog, the words an admin's changes produce, and how the phone
/// keeps them when it cannot reach the server.
void notificationTextsSuite() {
  group('catalog', () {
    test('keys are unique', () {
      final keys = kNotificationKinds.map((k) => k.key).toList();
      expect(keys.toSet().length, keys.length);
    });

    test('every default uses only its own placeholders', () {
      for (final kind in kNotificationKinds) {
        expect(templateProblem(kind, kind.title), isNull, reason: kind.key);
        final body = kind.body;
        if (body != null) {
          expect(templateProblem(kind, body), isNull, reason: kind.key);
        }
      }
    });

    test('every placeholder a kind declares is used by its default', () {
      for (final kind in kNotificationKinds) {
        final words = '${kind.title} ${kind.body ?? ''}';
        for (final p in kind.placeholders) {
          expect(words, contains('{${p.key}}'), reason: kind.key);
        }
      }
    });

    test('a default filled with its samples leaves no braces', () {
      for (final kind in kNotificationKinds) {
        final rendered =
            NotificationTexts.defaults.render(kind.key, sampleValues(kind))!;
        expect(rendered.title, isNot(contains('{')), reason: kind.key);
        expect(rendered.body, isNot(contains('{')), reason: kind.key);
      }
    });

    test('the built-in messages are listed but cannot be edited', () {
      final bundled = kNotificationKinds
          .where((k) => k.tag == NotificationTag.bundled)
          .toList();
      expect(bundled.map((k) => k.body), kBundledReminderTexts);
      expect(bundled.any((k) => k.editable), isFalse);
      expect(
        kEditableNotificationKeys.where((k) => k.startsWith('bundled')),
        isEmpty,
      );
    });

    test('the slot titles cannot be switched off', () {
      expect(
        kNotificationCatalog[NotificationKeys.slotMorning]!.canDisable,
        isFalse,
      );
      expect(
        kNotificationCatalog[NotificationKeys.slotEvening]!.canDisable,
        isFalse,
      );
    });
  });

  group('templateProblem', () {
    final today = kNotificationCatalog[NotificationKeys.readingToday]!;
    final grace = kNotificationCatalog[NotificationKeys.readingGrace]!;

    test('accepts known placeholders, in any order or none', () {
      expect(templateProblem(today, 'صباحك مع «{الحديث}»'), isNull);
      expect(templateProblem(today, 'حديث قصير ينتظرك'), isNull);
    });

    test('the minutes a reading takes are no longer a placeholder', () {
      expect(templateProblem(today, '{المدة} مع «{الحديث}»'), contains('{المدة}'));
    });

    test('refuses empty, too long, and unknown placeholders', () {
      expect(templateProblem(today, '   '), 'النص فارغ');
      expect(templateProblem(today, 'ا' * 301), contains('طويل'));
      expect(templateProblem(today, '«{title}»'), contains('{title}'));
      expect(templateProblem(today, '«{hadith}»'), contains('{hadith}'));
      expect(templateProblem(grace, 'فاتك {الحديث}'), contains('لا يقبل'));
    });
  });

  group('NotificationTexts', () {
    NotificationTexts texts(Map<String, Object> entries, {int version = 1}) =>
        NotificationTexts.fromJson({'version': version, 'texts': entries});

    const values = {
      Placeholders.hadith: 'الدين النصيحة',
    };

    test('defaults say what the app said before', () {
      final rendered = NotificationTexts.defaults
          .render(NotificationKeys.readingToday, values)!;
      expect(rendered.title, 'حديث اليوم');
      expect(rendered.body, 'نقرأ اليوم «الدين النصيحة»؟');
    });

    test("an admin's words are used, with values filled in", () {
      final rendered = texts({
        NotificationKeys.readingToday: {
          'title': 'معك دقيقة؟',
          'body': 'صباحك مع «{الحديث}»',
        },
      }).render(NotificationKeys.readingToday, values)!;
      expect(rendered.title, 'معك دقيقة؟');
      expect(rendered.body, 'صباحك مع «الدين النصيحة»');
    });

    test('a saved text that still counts minutes gives way to the default',
        () {
      final saved = texts({
        NotificationKeys.readingToday: {'body': '{المدة} مع «{الحديث}»'},
        NotificationKeys.harvest: {
          'body': '{أيام القراءة} و{دقائق الأسبوع} مع الحديث.',
        },
      });
      expect(
        saved.body(NotificationKeys.readingToday, values),
        'نقرأ اليوم «الدين النصيحة»؟',
      );
      expect(
        saved.body(NotificationKeys.harvest, {Placeholders.weekDays: '٤ أيام'}),
        '٤ أيام مع الحديث هذا الأسبوع، بعد أسبوع قرأنا فيه أيضاً.',
      );
    });

    test('changing only the title keeps the default body', () {
      final rendered = texts({
        NotificationKeys.readingToday: {'title': 'صباح الخير'},
      }).render(NotificationKeys.readingToday, values)!;
      expect(rendered.title, 'صباح الخير');
      expect(rendered.body, 'نقرأ اليوم «الدين النصيحة»؟');
    });

    test('a switched-off notification renders nothing', () {
      final t = texts({
        NotificationKeys.reach: {'enabled': false},
      });
      expect(t.isEnabled(NotificationKeys.reach), isFalse);
      expect(t.render(NotificationKeys.reach), isNull);
    });

    test('the slot titles stay on even if the doc says off', () {
      final t = texts({
        NotificationKeys.slotMorning: {'enabled': false, 'title': 'صباحك'},
      });
      expect(t.isEnabled(NotificationKeys.slotMorning), isTrue);
      expect(t.title(NotificationKeys.slotMorning), 'صباحك');
      expect(t.body(NotificationKeys.slotMorning), isNull);
    });

    test('a broken template sends the default instead', () {
      final t = texts({
        NotificationKeys.readingToday: {'body': 'اقرأ «{title}»'},
        NotificationKeys.readingGrace: {'title': '   '},
        NotificationKeys.reach: {'body': 'ا' * 301},
      });
      expect(
        t.body(NotificationKeys.readingToday, values),
        'نقرأ اليوم «الدين النصيحة»؟',
      );
      expect(t.title(NotificationKeys.readingGrace), 'لا بأس');
      expect(t.body(NotificationKeys.reach),
          'كلمة كتبتها في دقيقة، وما زالت تصل.');
    });

    test('malformed entries and unknown keys are dropped', () {
      final t = NotificationTexts.fromJson({
        'version': 'x',
        'texts': {
          NotificationKeys.readingToday: 'not a map',
          NotificationKeys.reach: {'enabled': 'no', 'title': 7},
          'bundled_1': {'body': 'تغيير'},
          'made_up': {'title': 'x'},
        },
      });
      expect(t.version, 0);
      expect(t.overrides.keys, [NotificationKeys.reach]);
      expect(t.isEnabled(NotificationKeys.reach), isTrue);
      expect(t.title(NotificationKeys.reach), 'وصلت رسالتك إلى ١٠٠ قارئ');
      expect(t.body('bundled_1'), kBundledReminderTexts.first);
    });

    test('a null or empty doc is the defaults', () {
      expect(NotificationTexts.fromJson(null).overrides, isEmpty);
      expect(NotificationTexts.fromJson(const {}).overrides, isEmpty);
    });

    test('survives a round trip through its cache form', () {
      final t = texts({
        NotificationKeys.harvest: {
          'enabled': false,
          'title': 'حصادك',
          'updatedAt': 1700000000000,
          'updatedBy': 'admin@example.com',
        },
      }, version: 4);
      final back = NotificationTexts.fromJson(
        jsonDecode(jsonEncode(t.toJson())) as Map<String, dynamic>,
      );
      expect(back.version, 4);
      expect(back.isEnabled(NotificationKeys.harvest), isFalse);
      expect(back.title(NotificationKeys.harvest), 'حصادك');
      final override = back.overrides[NotificationKeys.harvest]!;
      expect(override.updatedAt!.millisecondsSinceEpoch, 1700000000000);
      expect(override.updatedBy, 'admin@example.com');
    });

    test('an unknown key is a programming error', () {
      expect(
        () => NotificationTexts.defaults.title('nope'),
        throwsArgumentError,
      );
    });
  });

  group('NotificationTextsStore', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    final changed = {
      'version': 2,
      'texts': {
        NotificationKeys.reach: {'title': 'مئة قارئ'},
      },
    };

    test('before any load it is the defaults', () {
      final store = NotificationTextsStore(source: _FakeSource(changed));
      expect(store.current.overrides, isEmpty);
    });

    test('loads from the server and caches it', () async {
      final source = _FakeSource(changed);
      final store = NotificationTextsStore(source: source);
      final texts = await store.load();
      expect(texts.title(NotificationKeys.reach), 'مئة قارئ');
      expect(store.current.version, 2);

      // A fresh run that cannot reach the server reads the cache.
      final offline = _FakeSource(null)..error = Exception('offline');
      final later = await NotificationTextsStore(source: offline).load();
      expect(later.title(NotificationKeys.reach), 'مئة قارئ');
    });

    test('offline with no cache falls back to the defaults', () async {
      final source = _FakeSource(null)..error = Exception('offline');
      final texts = await NotificationTextsStore(source: source).load();
      expect(texts.overrides, isEmpty);
    });

    test('a doc that was removed resets the cache to the defaults', () async {
      await NotificationTextsStore(source: _FakeSource(changed)).load();
      final texts =
          await NotificationTextsStore(source: _FakeSource(null)).load();
      expect(texts.title(NotificationKeys.reach), 'وصلت رسالتك إلى ١٠٠ قارئ');
    });

    test('a corrupt cache is dropped, not thrown', () async {
      SharedPreferences.setMockInitialValues({
        NotificationTextsStore.cacheKey: '{not json',
      });
      final source = _FakeSource(null)..error = Exception('offline');
      final texts = await NotificationTextsStore(source: source).load();
      expect(texts.overrides, isEmpty);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(NotificationTextsStore.cacheKey), isNull);
    });
  });
}
