import 'package:flutter_test/flutter_test.dart';

import 'package:flutter_first_app/models/admin_stats.dart';
import 'package:flutter_first_app/models/profile.dart';

void main() {
  test('parses the admin stats response', () {
    final stats = AdminStats.fromJson({
      'users': {'customer': 5, 'owner': 2, 'admin': 1, 'total': 8},
      'salons': {'total': 3, 'without_owner': 1},
      'bookings': {
        'confirmed': 10,
        'pending_payment': 1,
        'cancelled': 2,
        'expired': 1,
        'total': 14,
        'today': 4,
      },
      'revenue_paid_online': 2500,
      'refunds_due': 1,
    });
    expect(stats.users, 8);
    expect(stats.shopkeepers, 2);
    expect(stats.salonsWithoutOwner, 1);
    expect(stats.cancelledBookings, 3); // cancelled + expired
    expect(stats.bookingsToday, 4);
    expect(stats.revenuePaidOnline, 2500);
  });

  test('missing numbers default to zero', () {
    final stats = AdminStats.fromJson({});
    expect(stats.users, 0);
    expect(stats.revenuePaidOnline, 0);
  });

  test('the owner role is shown as Shopkeeper', () {
    expect(AppRole.owner.label, 'Shopkeeper');
    final profile = Profile.fromJson({
      'id': 'u1',
      'email': 's@example.com',
      'role': 'owner',
    });
    expect(profile.isShopkeeper, isTrue);
    expect(profile.canManageSalons, isTrue);
    expect(profile.isAdmin, isFalse);
  });
}
