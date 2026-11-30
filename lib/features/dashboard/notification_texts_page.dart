import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';

import '../../data/notifications/notification_catalog.dart';
import '../../data/notifications/notification_texts.dart';
import '../../data/notifications/notification_texts_store.dart';
import 'notification_messages_page.dart' show NotificationMessagesPage;

/// Reads and changes `settings/notificationTexts`, behind an interface so the
/// tab can be tested against a fake.
abstract class NotificationTextsAdmin {
  /// The texts as they are now, and again on every change.
  Stream<NotificationTexts> watch();

  /// Stores [key]'s words. A null [title] or [body] goes back to the
  /// catalog's default. One text per write: firestore.rules checks it whole.
  Future<void> saveWords(
    String key, {
    required String? title,
    required String? body,
    required String? editor,
  });

  /// Switches [key] on or off for every reader.
  Future<void> setEnabled(String key, bool enabled, {required String? editor});
}

class FirestoreNotificationTextsAdmin implements NotificationTextsAdmin {
  FirestoreNotificationTextsAdmin([FirebaseFirestore? db])
      : _ref = FirestoreNotificationTextsSource.ref(db);

  final DocumentReference<Map<String, dynamic>> _ref;

  @override
  Stream<NotificationTexts> watch() => _ref.snapshots().map((snap) {
        final data = snap.data();
        return NotificationTexts.fromJson(
          data == null ? null : FirestoreNotificationTextsSource.plain(data),
        );
      });

  Future<void> _write(
          String key, Map<String, Object?> fields, String? editor) =>
      _ref.set({
        'version': FieldValue.increment(1),
        'texts': {
          key: {
            ...fields,
            'updatedAt': FieldValue.serverTimestamp(),
            'updatedBy': editor ?? FieldValue.delete(),
          },
        },
      }, SetOptions(merge: true));

  @override
  Future<void> saveWords(
    String key, {
    required String? title,
    required String? body,
    required String? editor,
  }) =>
      _write(
          key,
          {
            'title': title ?? FieldValue.delete(),
            'body': body ?? FieldValue.delete(),
          },
          editor);

  @override
  Future<void> setEnabled(
    String key,
    bool enabled, {
    required String? editor,
  }) =>
      _write(key, {'enabled': enabled}, editor);
}

/// The dashboard's «التنبيهات» tab: every notification a reader can get,
/// filtered by tag. «الصباح والمساء» holds the reminder pool and its
/// calendar as before, beside the two slot titles. Everyone with dashboard
/// access sees every text; only an admin changes one.
class NotificationsTab extends StatefulWidget {
  const NotificationsTab({
    super.key,
    required this.isAdmin,
    this.editorEmail,
    this.admin,
    this.slotsPage,
  });

  final bool isAdmin;

  /// Who is signed in, recorded beside each change.
  final String? editorEmail;

  /// Defaults to Firestore.
  final NotificationTextsAdmin? admin;

  /// The reminder pool and its calendar. Defaults to
  /// [NotificationMessagesPage].
  final Widget? slotsPage;

  @override
  State<NotificationsTab> createState() => _NotificationsTabState();
}

class _NotificationsTabState extends State<NotificationsTab> {
  late final NotificationTextsAdmin _admin =
      widget.admin ?? FirestoreNotificationTextsAdmin();
  late final Stream<NotificationTexts> _texts = _admin.watch();

  /// Null is «الكل».
  NotificationTag? _tag;

