import '../core/api_client.dart';
import '../models/admin_stats.dart';
import '../models/profile.dart';
import '../models/salon.dart';

class RepositoryException implements Exception {
  const RepositoryException(this.message, {this.code});

  final String message;

  /// The server's error code, e.g. `appointment_clash`.
  final String? code;

  @override
  String toString() => message;
}

/// Razorpay Checkout details for a booking paid online.
class PaymentRequest {
  const PaymentRequest({
    required this.keyId,
    required this.orderId,
    required this.amount,
    required this.currency,
    required this.name,
    required this.email,
  });

  final String keyId;
  final String orderId;
  final int amount; // paise
  final String currency;
  final String name;
  final String email;

  factory PaymentRequest.fromJson(Map<String, dynamic> json) => PaymentRequest(
    keyId: json['key_id'] as String,
    orderId: json['order_id'] as String,
    amount: (json['amount'] as num).toInt(),
    currency: json['currency'] as String,
    name: json['name'] as String,
    email: json['prefill_email'] as String,
  );
}

/// All reads and writes for salons, bookings and profiles, through the
/// Salon Finder API. The server enforces every permission; a request the
/// user is not allowed to make fails here no matter what the UI shows.
class SalonRepository {
  SalonRepository([ApiClient? api]) : _api = api ?? ApiClient.instance;

  final ApiClient _api;

  // -------------------------------- Profiles ---------------------------------

  /// The signed-in user's profile ([userId] is checked against it).
  Future<Profile> fetchProfile(String userId) => _guard(() async {
    final profile = Profile.fromJson(await _map(_api.get('/me')));
    if (profile.id != userId) {
      throw const RepositoryException('Please sign in again.');
    }
    return profile;
  });

  Future<void> updateMobileNumber(String phone) =>
      _guard(() => _api.patch('/me', {'phone': phone}));

  /// Admins only.
  Future<List<Profile>> fetchProfiles() => _guard(
    () async =>
        (await _list(_api.get('/admin/users'))).map(Profile.fromJson).toList(),
  );

  /// Admin only: deletes the account, its bookings and sessions. Salons it
  /// owned stay, without an owner.
  Future<void> deleteUser(String userId) =>
      _guard(() => _api.delete('/admin/users/$userId'));

  /// Admin only: headline numbers for the admin dashboard.
  Future<AdminStats> fetchAdminStats() => _guard(
    () async => AdminStats.fromJson(await _map(_api.get('/admin/stats'))),
  );

  /// Admin only: bookings across every salon, newest first. [status] is
  /// `confirmed`, `pending_payment`, `cancelled` or `expired`.
  Future<List<Booking>> fetchAllBookings({String? status}) => _guard(
    () async =>
        (await _list(_api.get('/admin/bookings', query: {'status': ?status})))
            .map(Booking.fromJson)
            .toList(),
  );

  Future<void> setUserRole(String userId, AppRole role) => _guard(
    () => _api.patch('/admin/users/$userId/role', {'role': role.name}),
  );

  // --------------------------------- Salons ----------------------------------

  Future<List<Salon>> fetchSalons() => _guard(
    () async =>
        (await _list(_api.getPublic('/salons'))).map(Salon.fromJson).toList(),
  );

  /// Salons this user may work on: all of them for admins, owned ones for
  /// owners, and the ones they were added to for staff.
  Future<List<Salon>> fetchManagedSalons(Profile profile) => _guard(
    () async =>
        (await _list(_api.get('/salons/managed'))).map(Salon.fromJson).toList(),
  );

  Future<Salon> fetchSalon(int id) => _guard(
    () async => Salon.fromJson(await _map(_api.getPublic('/salons/$id'))),
  );

  Future<int> createSalon(SalonDraft draft) => _guard(() async {
    final salon = await _map(_api.post('/salons', draft.toJson()));
    return (salon['id'] as num).toInt();
  });

