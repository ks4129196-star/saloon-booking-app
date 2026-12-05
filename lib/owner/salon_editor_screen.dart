import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';

import '../bookings/my_bookings_screen.dart'
    show BookingTile, confirmCancelBooking;
import '../core/realtime.dart';
import '../core/theme.dart';
import '../data/salon_repository.dart';
import '../models/profile.dart';
import '../models/salon.dart';
import '../salons/chair_widgets.dart';
import 'staff_dashboard_screen.dart';

const _categories = [
  'Hair',
  'Beard & Shave',
  'Skin',
  'Hands & Feet',
  'Waxing & Threading',
  'Bridal & Makeup',
  'Other',
];

/// Create a salon (no [salon]) or manage an existing one.
///
/// Available to owners (for salons they own) and admins (for any salon).
class SalonEditorScreen extends StatefulWidget {
  const SalonEditorScreen({super.key, required this.profile, this.salon});

  final Profile profile;
  final Salon? salon;

  @override
  State<SalonEditorScreen> createState() => _SalonEditorScreenState();
}

class _SalonEditorScreenState extends State<SalonEditorScreen> {
  final _repository = SalonRepository();
  late Salon? _salon = widget.salon;
  StreamSubscription<RealtimeEvent>? _live;

  @override
  void initState() {
    super.initState();
    // Another device (say a second stylist's phone) changed a chair or the
    // salon: show it here too.
    _live = Realtime.instance.events
        .where(
          (event) =>
              event.type == 'salon:changed' && event.salonId == _salon?.id,
        )
        .listen((event) {
          if (!mounted) return;
          setState(() => _salon = Salon.fromJson(event.data));
        });
  }

  @override
  void dispose() {
    _live?.cancel();
    super.dispose();
  }

  Future<void> _reload() async {
    final id = _salon?.id;
    if (id == null) return;
    try {
      final fresh = await _repository.fetchSalon(id);
      if (mounted) setState(() => _salon = fresh);
    } on RepositoryException catch (error) {
      if (mounted) showAppMessage(context, error.message);
    }
  }

  Future<void> _created(int id) async {
    try {
      final salon = await _repository.fetchSalon(id);
      if (mounted) setState(() => _salon = salon);
    } on RepositoryException catch (error) {
      if (mounted) showAppMessage(context, error.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final salon = _salon;
    if (salon == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Add salon')),
        body: SafeArea(
          child: _DetailsTab(
            profile: widget.profile,
            salon: null,
            onCreated: _created,
            onChanged: _reload,
          ),
        ),
      );
    }

    return DefaultTabController(
      length: 6,
      child: Scaffold(
        appBar: AppBar(
          title: Text(salon.name),
          actions: [
            IconButton(
              tooltip: 'Staff dashboard',
              icon: const Icon(Icons.dashboard_rounded, color: AppColors.gold),
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute<void>(
                  builder: (_) => StaffDashboardScreen(
                    salon: salon,
                    profile: widget.profile,
                  ),
                ),
              ),
            ),
          ],
          bottom: const TabBar(
            indicatorColor: AppColors.gold,
            labelColor: AppColors.gold,
            unselectedLabelColor: AppColors.textSecondary,
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            tabs: [
              Tab(text: 'Details'),
              Tab(text: 'Chairs'),
              Tab(text: 'Services'),
              Tab(text: 'Offers'),
              Tab(text: 'Bookings'),
              Tab(text: 'Staff'),
            ],
          ),
        ),
        body: SafeArea(
          child: TabBarView(
            children: [
              _DetailsTab(
                key: ValueKey('details-${salon.id}'),
                profile: widget.profile,
                salon: salon,
                onCreated: _created,
                onChanged: _reload,
              ),
              _ChairsTab(salon: salon, onChanged: _reload),
              _ServicesTab(salon: salon, onChanged: _reload),
              _OffersTab(salon: salon, onChanged: _reload),
              _BookingsTab(salon: salon),
              _StaffTab(salon: salon),
            ],
          ),
        ),
      ),
    );
  }
}

// --------------------------------- Details -----------------------------------

class _DetailsTab extends StatefulWidget {
  const _DetailsTab({
    super.key,
    required this.profile,
    required this.salon,
    required this.onCreated,
    required this.onChanged,
  });

  final Profile profile;
  final Salon? salon;
  final ValueChanged<int> onCreated;
  final Future<void> Function() onChanged;

  @override
  State<_DetailsTab> createState() => _DetailsTabState();
}

