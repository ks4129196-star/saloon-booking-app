import 'package:material_ui/material_ui.dart';

import '../core/theme.dart';
import '../data/salon_repository.dart';
import '../models/admin_stats.dart';
import '../models/profile.dart';
import '../owner/manage_salons_screen.dart';
import '../reports/reports_screen.dart';
import 'all_bookings_screen.dart';
import 'subscriptions_screen.dart';
import 'users_screen.dart';

/// Admin-only home for running the whole app: headline numbers and shortcuts
/// to every user, salon and booking. The server refuses all of it for anyone
/// who is not an admin.
class AdminDashboardScreen extends StatefulWidget {
  const AdminDashboardScreen({super.key, required this.profile});

  final Profile profile;

  @override
  State<AdminDashboardScreen> createState() => _AdminDashboardScreenState();
}

class _AdminDashboardScreenState extends State<AdminDashboardScreen> {
  final _repository = SalonRepository();
  AdminStats? _stats;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final stats = await _repository.fetchAdminStats();
      if (!mounted) return;
      setState(() {
        _stats = stats;
        _error = null;
      });
    } on RepositoryException catch (error) {
      if (!mounted) return;
      setState(() => _error = error.message);
    }
  }

  Future<void> _open(Widget screen) async {
    await Navigator.push(
      context,
      MaterialPageRoute<void>(builder: (_) => screen),
    );
    if (mounted) _load(); // numbers may have changed
  }

  @override
  Widget build(BuildContext context) {
    final stats = _stats;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Admin dashboard'),
        actions: [
          IconButton(
            tooltip: 'Refresh',
            icon: const Icon(Icons.refresh_rounded, color: AppColors.gold),
            onPressed: _load,
          ),
        ],
      ),
      body: SafeArea(
        child: RefreshIndicator(
          color: AppColors.gold,
          backgroundColor: AppColors.surface,
          onRefresh: _load,
          child: ListView(
            padding: const EdgeInsets.all(AppSpacing.m),
            children: [
              if (stats == null)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 60),
                  child: Center(
                    child: _error == null
                        ? const CircularProgressIndicator(color: AppColors.gold)
                        : Text(
                            _error!,
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              color: AppColors.textSecondary,
                            ),
                          ),
                  ),
                )
              else
                ..._statsSection(stats),
              const SizedBox(height: AppSpacing.l),
              const _SectionTitle('Manage'),
              _ActionTile(
                icon: Icons.manage_accounts_rounded,
                title: 'Users & roles',
                subtitle: 'Find anyone, change their role or delete them',
                onTap: () => _open(UsersScreen(profile: widget.profile)),
              ),
              _ActionTile(
                icon: Icons.storefront_rounded,
                title: 'All salons',
                subtitle: 'Edit any salon, assign shopkeepers, open dashboards',
                onTap: () => _open(ManageSalonsScreen(profile: widget.profile)),
              ),
              _ActionTile(
                icon: Icons.event_note_rounded,
                title: 'All bookings',
                subtitle: 'Every appointment across every salon',
                onTap: () => _open(AllBookingsScreen(profile: widget.profile)),
              ),
              _ActionTile(
                icon: Icons.card_membership_rounded,
                title: 'Subscriptions',
                subtitle:
                    'Manage trials and manually approved ₹499/month access',
                onTap: () => _open(const SubscriptionsScreen()),
              ),
              _ActionTile(
                icon: Icons.support_agent_rounded,
                title: 'Complaints & reports',
                subtitle: 'Review customer concerns and update their status',
                onTap: () => _open(const AdminReportsScreen()),
              ),
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _statsSection(AdminStats s) => [
    const _SectionTitle('Overview'),
    GridView.count(
      crossAxisCount: 2,
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      mainAxisSpacing: AppSpacing.s,
      crossAxisSpacing: AppSpacing.s,
      childAspectRatio: 1.6,
      children: [
        _StatCard(
          label: 'Users',
          value: '${s.users}',
          detail:
              '${s.customers} customers · ${s.shopkeepers} owners · '
              '${s.staff} staff · ${s.admins} admins',
          icon: Icons.people_alt_rounded,
        ),
        _StatCard(
          label: 'Salons',
          value: '${s.salons}',
          detail: s.salonsWithoutOwner == 0
              ? 'All have a shopkeeper'
              : '${s.salonsWithoutOwner} without a shopkeeper',
          icon: Icons.storefront_rounded,
          warn: s.salonsWithoutOwner > 0,
        ),
        _StatCard(
          label: 'Today',
          value: '${s.bookingsToday}',
          detail: 'confirmed appointments',
          icon: Icons.today_rounded,
        ),
        _StatCard(
          label: 'Bookings',
          value: '${s.confirmedBookings}',
          detail:
              'confirmed · ${s.cancelledBookings} cancelled'
              '${s.pendingPayments > 0 ? ' · ${s.pendingPayments} awaiting payment' : ''}',
          icon: Icons.event_available_rounded,
        ),
        _StatCard(
          label: 'Paid online',
          value: '₹${s.revenuePaidOnline}',
          detail: 'all time, via Razorpay',
          icon: Icons.payments_rounded,
        ),
        _StatCard(
          label: 'Refunds due',
          value: '${s.refundsDue}',
          detail: s.refundsDue == 0
              ? 'Nothing to refund'
              : 'Refund from the Razorpay dashboard',
          icon: Icons.undo_rounded,
          warn: s.refundsDue > 0,
        ),
        _StatCard(
          label: 'Subscriptions',
          value: '${s.activeSubscriptions}',
          detail: '${s.trialSubscriptions} active free trials',
          icon: Icons.card_membership_rounded,
        ),
        _StatCard(
          label: 'Reports',
          value: '${s.openReports}',
          detail: s.openReports == 0 ? 'All caught up' : 'Need review',
          icon: Icons.support_agent_rounded,
          warn: s.openReports > 0,
        ),
      ],
    ),
  ];
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: AppSpacing.s),
    child: Text(
      text.toUpperCase(),
      style: const TextStyle(
        color: AppColors.textSecondary,
        fontSize: 11,
        letterSpacing: 1.4,
        fontWeight: FontWeight.w700,
      ),
    ),
  );
}

class _StatCard extends StatelessWidget {
  const _StatCard({
    required this.label,
    required this.value,
    required this.detail,
    required this.icon,
    this.warn = false,
  });

  final String label;
  final String value;
  final String detail;
  final IconData icon;
  final bool warn;

  @override
  Widget build(BuildContext context) {
    final accent = warn ? AppColors.warning : AppColors.gold;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.m - 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icon, size: 16, color: accent),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    label,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: AppColors.textSecondary,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
            const Spacer(),
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(
                value,
                style: const TextStyle(
                  color: AppColors.textPrimary,
                  fontSize: 24,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
            const SizedBox(height: 2),
            Text(
              detail,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: warn ? AppColors.warning : AppColors.textSecondary,
                fontSize: 11,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ActionTile extends StatelessWidget {
  const _ActionTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: AppSpacing.s),
    child: Card(
      child: ListTile(
        leading: Icon(icon, color: AppColors.gold),
        title: Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
        subtitle: Text(
          subtitle,
          style: const TextStyle(
            color: AppColors.textSecondary,
            fontSize: 12.5,
          ),
        ),
        trailing: const Icon(Icons.chevron_right_rounded),
        onTap: onTap,
      ),
    ),
  );
}
