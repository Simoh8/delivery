import 'package:flutter/material.dart';
import 'package:delivery/constants/job_status.dart';
import 'package:delivery/utils/money.dart';

class NoteItem {
  final String itemName;
  final double qty;
  final double rate;

  /// The job's item row (`items[].name`), used in proof-of-delivery `items`.
  final String row;
  final String uom;

  /// Filled once the job is completed.
  final double deliveredQty;
  final double undeliveredQty;

  NoteItem({
    required this.itemName,
    required this.qty,
    required this.rate,
    this.row = '',
    this.uom = '',
    this.deliveredQty = 0,
    this.undeliveredQty = 0,
  });

  factory NoteItem.fromJson(Map<String, dynamic> json) => NoteItem(
    itemName: json['item_name'] ?? '',
    qty: (json['qty'] ?? 0).toDouble(),
    rate: (json['rate'] ?? 0).toDouble(),
    row: json['name']?.toString() ?? '',
    uom: json['uom']?.toString() ?? '',
    deliveredQty: (json['delivered_qty'] ?? 0).toDouble(),
    undeliveredQty: (json['undelivered_qty'] ?? 0).toDouble(),
  );
}

/// A quantity without a trailing ".0" (2.0 → "2", 2.5 → "2.5").
String formatQty(double q) => q == q.roundToDouble() ? q.toInt().toString() : q.toString();

class StopModel {
  final String id;
  final String name;
  final String description;
  final double? latitude;
  final double? longitude;
  final List<NoteItem> noteItems;

  StopModel({
    required this.id,
    required this.name,
    required this.description,
    this.latitude,
    this.longitude,
    required this.noteItems,
  });

  factory StopModel.fromJson(Map<String, dynamic> json) => StopModel(
    id: json['id'],
    name: json['name'],
    description: json['description'] ?? '',
    latitude: (json['latitude'] ?? 0).toDouble(),
    longitude: (json['longitude'] ?? 0).toDouble(),
    noteItems: (json['note_items'] as List<dynamic>? ?? [])
        .map((i) => NoteItem.fromJson(i)).toList(),
  );
}

class OrderItemModel {
  final String id;
  final String customerName;
  final String customerPhone;
  final String deliveryAddress;
  final double distance;
  final double amount;
  final int itemCount;
  final DateTime orderTime;
  /// Delivery Job status exactly as the backend sends it (see job_status.dart).
  final String status;
  final String? notes;
  final String? paymentMethod;
  final List<OrderItem> items;

  /// Actions the backend allows in [status] (get_my_deliveries). Used when
  /// the lifecycle rules aren't cached.
  final List<String> allowedActions;

  /// Whether completing this job needs the customer's code right now
  /// (false when codes are off, or a dispatcher allowed it without one).
  final bool otpRequired;

  /// After a Partially Delivered completion: `Pending` while the rider still
  /// has the undelivered items, then `Returned`. Null otherwise.
  final String? returnStatus;

  /// Currency from the API (null until the backend sends it; shown as KES).
  final String? currency;

  /// What the customer still owes (0 when paid).
  final double codExpected;

  /// The Delivery Run this job is a stop on, and its stop number.
  final String? deliveryBatch;
  final int? stopSequence;

  /// Changed by an action that's queued offline and not on the server yet.
  final bool pendingSync;

  const OrderItemModel({
    required this.id,
    required this.customerName,
    required this.customerPhone,
    required this.deliveryAddress,
    required this.distance,
    required this.amount,
    required this.itemCount,
    required this.orderTime,
    required this.status,
    this.notes,
    this.paymentMethod,
    required this.items,
    this.allowedActions = const [],
    this.otpRequired = false,
    this.returnStatus,
    this.currency,
    this.codExpected = 0,
    this.deliveryBatch,
    this.stopSequence,
    this.pendingSync = false,
  });

  OrderItemModel copyWithPendingSync(bool value) => _copy(pendingSync: value);

  /// As it will be once a queued action reaches the server.
  OrderItemModel withPendingAction({String? status, String? returnStatus}) => _copy(
        status: status,
        returnStatus: returnStatus,
        allowedActions: const [],
        pendingSync: true,
      );

  String get codLabel => formatMoney(codExpected, currency);

  /// The job's item lines.
  List<NoteItem> get lines => items.isEmpty ? const [] : items.first.noteItems;

