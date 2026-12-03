import 'dart:async';

import 'package:material_ui/material_ui.dart';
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
import '../reports/reports_screen.dart';
import 'chair_widgets.dart';
import 'salon_detail_page.dart';

enum SortBy { nearest, leastWait }

enum _MenuAction {
  signIn,
  bookings,
  reports,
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

  SortBy _sort = SortBy.nearest;
  bool _openNowOnly = false;
  bool _lowWaitOnly = false;
  bool _availableOnly = false;
  bool _savedOnly = false;
  String? _serviceCategory;
  String? _salonType;
  double _minimumRating = 0;
  double? _maximumDistanceKm;
  int? _maximumPrice;
  int _navigationIndex = 0;
  final Set<int> _savedSalonIds = {};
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

  bool get _filtersActive =>
      _openNowOnly ||
      _lowWaitOnly ||
      _availableOnly ||
      _savedOnly ||
      _serviceCategory != null ||
      _salonType != null ||
      _minimumRating > 0 ||
      _maximumDistanceKm != null ||
      _maximumPrice != null ||
      _sort != SortBy.nearest ||
      _query.trim().isNotEmpty;

  void _clearFilters() => setState(() {
    _openNowOnly = false;
    _lowWaitOnly = false;
    _availableOnly = false;
    _savedOnly = false;
    _serviceCategory = null;
    _salonType = null;
    _minimumRating = 0;
    _maximumDistanceKm = null;
    _maximumPrice = null;
    _sort = SortBy.nearest;
    _navigationIndex = 0;
    _query = '';
    _searchController.clear();
  });

  List<Salon> _visible(DateTime now) {
    final q = _query.trim().toLowerCase();
    final list = _salons.where((s) {
      if (_savedOnly && !_savedSalonIds.contains(s.id)) return false;
      if (_openNowOnly && !s.isOpen(now)) return false;
      if (_lowWaitOnly) {
        final w = _walkInWait(s, now);
        if (w == null || w >= 15) return false;
      }
      if (_availableOnly && s.freeChairs == 0) return false;
      if (_serviceCategory != null &&
          !s.services.any(
            (service) =>
                service.category.toLowerCase() ==
                _serviceCategory!.toLowerCase(),
          )) {
        return false;
      }
      if (_salonType != null &&
          s.type.toLowerCase() != _salonType!.toLowerCase()) {
        return false;
      }
      if (_minimumRating > 0 && (s.reviews == 0 || s.rating < _minimumRating)) {
        return false;
      }
      if (_maximumDistanceKm != null &&
          s.distance > _maximumDistanceKm! * 1000) {
        return false;
      }
      final minPrice = s.minPrice;
      if (_maximumPrice != null &&
          (minPrice == null || minPrice > _maximumPrice!)) {
        return false;
      }
      if (q.isNotEmpty) {
        final inServices = s.services.any(
          (e) => e.name.toLowerCase().contains(q),
        );
        if (!s.name.toLowerCase().contains(q) &&
            !s.type.toLowerCase().contains(q) &&
            !inServices) {
          return false;
        }
      }
      return true;
    }).toList();

    if (_sort == SortBy.nearest) {
      list.sort((a, b) => a.distance.compareTo(b.distance));
    } else {
      list.sort((a, b) {
        final wa = _walkInWait(a, now) ?? 9999;
        final wb = _walkInWait(b, now) ?? 9999;
        final c = wa.compareTo(wb);
        return c != 0 ? c : a.distance.compareTo(b.distance);
      });
    }
    return list;
  }

