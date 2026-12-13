import 'dart:convert';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:google_sign_in/google_sign_in.dart';

import 'platform_api.dart';
import 'workspace.dart';

const brand = Color(0xff5141be);

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  FirebaseAuth? auth;
  try {
    const webConfig = String.fromEnvironment('FIREBASE_WEB_CONFIG');
    if (!kIsWeb || webConfig.isNotEmpty) {
      final config = kIsWeb
          ? jsonDecode(webConfig) as Map<String, dynamic>
          : null;
      await Firebase.initializeApp(
        options: config == null
            ? null
            : FirebaseOptions(
                apiKey: config['apiKey'] as String,
                appId: config['appId'] as String,
                messagingSenderId: config['messagingSenderId'] as String,
                projectId: config['projectId'] as String,
                authDomain: config['authDomain'] as String,
              ),
      );
      auth = FirebaseAuth.instance;
    }
  } on FirebaseException catch (error) {
    debugPrint('Firebase initialization: ${error.code}');
  } catch (error) {
    debugPrint('Firebase initialization: ${error.runtimeType}');
  }
  runApp(JobAutoFlowApp(auth: auth));
}

ThemeData appTheme(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  final colors = ColorScheme.fromSeed(seedColor: brand, brightness: brightness)
      .copyWith(
        surface: dark ? const Color(0xff191722) : const Color(0xfff7f7fc),
        primary: dark ? const Color(0xffc9bfff) : brand,
      );
  final base = ThemeData(colorScheme: colors, useMaterial3: true);
  final radius = BorderRadius.circular(16);
  return base.copyWith(
    scaffoldBackgroundColor: colors.surface,
    appBarTheme: AppBarTheme(
      backgroundColor: colors.surface,
      surfaceTintColor: Colors.transparent,
    ),
    textTheme: base.textTheme.copyWith(
      headlineMedium: base.textTheme.headlineMedium?.copyWith(
        fontWeight: FontWeight.w800,
        letterSpacing: -0.9,
      ),
      titleLarge: base.textTheme.titleLarge?.copyWith(
        fontWeight: FontWeight.w800,
      ),
      titleMedium: base.textTheme.titleMedium?.copyWith(
        fontWeight: FontWeight.w700,
      ),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: colors.surfaceContainerLowest,
      indicatorColor: colors.primaryContainer,
      height: 72,
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: colors.surfaceContainerLowest,
      border: OutlineInputBorder(
        borderRadius: radius,
        borderSide: BorderSide.none,
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: radius,
        borderSide: BorderSide(color: colors.outlineVariant),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: radius,
        borderSide: BorderSide(color: colors.primary, width: 2),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(0, 52),
        shape: RoundedRectangleBorder(borderRadius: radius),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(0, 52),
        shape: RoundedRectangleBorder(borderRadius: radius),
      ),
    ),
  );
}

class JobAutoFlowApp extends StatefulWidget {
  const JobAutoFlowApp({super.key, this.auth});
  final FirebaseAuth? auth;

  @override
  State<JobAutoFlowApp> createState() => _JobAutoFlowAppState();
}

class _JobAutoFlowAppState extends State<JobAutoFlowApp> {
  late final _authChanges = widget.auth?.authStateChanges();
  final _google = GoogleSignIn();
  bool _demo = false;

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Job Auto-Flow',
    debugShowCheckedModeBanner: false,
    theme: appTheme(Brightness.light),
    darkTheme: appTheme(Brightness.dark),
    locale: const Locale('az'),
    supportedLocales: const [Locale('az'), Locale('en')],
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    home: StreamBuilder<User?>(
      stream: _authChanges,
      builder: (context, snapshot) {
        if (_demo) {
          return Workspace(
            key: const ValueKey('demo'),
            createApi: DemoApi.new,
            demo: true,
            email: '',
            signOut: () async => setState(() => _demo = false),
          );
        }
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const Scaffold(
            body: Center(child: CircularProgressIndicator()),
          );
        }
        final user = snapshot.data;
        if (user != null) {
          return Workspace(
            key: ValueKey(user.uid),
            createApi: () => LiveApi(user),
            email: user.email ?? '',
            signOut: () async {
              await widget.auth!.signOut();
              if (kIsWeb) return;
              try {
                if (await _google.isSignedIn()) await _google.signOut();
              } on PlatformException catch (error) {
                debugPrint('Google sign-out: ${error.code}');
              }
            },
          );
        }
        return SignInPage(
          auth: widget.auth,
          google: _google,
          openDemo: () => setState(() => _demo = true),
        );
      },
    ),
  );
}

class BrandMark extends StatelessWidget {
  const BrandMark({super.key, this.size = 44});
  final double size;

  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      color: brand,
      borderRadius: BorderRadius.circular(size * .29),
    ),
    alignment: Alignment.center,
    child: Icon(
      Icons.work_outline_rounded,
      color: Colors.white,
      size: size * .52,
    ),
  );
}

class SignInPage extends StatefulWidget {
  const SignInPage({
    super.key,
    required this.auth,
    required this.google,
    required this.openDemo,
  });
  final FirebaseAuth? auth;
  final GoogleSignIn google;
  final VoidCallback openDemo;

  @override
  State<SignInPage> createState() => _SignInPageState();
}

