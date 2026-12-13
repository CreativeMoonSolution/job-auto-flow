import 'dart:async';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import 'documents_native.dart'
    if (dart.library.js_interop) 'documents_web.dart';
import 'main.dart' show BrandMark;
import 'platform_api.dart';
import 'profile.dart';

enum JobFilter { all, matching, ready }

class Workspace extends StatefulWidget {
  const Workspace({
    super.key,
    required this.createApi,
    required this.email,
    required this.signOut,
    this.demo = false,
  });

  final PlatformApi Function() createApi;
  final String email;
  final Future<void> Function() signOut;
  final bool demo;

  @override
  State<Workspace> createState() => _WorkspaceState();
}

class _WorkspaceState extends State<Workspace> {
  late final PlatformApi _api = widget.createApi();
  final _search = TextEditingController();
  final _pending = <String, DateTime>{};
  final _generating = <String>{};
  List<Job>? _jobs;
  String? _error;
  int _tab = 0;
  JobFilter _filter = JobFilter.all;
  bool _loading = false, _scanning = false, _signingOut = false;
  bool _scanStatusUnavailable = false, _refreshAfterScan = false;
  ScanOperation? _scanOperation;
  List<String> _selectedScanSources = const [];
  Timer? _poll;
  Timer? _scanPoll;

  @override
  void initState() {
    super.initState();
    _refresh();
    if (!widget.demo) unawaited(_restoreScan());
  }

  @override
  void dispose() {
    _poll?.cancel();
    _scanPoll?.cancel();
    _search.dispose();
    _api.close();
    super.dispose();
  }

  Future<void> _refresh({bool background = false}) async {
    if (_loading) return;
    _loading = true;
    if (!background) setState(() => _error = null);
    try {
      final jobs = await _api.jobs();
      if (!mounted) return;
      setState(() {
        _jobs = jobs;
        _error = null;
        _pending.removeWhere(
          (id, until) =>
              DateTime.now().isAfter(until) ||
              jobs.any((job) => job.id == id && job.cvReady),
        );
      });
    } catch (error) {
      if (mounted && !background) setState(() => _error = friendlyError(error));
    } finally {
      if (mounted) {
        setState(() => _loading = false);
        if (_refreshAfterScan) {
          _refreshAfterScan = false;
          unawaited(_refresh(background: true));
        }
      }
    }
  }

  void _scheduleRefresh() {
    if (widget.demo) return;
    _poll?.cancel();
    _poll = Timer.periodic(const Duration(seconds: 15), (timer) {
      if (timer.tick == 12) timer.cancel();
      unawaited(_refresh(background: true));
    });
  }

