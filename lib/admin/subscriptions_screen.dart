import 'package:material_ui/material_ui.dart';

import '../core/theme.dart';
import '../data/salon_repository.dart';
import '../models/business.dart';

class SubscriptionsScreen extends StatefulWidget {
  const SubscriptionsScreen({super.key});

  @override
  State<SubscriptionsScreen> createState() => _SubscriptionsScreenState();
}

class _SubscriptionsScreenState extends State<SubscriptionsScreen> {
  final _repository = SalonRepository();
  List<SubscriptionRecord>? _subscriptions;
  String? _error;
  final _busy = <int>{};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final subscriptions = await _repository.fetchAdminSubscriptions();
      if (!mounted) return;
      setState(() {
        _subscriptions = subscriptions;
        _error = null;
      });
    } on RepositoryException catch (error) {
      if (mounted) setState(() => _error = error.message);
    }
  }

  Future<void> _manage(SubscriptionRecord subscription) async {
    var status = subscription.status == 'trial' ? 'trial' : 'active';
    var endDate = subscription.status == 'trial'
        ? subscription.trialEndsAt
        : subscription.currentPeriodEnd ??
              DateTime.now().add(const Duration(days: 30));
    final note = TextEditingController(text: subscription.adminNote);
    try {
      final result = await showDialog<(String, DateTime, String)>(
        context: context,
        builder: (context) => StatefulBuilder(
          builder: (context, setDialogState) => AlertDialog(
            title: Text(subscription.salonName),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  subscription.ownerEmail.isEmpty
                      ? 'No owner assigned'
                      : subscription.ownerEmail,
                ),
                const SizedBox(height: AppSpacing.m),
                DropdownButtonFormField<String>(
                  initialValue: status,
                  decoration: const InputDecoration(labelText: 'Access state'),
                  items: const [
                    DropdownMenuItem(value: 'trial', child: Text('Free trial')),
                    DropdownMenuItem(
                      value: 'active',
                      child: Text('Paid / active'),
                    ),
                    DropdownMenuItem(value: 'expired', child: Text('Expired')),
                    DropdownMenuItem(
                      value: 'suspended',
                      child: Text('Suspended'),
                    ),
                  ],
                  onChanged: (value) {
                    if (value != null) {
                      setDialogState(() {
                        status = value;
                        if (status == 'trial') {
                          endDate = DateTime.now().add(
                            const Duration(days: 14),
                          );
                        } else if (status == 'active') {
                          endDate = DateTime.now().add(
                            const Duration(days: 30),
                          );
                        }
                      });
                    }
                  },
                ),
                if (status == 'trial' || status == 'active') ...[
                  const SizedBox(height: AppSpacing.s),
                  OutlinedButton.icon(
                    onPressed: () async {
                      final picked = await showDatePicker(
                        context: context,
                        initialDate: endDate,
                        firstDate: DateTime.now(),
                        lastDate: DateTime.now().add(
                          const Duration(days: 365 * 5),
                        ),
                      );
                      if (picked != null) {
                        setDialogState(() => endDate = picked);
                      }
                    },
                    icon: const Icon(Icons.calendar_month_rounded),
                    label: Text(
                      '${status == 'trial' ? 'Trial ends' : 'Paid through'} '
                      '${endDate.day}/${endDate.month}/${endDate.year}',
                    ),
                  ),
                ],
                const SizedBox(height: AppSpacing.s),
                TextField(
                  controller: note,
                  maxLength: 1000,
                  maxLines: 2,
                  decoration: const InputDecoration(
                    labelText: 'Admin note (e.g. offline payment reference)',
                  ),
                ),
                Text(
                  'Plan: ₹${subscription.monthlyPrice}/month. Payments are '
                  'recorded manually; this app will not charge the owner.',
                  style: AppText.muted,
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Cancel'),
              ),
              ElevatedButton(
                onPressed: () =>
                    Navigator.pop(context, (status, endDate, note.text.trim())),
                child: const Text('Save access'),
              ),
            ],
          ),
        ),
      );
      if (result == null || !mounted) return;
      setState(() => _busy.add(subscription.salonId));
      await _repository.updateAdminSubscription(
        subscription.salonId,
        status: result.$1,
        trialEndsAt: result.$1 == 'trial' ? result.$2 : null,
        currentPeriodEnd: result.$1 == 'active' ? result.$2 : null,
        note: result.$3,
      );
      await _load();
    } on RepositoryException catch (error) {
      if (mounted) showAppMessage(context, error.message);
    } finally {
      note.dispose();
      if (mounted) setState(() => _busy.remove(subscription.salonId));
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Salon subscriptions')),
    body: _subscriptions == null
        ? Center(
            child: _error == null
                ? const CircularProgressIndicator()
                : Text(_error!, textAlign: TextAlign.center),
          )
        : RefreshIndicator(
            onRefresh: _load,
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.all(AppSpacing.m),
              children: [
                const Card(
                  child: Padding(
                    padding: EdgeInsets.all(AppSpacing.m),
                    child: Text(
                      'New salons receive a 14-day free trial. The plan is '
                      '₹499/month. Admins activate access after recording '
                      'payment outside the app.',
                      style: AppText.muted,
                    ),
                  ),
                ),
                const SizedBox(height: AppSpacing.m),
                for (final subscription in _subscriptions!)
                  Card(
                    margin: const EdgeInsets.only(bottom: AppSpacing.s),
                    child: ListTile(
                      title: Text(
                        subscription.salonName,
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                      subtitle: Padding(
                        padding: const EdgeInsets.only(top: 5),
                        child: Text(
                          '${subscription.ownerEmail.isEmpty ? 'No owner' : subscription.ownerEmail}'
                          '\n₹${subscription.monthlyPrice}/month · ${_dateLabel(subscription)}'
                          '${subscription.adminNote.isEmpty ? '' : '\n${subscription.adminNote}'}',
                        ),
                      ),
                      isThreeLine: true,
                      trailing: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          _SubscriptionStatus(status: subscription.status),
                          IconButton(
                            tooltip: 'Manage subscription',
                            onPressed: _busy.contains(subscription.salonId)
                                ? null
                                : () => _manage(subscription),
                            icon: _busy.contains(subscription.salonId)
                                ? const SizedBox(
                                    width: 18,
                                    height: 18,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  )
                                : const Icon(Icons.tune_rounded),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
  );

  String _dateLabel(SubscriptionRecord subscription) {
    final end = subscription.status == 'active'
        ? subscription.currentPeriodEnd
        : subscription.trialEndsAt;
    if (end == null) return subscription.status;
    final action = subscription.status == 'active'
        ? 'Paid through'
        : 'Trial ends';
    return '$action ${end.day}/${end.month}/${end.year}';
  }
}

class _SubscriptionStatus extends StatelessWidget {
  const _SubscriptionStatus({required this.status});

  final String status;

  @override
  Widget build(BuildContext context) {
    final color = switch (status) {
      'active' => AppColors.success,
      'trial' => AppColors.info,
      'suspended' => AppColors.error,
      _ => AppColors.textSecondary,
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        status.toUpperCase(),
        style: TextStyle(
          color: color,
          fontSize: 9,
          fontWeight: FontWeight.w800,
        ),
      ),
    );
  }
}