class _DetailsTabState extends State<_DetailsTab>
    with AutomaticKeepAliveClientMixin {
  final _repository = SalonRepository();
  final _formKey = GlobalKey<FormState>();

  late final _name = TextEditingController(text: widget.salon?.name);
  late final _type = TextEditingController(
    text: widget.salon?.type ?? 'Unisex Salon',
  );
  late final _address = TextEditingController(text: widget.salon?.address);
  late final _phone = TextEditingController(text: widget.salon?.phone);
  late final _lat = TextEditingController(text: widget.salon?.lat.toString());
  late final _lon = TextEditingController(text: widget.salon?.lon.toString());
  late final _staff = TextEditingController(
    text: (widget.salon?.staff ?? 1).toString(),
  );
  late final _highlights = TextEditingController(
    text: widget.salon?.highlights.join(', '),
  );
  late final _images = TextEditingController(
    text: widget.salon?.images.join('\n'),
  );
  late SalonCategory _category = widget.salon?.category ?? SalonCategory.unisex;
  late final Set<Amenity> _amenities = {...?widget.salon?.amenities};
  late int _openMin = widget.salon?.openMin ?? 10 * 60;
  late int _closeMin = widget.salon?.closeMin ?? 20 * 60;
  late String? _ownerId = widget.salon == null
      ? (widget.profile.isAdmin ? null : widget.profile.id)
      : widget.salon!.ownerId;

  List<Profile>? _owners;
  bool _saving = false;
  bool _locating = false;

  bool get _isNew => widget.salon == null;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    if (widget.profile.isAdmin) _loadOwners();
  }

  @override
  void dispose() {
    for (final c in [
      _name,
      _type,
      _address,
      _phone,
      _lat,
      _lon,
      _staff,
      _highlights,
      _images,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _loadOwners() async {
    try {
      final profiles = await _repository.fetchProfiles();
      if (!mounted) return;
      setState(() {
        _owners = profiles
            .where((p) => p.role == AppRole.owner || p.id == _ownerId)
            .toList();
      });
    } on RepositoryException catch (error) {
      if (mounted) showAppMessage(context, error.message);
    }
  }

  Future<void> _useMyLocation() async {
    setState(() => _locating = true);
    try {
      var perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied) {
        perm = await Geolocator.requestPermission();
      }
      if (perm == LocationPermission.denied ||
          perm == LocationPermission.deniedForever) {
        throw Exception('permission denied');
      }
      final pos = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 15),
        ),
      );
      _lat.text = pos.latitude.toStringAsFixed(6);
      _lon.text = pos.longitude.toStringAsFixed(6);
    } catch (_) {
      if (mounted) {
        showAppMessage(
          context,
          'Could not get your location. Enter the coordinates manually.',
        );
      }
    } finally {
      if (mounted) setState(() => _locating = false);
    }
  }

  Future<void> _pickTime({required bool opening}) async {
    final current = opening ? _openMin : _closeMin;
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: (current ~/ 60) % 24, minute: current % 60),
    );
    if (picked == null) return;
    setState(() {
      final m = picked.hour * 60 + picked.minute;
      if (opening) {
        _openMin = m;
      } else {
        _closeMin = m == 0 ? 24 * 60 : m;
      }
    });
  }

  List<String> get _imageLinks => _images.text
      .split(RegExp(r'[\s,]+'))
      .map((e) => e.trim())
      .where((e) => e.isNotEmpty)
      .toList();

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    if (_closeMin - _openMin < slotMinutes) {
      showAppMessage(context, 'Closing time must be after opening time.');
      return;
    }
    final draft = SalonDraft(
      ownerId: _ownerId,
      name: _name.text.trim(),
      type: _type.text.trim().isEmpty ? 'Salon' : _type.text.trim(),
      address: _address.text.trim(),
      phone: _phone.text.trim(),
      lat: double.parse(_lat.text.trim()),
      lon: double.parse(_lon.text.trim()),
      openMin: _openMin,
      closeMin: _closeMin,
      staff: int.parse(_staff.text.trim()),
      highlights: _highlights.text
          .split(',')
          .map((e) => e.trim())
          .where((e) => e.isNotEmpty)
          .toList(),
      category: _category,
      amenities: _amenities,
      images: _imageLinks,
    );

    setState(() => _saving = true);
    try {
      if (_isNew) {
        final id = await _repository.createSalon(draft);
        if (!mounted) return;
        showAppMessage(context, 'Salon created. Now add its services.');
        widget.onCreated(id);
      } else {
        await _repository.updateSalon(widget.salon!.id, draft);
        if (!mounted) return;
        showAppMessage(context, 'Changes saved.');
        await widget.onChanged();
      }
    } on RepositoryException catch (error) {
      if (mounted) showAppMessage(context, error.message);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _delete() async {
    final salon = widget.salon!;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: const Text('Delete salon?'),
        content: Text(
          '${salon.name}, its services and all of its bookings will be '
          'permanently deleted.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.error,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await _repository.deleteSalon(salon.id);
      if (!mounted) return;
      showAppMessage(context, 'Salon deleted.');
      Navigator.of(context).popUntil((route) => route.isFirst);
    } on RepositoryException catch (error) {
      if (mounted) showAppMessage(context, error.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return Form(
      key: _formKey,
      child: ListView(
        padding: const EdgeInsets.all(AppSpacing.m),
        children: [
          if (!_isNew) ...[
            Card(
              child: ListTile(
                leading: const Icon(
                  Icons.confirmation_number_rounded,
                  color: AppColors.gold,
                ),
                title: Text(
                  'Walk-in queue: ${widget.salon!.queue} waiting',
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                subtitle: const Text(
                  'Customers take tokens in the app; add walk-ins and call '
                  'the next person from the Staff dashboard.',
                  style: TextStyle(
                    color: AppColors.textSecondary,
                    fontSize: 12,
                  ),
                ),
              ),
            ),
            const SizedBox(height: AppSpacing.m),
          ],
          if (widget.profile.isAdmin) ...[
            DropdownButtonFormField<String?>(
              initialValue: _ownerId,
              decoration: const InputDecoration(
                labelText: 'Shopkeeper',
                helperText:
                    'Only users with the Shopkeeper role are listed. '
                    'Assign roles under Users & roles.',
              ),
              items: [
                const DropdownMenuItem<String?>(
                  value: null,
                  child: Text('No shopkeeper (admins only)'),
                ),
                for (final p in _owners ?? const <Profile>[])
                  DropdownMenuItem<String?>(
                    value: p.id,
                    child: Text(p.displayName),
                  ),
              ],
              onChanged: (v) => setState(() => _ownerId = v),
            ),
            const SizedBox(height: AppSpacing.m),
          ],
          TextFormField(
            controller: _name,
            decoration: const InputDecoration(labelText: 'Salon name'),
            textCapitalization: TextCapitalization.words,
            validator: (v) => (v?.trim().length ?? 0) < 2
                ? 'Enter at least 2 characters.'
                : null,
          ),
          const SizedBox(height: AppSpacing.m),
          TextFormField(
            controller: _type,
            decoration: const InputDecoration(
              labelText: 'Type',
              hintText: 'e.g. Barber Shop, Ladies Parlour',
            ),
          ),
          const SizedBox(height: AppSpacing.m),
          TextFormField(
            controller: _address,
            decoration: const InputDecoration(labelText: 'Address'),
          ),
          const SizedBox(height: AppSpacing.m),
          TextFormField(
            controller: _phone,
            keyboardType: TextInputType.phone,
            decoration: const InputDecoration(labelText: 'Phone'),
          ),
          const SizedBox(height: AppSpacing.m),
          Row(
            children: [
              Expanded(
                child: _TimeField(
                  label: 'Opens',
                  minutes: _openMin,
                  onTap: () => _pickTime(opening: true),
                ),
              ),
              const SizedBox(width: AppSpacing.m),
              Expanded(
                child: _TimeField(
                  label: 'Closes',
                  minutes: _closeMin,
                  onTap: () => _pickTime(opening: false),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.m),
          TextFormField(
            controller: _staff,
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            decoration: const InputDecoration(labelText: 'Number of stylists'),
            validator: (v) {
              final n = int.tryParse(v?.trim() ?? '');
              return n == null || n < 1 || n > 100 ? 'Enter 1 to 100.' : null;
            },
          ),
          const SizedBox(height: AppSpacing.m),
          Text('Who do you serve?', style: AppText.eyebrow),
          const SizedBox(height: AppSpacing.s),
          SegmentedButton<SalonCategory>(
            segments: [
              for (final c in SalonCategory.values)
                ButtonSegment(value: c, label: Text(c.label)),
            ],
            selected: {_category},
            onSelectionChanged: (v) => setState(() => _category = v.first),
          ),
          const SizedBox(height: AppSpacing.m),
          Text('Facilities', style: AppText.eyebrow),
          const SizedBox(height: AppSpacing.s),
          Wrap(
            spacing: AppSpacing.s,
            runSpacing: AppSpacing.s,
            children: [
              for (final a in Amenity.values)
                FilterChip(
                  label: Text(a.label),
                  selected: _amenities.contains(a),
                  onSelected: (on) => setState(
                    () => on ? _amenities.add(a) : _amenities.remove(a),
                  ),
                ),
            ],
          ),
          const SizedBox(height: AppSpacing.m),
          TextFormField(
            controller: _images,
            minLines: 2,
            maxLines: 5,
            keyboardType: TextInputType.url,
            decoration: const InputDecoration(
              labelText: 'Photo links',
              hintText: 'https://…/front.jpg',
              helperText:
                  'One https:// image link per line (up to 10). '
                  'The first is the cover photo.',
              helperMaxLines: 2,
            ),
            validator: (_) {
              final links = _imageLinks;
              if (links.length > 10) return 'Add at most 10 photos.';
              final bad = links.where((l) {
                final uri = Uri.tryParse(l);
                return uri == null || uri.scheme != 'https' || uri.host.isEmpty;
              });
              return bad.isEmpty
                  ? null
                  : 'Each link must start with https:// (${bad.first}).';
            },
          ),
          const SizedBox(height: AppSpacing.m),
          TextFormField(
            controller: _highlights,
            decoration: const InputDecoration(
              labelText: 'Highlights',
              hintText: 'AC, Parking, UPI accepted',
              helperText: 'Separate with commas.',
            ),
          ),
          const SizedBox(height: AppSpacing.m),
          Row(
            children: [
              Expanded(
                child: _CoordinateField(
                  controller: _lat,
                  label: 'Latitude',
                  max: 90,
                ),
              ),
              const SizedBox(width: AppSpacing.m),
              Expanded(
                child: _CoordinateField(
                  controller: _lon,
                  label: 'Longitude',
                  max: 180,
                ),
              ),
            ],
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: _locating ? null : _useMyLocation,
              icon: const Icon(Icons.my_location, size: 18),
              label: Text(_locating ? 'Locating…' : 'Use my current location'),
            ),
          ),
          const SizedBox(height: AppSpacing.m),
          SizedBox(
            height: 50,
            child: ElevatedButton(
              onPressed: _saving ? null : _save,
              child: _saving
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: AppColors.onGold,
                      ),
                    )
                  : Text(_isNew ? 'Create salon' : 'Save changes'),
            ),
          ),
          if (!_isNew) ...[
            const SizedBox(height: AppSpacing.l),
            OutlinedButton.icon(
              onPressed: _delete,
              style: OutlinedButton.styleFrom(
                foregroundColor: AppColors.error,
                side: const BorderSide(color: AppColors.error),
              ),
              icon: const Icon(Icons.delete_outline),
              label: const Text('Delete salon'),
            ),
          ],
          const SizedBox(height: AppSpacing.l),
        ],
      ),
    );
  }
}

class _TimeField extends StatelessWidget {
  const _TimeField({
    required this.label,
    required this.minutes,
    required this.onTap,
  });

  final String label;
  final int minutes;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppRadius.button),
      child: InputDecorator(
        decoration: InputDecoration(
          labelText: label,
          suffixIcon: const Icon(Icons.schedule),
        ),
        child: Text(minutes >= 24 * 60 ? 'Midnight' : fmtMinutes(minutes)),
      ),
    );
  }
}