  @override
  Widget build(BuildContext context) {
    // The dashboard's chrome stays left to right, as on every other tab
    // (dashboard_app.dart says why); the Arabic content runs right to left.
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: _rtl(Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              ChoiceChip(
                label: const Text('الكل'),
                selected: _tag == null,
                onSelected: (_) => setState(() => _tag = null),
              ),
              for (final tag in NotificationTag.values)
                ChoiceChip(
                  key: ValueKey('tag-${tag.name}'),
                  label: Text(tag.label),
                  selected: _tag == tag,
                  onSelected: (_) => setState(() => _tag = tag),
                ),
            ],
          )),
        ),
        Expanded(
          child: StreamBuilder<NotificationTexts>(
            stream: _texts,
            builder: (context, snapshot) {
              if (snapshot.hasError) {
                return Center(
                  child: Text('تعذّر تحميل نصوص التنبيهات: ${snapshot.error}'),
                );
              }
              final texts = snapshot.data;
              if (texts == null) {
                return const Center(child: CircularProgressIndicator());
              }
              return switch (_tag) {
                null => _Overview(
                    texts: texts,
                    onOpen: (tag) => setState(() => _tag = tag),
                  ),
                NotificationTag.slots => _slots(texts),
                final tag => _cards(texts, tag),
              };
            },
          ),
        ),
      ],
    );
  }

  Widget _card(NotificationTexts texts, NotificationKind kind) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: _rtl(NotificationTextCard(
          key: ValueKey(kind.key),
          kind: kind,
          texts: texts,
          canEdit: widget.isAdmin && kind.editable,
          onSave: (title, body) => _run(
            () => _admin.saveWords(
              kind.key,
              title: title,
              body: body,
              editor: widget.editorEmail,
            ),
            done: 'تم حفظ «${kind.label}»',
          ),
          onEnabled: (value) => _run(
            () => _admin.setEnabled(
              kind.key,
              value,
              editor: widget.editorEmail,
            ),
            done: value
                ? 'عاد «${kind.label}» يُرسل للقراء'
                : 'أُوقف «${kind.label}» لجميع القراء',
          ),
        )),
      );

  Widget _cards(NotificationTexts texts, NotificationTag tag) {
    final kinds = kNotificationKinds.where((k) => k.tag == tag).toList();
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 860),
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
          children: [
            _rtl(_TagNote(tag: tag, isAdmin: widget.isAdmin)),
            for (final kind in kinds) _card(texts, kind),
          ],
        ),
      ),
    );
  }

  Widget _slots(NotificationTexts texts) {
    final kinds =
        kNotificationKinds.where((k) => k.tag == NotificationTag.slots);
    final titles = kinds.map((k) => '«${texts.title(k.key)}»').join(' · ');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Card(
            margin: const EdgeInsets.only(top: 8),
            child: _rtl(ExpansionTile(
              key: const ValueKey('slot-titles'),
              leading: const Icon(Icons.title_rounded),
              title: const Text(
                'عنوانا التنبيهين',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
              subtitle: Text(titles),
              childrenPadding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
              children: [
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 560),
                  child: ListView(
                    shrinkWrap: true,
                    children: [for (final k in kinds) _card(texts, k)],
                  ),
                ),
              ],
            )),
          ),
        ),
        Expanded(
          child: widget.slotsPage ??
              NotificationMessagesPage(isAdmin: widget.isAdmin),
        ),
      ],
    );
  }

  Future<void> _run(Future<void> Function() write,
      {required String done}) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      await write();
      messenger.showSnackBar(SnackBar(content: Text(done)));
    } catch (error) {
      messenger.showSnackBar(SnackBar(content: Text('تعذّر الحفظ: $error')));
      rethrow;
    }
  }
}

/// What a tag's notifications have in common, above its cards.
class _TagNote extends StatelessWidget {
  const _TagNote({required this.tag, required this.isAdmin});

  final NotificationTag tag;
  final bool isAdmin;

