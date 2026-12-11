/// A rider's availability, as rider_api.get_availability reports it.
enum AvailabilityStatus {
  available('Available', 'Available'),
  onBreak('On Break', 'On Break'),
  offDuty('Offline', 'Off duty'),
  busy('Busy', 'Busy');

  /// The value the backend uses.
  final String apiValue;

  /// What the rider sees.
  final String label;

  const AvailabilityStatus(this.apiValue, this.label);

  /// Statuses the rider can choose. Busy is only ever set by the server.
  static const selectable = [available, onBreak, offDuty];

  /// Offline, Unavailable (old records) and "no record yet" are all Off duty.
  static AvailabilityStatus fromApi(String? value) {
    switch (value) {
      case 'Available':
        return available;
      case 'On Break':
        return onBreak;
      case 'Busy':
        return busy;
      default:
        return offDuty;
    }
  }
}

class RiderAvailability {
  final AvailabilityStatus status;

  /// The job that made the rider Busy, if any.
  final String? currentDeliveryJob;

  const RiderAvailability({required this.status, this.currentDeliveryJob});

  factory RiderAvailability.fromJson(Map<String, dynamic>? data) => RiderAvailability(
        status: AvailabilityStatus.fromApi(data?['status']?.toString()),
        currentDeliveryJob: data?['current_delivery_job']?.toString(),
      );
}