class _SignInPageState extends State<SignInPage> {
  final _form = GlobalKey<FormState>();
  final _email = TextEditingController();
  final _password = TextEditingController();
  bool _busy = false, _newAccount = false, _visible = false;
  String? _error, _message;

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
      _message = null;
    });
    try {
      await action();
    } catch (error) {
      if (mounted) setState(() => _error = friendlyError(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  bool get _emailValid =>
      RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(_email.text.trim());

  void _submit() {
    if (_busy || !_form.currentState!.validate()) return;
    _run(() async {
      final auth = widget.auth!;
      final email = _email.text.trim(), password = _password.text;
      if (_newAccount) {
        await auth.createUserWithEmailAndPassword(
          email: email,
          password: password,
        );
      } else {
        await auth.signInWithEmailAndPassword(email: email, password: password);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 32),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Form(
                key: _form,
                child: AutofillGroup(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Align(
                        alignment: Alignment.centerLeft,
                        child: BrandMark(size: 58),
                      ),
                      const SizedBox(height: 18),
                      Text(
                        'Job Auto-Flow',
                        style: theme.textTheme.titleMedium?.copyWith(
                          color: theme.colorScheme.primary,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Text(
                        'Növbəti işinizi tapın',
                        style: theme.textTheme.headlineLarge?.copyWith(
                          fontWeight: FontWeight.w800,
                          letterSpacing: -1.2,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Text(
                        'Uyğun vakansiyaları kəşf edin və hər elan üçün fərdi CV hazırlayın.',
                        style: theme.textTheme.bodyLarge?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 28),
                      if (widget.auth == null)
                        const Text(
                          'Hesabla giriş hazırda əlçatan deyil. Tətbiqi nümunə məlumatlarla aça bilərsiniz.',
                        )
                      else ...[
                        TextFormField(
                          controller: _email,
                          enabled: !_busy,
                          keyboardType: TextInputType.emailAddress,
                          textInputAction: TextInputAction.next,
                          autofillHints: const [AutofillHints.email],
                          decoration: const InputDecoration(
                            labelText: 'E-poçt',
                            prefixIcon: Icon(Icons.mail_outline),
                          ),
                          validator: (_) =>
                              _emailValid ? null : 'Düzgün e-poçt daxil edin',
                        ),
                        const SizedBox(height: 12),
                        TextFormField(
                          controller: _password,
                          obscureText: !_visible,
                          enabled: !_busy,
                          autofillHints: [
                            _newAccount
                                ? AutofillHints.newPassword
                                : AutofillHints.password,
                          ],
                          textInputAction: TextInputAction.done,
                          onFieldSubmitted: (_) => _submit(),
                          decoration: InputDecoration(
                            labelText: 'Şifrə',
                            prefixIcon: const Icon(Icons.lock_outline),
                            suffixIcon: IconButton(
                              tooltip: _visible
                                  ? 'Şifrəni gizlət'
                                  : 'Şifrəni göstər',
                              onPressed: () =>
                                  setState(() => _visible = !_visible),
                              icon: Icon(
                                _visible
                                    ? Icons.visibility_off_outlined
                                    : Icons.visibility_outlined,
                              ),
                            ),
                          ),
                          validator: (value) => (value ?? '').length < 6
                              ? 'Ən azı 6 simvol daxil edin'
                              : null,
                        ),
                        if (_error != null) ...[
                          const SizedBox(height: 12),
                          Semantics(
                            liveRegion: true,
                            child: Text(
                              _error!,
                              style: TextStyle(color: theme.colorScheme.error),
                            ),
                          ),
                        ],
                        if (_message != null) ...[
                          const SizedBox(height: 12),
                          Semantics(liveRegion: true, child: Text(_message!)),
                        ],
                        if (!_newAccount)
                          Align(
                            alignment: Alignment.centerRight,
                            child: TextButton(
                              onPressed: _busy
                                  ? null
                                  : () => _run(() async {
                                      if (!_emailValid) {
                                        throw const ApiFailure(
                                          'Şifrəni bərpa etmək üçün e-poçtunuzu daxil edin.',
                                        );
                                      }
                                      try {
                                        await widget.auth!
                                            .sendPasswordResetEmail(
                                              email: _email.text.trim(),
                                            );
                                      } on FirebaseAuthException catch (error) {
                                        if (error.code != 'user-not-found') {
                                          rethrow;
                                        }
                                      }
                                      if (mounted) {
                                        setState(
                                          () => _message = 'Hesab mövcuddursa, bərpa linki göndəriləcək.',
                                        );
                                      }
                                    }),
                              child: const Text('Şifrəni unutmusunuz?'),
                            ),
                          )
                        else
                          const SizedBox(height: 16),
                        FilledButton(
                          onPressed: _busy ? null : _submit,
                          child: _busy
                              ? const SizedBox.square(
                                  dimension: 22,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : Text(_newAccount ? 'Hesab yarat' : 'Daxil ol'),
                        ),
                        const SizedBox(height: 10),
                        OutlinedButton(
                          onPressed: _busy
                              ? null
                              : () => _run(() async {
                                  if (kIsWeb) {
                                    await widget.auth!.signInWithPopup(
                                      GoogleAuthProvider(),
                                    );
                                    return;
                                  }
                                  final user = await widget.google.signIn();
                                  if (user == null) return;
                                  final tokens = await user.authentication;
                                  await widget.auth!.signInWithCredential(
                                    GoogleAuthProvider.credential(
                                      idToken: tokens.idToken,
                                      accessToken: tokens.accessToken,
                                    ),
                                  );
                                }),
                          child: const Text('Google ilə davam et'),
                        ),
                        TextButton(
                          onPressed: _busy
                              ? null
                              : () => setState(() {
                                  _newAccount = !_newAccount;
                                  _error = null;
                                  _message = null;
                                }),
                          child: Text(
                            _newAccount
                                ? 'Hesabınız var? Daxil olun'
                                : 'Yeni hesab yaradın',
                          ),
                        ),
                      ],
                      const SizedBox(height: 10),
                      TextButton.icon(
                        onPressed: _busy ? null : widget.openDemo,
                        icon: const Icon(Icons.play_circle_outline),
                        label: const Text('Nümunəyə bax'),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
