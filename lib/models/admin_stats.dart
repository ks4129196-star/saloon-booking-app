/// Headline numbers for the admin dashboard (`GET /admin/stats`).
class AdminStats {
  const AdminStats({
    required this.customers,
    required this.shopkeepers,
    required this.admins,
    required this.staff,
    required this.salons,
    required this.salonsWithoutOwner,
    required this.confirmedBookings,
    required this.cancelledBookings,
    required this.pendingPayments,
    required this.bookingsToday,
    required this.revenuePaidOnline,
    required this.refundsDue,
    required this.openReports,
    required this.activeSubscriptions,
    required this.trialSubscriptions,
  });

  final int customers;
  final int shopkeepers;
  final int admins;
  final int staff;
  final int salons;
  final int salonsWithoutOwner;
  final int confirmedBookings;
  final int cancelledBookings;
  final int pendingPayments;

  /// Confirmed appointments today.
  final int bookingsToday;

  /// INR paid through Razorpay, all time.
  final int revenuePaidOnline;

  /// Paid online then cancelled; refund from the Razorpay dashboard.
  final int refundsDue;
  final int openReports;
  final int activeSubscriptions;
  final int trialSubscriptions;

  int get users => customers + shopkeepers + admins + staff;

  factory AdminStats.fromJson(Map<String, dynamic> json) {
    int n(Map<String, dynamic>? m, String key) =>
        (m?[key] as num?)?.toInt() ?? 0;
    final users = json['users'] as Map<String, dynamic>?;
    final salons = json['salons'] as Map<String, dynamic>?;
    final bookings = json['bookings'] as Map<String, dynamic>?;
    final subscriptions = json['subscriptions'] as Map<String, dynamic>?;
    return AdminStats(
      customers: n(users, 'customer'),
      shopkeepers: n(users, 'owner'),
      admins: n(users, 'admin'),
      staff: n(users, 'staff'),
      salons: n(salons, 'total'),
      salonsWithoutOwner: n(salons, 'without_owner'),
      confirmedBookings: n(bookings, 'confirmed'),
      cancelledBookings: n(bookings, 'cancelled') + n(bookings, 'expired'),
      pendingPayments: n(bookings, 'pending_payment'),
      bookingsToday: n(bookings, 'today'),
      revenuePaidOnline: n(json, 'revenue_paid_online'),
      refundsDue: n(json, 'refunds_due'),
      openReports: n(json, 'reports_open'),
      activeSubscriptions: n(subscriptions, 'active'),
      trialSubscriptions: n(subscriptions, 'trial'),
    );
  }
}
