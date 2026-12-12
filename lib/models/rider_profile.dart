/// Driving licence state from rider_api.get_my_profile.
enum LicenceState {
  ok,
  soon,
  expired,
  missing,
  unknown;

  static LicenceState fromApi(Object? v) => switch (v) {
        'ok' => ok,
        'soon' => soon,
        'expired' => expired,
        'missing' => missing,
        _ => unknown,
      };

  /// The contract asks for a warning in these states.
  bool get needsWarning => this == soon || this == expired;
}

enum BadgeTone { good, warning, danger, neutral }

/// Text and colour for the licence badge.
class LicenceBadge {
  final String label;
  final BadgeTone tone;

  const LicenceBadge(this.label, this.tone);

  static String _days(int n) => '$n day${n == 1 ? '' : 's'}';

  factory LicenceBadge.of(LicenceState state, int? daysLeft) {
    switch (state) {
      case LicenceState.ok:
        return const LicenceBadge('Valid', BadgeTone.good);
      case LicenceState.soon:
        final label = switch (daysLeft) {
          null => 'Expires soon',
          <= 0 => 'Expires today',
          1 => 'Expires tomorrow',
          final n => 'Expires in ${_days(n)}',
        };
        return LicenceBadge(label, BadgeTone.warning);
      case LicenceState.expired:
        final ago = daysLeft == null ? null : -daysLeft;
        final label = switch (ago) {
          null || <= 0 => 'Expired',
          1 => 'Expired yesterday',
          final n => 'Expired ${_days(n)} ago',
        };
        return LicenceBadge(label, BadgeTone.danger);
      case LicenceState.missing:
        return const LicenceBadge('No expiry on file', BadgeTone.neutral);
      case LicenceState.unknown:
        return const LicenceBadge('Unknown', BadgeTone.neutral);
    }
  }
}

/// A piece of delivery equipment the rider has (get_my_equipment).
class EquipmentItem {
  final String asset;
  final String code;
  final String name;
  final String type;
  final String? serialNumber;
  final String condition;

  /// `rider` (given to the rider) or `vehicle` (kept on [vehicle]).
  final String heldVia;
  final String? vehicle;

  const EquipmentItem({
    required this.asset,
    required this.code,
    required this.name,
    required this.type,
    this.serialNumber,
    required this.condition,
    required this.heldVia,
    this.vehicle,
  });

  factory EquipmentItem.fromJson(Map<String, dynamic> j) {
    String? opt(Object? v) => (v == null || v.toString().isEmpty) ? null : v.toString();
    final asset = j['asset']?.toString() ?? '';
    return EquipmentItem(
      asset: asset,
      code: opt(j['asset_code']) ?? asset,
      name: opt(j['asset_name']) ?? asset,
      type: j['asset_type']?.toString() ?? '',
      serialNumber: opt(j['serial_number']),
      condition: j['condition']?.toString() ?? '',
      heldVia: j['held_via']?.toString() ?? 'rider',
      vehicle: opt(j['vehicle']),
    );
  }

  static List<EquipmentItem> listFrom(Object? v) => [
        if (v is List)
          for (final row in v)
            if (row is Map) EquipmentItem.fromJson(Map<String, dynamic>.from(row)),
      ];

  bool get isDamaged => condition == 'Damaged';

  /// "With you" or "On vehicle KDA 123A".
  String get holderLabel => heldVia == 'vehicle' ? 'On vehicle ${vehicle ?? ''}'.trim() : 'With you';
}

/// The rider's profile (get_my_profile).
class RiderProfile {
  final String riderName;
  final String? mobile;
  final String? defaultVehicle;
  final String? verificationStatus;
  final List<String> zones;
  final String? licenceNumber;
  final String? licenceClass;
  final String? licenceExpiry;
  final LicenceState licenceState;
  final int? licenceDaysLeft;
  final List<EquipmentItem> assignedEquipment;

  const RiderProfile({
    required this.riderName,
    this.mobile,
    this.defaultVehicle,
    this.verificationStatus,
    this.zones = const [],
    this.licenceNumber,
    this.licenceClass,
    this.licenceExpiry,
    this.licenceState = LicenceState.unknown,
    this.licenceDaysLeft,
    this.assignedEquipment = const [],
  });

  factory RiderProfile.fromJson(Map<String, dynamic> d) {
    String? opt(Object? v) => (v == null || v.toString().isEmpty) ? null : v.toString();
    return RiderProfile(
      riderName: d['rider_name']?.toString() ?? '',
      mobile: opt(d['mobile_number']),
      defaultVehicle: opt(d['default_vehicle']),
      verificationStatus: opt(d['verification_status']),
      zones: [if (d['operating_zones'] is List) ...(d['operating_zones'] as List).map((z) => z.toString())],
      licenceNumber: opt(d['licence_number']),
      licenceClass: opt(d['licence_class']),
      licenceExpiry: opt(d['licence_expiry']),
      licenceState: LicenceState.fromApi(d['licence_state']),
      licenceDaysLeft: (d['licence_days_left'] as num?)?.toInt(),
      assignedEquipment: EquipmentItem.listFrom(d['assigned_equipment']),
    );
  }

  LicenceBadge get licenceBadge => LicenceBadge.of(licenceState, licenceDaysLeft);
}
