import 'dart:async';

import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';

import '../admin/admin_dashboard_screen.dart';
import '../admin/users_screen.dart';
import '../auth/session_gate.dart';
import '../bookings/my_bookings_screen.dart';
import '../claude/claude_chat_screen.dart';
import '../core/realtime.dart';
import '../core/theme.dart';
import '../core/ui.dart';
import '../data/salon_repository.dart';
import '../models/profile.dart';
import '../models/salon.dart';
import '../owner/manage_salons_screen.dart';
import '../owner/staff_dashboard_screen.dart';
import '../queue/queue_widgets.dart';
import 'chair_widgets.dart';
import 'salon_filters.dart';
import 'salon_detail_page.dart';

enum _MenuAction {
  signIn,
  bookings,
  dashboard,
  manageSalons,
  admin,
  users,
  logout,
}

class HomeScreen extends StatefulWidget {
  const HomeScreen({
    super.key,
    required this.profile,
    required this.onReloadProfile,
  });

  final Profile profile;
  final Future<void> Function() onReloadProfile;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  // Used when location is unavailable. The demo salons are around here.
  static const _fallbackLat = 28.6139;
  static const _fallbackLon = 77.2090;

  final _repository = SalonRepository();

  bool _loading = true;
  String? _loadError;
  bool _usingDemoLocation = false;
  String _locationNote = '';
  double _lat = _fallbackLat, _lon = _fallbackLon;
  List<Salon> _salons = [];

  /// The signed-in customer's walk-in token, shown above the list.
  QueueToken? _myToken;
  Map<int, Set<DateTime>> _taken = {};
  DateTime _updatedAt = DateTime.now();

  SalonFilters _filters = SalonFilters.none;
  String _query = '';
  final _searchController = TextEditingController();

  StreamSubscription<RealtimeEvent>? _live;
  Timer? _liveReload;

  @override
  void initState() {
    super.initState();
    _locateAndLoad();
    // Queue sizes, salons and booked slots change live; refresh at most
    // once a second.
    _live = Realtime.instance.events
        .where((event) => event.type != 'booking:changed')
        .listen((_) {
          _liveReload?.cancel();
          _liveReload = Timer(const Duration(seconds: 1), () {
            if (mounted && !_loading) _loadSalons();
          });
        });
  }

  @override
  void dispose() {
    _live?.cancel();
    _liveReload?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _locateAndLoad() async {
    setState(() => _loading = true);
    await _locate();
    await _loadSalons();
  }

  Future<void> _locate() async {
    var lat = _fallbackLat, lon = _fallbackLon;
    var demo = true;
    var note = 'Using a demo location.';
    try {
      if (!await Geolocator.isLocationServiceEnabled()) {
        note = 'GPS is off, showing distances from a demo location.';
      } else {
        var perm = await Geolocator.checkPermission();
        if (perm == LocationPermission.denied) {
          perm = await Geolocator.requestPermission();
        }
        if (perm == LocationPermission.denied ||
            perm == LocationPermission.deniedForever) {
          note =
              'Location permission denied, showing distances from a demo '
              'location.';
        } else {
          final pos = await Geolocator.getCurrentPosition(
            locationSettings: const LocationSettings(
              accuracy: LocationAccuracy.high,
              timeLimit: Duration(seconds: 15),
            ),
          );
          lat = pos.latitude;
          lon = pos.longitude;
          demo = false;
          note = '';
        }
      }
    } catch (_) {
      note = 'Could not get location, showing distances from a demo location.';
    }
    _lat = lat;
    _lon = lon;
    _usingDemoLocation = demo;
    _locationNote = note;
  }

  Future<void> _loadSalons() async {
    if (mounted && !_loading && _salons.isEmpty) {
      setState(() => _loading = true);
    }
    try {
      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day);
      final results = await Future.wait([
        _repository.fetchSalons(),
        _repository.fetchTakenSlots(today, today.add(const Duration(days: 1))),
      ]);
      final salons = results[0] as List<Salon>;
      for (final s in salons) {
        s.distance = Geolocator.distanceBetween(_lat, _lon, s.lat, s.lon);
      }
      QueueToken? myToken;
      if (!widget.profile.isGuest) {
        try {
          myToken = await _repository.fetchMyToken();
        } on RepositoryException {
          myToken = _myToken; // keep showing the last known token
        }
      }
      if (!mounted) return;
      setState(() {
        _salons = salons;
        _myToken = myToken;
        _taken = results[1] as Map<int, Set<DateTime>>;
        _updatedAt = DateTime.now();
        _loadError = null;
        _loading = false;
      });
    } on RepositoryException catch (error) {
      if (!mounted) return;
      setState(() {
        _loadError = error.message;
        _loading = false;
      });
    }
  }

