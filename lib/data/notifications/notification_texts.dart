/// The words each notification says right now: the catalog's defaults, with
/// whatever an admin changed in the dashboard laid over them.
///
/// Pure Dart, so the planner can use it and every case can be tested
/// without a device. Loading and caching it is NotificationTextsStore's job.
library;

import 'notification_catalog.dart';

/// The cap firestore.rules puts on a title or body in
/// `settings/notificationTexts`.
const kNotificationTextMaxLength = 300;

/// A `{name}` in a template. Anything between braces counts, so a name the
/// app does not know (or one typed in Arabic) is caught rather than shown to
/// readers as it is.
final _placeholder = RegExp(r'\{([^{}]*)\}');

/// Why [text] cannot be used in [kind]'s words, or null if it can.
String? templateProblem(NotificationKind kind, String text) {
  final trimmed = text.trim();
  if (trimmed.isEmpty) return 'النص فارغ';
  if (trimmed.length > kNotificationTextMaxLength) {
    return 'النص طويل جداً '
        '(${trimmed.length}/$kNotificationTextMaxLength حرف)';
  }
  final known = {for (final p in kind.placeholders) p.key};
  for (final match in _placeholder.allMatches(trimmed)) {
    final name = match.group(1)!;
    if (!known.contains(name)) {
      return known.isEmpty
          ? 'هذا التنبيه لا يقبل عناصر مثل {$name}'
          : 'العنصر {$name} غير معروف لهذا التنبيه';
    }
  }
  return null;
}

/// [template] with each `{name}` replaced from [values]. A name with no
/// value is left as it is.
String fillTemplate(String template, Map<String, String> values) =>
    template.replaceAllMapped(
      _placeholder,
      (m) => values[m.group(1)] ?? m.group(0)!,
    );

/// [kind]'s placeholders filled with their samples, for a preview.
Map<String, String> sampleValues(NotificationKind kind) => {
      for (final p in kind.placeholders) p.key: p.sample,
    };

/// An admin's change to one notification. A null field keeps the default.
class TextOverride {
  const TextOverride({
    this.enabled,
    this.title,
    this.body,
    this.updatedAt,
    this.updatedBy,
  });

  final bool? enabled;
  final String? title;
  final String? body;
  final DateTime? updatedAt;

  /// The email of the admin who last changed it.
  final String? updatedBy;

  /// Reads one entry of `texts`, dropping anything malformed rather than
  /// throwing: a half-written doc must never stop a notification going out.
  /// `updatedAt` may be a DateTime or milliseconds since the epoch.
  static TextOverride? parse(Object? raw) {
    if (raw is! Map) return null;
    String? text(Object? value) =>
        value is String && value.trim().isNotEmpty ? value : null;
    final at = raw['updatedAt'];
    return TextOverride(
      enabled: raw['enabled'] is bool ? raw['enabled'] as bool : null,
      title: text(raw['title']),
      body: text(raw['body']),
      updatedAt: at is DateTime
          ? at
          : at is int
              ? DateTime.fromMillisecondsSinceEpoch(at)
              : null,
      updatedBy: text(raw['updatedBy']),
    );
  }

  Map<String, Object> toJson() => {
        if (enabled != null) 'enabled': enabled!,
        if (title != null) 'title': title!,
        if (body != null) 'body': body!,
        if (updatedAt != null) 'updatedAt': updatedAt!.millisecondsSinceEpoch,
        if (updatedBy != null) 'updatedBy': updatedBy!,
      };
}

/// One notification's words, ready to send.
class RenderedText {
  const RenderedText({required this.title, required this.body});

  final String title;
  final String body;
}

class NotificationTexts {
  const NotificationTexts({this.overrides = const {}, this.version = 0});

  /// Nothing changed from the dashboard: every notification as written in
  /// the catalog.
  static const defaults = NotificationTexts();

  /// By catalog key. Only keys an admin may change are ever kept.
  final Map<String, TextOverride> overrides;

  /// Moves on with every save from the dashboard.
  final int version;

  /// Reads `settings/notificationTexts`, or its cached copy. Null, or a doc
  /// with nothing usable in it, is [defaults].
  factory NotificationTexts.fromJson(Map<String, dynamic>? data) {
    if (data == null) return defaults;
    final texts = data['texts'];
    final overrides = <String, TextOverride>{};
    if (texts is Map) {
      for (final key in kEditableNotificationKeys) {
        final parsed = TextOverride.parse(texts[key]);
        if (parsed != null) overrides[key] = parsed;
      }
    }
    final version = data['version'];
    return NotificationTexts(
      overrides: overrides,
      version: version is num ? version.toInt() : 0,
    );
  }

  Map<String, Object> toJson() => {
        'version': version,
        'texts': {
          for (final entry in overrides.entries)
            entry.key: entry.value.toJson(),
        },
      };

  static NotificationKind _kind(String key) {
    final kind = kNotificationCatalog[key];
    if (kind == null) throw ArgumentError.value(key, 'key', 'not in catalog');
    return kind;
  }

  /// Whether [key] goes out at all. Only an admin's switch turns one off.
  bool isEnabled(String key) {
    final kind = _kind(key);
    if (!kind.canDisable) return true;
    return overrides[key]?.enabled ?? true;
  }

  /// [key]'s title with [values] filled in.
  String title(String key, [Map<String, String> values = const {}]) {
    final kind = _kind(key);
    return _pick(kind, overrides[key]?.title, kind.title, values);
  }

  /// [key]'s body with [values] filled in, or null for a notification whose
  /// body comes from elsewhere (see [NotificationKind.body]).
  String? body(String key, [Map<String, String> values = const {}]) {
    final kind = _kind(key);
    final fallback = kind.body;
    if (fallback == null) return null;
    return _pick(kind, overrides[key]?.body, fallback, values);
  }

  /// [key]'s words with [values] filled in, or null when an admin has
  /// switched it off.
  RenderedText? render(String key, [Map<String, String> values = const {}]) {
    if (!isEnabled(key)) return null;
    return RenderedText(
      title: title(key, values),
      body: body(key, values) ?? '',
    );
  }

  /// The admin's words when they can be used, else the default. A template
  /// the dashboard should have refused (an unknown `{name}`, empty, too
  /// long) never reaches a reader: the default goes out in its place.
  static String _pick(
    NotificationKind kind,
    String? custom,
    String fallback,
    Map<String, String> values,
  ) {
    if (kind.editable &&
        custom != null &&
        templateProblem(kind, custom) == null) {
      return fillTemplate(custom.trim(), values);
    }
    return fillTemplate(fallback, values);
  }
}
