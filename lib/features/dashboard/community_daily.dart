import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';

import '../../data/services/daily_pool_version.dart';
import '../../data/services/daily_tip_service.dart';
import 'dashboard_refresh.dart';

/// Putting an approved community post into رسائل اليوم, or taking it out.
///
/// A post is always one of the community's shares once approved. This flag
/// ([DailyPoolVersion.inDailyField]) only decides whether the daily draw
/// may also pick it. The pending queue sets it at approval; the shares tab
/// and the رسائل اليوم tab change it later. All three go through here, so
/// the write and its side effects never drift apart.
class CommunityDaily {
  CommunityDaily._();

  /// Sets the flag, and returns the dates it was unpinned from.
  ///
  /// Taking a post out also drops it from every date from today on in
  /// `settings/dailyMessageSchedule`. A pin the pool no longer holds would
  /// otherwise make each phone go back to the server for the whole pool
  /// before every draw that day, only to find it missing.
  static Future<List<String>> setInDaily(
    DocumentReference<Map<String, dynamic>> ref, {
    required bool inDaily,
  }) async {
    await ref.update({
      DailyPoolVersion.inDailyField: inDaily,
      'inDailyChangedAt': FieldValue.serverTimestamp(),
      'inDailyChangedBy': FirebaseAuth.instance.currentUser?.uid,
    });
    final unpinned = inDaily ? const <String>[] : await _unpin(ref.id);
    // Bumps the pool version too, so phones fetch the change.
    DashboardRefresh.markChanged(const ['communityMessages']);
    return unpinned;
  }

  /// Dates from today on where [messageId] is pinned. For warning before a
  /// post is taken out.
  static Future<List<String>> upcomingPins(String messageId) async {
    final snap = await _scheduleRef.get();
    final days = snap.data()?['days'] as Map<String, dynamic>? ?? const {};
    final today = dateKey(DateTime.now());
    return [
      for (final entry in days.entries)
        if (entry.key.compareTo(today) >= 0 &&
            DailyTipService.normaliseScheduledDay(entry.value)
                .any((pin) => pin['messageId'] == messageId))
          entry.key,
    ]..sort();
  }

  static DocumentReference<Map<String, dynamic>> get _scheduleRef =>
      FirebaseFirestore.instance
          .collection('settings')
          .doc('dailyMessageSchedule');

  static Future<List<String>> _unpin(String messageId) async {
    final today = dateKey(DateTime.now());
    return FirebaseFirestore.instance.runTransaction((tx) async {
      final snap = await tx.get(_scheduleRef);
      final days = snap.data()?['days'] as Map<String, dynamic>?;
      if (days == null) return const <String>[];

      final changed = <String>[];
      final update = <String, Object>{};
      for (final entry in days.entries) {
        if (entry.key.compareTo(today) < 0) continue;
        final pins = DailyTipService.normaliseScheduledDay(entry.value);
        final kept = [
          for (final pin in pins)
            if (pin['messageId'] != messageId) pin,
        ];
        if (kept.length == pins.length) continue;
        changed.add(entry.key);
        // A day left with no pins goes back to a fully random draw.
        update['days.${entry.key}'] = kept.isEmpty ? FieldValue.delete() : kept;
      }
      if (update.isNotEmpty) tx.update(_scheduleRef, update);
      return changed..sort();
    });
  }
}

/// yyyy-MM-dd in local time, the key `settings/dailyMessageSchedule` uses.
String dateKey(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
