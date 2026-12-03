import 'package:material_ui/material_ui.dart';

import '../core/theme.dart';
import '../data/salon_repository.dart';
import '../models/business.dart';
import '../models/profile.dart';

const _subjects = <String, String>{
  'service': 'Service quality',
  'staff': 'Staff conduct',
  'booking': 'Booking issue',
  'payment': 'Payment issue',
  'safety': 'Safety concern',
  'other': 'Other',
};

const _statuses = <String, String>{
  'open': 'Open',
  'in_review': 'In review',
  'resolved': 'Resolved',
  'dismissed': 'Dismissed',
};

class ReportsScreen extends StatefulWidget {
  const ReportsScreen({super.key, required this.profile});

  final Profile profile;

  @override
  State<ReportsScreen> createState() => _ReportsScreenState();
}

class _ReportsScreenState extends State<ReportsScreen> {
  final _repository = SalonRepository();
  List<ReportRecord>? _reports;
  String? _error;
  bool _sending = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final reports = await _repository.fetchMyReports();
      if (!mounted) return;
      setState(() {
        _reports = reports;
        _error = null;
      });
    } on RepositoryException catch (error) {
      if (mounted) setState(() => _error = error.message);
    }
  }

  Future<void> _createReport() async {
    final result = await showDialog<(String, String)>(
      context: context,
      builder: (context) => const _ReportFormDialog(),
    );
    if (result == null || !mounted) return;
    setState(() => _sending = true);
    try {
      await _repository.submitReport(subject: result.$1, message: result.$2);
      if (!mounted) return;
      showAppMessage(context, 'Your report was sent to our support team.');
      await _load();
    } on RepositoryException catch (error) {
      if (mounted) showAppMessage(context, error.message);
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Help & reports')),
    floatingActionButton: FloatingActionButton.extended(
      onPressed: _sending ? null : _createReport,
      icon: _sending
          ? const SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : const Icon(Icons.add_comment_outlined),
      label: const Text('New report'),
    ),
    body: _reports == null
        ? Center(
            child: _error == null
                ? const CircularProgressIndicator()
                : Text(_error!, textAlign: TextAlign.center),
          )
        : RefreshIndicator(
            onRefresh: _load,
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
              children: [
                const Text(
                  'Tell us about a problem with a salon, appointment or payment. '
                  'You can follow the status here.',
                  style: AppText.muted,
                ),
                const SizedBox(height: AppSpacing.m),
                if (_reports!.isEmpty)
                  const _EmptyReports(text: 'You have not sent a report yet.'),
                for (final report in _reports!) _ReportCard(report: report),
              ],
            ),
          ),
  );
}

class AdminReportsScreen extends StatefulWidget {
  const AdminReportsScreen({super.key});

  @override
  State<AdminReportsScreen> createState() => _AdminReportsScreenState();
}

class _AdminReportsScreenState extends State<AdminReportsScreen> {
  final _repository = SalonRepository();
  List<ReportRecord>? _reports;
  String? _status;
  String? _error;
  final _busy = <String>{};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final reports = await _repository.fetchAdminReports(status: _status);
      if (!mounted) return;
      setState(() {
        _reports = reports;
        _error = null;
      });
    } on RepositoryException catch (error) {
      if (mounted) setState(() => _error = error.message);
    }
  }

  Future<void> _update(ReportRecord report, String status) async {
    final notes = TextEditingController(text: report.adminNotes);
    try {
      final updatedNotes = await showDialog<String>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(_statuses[status] ?? status),
          content: TextField(
            controller: notes,
            maxLength: 2000,
            maxLines: 4,
            decoration: const InputDecoration(
              labelText: 'Internal admin notes',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              onPressed: () => Navigator.pop(context, notes.text.trim()),
              child: const Text('Save'),
            ),
          ],
        ),
      );
      if (updatedNotes == null || !mounted) return;
      setState(() => _busy.add(report.id));
      await _repository.updateReport(
        report.id,
        status: status,
        adminNotes: updatedNotes,
      );
      await _load();
    } on RepositoryException catch (error) {
      if (mounted) showAppMessage(context, error.message);
    } finally {
      notes.dispose();
      if (mounted) setState(() => _busy.remove(report.id));
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Complaints & reports')),
    body: _reports == null
        ? Center(
            child: _error == null
                ? const CircularProgressIndicator()
                : Text(_error!, textAlign: TextAlign.center),
          )
        : RefreshIndicator(
            onRefresh: _load,
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.all(16),
              children: [
                DropdownButtonFormField<String?>(
                  initialValue: _status,
                  decoration: const InputDecoration(labelText: 'Filter status'),
                  items: [
                    const DropdownMenuItem<String?>(
                      value: null,
                      child: Text('All reports'),
                    ),
                    for (final entry in _statuses.entries)
                      DropdownMenuItem<String?>(
                        value: entry.key,
                        child: Text(entry.value),
                      ),
                  ],
                  onChanged: (value) {
                    setState(() {
                      _status = value;
                      _reports = null;
                    });
                    _load();
                  },
                ),
                const SizedBox(height: AppSpacing.m),
                if (_reports!.isEmpty)
                  const _EmptyReports(text: 'No reports match this filter.'),
                for (final report in _reports!)
                  _ReportCard(
                    report: report,
                    admin: true,
                    busy: _busy.contains(report.id),
                    onStatusChanged: (status) => _update(report, status),
                  ),
              ],
            ),
          ),
  );
}

