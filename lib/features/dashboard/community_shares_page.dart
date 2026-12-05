import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';

import '../../data/services/daily_pool_version.dart';
import 'community_daily.dart';
import 'dashboard_refresh.dart';

/// One approved community post, and whether it is also one of رسائل اليوم.
class _Share {
  _Share({
    required this.ref,
    required this.text,
    required this.authorName,
    required this.hadithNumber,
    required this.likeCount,
    required this.timesShown,
    required this.inDaily,
    required this.approvedAt,
  });

  final DocumentReference<Map<String, dynamic>> ref;
  final String text;
  final String authorName;
  final int hadithNumber;
  final int likeCount;
  final int timesShown;
  bool inDaily;
  final DateTime? approvedAt;
}

enum _Filter { all, daily, sharesOnly }

/// «المشاركات»: every approved community post, with where it shows.
///
/// Approval makes a post one of the community's shares. Whether it is also
/// drawn as one of رسائل اليوم is a separate choice, made in the pending
/// queue and changed here at any time. Moderators and admins both see this
/// tab: whoever approves a post can also move it.
class CommunitySharesPage extends StatefulWidget {
  const CommunitySharesPage({super.key});

  @override
  State<CommunitySharesPage> createState() => _CommunitySharesPageState();
}

class _CommunitySharesPageState extends State<CommunitySharesPage>
    with DashboardAutoRefresh {
  final _searchController = TextEditingController();
  String _search = '';
  _Filter _filter = _Filter.all;

  List<_Share>? _shares;
  Object? _loadError;
  final _busyPaths = <String>{};

  @override
  Set<String> get watchedCollections => const {'communityMessages'};

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Future<void> loadData() async {
    final snap = await FirebaseFirestore.instance
        .collection('communityMessages')
        .where('status', isEqualTo: 'approved')
        .get();
    final fresh = [
      for (final doc in snap.docs) _fromDoc(doc),
    ]..sort((a, b) {
        // Newest approval first; posts from before reviewedAt existed last.
        final ta = a.approvedAt?.millisecondsSinceEpoch ?? 0;
        final tb = b.approvedAt?.millisecondsSinceEpoch ?? 0;
        return tb.compareTo(ta);
      });
    if (!mounted) return;
    setState(() {
      _shares = fresh;
      _loadError = null;
    });
  }

  _Share _fromDoc(QueryDocumentSnapshot<Map<String, dynamic>> doc) {
    final data = doc.data();
    final when = data['reviewedAt'] ?? data['createdAt'];
    return _Share(
      ref: doc.reference,
      text: (data['message'] as String?)?.trim() ?? '',
      authorName: data['authorName'] as String? ?? '',
      hadithNumber: data['hadithNumber'] as int? ?? 0,
      likeCount: (data['likeCount'] as num?)?.toInt() ?? 0,
      timesShown: (data['timesShown'] as num?)?.toInt() ?? 0,
      inDaily: data[DailyPoolVersion.inDailyField] == true,
      approvedAt: when is Timestamp ? when.toDate() : null,
    );
  }

  @override
  void onRefreshError(Object error) {
    if (_shares == null) {
      setState(() => _loadError = error);
    } else {
      _snack('تعذّر تحديث القائمة: $error');
    }
  }

  void _snack(String text) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _setInDaily(_Share share, bool inDaily) async {
    final path = share.ref.path;
    if (!inDaily) {
      // A pinned date loses this message; say which before it happens.
      List<String> pins;
      try {
        pins = await CommunityDaily.upcomingPins(share.ref.id);
      } catch (_) {
        pins = const [];
      }
      if (!mounted) return;
      if (pins.isNotEmpty && !await _confirmUnpin(pins)) return;
    }

    setState(() => _busyPaths.add(path));
    try {
      final unpinned =
          await CommunityDaily.setInDaily(share.ref, inDaily: inDaily);
      if (!mounted) return;
      setState(() => share.inDaily = inDaily);
      _snack(
        inDaily
            ? 'أُضيفت إلى رسائل اليوم، وما زالت في المشاركات'
            : unpinned.isEmpty
                ? 'أُخرجت من رسائل اليوم، وبقيت في المشاركات'
                : 'أُخرجت من رسائل اليوم وأُزيلت من ${unpinned.length} '
                    '${unpinned.length == 1 ? 'يوم محدد' : 'أيام محددة'}',
      );
    } catch (e) {
      if (mounted) _snack('تعذّر الحفظ: $e');
    } finally {
      if (mounted) setState(() => _busyPaths.remove(path));
    }
  }

  Future<bool> _confirmUnpin(List<String> dates) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('إخراجها من رسائل اليوم؟'),
        content: Text(
          'هذه الرسالة محددة لـ ${dates.join('، ')}. ستُزال من هذه الأيام، '
          'وتُملأ خاناتها برسائل عشوائية. وتبقى في المشاركات.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('إلغاء'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('إخراجها'),
          ),
        ],
      ),
    );
    return ok == true;
  }

  @override
  Widget build(BuildContext context) {
    final shares = _shares;
    if (shares == null) {
      return Center(
        child: _loadError != null
            ? Text('تعذّر التحميل: $_loadError')
            : const CircularProgressIndicator(),
      );
    }

    final inDailyCount = shares.where((s) => s.inDaily).length;
    final sharesOnlyCount = shares.length - inDailyCount;

    final asNumber = int.tryParse(_search);
    final visible = shares.where((s) {
      final matchesFilter = switch (_filter) {
        _Filter.all => true,
        _Filter.daily => s.inDaily,
        _Filter.sharesOnly => !s.inDaily,
      };
      final matchesSearch = _search.isEmpty ||
          (asNumber != null && s.hadithNumber == asNumber) ||
          s.text.contains(_search) ||
          s.authorName.contains(_search);
      return matchesFilter && matchesSearch;
    }).toList();

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
          child: Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Row(
                    children: [
                      Icon(Icons.forum_outlined),
                      SizedBox(width: 8),
                      Text(
                        'مشاركات المجتمع المقبولة',
                        style: TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      _CountChip(
                        label: 'مقبولة',
                        count: shares.length,
                        color: Colors.blueGrey,
                      ),
                      _CountChip(
                        label: 'ضمن رسائل اليوم',
                        count: inDailyCount,
                        color: Colors.amber.shade900,
                      ),
                      _CountChip(
                        label: 'المشاركات فقط',
                        count: sharesOnlyCount,
                        color: Colors.blue.shade800,
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Text(
                    'كل رسالة مقبولة تظهر في مجتمع الحديث. التي «ضمن رسائل '
                    'اليوم» تدخل أيضاً مع رسائل اليوم، فقد تصل إلى أي قارئ. '
                    'الإضافة تدخل من سحب رسائل اليوم التالي على كل هاتف. '
                    'والمُخرجة إن كانت ضمن رسائل اليوم على هاتف تُستبدل '
                    'بغيرها عند فتح التطبيق التالي.',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _searchController,
                  decoration: const InputDecoration(
                    prefixIcon: Icon(Icons.search_rounded),
                    hintText: 'ابحث برقم الحديث أو الكاتب أو جزء من النص...',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                  onChanged: (v) => setState(() => _search = v.trim()),
                ),
              ),
              refreshing
                  ? const SizedBox(
                      width: 48,
                      height: 48,
                      child: Padding(
                        padding: EdgeInsets.all(14),
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    )
                  : IconButton(
                      icon: const Icon(Icons.refresh_rounded),
                      tooltip: 'تحديث القائمة',
                      onPressed: refreshNow,
                    ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
          child: Align(
            alignment: AlignmentDirectional.centerStart,
            child: SegmentedButton<_Filter>(
              segments: [
                ButtonSegment(
                  value: _Filter.all,
                  label: Text('الكل (${shares.length})'),
                ),
                ButtonSegment(
                  value: _Filter.daily,
                  label: Text('ضمن رسائل اليوم ($inDailyCount)'),
                ),
                ButtonSegment(
                  value: _Filter.sharesOnly,
                  label: Text('المشاركات فقط ($sharesOnlyCount)'),
                ),
              ],
              selected: {_filter},
              onSelectionChanged: (s) => setState(() => _filter = s.first),
            ),
          ),
        ),
        Expanded(
          child: visible.isEmpty
              ? Center(
                  child: Text(
                    shares.isEmpty
                        ? 'لا توجد مشاركات مقبولة بعد'
                        : 'لا توجد نتائج مطابقة',
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                  itemCount: visible.length,
                  itemBuilder: (context, i) {
                    final share = visible[i];
                    return _ShareRow(
                      key: ValueKey(share.ref.path),
                      share: share,
                      busy: _busyPaths.contains(share.ref.path),
                      onSetInDaily: (v) => _setInDaily(share, v),
                    );
                  },
                ),
        ),
      ],
    );
  }
}

class _CountChip extends StatelessWidget {
  const _CountChip({
    required this.label,
    required this.count,
    required this.color,
  });

  final String label;
  final int count;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Text(
        '$label: $count',
        style: TextStyle(fontWeight: FontWeight.w700, color: color),
      ),
    );
  }
}

class _ShareRow extends StatelessWidget {
  const _ShareRow({
    super.key,
    required this.share,
    required this.busy,
    required this.onSetInDaily,
  });

  final _Share share;
  final bool busy;
  final ValueChanged<bool> onSetInDaily;

  @override
  Widget build(BuildContext context) {
    final inDaily = share.inDaily;
    final placeColor = inDaily ? Colors.amber.shade900 : Colors.blue.shade800;
    final small = Theme.of(context).textTheme.bodySmall;

    // The text is laid out RTL on its own, as on the رسائل اليوم tab: the
    // dashboard chrome is LTR, and an Arabic paragraph in an LTR box aligns
    // left and flips its trailing punctuation.
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(
          color: inDaily
              ? Colors.amber.shade700.withValues(alpha: 0.6)
              : Colors.transparent,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SelectableText(
              share.text,
              textDirection: TextDirection.rtl,
              style: const TextStyle(fontWeight: FontWeight.w600, height: 1.6),
            ),
            const SizedBox(height: 6),
            Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              alignment: WrapAlignment.spaceBetween,
              spacing: 6,
              runSpacing: 6,
              children: [
                Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: placeColor.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            inDaily
                                ? Icons.wb_sunny_outlined
                                : Icons.forum_outlined,
                            size: 14,
                            color: placeColor,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            inDaily
                                ? 'المشاركات + رسائل اليوم'
                                : 'المشاركات فقط',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: placeColor,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Text(
                      share.authorName.isEmpty
                          ? 'الحديث ${share.hadithNumber}'
                          : '${share.authorName} · الحديث ${share.hadithNumber}',
                      style: small,
                    ),
                    Text('♥ ${share.likeCount}', style: small),
                    if (inDaily || share.timesShown > 0)
                      Text(
                        share.timesShown == 0
                            ? 'لم تُعرض في رسائل اليوم بعد'
                            : 'عُرضت في رسائل اليوم ${share.timesShown} مرة',
                        style: small,
                      ),
                  ],
                ),
                busy
                    ? const SizedBox(
                        width: 36,
                        height: 36,
                        child: Padding(
                          padding: EdgeInsets.all(8),
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                      )
                    : inDaily
                        ? OutlinedButton.icon(
                            onPressed: () => onSetInDaily(false),
                            icon: const Icon(Icons.remove_circle_outline),
                            label: const Text('أخرجها من رسائل اليوم'),
                          )
                        : FilledButton.tonalIcon(
                            onPressed: () => onSetInDaily(true),
                            icon: const Icon(Icons.add_circle_outline),
                            label: const Text('أضفها إلى رسائل اليوم'),
                          ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
