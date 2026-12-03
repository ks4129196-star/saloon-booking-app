import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../core/realtime.dart';
import '../core/salon_visuals.dart';
import '../core/theme.dart';
import '../data/salon_repository.dart';
import '../models/profile.dart';
import '../models/salon.dart';
import '../payments/razorpay_checkout.dart';
import '../salons/salon_filters.dart' show ServiceTag;
import 'booking_confirmation_screen.dart';

/// How many days ahead customers can book (the server allows 14).
const bookingDays = 14;

/// Book Appointment: services, an optional stylist (chair), a date and a free
/// time from the server, the customer's details and the price (worked out by
/// the server, offers included). Pops with `true` once booked.
class BookingFormScreen extends StatefulWidget {
  const BookingFormScreen({
    super.key,
    required this.salon,
    required this.services,
    required this.profile,
  });

  final Salon salon;

  /// Services picked on the salon page; more can be added here.
  final List<Service> services;
  final Profile profile;

  @override
  State<BookingFormScreen> createState() => _BookingFormScreenState();
}

class _BookingFormScreenState extends State<BookingFormScreen> {
  final _repository = SalonRepository();
  final _form = GlobalKey<FormState>();
  late final _name = TextEditingController(text: widget.profile.fullName);
  final _phone = TextEditingController();
  final _notes = TextEditingController();

  late Salon _salon = widget.salon;
  late final Set<int> _serviceIds = {
    ...widget.services.map((s) => s.id),
    if (widget.services.isEmpty && widget.salon.services.isNotEmpty)
      widget.salon.services.first.id,
  };
  late DateTime _day = _today;
  int? _chairId; // null: any free chair
  DateTime? _start;
  bool _payOnline = false;
  bool _whatsappOptIn = false;

  List<AvailableSlot>? _slots;
  String? _slotsError;
  PriceQuote? _quote;
  bool _submitting = false;
  int _request = 0;
  int _quoteRequest = 0;

  StreamSubscription<RealtimeEvent>? _live;
  Timer? _liveReload;

  static DateTime get _today {
    final now = DateTime.now();
    return DateTime(now.year, now.month, now.day);
  }

  List<Service> get _services =>
      _salon.services.where((s) => _serviceIds.contains(s.id)).toList();
  int get _minutes => _services.fold(0, (sum, s) => sum + s.minutes);
  int get _subtotal => _services.fold(0, (sum, s) => sum + s.price);

  /// What will be charged: the server's quote once it is in.
  int get _total => _quote?.total ?? _subtotal;

  /// Times the chosen chair (or any chair) is free for the whole appointment.
  bool _fits(AvailableSlot slot) =>
      _chairId == null ? slot.available : slot.chairIds.contains(_chairId);

  @override
  void initState() {
    super.initState();
    _reloadAll();
    // Someone else booked or cancelled, or the owner changed chairs/prices.
    _live = Realtime.instance.events
        .where((event) => event.salonId == _salon.id)
        .listen((event) {
          if (!mounted) return;
          if (event.type == 'salon:deleted') {
            showAppMessage(context, 'This salon is no longer listed.');
            Navigator.of(context).pop();
            return;
          }
          if (event.type == 'salon:changed') {
            final fresh = Salon.fromJson(event.data)
              ..distance = _salon.distance;
            setState(() {
              _salon = fresh;
              _serviceIds.removeWhere(
                (id) => !fresh.services.any((s) => s.id == id),
              );
              if (_chairId != null &&
                  !fresh.chairs.any((c) => c.id == _chairId)) {
                _chairId = null;
              }
            });
            _loadQuote();
          }
          _liveReload?.cancel();
          _liveReload = Timer(const Duration(milliseconds: 400), _loadSlots);
        });
  }

  @override
  void dispose() {
    _live?.cancel();
    _liveReload?.cancel();
    _name.dispose();
    _phone.dispose();
    _notes.dispose();
    super.dispose();
  }

  void _reloadAll() {
    _loadSlots();
    _loadQuote();
  }