class _CoordinateField extends StatelessWidget {
  const _CoordinateField({
    required this.controller,
    required this.label,
    required this.max,
  });

  final TextEditingController controller;
  final String label;
  final double max;

  @override
  Widget build(BuildContext context) {
    return TextFormField(
      controller: controller,
      keyboardType: const TextInputType.numberWithOptions(
        signed: true,
        decimal: true,
      ),
      decoration: InputDecoration(labelText: label),
      validator: (v) {
        final n = double.tryParse(v?.trim() ?? '');
        return n == null || n.abs() > max ? 'Enter -$max to $max.' : null;
      },
    );
  }
}

// --------------------------------- Chairs ------------------------------------

/// The staff dashboard: each chair with a Free / Busy / Break switch.
/// Changes show on customers' screens straight away.
class _ChairsTab extends StatefulWidget {
  const _ChairsTab({required this.salon, required this.onChanged});

  final Salon salon;
  final Future<void> Function() onChanged;

  @override
  State<_ChairsTab> createState() => _ChairsTabState();
}

class _ChairsTabState extends State<_ChairsTab> {
  final _repository = SalonRepository();

  /// Changes shown before the server confirms them, by chair id.
  final _pending = <int, Chair>{};
  bool _adding = false;
  late final Timer _clock;

  @override
  void initState() {
    super.initState();
    // Keeps "Busy for 12 min" current.
    _clock = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _clock.cancel();
    super.dispose();
  }

  List<Chair> get _chairs => [
    for (final chair in widget.salon.chairs) _pending[chair.id] ?? chair,
  ];

