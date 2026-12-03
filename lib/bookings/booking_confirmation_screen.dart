import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/salon_visuals.dart';
import '../core/theme.dart';
import '../data/salon_repository.dart';
import '../models/profile.dart';
import '../models/salon.dart';
import '../payments/razorpay_checkout.dart';
import '../shell/app_shell.dart' show openAppTab, AppTab;

/// Shown after the server has created a booking.
///
/// Pay-at-salon bookings are confirmed already. For online payment it opens
/// Razorpay straight away and shows "Booking Confirmed" only once the server
/// has verified the payment. If paying fails the same order can be retried,
/// so no second booking is made; the slot stays held for 15 minutes.
class BookingConfirmationScreen extends StatefulWidget {
  const BookingConfirmationScreen({
    super.key,
    required this.booking,
    required this.salon,
    required this.profile,
    this.payment,
  });

  final Booking booking;
  final Salon salon;
  final Profile profile;

  /// Razorpay order for an online payment; null for pay at salon.
  final PaymentRequest? payment;

  @override
  State<BookingConfirmationScreen> createState() =>
      _BookingConfirmationScreenState();
}

enum _Stage { paying, failed, confirmed }

class _BookingConfirmationScreenState extends State<BookingConfirmationScreen>
    with SingleTickerProviderStateMixin {
  final _repository = SalonRepository();
  late _Stage _stage = widget.payment == null
      ? _Stage.confirmed
      : _Stage.paying;
  bool _paid = false;
  String? _paymentError;
  late final AnimationController _pop = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 650),
  );

  Booking get b => widget.booking;

  @override
  void initState() {
    super.initState();
    if (_stage == _Stage.confirmed) {
      _pop.forward();
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) => _pay());
    }
  }

  @override
  void dispose() {
    _pop.dispose();
    super.dispose();
  }

  Future<void> _pay() async {
    setState(() {
      _stage = _Stage.paying;
      _paymentError = null;
    });
    final result = await openRazorpayCheckout(widget.payment!);
    if (!mounted) return;
    if (!result.succeeded) {
      setState(() {
        _stage = _Stage.failed;
        _paymentError = result.error;
      });
      return;
    }
    try {
      await _repository.verifyPayment(
        orderId: result.orderId!,
        paymentId: result.paymentId!,
        signature: result.signature!,
      );
      if (!mounted) return;
      setState(() {
        _paid = true;
        _stage = _Stage.confirmed;
      });
      _pop.forward(from: 0);
    } on RepositoryException catch (error) {
      if (!mounted) return;
      setState(() {
        _stage = _Stage.failed;
        _paymentError = error.message;
      });
    }
  }

  String get _when =>
      '${fmtWeekday(b.slotStart)}, ${fmtMonth(b.slotStart)} ${b.slotStart.day} '
      'at ${fmtDateTime(b.slotStart)}';

  String get _shortId =>
      b.id.length > 8 ? b.id.substring(0, 8).toUpperCase() : b.id;

  void _share() {
    SharePlus.instance.share(
      ShareParams(
        subject: 'My BarberLive booking',
        text:
            'Booked at ${widget.salon.name} for $_when.\n'
            '${b.services.map((s) => s.name).join(', ')}\n'
            '${widget.salon.address}\n'
            'Booking ID: $_shortId',
      ),
    );
  }

  Future<void> _addToCalendar() async {
    String stamp(DateTime t) {
      final u = t.toUtc();
      String two(int n) => n.toString().padLeft(2, '0');
      return '${u.year}${two(u.month)}${two(u.day)}T'
          '${two(u.hour)}${two(u.minute)}00Z';
    }

    final uri = Uri.https('calendar.google.com', '/calendar/render', {
      'action': 'TEMPLATE',
      'text': 'Salon: ${widget.salon.name}',
      'dates': '${stamp(b.slotStart)}/${stamp(b.end)}',
      'details':
          '${b.services.map((s) => s.name).join(', ')}\nBooking ID: $_shortId',
      'location': widget.salon.address,
    });
    final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!ok && mounted) showAppMessage(context, 'Could not open the calendar.');
  }

  void _goToBookings() => openAppTab(context, AppTab.bookings);

  @override
  Widget build(BuildContext context) {
    return PopScope(
      // Leaving mid-payment keeps the hold; say where to find it.
      onPopInvokedWithResult: (didPop, _) {
        if (didPop && _stage == _Stage.failed) {
          showAppMessage(
            context,
            'Your slot is held for 15 minutes. Finish paying from My Bookings.',
          );
        }
      },
      child: Scaffold(
        appBar: AppBar(
          leading: IconButton(
            tooltip: 'Close',
            icon: const Icon(Icons.close_rounded),
            onPressed: () => Navigator.pop(context, true),
          ),
        ),
        bottomNavigationBar: _stage == _Stage.paying
            ? null
            : Container(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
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
                      onPressed: _stage == _Stage.failed ? _pay : _goToBookings,
                      child: Text(
                        _stage == _Stage.failed
                            ? 'Retry Payment · ₹${b.total}'
                            : 'Go to My Bookings',
                      ),
                    ),
                  ),
                ),
              ),
        body: switch (_stage) {
          _Stage.paying => const Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                CircularProgressIndicator(),
                SizedBox(height: 16),
                Text('Waiting for your payment…'),
                SizedBox(height: 4),
                Text('Your slot is held while you pay.', style: AppText.muted),
              ],
            ),
          ),
          _Stage.failed => _failed(),
          _Stage.confirmed => _confirmed(),
        },
      ),
    );
  }

  Widget _failed() {
    return ListView(
      padding: const EdgeInsets.all(AppSpacing.l),
      children: [
        const SizedBox(height: AppSpacing.l),
        const Center(
          child: CircleAvatar(
            radius: 46,
            backgroundColor: Color(0xFFFFF4E0),
            child: Icon(
              Icons.payments_outlined,
              size: 46,
              color: AppColors.warning,
            ),
          ),
        ),
        const SizedBox(height: AppSpacing.l),
        Text(
          'Payment not completed',
          textAlign: TextAlign.center,
          style: AppText.display(24),
        ),
        const SizedBox(height: AppSpacing.s),
        Text(
          '${_paymentError ?? 'The payment did not go through.'}\n'
          'Your slot for $_when is held for 15 minutes. Retry to pay for this '
          'same booking — you will not be charged twice.',
          textAlign: TextAlign.center,
          style: const TextStyle(color: AppColors.textSecondary, height: 1.4),
        ),
        const SizedBox(height: AppSpacing.l),
        _salonCard(),
        const SizedBox(height: AppSpacing.m),
        _details(paymentLabel: 'Not paid', paymentColor: AppColors.warning),
      ],
    );
  }

  Widget _confirmed() {
    final paidOnline = _paid || b.paid;
    return ListView(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.l,
        0,
        AppSpacing.l,
        AppSpacing.l,
      ),
      children: [
        SizedBox(
          height: 170,
          child: Stack(
            alignment: Alignment.center,
            children: [
              const Positioned.fill(child: _Confetti()),
              ScaleTransition(
                scale: CurvedAnimation(parent: _pop, curve: Curves.elasticOut),
                child: Container(
                  width: 110,
                  height: 110,
                  decoration: const BoxDecoration(
                    color: AppColors.success,
                    shape: BoxShape.circle,
                    boxShadow: [
                      BoxShadow(
                        color: Color(0x5522C55E),
                        blurRadius: 24,
                        offset: Offset(0, 8),
                      ),
                    ],
                  ),
                  child: const Icon(
                    Icons.check_rounded,
                    size: 70,
                    color: Colors.white,
                  ),
                ),
              ),
            ],
          ),
        ),
        Text(
          'Booking Confirmed!',
          textAlign: TextAlign.center,
          style: AppText.display(26),
        ),
        const SizedBox(height: AppSpacing.s),
        Text(
          'Your appointment has been booked\nfor $_when',
          textAlign: TextAlign.center,
          style: const TextStyle(
            color: AppColors.textSecondary,
            fontSize: 15,
            height: 1.4,
          ),
        ),
        if (paidOnline) ...[
          const SizedBox(height: AppSpacing.s),
          const Center(
            child: Chip(
              avatar: Icon(
                Icons.verified_rounded,
                size: 18,
                color: AppColors.success,
              ),
              label: Text('Payment Successful'),
            ),
          ),
        ],
        const SizedBox(height: AppSpacing.l - 4),
        _salonCard(),
        const SizedBox(height: AppSpacing.l - 4),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: [
            _action(Icons.share_outlined, 'Share', _share),
            _action(
              Icons.calendar_month_outlined,
              'Add to Calendar',
              _addToCalendar,
            ),
            _action(
              Icons.refresh_rounded,
              'Book Again',
              () => Navigator.pop(context, true),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.l - 4),
        _details(
          paymentLabel: paidOnline
              ? 'Paid online'
              : (b.paymentMethod == 'online' ? 'Pending' : 'Pay at salon'),
          paymentColor: paidOnline ? AppColors.success : AppColors.textPrimary,
        ),
      ],
    );
  }

  Widget _salonCard() {
    final s = widget.salon;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          children: [
            SizedBox(
              width: 96,
              height: 76,
              child: SalonPhoto(salon: s, radius: 12, iconSize: 24),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    s.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppText.display(16),
                  ),
                  const SizedBox(height: 2),
                  Row(
                    children: [
                      Text(fmtDistance(s.distance), style: AppText.muted),
                      const Text('  ·  ', style: AppText.muted),
                      Flexible(child: RatingRow(salon: s, size: 12)),
                    ],
                  ),
                  const SizedBox(height: 4),
                  InkWell(
                    onTap: _showDetails,
                    child: const Padding(
                      padding: EdgeInsets.symmetric(vertical: 4),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            'View Details',
                            style: TextStyle(
                              color: AppColors.gold,
                              fontWeight: FontWeight.w700,
                              decoration: TextDecoration.underline,
                              decorationColor: AppColors.gold,
                            ),
                          ),
                          SizedBox(width: 3),
                          Icon(
                            Icons.arrow_forward_rounded,
                            size: 16,
                            color: AppColors.gold,
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _showDetails() {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (_) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('Booking details', style: AppText.display(18)),
              const SizedBox(height: 12),
              _details(
                paymentLabel: _paid || b.paid
                    ? 'Paid online'
                    : (b.paymentMethod == 'online'
                          ? 'Not paid'
                          : 'Pay at salon'),
                paymentColor: _paid || b.paid
                    ? AppColors.success
                    : AppColors.textPrimary,
              ),
              if (widget.salon.address.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text(widget.salon.address, style: AppText.muted),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _details({required String paymentLabel, required Color paymentColor}) {
    Widget row(String k, String v, {Color? color, bool bold = false}) =>
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 5),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 110,
                child: Text(
                  k,
                  style: const TextStyle(color: AppColors.textSecondary),
                ),
              ),
              Expanded(
                child: Text(
                  v,
                  textAlign: TextAlign.right,
                  style: TextStyle(
                    fontWeight: bold ? FontWeight.w900 : FontWeight.w600,
                    fontSize: bold ? 16 : 14,
                    color: color,
                  ),
                ),
              ),
            ],
          ),
        );
    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        child: Column(
          children: [
            row('Booking ID', _shortId),
            row('Date', '${fmtWeekday(b.slotStart)}, ${fmtDate(b.slotStart)}'),
            row('Time', '${fmtDateTime(b.slotStart)} – ${fmtDateTime(b.end)}'),
            if (b.chairName != null) row('Staff / chair', b.chairName!),
            row('Services', b.services.map((s) => s.name).join(', ')),
            if (b.discount > 0)
              row(
                'Discount',
                '– ₹${b.discount}${b.offerTitle.isEmpty ? '' : ' (${b.offerTitle})'}',
                color: AppColors.success,
              ),
            row('Total', '₹${b.total}', bold: true),
            row('Payment', paymentLabel, color: paymentColor),
          ],
        ),
      ),
    );
  }

  Widget _action(IconData icon, String label, VoidCallback onTap) {
    return InkWell(
      borderRadius: BorderRadius.circular(16),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.all(6),
        child: Column(
          children: [
            Container(
              width: 54,
              height: 54,
              decoration: const BoxDecoration(
                color: AppColors.surface,
                shape: BoxShape.circle,
                boxShadow: AppColors.cardShadow,
              ),
              child: Icon(icon, color: AppColors.textPrimary),
            ),
            const SizedBox(height: 6),
            Text(
              label,
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
            ),
          ],
        ),
      ),
    );
  }
}

/// Little coloured dots around the success tick.
class _Confetti extends StatelessWidget {
  const _Confetti();

  @override
  Widget build(BuildContext context) =>
      CustomPaint(painter: _ConfettiPainter());
}

class _ConfettiPainter extends CustomPainter {
  static const _colors = [
    Color(0xFFE50920),
    Color(0xFF3B82F6),
    Color(0xFFF59E0B),
    Color(0xFF22C55E),
    Color(0xFFA855F7),
  ];

  @override
  void paint(Canvas canvas, Size size) {
    final rnd = math.Random(7);
    final c = size.center(Offset.zero);
    for (var i = 0; i < 34; i++) {
      final angle = rnd.nextDouble() * math.pi * 2;
      final dist = 70 + rnd.nextDouble() * (size.width / 2 - 70);
      final p =
          c + Offset(math.cos(angle) * dist, math.sin(angle) * dist * 0.55);
      final paint = Paint()..color = _colors[i % _colors.length];
      canvas.save();
      canvas.translate(p.dx, p.dy);
      canvas.rotate(angle);
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          const Rect.fromLTWH(-3, -1.5, 6, 3),
          const Radius.circular(1),
        ),
        paint,
      );
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
