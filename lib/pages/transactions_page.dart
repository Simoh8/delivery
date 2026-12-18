import 'package:flutter/material.dart';
import 'package:delivery/models/order.dart';
import 'package:delivery/constants/job_actions.dart';
import 'package:delivery/constants/job_status.dart';
import 'package:delivery/models/job_event.dart';
import 'package:delivery/models/lifecycle_meta.dart';
import 'package:delivery/pages/complete_delivery_page.dart';
import 'package:delivery/services/job_event_service.dart';
import 'package:delivery/services/lifecycle_meta_service.dart';
import 'package:delivery/services/location_service.dart';
import 'package:delivery/services/order_service.dart';
import 'package:delivery/services/outbox.dart';
import 'package:delivery/services/tracking_service.dart';
import 'package:delivery/state/completion_controller.dart';
import 'package:delivery/widgets/job_action_bar.dart';
import 'package:delivery/widgets/job_action_dialogs.dart';
import 'package:delivery/widgets/location_explainer.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'dart:async';
import 'package:delivery/services/routing_service.dart';
import 'package:geolocator/geolocator.dart';





class TransactionsPage extends StatefulWidget {
  const TransactionsPage({super.key});

  @override
  State<TransactionsPage> createState() => _TransactionsPageState();
}

class _TransactionsPageState extends State<TransactionsPage> {
  late Future<List<OrderItemModel>> _ordersFuture;
  List<OrderItemModel> _allOrders = [];
  List<OrderItemModel> _filteredOrders = [];
  final TextEditingController _searchController = TextEditingController();

  @override
  void initState() {
    super.initState();
    _ordersFuture = _loadOrders();
    _searchController.addListener(_filterOrders);
  }

  Future<List<OrderItemModel>> _loadOrders() async {
    final fetched = await OrderService.getAssignedOrders();
    if (!mounted) return fetched;
    setState(() {
      _allOrders = fetched;
      _filteredOrders = fetched;
    });
    return fetched;
  }