  Future<void> _apply(Chair optimistic, Future<void> Function() request) async {
    setState(() => _pending[optimistic.id] = optimistic);
    try {
      await request();
      await widget.onChanged();
    } on RepositoryException catch (error) {
      if (mounted) showAppMessage(context, error.message);
    } finally {
      if (mounted) setState(() => _pending.remove(optimistic.id));
    }
  }

  Future<void> _setStatus(Chair chair, ChairStatus status) {
    if (chair.status == status) return Future.value();
    return _apply(
      chair.copyWith(status: status),
      () => _repository.updateChair(chair.id, status: status),
    );
  }

  Future<void> _rename(Chair chair) async {
    final name = await showDialog<String>(
      context: context,
      builder: (_) => _ChairNameDialog(initial: chair.name),
    );
    if (name == null || name == chair.name || !mounted) return;
    await _apply(
      chair.copyWith(name: name),
      () => _repository.updateChair(chair.id, name: name),
    );
  }

  Future<void> _add() async {
    setState(() => _adding = true);
    try {
      await _repository.addChair(widget.salon.id);
      await widget.onChanged();
    } on RepositoryException catch (error) {
      if (mounted) showAppMessage(context, error.message);
    } finally {
      if (mounted) setState(() => _adding = false);
    }
  }

  Future<void> _delete(Chair chair) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: Text('Remove ${chair.name}?'),
        content: const Text('Customers will no longer see this chair.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await _repository.deleteChair(chair.id);
      await widget.onChanged();
    } on RepositoryException catch (error) {
      if (mounted) showAppMessage(context, error.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final chairs = _chairs;
    final now = DateTime.now();
    final free = chairs.where((c) => c.status == ChairStatus.free).length;
    final busy = chairs.where((c) => c.status == ChairStatus.busy).length;
    return Scaffold(
      backgroundColor: Colors.transparent,
      floatingActionButton: FloatingActionButton.extended(
        backgroundColor: AppColors.gold,
        foregroundColor: AppColors.onGold,
        onPressed: _adding ? null : _add,
        icon: _adding
            ? const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: AppColors.onGold,
                ),
              )
            : const Icon(Icons.add),
        label: const Text('Add chair'),
      ),
      body: chairs.isEmpty
          ? const Center(
              child: Padding(
                padding: EdgeInsets.all(AppSpacing.l),
                child: Text(
                  'No chairs yet. Add one for each stylist so customers '
                  'can see who is free.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: AppColors.textSecondary),
                ),
              ),
            )
          : ListView(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.m,
                AppSpacing.m,
                AppSpacing.m,
                96,
              ),
              children: [
                Text(
                  '$free free • $busy busy • '
                  '${chairs.length - free - busy} on break',
                  style: const TextStyle(color: AppColors.textSecondary),
                ),
                const SizedBox(height: 2),
                const Text(
                  'Tap a status when a chair changes. Customers see it '
                  'straight away.',
                  style: TextStyle(
                    color: AppColors.textSecondary,
                    fontSize: 12,
                  ),
                ),
                const SizedBox(height: AppSpacing.m),
                for (final chair in chairs)
                  Padding(
                    padding: const EdgeInsets.only(bottom: AppSpacing.s),
                    child: _ChairCard(
                      chair: chair,
                      now: now,
                      saving: _pending.containsKey(chair.id),
                      onStatus: (status) => _setStatus(chair, status),
                      onRename: () => _rename(chair),
                      onDelete: () => _delete(chair),
                    ),
                  ),
              ],
            ),
    );
  }
}

class _ChairCard extends StatelessWidget {
  const _ChairCard({
    required this.chair,
    required this.now,
    required this.saving,
    required this.onStatus,
    required this.onRename,
    required this.onDelete,
  });

