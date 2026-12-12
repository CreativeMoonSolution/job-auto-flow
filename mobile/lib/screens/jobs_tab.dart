import 'package:flutter/material.dart';

import '../api.dart';

class JobsTab extends StatefulWidget {
  const JobsTab({super.key});

  @override
  State<JobsTab> createState() => _JobsTabState();
}

class _JobsTabState extends State<JobsTab> {
  List<dynamic> _jobs = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final jobs = await ApiClient.getJobs();
    if (mounted) {
      setState(() {
        _jobs = jobs;
        _loading = false;
      });
    }
  }

  Future<void> _scan() async {
    await ApiClient.startScan(const []); // boş = bütün mənbələr
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Skan başladı. Bir neçə dəqiqə çəkir.')));
    }
    await Future.delayed(const Duration(seconds: 3));
    _load();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              Expanded(child: FilledButton.icon(onPressed: _scan, icon: const Icon(Icons.search), label: const Text('Skanı başlat'))),
              const SizedBox(width: 8),
              IconButton(onPressed: _load, icon: const Icon(Icons.refresh)),
            ],
          ),
        ),
        Expanded(
          child: _loading
              ? const Center(child: CircularProgressIndicator())
              : _jobs.isEmpty
                  ? const Center(child: Text('Hələ skan edilməyib.'))
                  : RefreshIndicator(
                      onRefresh: _load,
                      child: ListView.builder(
                        itemCount: _jobs.length,
                        itemBuilder: (context, i) {
                          final j = _jobs[i];
                          return Card(
                            child: ListTile(
                              leading: CircleAvatar(child: Text('${j['match_score'] ?? 0}%')),
                              title: Text(j['company'] ?? ''),
                              subtitle: Text('${j['title'] ?? ''}\n${j['status'] ?? ''}'),
                              isThreeLine: true,
                            ),
                          );
                        },
                      ),
                    ),
        ),
      ],
    );
  }
}