  @override
  Widget build(BuildContext context) {
    final note = switch (tag) {
      NotificationTag.reading => 'تنبيهات شخصية للقارئ المسجّل، تحل محل رسالة '
          'الصباح أو تأمل المساء بحسب قراءته. إن أوقفت أحدها وصلته رسالة '
          'التنبيه العادية مكانه. في اليوم الذي تثبّت فيه رسالة تصل رسالتك '
          'للجميع.',
      NotificationTag.harvest => 'صباح الجمعة لقارئ مسجّل قرأ هذا الأسبوع. '
          'إن أوقفته جاءه صباح الجمعة بما يجيئه في غيره من الأيام.',
      NotificationTag.review => 'تنبيه المراجعة له وقته الخاص على جهاز '
          'القارئ. إن أوقفت «عدة مراجعات في يوم» ذُكر أول حديث وحده.',
      NotificationTag.submissions => 'تصل فوراً، لا في وقت محدد، ولها قناة '
          'خاصة في إعدادات الجهاز.',
      NotificationTag.bundled => 'للاطلاع فقط: هذه لا تصل إلا لجهاز لم يتصل '
          'بالخادم قط، فلا يبلغها أي تعديل من هنا.',
      NotificationTag.slots => '',
    };
    final lines = [
      if (note.isNotEmpty) note,
      if (!isAdmin && tag != NotificationTag.bundled)
        'تعديل النصوص للمشرف العام فقط.',
      if (tag != NotificationTag.bundled)
        'يصل التعديل إلى القارئ حين يفتح التطبيق، خلال ٦ ساعات من آخر تحديث '
            'عنده.',
    ];
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Text(
        lines.join('\n'),
        style: Theme.of(context).textTheme.bodySmall,
      ),
    );
  }
}

/// «الكل»: every notification on one page, its state at a glance.
class _Overview extends StatelessWidget {
  const _Overview({required this.texts, required this.onOpen});

  final NotificationTexts texts;
  final ValueChanged<NotificationTag> onOpen;

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 860),
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
          children: [
            Card(
              child: _rtl(ListTile(
                leading: const _TagBadge(NotificationTag.slots),
                title: const Text('رسائل التنبيه'),
                subtitle: const Text(
                  'نصوص رسالة الصباح وتأمل المساء، وجدولها حسب الأيام',
                ),
                trailing: const Icon(Icons.chevron_left_rounded),
                onTap: () => onOpen(NotificationTag.slots),
              )),
            ),
            for (final kind in kNotificationKinds)
              Card(
                child: _rtl(ListTile(
                  key: ValueKey('overview-${kind.key}'),
                  leading: _TagBadge(kind.tag),
                  title: Text(kind.label),
                  subtitle: Text(
                    texts.title(kind.key, sampleValues(kind)),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  trailing: Wrap(
                    spacing: 6,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      if (!texts.isEnabled(kind.key))
                        const _StateBadge('موقوف', Colors.red),
                      if (_isChanged(texts, kind))
                        const _StateBadge('معدّل', Colors.blue),
                      const Icon(Icons.chevron_left_rounded),
                    ],
                  ),
                  onTap: () => onOpen(kind.tag),
                )),
              ),
          ],
        ),
      ),
    );
  }
}

/// Arabic content inside the dashboard's left-to-right chrome.
Widget _rtl(Widget child) =>
    Directionality(textDirection: TextDirection.rtl, child: child);

bool _isChanged(NotificationTexts texts, NotificationKind kind) {
  final override = texts.overrides[kind.key];
  return override != null && (override.title != null || override.body != null);
}

class _TagBadge extends StatelessWidget {
  const _TagBadge(this.tag);

  final NotificationTag tag;

  static const _colors = {
    NotificationTag.slots: Colors.teal,
    NotificationTag.reading: Colors.indigo,
    NotificationTag.harvest: Colors.orange,
    NotificationTag.review: Colors.purple,
    NotificationTag.submissions: Colors.green,
    NotificationTag.bundled: Colors.blueGrey,
  };