  final Chair chair;
  final DateTime now;
  final bool saving;
  final ValueChanged<ChairStatus> onStatus;
  final VoidCallback onRename;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final color = chairStatusColor(chair.status);
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.m,
          AppSpacing.s,
          AppSpacing.xs,
          AppSpacing.m,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(chairStatusIcon(chair.status), color: color, size: 20),
                const SizedBox(width: AppSpacing.s),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        chair.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 15,
                        ),
                      ),
                      Text(
                        '${chair.status.label} ${fmtFor(chair.statusSince, now)}',
                        style: TextStyle(color: color, fontSize: 12),
                      ),
                    ],
                  ),
                ),
                if (saving)
                  const Padding(
                    padding: EdgeInsets.symmetric(horizontal: AppSpacing.s),
                    child: SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: AppColors.gold,
                      ),
                    ),
                  ),
                IconButton(
                  tooltip: 'Rename ${chair.name}',
                  onPressed: onRename,
                  icon: const Icon(
                    Icons.edit_outlined,
                    color: AppColors.textSecondary,
                  ),
                ),
                IconButton(
                  tooltip: 'Remove ${chair.name}',
                  onPressed: onDelete,
                  icon: const Icon(
                    Icons.delete_outline,
                    color: AppColors.textSecondary,
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.s),
            Padding(
              padding: const EdgeInsets.only(right: AppSpacing.s + 4),
              child: ChairStatusSwitch(
                status: chair.status,
                onChanged: onStatus,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ChairNameDialog extends StatefulWidget {
  const _ChairNameDialog({required this.initial});

  final String initial;

  @override
  State<_ChairNameDialog> createState() => _ChairNameDialogState();
}

class _ChairNameDialogState extends State<_ChairNameDialog> {
  late final _name = TextEditingController(text: widget.initial);
  final _form = GlobalKey<FormState>();

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _save() {
    if (_form.currentState!.validate()) {
      Navigator.pop(context, _name.text.trim());
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: AppColors.surface,
      title: const Text('Chair name'),
      content: Form(
        key: _form,
        child: TextFormField(
          controller: _name,
          autofocus: true,
          maxLength: 40,
          textCapitalization: TextCapitalization.words,
          decoration: const InputDecoration(
            hintText: 'e.g. Chair 1, or the stylist\'s name',
          ),
          validator: (v) =>
              (v?.trim().isEmpty ?? true) ? 'Enter a name.' : null,
          onFieldSubmitted: (_) => _save(),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        ElevatedButton(onPressed: _save, child: const Text('Save')),
      ],
    );
  }
}

// -------------------------------- Services -----------------------------------

class _ServicesTab extends StatelessWidget {
  const _ServicesTab({required this.salon, required this.onChanged});

  final Salon salon;
  final Future<void> Function() onChanged;

  Future<void> _edit(BuildContext context, [Service? service]) async {
    final saved = await showDialog<bool>(
      context: context,
      builder: (_) => _ServiceDialog(salonId: salon.id, service: service),
    );
    if (saved == true) await onChanged();
  }

  Future<void> _delete(BuildContext context, Service service) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: const Text('Remove service?'),
        content: Text(
          '${service.name} will no longer be bookable. '
          'Existing bookings keep it.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
    try {
      await SalonRepository().deleteService(service.id);
      await onChanged();
    } on RepositoryException catch (error) {
      if (context.mounted) showAppMessage(context, error.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.transparent,
      floatingActionButton: FloatingActionButton.extended(
        backgroundColor: AppColors.gold,
        foregroundColor: AppColors.onGold,
        onPressed: () => _edit(context),
        icon: const Icon(Icons.add),
        label: const Text('Add service'),
      ),
      body: salon.services.isEmpty
          ? const Center(
              child: Text(
                'No services yet. Customers cannot book until you add one.',
                textAlign: TextAlign.center,
                style: TextStyle(color: AppColors.textSecondary),
              ),
            )
          : ListView.separated(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.m,
                AppSpacing.m,
                AppSpacing.m,
                96,
              ),
              itemCount: salon.services.length,
              separatorBuilder: (_, _) => const SizedBox(height: AppSpacing.s),
              itemBuilder: (context, i) {
                final service = salon.services[i];
                return Card(
                  child: ListTile(
                    title: Text(service.name),
                    subtitle: Text(
                      '${service.category} • ${service.minutes} min',
                      style: const TextStyle(color: AppColors.textSecondary),
                    ),
                    onTap: () => _edit(context, service),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          '₹${service.price}',
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                        IconButton(
                          tooltip: 'Remove ${service.name}',
                          icon: const Icon(
                            Icons.delete_outline,
                            color: AppColors.textSecondary,
                          ),
                          onPressed: () => _delete(context, service),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
    );
  }
}

class _ServiceDialog extends StatefulWidget {
  const _ServiceDialog({required this.salonId, this.service});

  final int salonId;
  final Service? service;

  @override
  State<_ServiceDialog> createState() => _ServiceDialogState();
}

class _ServiceDialogState extends State<_ServiceDialog> {
  final _formKey = GlobalKey<FormState>();
  late final _name = TextEditingController(text: widget.service?.name);
  late final _price = TextEditingController(
    text: widget.service?.price.toString(),
  );
  late final _minutes = TextEditingController(
    text: (widget.service?.minutes ?? 30).toString(),
  );
  late String _category = widget.service?.category ?? _categories.first;
  bool _saving = false;

  @override
  void dispose() {
    _name.dispose();
    _price.dispose();
    _minutes.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _saving = true);
    try {
      await SalonRepository().saveService(
        id: widget.service?.id,
        salonId: widget.salonId,
        name: _name.text.trim(),
        price: int.parse(_price.text.trim()),
        minutes: int.parse(_minutes.text.trim()),
        category: _category,
      );
      if (mounted) Navigator.pop(context, true);
    } on RepositoryException catch (error) {
      if (!mounted) return;
      setState(() => _saving = false);
      showAppMessage(context, error.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final categories = {..._categories, _category}.toList();
    return AlertDialog(
      backgroundColor: AppColors.surface,
      title: Text(widget.service == null ? 'Add service' : 'Edit service'),
      content: Form(
        key: _formKey,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                controller: _name,
                autofocus: widget.service == null,
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(labelText: 'Name'),
                validator: (v) =>
                    (v?.trim().isEmpty ?? true) ? 'Enter a name.' : null,
              ),
              const SizedBox(height: AppSpacing.m),
              DropdownButtonFormField<String>(
                initialValue: _category,
                decoration: const InputDecoration(labelText: 'Category'),
                items: [
                  for (final c in categories)
                    DropdownMenuItem(value: c, child: Text(c)),
                ],
                onChanged: (v) => setState(() => _category = v ?? _category),
              ),
              const SizedBox(height: AppSpacing.m),
              Row(
                children: [
                  Expanded(
                    child: TextFormField(
                      controller: _price,
                      keyboardType: TextInputType.number,
                      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                      decoration: const InputDecoration(
                        labelText: 'Price',
                        prefixText: '₹ ',
                      ),
                      validator: (v) => int.tryParse(v?.trim() ?? '') == null
                          ? 'Required'
                          : null,
                    ),
                  ),
                  const SizedBox(width: AppSpacing.m),
                  Expanded(
                    child: TextFormField(
                      controller: _minutes,
                      keyboardType: TextInputType.number,
                      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                      decoration: const InputDecoration(labelText: 'Minutes'),
                      validator: (v) {
                        final n = int.tryParse(v?.trim() ?? '');
                        return n == null || n < 5 || n > 600
                            ? '5 to 600'
                            : null;
                      },
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.pop(context, false),
          child: const Text('Cancel'),
        ),
        ElevatedButton(
          onPressed: _saving ? null : _save,
          child: const Text('Save'),
        ),
      ],
    );
  }
}

// --------------------------------- Offers ------------------------------------

class _OffersTab extends StatefulWidget {
  const _OffersTab({required this.salon, required this.onChanged});

  final Salon salon;
  final Future<void> Function() onChanged;

  @override
  State<_OffersTab> createState() => _OffersTabState();
}

class _OffersTabState extends State<_OffersTab> {
  final _repository = SalonRepository();
  List<Offer>? _offers;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final offers = await _repository.fetchOffers(widget.salon.id);
      if (!mounted) return;
      setState(() {
        _offers = offers;
        _error = null;
      });
    } on RepositoryException catch (error) {
      if (mounted) setState(() => _error = error.message);
    }
  }

  Future<void> _edit([Offer? offer]) async {
    final saved = await showDialog<bool>(
      context: context,
      builder: (_) => _OfferDialog(salon: widget.salon, offer: offer),
    );
    if (saved == true) {
      await _load();
      await widget.onChanged();
    }
  }

  Future<void> _delete(Offer offer) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: const Text('Delete offer?'),
        content: Text(
          '“${offer.title}” will stop applying to new bookings. '
          'Existing bookings keep their price.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await _repository.deleteOffer(offer.id);
      await _load();
      await widget.onChanged();
    } on RepositoryException catch (error) {
      if (mounted) showAppMessage(context, error.message);
    }
  }

  String _describe(Offer o) {
    final now = DateTime.now();
    final parts = <String>[
      o.serviceId == null
          ? 'Whole bill'
          : 'On ${widget.salon.services.where((s) => s.id == o.serviceId).firstOrNull?.name ?? 'a service'}',
      if (o.minTotal > 0) 'min ₹${o.minTotal}',
      if (o.endsAt != null) 'until ${fmtDate(o.endsAt!)}',
      if (!o.active)
        'Paused'
      else if (o.endsAt != null && !o.endsAt!.isAfter(now))
        'Ended'
      else if (o.startsAt != null && o.startsAt!.isAfter(now))
        'Starts ${fmtDate(o.startsAt!)}',
    ];
    return parts.join(' • ');
  }

  @override
  Widget build(BuildContext context) {
    final offers = _offers;
    return Scaffold(
      backgroundColor: Colors.transparent,
      floatingActionButton: FloatingActionButton.extended(
        backgroundColor: AppColors.gold,
        foregroundColor: AppColors.onGold,
        onPressed: () => _edit(),
        icon: const Icon(Icons.local_offer_outlined),
        label: const Text('Add offer'),
      ),
      body: offers == null
          ? Center(
              child: _error == null
                  ? const CircularProgressIndicator(color: AppColors.gold)
                  : Text(_error!, style: AppText.muted),
            )
          : RefreshIndicator(
              onRefresh: _load,
              child: offers.isEmpty
                  ? ListView(
                      children: const [
                        SizedBox(height: 120),
                        Center(
                          child: Padding(
                            padding: EdgeInsets.all(AppSpacing.l),
                            child: Text(
                              'No offers yet. Customers see live offers on '
                              'your salon, and the best one is taken off '
                              'their bill automatically.',
                              textAlign: TextAlign.center,
                              style: TextStyle(color: AppColors.textSecondary),
                            ),
                          ),
                        ),
                      ],
                    )
                  : ListView.separated(
                      padding: const EdgeInsets.fromLTRB(
                        AppSpacing.m,
                        AppSpacing.m,
                        AppSpacing.m,
                        96,
                      ),
                      itemCount: offers.length,
                      separatorBuilder: (_, _) =>
                          const SizedBox(height: AppSpacing.s),
                      itemBuilder: (_, i) {
                        final o = offers[i];
                        final live = o.isLive(DateTime.now());
                        return Card(
                          child: ListTile(
                            leading: Icon(
                              Icons.local_offer_rounded,
                              color: live
                                  ? AppColors.success
                                  : AppColors.textSecondary,
                            ),
                            title: Text('${o.title} · ${o.headline}'),
                            subtitle: Text(
                              _describe(o),
                              style: const TextStyle(
                                color: AppColors.textSecondary,
                              ),
                            ),
                            onTap: () => _edit(o),
                            trailing: IconButton(
                              tooltip: 'Delete ${o.title}',
                              icon: const Icon(
                                Icons.delete_outline,
                                color: AppColors.textSecondary,
                              ),
                              onPressed: () => _delete(o),
                            ),
                          ),
                        );
                      },
                    ),
            ),
    );
  }
}

class _OfferDialog extends StatefulWidget {
  const _OfferDialog({required this.salon, this.offer});

  final Salon salon;
  final Offer? offer;

  @override
  State<_OfferDialog> createState() => _OfferDialogState();
}

class _OfferDialogState extends State<_OfferDialog> {
  final _formKey = GlobalKey<FormState>();
  late final _title = TextEditingController(text: widget.offer?.title);
  late final _value = TextEditingController(
    text: widget.offer?.value.toString(),
  );
  late final _minTotal = TextEditingController(
    text: (widget.offer?.minTotal ?? 0).toString(),
  );
  late OfferKind _kind = widget.offer?.kind ?? OfferKind.percent;
  late int? _serviceId = widget.offer?.serviceId;
  late DateTime? _endsAt = widget.offer?.endsAt;
  late bool _active = widget.offer?.active ?? true;
  bool _saving = false;

  @override
  void dispose() {
    _title.dispose();
    _value.dispose();
    _minTotal.dispose();
    super.dispose();
  }

  Future<void> _pickEnd() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      firstDate: now,
      lastDate: now.add(const Duration(days: 365)),
      initialDate: _endsAt != null && _endsAt!.isAfter(now) ? _endsAt! : now,
      helpText: 'Offer runs until the end of',
    );
    if (picked != null) {
      setState(
        () => _endsAt = DateTime(picked.year, picked.month, picked.day + 1),
      );
    }
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _saving = true);
    try {
      await SalonRepository().saveOffer(
        id: widget.offer?.id,
        salonId: widget.salon.id,
        title: _title.text.trim(),
        kind: _kind,
        value: int.parse(_value.text.trim()),
        serviceId: _serviceId,
        minTotal: int.tryParse(_minTotal.text.trim()) ?? 0,
        startsAt: widget.offer?.startsAt,
        endsAt: _endsAt,
        active: _active,
      );
      if (mounted) Navigator.pop(context, true);
    } on RepositoryException catch (error) {
      if (!mounted) return;
      setState(() => _saving = false);
      showAppMessage(context, error.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final services = widget.salon.services;
    return AlertDialog(
      backgroundColor: AppColors.surface,
      title: Text(widget.offer == null ? 'Add offer' : 'Edit offer'),
      content: Form(
        key: _formKey,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextFormField(
                controller: _title,
                autofocus: widget.offer == null,
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(
                  labelText: 'Title',
                  hintText: 'e.g. Weekday special',
                ),
                validator: (v) => (v?.trim().length ?? 0) < 2
                    ? 'Enter at least 2 characters.'
                    : null,
              ),
              const SizedBox(height: AppSpacing.m),
              SegmentedButton<OfferKind>(
                segments: const [
                  ButtonSegment(value: OfferKind.percent, label: Text('% off')),
                  ButtonSegment(value: OfferKind.flat, label: Text('₹ off')),
                ],
                selected: {_kind},
                onSelectionChanged: (v) => setState(() => _kind = v.first),
              ),
              const SizedBox(height: AppSpacing.m),
              TextFormField(
                controller: _value,
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                decoration: InputDecoration(
                  labelText: _kind == OfferKind.percent
                      ? 'Percent off'
                      : 'Rupees off',
                  prefixText: _kind == OfferKind.flat ? '₹ ' : null,
                  suffixText: _kind == OfferKind.percent ? '%' : null,
                ),
                validator: (v) {
                  final n = int.tryParse(v?.trim() ?? '');
                  if (n == null || n < 1) return 'Enter a number above 0.';
                  if (_kind == OfferKind.percent && n > 90) {
                    return 'At most 90%.';
                  }
                  return null;
                },
              ),
              const SizedBox(height: AppSpacing.m),
              DropdownButtonFormField<int?>(
                initialValue: services.any((s) => s.id == _serviceId)
                    ? _serviceId
                    : null,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Applies to'),
                items: [
                  const DropdownMenuItem<int?>(
                    value: null,
                    child: Text('Whole bill'),
                  ),
                  for (final s in services)
                    DropdownMenuItem<int?>(
                      value: s.id,
                      child: Text(
                        '${s.name} (₹${s.price})',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: (v) => setState(() => _serviceId = v),
              ),
              const SizedBox(height: AppSpacing.m),
              TextFormField(
                controller: _minTotal,
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                decoration: const InputDecoration(
                  labelText: 'Minimum bill',
                  prefixText: '₹ ',
                  helperText: '0 = any bill',
                ),
              ),
              const SizedBox(height: AppSpacing.s),
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Ends'),
                subtitle: Text(
                  _endsAt == null
                      ? 'No end date'
                      : 'After ${fmtDate(_endsAt!.subtract(const Duration(days: 1)))}',
                ),
                trailing: _endsAt == null
                    ? const Icon(Icons.event_rounded)
                    : IconButton(
                        tooltip: 'Remove end date',
                        icon: const Icon(Icons.close_rounded),
                        onPressed: () => setState(() => _endsAt = null),
                      ),
                onTap: _pickEnd,
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Active'),
                subtitle: const Text('Turn off to pause without deleting.'),
                value: _active,
                onChanged: (v) => setState(() => _active = v),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.pop(context, false),
          child: const Text('Cancel'),
        ),
        ElevatedButton(
          onPressed: _saving ? null : _save,
          child: const Text('Save'),
        ),
      ],
    );
  }
}

// -------------------------------- Bookings -----------------------------------

class _BookingsTab extends StatefulWidget {
  const _BookingsTab({required this.salon});

  final Salon salon;

  @override
  State<_BookingsTab> createState() => _BookingsTabState();
}

class _BookingsTabState extends State<_BookingsTab> {
  final _repository = SalonRepository();
  List<Booking>? _bookings;
  String? _error;
  StreamSubscription<RealtimeEvent>? _live;

  @override
  void initState() {
    super.initState();
    _load();
    // New and cancelled bookings for this salon arrive live.
    Realtime.instance.watchSalonBookings(widget.salon.id);
    _live = Realtime.instance.events
        .where(
          (event) =>
              event.type == 'booking:changed' &&
              event.salonId == widget.salon.id,
        )
        .listen((_) => _load());
  }

  @override
  void dispose() {
    _live?.cancel();
    Realtime.instance.unwatchSalonBookings(widget.salon.id);
    super.dispose();
  }

  Future<void> _load() async {
    final now = DateTime.now();
    try {
      final bookings = await _repository.fetchSalonBookings(
        widget.salon.id,
        DateTime(now.year, now.month, now.day),
      );
      if (!mounted) return;
      setState(() {
        _bookings = bookings;
        _error = null;
      });
    } on RepositoryException catch (error) {
      if (!mounted) return;
      setState(() => _error = error.message);
    }
  }

  Future<void> _cancel(Booking booking) async {
    final ok = await confirmCancelBooking(context, booking);
    if (!ok || !mounted) return;
    try {
      await _repository.cancelBooking(booking.id);
      if (!mounted) return;
      showAppMessage(context, 'Booking cancelled.');
      _load();
    } on RepositoryException catch (error) {
      if (mounted) showAppMessage(context, error.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final bookings = _bookings;
    final now = DateTime.now();
    if (bookings == null) {
      return Center(
        child: _error == null
            ? const CircularProgressIndicator(color: AppColors.gold)
            : Text(
                _error!,
                style: const TextStyle(color: AppColors.textSecondary),
              ),
      );
    }
    return RefreshIndicator(
      color: AppColors.gold,
      backgroundColor: AppColors.surface,
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.all(AppSpacing.m),
        children: [
          const Text(
            'Today and upcoming',
            style: TextStyle(color: AppColors.textSecondary),
          ),
          const SizedBox(height: AppSpacing.s),
          if (bookings.isEmpty)
            const Padding(
              padding: EdgeInsets.only(top: 80),
              child: Center(
                child: Text(
                  'No bookings yet.',
                  style: TextStyle(color: AppColors.textSecondary),
                ),
              ),
            ),
          for (final b in bookings)
            BookingTile(
              booking: b,
              now: now,
              title: b.customerEmail.isEmpty ? 'Customer' : b.customerEmail,
              onCancel: b.isUpcoming(now) ? () => _cancel(b) : null,
            ),
        ],
      ),
    );
  }
}

// ---------------------------------- Staff ------------------------------------

/// The people who work at the salon. Staff open the Staff dashboard to run
/// the queue and set chair status, but cannot change the salon, prices,
/// hours or chairs.
class _StaffTab extends StatefulWidget {
  const _StaffTab({required this.salon});

  final Salon salon;

  @override
  State<_StaffTab> createState() => _StaffTabState();
}

class _StaffTabState extends State<_StaffTab> {
  final _repository = SalonRepository();
  List<StaffMember>? _staff;
  List<StaffInvitation>? _invitations;
  String? _error;
  bool _adding = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final staff = await _repository.fetchStaff(widget.salon.id);
      final invitations = await _repository.fetchStaffInvitations(
        widget.salon.id,
      );
      if (!mounted) return;
      setState(() {
        _staff = staff;
        _invitations = invitations;
        _error = null;
      });
    } on RepositoryException catch (error) {
      if (mounted) setState(() => _error = error.message);
    }
  }

  Future<void> _add() async {
    final email = await showDialog<String>(
      context: context,
      builder: (_) => const _AddStaffDialog(),
    );
    if (email == null || !mounted) return;
    setState(() => _adding = true);
    try {
      final invited = await _repository.addStaff(widget.salon.id, email);
      if (!mounted) return;
      showAppMessage(
        context,
        invited
            ? 'Invitation sent to $email. Staff access activates after they verify their account.'
            : 'Staff member added. They can now use the Staff dashboard.',
      );
      await _load();
    } on RepositoryException catch (error) {
      if (mounted) showAppMessage(context, error.message);
    } finally {
      if (mounted) setState(() => _adding = false);
    }
  }

  Future<void> _removeInvitation(StaffInvitation invitation) async {
    try {
      await _repository.removeStaffInvitation(widget.salon.id, invitation.id);
      await _load();
    } on RepositoryException catch (error) {
      if (mounted) showAppMessage(context, error.message);
    }
  }

  Future<void> _remove(StaffMember member) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: Text('Remove ${member.displayName}?'),
        content: const Text(
          'They will no longer be able to run the queue or chairs here.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await _repository.removeStaff(widget.salon.id, member.userId);
      await _load();
    } on RepositoryException catch (error) {
      if (mounted) showAppMessage(context, error.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final staff = _staff;
    final invitations = _invitations ?? const <StaffInvitation>[];
    return Scaffold(
      backgroundColor: Colors.transparent,
      floatingActionButton: FloatingActionButton.extended(
        backgroundColor: AppColors.gold,
        foregroundColor: AppColors.onGold,
        onPressed: _adding ? null : _add,
        icon: _adding
            ? const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: AppColors.onGold,
                ),
              )
            : const Icon(Icons.person_add_alt_1_rounded),
        label: const Text('Add staff'),
      ),
      body: RefreshIndicator(
        color: AppColors.gold,
        onRefresh: _load,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.m,
            AppSpacing.m,
            AppSpacing.m,
            96,
          ),
          children: [
            const Text(
              'Staff start and complete services, add walk-ins and set chair '
              'status from the Staff dashboard. They cannot change prices, '
              'hours or chairs, or cancel appointments.',
              style: TextStyle(color: AppColors.textSecondary, fontSize: 12.5),
            ),
            const SizedBox(height: AppSpacing.m),
            if (_error != null && staff == null)
              Text(_error!, style: const TextStyle(color: AppColors.error))
            else if (staff == null)
              const Center(
                child: CircularProgressIndicator(color: AppColors.gold),
              )
            else if (staff.isEmpty && invitations.isEmpty)
              const Padding(
                padding: EdgeInsets.only(top: AppSpacing.l),
                child: Text(
                  'No staff yet. Add a stylist by email and we will send them '
                  'an invitation. Their staff access activates after they '
                  'sign up as a customer or sign in and verify their email.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: AppColors.textSecondary),
                ),
              )
            else ...[
              for (final member in staff)
                Card(
                  child: ListTile(
                    leading: CircleAvatar(
                      backgroundColor: AppColors.success.withValues(
                        alpha: 0.15,
                      ),
                      child: const Icon(
                        Icons.badge_rounded,
                        color: AppColors.success,
                      ),
                    ),
                    title: Text(member.displayName),
                    subtitle: Text(
                      member.email,
                      style: const TextStyle(color: AppColors.textSecondary),
                    ),
                    trailing: IconButton(
                      tooltip: 'Remove',
                      icon: const Icon(
                        Icons.person_remove_rounded,
                        color: AppColors.error,
                      ),
                      onPressed: () => _remove(member),
                    ),
                  ),
                ),
              if (invitations.isNotEmpty) ...[
                const Padding(
                  padding: EdgeInsets.only(top: AppSpacing.m, bottom: 4),
                  child: Text(
                    'Pending invitations',
                    style: TextStyle(
                      color: AppColors.textSecondary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                for (final invitation in invitations)
                  Card(
                    child: ListTile(
                      leading: const CircleAvatar(
                        child: Icon(Icons.mail_outline_rounded),
                      ),
                      title: Text(invitation.email),
                      subtitle: const Text('Waiting for email verification'),
                      trailing: IconButton(
                        tooltip: 'Cancel invitation',
                        icon: const Icon(Icons.close_rounded),
                        onPressed: () => _removeInvitation(invitation),
                      ),
                    ),
                  ),
              ],
            ],
          ],
        ),
      ),
    );
  }
}

class _AddStaffDialog extends StatefulWidget {
  const _AddStaffDialog();

  @override
  State<_AddStaffDialog> createState() => _AddStaffDialogState();
}

class _AddStaffDialogState extends State<_AddStaffDialog> {
  final _controller = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final email = _controller.text.trim().toLowerCase();
    if (!RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(email)) {
      setState(() => _error = 'Enter a valid email address.');
      return;
    }
    Navigator.pop(context, email);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    backgroundColor: AppColors.surface,
    title: const Text('Add staff'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'We will email them an invitation. They can sign up as a customer or '
          'sign in with this email, then verify it to activate staff access.',
          style: TextStyle(color: AppColors.textSecondary, fontSize: 13),
        ),
        const SizedBox(height: AppSpacing.m),
        TextField(
          controller: _controller,
          autofocus: true,
          keyboardType: TextInputType.emailAddress,
          decoration: InputDecoration(labelText: 'Email', errorText: _error),
          onSubmitted: (_) => _submit(),
        ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      ElevatedButton(onPressed: _submit, child: const Text('Add')),
    ],
  );
}
