import 'package:material_ui/material_ui.dart';

import 'platform_api.dart';

const _fields = {
  'full_name': 'Ad və soyad',
  'headline': 'Peşə və ya vəzifə',
  'email': 'E-poçt',
  'phone': 'Telefon',
  'location': 'Şəhər',
  'years_experience': 'İş təcrübəsi (il)',
  'linkedin': 'LinkedIn',
  'github': 'GitHub',
  'core_skills': 'Əsas bacarıqlar',
};

class ProfilePage extends StatefulWidget {
  const ProfilePage({
    super.key,
    required this.active,
    required this.api,
    required this.email,
    required this.onSignOut,
  });

  final bool active;
  final PlatformApi api;
  final String email;
  final VoidCallback? onSignOut;

  @override
  State<ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends State<ProfilePage> {
  final _form = GlobalKey<FormState>();
  final _inputs = {
    for (final key in _fields.keys) key: TextEditingController(),
  };
  Map<String, dynamic> _profile = {};
  bool _started = false, _loading = false, _saving = false;
  String? _loadError, _saveError, _message;

  @override
  void initState() {
    super.initState();
    if (widget.active) _load();
  }

  @override
  void didUpdateWidget(covariant ProfilePage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active && !_started) _load();
  }

  @override
  void dispose() {
    for (final input in _inputs.values) {
      input.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _started = true;
      _loading = true;
      _loadError = null;
    });
    try {
      final profile = await widget.api.profile();
      if (!mounted) return;
      _profile = profile ?? {};
      for (final entry in _inputs.entries) {
        final value = _profile[entry.key];
        entry.value.text = switch (entry.key) {
          'core_skills' => value is List ? value.join(', ') : '',
          'email' => value?.toString() ?? widget.email,
          _ => value?.toString() ?? '',
        };
      }
    } catch (error) {
      if (mounted) setState(() => _loadError = friendlyError(error));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _save() async {
    if (_saving || !_form.currentState!.validate()) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _saving = true;
      _saveError = null;
      _message = null;
    });
    final payload = Map<String, dynamic>.of(_profile)..remove('id');
    for (final entry in _inputs.entries) {
      final value = entry.value.text.trim();
      payload[entry.key] = switch (entry.key) {
        'years_experience' => int.tryParse(value) ?? 0,
        'core_skills' =>
          value
              .split(',')
              .map((skill) => skill.trim())
              .where((skill) => skill.isNotEmpty)
              .toSet()
              .toList(),
        _ => value,
      };
    }
    try {
      final saved = await widget.api.saveProfile(payload);
      if (mounted) {
        setState(() {
          _profile = saved;
          _message = 'Profil yadda saxlanıldı.';
        });
      }
    } catch (error) {
      if (mounted) setState(() => _saveError = friendlyError(error));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Widget _field(String key) {
    final keyboard = switch (key) {
      'email' => TextInputType.emailAddress,
      'phone' => TextInputType.phone,
      'years_experience' => TextInputType.number,
      'linkedin' || 'github' => TextInputType.url,
      _ => TextInputType.text,
    };
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: TextFormField(
        controller: _inputs[key],
        enabled: !_saving,
        keyboardType: keyboard,
        textInputAction: TextInputAction.next,
        maxLines: key == 'core_skills' ? 2 : 1,
        decoration: InputDecoration(
          labelText: _fields[key],
          helperText: key == 'core_skills'
              ? 'Bacarıqları vergüllə ayırın'
              : null,
        ),
        validator: (input) {
          final value = input?.trim() ?? '';
          if (key == 'full_name' && value.isEmpty) {
            return 'Ad və soyad daxil edin';
          }
          if (key == 'years_experience' && value.isNotEmpty) {
            final years = int.tryParse(value);
            if (years == null || years < 0 || years > 100) {
              return '0–100 arasında tam ədəd daxil edin';
            }
          }
          if (key == 'email' &&
              value.isNotEmpty &&
              !RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(value)) {
            return 'Düzgün e-poçt daxil edin';
          }
          return null;
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!_started) return const SizedBox.shrink();
    final theme = Theme.of(context);
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 640),
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
          children: [
            Text('Profilim', style: theme.textTheme.headlineMedium),
            const SizedBox(height: 6),
            Text(
              'Bu məlumatlar vakansiyaları qiymətləndirmək və CV hazırlamaq üçün istifadə olunur.',
              style: TextStyle(color: theme.colorScheme.onSurfaceVariant),
            ),
            const SizedBox(height: 20),
            if (_loading)
              const LinearProgressIndicator()
            else if (_loadError != null) ...[
              Text(
                _loadError!,
                style: TextStyle(color: theme.colorScheme.error),
              ),
              TextButton(
                onPressed: _load,
                child: const Text('Yenidən cəhd et'),
              ),
            ] else
              Form(
                key: _form,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      'Şəxsi məlumatlar',
                      style: theme.textTheme.titleMedium,
                    ),
                    const SizedBox(height: 12),
                    for (final key in [
                      'full_name',
                      'headline',
                      'email',
                      'phone',
                      'location',
                    ])
                      _field(key),
                    const SizedBox(height: 8),
                    Text(
                      'Peşəkar məlumatlar',
                      style: theme.textTheme.titleMedium,
                    ),
                    const SizedBox(height: 12),
                    for (final key in [
                      'years_experience',
                      'core_skills',
                      'linkedin',
                      'github',
                    ])
                      _field(key),
                    if (_saveError != null)
                      Semantics(
                        liveRegion: true,
                        child: Text(
                          _saveError!,
                          style: TextStyle(color: theme.colorScheme.error),
                        ),
                      ),
                    if (_message != null)
                      Semantics(liveRegion: true, child: Text(_message!)),
                    const SizedBox(height: 8),
                    FilledButton.icon(
                      onPressed: _saving ? null : _save,
                      icon: const Icon(Icons.check_rounded),
                      label: Text(
                        _saving ? 'Yadda saxlanılır…' : 'Profili yadda saxla',
                      ),
                    ),
                  ],
                ),
              ),
            const SizedBox(height: 28),
            OutlinedButton.icon(
              onPressed: _saving ? null : widget.onSignOut,
              icon: const Icon(Icons.logout_rounded),
              label: const Text('Çıxış'),
            ),
          ],
        ),
      ),
    );
  }
}
