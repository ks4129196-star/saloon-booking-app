import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../auth/session_gate.dart' show showSignIn;
import '../bookings/booking_form_screen.dart';
import '../core/realtime.dart';
import '../core/salon_visuals.dart';
import '../core/theme.dart';
import '../data/salon_repository.dart';
import '../models/profile.dart';
import '../models/salon.dart';
import '../owner/salon_editor_screen.dart';
import '../owner/staff_dashboard_screen.dart';
import '../queue/queue_widgets.dart';
import 'chair_widgets.dart';
import 'salon_filters.dart' show ServiceTag;

/// A salon's page: photo gallery, details, the live queue and chairs,
/// services and prices, facilities, and a Book Appointment button.
class SalonDetailPage extends StatefulWidget {
  const SalonDetailPage({
    super.key,
    required this.salon,
    required this.profile,
  });

  final Salon salon;
  final Profile profile;

  @override
  State<SalonDetailPage> createState() => _SalonDetailPageState();
}

class _SalonDetailPageState extends State<SalonDetailPage> {
  final _repository = SalonRepository();
  final Set<Service> _selected = {};
  late Salon _salon = widget.salon;
  final _queueKey = GlobalKey();
  final _servicesKey = GlobalKey();
  final _gallery = PageController();
  int _photo = 0;

  Salon get s => _salon;

  bool get _canManage =>
      widget.profile.isAdmin ||
      (widget.profile.isOwner && s.ownerId == widget.profile.id);

  StreamSubscription<RealtimeEvent>? _live;
  Timer? _queueReload;
  late final Timer _clock;

  QueueView? _queue;
  QueueToken? _myToken; // the signed-in customer's token here, if any
  bool _joining = false;

  @override
  void initState() {
    super.initState();
    _loadQueue();
    _live = Realtime.instance.events.listen((event) {
      if (event.type == 'token:changed') {
        _scheduleQueueReload();
        return;
      }
      if (event.salonId != s.id) return;
      if (event.type == 'salon:changed' || event.type == 'salon:deleted') {
        _reloadSalon();
      }
      if (event.type == 'queue:changed' || event.type == 'salon:changed') {
        _scheduleQueueReload();
      }
    });
    // Keeps "expected wait" counting down between updates.
    _clock = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _live?.cancel();
    _queueReload?.cancel();
    _clock.cancel();
    _gallery.dispose();
    super.dispose();
  }

  void _scheduleQueueReload() {
    _queueReload?.cancel();
    _queueReload = Timer(const Duration(milliseconds: 300), _loadQueue);
  }

  Future<void> _loadQueue() async {
    try {
      final results = await Future.wait([
        _repository.fetchQueue(s.id),
        if (!widget.profile.isGuest) _repository.fetchMyToken(),
      ]);
      if (!mounted) return;
      final mine = results.length > 1 ? results[1] as QueueToken? : null;
      setState(() {
        _queue = results[0] as QueueView;
        _myToken = mine?.salonId == s.id ? mine : null;
      });
    } on RepositoryException {
      // The queue card stays as it was; the next update retries.
    }
  }

  Future<void> _reloadSalon() async {
    try {
      final fresh = await _repository.fetchSalon(s.id);
      fresh.distance = s.distance;
      if (!mounted) return;
      setState(() {
        _salon = fresh;
        _selected.removeWhere((e) => !fresh.services.contains(e));
        if (_photo >= fresh.images.length) _photo = 0;
      });
    } on RepositoryException {
      // Salon was deleted or is unreachable; go back to the list.
      if (mounted) Navigator.pop(context);
    }
  }

  Future<void> _joinQueue() async {
    if (widget.profile.isGuest) {
      await showSignIn(context);
      return;
    }
    final request = await showDialog<QueueRequest>(
      context: context,
      builder: (_) => JoinQueueDialog(
        salon: s,
        initialServices: _selected,
        initialName: widget.profile.fullName,
      ),
    );
    if (request == null || !mounted) return;
    setState(() => _joining = true);
    try {
      final token = await _repository.joinQueue(
        s.id,
        serviceIds: request.serviceIds,
        customerName: request.name.isEmpty ? null : request.name,
        customerPhone: request.phone.isEmpty ? null : request.phone,
      );
      if (!mounted) return;
      setState(() => _myToken = token);
      showAppMessage(
        context,
        'You are ${token.label} in the queue. We will update your wait live.',
      );
      _loadQueue();
    } on RepositoryException catch (error) {
      if (mounted) showAppMessage(context, error.message);
    } finally {
      if (mounted) setState(() => _joining = false);
    }
  }

