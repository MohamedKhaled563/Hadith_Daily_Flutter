import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import '../../data/services/daily_pool_version.dart';
import 'dashboard_refresh.dart';

class PendingQueuePage extends StatelessWidget {
  const PendingQueuePage({super.key});

  @override
  Widget build(BuildContext context) {
    final stream = FirebaseFirestore.instance
        .collection('communityMessages')
        .where('status', isEqualTo: 'pending')
        .orderBy('createdAt', descending: true)
        .snapshots();

    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: stream,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return Center(child: Text('تعذّر تحميل القائمة: ${snapshot.error}'));
        }
        if (!snapshot.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        final docs = snapshot.data!.docs;
        if (docs.isEmpty) {
          return const Center(
            child: Text(
              'لا توجد رسائل بانتظار المراجعة',
              style: TextStyle(fontSize: 16),
            ),
          );
        }

        return ListView.builder(
          padding: const EdgeInsets.all(16),
          itemCount: docs.length,
          itemBuilder: (context, index) => _PendingCard(
            key: ValueKey(docs[index].id),
            doc: docs[index],
          ),
        );
      },
    );
  }
}

class _PendingCard extends StatefulWidget {
  const _PendingCard({super.key, required this.doc});

  final QueryDocumentSnapshot<Map<String, dynamic>> doc;

  @override
  State<_PendingCard> createState() => _PendingCardState();
}

class _PendingCardState extends State<_PendingCard> {
  late final TextEditingController _textController;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _textController = TextEditingController(
      text: widget.doc.data()['message'] as String? ?? '',
    );
  }

  @override
  void dispose() {
    _textController.dispose();
    super.dispose();
  }

  /// [inDaily] is asked only of an approval: an approved post is always
  /// one of the community's shares, and with [inDaily] also one of رسائل
  /// اليوم, which every reader may be given.
  Future<void> _review(String status, {bool inDaily = false}) async {
    setState(() => _busy = true);
    final uid = FirebaseAuth.instance.currentUser?.uid;
    // Taken now: a decided post leaves the pending list, so this card is
    // gone by the time the write returns, and could not show the outcome.
    final messenger = ScaffoldMessenger.of(context);
    try {
      await widget.doc.reference.update({
        'status': status,
        // Any edit made in the text field goes out together with the
        // decision — no separate "save" step needed for the common case.
        'message': _textController.text.trim(),
        'reviewedAt': FieldValue.serverTimestamp(),
        'reviewedBy': uid,
        if (status == 'approved') DailyPoolVersion.inDailyField: inDaily,
      });
      // The shares tab lists it now, and with inDaily the daily pool has it.
      DashboardRefresh.markChanged(const ['communityMessages']);
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            status != 'approved'
                ? 'رُفضت الرسالة'
                : inDaily
                    ? 'قُبلت، وهي الآن في المشاركات وضمن رسائل اليوم'
                    : 'قُبلت، وهي الآن في المشاركات فقط',
          ),
        ),
      );
    } catch (e) {
      messenger.showSnackBar(
        SnackBar(content: Text('تعذّر الحفظ: $e')),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final data = widget.doc.data();
    final authorName = data['authorName'] as String? ?? 'فاعل خير';
    final hadithNumber = data['hadithNumber'] as int? ?? 0;
    final createdAt = data['createdAt'];
    final createdLabel = createdAt is Timestamp
        ? createdAt.toDate().toString().split('.').first
        : '';

    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                CircleAvatar(
                  child: Text(authorName.isNotEmpty ? authorName[0] : '؟'),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        authorName,
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                      Text(
                        'الحديث رقم $hadithNumber  ·  $createdLabel',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _textController,
              maxLines: null,
              enabled: !_busy,
              decoration: const InputDecoration(
                border: OutlineInputBorder(),
                helperText: 'يمكن تعديل النص قبل الموافقة أو الرفض',
              ),
            ),
            const SizedBox(height: 12),
            Directionality(
              textDirection: TextDirection.rtl,
              child: Text(
                'عند الموافقة اختر مكانها: «المشاركات فقط» تظهر في مجتمع '
                'الحديث لمن يفتحه. «المشاركات ورسائل اليوم» تدخل أيضاً مع '
                'رسائل اليوم فتصل إلى كل القرّاء. يمكن تغيير ذلك لاحقاً من '
                'تبويب «المشاركات».',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              alignment: WrapAlignment.end,
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed: _busy ? null : () => _review('rejected'),
                  icon: const Icon(Icons.close_rounded, color: Colors.red),
                  label: const Text('رفض'),
                ),
                FilledButton.tonalIcon(
                  onPressed: _busy ? null : () => _review('approved'),
                  icon: const Icon(Icons.forum_outlined),
                  label: const Text('موافقة — المشاركات فقط'),
                ),
                FilledButton.icon(
                  onPressed: _busy
                      ? null
                      : () => _review('approved', inDaily: true),
                  icon: const Icon(Icons.wb_sunny_outlined),
                  label: const Text('موافقة — المشاركات ورسائل اليوم'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