  /// Wait a walk-in can actually expect; null when the salon is closed or
  /// not taking walk-ins (all chairs on break / queue paused).
  int? _walkInWait(Salon s, DateTime now) {
    if (!s.isOpen(now) || s.allChairsOnBreak) return null;
    return s.waitMinutes(now);
  }

  bool get _filtersActive => !_filters.isEmpty;

  void _clearFilters() => setState(() => _filters = SalonFilters.none);

  bool _matchesQuery(Salon s) {
    final q = _query.trim().toLowerCase();
    if (q.isEmpty) return true;
    return s.name.toLowerCase().contains(q) ||
        s.type.toLowerCase().contains(q) ||
        s.services.any((e) => e.name.toLowerCase().contains(q));
  }

  List<Salon> _apply(SalonFilters f, DateTime now) {
    int? wait(Salon s) => _walkInWait(s, now);
    final list = _salons
        .where((s) => _matchesQuery(s) && f.matches(s, now, wait))
        .toList();
    f.sortList(list, wait);
    return list;
  }

  List<Salon> _visible(DateTime now) => _apply(_filters, now);

  Future<void> _openFilters() async {
    final now = DateTime.now();
    final result = await showFilterSheet(
      context,
      initial: _filters,
      countFor: (f) => _apply(f, now).length,
    );
    if (result != null && mounted) setState(() => _filters = result);
  }

  Future<void> _push(Widget screen) async {
    await Navigator.push(
      context,
      MaterialPageRoute<void>(builder: (_) => screen),
    );
    if (mounted) _loadSalons();
  }

