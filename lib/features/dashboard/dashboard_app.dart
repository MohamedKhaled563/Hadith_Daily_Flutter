import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import '../../core/auth/auth_service.dart';
import 'bulk_add_page.dart';
import 'bulk_change_requests_page.dart';
import 'community_shares_page.dart';
import 'content_reports_page.dart';
import 'daily_message_schedule_page.dart';
import 'feedback_messages_page.dart';
import 'notification_texts_page.dart';
import 'pending_queue_page.dart';
import 'users_page.dart';
import 'weekly_board_page.dart';

class DashboardApp extends StatelessWidget {
  const DashboardApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'لوحة الإشراف — طيّب قلبك',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        colorSchemeSeed: const Color(0xFF3C5940),
        fontFamily: 'Tajawal',
      ),
      // The dashboard's own chrome (tables, lists, forms, scrollbars) is
      // Latin-aligned tooling, not the mobile app's Arabic reading surface —
      // forcing the whole tree RTL just because its labels are Arabic text
      // was what pushed every list's scrollbar to the left. Arabic text
      // still shapes and aligns correctly on its own inside an LTR
      // container; only the surrounding layout direction changes here.
      builder: (context, child) =>
          Directionality(textDirection: TextDirection.ltr, child: child!),
      home: const _AuthGate(),
    );
  }
}

/// Three states: signed out → sign-in form; signed in but not a
/// moderator/admin → access-denied notice; signed in with the role →
/// the dashboard itself.
///
/// Phase 11: the role check reads `users/{uid}.role` from Firestore
/// directly instead of a custom claim on the ID token — a `snapshots()`
/// listener rather than a one-shot `getIdTokenResult`, so a role an admin
/// just granted from the Users tab shows up here live, with no sign-out/
/// sign-in round trip needed.
class _AuthGate extends StatefulWidget {
  const _AuthGate();

  @override
  State<_AuthGate> createState() => _AuthGateState();
}

class _AuthGateState extends State<_AuthGate> {
  @override
  Widget build(BuildContext context) {
    return StreamBuilder<User?>(
      stream: AuthService.instance.authStateChanges,
      builder: (context, snapshot) {
        final user = snapshot.data;
        if (user == null) return const _SignInScreen();

        return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
          stream: FirebaseFirestore.instance
              .collection('users')
              .doc(user.uid)
              .snapshots(),
          builder: (context, roleSnapshot) {
            if (!roleSnapshot.hasData) {
              return const _LoadingScreen();
            }
            final role = roleSnapshot.data!.data()?['role'] as String?;
            if (role != 'moderator' && role != 'admin') {
              return const _AccessDeniedScreen();
            }
            return _DashboardHome(isAdmin: role == 'admin');
          },
        );
      },
    );
  }
}

class _LoadingScreen extends StatelessWidget {
  const _LoadingScreen();

  @override
  Widget build(BuildContext context) {
    return const Scaffold(body: Center(child: CircularProgressIndicator()));
  }
}

