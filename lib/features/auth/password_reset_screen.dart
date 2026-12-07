import 'dart:async';

import 'package:cloud_functions/cloud_functions.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import '../../core/auth/auth_service.dart';
import '../../core/theme/app_palette.dart';
import '../../core/theme/app_text_styles.dart';
import '../../core/utils/arabic_numerals.dart';
import '../../core/widgets/app_background.dart';
import '../../core/widgets/app_button.dart';
import '../../core/widgets/app_loading_overlay.dart';
import '../../core/widgets/glass_panel.dart';
import '../../core/widgets/tap_target.dart';
import 'code_input.dart';
import 'email_typos.dart';

/// "Forgot password", by code: the reader gives their address, we email a
/// six-digit code from the app's own address, and they type it here with a
/// new password. Then they are signed straight in.
///
/// Replaces Firebase's reset link, which arrived in English from a
/// firebaseapp.com address and sent the reader off to a web page. Pops with
/// true once signed in, so the login screen can carry on as after any
/// sign-in.
///
/// The server answers the same whether or not the address has an account, so
/// the wording here never claims an account exists.
class PasswordResetScreen extends StatefulWidget {
  const PasswordResetScreen({super.key, this.initialEmail = ''});

  final String initialEmail;

  @override
  State<PasswordResetScreen> createState() => _PasswordResetScreenState();
}

class _PasswordResetScreenState extends State<PasswordResetScreen> {
  late final _emailController = TextEditingController(text: widget.initialEmail);
  final _codeController = TextEditingController();
  final _passwordController = TextEditingController();
  final _codeFocus = FocusNode();
  final _passwordFocus = FocusNode();

  bool _codeSent = false;
  bool _sending = false;
  bool _resetting = false;
  bool _obscurePassword = true;
  String? _error;
  String? _notice;
  int _resendIn = 0;
  Timer? _countdown;

  bool get _busy => _sending || _resetting;

  @override
  void dispose() {
    _countdown?.cancel();
    _emailController.dispose();
    _codeController.dispose();
    _passwordController.dispose();
    _codeFocus.dispose();
    _passwordFocus.dispose();
    super.dispose();
  }

