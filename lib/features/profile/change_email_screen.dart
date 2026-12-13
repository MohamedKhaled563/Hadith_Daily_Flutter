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
import '../auth/code_input.dart';
import '../auth/email_typos.dart';

/// Moves an email and password account to a new address: the new address
/// and the current password, then the six-digit code we email to the new
/// address. Pops with true once the account has moved.
///
/// The password is asked for so a phone left unlocked is not enough to take
/// the account; the code proves the reader reads the new inbox. The server
/// side is sendEmailChangeCode and confirmEmailChange in functions/src.
class ChangeEmailScreen extends StatefulWidget {
  const ChangeEmailScreen({super.key, this.sendCode, this.confirm});

  /// Stand-ins for [AuthService] in tests.
  final Future<EmailChangeSend> Function(String newEmail, String password)?
      sendCode;
  final Future<EmailChangeResult> Function(String code)? confirm;

  @override
  State<ChangeEmailScreen> createState() => _ChangeEmailScreenState();
}

class _ChangeEmailScreenState extends State<ChangeEmailScreen> {
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  final _codeController = TextEditingController();
  final _passwordFocus = FocusNode();
  final _codeFocus = FocusNode();

  bool _codeSent = false;
  bool _sending = false;
  bool _confirming = false;
  bool _obscurePassword = true;
  String? _error;
  String? _notice;
  int _resendIn = 0;
  Timer? _countdown;

  bool get _busy => _sending || _confirming;