class _AccessDeniedScreen extends StatelessWidget {
  const _AccessDeniedScreen();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.lock_outline_rounded, size: 56),
              const SizedBox(height: 16),
              const Text(
                'ليس لديك صلاحية الوصول لهذه اللوحة',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 8),
              const Text(
                'هذه الصفحة مخصصة للمشرفين والمديرين فقط.',
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 20),
              OutlinedButton(
                onPressed: AuthService.instance.signOut,
                child: const Text('تسجيل الخروج'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SignInScreen extends StatefulWidget {
  const _SignInScreen();

  @override
  State<_SignInScreen> createState() => _SignInScreenState();
}

class _SignInScreenState extends State<_SignInScreen> {
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  bool _submitting = false;
  String? _error;

  Future<void> _submit() async {
    setState(() {
      _submitting = true;
      _error = null;
    });
    try {
      await AuthService.instance.signInWithEmail(
        email: _emailController.text.trim(),
        password: _passwordController.text,
      );
    } on FirebaseAuthException catch (e) {
      setState(() => _error = e.message ?? 'تعذّر تسجيل الدخول');
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  Future<void> _showForgotPasswordDialog() async {
    final emailCtrl = TextEditingController(text: _emailController.text.trim());
    String? dialogError;
    String? dialogSuccess;
    bool sending = false;

    await showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('نسيت كلمة المرور؟'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'أدخل بريدك الإلكتروني وسنرسل لك رابطاً لإعادة تعيين كلمة المرور.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 16),
              TextField(
                controller: emailCtrl,
                enabled: !sending && dialogSuccess == null,
                autofocus: true,
                keyboardType: TextInputType.emailAddress,
                decoration: const InputDecoration(
                  labelText: 'البريد الإلكتروني',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
              if (dialogError != null) ...[
                const SizedBox(height: 10),
                Text(dialogError!, style: const TextStyle(color: Colors.red)),
              ],
              if (dialogSuccess != null) ...[
                const SizedBox(height: 10),
                Text(
                  dialogSuccess!,
                  style: const TextStyle(color: Colors.green),
                ),
              ],
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: Text(dialogSuccess != null ? 'إغلاق' : 'إلغاء'),
            ),
            if (dialogSuccess == null)
              FilledButton(
                onPressed: sending
                    ? null
                    : () async {
                        final email = emailCtrl.text.trim();
                        if (email.isEmpty) {
                          setDialogState(
                            () => dialogError = 'أدخل بريدك الإلكتروني أولاً',
                          );
                          return;
                        }
                        setDialogState(() {
                          sending = true;
                          dialogError = null;
                        });
                        try {
                          await AuthService.instance
                              .sendPasswordResetEmail(email);
                          setDialogState(() {
                            sending = false;
                            dialogSuccess = 'تم إرسال الرابط — تحقق من بريدك';
                          });
                        } on FirebaseAuthException catch (e) {
                          setDialogState(() {
                            sending = false;
                            dialogError = e.message ?? 'تعذّر إرسال الرابط';
                          });
                        } catch (_) {
                          setDialogState(() {
                            sending = false;
                            dialogError =
                                'تعذّر الإرسال، تحقق من اتصالك بالإنترنت';
                          });
                        }
                      },
                child: sending
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Text('إرسال'),
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 380),
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.shield_moon_outlined, size: 48),
                  const SizedBox(height: 12),
                  const Text(
                    'لوحة الإشراف',
                    style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800),
                  ),
                  const Text('طيّب قلبك — للمشرفين والمديرين'),
                  const SizedBox(height: 24),
                  TextField(
                    controller: _emailController,
                    decoration: const InputDecoration(
                      labelText: 'البريد الإلكتروني',
                      border: OutlineInputBorder(),
                    ),
                    keyboardType: TextInputType.emailAddress,
                    onSubmitted: (_) => _submit(),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _passwordController,
                    decoration: const InputDecoration(
                      labelText: 'كلمة المرور',
                      border: OutlineInputBorder(),
                    ),
                    obscureText: true,
                    onSubmitted: (_) => _submit(),
                  ),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton(
                      onPressed: _submitting ? null : _showForgotPasswordDialog,
                      child: const Text('نسيت كلمة المرور؟'),
                    ),
                  ),
                  if (_error != null) ...[
                    const SizedBox(height: 4),
                    Text(_error!, style: const TextStyle(color: Colors.red)),
                  ],
                  const SizedBox(height: 8),
                  FilledButton(
                    onPressed: _submitting ? null : _submit,
                    child: _submitting
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Text('دخول'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _DashboardHome extends StatefulWidget {
  const _DashboardHome({required this.isAdmin});

  final bool isAdmin;

  @override
  State<_DashboardHome> createState() => _DashboardHomeState();
}

class _DashboardHomeState extends State<_DashboardHome> {
  int _tab = 0;

  @override
  Widget build(BuildContext context) {
    final email = AuthService.instance.currentUser?.email ?? '';
    // Each tab beside its page, so the controller's length can never drift
    // from the tabs again (the reports tab once went in without it, leaving
    // the controller one short).
    final tabs = <(Tab, Widget)>[
      (
        const Tab(
          text: 'قائمة المراجعة',
          icon: Icon(Icons.pending_actions_rounded),
        ),
        const PendingQueuePage(),
      ),
      // Second, not last: intake is reviewed before it is published, but a
      // report is about something readers are already seeing, so it is the
      // more urgent of the two.
      (
        const Tab(text: 'البلاغات', icon: Icon(Icons.flag_outlined)),
        const ContentReportsPage(),
      ),
      // Every approved post, and whether it is also one of رسائل اليوم.
      // Both roles: whoever approves a post decides where it shows.
      (
        const Tab(text: 'المشاركات', icon: Icon(Icons.forum_outlined)),
        const CommunitySharesPage(),
      ),
      (
        const Tab(
          text: 'تعديل بالجملة',
          icon: Icon(Icons.playlist_add_rounded),
        ),
        BulkAddPage(isAdmin: widget.isAdmin),
      ),
      (
        // Every notification a reader can get, by tag: the reminder pool and
        // its calendar under «الصباح والمساء», and the words of the rest.
        const Tab(
          text: 'التنبيهات',
          icon: Icon(Icons.notifications_active_outlined),
        ),
        NotificationsTab(
          isAdmin: widget.isAdmin,
          editorEmail: email.isEmpty ? null : email,
        ),
      ),
      (
        const Tab(text: 'تواصل معنا', icon: Icon(Icons.mail_outline_rounded)),
        const FeedbackMessagesPage(),
      ),
      // The Friday board. Moderators publish it too: they already review
      // every message the sharing list counts.
      (
        const Tab(
          text: 'لوحة الأسبوع',
          icon: Icon(Icons.format_list_numbered_rtl_rounded),
        ),
        const WeeklyBoardPage(),
      ),
      // Rotation ordering, role management, and approving a moderator's bulk
      // edits all touch things only an admin should control, so all three
      // stay admin-only — a moderator never sees these tabs, matching what
      // tool/set_role.py has always required.
      if (widget.isAdmin) ...[
        (
          const Tab(
            text: 'رسائل اليوم',
            icon: Icon(Icons.event_available_rounded),
          ),
          const DailyMessageSchedulePage(),
        ),
        (
          const Tab(
            text: 'طلبات المراجعة',
            icon: Icon(Icons.rule_folder_rounded),
          ),
          const BulkChangeRequestsPage(),
        ),
        (
          const Tab(
            text: 'المستخدمون',
            icon: Icon(Icons.admin_panel_settings_rounded),
          ),
          const UsersPage(),
        ),
      ],
    ];

    return DefaultTabController(
      length: tabs.length,
      child: Scaffold(
        appBar: AppBar(
          // AppBar's own `centerTitle` centers the title only relative to
          // the leading/actions widths, which pins it noticeably off-centre
          // whenever those two sides are asymmetric (as they are here: no
          // leading, ~200px of actions on the right) — flexibleSpace draws
          // behind the toolbar row so a Center here spans the *entire* bar
          // width regardless of what the actions take up. flexibleSpace's
          // own height covers the toolbar AND the tab bar below it though,
          // so it has to be pinned to the top and capped at just
          // kToolbarHeight — otherwise centering vertically lands the title
          // on top of the tabs instead of in the toolbar strip.
          flexibleSpace: const SafeArea(
            child: Align(
              alignment: Alignment.topCenter,
              child: SizedBox(
                height: kToolbarHeight,
                child: Center(
                  child: Text(
                    'لوحة الإشراف — طيّب قلبك',
                    style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600),
                  ),
                ),
              ),
            ),
          ),
          actions: [
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 160),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Text(
                  email,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
            IconButton(
              icon: const Icon(Icons.logout_rounded),
              tooltip: 'تسجيل الخروج',
              onPressed: AuthService.instance.signOut,
            ),
          ],
          // The AppBar/app chrome stays LTR (see DashboardApp's builder), but
          // the tab labels are Arabic, so a plain LTR TabBar anchors them to
          // the left — wrapping just the TabBar in RTL Directionality
          // anchors the tabs to the right instead, without touching the
          // rest of the LTR layout (scrollbars, tables, etc).
          bottom: PreferredSize(
            preferredSize: const Size.fromHeight(kTextTabBarHeight),
            child: Directionality(
              textDirection: TextDirection.rtl,
              child: TabBar(
                isScrollable: true,
                tabAlignment: TabAlignment.start,
                tabs: [for (final (tab, _) in tabs) tab],
                onTap: (i) => setState(() => _tab = i),
              ),
            ),
          ),
        ),
        // Every tab stays mounted; TickerMode marks which one is showing.
        // Besides pausing hidden tabs' spinners, it is how
        // DashboardAutoRefresh knows to reload a tab when it is opened
        // rather than while nobody is looking at it.
        body: IndexedStack(
          index: _tab,
          children: [
            for (final (i, (_, page)) in tabs.indexed)
              TickerMode(enabled: i == _tab, child: page),
          ],
        ),
      ),
    );
  }
}
