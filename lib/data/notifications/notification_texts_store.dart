import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'notification_texts.dart';

/// Where `settings/notificationTexts` comes from, behind an interface so
/// tests can supply it from memory.
abstract class NotificationTextsSource {
  /// The doc's data, with any Timestamp turned into milliseconds since the
  /// epoch, or null when the doc does not exist. Throws when it cannot be
  /// read, so "nothing changed" is never confused with "couldn't check".
  Future<Map<String, dynamic>?> load();
}

class FirestoreNotificationTextsSource implements NotificationTextsSource {
  FirestoreNotificationTextsSource([this._firestoreOverride]);

  final FirebaseFirestore? _firestoreOverride;

  // Resolved lazily, like FirestoreNotificationDataSource: the store can be
  // touched before Firebase.initializeApp() has run.
  FirebaseFirestore get _db => _firestoreOverride ?? FirebaseFirestore.instance;

  static DocumentReference<Map<String, dynamic>> ref([FirebaseFirestore? db]) =>
      (db ?? FirebaseFirestore.instance)
          .collection('settings')
          .doc('notificationTexts');

  @override
  Future<Map<String, dynamic>?> load() async {
    final doc = await ref(_db).get().timeout(const Duration(seconds: 12));
    final data = doc.data();
    return data == null ? null : plain(data);
  }

  /// [value] with every Timestamp made milliseconds, so it can be cached as
  /// JSON and read by the pure NotificationTexts.
  static Object? _plain(Object? value) => switch (value) {
        Timestamp() => value.millisecondsSinceEpoch,
        Map() => plain(value),
        List() => [for (final item in value) _plain(item)],
        _ => value,
      };

  /// A doc's data with every Timestamp made milliseconds, as
  /// NotificationTexts reads it.
  static Map<String, dynamic> plain(Map<Object?, Object?> map) => {
        for (final entry in map.entries) '${entry.key}': _plain(entry.value),
      };
}

/// Loads the notification texts and keeps the last good copy on the phone,
/// so a reminder scheduled offline still says what the dashboard last said.
///
/// The doc is one read, so it is simply read again on every load rather
/// than guarded by a version counter like the reminder pool.
class NotificationTextsStore {
  NotificationTextsStore({NotificationTextsSource? source})
      : _source = source ?? FirestoreNotificationTextsSource();

  static final NotificationTextsStore instance = NotificationTextsStore();

  @visibleForTesting
  static const cacheKey = 'notificationTexts.cached';

  final NotificationTextsSource _source;
  NotificationTexts? _last;

  /// The texts as last loaded on this run, or the defaults before any load.
  NotificationTexts get current => _last ?? NotificationTexts.defaults;

  /// The texts as the server has them, else the cached copy, else the
  /// defaults. Never throws.
  Future<NotificationTexts> load() async {
    SharedPreferences? prefs;
    try {
      prefs = await SharedPreferences.getInstance();
      final texts = NotificationTexts.fromJson(await _source.load());
      await prefs.setString(cacheKey, jsonEncode(texts.toJson()));
      return _last = texts;
    } catch (error) {
      debugPrint('NotificationTextsStore.load: $error');
      return _last = _cached(prefs) ?? _last ?? NotificationTexts.defaults;
    }
  }

  NotificationTexts? _cached(SharedPreferences? prefs) {
    final raw = prefs?.getString(cacheKey);
    if (raw == null) return null;
    try {
      return NotificationTexts.fromJson(
          jsonDecode(raw) as Map<String, dynamic>);
    } catch (error) {
      debugPrint('NotificationTextsStore: dropping corrupt cache: $error');
      prefs?.remove(cacheKey);
      return null;
    }
  }
}