  void _onMenu(_MenuAction action) {
    switch (action) {
      case _MenuAction.signIn:
        showSignIn(context);
      case _MenuAction.bookings:
        _push(MyBookingsScreen(profile: widget.profile));
      case _MenuAction.dashboard:
        openStaffDashboard(context, widget.profile);
      case _MenuAction.manageSalons:
        _push(ManageSalonsScreen(profile: widget.profile));
      case _MenuAction.admin:
        _push(AdminDashboardScreen(profile: widget.profile));
      case _MenuAction.users:
        _push(UsersScreen(profile: widget.profile));
      case _MenuAction.logout:
        signOut(context, confirm: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    return Scaffold(
      appBar: AppBar(
        title: const Text('Salons near you'),
        actions: [
          IconButton(
            tooltip: 'Ask Claude',
            icon: const Icon(Icons.auto_awesome, color: AppColors.gold),
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute<void>(builder: (_) => const ClaudeChatScreen()),
            ),
          ),
          IconButton(
            tooltip: 'Refresh location',
            icon: const Icon(Icons.my_location, color: AppColors.gold),
            onPressed: () {
              widget.onReloadProfile();
              _locateAndLoad();
            },
          ),
          _AccountMenu(profile: widget.profile, onSelected: _onMenu),
          const SizedBox(width: AppSpacing.xs),
        ],
      ),
      body: SafeArea(
        child: _loading
            ? const Center(
                child: CircularProgressIndicator(color: AppColors.gold),
              )
            : _loadError != null && _salons.isEmpty
            ? _ErrorView(message: _loadError!, onRetry: _loadSalons)
            : _buildList(now),
      ),
    );
  }

  Widget _buildList(DateTime now) {
    final list = _visible(now);
    return Column(
      children: [
        if (_usingDemoLocation)
          Container(
            width: double.infinity,
            color: AppColors.warning.withValues(alpha: 0.15),
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.m,
              vertical: AppSpacing.s,
            ),
            child: Text(
              _locationNote,
              style: const TextStyle(color: AppColors.warning, fontSize: 12.5),
            ),
          ),
        if (widget.profile.isShopkeeper &&
            !_salons.any((s) => s.ownerId == widget.profile.id))
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.m,
              AppSpacing.s,
              AppSpacing.m,
              0,
            ),
            child: _SetUpSalonCard(
              onTap: () => _push(ManageSalonsScreen(profile: widget.profile)),
            ),
          ),
        if (_myToken != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.m,
              AppSpacing.s,
              AppSpacing.m,
              0,
            ),
            child: MyTokenCard(
              token: _myToken!,
              now: now,
              showSalon: true,
              onTap: () {
                final salon = _salons
                    .where((s) => s.id == _myToken!.salonId)
                    .firstOrNull;
                if (salon != null) {
                  _push(SalonDetailPage(salon: salon, profile: widget.profile));
                }
              },
            ),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.m,
            AppSpacing.s,
            AppSpacing.m,
            AppSpacing.s,
          ),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _searchController,
                  onChanged: (v) => setState(() => _query = v),
                  decoration: const InputDecoration(
                    hintText: 'Search salon, parlour or service (e.g. facial)',
                    prefixIcon: Icon(Icons.search_rounded),
                    contentPadding: EdgeInsets.zero,
                  ),
                ),
              ),
              const SizedBox(width: AppSpacing.s),
              _FilterButton(count: _filters.activeCount, onTap: _openFilters),
            ],
          ),
        ),
        SizedBox(
          height: 42,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.m),
            children: _quickPills(),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.m,
            vertical: AppSpacing.s,
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  'Showing ${list.length} result${list.length == 1 ? '' : 's'}'
                  '${_filtersActive || _query.isNotEmpty ? ' of ${_salons.length}' : ' near you'}',
                  style: const TextStyle(
                    color: AppColors.textSecondary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              Text(
                'UPDATED ${fmtDateTime(_updatedAt)}',
                style: AppText.eyebrow,
              ),
            ],
          ),
        ),
        Expanded(
          child: RefreshIndicator(
            color: AppColors.gold,
            backgroundColor: AppColors.surface,
            onRefresh: _loadSalons,
            child: list.isEmpty
                ? ListView(
                    children: [
                      const SizedBox(height: 120),
                      Center(
                        child: Text(
                          _salons.isEmpty
                              ? 'No salons have been added yet.'
                              : 'No salons match your search or filters.',
                          style: const TextStyle(
                            color: AppColors.textSecondary,
                          ),
                        ),
                      ),
                      if (_salons.isNotEmpty &&
                          (_filtersActive || _query.isNotEmpty))
                        Center(
                          child: TextButton(
                            onPressed: () {
                              _searchController.clear();
                              _query = '';
                              _clearFilters();
                            },
                            child: const Text('Clear filters'),
                          ),
                        ),
                    ],
                  )
                : ListView.separated(
                    padding: const EdgeInsets.fromLTRB(
                      AppSpacing.m,
                      0,
                      AppSpacing.m,
                      AppSpacing.l,
                    ),
                    itemCount: list.length,
                    separatorBuilder: (_, _) =>
                        const SizedBox(height: AppSpacing.s + 4),
                    itemBuilder: (_, i) => SalonCard(
                      salon: list[i],
                      now: now,
                      taken: _taken[list[i].id] ?? const {},
                      onTap: () => _push(
                        SalonDetailPage(
                          salon: list[i],
                          profile: widget.profile,
                        ),
                      ),
                    ),
                  ),
          ),
        ),
      ],
    );
  }

  /// The row under the search bar: toggles for the common filters plus
  /// dropdown-style pills that open the full sheet, like the design.
  List<Widget> _quickPills() {
    final f = _filters;
    void toggle(Feature x) => setState(() => _filters = f.toggleFeature(x));
    final live = f.features.contains(Feature.liveChair);
    return [
      _pill(
        label: 'Live',
        icon: Icons.sensors_rounded,
        selected: live,
        onTap: () => toggle(Feature.liveChair),
        onClear: live ? () => toggle(Feature.liveChair) : null,
      ),
      _pill(
        label: f.sort.label,
        icon: Icons.swap_vert_rounded,
        selected: f.sort != SortBy.nearest,
        dropdown: true,
        onTap: _openFilters,
      ),
      _pill(
        label: f.maxKm == null ? 'Distance' : fmtKm(f.maxKm!),
        icon: Icons.near_me_rounded,
        selected: f.maxKm != null,
        dropdown: true,
        onTap: _openFilters,
      ),
      _pill(
        label: f.minRating == null ? 'Rating' : fmtRating(f.minRating!),
        icon: Icons.star_rounded,
        selected: f.minRating != null,
        dropdown: true,
        onTap: _openFilters,
      ),
      _pill(
        label: f.shopType == ShopType.any ? 'Shop type' : f.shopType.label,
        icon: Icons.storefront_rounded,
        selected: f.shopType != ShopType.any,
        dropdown: true,
        onTap: _openFilters,
      ),
      _pill(
        label: 'Open now',
        icon: Icons.schedule_rounded,
        selected: f.features.contains(Feature.openNow),
        onTap: () => toggle(Feature.openNow),
      ),
      _pill(
        label: 'Wait < 15 min',
        icon: Icons.timer_outlined,
        selected: f.features.contains(Feature.lowWait),
        onTap: () => toggle(Feature.lowWait),
      ),
      if (_filtersActive)
        Padding(
          padding: const EdgeInsets.only(right: AppSpacing.s),
          child: ActionChip(
            avatar: const Icon(
              Icons.close_rounded,
              size: 16,
              color: AppColors.textSecondary,
            ),
            label: const Text('Clear all'),
            labelStyle: const TextStyle(
              color: AppColors.textSecondary,
              fontWeight: FontWeight.w600,
            ),
            onPressed: _clearFilters,
          ),
        ),
    ];
  }

  Widget _pill({
    required String label,
    required IconData icon,
    required bool selected,
    required VoidCallback onTap,
    bool dropdown = false,
    VoidCallback? onClear,
  }) {
    final fg = selected ? AppColors.onGold : AppColors.textPrimary;
    return Padding(
      padding: const EdgeInsets.only(right: AppSpacing.s),
      child: ChoiceChip(
        avatar: Icon(
          icon,
          size: 16,
          color: selected ? AppColors.onGold : AppColors.textSecondary,
        ),
        label: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(label),
            if (dropdown)
              Icon(Icons.arrow_drop_down_rounded, size: 18, color: fg),
            if (onClear != null) ...[
              const SizedBox(width: 4),
              GestureDetector(
                onTap: onClear,
                child: Icon(Icons.close_rounded, size: 15, color: fg),
              ),
            ],
          ],
        ),
        selected: selected,
        showCheckmark: false,
        labelStyle: TextStyle(color: fg, fontWeight: FontWeight.w600),
        side: BorderSide(
          color: selected ? Colors.transparent : AppColors.divider,
        ),
        onSelected: (_) => onTap(),
      ),
    );
  }
}

