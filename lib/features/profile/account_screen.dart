import 'package:flutter/material.dart';

import '../../core/auth/auth_service.dart';
import '../../core/theme/app_palette.dart';
import '../../core/theme/app_state_controller.dart';
import '../../core/theme/app_text_styles.dart';
import '../../core/widgets/app_background.dart';
import '../../core/widgets/app_button.dart';
import '../../core/widgets/app_snack.dart';
import '../../core/widgets/circle_icon_button.dart';
import '../../core/widgets/glass_panel.dart';
import '../../core/widgets/smooth_page_route.dart';
import 'change_email_screen.dart';

/// The signed-in reader's own details: the name others see, and the address
/// the account signs in with. Opened from the settings drawer.
///
/// The actions are passed in so a test can stand in for the server; the app
/// leaves them out and gets [AuthService].
class AccountScreen extends StatefulWidget {
  const AccountScreen({
    super.key,
    this.changeName,
    this.canChangeEmail,
    this.signInProvider,
  });

  final Future<void> Function(String name)? changeName;

  /// Whether the address can be changed here (an email and password
  /// account). Null asks [AuthService].
  final bool? canChangeEmail;

  /// 'Google' or 'Apple' when the account signs in through one of them.
  /// Only read when [canChangeEmail] is false.
  final String? signInProvider;

  @override
  State<AccountScreen> createState() => _AccountScreenState();
}

class _AccountScreenState extends State<AccountScreen> {
  final _state = AppStateController();
  late final _nameController = TextEditingController(text: _state.userName);

  bool _saving = false;
  String? _nameError;

  late final bool _canChangeEmail =
      widget.canChangeEmail ?? AuthService.instance.canChangeEmail;
  late final String? _provider = widget.canChangeEmail == null
      ? AuthService.instance.signInProviderName
      : widget.signInProvider;

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  String get _typedName => _nameController.text.trim();

  bool get _nameChanged => _typedName != _state.userName.trim();

  Future<void> _saveName() async {
    final name = _typedName;
    if (name.isEmpty) {
      setState(() => _nameError = 'اكتب اسماً أو لقباً');
      return;
    }
    if (name.length > AuthService.maxDisplayNameLength) {
      setState(() => _nameError = 'الاسم أطول من اللازم، '
          '${AuthService.maxDisplayNameLength} حرفاً على الأكثر');
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _saving = true;
      _nameError = null;
    });
    try {
      await (widget.changeName ?? AuthService.instance.changeDisplayName)(name);
    } on DisplayNameTakenException {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _nameError = 'هذا الاسم مستخدم بالفعل، جرّب اسماً آخر';
      });
      return;
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _nameError = 'تعذّر حفظ الاسم الآن، تحقق من الإنترنت وحاول مرة أخرى';
      });
      return;
    }
    if (!mounted) return;
    // The auth listener brings the name in too; this shows it at once.
    _state.updateProfileName(name);
    setState(() => _saving = false);
    showAppSnack(context, 'حُفظ اسمك', tone: SnackTone.success);
  }

  Future<void> _changeEmail() async {
    final changed = await Navigator.push<bool>(
      context,
      appPageRoute(child: const ChangeEmailScreen()),
    );
    if (changed == true && mounted) {
      setState(() {});
      showAppSnack(
        context,
        'تغيّر بريد حسابك، وتدخل به من الآن',
        tone: SnackTone.success,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final textTheme = Theme.of(context).textTheme;

    return AppScreen(
      child: Column(
        children: [
          const SizedBox(height: 8),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                CircleIconButton(
                  icon: Icons.chevron_right_rounded,
                  semanticLabel: 'رجوع',
                  onTap: () => Navigator.maybePop(context),
                ),
                Semantics(
                  header: true,
                  child: Text(
                    'بيانات الحساب',
                    style: textTheme.titleMedium?.copyWith(
                      fontSize: 18,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                ),
                const SizedBox(width: CircleIconButton.slot),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Expanded(
            child: ListView(
              padding: EdgeInsets.fromLTRB(
                20,
                0,
                20,
                28 + MediaQuery.viewInsetsOf(context).bottom,
              ),
              children: [
                GlassPanel(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _Heading('الاسم أو اللقب', palette: palette),
                      const SizedBox(height: 4),
                      Text(
                        'يظهر مع ما تشاركه. ما شاركته من قبل يبقى بالاسم '
                        'الذي نُشر به.',
                        style: textTheme.bodySmall,
                      ),
                      const SizedBox(height: 12),
                      GlassField(
                        leading: Icon(
                          Icons.person_outline_rounded,
                          size: 20,
                          color: palette.goldText,
                        ),
                        child: TextField(
                          key: const ValueKey('account-name'),
                          controller: _nameController,
                          enabled: !_saving,
                          textInputAction: TextInputAction.done,
                          maxLength: AuthService.maxDisplayNameLength,
                          onChanged: (_) => setState(() => _nameError = null),
                          onSubmitted: (_) {
                            if (_nameChanged) _saveName();
                          },
                          style: TextStyle(
                            fontFamily: kSans,
                            fontSize: 14,
                            color: palette.bodyText,
                          ),
                          decoration: InputDecoration(
                            hintText: 'مثال: محمد',
                            hintStyle: TextStyle(
                              fontFamily: kSans,
                              fontSize: 13,
                              color: palette.mutedText,
                            ),
                            counterText: '',
                            border: InputBorder.none,
                            isDense: true,
                          ),
                        ),
                      ),
                      if (_nameError != null) ...[
                        const SizedBox(height: 8),
                        Semantics(
                          liveRegion: true,
                          child: Text(
                            _nameError!,
                            style: const TextStyle(
                              fontFamily: kSans,
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                              color: Color(0xFFB3261E),
                            ),
                          ),
                        ),
                      ],
                      const SizedBox(height: 14),
                      AppButton(
                        text: _saving ? 'جارٍ الحفظ…' : 'حفظ الاسم',
                        icon: Icons.check_rounded,
                        onPressed: _saving || !_nameChanged ? null : _saveName,
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                GlassPanel(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _Heading('البريد الإلكتروني', palette: palette),
                      const SizedBox(height: 8),
                      Text(
                        _state.userEmail,
                        key: const ValueKey('account-email'),
                        textDirection: TextDirection.ltr,
                        textAlign: TextAlign.right,
                        style: TextStyle(
                          fontFamily: kSans,
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                          color: palette.bodyText,
                        ),
                      ),
                      const SizedBox(height: 10),
                      if (_canChangeEmail) ...[
                        Text(
                          'نرسل رمزاً إلى البريد الجديد، ويتغيّر بعد كتابته.',
                          style: textTheme.bodySmall,
                        ),
                        const SizedBox(height: 14),
                        AppButton(
                          text: 'تغيير البريد',
                          icon: Icons.alternate_email_rounded,
                          isSecondary: true,
                          onPressed: _saving ? null : _changeEmail,
                        ),
                      ] else
                        Text(
                          _provider == null
                              ? 'بريد هذا الحساب لا يتغيّر من التطبيق.'
                              : 'حسابك يدخل عبر $_provider، وبريده يتغيّر من '
                                  'حساب $_provider نفسه.',
                          style: textTheme.bodySmall,
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Heading extends StatelessWidget {
  const _Heading(this.text, {required this.palette});

  final String text;
  final BotanicalPalette palette;

  @override
  Widget build(BuildContext context) => Text(
        text,
        style: TextStyle(
          fontFamily: kSans,
          fontSize: 15,
          fontWeight: FontWeight.w800,
          color: palette.goldText,
        ),
      );
}