  Future<void> _leaveQueue(QueueToken token) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Leave the queue?'),
        content: Text(
          'Token ${token.label} will be cancelled. You can take a new one later.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Stay'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Leave'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await _repository.tokenAction(token.id, 'cancel');
      if (!mounted) return;
      setState(() => _myToken = null);
      _loadQueue();
    } on RepositoryException catch (error) {
      if (mounted) showAppMessage(context, error.message);
    }
  }

  Future<void> _open(Uri uri) async {
    final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!ok && mounted) showAppMessage(context, 'Could not open this link');
  }

  void _share() {
    final price = s.minPrice;
    SharePlus.instance.share(
      ShareParams(
        subject: s.name,
        text:
            '${s.name} on BarberLive\n'
            '${s.reviews > 0 ? '★ ${s.rating} (${s.reviews} reviews)\n' : ''}'
            '${s.address}\n'
            '${price == null ? '' : 'From ₹$price · '}'
            'Open ${fmtMinutes(s.openMin)} – ${fmtMinutes(s.closeMin)}\n'
            'https://www.google.com/maps/search/?api=1&query=${s.lat},${s.lon}',
      ),
    );
  }

  void _scrollTo(GlobalKey key) {
    final ctx = key.currentContext;
    if (ctx != null) {
      Scrollable.ensureVisible(
        ctx,
        duration: const Duration(milliseconds: 350),
        curve: Curves.easeOutCubic,
      );
    }
  }

  /// Opens the appointment page (sign-in first for guests).
  Future<void> _book() async {
    if (widget.profile.isGuest) {
      await showSignIn(context);
      return;
    }
    final booked = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => BookingFormScreen(
          salon: s,
          services: s.services.where(_selected.contains).toList(),
          profile: widget.profile,
        ),
      ),
    );
    if (booked == true && mounted) setState(_selected.clear);
  }

  Future<void> _openEditor() async {
    await Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => SalonEditorScreen(profile: widget.profile, salon: s),
      ),
    );
    if (mounted) _reloadSalon();
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final total = _selected.fold(0, (a, e) => a + e.price);
    final bookable = s.services.isNotEmpty && s.chairs.isNotEmpty;
    return Scaffold(
      bottomNavigationBar: Container(
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.m + 4,
          AppSpacing.s + 4,
          AppSpacing.m + 4,
          AppSpacing.s + 4,
        ),
        decoration: const BoxDecoration(
          color: AppColors.surface,
          boxShadow: AppColors.cardShadow,
        ),
        child: SafeArea(
          top: false,
          child: SizedBox(
            height: 54,
            child: FilledButton(
              style: FilledButton.styleFrom(
                shape: const StadiumBorder(),
                textStyle: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                ),
              ),
              onPressed: widget.profile.isGuest || bookable ? _book : null,
              child: Text(
                widget.profile.isGuest
                    ? 'Sign in to Book'
                    : !bookable
                    ? 'Not taking bookings right now'
                    : _selected.isEmpty
                    ? 'Book Appointment'
                    : 'Book Appointment · ₹$total',
              ),
            ),
          ),
        ),
      ),
      body: RefreshIndicator(
        onRefresh: _reloadSalon,
        child: CustomScrollView(
          slivers: [
            _galleryBar(now),
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.m + 4,
                AppSpacing.m,
                AppSpacing.m + 4,
                AppSpacing.l,
              ),
              sliver: SliverList.list(
                children: [
                  Text(s.name, style: AppText.display(24)),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      Flexible(child: RatingRow(salon: s, size: 13.5)),
                      const SizedBox(width: AppSpacing.s),
                      Text(
                        '· ${s.category.label} · ${s.type}',
                        style: AppText.muted,
                      ),
                    ],
                  ),
                  const SizedBox(height: AppSpacing.m),
                  _infoRow(now),
                  const SizedBox(height: AppSpacing.m),
                  _liveBar(now),
                  for (final o in s.offers.where((o) => o.isLive(now))) ...[
                    const SizedBox(height: AppSpacing.s),
                    _offerCard(o),
                  ],
                  const SizedBox(height: AppSpacing.l - 4),
                  SectionHeader(
                    'Services',
                    action: s.services.isEmpty ? null : 'See All',
                    onAction: () => _scrollTo(_servicesKey),
                  ),
                  const SizedBox(height: AppSpacing.s),
                  _serviceIcons(),
                  const SizedBox(height: AppSpacing.l - 4),
                  _queueSection(now),
                  const SizedBox(height: AppSpacing.l - 4),
                  _priceList(),
                  if (s.amenities.isNotEmpty || s.highlights.isNotEmpty) ...[
                    const SizedBox(height: AppSpacing.l - 4),
                    const SectionHeader('Facilities'),
                    const SizedBox(height: AppSpacing.s),
                    _facilities(),
                  ],
                  const SizedBox(height: AppSpacing.l - 4),
                  const SectionHeader('Address & Contact'),
                  const SizedBox(height: AppSpacing.s),
                  _contact(),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _galleryBar(DateTime now) {
    final count = s.images.isEmpty ? 1 : s.images.length;
    Widget roundIcon(Widget child) => Padding(
      padding: const EdgeInsets.all(4),
      child: Material(
        color: Colors.white,
        shape: const CircleBorder(),
        elevation: 2,
        child: child,
      ),
    );
    return SliverAppBar(
      expandedHeight: 280,
      pinned: true,
      stretch: true,
      backgroundColor: AppColors.surface,
      foregroundColor: AppColors.textPrimary,
      leading: roundIcon(const BackButton()),
      actions: [
        if (_canManage) ...[
          roundIcon(
            IconButton(
              tooltip: 'Staff dashboard',
              icon: const Icon(Icons.dashboard_rounded, size: 20),
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute<void>(
                  builder: (_) =>
                      StaffDashboardScreen(salon: s, profile: widget.profile),
                ),
              ),
            ),
          ),
          roundIcon(
            IconButton(
              tooltip: 'Manage this salon',
              icon: const Icon(Icons.edit_rounded, size: 20),
              onPressed: _openEditor,
            ),
          ),
        ],
        FavoriteButton(salonId: s.id, onPhoto: true, size: 20),
        roundIcon(
          IconButton(
            tooltip: 'Share',
            icon: const Icon(Icons.ios_share_rounded, size: 20),
            onPressed: _share,
          ),
        ),
        const SizedBox(width: 6),
      ],
      flexibleSpace: FlexibleSpaceBar(
        collapseMode: CollapseMode.parallax,
        background: Stack(
          fit: StackFit.expand,
          children: [
            PageView.builder(
              controller: _gallery,
              itemCount: count,
              onPageChanged: (i) => setState(() => _photo = i),
              itemBuilder: (_, i) => GestureDetector(
                onTap: s.images.isEmpty ? null : () => _preview(i),
                child: SalonPhoto(salon: s, index: i, radius: 0, iconSize: 54),
              ),
            ),
            if (salonIsLive(s, now))
              const Positioned(left: 16, bottom: 16, child: LiveBadge()),
            if (count > 1)
              Positioned(
                right: 16,
                bottom: 16,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.black54,
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    '${_photo + 1}/$count',
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  /// Full-screen photo viewer with pinch to zoom.
  void _preview(int start) {
    Navigator.push(
      context,
      MaterialPageRoute<void>(
        fullscreenDialog: true,
        builder: (_) => Scaffold(
          backgroundColor: Colors.black,
          appBar: AppBar(
            backgroundColor: Colors.black,
            foregroundColor: Colors.white,
            title: Text(s.name),
          ),
          body: PageView.builder(
            controller: PageController(initialPage: start),
            itemCount: s.images.length,
            itemBuilder: (_, i) => InteractiveViewer(
              child: Center(
                child: Image.network(
                  s.images[i],
                  fit: BoxFit.contain,
                  errorBuilder: (_, _, _) => const Icon(
                    Icons.broken_image_outlined,
                    color: Colors.white54,
                    size: 48,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _infoRow(DateTime now) {
    final open = s.isOpen(now);
    final price = s.minPrice;
    Widget item(IconData icon, String top, [String? bottom, Color? color]) =>
        Expanded(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(icon, size: 18, color: color ?? AppColors.textPrimary),
              const SizedBox(width: 5),
              Flexible(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      top,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: color ?? AppColors.textPrimary,
                      ),
                    ),
                    if (bottom != null)
                      Text(
                        bottom,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 11,
                          color: AppColors.textSecondary,
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        );
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        item(Icons.location_on_outlined, fmtDistance(s.distance), 'away'),
        item(
          Icons.schedule_rounded,
          open ? 'Open Now' : 'Closed',
          '${fmtMinutes(s.openMin)} – ${fmtMinutes(s.closeMin)}',
          open ? AppColors.success : AppColors.error,
        ),
        item(
          Icons.sell_outlined,
          price == null ? 'No prices' : '₹$price',
          price == null ? null : 'onwards',
        ),
      ],
    );
  }

  Widget _liveBar(DateTime now) {
    final live = salonIsLive(s, now);
    final free = s.freeChairs;
    final wait = live ? s.waitMinutes(now) : null;
    final title = !s.isOpen(now)
        ? 'Closed now · opens ${fmtMinutes(s.openMin)}'
        : !live
        ? 'Chairs on break right now'
        : free > 0
        ? '$free ${free == 1 ? 'Chair' : 'Chairs'} Live Now'
        : 'All chairs busy · ~${wait ?? 0} min wait';
    return Material(
      color: live ? AppColors.tint : AppColors.cardHigh,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () => _scrollTo(_queueKey),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
          child: Row(
            children: [
              Icon(
                Icons.sensors_rounded,
                color: live ? AppColors.gold : AppColors.textSecondary,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  title,
                  style: TextStyle(
                    color: live ? AppColors.gold : AppColors.textSecondary,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              const Text(
                'View Live',
                style: TextStyle(
                  color: AppColors.gold,
                  fontWeight: FontWeight.w700,
                  decoration: TextDecoration.underline,
                  decorationColor: AppColors.gold,
                ),
              ),
              const Icon(
                Icons.arrow_forward_rounded,
                size: 17,
                color: AppColors.gold,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _offerCard(Offer o) {
    final on = o.serviceId == null
        ? 'on your bill'
        : 'on ${s.services.where((e) => e.id == o.serviceId).firstOrNull?.name ?? 'a service'}';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: AppColors.success.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.success.withValues(alpha: 0.35)),
      ),
      child: Row(
        children: [
          const Icon(Icons.local_offer_rounded, color: AppColors.success),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              '${o.headline} $on · ${o.title}'
              '${o.minTotal > 0 ? ' (min ₹${o.minTotal})' : ''}',
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }

  Widget _serviceIcons() {
    if (s.services.isEmpty) {
      return const Text(
        'This salon has not listed any services yet.',
        style: TextStyle(color: AppColors.textSecondary),
      );
    }
    return SizedBox(
      height: 96,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: s.services.length,
        separatorBuilder: (_, _) => const SizedBox(width: 4),
        itemBuilder: (_, i) {
          final e = s.services[i];
          return IconTile(
            icon: ServiceTag.of(e)?.icon ?? Icons.spa_outlined,
            label: e.name,
            selected: _selected.contains(e),
            onTap: () => setState(
              () => _selected.contains(e)
                  ? _selected.remove(e)
                  : _selected.add(e),
            ),
          );
        },
      ),
    );
  }

  Widget _queueSection(DateTime now) {
    final busy = s.chairs.where((c) => c.status == ChairStatus.busy).length;
    final open = s.isOpen(now);
    final wait = open && !s.allChairsOnBreak ? s.waitMinutes(now) : null;
    Widget stat(String value, String label, Color color) => Expanded(
      child: Column(
        children: [
          Text(value, style: AppText.display(20, color: color)),
          Text(
            label,
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: AppColors.textSecondary,
              fontSize: 11,
            ),
          ),
        ],
      ),
    );
    return Column(
      key: _queueKey,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Text('Live Queue', style: AppText.display(18)),
            const SizedBox(width: 8),
            if (open) const LiveBadge(small: true),
          ],
        ),
        const SizedBox(height: AppSpacing.s),
        Card(
          child: Padding(
            padding: const EdgeInsets.symmetric(
              vertical: AppSpacing.m,
              horizontal: AppSpacing.s,
            ),
            child: Row(
              children: [
                stat(
                  '${s.chairs.length}',
                  'Total\nchairs',
                  AppColors.textPrimary,
                ),
                stat(
                  open ? '${s.freeChairs}' : '–',
                  'Available\nnow',
                  AppColors.success,
                ),
                stat(open ? '$busy' : '–', 'Occupied', AppColors.gold),
                stat('${s.queue}', 'Waiting', AppColors.warning),
                stat(
                  wait == null ? '–' : (wait == 0 ? '0' : '~$wait'),
                  'Est. wait\n(min)',
                  AppColors.info,
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: AppSpacing.s + 4),
        if (_myToken != null)
          MyTokenCard(
            token: _myToken!,
            now: now,
            onCancel: () => _leaveQueue(_myToken!),
          )
        else
          SalonQueueCard(
            queue: _queue,
            joinLabel: widget.profile.isGuest
                ? 'Sign in to get a token'
                : (_joining ? 'Getting your token…' : 'Get a walk-in token'),
            onJoin:
                _joining ||
                    (_queue != null && (!_queue!.open || _queue!.paused))
                ? null
                : _joinQueue,
          ),
        if (s.chairs.isNotEmpty) ...[
          const SizedBox(height: AppSpacing.s + 4),
          ChairAvailability(chairs: s.chairs),
        ],
      ],
    );
  }

  Widget _priceList() {
    return Column(
      key: _servicesKey,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Services & Prices', style: AppText.display(18)),
        const Text(
          'Select services now or on the next page.',
          style: AppText.muted,
        ),
        const SizedBox(height: AppSpacing.s),
        for (final e in s.services)
          Padding(
            padding: const EdgeInsets.only(bottom: AppSpacing.s),
            child: _ServiceRow(
              service: e,
              selected: _selected.contains(e),
              onToggle: () => setState(
                () => _selected.contains(e)
                    ? _selected.remove(e)
                    : _selected.add(e),
              ),
            ),
          ),
      ],
    );
  }

  Widget _facilities() {
    return Wrap(
      spacing: AppSpacing.s,
      runSpacing: AppSpacing.s,
      children: [
        for (final a in s.amenities)
          _fact(switch (a) {
            Amenity.ac => Icons.ac_unit_rounded,
            Amenity.parking => Icons.local_parking_rounded,
            Amenity.homeService => Icons.home_work_outlined,
            Amenity.walkIn => Icons.directions_walk_rounded,
            Amenity.wifi => Icons.wifi_rounded,
            Amenity.cardUpi => Icons.credit_card_rounded,
          }, a.label),
        for (final h in s.highlights)
          if (!s.amenities.any((a) => a.label.toLowerCase() == h.toLowerCase()))
            _fact(Icons.check_circle_outline_rounded, h),
      ],
    );
  }

  Widget _fact(IconData icon, String label) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
    decoration: BoxDecoration(
      color: AppColors.surface,
      borderRadius: BorderRadius.circular(12),
      border: Border.all(color: AppColors.divider),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 17, color: AppColors.gold),
        const SizedBox(width: 6),
        Text(label, style: const TextStyle(fontSize: 13)),
      ],
    ),
  );

  Widget _contact() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.m),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(Icons.place_outlined, color: AppColors.gold),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    s.address.isEmpty ? 'Address not added yet' : s.address,
                  ),
                ),
              ],
            ),
            if (s.phone.trim().isNotEmpty) ...[
              const SizedBox(height: 8),
              Row(
                children: [
                  const Icon(Icons.call_outlined, color: AppColors.gold),
                  const SizedBox(width: 8),
                  Text(s.phone),
                ],
              ),
            ],
            const SizedBox(height: AppSpacing.m),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    icon: const Icon(Icons.directions_rounded),
                    label: const Text('Directions'),
                    onPressed: () => _open(
                      Uri.parse(
                        'https://www.google.com/maps/dir/?api=1&destination=${s.lat},${s.lon}',
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: AppSpacing.s),
                Expanded(
                  child: OutlinedButton.icon(
                    icon: const Icon(Icons.call_rounded),
                    label: const Text('Call'),
                    onPressed: s.phone.trim().isEmpty
                        ? null
                        : () => _open(
                            Uri.parse('tel:${s.phone.replaceAll(' ', '')}'),
                          ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _ServiceRow extends StatelessWidget {
  const _ServiceRow({
    required this.service,
    required this.selected,
    required this.onToggle,
  });

  final Service service;
  final bool selected;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: selected ? AppColors.tint : AppColors.surface,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onToggle,
        child: Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: selected ? AppColors.gold : AppColors.divider,
            ),
          ),
          child: Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: AppColors.cardHigh,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(
                  ServiceTag.of(service)?.icon ?? Icons.spa_outlined,
                  color: AppColors.textPrimary,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      service.name,
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    Text(
                      '${service.minutes} min · ${service.category}',
                      style: AppText.muted,
                    ),
                  ],
                ),
              ),
              Text(
                '₹${service.price}',
                style: const TextStyle(
                  fontWeight: FontWeight.w800,
                  fontSize: 15,
                ),
              ),
              const SizedBox(width: 10),
              SizedBox(
                height: 34,
                child: selected
                    ? FilledButton.icon(
                        onPressed: onToggle,
                        icon: const Icon(Icons.check_rounded, size: 16),
                        label: const Text('Added'),
                        style: FilledButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                        ),
                      )
                    : OutlinedButton(
                        onPressed: onToggle,
                        style: OutlinedButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                        ),
                        child: const Text('Select'),
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