// ------------------------------- Account menu --------------------------------

class _AccountMenu extends StatelessWidget {
  const _AccountMenu({required this.profile, required this.onSelected});

  final Profile profile;
  final ValueChanged<_MenuAction> onSelected;

  @override
  Widget build(BuildContext context) {
    final initial = profile.displayName.isEmpty
        ? '?'
        : profile.displayName.characters.first.toUpperCase();
    return PopupMenuButton<_MenuAction>(
      tooltip: 'Account',
      color: AppColors.surface,
      onSelected: onSelected,
      itemBuilder: (_) => [
        PopupMenuItem(
          enabled: false,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                profile.displayName,
                style: const TextStyle(
                  color: AppColors.textPrimary,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 4),
              RoleBadge(role: profile.role),
            ],
          ),
        ),
        const PopupMenuDivider(),
        if (profile.isGuest)
          const PopupMenuItem(
            value: _MenuAction.signIn,
            child: ListTile(
              leading: Icon(Icons.login_rounded, color: AppColors.gold),
              title: Text('Sign in or create account'),
              subtitle: Text(
                'To book, see your bookings or manage a salon',
                style: TextStyle(fontSize: 12),
              ),
            ),
          ),
        if (!profile.isGuest)
          const PopupMenuItem(
            value: _MenuAction.bookings,
            child: ListTile(
              leading: Icon(Icons.event_note_rounded),
              title: Text('My bookings'),
            ),
          ),
        if (!profile.isGuest && profile.canRunSalons)
          const PopupMenuItem(
            value: _MenuAction.dashboard,
            child: ListTile(
              leading: Icon(Icons.dashboard_rounded, color: AppColors.gold),
              title: Text('Staff dashboard'),
            ),
          ),
        if (!profile.isGuest && profile.canManageSalons)
          PopupMenuItem(
            value: _MenuAction.manageSalons,
            child: ListTile(
              leading: const Icon(Icons.storefront_rounded),
              title: Text(profile.isAdmin ? 'Manage salons' : 'My salons'),
            ),
          ),
        if (!profile.isGuest && profile.isAdmin)
          const PopupMenuItem(
            value: _MenuAction.admin,
            child: ListTile(
              leading: Icon(Icons.insights_rounded, color: AppColors.gold),
              title: Text('Admin dashboard'),
            ),
          ),
        if (!profile.isGuest && profile.isAdmin)
          const PopupMenuItem(
            value: _MenuAction.users,
            child: ListTile(
              leading: Icon(Icons.admin_panel_settings_rounded),
              title: Text('Users & roles'),
            ),
          ),
        if (!profile.isGuest) ...[
          const PopupMenuDivider(),
          const PopupMenuItem(
            value: _MenuAction.logout,
            child: ListTile(
              leading: Icon(Icons.logout_rounded, color: AppColors.error),
              title: Text('Log out', style: TextStyle(color: AppColors.error)),
            ),
          ),
        ],
      ],
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.s),
        child: CircleAvatar(
          radius: 16,
          backgroundColor: AppColors.gold.withValues(alpha: 0.18),
          child: Text(
            initial,
            style: const TextStyle(
              color: AppColors.gold,
              fontWeight: FontWeight.w800,
            ),
          ),
        ),
      ),
    );
  }
}