  void _notice(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _restoreScan() async {
    try {
      final state = await _api.scanState();
      final operation = state?.operation;
      if (mounted &&
          !_scanning &&
          _scanOperation == null &&
          operation != null) {
        _trackScan(operation);
      }
    } catch (_) {
      // The scan button fetches the state again before submitting a scan.
    }
  }

  void _trackScan(ScanOperation operation) {
    final finished =
        _scanOperation?.active == true &&
        operation.status == ScanStatus.completed;
    _scanPoll?.cancel();
    setState(() {
      _scanOperation = operation;
      _scanStatusUnavailable = false;
    });
    if (operation.active) {
      _scheduleScanPoll(operation.id);
    } else if (finished) {
      if (_loading) {
        _refreshAfterScan = true;
      } else {
        unawaited(_refresh(background: true));
      }
    }
  }

  void _scheduleScanPoll(String id) {
    _scanPoll = Timer(const Duration(seconds: 4), () => _pollScan(id));
  }

  Future<void> _pollScan(String id) async {
    try {
      final operation = await _api.scanOperation(id);
      if (mounted && _scanOperation?.id == id) _trackScan(operation);
    } catch (_) {
      if (!mounted || _scanOperation?.id != id) return;
      setState(() => _scanStatusUnavailable = true);
      _scheduleScanPoll(id);
    }
  }

  Future<void> _scan() async {
    if (_scanning || _scanOperation?.active == true) return;
    setState(() => _scanning = true);
    try {
      if (!widget.demo && await _api.profile() == null) {
        if (!mounted) return;
        setState(() => _tab = 2);
        _notice('Skanı başlatmaq üçün əvvəlcə profilinizi yadda saxlayın.');
        return;
      }
      if (!mounted) return;
      final state = widget.demo ? null : await _api.scanState();
      if (!mounted) return;
      final operation = state?.operation;
      if (operation != null && operation.active) {
        _trackScan(operation);
        return;
      }

      var sources = const <String>[];
      if (state != null) {
        if (state.sources.isEmpty) {
          _notice('Skan üçün mənbə ayarlanmayıb.');
          return;
        }
        final selection = await showModalBottomSheet<List<String>>(
          context: context,
          useSafeArea: true,
          isScrollControlled: true,
          showDragHandle: true,
          builder: (_) => _ScanSourcePicker(
            sources: state.sources,
            initialSelection: _selectedScanSources,
          ),
        );
        if (!mounted || selection == null) return;
        sources = _selectedScanSources = selection;
      }

      final submission = await _api.scan(sources: sources);
      if (!mounted) return;
      if (submission.operation case final operation?) {
        _trackScan(operation);
      } else {
        _notice(submission.message);
        _scheduleRefresh();
      }
    } catch (error) {
      _notice(friendlyError(error));
    } finally {
      if (mounted) setState(() => _scanning = false);
    }
  }

  Future<String> _generate(Job job) async {
    if (_pending.containsKey(job.id) || !_generating.add(job.id)) {
      return 'CV sorğusu artıq göndərilib.';
    }
    try {
      if (!widget.demo && await _api.profile() == null) {
        throw const ApiFailure(
          'CV yaratmaq üçün əvvəlcə profilinizi yadda saxlayın.',
        );
      }
      final message = await _api.generateCv(job.id);
      if (mounted && !widget.demo) {
        setState(
          () =>
              _pending[job.id] = DateTime.now().add(const Duration(minutes: 3)),
        );
        _scheduleRefresh();
      }
      return message;
    } finally {
      _generating.remove(job.id);
    }
  }

  Future<void> _signOut() async {
    if (_signingOut) return;
    setState(() => _signingOut = true);
    try {
      await widget.signOut();
    } catch (error) {
      _notice(friendlyError(error));
    } finally {
      if (mounted) setState(() => _signingOut = false);
    }
  }

  void _open(Job job) {
    showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => JobDetails(
        job: job,
        pending: _pending.containsKey(job.id),
        generate: () => _generate(job),
        pdf: () => _api.pdf(job.id),
      ),
    );
  }

  List<Job> _visibleJobs() {
    final terms = _fold(_search.text).trim().split(RegExp(r'\s+'));
    return (_jobs ?? const <Job>[]).where((job) {
      if (_tab == 1) return job.cvReady || _pending.containsKey(job.id);
      if (_filter == JobFilter.matching && job.score < 85) return false;
      if (_filter == JobFilter.ready && !job.cvReady) return false;
      final content = _fold('${job.title} ${job.company} ${job.sourceName}');
      return terms.every(content.contains);
    }).toList();
  }