  @override
  Widget build(BuildContext context) {
    final color = _colors[tag]!;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        tag.label,
        style: TextStyle(
          color: color.shade800,
          fontSize: 12,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

class _StateBadge extends StatelessWidget {
  const _StateBadge(this.label, this.color);

  final String label;
  final MaterialColor color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        border: Border.all(color: color.shade300),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        label,
        style: TextStyle(color: color.shade700, fontSize: 12),
      ),
    );
  }
}

/// One notification: when it goes out, its words, a preview of what a
/// reader sees, and for an admin the switch and the editor.
class NotificationTextCard extends StatefulWidget {
  const NotificationTextCard({
    super.key,
    required this.kind,
    required this.texts,
    required this.canEdit,
    required this.onSave,
    required this.onEnabled,
  });

  final NotificationKind kind;
  final NotificationTexts texts;
  final bool canEdit;

  /// Null title or body is the default.
  final Future<void> Function(String? title, String? body) onSave;
  final Future<void> Function(bool enabled) onEnabled;

  @override
  State<NotificationTextCard> createState() => _NotificationTextCardState();
}

class _NotificationTextCardState extends State<NotificationTextCard> {
  late final TextEditingController _title;
  TextEditingController? _body;
  final _titleFocus = FocusNode();
  final _bodyFocus = FocusNode();
  TextEditingController? _lastFocused;
  bool _busy = false;

  NotificationKind get _kind => widget.kind;
  TextOverride? get _override => widget.texts.overrides[_kind.key];

  /// What the fields hold when nothing is being edited.
  String get _storedTitle => _override?.title ?? _kind.title;
  String? get _storedBody =>
      _kind.hasBody ? _override?.body ?? _kind.body : null;

  @override
  void initState() {
    super.initState();
    _title = TextEditingController(text: _storedTitle)..addListener(_changed);
    if (_kind.hasBody) {
      _body = TextEditingController(text: _storedBody)..addListener(_changed);
    }
    _titleFocus.addListener(() {
      if (_titleFocus.hasFocus) _lastFocused = _title;
    });
    _bodyFocus.addListener(() {
      if (_bodyFocus.hasFocus) _lastFocused = _body;
    });
  }

  void _changed() => setState(() {});

  bool get _dirty =>
      _title.text != _storedTitle ||
      (_body != null && _body!.text != _storedBody);

  @override
  void didUpdateWidget(NotificationTextCard old) {
    super.didUpdateWidget(old);
    // Someone else saved, or this card did: show what is stored now, unless
    // the admin is in the middle of changing it.
    final oldTitle = old.texts.overrides[_kind.key]?.title ?? _kind.title;
    final oldBody = _kind.hasBody
        ? old.texts.overrides[_kind.key]?.body ?? _kind.body
        : null;
    final untouched =
        _title.text == oldTitle && (_body == null || _body!.text == oldBody);
    if (untouched) {
      if (_title.text != _storedTitle) _title.text = _storedTitle;
      if (_body != null && _body!.text != _storedBody) {
        _body!.text = _storedBody!;
      }
    }
  }

  @override
  void dispose() {
    _title.dispose();
    _body?.dispose();
    _titleFocus.dispose();
    _bodyFocus.dispose();
    super.dispose();
  }

  String? _problem(TextEditingController? c) =>
      c == null ? null : templateProblem(_kind, c.text);

  void _insert(String token) {
    final c = _lastFocused ?? _body ?? _title;
    final text = c.text;
    final selection = c.selection;
    final start = selection.isValid ? selection.start : text.length;
    final end = selection.isValid ? selection.end : text.length;
    c.value = TextEditingValue(
      text: text.replaceRange(start, end, token),
      selection: TextSelection.collapsed(offset: start + token.length),
    );
  }

