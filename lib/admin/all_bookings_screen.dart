import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../bookings/my_bookings_screen.dart'
    show BookingTile, confirmCancelBooking;
import '../core/realtime.dart';
import '../core/theme.dart';
import '../data/salon_repository.dart';
import '../models/profile.dart';
import '../models/salon.dart';

/// Admin-only: bookings across every salon, newest appointment first, with a
/// status filter. Admins can cancel any active booking.
class AllBookingsScreen extends StatefulWidget {
  const AllBookingsScreen({super.key, required this.profile});

  final Profile profile;

  @override
  State<AllBookingsScreen> createState() => _AllBookingsScreenState();
}

class _AllBookingsScreenState extends State<AllBookingsScreen> {
  static const _filters = <(String?, String)>[
    (null, 'All'),
    ('confirmed', 'Confirmed'),
    ('pending_payment', 'Awaiting payment'),
    ('cancelled', 'Cancelled'),
    ('expired', 'Expired'),
  ];

  final _repository = SalonRepository();
  List<Booking>? _bookings;
  String? _error;
  String? _status;
  String _query = '';
  StreamSubscription<RealtimeEvent>? _live;
  Timer? _liveReload;

  @override
  void initState() {
    super.initState();
    _load();
    // Bookings change live; refresh at most once a second.
    _live = Realtime.instance.events.listen((_) {
      _liveReload?.cancel();
      _liveReload = Timer(const Duration(seconds: 1), () {
        if (mounted) _load();
      });
    });
  }

  @override
  void dispose() {
    _live?.cancel();
    _liveReload?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    final status = _status;
    try {
      final bookings = await _repository.fetchAllBookings(status: status);
      if (!mounted || status != _status) return;
      setState(() {
        _bookings = bookings;
        _error = null;
      });
    } on RepositoryException catch (error) {
      if (!mounted) return;
      setState(() => _error = error.message);
    }
  }

  void _setStatus(String? status) {
    if (status == _status) return;
    setState(() {
      _status = status;
      _bookings = null;
    });
    _load();
  }

  Future<void> _cancel(Booking booking) async {
    if (!await confirmCancelBooking(context, booking) || !mounted) return;
    try {
      await _repository.cancelBooking(booking.id);
      if (!mounted) return;
      showAppMessage(
        context,
        booking.paid
            ? 'Booking cancelled. It was paid online: refund it from the '
                  'Razorpay dashboard.'
            : 'Booking cancelled.',
      );
      await _load();
    } on RepositoryException catch (error) {
      if (mounted) showAppMessage(context, error.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final q = _query.trim().toLowerCase();
    final visible = (_bookings ?? const <Booking>[])
        .where(
          (b) =>
              q.isEmpty ||
              b.salonName.toLowerCase().contains(q) ||
              b.customerLabel.toLowerCase().contains(q) ||
              b.customerEmail.toLowerCase().contains(q) ||
              b.customerPhone.contains(q),
        )
        .toList();

    return Scaffold(
      appBar: AppBar(title: const Text('All bookings')),
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.m,
                AppSpacing.s,
                AppSpacing.m,
                AppSpacing.s,
              ),
              child: TextField(
                onChanged: (v) => setState(() => _query = v),
                decoration: const InputDecoration(
                  hintText: 'Search salon, customer, email or phone',
                  prefixIcon: Icon(Icons.search),
                  contentPadding: EdgeInsets.zero,
                ),
              ),
            ),
            SizedBox(
              height: 42,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: AppSpacing.m),
                children: [
                  for (final (value, label) in _filters)
                    Padding(
                      padding: const EdgeInsets.only(right: AppSpacing.s),
                      child: ChoiceChip(
                        label: Text(label),
                        selected: _status == value,
                        onSelected: (_) => _setStatus(value),
                      ),
                    ),
                ],
              ),
            ),
            Expanded(
              child: _bookings == null
                  ? Center(
                      child: _error == null
                          ? const CircularProgressIndicator(
                              color: AppColors.gold,
                            )
                          : Text(
                              _error!,
                              style: const TextStyle(
                                color: AppColors.textSecondary,
                              ),
                            ),
                    )
                  : RefreshIndicator(
                      color: AppColors.gold,
                      backgroundColor: AppColors.surface,
                      onRefresh: _load,
                      child: visible.isEmpty
                          ? ListView(
                              children: const [
                                Padding(
                                  padding: EdgeInsets.only(top: 120),
                                  child: Text(
                                    'No bookings here.',
                                    textAlign: TextAlign.center,
                                    style: TextStyle(
                                      color: AppColors.textSecondary,
                                    ),
                                  ),
                                ),
                              ],
                            )
                          : ListView.builder(
                              padding: const EdgeInsets.all(AppSpacing.m),
                              itemCount: visible.length,
                              itemBuilder: (_, i) {
                                final b = visible[i];
                                return BookingTile(
                                  booking: b,
                                  now: now,
                                  title: '${b.salonName} · ${b.customerLabel}',
                                  onCancel: b.active ? () => _cancel(b) : null,
                                );
                              },
                            ),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