  Future<void> _openFilterSheet() async {
    String? type = _salonType;
    String? category = _serviceCategory;
    var rating = _minimumRating;
    double? distance = _maximumDistanceKm;
    int? price = _maximumPrice;
    var available = _availableOnly;
    var openNow = _openNowOnly;
    var lowWait = _lowWaitOnly;

    final types =
        _salons
            .map((salon) => salon.type.trim())
            .where((value) => value.isNotEmpty)
            .toSet()
            .toList()
          ..sort();
    final categories =
        _salons
            .expand(
              (salon) => salon.services.map((service) => service.category),
            )
            .map((value) => value.trim())
            .where((value) => value.isNotEmpty)
            .toSet()
            .toList()
          ..sort();

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (context) => StatefulBuilder(
        builder: (context, setSheetState) => ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * 0.86,
          ),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
            children: [
              Row(
                children: [
                  Expanded(child: Text('Filters', style: AppText.display(23))),
                  TextButton(
                    onPressed: () => setSheetState(() {
                      type = null;
                      category = null;
                      rating = 0;
                      distance = null;
                      price = null;
                      available = false;
                      openNow = false;
                      lowWait = false;
                    }),
                    child: const Text('Reset'),
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.m),
              _FilterSection(
                title: 'Salon type',
                children: [
                  _filterChoice(
                    'Any',
                    type == null,
                    () => setSheetState(() => type = null),
                  ),
                  for (final option in types)
                    _filterChoice(
                      option,
                      type == option,
                      () => setSheetState(() => type = option),
                    ),
                ],
              ),
              if (categories.isNotEmpty) ...[
                const SizedBox(height: AppSpacing.m),
                _FilterSection(
                  title: 'Service',
                  children: [
                    _filterChoice(
                      'Any',
                      category == null,
                      () => setSheetState(() => category = null),
                    ),
                    for (final option in categories)
                      _filterChoice(
                        option,
                        category == option,
                        () => setSheetState(() => category = option),
                      ),
                  ],
                ),
              ],
              const SizedBox(height: AppSpacing.m),
              _FilterSection(
                title: 'Rating',
                children: [
                  for (final option in <double>[0, 3.5, 4, 4.5])
                    _filterChoice(
                      option == 0 ? 'Any' : '${option.toStringAsFixed(1)}+',
                      rating == option,
                      () => setSheetState(() => rating = option),
                    ),
                ],
              ),
              const SizedBox(height: AppSpacing.m),
              _FilterSection(
                title: 'Distance',
                children: [
                  for (final option in <double?>[null, 1, 3, 5, 10])
                    _filterChoice(
                      option == null ? 'Any' : 'Under ${option.toInt()} km',
                      distance == option,
                      () => setSheetState(() => distance = option),
                    ),
                ],
              ),
              const SizedBox(height: AppSpacing.m),
              _FilterSection(
                title: 'Starting price',
                children: [
                  for (final option in <int?>[null, 199, 399, 699, 999])
                    _filterChoice(
                      option == null ? 'Any' : 'Up to ₹$option',
                      price == option,
                      () => setSheetState(() => price = option),
                    ),
                ],
              ),
              const SizedBox(height: AppSpacing.s),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Open now'),
                value: openNow,
                onChanged: (value) => setSheetState(() => openNow = value),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Wait under 15 minutes'),
                value: lowWait,
                onChanged: (value) => setSheetState(() => lowWait = value),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Has a free chair'),
                value: available,
                onChanged: (value) => setSheetState(() => available = value),
              ),
              const SizedBox(height: AppSpacing.s),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  onPressed: () {
                    setState(() {
                      _salonType = type;
                      _serviceCategory = category;
                      _minimumRating = rating;
                      _maximumDistanceKm = distance;
                      _maximumPrice = price;
                      _availableOnly = available;
                      _openNowOnly = openNow;
                      _lowWaitOnly = lowWait;
                    });
                    Navigator.pop(context);
                  },
                  child: const Text('Show salons'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _filterChoice(String label, bool selected, VoidCallback onTap) =>
      ChoiceChip(
        label: Text(label),
        selected: selected,
        showCheckmark: false,
        onSelected: (_) => onTap(),
      );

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
      case _MenuAction.reports:
        _push(ReportsScreen(profile: widget.profile));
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

  void _onNavigationSelected(int index) {
    if (index == 0) {
      setState(() {
        _savedOnly = false;
        _navigationIndex = 0;
      });
    } else if (index == 1) {
      setState(() => _navigationIndex = 0);
      if (widget.profile.isGuest) {
        showSignIn(context);
      } else {
        _onMenu(_MenuAction.bookings);
      }
    } else if (index == 2) {
      setState(() {
        _savedOnly = true;
        _navigationIndex = 2;
      });
    } else {
      setState(() => _navigationIndex = 0);
      _showAccountSheet();
    }
  }

  void _showAccountSheet() {
    showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      builder: (context) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 16),
          children: [
            ListTile(
              leading: CircleAvatar(
                backgroundColor: AppColors.blush,
                foregroundColor: AppColors.goldDeep,
                child: Text(
                  widget.profile.displayName.isEmpty
                      ? '?'
                      : widget.profile.displayName.characters.first
                            .toUpperCase(),
                ),
              ),
              title: Text(widget.profile.displayName),
              subtitle: RoleBadge(role: widget.profile.role),
            ),
            const Divider(),
            if (widget.profile.isGuest)
              ListTile(
                leading: const Icon(Icons.login_rounded),
                title: const Text('Sign in or create account'),
                onTap: () {
                  Navigator.pop(context);
                  showSignIn(this.context);
                },
              ),
            if (!widget.profile.isGuest)
              ListTile(
                leading: const Icon(Icons.event_note_rounded),
                title: const Text('My bookings'),
                onTap: () {
                  Navigator.pop(context);
                  _onMenu(_MenuAction.bookings);
                },
              ),
            if (!widget.profile.isGuest)
              ListTile(
                leading: const Icon(Icons.support_agent_rounded),
                title: const Text('Help & reports'),
                onTap: () {
                  Navigator.pop(context);
                  _onMenu(_MenuAction.reports);
                },
              ),
            if (!widget.profile.isGuest && widget.profile.canRunSalons)
              ListTile(
                leading: const Icon(Icons.dashboard_rounded),
                title: const Text('Staff dashboard'),
                onTap: () {
                  Navigator.pop(context);
                  _onMenu(_MenuAction.dashboard);
                },
              ),
            if (!widget.profile.isGuest && widget.profile.canManageSalons)
              ListTile(
                leading: const Icon(Icons.storefront_rounded),
                title: Text(
                  widget.profile.isAdmin ? 'Manage salons' : 'My salons',
                ),
                onTap: () {
                  Navigator.pop(context);
                  _onMenu(_MenuAction.manageSalons);
                },
              ),
            if (!widget.profile.isGuest && widget.profile.isAdmin)
              ListTile(
                leading: const Icon(Icons.insights_rounded),
                title: const Text('Admin dashboard'),
                onTap: () {
                  Navigator.pop(context);
                  _onMenu(_MenuAction.admin);
                },
              ),
            if (!widget.profile.isGuest && widget.profile.isAdmin)
              ListTile(
                leading: const Icon(Icons.admin_panel_settings_rounded),
                title: const Text('Users & roles'),
                onTap: () {
                  Navigator.pop(context);
                  _onMenu(_MenuAction.users);
                },
              ),
            if (!widget.profile.isGuest)
              ListTile(
                leading: const Icon(Icons.logout_rounded),
                title: const Text('Log out'),
                onTap: () {
                  Navigator.pop(context);
                  _onMenu(_MenuAction.logout);
                },
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    return Scaffold(
      appBar: AppBar(
        toolbarHeight: 68,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('Salons near you', style: AppText.display(20)),
            const Text(
              'Your next great look is nearby',
              style: TextStyle(
                color: AppColors.textSecondary,
                fontSize: 11,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ),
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
      bottomNavigationBar: NavigationBar(
        selectedIndex: _navigationIndex,
        onDestinationSelected: _onNavigationSelected,
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.explore_outlined),
            selectedIcon: Icon(Icons.explore_rounded),
            label: 'Explore',
          ),
          NavigationDestination(
            icon: Icon(Icons.calendar_month_outlined),
            selectedIcon: Icon(Icons.calendar_month_rounded),
            label: 'Bookings',
          ),
          NavigationDestination(
            icon: Icon(Icons.favorite_border_rounded),
            selectedIcon: Icon(Icons.favorite_rounded),
            label: 'Saved',
          ),
          NavigationDestination(
            icon: Icon(Icons.person_outline_rounded),
            selectedIcon: Icon(Icons.person_rounded),
            label: 'Profile',
          ),
        ],
      ),
    );
  }

  Widget _buildList(DateTime now) {
    final list = _visible(now);
    final serviceCategories =
        _salons
            .expand(
              (salon) => salon.services.map((service) => service.category),
            )
            .map((category) => category.trim())
            .where((category) => category.isNotEmpty)
            .toSet()
            .toList()
          ..sort();
    return RefreshIndicator(
      color: AppColors.gold,
      backgroundColor: AppColors.surface,
      onRefresh: _loadSalons,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.m,
          AppSpacing.s,
          AppSpacing.m,
          AppSpacing.l,
        ),
        children: [
          if (_usingDemoLocation)
            Container(
              width: double.infinity,
              margin: const EdgeInsets.only(bottom: AppSpacing.s),
              padding: const EdgeInsets.all(AppSpacing.s + 2),
              decoration: BoxDecoration(
                color: AppColors.warning.withValues(alpha: 0.09),
                borderRadius: BorderRadius.circular(AppRadius.button),
                border: Border.all(
                  color: AppColors.warning.withValues(alpha: 0.2),
                ),
              ),
              child: Row(
                children: [
                  const Icon(
                    Icons.location_searching_rounded,
                    size: 17,
                    color: AppColors.warning,
                  ),
                  const SizedBox(width: AppSpacing.s),
                  Expanded(
                    child: Text(
                      _locationNote,
                      style: const TextStyle(
                        color: AppColors.textSecondary,
                        fontSize: 12,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          if (widget.profile.isShopkeeper &&
              !_salons.any((s) => s.ownerId == widget.profile.id))
            Container(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.m,
                AppSpacing.s,
                AppSpacing.m,
                0,
              ),
              margin: const EdgeInsets.only(bottom: AppSpacing.s),
              child: _SetUpSalonCard(
                onTap: () => _push(ManageSalonsScreen(profile: widget.profile)),
              ),
            ),
          if (_myToken != null)
            Container(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.m,
                AppSpacing.s,
                AppSpacing.m,
                0,
              ),
              margin: const EdgeInsets.only(bottom: AppSpacing.s),
              child: MyTokenCard(
                token: _myToken!,
                now: now,
                showSalon: true,
                onTap: () {
                  final salon = _salons
                      .where((s) => s.id == _myToken!.salonId)
                      .firstOrNull;
                  if (salon != null) {
                    _push(
                      SalonDetailPage(salon: salon, profile: widget.profile),
                    );
                  }
                },
              ),
            ),
          Container(
            margin: const EdgeInsets.only(bottom: AppSpacing.m),
            padding: const EdgeInsets.all(AppSpacing.m),
            decoration: BoxDecoration(
              gradient: AppColors.heroGradient,
              borderRadius: BorderRadius.circular(AppRadius.card + 2),
              border: Border.all(color: AppColors.gold.withValues(alpha: 0.14)),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'A LITTLE SELF-CARE, CLOSE BY',
                        style: AppText.eyebrow,
                      ),
                      const SizedBox(height: AppSpacing.s),
                      Text(
                        'Find your\nnext fresh look.',
                        style: AppText.display(25),
                      ),
                      const SizedBox(height: AppSpacing.s),
                      const Text(
                        'Compare nearby salons, live wait times and prices.',
                        style: AppText.muted,
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: AppSpacing.s),
                Container(
                  width: 58,
                  height: 58,
                  decoration: BoxDecoration(
                    color: AppColors.gold.withValues(alpha: 0.1),
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(
                    Icons.content_cut_rounded,
                    size: 30,
                    color: AppColors.gold,
                  ),
                ),
              ],
            ),
          ),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _searchController,
                  onChanged: (value) => setState(() => _query = value),
                  decoration: InputDecoration(
                    hintText: 'Search salons or services',
                    prefixIcon: const Icon(Icons.search_rounded),
                    suffixIcon: _query.isEmpty
                        ? null
                        : IconButton(
                            tooltip: 'Clear search',
                            icon: const Icon(Icons.close_rounded),
                            onPressed: () {
                              _searchController.clear();
                              setState(() => _query = '');
                            },
                          ),
                  ),
                ),
              ),
              const SizedBox(width: AppSpacing.s),
              Stack(
                clipBehavior: Clip.none,
                children: [
                  IconButton.filled(
                    tooltip: 'Filter salons',
                    style: IconButton.styleFrom(
                      backgroundColor: AppColors.gold,
                      foregroundColor: AppColors.onGold,
                      minimumSize: const Size(52, 52),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(AppRadius.button),
                      ),
                    ),
                    onPressed: _openFilterSheet,
                    icon: const Icon(Icons.tune_rounded),
                  ),
                  if (_filtersActive)
                    Positioned(
                      right: 3,
                      top: 3,
                      child: Container(
                        width: 10,
                        height: 10,
                        decoration: BoxDecoration(
                          color: AppColors.success,
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: AppColors.surface,
                            width: 2,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ),
          if (serviceCategories.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.m),
            Row(
              children: [
                Expanded(
                  child: Text('Explore by service', style: AppText.display(17)),
                ),
                if (_serviceCategory != null)
                  TextButton(
                    onPressed: () => setState(() => _serviceCategory = null),
                    child: const Text('Clear'),
                  ),
              ],
            ),
            const SizedBox(height: AppSpacing.xs),
            SizedBox(
              height: 44,
              child: ListView(
                scrollDirection: Axis.horizontal,
                children: [
                  _chip(
                    'All',
                    Icons.grid_view_rounded,
                    _serviceCategory == null,
                    () => setState(() => _serviceCategory = null),
                  ),
                  for (final category in serviceCategories)
                    _chip(
                      category,
                      _categoryIcon(category),
                      _serviceCategory == category,
                      () => setState(() {
                        _serviceCategory = _serviceCategory == category
                            ? null
                            : category;
                      }),
                    ),
                ],
              ),
            ),
          ],
          const SizedBox(height: AppSpacing.m),
          Row(
            children: [
              Expanded(
                child: Text(
                  _savedOnly ? 'Your saved salons' : 'Salons near you',
                  style: AppText.display(20),
                ),
              ),
              Text(
                '${list.length} found',
                style: const TextStyle(
                  color: AppColors.textSecondary,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.s),
          SizedBox(
            height: 40,
            child: ListView(
              scrollDirection: Axis.horizontal,
              children: [
                _chip(
                  'Nearest',
                  Icons.near_me_rounded,
                  _sort == SortBy.nearest,
                  () => setState(() => _sort = SortBy.nearest),
                ),
                _chip(
                  'Least wait',
                  Icons.hourglass_bottom_rounded,
                  _sort == SortBy.leastWait,
                  () => setState(() => _sort = SortBy.leastWait),
                ),
                _chip(
                  'Open now',
                  Icons.storefront_rounded,
                  _openNowOnly,
                  () => setState(() => _openNowOnly = !_openNowOnly),
                ),
                _chip(
                  'Wait under 15 min',
                  Icons.timer_outlined,
                  _lowWaitOnly,
                  () => setState(() => _lowWaitOnly = !_lowWaitOnly),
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
                      label: const Text('Clear'),
                      labelStyle: const TextStyle(
                        color: AppColors.textSecondary,
                        fontWeight: FontWeight.w600,
                      ),
                      onPressed: _clearFilters,
                    ),
                  ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: AppSpacing.s),
            child: Text(
              'Updated ${fmtDateTime(_updatedAt)}',
              style: AppText.muted,
            ),
          ),
          if (list.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: AppSpacing.xl),
              child: Column(
                children: [
                  Icon(
                    _savedOnly
                        ? Icons.favorite_border_rounded
                        : Icons.search_off_rounded,
                    size: 42,
                    color: AppColors.textSecondary,
                  ),
                  const SizedBox(height: AppSpacing.s),
                  Text(
                    _savedOnly
                        ? 'No saved salons yet'
                        : _salons.isEmpty
                        ? 'No salons have been added yet.'
                        : 'No salons match these filters.',
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: AppColors.textSecondary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  if (_filtersActive)
                    TextButton(
                      onPressed: _clearFilters,
                      child: const Text('Clear filters'),
                    ),
                ],
              ),
            )
          else
            for (final salon in list)
              Padding(
                padding: const EdgeInsets.only(bottom: AppSpacing.s + 4),
                child: SalonCard(
                  salon: salon,
                  now: now,
                  taken: _taken[salon.id] ?? const {},
                  isFavorite: _savedSalonIds.contains(salon.id),
                  onFavorite: () => setState(() {
                    if (!_savedSalonIds.add(salon.id)) {
                      _savedSalonIds.remove(salon.id);
                    }
                  }),
                  onTap: () => _push(
                    SalonDetailPage(salon: salon, profile: widget.profile),
                  ),
                ),
              ),
        ],
      ),
    );
  }

  IconData _categoryIcon(String category) {
    final value = category.toLowerCase();
    if (value.contains('hair') || value.contains('cut')) {
      return Icons.content_cut_rounded;
    }
    if (value.contains('beard') || value.contains('shave')) {
      return Icons.face_3_rounded;
    }
    if (value.contains('nail')) return Icons.back_hand_rounded;
    if (value.contains('facial') || value.contains('skin')) {
      return Icons.spa_outlined;
    }
    return Icons.auto_awesome_rounded;
  }

  Widget _chip(String label, IconData icon, bool selected, VoidCallback onTap) {
    return Padding(
      padding: const EdgeInsets.only(right: AppSpacing.s),
      child: ChoiceChip(
        avatar: Icon(
          icon,
          size: 16,
          color: selected ? AppColors.onGold : AppColors.textSecondary,
        ),
        label: Text(label),
        selected: selected,
        showCheckmark: false,
        labelStyle: TextStyle(
          color: selected ? AppColors.onGold : AppColors.textPrimary,
          fontWeight: FontWeight.w600,
        ),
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
        if (!profile.isGuest)
          const PopupMenuItem(
            value: _MenuAction.reports,
            child: ListTile(
              leading: Icon(Icons.support_agent_rounded),
              title: Text('Help & reports'),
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

class _FilterSection extends StatelessWidget {
  const _FilterSection({required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(title, style: AppText.display(15)),
      const SizedBox(height: AppSpacing.s),
      Wrap(
        spacing: AppSpacing.s,
        runSpacing: AppSpacing.xs,
        children: children,
      ),
    ],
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
    this.isFavorite = false,
    this.onFavorite,
  });

  final Salon salon;
  final DateTime now;
  final Set<DateTime> taken;
  final VoidCallback onTap;
  final bool isFavorite;
  final VoidCallback? onFavorite;

  @override
  Widget build(BuildContext context) {
    final open = salon.isOpen(now);
    final heroColors = [
      const Color(0xFF8F2740),
      const Color(0xFFB63F56),
      const Color(0xFF71344C),
      const Color(0xFF9F3648),
    ];
    final heroColor = heroColors[salon.id.abs() % heroColors.length];
    final nextFree = salon
        .slotsToday(now, taken)
        .where((s) => !s.taken)
        .toList();
    final minPrice = salon.minPrice;
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        borderRadius: BorderRadius.circular(AppRadius.card),
        onTap: onTap,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              height: 142,
              width: double.infinity,
              child: Stack(
                clipBehavior: Clip.hardEdge,
                children: [
                  Positioned.fill(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [heroColor, AppColors.goldDeep],
                        ),
                      ),
                    ),
                  ),
                  Positioned(
                    right: -24,
                    top: -54,
                    child: Container(
                      width: 176,
                      height: 176,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: Colors.white.withValues(alpha: 0.14),
                          width: 24,
                        ),
                      ),
                    ),
                  ),
                  Positioned(
                    right: 24,
                    bottom: 8,
                    child: Transform.rotate(
                      angle: -0.3,
                      child: Icon(
                        Icons.content_cut_rounded,
                        size: 90,
                        color: Colors.white.withValues(alpha: 0.2),
                      ),
                    ),
                  ),
                  Positioned(
                    left: AppSpacing.m,
                    top: AppSpacing.m,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.94),
                        borderRadius: BorderRadius.circular(AppRadius.chip),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            open ? Icons.circle : Icons.schedule_rounded,
                            size: 9,
                            color: open
                                ? AppColors.success
                                : AppColors.textSecondary,
                          ),
                          const SizedBox(width: 6),
                          Text(
                            open ? 'OPEN NOW' : 'CLOSED',
                            style: TextStyle(
                              color: open
                                  ? AppColors.success
                                  : AppColors.textSecondary,
                              fontSize: 10,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 0.6,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  Positioned(
                    right: AppSpacing.s,
                    top: AppSpacing.s,
                    child: IconButton(
                      tooltip: isFavorite
                          ? 'Remove from saved salons'
                          : 'Save salon',
                      onPressed: onFavorite,
                      style: IconButton.styleFrom(
                        backgroundColor: Colors.white.withValues(alpha: 0.95),
                        foregroundColor: isFavorite
                            ? AppColors.gold
                            : AppColors.textPrimary,
                        minimumSize: const Size(40, 40),
                      ),
                      icon: Icon(
                        isFavorite
                            ? Icons.favorite_rounded
                            : Icons.favorite_border_rounded,
                        size: 20,
                      ),
                    ),
                  ),
                  Positioned(
                    left: AppSpacing.m,
                    right: 80,
                    bottom: AppSpacing.m,
                    child: Text(
                      salon.type.toUpperCase(),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w800,
                        fontSize: 12,
                        letterSpacing: 1.2,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.m,
                AppSpacing.m,
                AppSpacing.m,
                AppSpacing.s + 2,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          salon.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppText.display(18),
                        ),
                      ),
                      const SizedBox(width: AppSpacing.s),
                      WaitBadge(salon: salon, now: now),
                    ],
                  ),
                  const SizedBox(height: AppSpacing.s),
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
                            size: 17,
                            color: AppColors.warning,
                          ),
                          const SizedBox(width: 3),
                          Text(
                            salon.reviews == 0
                                ? 'New'
                                : '${salon.rating} (${salon.reviews})',
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                            ),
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
                            color: AppColors.goldDeep,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                    ],
                  ),
                  if (open && salon.chairs.isNotEmpty) ...[
                    const SizedBox(height: AppSpacing.s),
                    ChairSummary(salon: salon),
                  ],
                  Divider(height: AppSpacing.l, color: AppColors.divider),
                  Row(
                    children: [
                      const Icon(
                        Icons.location_on_outlined,
                        size: 16,
                        color: AppColors.textSecondary,
                      ),
                      const SizedBox(width: 5),
                      Expanded(
                        child: Text(
                          salon.address,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: AppColors.textSecondary,
                            fontSize: 13,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: AppSpacing.xs + 2),
                  Row(
                    children: [
                      Icon(
                        Icons.schedule_rounded,
                        size: 15,
                        color: open ? AppColors.success : AppColors.error,
                      ),
                      const SizedBox(width: 5),
                      Expanded(
                        child: Text(
                          open
                              ? 'Open until ${fmtMinutes(salon.closeMin)}'
                                    '${nextFree.isNotEmpty ? ' · next slot ${fmtDateTime(nextFree.first.start)}' : ' · no free slots today'}'
                              : 'Opens at ${fmtMinutes(salon.openMin)}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: AppColors.textSecondary,
                            fontSize: 12,
                          ),
                        ),
                      ),
                      const Icon(
                        Icons.chevron_right_rounded,
                        size: 19,
                        color: AppColors.gold,
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