  Future<void> _guard(Future<void> Function() action) async {
    setState(() => _busy = true);
    try {
      await action();
    } catch (_) {
      // Reported by the tab.
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _save() => _guard(() {
        final title = _title.text.trim();
        final body = _body?.text.trim();
        return widget.onSave(
          title == _kind.title ? null : title,
          body == null || body == _kind.body ? null : body,
        );
      });

  Future<void> _restore() async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: Text('استعادة النص الأصلي لـ«${_kind.label}»؟'),
          content: Text(
            [_kind.title, if (_kind.body != null) _kind.body!].join('\n'),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('إلغاء'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('استعادة'),
            ),
          ],
        ),
      ),
    );
    if (yes != true) return;
    _title.text = _kind.title;
    if (_body != null) _body!.text = _kind.body!;
    await _guard(() => widget.onSave(null, null));
  }

  void _discard() {
    _title.text = _storedTitle;
    if (_body != null) _body!.text = _storedBody!;
  }

  /// The words a reader would get from what is in the fields: an unusable
  /// template is replaced by the default, as the app does.
  ({String title, String body}) _preview() {
    final values = sampleValues(_kind);
    String pick(String typed, String fallback) => fillTemplate(
          templateProblem(_kind, typed) == null ? typed.trim() : fallback,
          values,
        );
    final title = pick(_title.text, _kind.title);
    final body =
        _body == null ? _previewBodyOf(_kind) : pick(_body!.text, _kind.body!);
    return (title: title, body: body);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final enabled = widget.texts.isEnabled(_kind.key);
    final changed = _isChanged(widget.texts, _kind);
    final override = _override;
    final preview = _preview();
    final titleProblem = _problem(_title);
    final bodyProblem = _problem(_body);
    final canSave = widget.canEdit &&
        _dirty &&
        !_busy &&
        titleProblem == null &&
        bodyProblem == null;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                _TagBadge(_kind.tag),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    _kind.label,
                    style: theme.textTheme.titleMedium
                        ?.copyWith(fontWeight: FontWeight.w700),
                  ),
                ),
                if (changed) ...[
                  const _StateBadge('معدّل', Colors.blue),
                  const SizedBox(width: 8),
                ],
                if (_kind.canDisable) ...[
                  Text(enabled ? 'يُرسل' : 'موقوف'),
                  Switch(
                    key: ValueKey('switch-${_kind.key}'),
                    value: enabled,
                    onChanged: widget.canEdit && !_busy
                        ? (v) => _guard(() => widget.onEnabled(v))
                        : null,
                  ),
                ],
              ],
            ),
            const SizedBox(height: 8),
            _Line(icon: Icons.schedule_rounded, text: _kind.when),
            _Line(
              icon: Icons.notifications_none_rounded,
              text: 'قناته في إعدادات الجهاز: «${_kind.channel}»',
            ),
            const SizedBox(height: 12),
            LayoutBuilder(
              builder: (context, constraints) {
                final fields = _fields(titleProblem, bodyProblem);
                final shown = _NotificationPreview(
                  title: preview.title,
                  body: preview.body,
                  off: !enabled,
                );
                if (constraints.maxWidth < 640) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [fields, const SizedBox(height: 12), shown],
                  );
                }
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(flex: 3, child: fields),
                    const SizedBox(width: 16),
                    Expanded(flex: 2, child: shown),
                  ],
                );
              },
            ),
            if (widget.canEdit) ...[
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  FilledButton.icon(
                    key: ValueKey('save-${_kind.key}'),
                    onPressed: canSave ? _save : null,
                    icon: const Icon(Icons.save_rounded),
                    label: const Text('حفظ'),
                  ),
                  if (_dirty)
                    TextButton(
                      onPressed: _busy ? null : _discard,
                      child: const Text('تراجع عن التعديل'),
                    ),
                  if (changed)
                    TextButton.icon(
                      key: ValueKey('restore-${_kind.key}'),
                      onPressed: _busy ? null : _restore,
                      icon: const Icon(Icons.restore_rounded),
                      label: const Text('استعادة النص الأصلي'),
                    ),
                  if (_busy)
                    const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                ],
              ),
            ],
            if (override?.updatedAt != null) ...[
              const SizedBox(height: 8),
              Text(
                'آخر تعديل: ${_formatTime(override!.updatedAt!)}'
                '${override.updatedBy == null ? '' : ' — ${override.updatedBy}'}',
                style: theme.textTheme.bodySmall,
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _fields(String? titleProblem, String? bodyProblem) {
    final readOnly = !widget.canEdit;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          key: ValueKey('title-${_kind.key}'),
          controller: _title,
          focusNode: _titleFocus,
          readOnly: readOnly,
          maxLength: readOnly ? null : kNotificationTextMaxLength,
          decoration: InputDecoration(
            labelText: 'العنوان',
            border: const OutlineInputBorder(),
            errorText: titleProblem,
            isDense: true,
          ),
        ),
        const SizedBox(height: 8),
        if (_body != null)
          TextField(
            key: ValueKey('body-${_kind.key}'),
            controller: _body,
            focusNode: _bodyFocus,
            readOnly: readOnly,
            minLines: 2,
            maxLines: 4,
            maxLength: readOnly ? null : kNotificationTextMaxLength,
            decoration: InputDecoration(
              labelText: 'النص',
              border: const OutlineInputBorder(),
              errorText: bodyProblem,
              isDense: true,
            ),
          )
        else
          _Line(
            icon: Icons.info_outline_rounded,
            text: _kind.bodyNote ?? '',
          ),
        if (_kind.placeholders.isNotEmpty) ...[
          const SizedBox(height: 4),
          Text(
            widget.canEdit
                ? 'اضغط عنصراً لإدراجه في موضع المؤشر، ويملؤه التطبيق لكل قارئ:'
                : 'عناصر يملؤها التطبيق لكل قارئ:',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 4),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final p in _kind.placeholders)
                ActionChip(
                  key: ValueKey('chip-${_kind.key}-${p.key}'),
                  label: Text('{${p.key}}'),
                  tooltip: '${p.label}، مثل: ${p.sample}',
                  onPressed:
                      widget.canEdit ? () => _insert('{${p.key}}') : null,
                ),
            ],
          ),
        ],
      ],
    );
  }
}

