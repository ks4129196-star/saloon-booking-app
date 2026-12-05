/// Account roles, as the API names them. `owner` is the shopkeeper: someone
/// who signed up to run their own salon.
enum AppRole {
  customer,
  owner,
  staff,
  admin;

  static AppRole parse(Object? value) => AppRole.values.firstWhere(
    (role) => role.name == value,
    orElse: () => AppRole.customer,
  );

  String get label => switch (this) {
    AppRole.customer => 'Customer',
    AppRole.owner => 'Shopkeeper',
    AppRole.staff => 'Staff',
    AppRole.admin => 'Admin',
  };
}

class Profile {
  const Profile({
    required this.id,
    required this.email,
    required this.role,
    this.fullName,
    this.phone,
  });

  final String id;
  final String email;
  final String? fullName;
  final String? phone;
  final AppRole role;

  bool get isAdmin => role == AppRole.admin;
  bool get isOwner => role == AppRole.owner;

  /// Same as [isOwner]: shopkeepers run the salons they own.
  bool get isShopkeeper => isOwner;
  bool get isGuest => id == 'guest';

  /// Works at salons an owner added them to: runs the queue and chairs only.
  bool get isStaff => role == AppRole.staff;

  /// Owners manage their own salons; admins manage every salon.
  bool get canManageSalons => isOwner || isAdmin;

  /// Opens the Staff dashboard: owners, admins and staff.
  bool get canRunSalons => canManageSalons || isStaff;

  String get displayName {
    final name = fullName?.trim() ?? '';
    return name.isNotEmpty ? name : email;
  }

  factory Profile.fromJson(Map<String, dynamic> json) => Profile(
    id: json['id'] as String,
    email: (json['email'] as String?) ?? '',
    fullName: json['full_name'] as String?,
    phone: json['phone'] as String?,
    role: AppRole.parse(json['role']),
  );
}

/// Someone working at a salon, as its owner sees them.
class StaffMember {
  const StaffMember({
    required this.userId,
    required this.email,
    required this.addedAt,
    this.fullName,
  });

  final String userId;
  final String email;
  final String? fullName;
  final DateTime addedAt;

  String get displayName {
    final name = fullName?.trim() ?? '';
    return name.isNotEmpty ? name : email;
  }

  factory StaffMember.fromJson(Map<String, dynamic> json) => StaffMember(
    userId: json['user_id'] as String,
    email: (json['email'] as String?) ?? '',
    fullName: json['full_name'] as String?,
    addedAt: DateTime.parse(json['added_at'] as String).toLocal(),
  );
}

class StaffInvitation {
  const StaffInvitation({
    required this.id,
    required this.email,
    required this.createdAt,
  });

  final String id;
  final String email;
  final DateTime createdAt;

  factory StaffInvitation.fromJson(Map<String, dynamic> json) =>
      StaffInvitation(
        id: json['id'] as String,
        email: json['email'] as String,
        createdAt: DateTime.parse(json['created_at'] as String).toLocal(),
      );
}