  Future<void> _loadQuote() async {
    final request = ++_quoteRequest;
    final ids = _serviceIds.toList();
    if (ids.isEmpty) {
      setState(() => _quote = null);
      return;
    }
    try {
      final quote = await _repository.fetchQuote(_salon.id, ids);
      if (mounted && request == _quoteRequest) setState(() => _quote = quote);
    } on RepositoryException {
      // Shown without a discount; the server still prices the booking.
      if (mounted && request == _quoteRequest) setState(() => _quote = null);
    }
  }

  Future<void> _loadSlots() async {
    final request = ++_request;
    final day = _day;
    if (_serviceIds.isEmpty) {
      setState(() {
        _slots = const [];
        _start = null;
      });
      return;
    }
    setState(() => _slotsError = null);
    try {
      final slots = await _repository.fetchAvailability(
        _salon.id,
        day,
        _minutes,
      );
      if (!mounted || request != _request) return;
      setState(() {
        _slots = slots;
        // The chosen time was just taken: ask for another.
        final start = _start;
        if (start != null && !slots.any((s) => s.start == start && _fits(s))) {
          _start = null;
          showAppMessage(context, 'That time is no longer free. Pick another.');
        }
      });
    } on RepositoryException catch (error) {
      if (!mounted || request != _request) return;
      setState(() => _slotsError = error.message);
    }
  }

  void _toggleService(Service s) {
    setState(() {
      if (_serviceIds.contains(s.id)) {
        _serviceIds.remove(s.id);
      } else {
        _serviceIds.add(s.id);
      }
      _slots = null;
    });
    _reloadAll();
  }

  void _pickDay(DateTime day) {
    if (day == _day) return;
    setState(() {
      _day = day;
      _start = null;
      _slots = null;
    });
    _loadSlots();
  }

  void _pickChair(int? chairId) {
    setState(() {
      _chairId = chairId;
      final start = _start;
      if (start != null &&
          !(_slots ?? const []).any((s) => s.start == start && _fits(s))) {
        _start = null;
      }
    });
  }