  Future<void> updateSalon(int id, SalonDraft draft) =>
      _guard(() => _api.patch('/salons/$id', draft.toJson()));

  Future<void> deleteSalon(int id) => _guard(() => _api.delete('/salons/$id'));

  // -------------------------------- Services ---------------------------------

  Future<void> saveService({
    int? id,
    required int salonId,
    required String name,
    required int price,
    required int minutes,
    required String category,
  }) => _guard(() {
    final values = {
      'name': name,
      'price': price,
      'minutes': minutes,
      'category': category,
    };
    return id == null
        ? _api.post('/salons/$salonId/services', values)
        : _api.patch('/services/$id', values);
  });

  Future<void> deleteService(int id) =>
      _guard(() => _api.delete('/services/$id'));

  // --------------------------------- Pricing ---------------------------------

  /// The price of [serviceIds] now, with the best offer, as the server will
  /// charge it.
  Future<PriceQuote> fetchQuote(int salonId, List<int> serviceIds) => _guard(
    () async => PriceQuote.fromJson(
      await _map(
        _api.getPublic(
          '/salons/$salonId/quote',
          query: {'service_ids': serviceIds.join(',')},
        ),
      ),
    ),
  );

  // --------------------------------- Offers ----------------------------------

  /// Every offer of a salon, including paused and expired ones (owners).
  Future<List<Offer>> fetchOffers(int salonId) => _guard(
    () async =>
        (await _list(_api.get('/salons/$salonId/offers')))
            .map(Offer.fromJson)
            .toList(),
  );

  Future<void> saveOffer({
    int? id,
    required int salonId,
    required String title,
    required OfferKind kind,
    required int value,
    int? serviceId,
    int minTotal = 0,
    DateTime? startsAt,
    DateTime? endsAt,
    bool active = true,
  }) => _guard(() {
    final values = {
      'title': title,
      'kind': kind.name,
      'value': value,
      'service_id': serviceId,
      'min_total': minTotal,
      'starts_at': startsAt?.toUtc().toIso8601String(),
      'ends_at': endsAt?.toUtc().toIso8601String(),
      'active': active,
    };
    return id == null
        ? _api.post('/salons/$salonId/offers', values)
        : _api.patch('/offers/$id', values);
  });

  Future<void> deleteOffer(int id) => _guard(() => _api.delete('/offers/$id'));

  // ------------------------------- Favourites --------------------------------

  /// Ids of the salons the signed-in user saved, newest first.
  Future<List<int>> fetchFavorites() => _guard(
    () async =>
        (await _list(_api.get('/me/favorites')))
            .map((e) => (e as num).toInt())
            .toList(),
  );

  Future<void> setFavorite(int salonId, bool favorite) => _guard(
    () => favorite
        ? _api.put('/me/favorites/$salonId')
        : _api.delete('/me/favorites/$salonId'),
  );

  // --------------------------------- Chairs ----------------------------------

  /// Adds a chair; the server names it "Chair N" when [name] is null.
  Future<Chair> addChair(int salonId, {String? name}) => _guard(
    () async => Chair.fromJson(
      await _map(_api.post('/salons/$salonId/chairs', {'name': ?name})),
    ),
  );

  Future<Chair> updateChair(int id, {String? name, ChairStatus? status}) =>
      _guard(
        () async => Chair.fromJson(
          await _map(
            _api.patch('/chairs/$id', {'name': ?name, 'status': ?status?.wire}),
          ),
        ),
      );

  Future<void> deleteChair(int id) => _guard(() => _api.delete('/chairs/$id'));

  // ---------------------------------- Staff ----------------------------------
  // Owner or admin only. Staff run the queue and chairs at the salon.

  Future<List<StaffMember>> fetchStaff(int salonId) => _guard(
    () async =>
        (await _list(_api.get('/salons/$salonId/staff')))
            .map(StaffMember.fromJson)
            .toList(),
  );