String _previewBodyOf(NotificationKind kind) => switch (kind.key) {
      NotificationKeys.approvalOne => 'الكلمة الطيبة صدقة',
      _ => kBundledReminderTexts.first,
    };

String _formatTime(DateTime t) {
  String two(int n) => n.toString().padLeft(2, '0');
  return '${t.year}-${two(t.month)}-${two(t.day)} '
      '${two(t.hour)}:${two(t.minute)}';
}

class _Line extends StatelessWidget {
  const _Line({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.bodySmall;
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 16, color: style?.color),
          const SizedBox(width: 6),
          Expanded(child: Text(text, style: style)),
        ],
      ),
    );
  }
}

/// Roughly how the notification sits on a phone's lock screen, filled with
/// sample values.
class _NotificationPreview extends StatelessWidget {
  const _NotificationPreview({
    required this.title,
    required this.body,
    required this.off,
  });

  final String title;
  final String body;
  final bool off;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final card = Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              CircleAvatar(
                radius: 9,
                backgroundColor: theme.colorScheme.primary,
                child: Icon(
                  Icons.menu_book_rounded,
                  size: 11,
                  color: theme.colorScheme.onPrimary,
                ),
              ),
              const SizedBox(width: 6),
              Text('طيّب قلبك · الآن', style: theme.textTheme.bodySmall),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            title,
            key: const ValueKey('preview-title'),
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 2),
          Text(body, key: const ValueKey('preview-body')),
        ],
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          off ? 'معاينة — موقوف، لا يصل لأحد' : 'معاينة بقيم تجريبية',
          style: theme.textTheme.bodySmall,
        ),
        const SizedBox(height: 4),
        Opacity(opacity: off ? 0.45 : 1, child: card),
      ],
    );
  }
}
