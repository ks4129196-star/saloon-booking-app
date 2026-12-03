class SalonReview {
  const SalonReview({
    required this.id,
    required this.rating,
    required this.comment,
    required this.customerName,
    required this.createdAt,
  });

  final String id;
  final int rating;
  final String comment;
  final String customerName;
  final DateTime createdAt;

  factory SalonReview.fromJson(Map<String, dynamic> json) => SalonReview(
    id: json['id'] as String,
    rating: (json['rating'] as num).toInt(),
    comment: json['comment'] as String? ?? '',
    customerName: json['customer_name'] as String? ?? 'Verified customer',
    createdAt: DateTime.parse(json['created_at'] as String).toLocal(),
  );
}

class ReportRecord {
  const ReportRecord({
    required this.id,
    required this.subject,
    required this.message,
    required this.status,
    required this.adminNotes,
    required this.createdAt,
    required this.customerEmail,
    this.salonName,
    this.salonId,
    this.bookingId,
  });

  final String id;
  final String subject;
  final String message;
  final String status;
  final String adminNotes;
  final DateTime createdAt;
  final String customerEmail;
  final String? salonName;
  final int? salonId;
  final String? bookingId;

  factory ReportRecord.fromJson(Map<String, dynamic> json) {
    final salon = json['salon'];
    final customer = json['customer'];
    final booking = json['booking'];
    return ReportRecord(
      id: json['id'] as String,
      subject: json['subject'] as String,
      message: json['message'] as String,
      status: json['status'] as String,
      adminNotes: json['admin_notes'] as String? ?? '',
      createdAt: DateTime.parse(json['created_at'] as String).toLocal(),
      customerEmail: customer is Map ? customer['email'] as String? ?? '' : '',
      salonName: salon is Map ? salon['name'] as String? : null,
      salonId: salon is Map ? (salon['id'] as num?)?.toInt() : null,
      bookingId: booking is Map ? booking['id'] as String? : null,
    );
  }
}

class SubscriptionRecord {
  const SubscriptionRecord({
    required this.salonId,
    required this.salonName,
    required this.ownerEmail,
    required this.planName,
    required this.monthlyPrice,
    required this.status,
    required this.trialEndsAt,
    required this.currentPeriodEnd,
    required this.adminNote,
  });

  final int salonId;
  final String salonName;
  final String ownerEmail;
  final String planName;
  final int monthlyPrice;
  final String status;
  final DateTime trialEndsAt;
  final DateTime? currentPeriodEnd;
  final String adminNote;

  factory SubscriptionRecord.fromJson(Map<String, dynamic> json) {
    final owner = json['owner'];
    return SubscriptionRecord(
      salonId: (json['salon_id'] as num).toInt(),
      salonName: json['salon_name'] as String? ?? '',
      ownerEmail: owner is Map ? owner['email'] as String? ?? '' : '',
      planName: json['plan_name'] as String? ?? 'Salon Finder',
      monthlyPrice: (json['monthly_price'] as num?)?.toInt() ?? 499,
      status: json['status'] as String? ?? 'expired',
      trialEndsAt: DateTime.parse(json['trial_ends_at'] as String).toLocal(),
      currentPeriodEnd: DateTime.tryParse(
        json['current_period_end'] as String? ?? '',
      )?.toLocal(),
      adminNote: json['admin_note'] as String? ?? '',
    );
  }
}

class AnalyticsPeriod {
  const AnalyticsPeriod({
    required this.confirmedAppointments,
    required this.bookingValue,
    required this.paidOnline,
    required this.completedWalkIns,
    required this.walkInServiceValue,
  });

  final int confirmedAppointments;
  final int bookingValue;
  final int paidOnline;
  final int completedWalkIns;
  final int walkInServiceValue;

  factory AnalyticsPeriod.fromJson(Map<String, dynamic> json) =>
      AnalyticsPeriod(
        confirmedAppointments: (json['confirmed_appointments'] as num).toInt(),
        bookingValue: (json['confirmed_booking_value'] as num).toInt(),
        paidOnline: (json['paid_online'] as num).toInt(),
        completedWalkIns: (json['completed_walk_ins'] as num).toInt(),
        walkInServiceValue: (json['completed_walk_in_service_value'] as num)
            .toInt(),
      );
}

class SalonAnalytics {
  const SalonAnalytics({
    required this.today,
    required this.last7Days,
    required this.last30Days,
  });

  final AnalyticsPeriod today;
  final AnalyticsPeriod last7Days;
  final AnalyticsPeriod last30Days;

  factory SalonAnalytics.fromJson(Map<String, dynamic> json) => SalonAnalytics(
    today: AnalyticsPeriod.fromJson(json['today'] as Map<String, dynamic>),
    last7Days: AnalyticsPeriod.fromJson(
      json['last_7_days'] as Map<String, dynamic>,
    ),
    last30Days: AnalyticsPeriod.fromJson(
      json['last_30_days'] as Map<String, dynamic>,
    ),
  );
}