/// Shown to a shopkeeper who has not added a salon yet.
class _SetUpSalonCard extends StatelessWidget {
  const _SetUpSalonCard({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Card(
    color: AppColors.gold.withValues(alpha: 0.10),
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(AppRadius.card),
      side: BorderSide(color: AppColors.gold.withValues(alpha: 0.35)),
    ),
    child: ListTile(
      onTap: onTap,
      leading: const Icon(Icons.add_business_rounded, color: AppColors.gold),
      title: const Text(
        'Set up your salon',
        style: TextStyle(fontWeight: FontWeight.w700),
      ),
      subtitle: const Text(
        'Add your salon, services and chairs so customers can find and '
        'book you.',
        style: TextStyle(color: AppColors.textSecondary, fontSize: 12.5),
      ),
      trailing: const Icon(Icons.chevron_right_rounded, color: AppColors.gold),
    ),
  );
}

class RoleBadge extends StatelessWidget {
  const RoleBadge({super.key, required this.role});

  final AppRole role;

  @override
  Widget build(BuildContext context) {
    final color = switch (role) {
      AppRole.admin => AppColors.error,
      AppRole.owner => AppColors.gold,
      AppRole.staff => AppColors.success,
      AppRole.customer => AppColors.info,
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(AppRadius.chip),
      ),
      child: Text(
        role.label,
        style: TextStyle(
          color: color,
          fontSize: 12,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

class _ErrorView extends StatelessWidget {
  const _ErrorView({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.l),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.cloud_off_rounded,
              color: AppColors.textSecondary,
              size: 40,
            ),
            const SizedBox(height: AppSpacing.m),
            Text(
              message,
              textAlign: TextAlign.center,
              style: const TextStyle(color: AppColors.textSecondary),
            ),
            const SizedBox(height: AppSpacing.m),
            ElevatedButton(onPressed: onRetry, child: const Text('Try again')),
          ],
        ),
      ),
    );
  }
}

// -------------------------------- Wait badge ---------------------------------

class WaitBadge extends StatelessWidget {
  const WaitBadge({super.key, required this.salon, required this.now});