  /// Adds a verified account or sends an invitation to [email].
  Future<bool> addStaff(int salonId, String email) => _guard(() async {
    final response = await _map(
      _api.post('/salons/$salonId/staff', {'email': email}),
    );
    return response['invited'] == true;
  });

  Future<List<StaffInvitation>> fetchStaffInvitations(int salonId) => _guard(
    () async =>
        (await _list(_api.get('/salons/$salonId/staff/invitations')))
            .map(StaffInvitation.fromJson)
            .toList(),
  );

  Future<void> removeStaff(int salonId, String userId) =>
      _guard(() => _api.delete('/salons/$salonId/staff/$userId'));

  Future<void> removeStaffInvitation(int salonId, String invitationId) =>
      _guard(
        () => _api.delete('/salons/$salonId/staff/invitations/$invitationId'),
      );

  // ------------------------------ Walk-in queue ------------------------------

  /// The queue as anyone sees it: token numbers and estimates, no names.
  Future<QueueView> fetchQueue(int salonId) => _guard(
    () async => QueueView.fromJson(
      await _map(_api.getPublic('/salons/$salonId/queue')),
    ),
  );

  /// Takes a token for the signed-in customer.
  Future<QueueToken> joinQueue(
    int salonId, {
    Iterable<int> serviceIds = const [],
    String? customerName,
    String? customerPhone,
  }) => _guard(
    () async => QueueToken.fromJson(
      await _map(
        _api.post('/salons/$salonId/queue', {
          'service_ids': serviceIds.toList(),
          'customer_name': ?customerName,
          'customer_phone': ?customerPhone,
        }),
      ),
    ),
  );

  /// The signed-in customer's active token, if any.
  Future<QueueToken?> fetchMyToken() => _guard(() async {
    final tokens = (await _list(_api.get('/queue/mine')))
        .map(QueueToken.fromJson)
        .toList();
    return tokens.isEmpty ? null : tokens.first;
  });

  // Staff:

  /// Today's tokens with names (owner of the salon or admin).
  Future<QueueView> fetchManagedQueue(int salonId) => _guard(
    () async => QueueView.managed(
      await _map(_api.get('/salons/$salonId/queue/manage')),
    ),
  );

  /// Adds someone who walked in without the app.
  Future<QueueToken> addWalkIn(
    int salonId, {
    required String customerName,
    String? customerPhone,
    Iterable<int> serviceIds = const [],
    int? minutes,
  }) => _guard(
    () async => QueueToken.fromJson(
      await _map(
        _api.post('/salons/$salonId/queue/walk-in', {
          'customer_name': customerName,
          'customer_phone': ?customerPhone,
          'service_ids': serviceIds.toList(),
          'minutes': ?minutes,
        }),
      ),
    ),
  );

  /// `call`, `start`, `done`, `no_show` (staff) or `cancel`. [force] starts
  /// even though an appointment is due on that chair soon.
  Future<QueueToken> tokenAction(
    String tokenId,
    String action, {
    int? chairId,
    bool force = false,
  }) => _guard(
    () async => QueueToken.fromJson(
      await _map(
        _api.post('/queue/$tokenId/$action', {
          'chair_id': ?chairId,
          if (force) 'force': true,
        }),
      ),
    ),
  );

  // -------------------------------- Bookings ---------------------------------

  /// Booked slot start times (local), grouped by salon id.
  Future<Map<int, Set<DateTime>>> fetchTakenSlots(
    DateTime from,
    DateTime to, {
    int? salonId,
  }) => _guard(() async {
    final rows = await _list(
      _api.getPublic(
        '/bookings/taken-slots',
        query: {
          'from': from.toUtc().toIso8601String(),
          'to': to.toUtc().toIso8601String(),
          if (salonId != null) 'salon_id': '$salonId',
        },
      ),
    );
    final out = <int, Set<DateTime>>{};
    for (final row in rows) {
      out
          .putIfAbsent((row['salon_id'] as num).toInt(), () => {})
          .add(DateTime.parse(row['slot_start'] as String).toLocal());
    }
    return out;
  });

