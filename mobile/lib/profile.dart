import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'documents_native.dart'
    if (dart.library.js_interop) 'documents_web.dart';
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
  'education': 'Təhsil',
  'languages': 'Dillər',
};

class ProfilePage extends StatefulWidget {
  const ProfilePage({
    super.key,
    required this.active,
    required this.api,
    required this.email,
    required this.onSignOut,
    this.allowImport = true,
  });

  final bool active;
  final PlatformApi api;
  final String email;
  final VoidCallback? onSignOut;
  final bool allowImport;

  @override
  State<ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends State<ProfilePage> {
  final _form = GlobalKey<FormState>();
  final _inputs = {
    for (final key in _fields.keys) key: TextEditingController(),
  };
  Map<String, dynamic> _profile = {};
  bool _started = false, _loading = false, _saving = false, _importing = false;
  bool _deletionEnabled = false, _deleting = false;
  int _importRevision = 0;
  String? _loadError, _saveError, _message, _importError, _importNotice;

  bool get _busy => _saving || _importing || _deleting;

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
      _profile = Map.of(profile ?? {});
      for (final entry in _inputs.entries) {
        entry.value.text = _fieldText(entry.key, _profile[entry.key]);
      }
      if (widget.api case final AccountLifecycleApi lifecycle) {
        final enabled = await lifecycle.canDeleteAccount().catchError(
          (_) => false,
        );
        if (mounted) _deletionEnabled = enabled;
      }
    } catch (error) {
      if (mounted) setState(() => _loadError = friendlyError(error));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _deleteAccount() async {
    if (_busy || widget.api is! AccountLifecycleApi) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Hesabı sil'),
        content: const Text(
          'Profiliniz, vakansiyalara aid tarixçəniz və CV fayllarınız silinəcək.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Ləğv et'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Hesabı sil'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _deleting = true);
    try {
      await (widget.api as AccountLifecycleApi).deleteAccount();
      if (mounted) widget.onSignOut?.call();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(friendlyError(error))));
      }
    } finally {
      if (mounted) setState(() => _deleting = false);
    }
  }

  String _fieldText(String key, Object? value) => switch (key) {
    'core_skills' => value is List ? value.join(', ') : '',
    'education' || 'languages' => value is List ? value.join('\n') : '',
    'email' => value?.toString() ?? widget.email,
    _ => value?.toString() ?? '',
  };

  Future<void> _importCv() async {
    if (_busy) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _importing = true;
      _importError = null;
    });
    try {
      final bytes = await pickPdf();
      if (bytes == null || !mounted) return;
      final draft = await widget.api.importCv(bytes);
      if (!mounted) return;
      setState(() {
        _profile.addAll(draft);
        for (final entry in draft.entries) {
          _inputs[entry.key]?.text = _fieldText(entry.key, entry.value);
        }
        _importRevision++;
        _message = null;
        _saveError = null;
        _importNotice =
            'CV məlumatları əlavə edildi. Yoxlayın və profili yadda saxlayın.';
      });
    } on PlatformException catch (error) {
      if (mounted) {
        setState(
          () => _importError = error.code == 'pdf_too_large'
              ? 'PDF faylı 8 MB-dan böyükdür.'
              : 'PDF faylını açmaq mümkün olmadı.',
        );
      }
    } catch (error) {
      if (mounted) setState(() => _importError = friendlyError(error));
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  Future<void> _save() async {
    if (_busy || !_form.currentState!.validate()) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _saving = true;
      _saveError = null;
      _message = null;
    });
    final payload = Map<String, dynamic>.of(_profile)..remove('id');
    for (final entry in _inputs.entries) {
      final value = entry.value.text.trim();
      if (payload[entry.key] is List &&
          value == _fieldText(entry.key, payload[entry.key]).trim()) {
        continue;
      }
      payload[entry.key] = switch (entry.key) {
        'years_experience' => int.tryParse(value) ?? 0,
        'core_skills' =>
          value
              .split(',')
              .map((skill) => skill.trim())
              .where((skill) => skill.isNotEmpty)
              .toSet()
              .toList(),
        'education' || 'languages' => _lines(value),
        _ => value,
      };
    }
    try {
      final saved = await widget.api.saveProfile(payload);
      if (mounted) {
        setState(() {
          _profile = saved;
          _message = 'Profil yadda saxlanıldı.';
          _importNotice = null;
        });
      }
    } catch (error) {
      if (mounted) setState(() => _saveError = friendlyError(error));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  List<String> _lines(String text) => text
      .split('\n')
      .map((line) => line.trim())
      .where((line) => line.isNotEmpty)
      .toList();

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
        enabled: !_busy,
        keyboardType: keyboard,
        textInputAction: TextInputAction.next,
        maxLines: ['core_skills', 'education', 'languages'].contains(key)
            ? 2
            : 1,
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

  Widget _experienceFields() {
    final entries = _profile['experience'] as List? ?? const [];
    return ExpansionTile(
      title: Text('İş yerləri · ${entries.length}'),
      children: [
        for (final (index, entry) in entries.indexed)
          if (entry is Map<String, dynamic>)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Column(
                children: [
                  for (final (key, label) in const [
                    ('company', 'Şirkət'),
                    ('role', 'Vəzifə'),
                    ('period', 'Dövr'),
                    ('highlights', 'Nailiyyətlər və öhdəliklər'),
                  ])
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: TextFormField(
                        key: ValueKey((_importRevision, index, key)),
                        enabled: !_busy,
                        initialValue: key == 'highlights' && entry[key] is List
                            ? (entry[key] as List).join('\n')
                            : entry[key]?.toString() ?? '',
                        decoration: InputDecoration(labelText: label),
                        maxLines: key == 'highlights' ? 4 : 1,
                        onChanged: (value) {
                          final updated = List<dynamic>.of(
                            _profile['experience'] as List,
                          );
                          updated[index] = {
                            ...updated[index] as Map<String, dynamic>,
                            key: key == 'highlights'
                                ? _lines(value)
                                : value.trim(),
                          };
                          _profile['experience'] = updated;
                        },
                      ),
                    ),
                ],
              ),
            ),
      ],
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
            ] else ...[
              if (widget.allowImport) ...[
                OutlinedButton.icon(
                  onPressed: _busy ? null : _importCv,
                  icon: const Icon(Icons.upload_file_outlined),
                  label: Text(
                    _importing ? 'CV analiz edilir…' : 'PDF-dən CV idxal et',
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  'Məlumatları çıxarmaq üçün PDF analizə göndərilir. Maksimum 8 MB.',
                  style: theme.textTheme.bodySmall,
                ),
                if (_importing) const LinearProgressIndicator(),
                if (_importError != null)
                  Semantics(
                    liveRegion: true,
                    child: Text(
                      _importError!,
                      style: TextStyle(color: theme.colorScheme.error),
                    ),
                  ),
                if (_importNotice != null)
                  Semantics(liveRegion: true, child: Text(_importNotice!)),
                const SizedBox(height: 20),
              ],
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
                    if (_profile['experience'] is List &&
                        (_profile['experience'] as List).isNotEmpty)
                      _experienceFields(),
                    _field('education'),
                    _field('languages'),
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
                      onPressed: _busy ? null : _save,
                      icon: const Icon(Icons.check_rounded),
                      label: Text(
                        _saving ? 'Yadda saxlanılır…' : 'Profili yadda saxla',
                      ),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 28),
            OutlinedButton.icon(
              onPressed: _busy ? null : widget.onSignOut,
              icon: const Icon(Icons.logout_rounded),
              label: const Text('Çıxış'),
            ),
            if (_deletionEnabled)
              TextButton(
                onPressed: _busy ? null : _deleteAccount,
                child: const Text('Hesabı sil'),
              ),
          ],
        ),
      ),
    );
  }
}