  final Salon salon;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final wait = salon.waitMinutes(now);
    late final String text;
    late final Color color;
    if (wait == null) {
      text = 'Closed';
      color = AppColors.textSecondary;
    } else if (salon.allChairsOnBreak) {
      text = 'On break';
      color = AppColors.textSecondary;
    } else if (wait == 0) {
      text = 'No wait';
      color = AppColors.success;
    } else {
      text = '~$wait min wait';
      color = wait <= 10
          ? AppColors.success
          : (wait <= 25 ? AppColors.warning : AppColors.error);
    }
    return StatusPill(
      text: text,
      color: color,
      icon: Icons.hourglass_bottom_rounded,
    );
  }
}

// -------------------------------- Salon card ---------------------------------

class SalonCard extends StatelessWidget {
  const SalonCard({
    super.key,
    required this.salon,
    required this.now,
    required this.taken,
    required this.onTap,
  });

  final Salon salon;
  final DateTime now;
  final Set<DateTime> taken;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final open = salon.isOpen(now);
    final nextFree = salon
        .slotsToday(now, taken)
        .where((s) => !s.taken)
        .toList();
    final minPrice = salon.minPrice;
    return Card(
      child: InkWell(
        borderRadius: BorderRadius.circular(AppRadius.card),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.m),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  BrandMonogram(name: salon.name, size: 50),
                  const SizedBox(width: AppSpacing.s + 4),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          salon.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppText.display(18),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          salon.type.toUpperCase(),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppText.eyebrow,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: AppSpacing.s),
                  WaitBadge(salon: salon, now: now),
                ],
              ),
              const SizedBox(height: AppSpacing.s + 4),
              Wrap(
                spacing: AppSpacing.m,
                runSpacing: AppSpacing.xs,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.star_rounded,
                        size: 16,
                        color: AppColors.gold,
                      ),
                      const SizedBox(width: 3),
                      Text(
                        salon.reviews == 0
                            ? 'New'
                            : '${salon.rating} (${salon.reviews})',
                        style: const TextStyle(fontSize: 13),
                      ),
                    ],
                  ),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.near_me_rounded,
                        size: 15,
                        color: AppColors.textSecondary,
                      ),
                      const SizedBox(width: 3),
                      Text(
                        fmtDistance(salon.distance),
                        style: const TextStyle(fontSize: 13),
                      ),
                    ],
                  ),
                  if (minPrice != null)
                    Text(
                      'From ₹$minPrice',
                      style: const TextStyle(
                        fontSize: 13,
                        color: AppColors.blush,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                ],
              ),
              if (open && salon.chairs.isNotEmpty) ...[
                const SizedBox(height: AppSpacing.xs + 2),
                ChairSummary(salon: salon),
              ],
              Divider(height: AppSpacing.l, color: AppColors.divider),
              Text(
                salon.address,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: AppColors.textSecondary,
                  fontSize: 13,
                ),
              ),
              const SizedBox(height: AppSpacing.xs + 2),
              Row(
                children: [
                  Icon(
                    Icons.schedule,
                    size: 14,
                    color: open ? AppColors.success : AppColors.error,
                  ),
                  const SizedBox(width: 4),
                  Expanded(
                    child: Text(
                      open
                          ? 'Open until ${fmtMinutes(salon.closeMin)}'
                                '${nextFree.isNotEmpty ? ' • next free slot ${fmtDateTime(nextFree.first.start)}' : ' • no free slots today'}'
                          : 'Closed • opens ${fmtMinutes(salon.openMin)}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: AppColors.textSecondary,
                        fontSize: 12.5,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Square "tune" button beside the search bar with a badge showing how many
/// filters are on.
class _FilterButton extends StatelessWidget {
  const _FilterButton({required this.count, required this.onTap});

  final int count;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final active = count > 0;
    return Badge(
      isLabelVisible: active,
      label: Text('$count'),
      backgroundColor: AppColors.error,
      child: Material(
        color: active ? AppColors.gold : AppColors.card,
        borderRadius: BorderRadius.circular(AppRadius.button),
        child: InkWell(
          borderRadius: BorderRadius.circular(AppRadius.button),
          onTap: onTap,
          child: SizedBox(
            width: 48,
            height: 48,
            child: Icon(
              Icons.tune_rounded,
              color: active ? AppColors.onGold : AppColors.textPrimary,
            ),
          ),
        ),
      ),
    );
  }
}
