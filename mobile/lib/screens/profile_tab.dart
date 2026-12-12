import 'package:flutter/material.dart';

import '../api.dart';

class ProfileTab extends StatefulWidget {
  const ProfileTab({super.key});

  @override
  State<ProfileTab> createState() => _ProfileTabState();
}

class _ProfileTabState extends State<ProfileTab> {
  final _fullName = TextEditingController();
  final _headline = TextEditingController();
  final _email = TextEditingController();
  final _phone = TextEditingController();
  final _linkedin = TextEditingController();
  final _github = TextEditingController();
  final _skills = TextEditingController();
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final p = await ApiClient.getProfile();
    if (p != null && mounted) {
      setState(() {
        _fullName.text = (p['full_name'] ?? '').toString();
        _headline.text = (p['headline'] ?? '').toString();
        _email.text = (p['email'] ?? '').toString();
        _phone.text = (p['phone'] ?? '').toString();
        _linkedin.text = (p['linkedin'] ?? '').toString();
        _github.text = (p['github'] ?? '').toString();
        _skills.text = ((p['core_skills'] ?? []) as List).join(', ');
      });
    }
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _save() async {
    await ApiClient.saveProfile({
      'full_name': _fullName.text.trim(),
      'headline': _headline.text.trim(),
      'email': _email.text.trim(),
      'phone': _phone.text.trim(),
      'linkedin': _linkedin.text.trim(),
      'github': _github.text.trim(),
      'core_skills': _skills.text.split(',').map((s) => s.trim()).where((s) => s.isNotEmpty).toList(),
    });
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Profil saxlanıldı')));
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        _field(_fullName, 'Ad və soyad'),
        _field(_headline, 'Vəzifə başlığı'),
        _field(_email, 'E-poçt'),
        _field(_phone, 'Telefon'),
        _field(_linkedin, 'LinkedIn'),
        _field(_github, 'GitHub'),
        _field(_skills, 'Bacarıqlar (vergüllə)'),
        const SizedBox(height: 16),
        FilledButton(onPressed: _save, child: const Text('Yadda saxla')),
      ],
    );
  }

  Widget _field(TextEditingController c, String label) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: TextField(
        controller: c,
        decoration: InputDecoration(labelText: label, border: const OutlineInputBorder()),
      ),
    );
  }
}