  void _showFilterDialog(BuildContext context) {
    showDialog(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('Filter Orders'),
          content: SizedBox(
            width: double.maxFinite,
            child: ListView(
              shrinkWrap: true,
              children: [
                ...JobStatus.styles.entries.map((entry) {
                  final style = entry.value;
                  return ListTile(
                    title: Text(
                      style.label,
                      style: TextStyle(
                        color: style.color,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    trailing: Icon(style.icon, color: style.color),
                    onTap: () {
                      Navigator.pop(context);
                      setState(() {
                        _filteredOrders = _allOrders.where((o) => o.status == entry.key).toList();
                      });
                    },
                  );
                }),
                const Divider(),
                ListTile(
                  title: const Text('All Orders'),
                  trailing: const Icon(Icons.all_inbox),
                  onTap: () {
                    Navigator.pop(context);
                    setState(() {
                      _filteredOrders = _allOrders;
                    });
                  },
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  void _filterOrders() {
    final query = _searchController.text.toLowerCase();
    setState(() {
      _filteredOrders = _allOrders.where((order) {
        final id = order.id.toLowerCase();
        final name = order.customerName.toLowerCase();
        final address = order.deliveryAddress.toLowerCase();
        return id.contains(query) || name.contains(query) || address.contains(query);
      }).toList();
    });
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('All Delivery Trips'),
        actions: [
          IconButton(
            icon: const Icon(Icons.filter_alt),
            onPressed: () => _showFilterDialog(context),
          ),
        ],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(56),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: TextField(
              controller: _searchController,
              decoration: InputDecoration(
                hintText: 'Search by ID, name or address',
                prefixIcon: const Icon(Icons.search),
                filled: true,
                fillColor: Colors.white,
                contentPadding: const EdgeInsets.symmetric(vertical: 0, horizontal: 16),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(32),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
          ),
        ),
      ),
      body: FutureBuilder<List<OrderItemModel>>(
        future: _ordersFuture,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting && _allOrders.isEmpty) {
            return const Center(child: CircularProgressIndicator());
          }

          if (snapshot.hasError && _allOrders.isEmpty) {
            return Center(child: Text('Error: ${snapshot.error}'));
          }

          if (_filteredOrders.isEmpty) {
            return const Center(child: Text('No matching orders'));
          }

          return RefreshIndicator(
            onRefresh: () async {
              final refreshedOrders = await _loadOrders();
              setState(() {
                _allOrders = refreshedOrders;
                _filteredOrders = _searchController.text.isEmpty
                    ? refreshedOrders
                    : refreshedOrders.where((order) {
                  final query = _searchController.text.toLowerCase();
                  return order.id.toLowerCase().contains(query) ||
                      order.customerName.toLowerCase().contains(query) ||
                      order.deliveryAddress.toLowerCase().contains(query);
                }).toList();
              });
            },
            child: ListView.separated(
              padding: const EdgeInsets.all(16),
              itemCount: _filteredOrders.length,
              separatorBuilder: (context, index) => const SizedBox(height: 8),
              itemBuilder: (context, index) {
                final order = _filteredOrders[index];
                return _OrderCard(
                  order: order,
                  onChanged: () => _ordersFuture = _loadOrders().catchError((_) => _allOrders),
                );
              },
            ),
          );
        },
      ),
    );
  }

}

class _OrderCard extends StatelessWidget {
  final OrderItemModel order;
  final VoidCallback onChanged;

  const _OrderCard({required this.order, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: () => _showOrderDetails(context, order),
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: Theme.of(context).cardColor,
          borderRadius: BorderRadius.circular(12),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withOpacity(0.1),
              blurRadius: 4,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Text(
                '${order.id}',
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.bold,
                  color: Colors.blueAccent,
                ),
              ),
            ),
            const SizedBox(height: 12),

            Wrap(
              spacing: 16,
              runSpacing: 8,
              children: [
                SizedBox(
                  width: MediaQuery.of(context).size.width / 2 - 24,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Driver Name:',
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          color: Colors.grey,
                        ),
                      ),
                      Text(
                        order.customerName,
                        style: Theme.of(context).textTheme.bodyMedium,
                      ),
                    ],
                  ),
                ),
                SizedBox(
                  width: MediaQuery.of(context).size.width / 2 - 24,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Stops To Make:',
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          color: Colors.grey,
                        ),
                      ),
                      Text(
                        order.deliveryAddress,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodyMedium,
                      ),
                    ],
                  ),
                ),
                SizedBox(
                  width: MediaQuery.of(context).size.width / 2 - 24,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Delivery Trip Depature Time:',
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          color: Colors.grey,
                        ),
                      ),
                      Text(
                        order.formattedOrderTime,
                        style: Theme.of(context).textTheme.bodyMedium,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  void _showOrderDetails(BuildContext context, OrderItemModel order) {
    Navigator.of(context).push(
      MaterialPageRoute(builder: (context) => OrderDetailsScreen(order: order, onChanged: onChanged)),
    );
  }
}



class OrderDetailsScreen extends StatefulWidget {
  final OrderItemModel order;

  /// Called when the job changed on the server, so the list can refresh.
  final VoidCallback? onChanged;

  const OrderDetailsScreen({super.key, required this.order, this.onChanged});

  @override
  State<OrderDetailsScreen> createState() => _OrderDetailsScreenState();
}

class _OrderDetailsScreenState extends State<OrderDetailsScreen> {
  GoogleMapController? mapController;

  LatLng? _currentLocation;
  Set<Marker> _markers = {};
  Set<Polyline> _polylines = {};
  List<LatLng> _sortedPoints = [];
  Timer? _timer;

  /// The job as last confirmed by the server; its status drives the buttons.
  late OrderItemModel _job = widget.order;
  LifecycleMeta? _meta;

  /// The action being sent; all buttons are disabled while it's set.
  String? _busyAction;

