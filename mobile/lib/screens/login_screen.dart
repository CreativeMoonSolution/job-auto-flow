import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:google_sign_in/google_sign_in.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _email = TextEditingController();
  final _password = TextEditingController();
  bool _loading = false;

  Future<void> _signInWithEmail() async {
    final email = _email.text.trim();
    final password = _password.text;
    if (email.isEmpty) {
      _show('E-poçt daxil edin');
      return;
    }
    if (password.isEmpty) {
      _show('Şifrə daxil edin');
      return;
    }
    setState(() => _loading = true);
    try {
      await FirebaseAuth.instance.signInWithEmailAndPassword(
        email: email,
        password: password,
      );
      // AuthGate avtomatik Home-ə keçir.
    } on FirebaseAuthException catch (e) {
      _show(e.message ?? 'Giriş alınmadı');
    } catch (e) {
      _show('Xəta: $e');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _signUpWithEmail() async {
    final email = _email.text.trim();
    final password = _password.text;
    if (email.isEmpty) {
      _show('E-poçt daxil edin');
      return;
    }
    if (password.isEmpty) {
      _show('Şifrə daxil edin');
      return;
    }
    if (password.length < 6) {
      _show('Şifrə ən azı 6 simvol olmalıdır');
      return;
    }
    setState(() => _loading = true);
    try {
      await FirebaseAuth.instance.createUserWithEmailAndPassword(
        email: email,
        password: password,
      );
    } on FirebaseAuthException catch (e) {
      _show(e.message ?? 'Qeydiyyat alınmadı');
    } catch (e) {
      _show('Xəta: $e');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _signInWithGoogle() async {
    setState(() => _loading = true);
    try {
      final googleUser = await GoogleSignIn().signIn();
      if (googleUser == null) return;
      final googleAuth = await googleUser.authentication;
      final credential = GoogleAuthProvider.credential(
        accessToken: googleAuth.accessToken,
        idToken: googleAuth.idToken,
      );
      await FirebaseAuth.instance.signInWithCredential(credential);
    } catch (e) {
      _show('Google ilə giriş alınmadı: $e');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _show(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 360),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Icon(Icons.work_outline, size: 64, color: Color(0xFF3B82F6)),
                const SizedBox(height: 12),
                Text(
                  'Job Auto-Flow',
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 24),
                TextField(
                  controller: _email,
                  keyboardType: TextInputType.emailAddress,
                  decoration: const InputDecoration(
                    labelText: 'E-poçt',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _password,
                  obscureText: true,
                  decoration: const InputDecoration(
                    labelText: 'Şifrə',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 16),
                if (_loading)
                  const Center(child: CircularProgressIndicator())
                else ...[
                  FilledButton(onPressed: _signInWithEmail, child: const Text('Daxil ol')),
                  const SizedBox(height: 8),
                  OutlinedButton(onPressed: _signUpWithEmail, child: const Text('Qeydiyyat')),
                  const SizedBox(height: 16),
                  OutlinedButton.icon(
                    onPressed: _signInWithGoogle,
                    icon: const Icon(Icons.g_mobiledata),
                    label: const Text('Google ilə davam et'),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}