  /// Start times on [day] (the salon's calendar day) for an appointment of
  /// [minutes], each with the chairs free for all of it.
  Future<List<AvailableSlot>> fetchAvailability(
    int salonId,
    DateTime day,
    int minutes,
  ) => _guard(() async {
    final date =
        '${day.year.toString().padLeft(4, '0')}-'
        '${day.month.toString().padLeft(2, '0')}-'
        '${day.day.toString().padLeft(2, '0')}';
    final body = await _map(
      _api.getPublic(
        '/salons/$salonId/availability',
        query: {'date': date, 'minutes': '$minutes'},
      ),
    );
    return ((body['slots'] as List?) ?? const [])
        .map((e) => AvailableSlot.fromJson(e as Map<String, dynamic>))
        .toList();
  });

  /// Books an appointment on [chairId], or any free chair when null.
  /// Returns the booking and, for [payOnline], the Razorpay details to open
  /// Checkout with; the chair is held for 15 minutes until paid.
  Future<(Booking, PaymentRequest?)> createBooking({
    required int salonId,
    required DateTime slotStart,
    required Iterable<int> serviceIds,
    bool payOnline = false,
    int? chairId,
    String? customerName,
    String? customerPhone,
    bool whatsappOptIn = false,
    String? notes,
  }) => _guard(() async {
    final body = await _map(
      _api.post('/bookings', {
        'salon_id': salonId,
        'slot_start': slotStart.toUtc().toIso8601String(),
        'service_ids': serviceIds.toList(),
        'payment_method': payOnline ? 'online' : 'salon',
        'chair_id': ?chairId,
        'customer_name': ?customerName,
        'customer_phone': ?customerPhone,
        'whatsapp_opt_in': whatsappOptIn,
        'notes': ?notes,
      }),
    );
    final payment = body['payment'];
    return (
      Booking.fromJson(body['booking'] as Map<String, dynamic>),
      payment is Map<String, dynamic> ? PaymentRequest.fromJson(payment) : null,
    );
  });

  /// Sends Razorpay Checkout's result to the server, which checks the
  /// signature and confirms the booking.
  Future<void> verifyPayment({
    required String orderId,
    required String paymentId,
    required String signature,
  }) => _guard(
    () => _api.post('/payments/verify', {
      'razorpay_order_id': orderId,
      'razorpay_payment_id': paymentId,
      'razorpay_signature': signature,
    }),
  );

  Future<List<Booking>> fetchMyBookings(String userId) => _guard(
    () async =>
        (await _list(_api.get('/bookings/mine')))
            .map(Booking.fromJson)
            .toList(),
  );

  /// Bookings for one salon from [from] (until [to]); owner of that salon or
  /// admin only.
  Future<List<Booking>> fetchSalonBookings(
    int salonId,
    DateTime from, {
    DateTime? to,
  }) => _guard(
    () async => (await _list(
      _api.get(
        '/salons/$salonId/bookings',
        query: {
          'from': from.toUtc().toIso8601String(),
          if (to != null) 'to': to.toUtc().toIso8601String(),
        },
      ),
    )).map(Booking.fromJson).toList(),
  );

  Future<void> cancelBooking(String bookingId) =>
      _guard(() => _api.post('/bookings/$bookingId/cancel'));

  // --------------------------------- Helpers ---------------------------------

  static Future<Map<String, dynamic>> _map(Future<Object?> response) async =>
      (await response) as Map<String, dynamic>;

  static Future<List<Map<String, dynamic>>> _list(
    Future<Object?> response,
  ) async => ((await response) as List).cast<Map<String, dynamic>>();

  Future<T> _guard<T>(Future<T> Function() body) async {
    try {
      return await body();
    } on ApiException catch (error) {
      throw RepositoryException(error.message, code: error.code);
    }
  }
}