  String _fold(String value) =>
      value.replaceAll('İ', 'i').replaceAll('I', 'ı').toLowerCase();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 20,
        title: const Row(
          children: [
            BrandMark(size: 36),
            SizedBox(width: 10),
            Flexible(
              child: Text('Job Auto-Flow', overflow: TextOverflow.ellipsis),
            ),
          ],
        ),
        actions: [
          if (_tab != 2)
            IconButton(
              onPressed: _loading ? null : _refresh,
              icon: const Icon(Icons.refresh_rounded),
              tooltip: 'Yenilə',
            ),
          const SizedBox(width: 8),
        ],
      ),
      body: Column(
        children: [
          if (widget.demo)
            ColoredBox(
              color: theme.colorScheme.secondaryContainer,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 2,
                ),
                child: Row(
                  children: [
                    const Icon(Icons.science_outlined, size: 18),
                    const SizedBox(width: 8),
                    const Expanded(child: Text('Nümunə rejimi')),
                    TextButton(
                      onPressed: _signingOut ? null : _signOut,
                      child: const Text('Çıx'),
                    ),
                  ],
                ),
              ),
            ),
          Expanded(
            child: Stack(
              children: [
                Offstage(
                  offstage: _tab == 2,
                  child: TickerMode(
                    enabled: _tab != 2,
                    child: _jobsPage(context),
                  ),
                ),
                Offstage(
                  offstage: _tab != 2,
                  child: TickerMode(
                    enabled: _tab == 2,
                    child: ProfilePage(
                      active: _tab == 2,
                      api: _api,
                      email: widget.email,
                      allowImport: !widget.demo,
                      onSignOut: _signingOut ? null : _signOut,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab,
        onDestinationSelected: (tab) {
          FocusManager.instance.primaryFocus?.unfocus();
          setState(() => _tab = tab);
        },
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.explore_outlined),
            selectedIcon: Icon(Icons.explore),
            label: 'Vakansiyalar',
          ),
          NavigationDestination(
            icon: Icon(Icons.description_outlined),
            selectedIcon: Icon(Icons.description),
            label: 'CV-lər',
          ),
          NavigationDestination(
            icon: Icon(Icons.person_outline_rounded),
            selectedIcon: Icon(Icons.person_rounded),
            label: 'Profil',
          ),
        ],
      ),
    );
  }

  Widget _jobsPage(BuildContext context) {
    final theme = Theme.of(context);
    final jobs = _visibleJobs();
    return RefreshIndicator(
      onRefresh: _refresh,
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: CustomScrollView(
            key: PageStorageKey('jobs-$_tab'),
            physics: const AlwaysScrollableScrollPhysics(),
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            slivers: [
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
                sliver: SliverList.list(
                  children: [
                    if (_tab == 0) ...[
                      SearchHero(
                        scanning: _scanning,
                        onScan: _scanOperation?.active == true ? null : _scan,
                      ),
                      if (_scanOperation case final operation?) ...[
                        const SizedBox(height: 12),
                        _ScanProgress(
                          operation: operation,
                          statusUnavailable: _scanStatusUnavailable,
                        ),
                      ],
                      const SizedBox(height: 20),
                      TextField(
                        controller: _search,
                        onChanged: (_) => setState(() {}),
                        textInputAction: TextInputAction.search,
                        decoration: InputDecoration(
                          hintText: 'Vəzifə və ya şirkət axtar',
                          prefixIcon: const Icon(Icons.search_rounded),
                          suffixIcon: _search.text.isEmpty
                              ? null
                              : IconButton(
                                  tooltip: 'Axtarışı təmizlə',
                                  icon: const Icon(Icons.close_rounded),
                                  onPressed: () => setState(_search.clear),
                                ),
                        ),
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        children: [
                          for (final (filter, label) in [
                            (JobFilter.all, 'Hamısı'),
                            (JobFilter.matching, '85%+ uyğunluq'),
                            (JobFilter.ready, 'CV hazır'),
                          ])
                            FilterChip(
                              label: Text(label),
                              selected: _filter == filter,
                              onSelected: (_) =>
                                  setState(() => _filter = filter),
                            ),
                        ],
                      ),
                      const SizedBox(height: 14),
                      Text(
                        'Vakansiyalar${_jobs == null ? '' : ' · ${jobs.length}'}',
                        style: theme.textTheme.titleLarge,
                      ),
                    ] else ...[
                      Text('CV-lərim', style: theme.textTheme.headlineMedium),
                      const SizedBox(height: 6),
                      Text(
                        'Hazır PDF-ləri və göndərilən CV sorğularını burada izləyin.',
                        style: TextStyle(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                    if (_loading && _jobs == null) ...[
                      const SizedBox(height: 16),
                      const LinearProgressIndicator(),
                    ],
                    if (_error != null) ...[
                      const SizedBox(height: 16),
                      NoticeCard(
                        icon: Icons.cloud_off_outlined,
                        title: _error!,
                        action: 'Yenidən cəhd et',
                        onAction: _refresh,
                      ),
                    ],
                    if (_jobs != null && jobs.isEmpty && _error == null) ...[
                      const SizedBox(height: 12),
                      NoticeCard(
                        icon: _tab == 1
                            ? Icons.description_outlined
                            : Icons.search_off_rounded,
                        title: _tab == 1
                            ? 'Hələ CV yoxdur'
                            : 'Vakansiya tapılmadı',
                        detail: _tab == 1
                            ? 'Vakansiyanı açın və həmin elan üçün CV hazırlayın.'
                            : (_jobs!.isEmpty
                                  ? 'Profilinizə uyğun vakansiyalar tapmaq üçün skan başladın.'
                                  : 'Başqa axtarış sözü və ya filtr seçin.'),
                        action: _tab == 1 ? 'Vakansiyalara keç' : null,
                        onAction: () => setState(() => _tab = 0),
                      ),
                    ],
                  ],
                ),
              ),
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
                sliver: SliverList.builder(
                  itemCount: jobs.length,
                  itemBuilder: (context, index) {
                    final job = jobs[index];
                    return Padding(
                      key: ValueKey(job.id),
                      padding: const EdgeInsets.only(bottom: 10),
                      child: JobCard(
                        job: job,
                        pending: _pending.containsKey(job.id),
                        onTap: () => _open(job),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

String _scanSourceName(String source) {
  final host = Uri.tryParse(source)?.host ?? '';
  return host.isEmpty ? source : host.replaceFirst(RegExp(r'^www\.'), '');
}

class _ScanSourcePicker extends StatefulWidget {
  const _ScanSourcePicker({
    required this.sources,
    required this.initialSelection,
  });

  final List<String> sources, initialSelection;

  @override
  State<_ScanSourcePicker> createState() => _ScanSourcePickerState();
}

class _ScanSourcePickerState extends State<_ScanSourcePicker> {
  late final _picked = widget.sources.toSet().intersection(
    widget.initialSelection.toSet(),
  );

  @override
  Widget build(BuildContext context) => FractionallySizedBox(
    heightFactor: 0.78,
    child: SafeArea(
      top: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    'Skan mənbələri',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
                TextButton(
                  onPressed: () => setState(() {
                    if (_picked.length == widget.sources.length) {
                      _picked.clear();
                    } else {
                      _picked.addAll(widget.sources);
                    }
                  }),
                  child: Text(
                    _picked.length == widget.sources.length
                        ? 'Seçimi təmizlə'
                        : 'Hamısını seç',
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: ListView.builder(
              itemCount: widget.sources.length,
              itemBuilder: (context, index) {
                final source = widget.sources[index];
                return CheckboxListTile(
                  title: Text(_scanSourceName(source)),
                  value: _picked.contains(source),
                  onChanged: (selected) => setState(() {
                    if (selected == true) {
                      _picked.add(source);
                    } else {
                      _picked.remove(source);
                    }
                  }),
                );
              },
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 14),
            child: FilledButton(
              onPressed: _picked.isEmpty
                  ? null
                  : () => Navigator.pop(
                      context,
                      widget.sources.where(_picked.contains).toList(),
                    ),
              child: Text('Skanı başlat (${_picked.length})'),
            ),
          ),
        ],
      ),
    ),
  );
}

class _ScanProgress extends StatelessWidget {
  const _ScanProgress({
    required this.operation,
    required this.statusUnavailable,
  });

  final ScanOperation operation;
  final bool statusUnavailable;

  @override
  Widget build(BuildContext context) {
    final (icon, status) = switch (operation.status) {
      ScanStatus.queued => (Icons.hourglass_empty, 'Skan növbədədir'),
      ScanStatus.running => (Icons.radar_rounded, 'Skan icra olunur'),
      ScanStatus.completed => (Icons.check_circle_outline, 'Skan tamamlandı'),
      ScanStatus.failed => (Icons.error_outline, 'Skan baş tutmadı'),
    };
    final currentSource = operation.currentSource;
    final theme = Theme.of(context);
    return Semantics(
      liveRegion: true,
      child: Card(
        margin: EdgeInsets.zero,
        color: theme.colorScheme.surfaceContainerLow,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(icon, color: theme.colorScheme.primary),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(status, style: theme.textTheme.titleMedium),
                  ),
                ],
              ),
              if (operation.total > 0) ...[
                const SizedBox(height: 8),
                if (operation.active) ...[
                  LinearProgressIndicator(
                    value: (operation.processed / operation.total).clamp(0, 1),
                  ),
                  const SizedBox(height: 8),
                ],
                Text(
                  '${operation.processed}/${operation.total} mənbə yoxlanıb',
                ),
              ],
              if (currentSource != null &&
                  operation.status == ScanStatus.running)
                Text('Hazırda yoxlanır · ${_scanSourceName(currentSource)}'),
              if (statusUnavailable)
                const Text(
                  'Status yenilənmədi. Bir az sonra təkrar yoxlanacaq.',
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class SearchHero extends StatelessWidget {
  const SearchHero({super.key, required this.scanning, required this.onScan});
  final bool scanning;
  final VoidCallback? onScan;

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(26),
    child: DecoratedBox(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xff292051), Color(0xff503ab5)],
        ),
      ),
      child: Stack(
        children: [
          const Positioned(
            right: -38,
            top: -50,
            child: ExcludeSemantics(
              child: SizedBox.square(
                dimension: 206,
                child: CustomPaint(painter: _HeroRings()),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(22),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(
                  Icons.auto_awesome_rounded,
                  size: 21,
                  color: Color(0xffd9d0ff),
                ),
                const SizedBox(height: 12),
                Text(
                  'Sizə uyğun işlər',
                  style: Theme.of(context).textTheme.headlineMedium
                      ?.copyWith(color: Colors.white),
                ),
                const SizedBox(height: 6),
                const Text(
                  'Profilinizə uyğun yeni elanları tapın.',
                  style: TextStyle(color: Color(0xffe9e2ff), height: 1.4),
                ),
                const SizedBox(height: 18),
                FilledButton.icon(
                  onPressed: scanning ? null : onScan,
                  style: FilledButton.styleFrom(
                    backgroundColor: Colors.white,
                    foregroundColor: const Color(0xff382b77),
                    disabledBackgroundColor: const Color(0xffe0d8fa),
                    disabledForegroundColor: const Color(0xff382b77),
                  ),
                  icon: scanning
                      ? const SizedBox.square(
                          dimension: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.radar_rounded),
                  label: Text(scanning ? 'Skan başladılır…' : 'Yeni skan'),
                ),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}

class _HeroRings extends CustomPainter {
  const _HeroRings();

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = const Color(0x41c6b5ff)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2;
    final center = Offset(size.width * .55, size.height * .47);
    for (final radius in [24.0, 42.0, 60.0, 78.0, 96.0]) {
      canvas.drawCircle(center, radius, paint);
    }
    canvas.drawCircle(
      center.translate(-40, 44),
      5,
      Paint()..color = const Color(0xffd0c4ff),
    );
  }

  @override
  bool shouldRepaint(_HeroRings oldDelegate) => false;
}

class NoticeCard extends StatelessWidget {
  const NoticeCard({
    super.key,
    required this.icon,
    required this.title,
    this.detail,
    this.action,
    this.onAction,
  });
  final IconData icon;
  final String title;
  final String? detail, action;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      elevation: 0,
      margin: EdgeInsets.zero,
      color: theme.colorScheme.surfaceContainerLow,
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, color: theme.colorScheme.primary),
            const SizedBox(height: 8),
            Text(title, style: theme.textTheme.titleMedium),
            if (detail != null) ...[const SizedBox(height: 6), Text(detail!)],
            if (action != null)
              TextButton(onPressed: onAction, child: Text(action!)),
          ],
        ),
      ),
    );
  }
}

class JobCard extends StatelessWidget {
  const JobCard({
    super.key,
    required this.job,
    required this.pending,
    required this.onTap,
  });
  final Job job;
  final bool pending;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Card(
      margin: EdgeInsets.zero,
      elevation: 0,
      color: colors.surfaceContainerLowest,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: colors.outlineVariant),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(15),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  CompanyMark(job: job),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(job.label, style: theme.textTheme.titleMedium),
                        Text(
                          job.employer,
                          style: TextStyle(color: colors.onSurfaceVariant),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Icon(
                    Icons.chevron_right_rounded,
                    color: colors.onSurfaceVariant,
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  Tag(text: '${job.score}% uyğunluq', accent: job.score >= 85),
                  if (job.salary.isNotEmpty) Tag(text: job.salary),
                  if (job.cvReady)
                    const Tag(text: 'CV hazır', accent: true)
                  else if (pending)
                    const Tag(text: 'CV sorğusu göndərilib'),
                  if (job.sourceName.isNotEmpty) Tag(text: job.sourceName),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class CompanyMark extends StatelessWidget {
  const CompanyMark({super.key, required this.job});
  final Job job;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final name = job.company.trim();
    final initials = name.isEmpty
        ? ''
        : name
              .split(RegExp(r'\s+'))
              .take(2)
              .map((part) => part.characters.first.toUpperCase())
              .join();
    return ExcludeSemantics(
      child: Container(
        width: 44,
        height: 44,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: colors.secondaryContainer,
          borderRadius: BorderRadius.circular(13),
        ),
        child: initials.isEmpty
            ? Icon(Icons.business_rounded, color: colors.onSecondaryContainer)
            : FittedBox(
                child: Text(
                  initials,
                  style: TextStyle(
                    color: colors.onSecondaryContainer,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
      ),
    );
  }
}

class Tag extends StatelessWidget {
  const Tag({super.key, required this.text, this.accent = false});
  final String text;
  final bool accent;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: accent
            ? colors.primaryContainer
            : colors.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
        child: Text(
          text,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: accent ? colors.onPrimaryContainer : colors.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}

class JobDetails extends StatefulWidget {
  const JobDetails({
    super.key,
    required this.job,
    required this.pending,
    required this.generate,
    required this.pdf,
  });
  final Job job;
  final bool pending;
  final Future<String> Function() generate;
  final Future<Uint8List> Function() pdf;

  @override
  State<JobDetails> createState() => _JobDetailsState();
}

class _JobDetailsState extends State<JobDetails> {
  bool _working = false, _requested = false;
  String? _message;

  Future<void> _action() async {
    setState(() {
      _working = true;
      _message = null;
    });
    try {
      final job = widget.job;
      if (job.cvReady) {
        final bytes = await widget.pdf();
        if (!mounted) return;
        final saved = await savePdf(bytes, 'CV_${job.id}.pdf');
        if (mounted && saved) {
          setState(() => _message = 'PDF yadda saxlanıldı.');
        }
      } else {
        final message = await widget.generate();
        if (mounted) {
          setState(() {
            _requested = true;
            _message = message;
          });
        }
      }
    } catch (error) {
      if (mounted) setState(() => _message = friendlyError(error));
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final job = widget.job;
    final theme = Theme.of(context);
    final pending = widget.pending || _requested;
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Align(
              alignment: Alignment.centerLeft,
              child: CompanyMark(job: job),
            ),
            const SizedBox(height: 12),
            Text(job.label, style: theme.textTheme.headlineMedium),
            const SizedBox(height: 4),
            Text(job.employer, style: theme.textTheme.titleMedium),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                Tag(text: '${job.score}% uyğunluq', accent: true),
                if (job.sourceName.isNotEmpty) Tag(text: job.sourceName),
                if (job.salary.isNotEmpty) Tag(text: job.salary),
                if (job.postedAt.isNotEmpty) Tag(text: job.postedAt),
              ],
            ),
            if (job.contact.isNotEmpty ||
                job.subject.isNotEmpty ||
                job.coverLetter.isNotEmpty) ...[
              const SizedBox(height: 16),
              if (job.contact.isNotEmpty) SelectableText(job.contact),
              if (job.subject.isNotEmpty)
                SelectableText(job.subject, style: theme.textTheme.titleMedium),
              if (job.coverLetter.isNotEmpty) SelectableText(job.coverLetter),
            ],
            const SizedBox(height: 22),
            FilledButton.icon(
              onPressed: _working || (!job.cvReady && pending) ? null : _action,
              icon: Icon(
                job.cvReady
                    ? Icons.download_rounded
                    : Icons.description_outlined,
              ),
              label: Text(
                _working
                    ? 'Gözləyin…'
                    : job.cvReady
                    ? 'PDF-i yadda saxla'
                    : pending
                    ? 'CV sorğusu göndərilib'
                    : 'CV hazırla',
              ),
            ),
            if (job.listing case final listing?) ...[
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: () async {
                  try {
                    if (!await launchUrl(
                      listing,
                      mode: LaunchMode.externalApplication,
                    )) {
                      throw const ApiFailure(
                        'Elan linkini açmaq mümkün olmadı.',
                      );
                    }
                  } catch (_) {
                    if (mounted) {
                      setState(
                        () => _message = 'Elan linkini açmaq mümkün olmadı.',
                      );
                    }
                  }
                },
                icon: const Icon(Icons.open_in_new_rounded),
                label: const Text('Elanı aç'),
              ),
            ],
            if (_message != null) ...[
              const SizedBox(height: 10),
              Semantics(liveRegion: true, child: Text(_message!)),
            ],
          ],
        ),
      ),
    );
  }
}
