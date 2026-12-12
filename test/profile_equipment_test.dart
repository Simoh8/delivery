import 'package:flutter_test/flutter_test.dart';

import 'package:delivery/models/rider_profile.dart';
import 'package:delivery/services/rider_service.dart';

const profileData = <String, dynamic>{
  'name': 'RP-2026-00002', 'rider_name': 'Rider A', 'employee': 'HR-EMP-00002',
  'mobile_number': '+254700000001', 'employment_status': 'Active',
  'verification_status': 'Verified', 'default_vehicle': 'KDA 123A',
  'operating_zones': ['Westlands'],
  'licence_number': 'DL-123456', 'licence_class': 'A',
  'licence_expiry': '2027-01-05', 'licence_state': 'soon', 'licence_days_left': 24,
  'assigned_equipment': [
    {'asset': 'SCAN-07', 'asset_code': 'SCAN-07', 'asset_name': 'Zebra scanner 7',
     'asset_type': 'Delivery scanner', 'serial_number': 'ZB-99812', 'condition': 'Good',
     'held_via': 'rider', 'vehicle': null, 'assigned_since': '2026-12-12 08:10:00.000000'},
  ],
};

const equipmentData = [
  {'asset': 'SCAN-07', 'asset_code': 'SCAN-07', 'asset_name': 'Zebra scanner 7',
   'asset_type': 'Delivery scanner', 'serial_number': 'ZB-99812', 'condition': 'Good',
   'held_via': 'rider', 'vehicle': null, 'assigned_since': '2026-12-12 08:10:00.000000'},
  {'asset': 'TROL-02', 'asset_code': 'TROL-02', 'asset_name': 'Hand trolley 2',
   'asset_type': 'Hand trolley', 'serial_number': null, 'condition': 'Damaged',
   'held_via': 'vehicle', 'vehicle': 'KDA 123A', 'assigned_since': '2026-12-11 17:45:00.000000'},
];

void main() {
  group('RiderProfile', () {
    test('parses the profile and licence', () {
      final p = RiderProfile.fromJson(profileData);
      expect(p.riderName, 'Rider A');
      expect(p.mobile, '+254700000001');
      expect(p.defaultVehicle, 'KDA 123A');
      expect(p.zones, ['Westlands']);
      expect(p.licenceNumber, 'DL-123456');
      expect(p.licenceClass, 'A');
      expect(p.licenceExpiry, '2027-01-05');
      expect(p.licenceState, LicenceState.soon);
      expect(p.licenceDaysLeft, 24);
      expect(p.assignedEquipment.single.code, 'SCAN-07');
    });

    test('missing licence fields are null, state unknown', () {
      final p = RiderProfile.fromJson({'rider_name': 'B'});
      expect(p.licenceNumber, isNull);
      expect(p.licenceState, LicenceState.unknown);
      expect(p.assignedEquipment, isEmpty);
    });
  });

  group('licence badge', () {
    LicenceBadge badge(String? state, int? days) => LicenceBadge.of(LicenceState.fromApi(state), days);

    test('ok is green "Valid"', () {
      expect(badge('ok', 200).label, 'Valid');
      expect(badge('ok', 200).tone, BadgeTone.good);
    });

    test('soon is amber with the days left', () {
      expect(badge('soon', 24).label, 'Expires in 24 days');
      expect(badge('soon', 1).label, 'Expires tomorrow');
      expect(badge('soon', 0).label, 'Expires today');
      expect(badge('soon', null).label, 'Expires soon');
      expect(badge('soon', 24).tone, BadgeTone.warning);
    });

    test('expired is red with how long ago', () {
      expect(badge('expired', -3).label, 'Expired 3 days ago');
      expect(badge('expired', -1).label, 'Expired yesterday');
      expect(badge('expired', null).label, 'Expired');
      expect(badge('expired', -3).tone, BadgeTone.danger);
    });

    test('missing and unknown are neutral', () {
      expect(badge('missing', null).label, 'No expiry on file');
      expect(badge('missing', null).tone, BadgeTone.neutral);
      expect(badge('weird', null).tone, BadgeTone.neutral);
    });

    test('a warning is needed only when soon or expired', () {
      expect(LicenceState.values.where((s) => s.needsWarning), [LicenceState.soon, LicenceState.expired]);
    });
  });

  group('equipment', () {
    test('parses rider- and vehicle-held items', () {
      final items = EquipmentItem.listFrom(equipmentData);
      final scanner = items[0], trolley = items[1];
      expect(scanner.name, 'Zebra scanner 7');
      expect(scanner.type, 'Delivery scanner');
      expect(scanner.serialNumber, 'ZB-99812');
      expect(scanner.holderLabel, 'With you');
      expect(scanner.isDamaged, isFalse);
      expect(trolley.serialNumber, isNull);
      expect(trolley.holderLabel, 'On vehicle KDA 123A');
      expect(trolley.isDamaged, isTrue);
    });

    test('ignores rows that are not objects', () {
      expect(EquipmentItem.listFrom(['x', 3, null]), isEmpty);
      expect(EquipmentItem.listFrom(null), isEmpty);
    });

    test('falls back to the profile assigned_equipment when get_my_equipment fails', () async {
      final profile = RiderProfile.fromJson(profileData);
      final fallback = await RiderService.equipmentOr(profile, fetch: () async => throw Exception('offline'));
      expect(fallback.single.code, 'SCAN-07');
      final fresh = await RiderService.equipmentOr(profile, fetch: () async => EquipmentItem.listFrom(equipmentData));
      expect(fresh, hasLength(2));
      expect(() => RiderService.equipmentOr(null, fetch: () async => throw Exception('offline')), throwsException);
    });
  });
}