  @override
  void dispose() {
    _countdown?.cancel();
    _emailController.dispose();
    _passwordController.dispose();
    _codeController.dispose();
    _passwordFocus.dispose();
    _codeFocus.dispose();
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

  Future<EmailChangeSend> _askForCode(String email, String password) =>
      widget.sendCode?.call(email, password) ??
      AuthService.instance.sendEmailChangeCode(
        newEmail: email,
        password: password,
      );

  Future<void> _send() async {
    final email = _emailController.text.trim();
    final password = _passwordController.text;
    if (!looksLikeEmail(email)) {
      setState(() => _error = 'أدخل بريداً إلكترونياً صحيحاً');
      return;
    }
    if (password.isEmpty) {
      setState(() => _error = 'اكتب كلمة المرور الحالية لحسابك');
      _passwordFocus.requestFocus();
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _sending = true;
      _error = null;
      _notice = null;
    });

    final EmailChangeSend result;
    try {
      result = await _askForCode(email, password);
    } on FirebaseAuthException catch (e) {
      if (!mounted) return;
      setState(() {
        _sending = false;
        _codeSent = false;
        _error = switch (e.code) {
          'wrong-password' || 'invalid-credential' =>
            'كلمة المرور غير صحيحة',
          'too-many-requests' =>
            'محاولات كثيرة، انتظر قليلاً ثم حاول مرة أخرى',
          'network-request-failed' =>
            'تعذّر الاتصال، تحقق من الإنترنت وحاول مرة أخرى',
          _ => 'تعذّر التحقق من كلمة المرور الآن، حاول مرة أخرى',
        };
      });
      return;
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

    switch (result.status) {
      case EmailChangeSendStatus.taken:
        setState(() {
          _sending = false;
          _codeSent = false;
          _error = 'هذا البريد مستخدم في حساب آخر';
        });
        return;
      case EmailChangeSendStatus.same:
        setState(() {
          _sending = false;
          _codeSent = false;
          _error = 'هذا هو بريد حسابك الحالي';
        });
        return;
      case EmailChangeSendStatus.sent:
      case EmailChangeSendStatus.wait:
        final wasSent = _codeSent;
        setState(() {
          _sending = false;
          _codeSent = true;
          if (result.status == EmailChangeSendStatus.wait) {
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
  }

  Future<void> _confirm() async {
    final code = _codeController.text;
    if (code.length != 6) {
      setState(() => _error = 'الرمز ستة أرقام');
      _codeFocus.requestFocus();
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _confirming = true;
      _error = null;
      _notice = null;
    });

    final EmailChangeResult result;
    try {
      result = await (widget.confirm?.call(code) ??
          AuthService.instance.confirmEmailChange(code));
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _confirming = false;
        _error = 'تعذّر الاتصال، تحقق من الإنترنت وحاول مرة أخرى';
      });
      return;
    }
    if (!mounted) return;

    if (result.status == EmailChangeStatus.changed) {
      Navigator.pop(context, true);
      return;
    }
    setState(() {
      _confirming = false;
      _codeController.clear();
      _error = switch (result.status) {
        EmailChangeStatus.wrong =>
          'الرمز غير صحيح، ${_attemptsLeft(result.attemptsLeft)}',
        EmailChangeStatus.expired =>
          'انتهت صلاحية هذا الرمز، ويمكن طلب رمز جديد من الزر أدناه',
        EmailChangeStatus.tooManyAttempts =>
          'انتهت المحاولات المتاحة لهذا الرمز، ويمكن طلب رمز جديد من الزر أدناه',
        EmailChangeStatus.taken =>
          'صار هذا البريد مستخدماً في حساب آخر، جرّب بريداً غيره',
        _ => 'لا يوجد رمز صالح الآن، ويمكن طلب رمز جديد من الزر أدناه',
      };
    });
    if (result.status == EmailChangeStatus.taken) {
      _editEmail(keepError: true);
    } else {
      _codeFocus.requestFocus();
    }
  }

  void _editEmail({bool keepError = false}) {
    _countdown?.cancel();
    setState(() {
      _codeSent = false;
      _resendIn = 0;
      if (!keepError) _error = null;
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
      message: _confirming ? 'جارٍ تغيير البريد…' : 'جارٍ إرسال الرمز…',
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
                minHeight:
                    (constraints.maxHeight - 36).clamp(0, double.infinity),
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  GlassPanel(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Icon(
                          Icons.alternate_email_rounded,
                          size: 40,
                          color: palette.goldText,
                        ),
                        const SizedBox(height: 12),
                        Semantics(
                          header: true,
                          child: Text(
                            _codeSent ? 'رمز التأكيد' : 'تغيير البريد',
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
                          text: _codeSent ? 'تأكيد البريد الجديد' : 'إرسال الرمز',
                          icon: _codeSent
                              ? Icons.check_rounded
                              : Icons.send_rounded,
                          onPressed:
                              _busy ? null : (_codeSent ? _confirm : _send),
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
                          text: 'رجوع',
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
          'اكتب البريد الجديد وكلمة المرور الحالية، وسنرسل إلى البريد '
          'الجديد رمزاً من ستة أرقام.',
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
            key: const ValueKey('new-email'),
            controller: _emailController,
            enabled: !_busy,
            autofocus: true,
            keyboardType: TextInputType.emailAddress,
            textInputAction: TextInputAction.next,
            textDirection: TextDirection.ltr,
            textAlign: TextAlign.left,
            onChanged: (_) {
              if (_error != null) setState(() => _error = null);
            },
            onSubmitted: (_) => _passwordFocus.requestFocus(),
            style: TextStyle(
              fontFamily: kSans,
              fontSize: 14,
              color: palette.bodyText,
            ),
            decoration: InputDecoration(
              hintText: 'البريد الجديد',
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
            key: const ValueKey('current-password'),
            controller: _passwordController,
            focusNode: _passwordFocus,
            enabled: !_busy,
            obscureText: _obscurePassword,
            textInputAction: TextInputAction.send,
            autofillHints: const [AutofillHints.password],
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
              hintText: 'كلمة المرور الحالية',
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
          'أرسلنا رمزاً من ستة أرقام إلى:',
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
          onComplete: (_) => _confirm(),
          onEdited: () {
            if (_error != null) setState(() => _error = null);
          },
          onNothingToPaste: () => setState(() => _error =
              'لا يوجد رمز منسوخ، انسخ الرمز من البريد ثم اضغط «لصق الرمز»'),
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
