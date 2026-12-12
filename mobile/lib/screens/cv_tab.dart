import 'package:flutter/material.dart';

import '../api.dart';

class CvTab extends StatefulWidget {
  const CvTab({super.key});

  @override
  State<CvTab> createState() => _CvTabState();
}

class _CvTabState extends State<CvTab> {
  List<dynamic> _jobs = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final jobs = await ApiClient.getJobs();
    if (mounted) {
      setState(() => _jobs = jobs.where((j) => j['selected'] == true).toList());
    }
  }

  Future<void> _generate() async {
    final ids = _jobs.map((j) => j['id'].toString()).toList();
    if (ids.isEmpty) return;
    await ApiClient.generateCv(ids);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('CV hazırlanır…')));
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
              Expanded(child: FilledButton.icon(onPressed: _generate, icon: const Icon(Icons.picture_as_pdf), label: const Text('CV yarat'))),
              const SizedBox(width: 8),
              IconButton(onPressed: _load, icon: const Icon(Icons.refresh)),
            ],
          ),
        ),
        Expanded(
          child: _jobs.isEmpty
              ? const Center(child: Text('Seçilmiş vakansiya yoxdur.'))
              : ListView.builder(
                  itemCount: _jobs.length,
                  itemBuilder: (context, i) {
                    final j = _jobs[i];
                    final ready = j['cv_ready'] == true;
                    return Card(
                      child: ListTile(
                        leading: Icon(ready ? Icons.check_circle : Icons.hourglass_empty, color: ready ? Colors.green : Colors.grey),
                        title: Text(j['company'] ?? ''),
                        subtitle: Text(j['status'] ?? ''),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }
}