  void _startCountdown(int seconds) {
    _countdown?.cancel();
    setState(() => _resendIn = seconds);
    _countdown = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      setState(() => _resendIn -= 1);
      if (_resendIn <= 0) timer.cancel();
    });
  }

  Future<void> _send() async {
    final email = _emailController.text.trim();
    if (!looksLikeEmail(email)) {
      setState(() => _error = 'أدخل بريداً إلكترونياً صحيحاً');
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _sending = true;
      _error = null;
      _notice = null;
    });

    final EmailCodeSend result;
    try {
      result = await AuthService.instance.sendPasswordResetCode(email);
    } on FirebaseFunctionsException {
      if (!mounted) return;
      setState(() {
        _sending = false;
        _error = 'تعذّر إرسال الرمز الآن، حاول مرة أخرى بعد قليل';
      });
      return;
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _sending = false;
        _error = 'تعذّر الاتصال، تحقق من الإنترنت وحاول مرة أخرى';
      });
      return;
    }
    if (!mounted) return;

    final wasSent = _codeSent;
    setState(() {
      _sending = false;
      _codeSent = true;
      if (result.status == EmailCodeSendStatus.wait) {
        _notice = 'أرسلنا رمزاً قبل قليل، ويمكن طلب رمز جديد بعد '
            '${_formatWait(result.waitSeconds)}';
      } else if (wasSent) {
        _notice = 'أرسلنا رمزاً جديداً، والرمز السابق لم يعد صالحاً';
        _codeController.clear();
      }
    });
    _startCountdown(result.waitSeconds);
    _codeFocus.requestFocus();
  }

  Future<void> _reset() async {
    final code = _codeController.text;
    final password = _passwordController.text;
    if (code.length != 6) {
      setState(() => _error = 'الرمز ستة أرقام');
      _codeFocus.requestFocus();
      return;
    }
    if (password.length < 8) {
      setState(() => _error = 'كلمة المرور يجب ألا تقل عن ٨ أحرف');
      _passwordFocus.requestFocus();
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _resetting = true;
      _error = null;
      _notice = null;
    });

    final PasswordResetResult result;
    try {
      result = await AuthService.instance.resetPasswordWithCode(
        email: _emailController.text,
        code: code,
        newPassword: password,
      );
    } on FirebaseAuthException {
      // The password was saved; only the automatic sign-in after it failed.
      if (!mounted) return;
      setState(() {
        _resetting = false;
        _error = 'حُفظت كلمة المرور الجديدة، لكن تعذّر الدخول تلقائياً. '
            'يمكن الدخول بها الآن من شاشة تسجيل الدخول';
      });
      return;
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _resetting = false;
        _error = 'تعذّر الاتصال، تحقق من الإنترنت وحاول مرة أخرى';
      });
      return;
    }
    if (!mounted) return;

    if (result.status == PasswordResetStatus.reset) {
      Navigator.pop(context, true);
      return;
    }
    setState(() {
      _resetting = false;
      _codeController.clear();
      _error = switch (result.status) {
        PasswordResetStatus.wrong =>
          'الرمز غير صحيح، ${_attemptsLeft(result.attemptsLeft)}',
        PasswordResetStatus.expired =>
          'انتهت صلاحية هذا الرمز، ويمكن طلب رمز جديد من الزر أدناه',
        PasswordResetStatus.tooManyAttempts =>
          'انتهت المحاولات المتاحة لهذا الرمز، ويمكن طلب رمز جديد من الزر أدناه',
        _ => 'لا يوجد رمز صالح لهذا البريد، ويمكن طلب رمز جديد من الزر أدناه',
      };
    });
    _codeFocus.requestFocus();
  }

  void _editEmail() {
    _countdown?.cancel();
    setState(() {
      _codeSent = false;
      _resendIn = 0;
      _error = null;
      _notice = null;
      _codeController.clear();
    });
  }

  static String _attemptsLeft(int left) => switch (left) {
        1 => 'بقيت محاولة واحدة',
        2 => 'بقيت محاولتان',
        _ => 'بقيت ${toArabicDigits(left)} محاولات',
      };

  static String _formatWait(int seconds) {
    if (seconds < 60) return '${toArabicDigits(seconds)} ثانية';
    final minutes = (seconds / 60).ceil();
    if (minutes < 60) return '${toArabicDigits(minutes)} دقيقة';
    return '${toArabicDigits((minutes / 60).ceil())} ساعة';
  }

  static String _clock(int seconds) {
    final m = seconds ~/ 60;
    final s = (seconds % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final textTheme = Theme.of(context).textTheme;

    return AppLoadingOverlay(
      visible: _busy,
      message: _resetting ? 'جارٍ حفظ كلمة المرور…' : 'جارٍ إرسال الرمز…',
      child: AppScreen(
        child: LayoutBuilder(
          builder: (context, constraints) => SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(
              20,
              12,
              20,
              24 + MediaQuery.viewInsetsOf(context).bottom,
            ),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                minHeight: (constraints.maxHeight - 36).clamp(0, double.infinity),
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  GlassPanel(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Icon(
                          Icons.lock_reset_rounded,
                          size: 40,
                          color: palette.goldText,
                        ),
                        const SizedBox(height: 12),
                        Semantics(
                          header: true,
                          child: Text(
                            _codeSent ? 'كلمة مرور جديدة' : 'نسيت كلمة المرور؟',
                            textAlign: TextAlign.center,
                            style: textTheme.headlineMedium,
                          ),
                        ),
                        const SizedBox(height: 10),
                        if (!_codeSent) ..._emailStep(palette, textTheme),
                        if (_codeSent) ..._codeStep(palette, textTheme),
                        if (_error != null || _notice != null) ...[
                          const SizedBox(height: 12),
                          Semantics(
                            liveRegion: true,
                            child: Text(
                              _error ?? _notice!,
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontFamily: kSans,
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                                color: _error != null
                                    ? const Color(0xFFB3261E)
                                    : palette.goldText,
                              ),
                            ),
                          ),
                        ],
                        const SizedBox(height: 20),
                        AppButton(
                          text: _codeSent ? 'حفظ كلمة المرور والدخول' : 'إرسال الرمز',
                          icon: _codeSent ? Icons.check_rounded : Icons.send_rounded,
                          onPressed: _busy ? null : (_codeSent ? _reset : _send),
                        ),
                        const SizedBox(height: 10),
                        if (_codeSent) ...[
                          _LinkButton(
                            text: _resendIn > 0
                                ? 'إرسال رمز جديد بعد ${_resendIn > 600 ? _formatWait(_resendIn) : _clock(_resendIn)}'
                                : 'إرسال رمز جديد',
                            color: palette.goldText,
                            onPressed: _busy || _resendIn > 0 ? null : _send,
                          ),
                          _LinkButton(
                            text: 'تعديل البريد',
                            color: palette.mutedText,
                            onPressed: _busy ? null : _editEmail,
                          ),
                        ],
                        _LinkButton(
                          text: 'رجوع إلى تسجيل الدخول',
                          color: palette.mutedText,
                          onPressed: _busy
                              ? null
                              : () => Navigator.pop(context, false),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _emailStep(BotanicalPalette palette, TextTheme textTheme) => [
        Text(
          'اكتب بريد حسابك، وسنرسل إليه رمزاً من ستة أرقام لاختيار كلمة '
          'مرور جديدة.',
          textAlign: TextAlign.center,
          style: textTheme.bodySmall,
        ),
        const SizedBox(height: 20),
        GlassField(
          leading: Icon(
            Icons.mail_outline_rounded,
            size: 20,
            color: palette.goldText,
          ),
          child: TextField(
            controller: _emailController,
            enabled: !_busy,
            autofocus: widget.initialEmail.isEmpty,
            keyboardType: TextInputType.emailAddress,
            textInputAction: TextInputAction.send,
            autofillHints: const [AutofillHints.username],
            textDirection: TextDirection.ltr,
            textAlign: TextAlign.left,
            onChanged: (_) {
              if (_error != null) setState(() => _error = null);
            },
            onSubmitted: (_) => _send(),
            style: TextStyle(
              fontFamily: kSans,
              fontSize: 14,
              color: palette.bodyText,
            ),
            decoration: InputDecoration(
              hintText: 'name@example.com',
              hintTextDirection: TextDirection.ltr,
              hintStyle: TextStyle(
                fontFamily: kSans,
                fontSize: 13,
                color: palette.mutedText,
              ),
              border: InputBorder.none,
              isDense: true,
            ),
          ),
        ),
      ];

  List<Widget> _codeStep(BotanicalPalette palette, TextTheme textTheme) => [
        Text(
          'إن كان لهذا البريد حساب فقد أرسلنا إليه رمزاً من ستة أرقام:',
          textAlign: TextAlign.center,
          style: textTheme.bodySmall,
        ),
        const SizedBox(height: 4),
        Text(
          _emailController.text.trim(),
          textAlign: TextAlign.center,
          textDirection: TextDirection.ltr,
          style: TextStyle(
            fontFamily: kSans,
            fontSize: 14,
            fontWeight: FontWeight.w700,
            color: palette.bodyText,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          'يصل عادةً خلال دقيقة، وإن تأخر فقد يكون في الرسائل غير المرغوب فيها.',
          textAlign: TextAlign.center,
          style: textTheme.bodySmall?.copyWith(color: palette.mutedText),
        ),
        const SizedBox(height: 20),
        CodeField(
          controller: _codeController,
          focusNode: _codeFocus,
          enabled: !_busy,
          autofocus: true,
          // The code alone isn't enough here: the new password comes next.
          onComplete: (_) => _passwordFocus.requestFocus(),
          onEdited: () {
            if (_error != null) setState(() => _error = null);
          },
          onNothingToPaste: () => setState(() => _error =
              'لا يوجد رمز منسوخ، انسخ الرمز من البريد ثم اضغط «لصق الرمز»'),
        ),
        const SizedBox(height: 10),
        GlassField(
          leading: Icon(
            Icons.lock_outline_rounded,
            size: 20,
            color: palette.goldText,
          ),
          trailing: TapTarget(
            onTap: () => setState(() => _obscurePassword = !_obscurePassword),
            semanticLabel:
                _obscurePassword ? 'إظهار كلمة المرور' : 'إخفاء كلمة المرور',
            toggled: !_obscurePassword,
            minSize: 44,
            child: Icon(
              _obscurePassword
                  ? Icons.visibility_outlined
                  : Icons.visibility_off_outlined,
              size: 20,
              color: palette.mutedText,
            ),
          ),
          child: TextField(
            controller: _passwordController,
            focusNode: _passwordFocus,
            enabled: !_busy,
            obscureText: _obscurePassword,
            textInputAction: TextInputAction.done,
            autofillHints: const [AutofillHints.newPassword],
            textDirection: TextDirection.ltr,
            textAlign: TextAlign.left,
            onChanged: (_) {
              if (_error != null) setState(() => _error = null);
            },
            onSubmitted: (_) => _reset(),
            style: TextStyle(
              fontFamily: kSans,
              fontSize: 14,
              color: palette.bodyText,
            ),
            decoration: InputDecoration(
              hintText: 'كلمة المرور الجديدة، ٨ أحرف على الأقل',
              hintStyle: TextStyle(
                fontFamily: kSans,
                fontSize: 13,
                color: palette.mutedText,
              ),
              border: InputBorder.none,
              isDense: true,
            ),
          ),
        ),
      ];
}

class _LinkButton extends StatelessWidget {
  const _LinkButton({
    required this.text,
    required this.color,
    required this.onPressed,
  });

  final String text;
  final Color color;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return TextButton(
      onPressed: onPressed,
      style: TextButton.styleFrom(
        minimumSize: const Size(0, 48),
        foregroundColor: color,
      ),
      child: Text(
        text,
        textAlign: TextAlign.center,
        style: const TextStyle(
          fontFamily: kSans,
          fontSize: 13,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}