  Future<void> _submit() async {
    if (_serviceIds.isEmpty) {
      showAppMessage(context, 'Select at least one service.');
      return;
    }
    final start = _start;
    if (start == null) {
      showAppMessage(context, 'Pick a time slot.');
      return;
    }
    if (!_form.currentState!.validate()) return;

    setState(() => _submitting = true);
    try {
      // The server checks the salon, chair and time again and refuses a
      // double booking; nothing is confirmed until it says so.
      final (booking, payment) = await _repository.createBooking(
        salonId: _salon.id,
        slotStart: start,
        serviceIds: _serviceIds,
        payOnline: _payOnline,
        chairId: _chairId,
        customerName: _name.text.trim(),
        customerPhone: _phone.text.trim(),
        whatsappOptIn: _whatsappOptIn,
        notes: _notes.text.trim(),
      );
      if (!mounted) return;
      await Navigator.of(context).pushReplacement(
        MaterialPageRoute<bool>(
          builder: (_) => BookingConfirmationScreen(
            booking: booking,
            salon: _salon,
            profile: widget.profile,
            payment: payment,
          ),
        ),
        result: true,
      );
    } on RepositoryException catch (error) {
      if (!mounted) return;
      showAppMessage(context, error.message);
      setState(() => _start = null);
      _loadSlots();
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ready = _serviceIds.isNotEmpty && _start != null && !_submitting;
    return Scaffold(
      appBar: AppBar(title: const Text('Book Appointment')),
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
              onPressed: ready ? _submit : null,
              child: _submitting
                  ? const SizedBox(
                      width: 22,
                      height: 22,
                      child: CircularProgressIndicator(
                        strokeWidth: 2.4,
                        color: Colors.white,
                      ),
                    )
                  : Text(
                      _serviceIds.isEmpty
                          ? 'Select a service'
                          : _start == null
                          ? 'Pick a time · ₹$_total'
                          : '${_payOnline ? 'Pay & Confirm' : 'Confirm Booking'} · ₹$_total',
                    ),
            ),
          ),
        ),
      ),
      body: Form(
        key: _form,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.m + 4,
            AppSpacing.s,
            AppSpacing.m + 4,
            AppSpacing.l,
          ),
          children: [
            _salonHeader(),
            _title(
              'Select Service',
              action: _salon.services.length > 3 ? 'See All' : null,
              onAction: _allServices,
            ),
            _serviceCards(),
            if (_salon.chairs.length > 1) ...[
              _title('Select Staff (Optional)'),
              _staffRow(),
            ],
            _title('Select Date'),
            _dateRow(),
            _title(
              'Select Time Slot',
              note: _serviceIds.isEmpty ? null : '$_minutes min · live',
            ),
            _timeSlots(),
            _title('Your Details'),
            TextFormField(
              controller: _name,
              textCapitalization: TextCapitalization.words,
              textInputAction: TextInputAction.next,
              maxLength: 80,
              decoration: const InputDecoration(
                labelText: 'Name',
                prefixIcon: Icon(Icons.person_outline_rounded),
                counterText: '',
              ),
              validator: (v) => (v?.trim().isEmpty ?? true)
                  ? 'Enter the name the salon should call.'
                  : null,
            ),
            const SizedBox(height: AppSpacing.m),
            TextFormField(
              controller: _phone,
              keyboardType: TextInputType.phone,
              textInputAction: TextInputAction.next,
              maxLength: 20,
              inputFormatters: [
                FilteringTextInputFormatter.allow(RegExp(r'[0-9+()\- ]')),
              ],
              decoration: const InputDecoration(
                labelText: 'Phone (optional)',
                prefixIcon: Icon(Icons.call_outlined),
                counterText: '',
              ),
              validator: (v) {
                final digits = (v ?? '').replaceAll(RegExp(r'[^0-9]'), '');
                if (digits.isEmpty) {
                  return _whatsappOptIn
                      ? 'Enter a phone number for WhatsApp updates.'
                      : null;
                }
                return digits.length < (_whatsappOptIn ? 8 : 6) ||
                        digits.length > 15
                    ? 'Enter a valid phone number.'
                    : null;
              },
            ),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              value: _whatsappOptIn,
              controlAffinity: ListTileControlAffinity.leading,
              title: const Text('Send my booking updates on WhatsApp'),
              subtitle: const Text(
                'We will send a confirmation to this number when your booking is confirmed.',
              ),
              onChanged: (value) =>
                  setState(() => _whatsappOptIn = value ?? false),
            ),
            const SizedBox(height: AppSpacing.m),
            TextFormField(
              controller: _notes,
              maxLength: 500,
              minLines: 1,
              maxLines: 4,
              decoration: const InputDecoration(
                labelText: 'Notes for the stylist (optional)',
                prefixIcon: Icon(Icons.edit_note_rounded),
              ),
            ),
            if (onlinePaymentSupported) ...[
              _title('Payment'),
              SegmentedButton<bool>(
                showSelectedIcon: false,
                segments: const [
                  ButtonSegment(
                    value: false,
                    icon: Icon(Icons.storefront_rounded, size: 18),
                    label: Text('Pay at salon'),
                  ),
                  ButtonSegment(
                    value: true,
                    icon: Icon(Icons.credit_card_rounded, size: 18),
                    label: Text('Pay now'),
                  ),
                ],
                selected: {_payOnline},
                onSelectionChanged: (v) => setState(() => _payOnline = v.first),
              ),
            ],
            if (_serviceIds.isNotEmpty) ...[
              _title('Price Summary'),
              _priceSummary(),
            ],
          ],
        ),
      ),
    );
  }

  Widget _title(
    String text, {
    String? action,
    VoidCallback? onAction,
    String? note,
  }) => Padding(
    padding: const EdgeInsets.only(top: AppSpacing.l - 2, bottom: 10),
    child: Row(
      children: [
        Expanded(child: Text(text, style: AppText.display(16.5))),
        if (note != null) Text(note, style: AppText.muted),
        if (action != null)
          TextButton.icon(
            onPressed: onAction,
            iconAlignment: IconAlignment.end,
            icon: const Icon(Icons.arrow_forward_rounded, size: 16),
            label: Text(action),
            style: TextButton.styleFrom(
              visualDensity: VisualDensity.compact,
              padding: EdgeInsets.zero,
            ),
          ),
      ],
    ),
  );

  Widget _salonHeader() {
    return Row(
      children: [
        SizedBox(
          width: 92,
          height: 64,
          child: SalonPhoto(salon: _salon, radius: 12, iconSize: 22),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                _salon.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppText.display(17),
              ),
              const SizedBox(height: 3),
              Row(
                children: [
                  const Icon(
                    Icons.location_on_outlined,
                    size: 14,
                    color: AppColors.textSecondary,
                  ),
                  Text(fmtDistance(_salon.distance), style: AppText.muted),
                  const Text('  ·  ', style: AppText.muted),
                  Flexible(child: RatingRow(salon: _salon, size: 12)),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _serviceCards() {
    if (_salon.services.isEmpty) {
      return const Text(
        'This salon has not listed any services yet.',
        style: TextStyle(color: AppColors.textSecondary),
      );
    }
    // Selected first so they are always in view.
    final list = [
      ..._salon.services.where((s) => _serviceIds.contains(s.id)),
      ..._salon.services.where((s) => !_serviceIds.contains(s.id)),
    ];
    return SizedBox(
      height: 112,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        clipBehavior: Clip.none,
        itemCount: list.length,
        separatorBuilder: (_, _) => const SizedBox(width: 10),
        itemBuilder: (_, i) => _ServiceCard(
          service: list[i],
          selected: _serviceIds.contains(list[i].id),
          onTap: () => _toggleService(list[i]),
        ),
      ),
    );
  }

  Future<void> _allServices() async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) => SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.of(ctx).size.height * 0.75,
            ),
            child: ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.m,
                0,
                AppSpacing.m,
                AppSpacing.m,
              ),
              children: [
                Text('All services', style: AppText.display(18)),
                const SizedBox(height: AppSpacing.s),
                for (final s in _salon.services)
                  CheckboxListTile(
                    value: _serviceIds.contains(s.id),
                    title: Text(s.name),
                    subtitle: Text('${s.minutes} min', style: AppText.muted),
                    secondary: Text(
                      '₹${s.price}',
                      style: const TextStyle(fontWeight: FontWeight.w800),
                    ),
                    onChanged: (_) {
                      _toggleService(s);
                      setSheet(() {});
                    },
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _staffRow() {
    return SizedBox(
      height: 98,
      child: ListView(
        scrollDirection: Axis.horizontal,
        children: [
          _StaffAvatar(
            label: 'Any',
            icon: Icons.groups_rounded,
            selected: _chairId == null,
            onTap: () => _pickChair(null),
          ),
          for (final c in _salon.chairs)
            _StaffAvatar(
              label: c.name,
              status: c.status,
              selected: _chairId == c.id,
              onTap: () => _pickChair(c.id),
            ),
        ],
      ),
    );
  }

  Widget _dateRow() {
    return SizedBox(
      height: 58,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: bookingDays,
        separatorBuilder: (_, _) => const SizedBox(width: AppSpacing.s),
        itemBuilder: (context, i) {
          final day = DateTime(_today.year, _today.month, _today.day + i);
          final selected = day == _day;
          return _ChoiceBox(
            selected: selected,
            onTap: () => _pickDay(day),
            width: 66,
            semantics: fmtDay(day, DateTime.now()),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  i == 0 ? 'Today' : fmtWeekday(day),
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: selected ? Colors.white : AppColors.textPrimary,
                  ),
                ),
                Text(
                  '${fmtMonth(day)} ${day.day}',
                  style: TextStyle(
                    fontSize: 12,
                    color: selected ? Colors.white : AppColors.textSecondary,
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _timeSlots() {
    if (_serviceIds.isEmpty) {
      return const Text(
        'Select a service to see free times.',
        style: TextStyle(color: AppColors.textSecondary),
      );
    }
    final slots = _slots;
    if (_slotsError != null && slots == null) {
      return Row(
        children: [
          Expanded(
            child: Text(
              _slotsError!,
              style: const TextStyle(color: AppColors.textSecondary),
            ),
          ),
          TextButton(onPressed: _loadSlots, child: const Text('Try again')),
        ],
      );
    }
    if (slots == null) {
      return const Padding(
        padding: EdgeInsets.all(AppSpacing.m),
        child: Center(child: CircularProgressIndicator()),
      );
    }
    if (_salon.chairs.isEmpty) {
      return const Text(
        'This salon is not taking bookings right now.',
        style: TextStyle(color: AppColors.textSecondary),
      );
    }
    final free = slots.where(_fits).toList();
    if (free.isEmpty) {
      return Text(
        slots.isEmpty
            ? (_day == _today
                  ? 'No more times today. Try another day.'
                  : 'No times this day: the salon is closed or these '
                        'services run past closing time.')
            : 'Fully booked this day. Try another day'
                  '${_chairId == null ? '' : ' or any staff'}.',
        style: const TextStyle(color: AppColors.textSecondary),
      );
    }
    final showChairs = _chairId == null && _salon.chairs.length > 1;
    return Wrap(
      spacing: AppSpacing.s,
      runSpacing: AppSpacing.s,
      children: [
        for (final slot in free)
          _ChoiceBox(
            selected: slot.start == _start,
            onTap: () => setState(() => _start = slot.start),
            width: 98,
            semantics:
                '${fmtDateTime(slot.start)}, ${slot.chairIds.length} free',
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 9),
              child: Column(
                children: [
                  Text(
                    fmtDateTime(slot.start),
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      color: slot.start == _start
                          ? Colors.white
                          : AppColors.textPrimary,
                    ),
                  ),
                  if (showChairs)
                    Text(
                      '${slot.chairIds.length} free',
                      style: TextStyle(
                        fontSize: 10.5,
                        color: slot.start == _start
                            ? Colors.white
                            : AppColors.success,
                      ),
                    ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  Widget _priceSummary() {
    final quote = _quote;
    Widget line(
      String label,
      String value, {
      Color? color,
      bool bold = false,
    }) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: TextStyle(
                color: color ?? AppColors.textSecondary,
                fontWeight: bold ? FontWeight.w800 : FontWeight.w500,
                fontSize: bold ? 16 : 14,
              ),
            ),
          ),
          Text(
            value,
            style: TextStyle(
              color: color ?? AppColors.textPrimary,
              fontWeight: bold ? FontWeight.w900 : FontWeight.w600,
              fontSize: bold ? 18 : 14,
            ),
          ),
        ],
      ),
    );
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.m),
        child: Column(
          children: [
            for (final s in _services) line(s.name, '₹${s.price}'),
            const Divider(height: 20),
            line('Subtotal', '₹${quote?.subtotal ?? _subtotal}'),
            line(
              quote?.offer == null
                  ? 'Discount'
                  : 'Discount (${quote!.offer!.title})',
              quote == null || quote.discount == 0
                  ? '₹0'
                  : '– ₹${quote.discount}',
              color: (quote?.discount ?? 0) > 0 ? AppColors.success : null,
            ),
            const Divider(height: 20),
            line(
              'Total payable',
              '₹$_total',
              color: AppColors.textPrimary,
              bold: true,
            ),
            const SizedBox(height: 4),
            Text(
              _payOnline
                  ? 'You pay online now with Razorpay.'
                  : 'You pay at the salon after your service.',
              style: AppText.muted,
            ),
          ],
        ),
      ),
    );
  }
}

class _ServiceCard extends StatelessWidget {
  const _ServiceCard({
    required this.service,
    required this.selected,
    required this.onTap,
  });

  final Service service;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selected,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            AnimatedContainer(
              duration: const Duration(milliseconds: 150),
              width: 112,
              height: 108,
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: selected ? AppColors.tint : AppColors.surface,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: selected ? AppColors.gold : AppColors.divider,
                  width: selected ? 1.6 : 1,
                ),
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(
                    ServiceTag.of(service)?.icon ?? Icons.spa_outlined,
                    size: 28,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    service.name,
                    maxLines: 2,
                    textAlign: TextAlign.center,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 12.5,
                      height: 1.15,
                    ),
                  ),
                  Text(
                    '₹${service.price}',
                    style: const TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 13,
                    ),
                  ),
                ],
              ),
            ),
            if (selected)
              const Positioned(
                right: -4,
                top: -4,
                child: CircleAvatar(
                  radius: 11,
                  backgroundColor: AppColors.gold,
                  child: Icon(
                    Icons.check_rounded,
                    size: 15,
                    color: Colors.white,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// A stylist (chair) as a round avatar with their initials, or "Any".
class _StaffAvatar extends StatelessWidget {
  const _StaffAvatar({
    required this.label,
    required this.selected,
    required this.onTap,
    this.icon,
    this.status,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final IconData? icon;
  final ChairStatus? status;

  String get _initials {
    final words = label.split(RegExp(r'\s+')).where((w) => w.isNotEmpty);
    return words.take(2).map((w) => w.characters.first.toUpperCase()).join();
  }

  @override
  Widget build(BuildContext context) {
    final dot = switch (status) {
      ChairStatus.free => AppColors.success,
      ChairStatus.busy => AppColors.warning,
      ChairStatus.onBreak => AppColors.textSecondary,
      null => null,
    };
    return Semantics(
      button: true,
      selected: selected,
      label: '$label${status == null ? '' : ', ${status!.label}'}',
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(40),
        child: SizedBox(
          width: 76,
          child: Column(
            children: [
              Stack(
                clipBehavior: Clip.none,
                children: [
                  Container(
                    width: 60,
                    height: 60,
                    padding: const EdgeInsets.all(3),
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: selected ? AppColors.gold : AppColors.divider,
                        width: selected ? 2.4 : 1.2,
                      ),
                    ),
                    child: CircleAvatar(
                      backgroundColor: selected
                          ? AppColors.tint
                          : AppColors.cardHigh,
                      foregroundColor: selected
                          ? AppColors.gold
                          : AppColors.textPrimary,
                      child: icon != null
                          ? Icon(icon)
                          : Text(
                              _initials,
                              style: const TextStyle(
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                    ),
                  ),
                  if (selected)
                    const Positioned(
                      right: -2,
                      top: -2,
                      child: CircleAvatar(
                        radius: 10,
                        backgroundColor: AppColors.gold,
                        child: Icon(
                          Icons.check_rounded,
                          size: 13,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  if (dot != null)
                    Positioned(
                      right: 2,
                      bottom: 2,
                      child: Container(
                        width: 13,
                        height: 13,
                        decoration: BoxDecoration(
                          color: dot,
                          shape: BoxShape.circle,
                          border: Border.all(color: Colors.white, width: 2),
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 5),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A rounded box that turns red when selected (dates, times).
class _ChoiceBox extends StatelessWidget {
  const _ChoiceBox({
    required this.selected,
    required this.onTap,
    required this.child,
    required this.width,
    required this.semantics,
  });

  final bool selected;
  final VoidCallback onTap;
  final Widget child;
  final double width;
  final String semantics;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selected,
      label: semantics,
      child: ExcludeSemantics(
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(12),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            width: width,
            decoration: BoxDecoration(
              color: selected ? AppColors.gold : AppColors.surface,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: selected ? AppColors.gold : AppColors.divider,
              ),
            ),
            child: child,
          ),
        ),
      ),
    );
  }
}