  /// Undelivered items the rider still has to bring back to the store.
  bool get hasPendingReturn => returnStatus == 'Pending';

  /// This job in a new [newStatus] (after a lifecycle action). The old
  /// allowed_actions no longer apply, so they're dropped.
  OrderItemModel copyWithStatus(String newStatus) => _copy(status: newStatus, allowedActions: const []);

  OrderItemModel copyWithOtpRequired(bool value) => _copy(otpRequired: value);

  /// After return_items; its allowed_actions no longer apply.
  OrderItemModel copyWithReturnStatus(String? value) =>
      _copy(returnStatus: value, clearReturnStatus: value == null, allowedActions: const []);

  OrderItemModel _copy({
    String? status,
    List<String>? allowedActions,
    bool? otpRequired,
    String? returnStatus,
    bool clearReturnStatus = false,
    bool? pendingSync,
  }) => OrderItemModel(
        id: id,
        customerName: customerName,
        customerPhone: customerPhone,
        deliveryAddress: deliveryAddress,
        distance: distance,
        amount: amount,
        itemCount: itemCount,
        orderTime: orderTime,
        status: status ?? this.status,
        notes: notes,
        paymentMethod: paymentMethod,
        items: items,
        allowedActions: allowedActions ?? this.allowedActions,
        otpRequired: otpRequired ?? this.otpRequired,
        returnStatus: clearReturnStatus ? null : (returnStatus ?? this.returnStatus),
        currency: currency,
        codExpected: codExpected,
        deliveryBatch: deliveryBatch,
        stopSequence: stopSequence,
        pendingSync: pendingSync ?? this.pendingSync,
      );

  String get formattedAmount => formatMoney(amount, currency);

  String get distanceString => '${(distance / 1000).toStringAsFixed(1)} Est Distance km';

  String get itemCountString => '$itemCount ${itemCount == 1 ? 'item' : 'items'}';

  String get formattedOrderTime {
    final now = DateTime.now();
    final difference = now.difference(orderTime);

    if (difference.inMinutes < 1) return 'Just now';
    if (difference.inHours < 1) return '${difference.inMinutes} mins ago';
    if (difference.inDays < 1) return '${difference.inHours} hours ago';
    return '${difference.inDays} days ago';
  }

  String get statusString => JobStatus.of(status).label;

  Color get statusColor => JobStatus.of(status).color;

  IconData get statusIcon => JobStatus.of(status).icon;

  /// Builds the UI model from one rider_api.get_my_deliveries row.
  ///
  /// The job becomes a single "stop" in [items]: its id is the Delivery
  /// Note (used by the disabled OTP flow) and its note items are the job's
  /// item lines.
  factory OrderItemModel.fromDeliveryJob(Map<String, dynamic> j) {
    final customerName = _str(j['customer_name']).isNotEmpty ? _str(j['customer_name']) : _str(j['customer']);
    final address = _str(j['address_display']).isNotEmpty ? _str(j['address_display']) : _str(j['customer_address']);
    final lines = (j['items'] as List<dynamic>? ?? [])
        .map((i) => NoteItem.fromJson(Map<String, dynamic>.from(i as Map)))
        .toList();
    final lat = _toDouble(j['latitude']);
    final lng = _toDouble(j['longitude']);
    final hasCoords = lat != 0 || lng != 0;

    return OrderItemModel(
      id: _str(j['name']),
      customerName: customerName,
      customerPhone: _str(j['customer_phone']),
      deliveryAddress: address,
      // estimated_distance is in km (DocType label); this model stores metres.
      distance: _toDouble(j['estimated_distance']) * 1000,
      amount: _toDouble(j['grand_total']),
      itemCount: lines.length,
      orderTime: _jobTime(j),
      status: _str(j['status']),
      allowedActions: (j['allowed_actions'] as List<dynamic>? ?? []).map((a) => a.toString()).toList(),
      otpRequired: j['otp_required'] == true || j['otp_required'] == 1,
      returnStatus: j['return_status']?.toString(),
      currency: j['currency']?.toString(),
      codExpected: _toDouble(j['cod_expected']),
      deliveryBatch: j['delivery_batch']?.toString(),
      stopSequence: (j['stop_sequence'] as num?)?.toInt(),
      items: [
        OrderItem(
          id: _str(j['delivery_note']),
          name: customerName,
          description: address,
          quantity: lines.length,
          price: _toDouble(j['grand_total']),
          latitude: hasCoords ? lat : null,
          longitude: hasCoords ? lng : null,
          noteItems: lines,
        ),
      ],
    );
  }