  @override
  void initState() {
    super.initState();
    Outbox.instance.addListener(_onOutbox);
    LifecycleMetaService.get().then((meta) {
      if (mounted) setState(() => _meta = meta);
    });
    _prepareMapData();

    // Timer to refresh order time every minute
    _timer = Timer.periodic(const Duration(minutes: 1), (timer) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    Outbox.instance.removeListener(_onOutbox);
    _timer?.cancel();
    super.dispose();
  }

  /// Once this job's queued actions have been sent (or dropped), reload it.
  void _onOutbox() {
    if (_job.pendingSync && !Outbox.instance.isPending(_job.id) && !Outbox.instance.syncing) {
      setState(() => _job = _job.copyWithPendingSync(false));
      _refreshJob();
    }
  }

  Widget _buildStopItems() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: widget.order.items.map((stop) {
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Card(
            elevation: 2,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Company Name',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                      color: Colors.black87,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    stop.name,
                    style: const TextStyle(fontSize: 15),
                  ),
                  const SizedBox(height: 8),

                  if (stop.noteItems.isNotEmpty)
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: ConstrainedBox(
                        constraints: BoxConstraints(minWidth: MediaQuery.of(context).size.width),
                        child: DataTable(
                          columnSpacing: 32,
                          columns: const [
                            DataColumn(label: Text('Item Name')),
                            DataColumn(label: Text('Qty')),
                          ],
                          rows: stop.noteItems.map((item) {
                            return DataRow(cells: [
                              DataCell(Text(item.itemName)),
                              DataCell(Text(item.qty.toString())),
                            ]);
                          }).toList(),
                        ),
                      ),
                    )
                  else
                    const Text('No items found for this stop'),
                ],
              ),
            ),
          ),
        );
      }).toList(),
    );
  }




  Future<void> _prepareMapData() async {
    // Never asks for permission here (it's asked at Start delivery): without
    // it the map shows the stops, but not the rider or a route.
    final position = await LocationService.quickFix();
    if (position == null) {
      _showStopsOnly();
      return;
    }

    final currentLatLng = LatLng(position.latitude, position.longitude);
    _currentLocation = currentLatLng;

    final stops = widget.order.items;
    final List<LatLng> stopLocations = [];

    final Set<Marker> markerSet = {
      Marker(
        markerId: const MarkerId('current_location'),
        position: currentLatLng,
        icon: BitmapDescriptor.defaultMarkerWithHue(BitmapDescriptor.hueAzure),
        infoWindow: const InfoWindow(title: "Your Location"),
      ),
    };

    for (var stop in stops) {
      if (stop.latitude != null &&
          stop.longitude != null &&
          stop.latitude != 0 &&
          stop.longitude != 0) {
        final point = LatLng(stop.latitude!, stop.longitude!);
        stopLocations.add(point);

        markerSet.add(
          Marker(
            markerId: MarkerId(stop.id),
            position: point,
            infoWindow: InfoWindow(title: stop.name, snippet: stop.description),
          ),
        );
      }
    }

    if (stopLocations.isEmpty) {
      setState(() {
        _markers = markerSet;
      });
      return;
    }

    // Sort stops by proximity to current location
    stopLocations.sort((a, b) {
      final distA = Geolocator.distanceBetween(
          currentLatLng.latitude, currentLatLng.longitude, a.latitude, a.longitude);
      final distB = Geolocator.distanceBetween(
          currentLatLng.latitude, currentLatLng.longitude, b.latitude, b.longitude);
      return distA.compareTo(distB);
    });

    final LatLng origin = currentLatLng;
    final LatLng destination = stopLocations.last;
    final List<LatLng> waypoints = stopLocations.length > 1
        ? stopLocations.sublist(0, stopLocations.length - 1)
        : [];

    // Animate camera to user location
    if (mapController != null) {
      mapController!.animateCamera(
        CameraUpdate.newLatLngZoom(currentLatLng, 14),
      );
    }

    try {
      final polylinePoints = await RouteService.getDetailedRoutePolyline(
        origin: origin,
        destination: destination,
        waypoints: waypoints,
      );

      setState(() {
        _markers = markerSet;
        _polylines = {
          Polyline(
            polylineId: const PolylineId('route'),
            color: Colors.blue,
            width: 4,
            points: polylinePoints,
          ),
        };
      });
    } catch (e) {
      print('Error fetching route: $e');
      setState(() {
        _markers = markerSet;
        _polylines.clear();
      });
    }
  }

  // --- lifecycle actions ------------------------------------------------

  Future<void> _onAction(String action) async {
    if (_busyAction != null) return;
    if (action == JobActions.complete) {
      await _openCompletion();
      return;
    }

    String? reason;
    String? notes;
    if (action == JobActions.reject) {
      reason = await showRejectReasonDialog(context);
      if (reason == null) return;
    } else if (action == JobActions.fail) {
      final report = await showFailReasonSheet(context, _meta);
      if (report == null) return;
      reason = report.reason;
      notes = report.notes;
    } else if (action == JobActions.returnItems) {
      final ok = await showActionConfirmDialog(
        context,
        JobActions.returnItemsQuestion(_job.lines),
        JobActions.styles[action]!.label,
      );
      if (!ok) return;
    } else if (JobActions.confirmations[action] case final question?) {
      final ok = await showActionConfirmDialog(context, question, JobActions.styles[action]!.label);
      if (!ok) return;
    }
    if (!mounted || _busyAction != null) return;

    if (action == JobActions.start) {
      // Asked here, never at login. Refusing doesn't stop the delivery.
      await TrackingService.instance.ensurePermission(explain: () => showLocationExplainer(context));
      if (!mounted || _busyAction != null) return;
    }

    final tappedAt = DateTime.now();
    setState(() => _busyAction = action);
    // Optional; only when permission is already granted.
    final position = await LocationService.quickFix();
    if (!mounted) return;
    final event = JobEvent.create(
      deliveryJob: _job.id,
      action: action,
      tappedAt: tappedAt,
      lat: position?.latitude,
      lng: position?.longitude,
      reason: reason,
      notes: notes,
    );
    await _send(event);
  }

  /// Sends [event]; Retry resends the same event (same client_event_id).
  Future<void> _send(JobEvent event) async {
    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    setState(() => _busyAction = event.action);

    final result = await JobEventService.submit(event);
    if (!mounted) return;
    setState(() => _busyAction = null);

    void show(String text, {SnackBarAction? action, Duration duration = const Duration(seconds: 4)}) =>
        messenger.showSnackBar(SnackBar(content: Text(text), action: action, duration: duration));

    switch (result.outcome) {
      case JobEventOutcome.success:
        widget.onChanged?.call();
        show(JobActions.styles[event.action]?.done ?? 'Saved');
        if (event.action == JobActions.reject) {
          // The job goes back to dispatch and is no longer this rider's.
          TrackingService.instance.removeJob(_job.id);
          Navigator.of(context).pop();
        } else {
          _applyStatus(result.status);
          if (event.action == JobActions.returnItems) {
            setState(() => _job = _job.copyWithReturnStatus(result.returnStatus ?? 'Returned'));
            TrackingService.instance.updateJob(_job);
          }
          _refreshJob();
        }
      case JobEventOutcome.conflict:
        _applyStatus(result.status);
        widget.onChanged?.call();
        show(result.message);
        _refreshJob();
      case JobEventOutcome.forbidden:
      case JobEventOutcome.notFound:
        TrackingService.instance.removeJob(_job.id);
        widget.onChanged?.call();
        show(result.message);
        Navigator.of(context).pop();
      case JobEventOutcome.invalid:
        show(result.message);
      case JobEventOutcome.network:
        show(
          result.message,
          duration: const Duration(seconds: 10),
          action: SnackBarAction(
            label: 'Retry',
            onPressed: () {
              if (mounted && _busyAction == null) _send(event);
            },
          ),
        );
      case JobEventOutcome.sessionExpired:
        break; // ApiClient is already sending the rider to the login screen.
      case JobEventOutcome.queued:
        widget.onChanged?.call();
        show(result.message);
        if (event.action == JobActions.reject) {
          TrackingService.instance.removeJob(_job.id);
          Navigator.of(context).pop();
        } else {
          setState(() => _job = _job.withPendingAction(
                status: Outbox.expectedStatus(event.action, _meta?.actionResults),
                returnStatus: event.action == JobActions.returnItems ? 'Returned' : null,
              ));
          TrackingService.instance.updateJob(_job);
        }
    }
  }

  /// Runs the Complete delivery flow, then applies what happened to this
  /// screen and the list.
  Future<void> _openCompletion() async {
    // Completing needs the server to see this job as Arrived: send anything
    // still queued first. The code and photos themselves are never queued.
    if (Outbox.instance.isPending(_job.id)) await Outbox.instance.sync();
    if (!mounted) return;
    if (Outbox.instance.isPending(_job.id)) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Completing a delivery needs a connection. Your arrival is saved; '
            'complete it when you\'re back online.'),
      ));
      return;
    }
    final flow = CompletionController(job: _job, rules: _meta?.completion ?? const CompletionRules());
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => CompleteDeliveryPage(controller: flow)));
    if (!mounted) {
      flow.dispose();
      return;
    }
    final messenger = ScaffoldMessenger.of(context);

    if (flow.result != null) {
      _applyStatus(flow.job.status);
      _refreshJob(); // picks up return_status and return_items after a partial delivery
      widget.onChanged?.call();
    } else {
      switch (flow.exit) {
        case CompletionExit.conflict:
          _applyStatus(flow.job.status);
          widget.onChanged?.call();
          messenger.showSnackBar(SnackBar(content: Text(flow.exitMessage ?? '')));
          _refreshJob();
        case CompletionExit.gone:
          widget.onChanged?.call();
          messenger.showSnackBar(SnackBar(content: Text(flow.exitMessage ?? '')));
          Navigator.of(context).pop();
        case CompletionExit.sessionExpired:
          break; // ApiClient is already sending the rider to the login screen.
        case null:
          // Closed without finishing; keep what we learned (e.g. an override).
          if (flow.job.otpRequired != _job.otpRequired) {
            setState(() => _job = _job.copyWithOtpRequired(flow.job.otpRequired));
          }
      }
    }
    flow.dispose();
  }

  /// Reloads this job (no single-job endpoint: from get_my_deliveries) so its
  /// allowed_actions and return_status match the server after a change.
  Future<void> _refreshJob() async {
    try {
      final fresh = await OrderService.fetchJob(_job.id);
      if (fresh != null) TrackingService.instance.updateJob(fresh);
      if (fresh != null && mounted) setState(() => _job = fresh);
    } catch (_) {
      // Keep what we have; the list refresh will catch up.
    }
  }

  void _applyStatus(String? status) {
    if (status == null || status.isEmpty || status == _job.status) return;
    setState(() => _job = _job.copyWithStatus(status));
    TrackingService.instance.updateJob(_job);
  }

  /// Stop markers only (no current position).
  void _showStopsOnly() {
    if (!mounted) return;
    setState(() {
      _markers = {
        for (final stop in widget.order.items)
          if (stop.latitude != null && stop.longitude != null && stop.latitude != 0 && stop.longitude != 0)
            Marker(
              markerId: MarkerId(stop.id),
              position: LatLng(stop.latitude!, stop.longitude!),
              infoWindow: InfoWindow(title: stop.name, snippet: stop.description),
            ),
      };
    });
  }

  @override
  Widget build(BuildContext context) {
    final center = _currentLocation ?? const LatLng(0.0236, 37.9062); // Kenya

    final status = JobStatus.of(_job.status);

    return Scaffold(
      appBar: AppBar(title: Text(_job.id)),
      bottomNavigationBar: JobActionBar(
        buttons: JobActions.forStatus(_job.status, meta: _meta, fallback: _job.allowedActions),
        busyAction: _busyAction,
        onPressed: _onAction,
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 8,
                  children: [
                    Chip(
                      avatar: Icon(status.icon, color: status.color, size: 18),
                      label: Text(status.label),
                    ),
                    if (_job.pendingSync)
                      const Chip(
                        key: Key('pending-sync'),
                        avatar: Icon(Icons.cloud_upload, size: 18),
                        label: Text('Pending sync'),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 16,
                  runSpacing: 12,
                  children: [
                    SizedBox(
                      width: MediaQuery.of(context).size.width / 2 - 24,
                      child: _DetailRow(icon: Icons.person, text: widget.order.customerName),
                    ),
                    SizedBox(
                      width: MediaQuery.of(context).size.width / 2 - 24,
                      child: _DetailRow(icon: Icons.location_on, text: widget.order.deliveryAddress, maxLines: 3),
                    ),
                    SizedBox(
                      width: MediaQuery.of(context).size.width / 2 - 24,
                      child: _DetailRow(icon: Icons.access_time, text: widget.order.formattedOrderTime),
                    ),
                    SizedBox(
                      width: MediaQuery.of(context).size.width / 2 - 24,
                      child: _DetailRow(icon: Icons.directions_car, text: widget.order.distanceString),
                    ),
                  ],
                ),
              ],
            ),
          ),

          // Stop Items Section
          Expanded(
            flex: 2,
            child: SingleChildScrollView(child: _buildStopItems()),
          ),

          // Map Section
          Expanded(
            flex: 3,
            child: Padding(
              padding: const EdgeInsets.all(12.0),
              child: Container(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: Colors.grey.shade300),
                ),
                clipBehavior: Clip.hardEdge,
                child: GoogleMap(
                  initialCameraPosition: CameraPosition(target: center, zoom: 12),
                  markers: _markers,
                  polylines: _polylines,
                  onMapCreated: (controller) => mapController = controller,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _DetailRow extends StatelessWidget {
  final IconData icon;
  final String text;
  final int? maxLines;

  const _DetailRow({
    required this.icon,
    required this.text,
    this.maxLines = 1,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 20, color: Colors.grey),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              maxLines: maxLines,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodyMedium,
            ),
          ),
        ],
      ),
    );
  }
}