class _ReportFormDialog extends StatefulWidget {
  const _ReportFormDialog();

  @override
  State<_ReportFormDialog> createState() => _ReportFormDialogState();
}

class _ReportFormDialogState extends State<_ReportFormDialog> {
  final _form = GlobalKey<FormState>();
  final _message = TextEditingController();
  String _subject = 'other';

  @override
  void dispose() {
    _message.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Send a report'),
    content: Form(
      key: _form,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          DropdownButtonFormField<String>(
            initialValue: _subject,
            decoration: const InputDecoration(labelText: 'Issue type'),
            items: [
              for (final entry in _subjects.entries)
                DropdownMenuItem(value: entry.key, child: Text(entry.value)),
            ],
            onChanged: (value) {
              if (value != null) setState(() => _subject = value);
            },
          ),
          const SizedBox(height: AppSpacing.s),
          TextFormField(
            controller: _message,
            maxLength: 2000,
            minLines: 3,
            maxLines: 5,
            decoration: const InputDecoration(
              labelText: 'What happened?',
              alignLabelWithHint: true,
            ),
            validator: (value) => (value?.trim().length ?? 0) < 10
                ? 'Please provide at least 10 characters.'
                : null,
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      ElevatedButton(
        onPressed: () {
          if (_form.currentState!.validate()) {
            Navigator.pop(context, (_subject, _message.text.trim()));
          }
        },
        child: const Text('Submit'),
      ),
    ],
  );
}

class _ReportCard extends StatelessWidget {
  const _ReportCard({
    required this.report,
    this.admin = false,
    this.busy = false,
    this.onStatusChanged,
  });

  final ReportRecord report;
  final bool admin;
  final bool busy;
  final ValueChanged<String>? onStatusChanged;

  @override
  Widget build(BuildContext context) => Card(
    margin: const EdgeInsets.only(bottom: AppSpacing.s),
    child: Padding(
      padding: const EdgeInsets.all(AppSpacing.m),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  _subjects[report.subject] ?? report.subject,
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
              _StatusPill(status: report.status),
            ],
          ),
          if (admin) ...[
            const SizedBox(height: 4),
            Text(
              report.customerEmail,
              style: const TextStyle(
                color: AppColors.textSecondary,
                fontSize: 12,
              ),
            ),
          ],
          if (report.salonName != null) ...[
            const SizedBox(height: 4),
            Text(
              report.salonName!,
              style: const TextStyle(
                color: AppColors.goldDeep,
                fontWeight: FontWeight.w600,
                fontSize: 12,
              ),
            ),
          ],
          const SizedBox(height: AppSpacing.s),
          Text(report.message),
          if (report.adminNotes.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.s),
            Text(
              'Support: ${report.adminNotes}',
              style: const TextStyle(color: AppColors.textSecondary),
            ),
          ],
          const SizedBox(height: AppSpacing.s),
          Row(
            children: [
              Expanded(
                child: Text(
                  fmtDay(report.createdAt, DateTime.now()),
                  style: const TextStyle(
                    color: AppColors.textSecondary,
                    fontSize: 11,
                  ),
                ),
              ),
              if (admin)
                DropdownButton<String>(
                  value: report.status,
                  isDense: true,
                  items: [
                    for (final entry in _statuses.entries)
                      DropdownMenuItem(
                        value: entry.key,
                        child: Text(entry.value),
                      ),
                  ],
                  onChanged: busy
                      ? null
                      : (value) {
                          if (value != null && value != report.status) {
                            onStatusChanged?.call(value);
                          }
                        },
                ),
              if (busy)
                const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
            ],
          ),
        ],
      ),
    ),
  );
}

class _StatusPill extends StatelessWidget {
  const _StatusPill({required this.status});

  final String status;

  @override
  Widget build(BuildContext context) {
    final color = switch (status) {
      'resolved' => AppColors.success,
      'dismissed' => AppColors.textSecondary,
      'in_review' => AppColors.warning,
      _ => AppColors.gold,
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        _statuses[status] ?? status,
        style: TextStyle(
          color: color,
          fontSize: 11,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

class _EmptyReports extends StatelessWidget {
  const _EmptyReports({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 54),
    child: Column(
      children: [
        const Icon(
          Icons.mark_email_read_outlined,
          size: 40,
          color: AppColors.textSecondary,
        ),
        const SizedBox(height: AppSpacing.s),
        Text(text, textAlign: TextAlign.center, style: AppText.muted),
      ],
    ),
  );
}