  static String _str(dynamic v) => v == null ? '' : v.toString();

  static double _toDouble(dynamic v) =>
      v is num ? v.toDouble() : double.tryParse(v?.toString() ?? '') ?? 0.0;

  static DateTime _jobTime(Map<String, dynamic> j) {
    final date = _str(j['scheduled_date']);
    if (date.isNotEmpty) {
      final time = _str(j['scheduled_time']);
      final parsed = DateTime.tryParse(time.isNotEmpty ? '${date}T${time.split('.').first.padLeft(8, '0')}' : date);
      if (parsed != null) return parsed;
    }
    return DateTime.tryParse(_str(j['creation']).replaceFirst(' ', 'T')) ?? DateTime.now();
  }

  factory OrderItemModel.fromJson(Map<String, dynamic> json) {
    return OrderItemModel(
      id: json['id']?.toString() ?? '',
      customerName: json['customer_name']?.toString() ?? '',
      customerPhone: json['customer_phone']?.toString() ?? '',
      deliveryAddress: json['delivery_address']?.toString() ?? '',
      distance: (json['distance'] is num) ? (json['distance'] as num).toDouble() : 0.0,
      amount: (json['amount'] is num) ? (json['amount'] as num).toDouble() : 0.0,
      itemCount: json['item_count'] is int ? json['item_count'] : int.tryParse(json['item_count']?.toString() ?? '0') ?? 0,
      orderTime: DateTime.tryParse(json['order_time']?.toString() ?? '') ?? DateTime.now(),
      status: json['status']?.toString() ?? '',
      notes: json['notes']?.toString(),
      paymentMethod: json['paymentMethod']?.toString(),
      items: (json['items'] as List<dynamic>? ?? [])
          .map((item) => OrderItem.fromJson(item as Map<String, dynamic>))
          .toList(),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'customerName': customerName,
      'customerPhone': customerPhone,
      'deliveryAddress': deliveryAddress,
      'distance': distance,
      'amount': amount,
      'itemCount': itemCount,
      'orderTime': orderTime.toIso8601String(),
      'status': status,
      'notes': notes,
      'paymentMethod': paymentMethod,
      'items': items.map((item) => item.toJson()).toList(),
    };
  }
}

class OrderItem {
  final String id;
  final String name;
  final String description;
  final int quantity;
  final double price;
  final double? latitude;
  final double? longitude;
  final String? specialInstructions;
  final List<NoteItem> noteItems; // 🔥 Add this

  const OrderItem({
    required this.id,
    required this.name,
    required this.description,
    required this.quantity,
    required this.price,
    this.latitude,
    this.longitude,
    this.specialInstructions,
    this.noteItems = const [], // 🔥 Default empty list
  });

  String get formattedPrice => formatMoney(price);
  String get quantityString => 'Qty: $quantity';

  factory OrderItem.fromJson(Map<String, dynamic> json) {
    return OrderItem(
      id: json['id']?.toString() ?? '',
      name: json['name']?.toString() ?? '',
      description: json['description']?.toString() ?? '',
      quantity: json['quantity'] is int ? json['quantity'] : int.tryParse(json['quantity']?.toString() ?? '0') ?? 0,
      price: (json['price'] is num) ? (json['price'] as num).toDouble() : 0.0,
      latitude: json['latitude'] != null ? (json['latitude'] as num?)?.toDouble() : null,
      longitude: json['longitude'] != null ? (json['longitude'] as num?)?.toDouble() : null,
      specialInstructions: json['specialInstructions']?.toString(),
      noteItems: (json['note_items'] as List<dynamic>? ?? []) // 🔥 Deserialize note_items
          .map((i) => NoteItem.fromJson(i))
          .toList(),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'name': name,
      'description': description,
      'quantity': quantity,
      'price': price,
      'latitude': latitude,
      'longitude': longitude,
      'specialInstructions': specialInstructions,
      'note_items': noteItems.map((item) => {
        'item_name': item.itemName,
        'qty': item.qty,
        'rate': item.rate,
      }).toList(),
    };
  }
}
