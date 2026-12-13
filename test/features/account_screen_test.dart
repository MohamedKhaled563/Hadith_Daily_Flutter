import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hadith_app/core/auth/auth_service.dart';
import 'package:hadith_app/core/theme/app_state_controller.dart';
import 'package:hadith_app/core/theme/app_theme.dart';
import 'package:hadith_app/features/journey/journey_posters.dart';
import 'package:hadith_app/features/profile/account_screen.dart';
import 'package:hadith_app/features/profile/change_email_screen.dart';

/// Editing the account after sign-in: the name, and the address of an email
/// and password account. The server is stood in for; what is checked here is
/// what the reader sees and what the screen asks for.
Widget _app(Widget home) => MaterialApp(
      theme: AppTheme.light,
      darkTheme: AppTheme.dark,
      locale: const Locale('ar'),
      supportedLocales: const [Locale('ar'), Locale('en')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      home: home,
    );

Finder _button(String text) => find.ancestor(
      of: find.text(text),
      matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
    );

bool _enabled(WidgetTester tester, String text) =>
    tester.widget<ButtonStyleButton>(_button(text).first).onPressed != null;

void main() {
  setUp(() => AppStateController().updateProfileName('محمد'));

  group('the name', () {
    testWidgets('saving is offered only once the name has changed',
        (tester) async {
      final saved = <String>[];
      await tester.pumpWidget(_app(AccountScreen(
        changeName: (name) async => saved.add(name),
        canChangeEmail: true,
      )));
      await tester.pump();

      expect(find.text('محمد'), findsOneWidget);
      expect(_enabled(tester, 'حفظ الاسم'), isFalse);

      await tester.enterText(find.byKey(const ValueKey('account-name')), ' أحمد ');
      await tester.pump();
      expect(_enabled(tester, 'حفظ الاسم'), isTrue);

      await tester.tap(_button('حفظ الاسم').first);
      await tester.pumpAndSettle();
      expect(saved, ['أحمد']);
      expect(AppStateController().userName, 'أحمد');
      expect(find.text('حُفظ اسمك'), findsOneWidget);
    });

    testWidgets('a name someone else holds is refused, and says so',
        (tester) async {
      await tester.pumpWidget(_app(AccountScreen(
        changeName: (_) async => throw DisplayNameTakenException(),
        canChangeEmail: true,
      )));
      await tester.enterText(find.byKey(const ValueKey('account-name')), 'علي');
      await tester.pump();
      await tester.tap(_button('حفظ الاسم').first);
      await tester.pumpAndSettle();

      expect(find.text('هذا الاسم مستخدم بالفعل، جرّب اسماً آخر'), findsOneWidget);
      expect(AppStateController().userName, 'محمد');
    });

    testWidgets('an empty name is not sent', (tester) async {
      var calls = 0;
      await tester.pumpWidget(_app(AccountScreen(
        changeName: (_) async => calls++,
        canChangeEmail: true,
      )));
      await tester.enterText(find.byKey(const ValueKey('account-name')), '   ');
      await tester.pump();
      await tester.tap(_button('حفظ الاسم').first);
      await tester.pumpAndSettle();

      expect(calls, 0);
      expect(find.text('اكتب اسماً أو لقباً'), findsOneWidget);
    });
  });

  group('the address', () {
    testWidgets('a Google account is told where its address changes',
        (tester) async {
      await tester.pumpWidget(_app(const AccountScreen(
        canChangeEmail: false,
        signInProvider: 'Google',
      )));
      await tester.pump();

      expect(find.text('تغيير البريد'), findsNothing);
      expect(find.textContaining('من حساب Google نفسه'), findsOneWidget);
    });

    testWidgets('a password account is offered the change', (tester) async {
      await tester.pumpWidget(_app(const AccountScreen(canChangeEmail: true)));
      await tester.pump();
      expect(find.text('تغيير البريد'), findsOneWidget);
    });
  });

  group('changing the address', () {
    Future<void> fillIn(WidgetTester tester, {String password = 'pass-1234'}) async {
      await tester.enterText(
        find.byKey(const ValueKey('new-email')),
        'new@example.com',
      );
      await tester.enterText(
        find.byKey(const ValueKey('current-password')),
        password,
      );
      await tester.pump();
      await tester.tap(_button('إرسال الرمز').first);
      await tester.pumpAndSettle();
    }

    testWidgets('a wrong password stays on the first step', (tester) async {
      await tester.pumpWidget(_app(ChangeEmailScreen(
        sendCode: (_, __) async =>
            throw FirebaseAuthException(code: 'invalid-credential'),
      )));
      await fillIn(tester);

      expect(find.text('كلمة المرور غير صحيحة'), findsOneWidget);
      expect(find.text('تأكيد البريد الجديد'), findsNothing);
    });

    testWidgets('an address another account uses is refused', (tester) async {
      await tester.pumpWidget(_app(ChangeEmailScreen(
        sendCode: (_, __) async =>
            const EmailChangeSend(EmailChangeSendStatus.taken),
      )));
      await fillIn(tester);

      expect(find.text('هذا البريد مستخدم في حساب آخر'), findsOneWidget);
    });

    testWidgets('the code moves the account and the screen closes',
        (tester) async {
      final asked = <(String, String)>[];
      final codes = <String>[];
      bool? popped;
      await tester.pumpWidget(_app(Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () async {
              popped = await Navigator.push<bool>(
                context,
                MaterialPageRoute(
                  builder: (_) => ChangeEmailScreen(
                    sendCode: (email, password) async {
                      asked.add((email, password));
                      return const EmailChangeSend(
                        EmailChangeSendStatus.sent,
                        waitSeconds: 60,
                      );
                    },
                    confirm: (code) async {
                      codes.add(code);
                      return codes.length == 1
                          ? const EmailChangeResult(
                              EmailChangeStatus.wrong,
                              attemptsLeft: 4,
                            )
                          : const EmailChangeResult(EmailChangeStatus.changed);
                    },
                  ),
                ),
              );
            },
            child: const Text('افتح'),
          ),
        ),
      )));
      await tester.tap(find.text('افتح'));
      await tester.pumpAndSettle();

      await fillIn(tester);
      expect(asked, [('new@example.com', 'pass-1234')]);
      expect(find.text('new@example.com'), findsOneWidget);

      // The sixth digit sends the code by itself.
      await tester.enterText(find.byType(TextField).first, '123456');
      await tester.pump(const Duration(seconds: 1));
      expect(codes, ['123456']);
      expect(find.text('الرمز غير صحيح، بقيت ٤ محاولات'), findsOneWidget);

      await tester.enterText(find.byType(TextField).first, '654321');
      // The resend countdown keeps a timer going; let the pop finish.
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 1));

      expect(codes.last, '654321');
      expect(popped, isTrue);
    });
  });

  group('the board poster follows the chosen mode', () {
    for (final dark in [false, true]) {
      testWidgets(dark ? 'dark: emerald' : 'light: gold leaf', (tester) async {
        await tester.pumpWidget(MediaQuery(
          data: const MediaQueryData(size: Size(1080, 1350)),
          child: Center(
            child: BoardPoster(
              format: PosterFormat.feed,
              weekLabel: 'أسبوع ٧ – ١٣ ديسمبر',
              listLabel: 'النقاط',
              rows: const [PosterBoardRow(name: 'سارة', value: '١٢ نقطة')],
              dark: dark,
            ),
          ),
        ));
        final ground = tester
            .widgetList<Material>(find.byType(Material))
            .first
            .color!;
        expect(ground.computeLuminance() < .1, dark);
      });
    }
  });
}
