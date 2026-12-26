class ProfileModel {
  final String userId;
  final String phone;
  final String locale; // en, te, hi, kn
  final String requestedRole; // patient, doctor, pharmacy, hospital_admin, family_member
  final List<String> effectiveRoles; // server nunchi vachevi matrame
  final bool isApproved;
  final bool sessionRevoked;

  ProfileModel({
    required this.userId,
    required this.phone,
    this.locale = 'en',
    this.requestedRole = 'patient',
    this.effectiveRoles = const ['patient'],
    this.isApproved = true,
    this.sessionRevoked = false,
  });

  // ✅ FIX - Router lo auth.profile?.id ani vaduthunnam - id lekapothe error
  // Backend getMe lo 'id' nunchi vachina daanini userId lo pettam - id = userId ye
  String get id => userId;

  factory ProfileModel.fromJson(Map<String, dynamic> json) {
    return ProfileModel(
      userId: json['id']?.toString() ?? json['user_id']?.toString() ?? '',
      phone: json['phone']?.toString() ?? '',
      locale: json['locale'] ?? 'en',
      requestedRole: json['requested_role'] ?? 'patient',
      effectiveRoles: List<String>.from(json['effective_roles'] ?? ['patient']),
      isApproved: json['is_approved'] ?? true,
      sessionRevoked: json['session_revoked_at'] != null,
    );
  }

  // AC3: Privileged access check - Client side kadhu, server grant batti
  bool get canAccessPharmacy => effectiveRoles.contains('pharmacy') && isApproved;
  bool get canAccessDoctor => effectiveRoles.contains('doctor') && isApproved;
  bool get canAccessHospitalAdmin => effectiveRoles.contains('hospital_admin') && isApproved;

  Map<String, dynamic> toJson() => {
        'userId': userId,
        'phone': phone,
        'locale': locale,
        'requested_role': requestedRole,
        'effectiveRoles': effectiveRoles,
        'isApproved': isApproved,
        'sessionRevoked': sessionRevoked,
      };

  Map<String, dynamic> toCacheJson() => {
        'userId': userId,
        'phone': phone,
        'locale': locale,
        'requested_role': requestedRole,
        'effectiveRoles': effectiveRoles,
        'isApproved': isApproved,
        'sessionRevoked': sessionRevoked,
      };

  static ProfileModel? fromCacheJson(Map<String, dynamic> json) {
    final userId = json['userId'];
    final phone = json['phone'];
    final locale = json['locale'];
    final requestedRole = json['requested_role'];
    final effectiveRoles = json['effectiveRoles'];
    final isApproved = json['isApproved'];
    final sessionRevoked = json['sessionRevoked'];
    if (userId is! String ||
        userId.trim().isEmpty ||
        phone is! String ||
        phone.trim().isEmpty ||
        locale is! String ||
        locale.trim().isEmpty ||
        requestedRole is! String ||
        effectiveRoles is! List ||
        effectiveRoles.any((role) => role is! String) ||
        isApproved is! bool ||
        sessionRevoked is! bool) {
      return null;
    }
    return ProfileModel(
      userId: userId,
      phone: phone,
      locale: locale,
      requestedRole: requestedRole,
      effectiveRoles: List<String>.from(effectiveRoles),
      isApproved: isApproved,
      sessionRevoked: sessionRevoked,
    );
  }
}
