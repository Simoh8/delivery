import 'package:flutter/material.dart';
import 'package:delivery/widgets/summary_card.dart';
import 'package:delivery/widgets/order_item_card.dart';
import 'package:delivery/models/order.dart';
import 'package:delivery/constants/job_status.dart';
import 'package:delivery/models/delivery_run.dart';
import 'package:delivery/models/rider_profile.dart';
import 'package:delivery/pages/transactions_page.dart';
import 'package:delivery/pages/messages_page.dart';
import 'package:delivery/pages/profile_page.dart';
import 'package:delivery/services/order_service.dart';
import 'package:delivery/services/outbox.dart';
import 'package:delivery/services/rider_service.dart';
import 'package:delivery/services/run_service.dart';
import 'package:delivery/services/tracking_service.dart';
import 'package:delivery/state/availability_controller.dart';
import 'package:delivery/utils/logout_helper.dart';
import 'package:delivery/widgets/availability_selector.dart';
import 'package:delivery/widgets/rider_details.dart';
import 'package:delivery/widgets/location_explainer.dart';
import 'package:delivery/widgets/run_card.dart';
import 'package:delivery/widgets/sync_status.dart';

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> with WidgetsBindingObserver {
  int _currentIndex = 0;
  late Future<List<OrderItemModel>> _ordersFuture;
  final _availability = AvailabilityController();

  /// The rider's runs; null until loaded or when loading failed.
  List<DeliveryRun>? _runs;
  bool _runsLoading = false;
  bool _runsFailed = false;

  /// For the licence warning; null until loaded (a failure just hides it).
  RiderProfile? _profile;

  final List<Widget> _pages = [
    Container(),
    const TransactionsPage(),
    const MessagesPage(),
    const ProfilePage(),
  ];

  @override
  void initState() {
    super.initState();
    _ordersFuture = OrderService.getAssignedOrders();
    _availability.load();
    _loadRuns();
    _loadProfile();
    WidgetsBinding.instance.addObserver(this);
    Outbox.instance
      ..onJobsChanged = _refreshData
      ..load();
    TrackingService.instance
      ..onJobsChanged = _refreshData
      ..addListener(_onTracking);
  }

  void _onTracking() {
    if (mounted) setState(() {});
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Back from Settings: permission or location services may have changed.
    if (state == AppLifecycleState.resumed) {
      TrackingService.instance.recheck();
      Outbox.instance.sync(); // a good moment to send anything queued
    }
  }

  Future<void> _loadProfile() async {
    try {
      final profile = await RiderService.getProfile();
      if (mounted) setState(() => _profile = profile);
    } catch (_) {
      // The banner is a nice-to-have; the Profile tab shows any error.
    }
  }

  Future<void> _loadRuns() async {
    setState(() => _runsLoading = true);
    try {
      final runs = await RunService.getMyRuns();
      if (mounted) {
        setState(() {
          _runs = runs;
          _runsFailed = false;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _runs = null;
          _runsFailed = true;
        });
      }
    } finally {
      if (mounted) setState(() => _runsLoading = false);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    Outbox.instance.onJobsChanged = null;
    TrackingService.instance
      ..removeListener(_onTracking)
      ..onJobsChanged = null;
    _availability.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _pages[0] = _buildHomeContent();

    return Scaffold(
      appBar: AppBar(
        title: const Text('Delivery Trips Dashboard'),
        centerTitle: true,
        actions: [
          SyncChip(outbox: Outbox.instance),
          if (TrackingService.instance.sharing)
            IconButton(
              key: const Key('tracking-indicator'),
              icon: const Icon(Icons.my_location, color: Colors.green),
              tooltip: 'Sharing location',
              onPressed: () => ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                content: Text(TrackingService.instance.gpsJobId == null
                    ? 'Sharing your location while you have goods'
                    : 'Sharing your location while delivering ${TrackingService.instance.gpsJobId}'),
              )),
            ),
          IconButton(
            icon: const Icon(Icons.logout),
            tooltip: 'Logout',
            onPressed: () => LogoutHelper.showLogoutDialog(context),
          ),
        ],
      ),
      body: _pages[_currentIndex],
      bottomNavigationBar: BottomNavigationBar(
        currentIndex: _currentIndex,
        type: BottomNavigationBarType.fixed,
        selectedItemColor: Colors.blue,
        unselectedItemColor: Colors.grey,
        items: const [
          BottomNavigationBarItem(icon: Icon(Icons.home), label: 'Home'),
          BottomNavigationBarItem(icon: Icon(Icons.list_alt), label: 'My deliveries'),
          BottomNavigationBarItem(icon: Icon(Icons.message), label: 'Notifications'),
          BottomNavigationBarItem(icon: Icon(Icons.person), label: 'Profile'),
        ],
        onTap: (index) {
          // A job may have changed on another tab (e.g. completed): the
          // server updates availability, so reload it.
          if (index == 0 && _currentIndex != 0) _availability.load();
          setState(() => _currentIndex = index);
        },
      ),
    );
  }

  Widget _buildHomeContent() {
    return RefreshIndicator(
      onRefresh: _refreshData,
      child: SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(16.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _buildLocationBanner(),
            _buildLicenceBanner(),
            AvailabilitySelector(controller: _availability),
            const SizedBox(height: 16),
            _buildRunsSection(),
            FutureBuilder<List<OrderItemModel>>(
              future: _ordersFuture,
              builder: (context, snapshot) {
                if (snapshot.connectionState == ConnectionState.waiting) {
                  return const Padding(
                    padding: EdgeInsets.all(32),
                    child: Center(child: CircularProgressIndicator()),
                  );
                }

                if (snapshot.hasError) {
                  return Padding(
                    padding: const EdgeInsets.all(32),
                    child: Center(child: Text('Error: ${snapshot.error}')),
                  );
                }

                final orders = snapshot.data ?? [];
                // Run stops are shown under their run; the rest here.
                final others = RunService.standaloneJobs(orders, _runs);

                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _buildReturningBanner(orders),
                    _buildSummarySection(orders),
                    _tripSummaryCard(orders),
                    _buildRecentOrdersSection(),
                    if (others.isEmpty)
                      _buildEmptyState()
                    else
                      ...others.take(5).map((order) => OrderItemCard(order: order, onChanged: _refreshData)), // Top 5
                  ],
                );
              },
            ),
          ],
        ),
      ),
    );
  }

  /// "Returning N items" while undelivered items are still with the rider.
  Widget _buildReturningBanner(List<OrderItemModel> orders) {
    final returns = OrderService.pendingReturns(orders);
    if (returns.jobs.isEmpty) return const SizedBox.shrink();
    final n = formatQty(returns.units);
    return Card(
      color: Colors.amber.shade100,
      margin: const EdgeInsets.only(bottom: 16),
      child: ListTile(
        key: const Key('returning-banner'),
        leading: const Icon(Icons.assignment_return),
        title: Text('Returning $n item${n == '1' ? '' : 's'}'),
        subtitle: const Text('Bring them back to the store, then confirm the return.'),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => OrderDetailsScreen(order: returns.jobs.first, onChanged: _refreshData),
        )),
      ),
    );
  }

  Widget _buildSummarySection(List<OrderItemModel> orders) {
    final completed = orders.where((o) => JobStatus.isDone(o.status)).length;
    final pending = orders.where((o) => JobStatus.isPending(o.status)).length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Today\'s Summary',
          style: Theme.of(context).textTheme.titleLarge,
        ),
        const SizedBox(height: 12),
        SizedBox(
          height: 90, // give cards a fixed height
          child: ListView(
            scrollDirection: Axis.horizontal,
            children: [
              SummaryCard(
                title: 'All Deliveries',
                value: '${orders.length}',
                color: Colors.blue,
              ),
              const SizedBox(width: 12),
              SummaryCard(
                title: 'Delivered',
                value: '$completed',
                color: Colors.green,
              ),
              const SizedBox(width: 12),
              SummaryCard(
                title: 'Pending',
                value: '$pending',
                color: Colors.orange,
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _tripSummaryCard(List<OrderItemModel> orders) {
    final completed = orders.where((o) => JobStatus.isDone(o.status)).length;
    final total = orders.length;
    final percent = total == 0 ? 0.0 : completed / total;

    return Card(
      margin: const EdgeInsets.symmetric(vertical: 16),
      child: Padding(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text('Today\'s Deliveries',
                    style: Theme.of(context).textTheme.titleMedium),
                Icon(Icons.local_shipping, color: Colors.blue.shade700),
              ],
            ),
            const SizedBox(height: 8),
            Text('$completed Completed / $total Total',
                style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
            const SizedBox(height: 12),
            LinearProgressIndicator(
              value: percent,
              backgroundColor: Colors.grey[200],
              color: Colors.green,
            ),
            const SizedBox(height: 8),
            Text('${(percent * 100).toStringAsFixed(0)}% of trips completed'),
          ],
        ),
      ),
    );
  }

  Widget _buildRecentOrdersSection() => Padding(
    padding: const EdgeInsets.symmetric(vertical: 8),
    child: Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text((_runs?.isNotEmpty ?? false) ? 'Other deliveries' : 'My deliveries',
            style: Theme.of(context).textTheme.titleLarge),
        TextButton(
          onPressed: () => _viewAllOrders(context),
          child: const Text('View All'),
        ),
      ],
    ),
  );

  Widget _buildEmptyState() => const Center(
    child: Padding(
      padding: EdgeInsets.all(32.0),
      child: Text('No orders today'),
    ),
  );

  /// Reloads jobs, runs and availability; the refresh spinner stays until
  /// all of them finish.
  Future<void> _refreshData() async {
    // Send queued actions first so the lists show the server's view.
    await Outbox.instance.sync();
    if (!mounted) return;
    final orders = OrderService.getAssignedOrders();
    setState(() => _ordersFuture = orders);
    await Future.wait<Object?>([
      orders.catchError((_) => <OrderItemModel>[]),
      _availability.load(),
      _loadRuns(),
      _loadProfile(),
    ]);
  }

  /// Goods are held but location can't be shared.
  Widget _buildLocationBanner() {
    final tracking = TrackingService.instance;
    final block = tracking.block;
    if (block == null) return const SizedBox.shrink();
    final (title, action) = switch (block) {
      TrackingBlock.servicesOff => ('Location is turned off on this phone', tracking.openLocationSettings),
      TrackingBlock.permissionForever => ("Location off — the store can't see your progress", tracking.openSettings),
      TrackingBlock.permission => (
          "Location off — the store can't see your progress",
          () => tracking.ensurePermission(explain: () => showLocationExplainer(context)),
        ),
    };
    return Card(
      color: Colors.orange.shade50,
      margin: const EdgeInsets.only(bottom: 16),
      child: ListTile(
        key: const Key('location-off-banner'),
        leading: const Icon(Icons.location_disabled, color: Colors.orange),
        title: Text(title),
        subtitle: Text(block == TrackingBlock.permission ? 'Tap to turn on location sharing.' : 'Tap to open settings.'),
        onTap: action,
      ),
    );
  }

  /// Warns when the driving licence expires soon or has expired; opens Profile.
  Widget _buildLicenceBanner() {
    final p = _profile;
    if (p == null || !p.licenceState.needsWarning) return const SizedBox.shrink();
    final badge = p.licenceBadge;
    final color = badgeColor(badge.tone);
    final expired = p.licenceState == LicenceState.expired;
    return Card(
      color: color.withValues(alpha: 0.12),
      margin: const EdgeInsets.only(bottom: 16),
      child: ListTile(
        key: const Key('licence-banner'),
        leading: Icon(Icons.warning_amber, color: color),
        title: Text('Driving licence: ${badge.label.toLowerCase()}'),
        subtitle: Text(expired ? "You won't get new deliveries until it's renewed." : 'Renew it before it expires.'),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => setState(() => _currentIndex = 3),
      ),
    );
  }

  Widget _buildRunsSection() {
    final runs = _runs;
    if (_runsFailed) {
      return Card(
        margin: const EdgeInsets.only(bottom: 16),
        child: ListTile(
          leading: const Icon(Icons.route),
          title: const Text("Couldn't load runs"),
          trailing: TextButton(onPressed: _runsLoading ? null : _loadRuns, child: const Text('Retry')),
        ),
      );
    }
    if (runs == null) {
      return _runsLoading
          ? const Padding(padding: EdgeInsets.only(bottom: 16), child: LinearProgressIndicator())
          : const SizedBox.shrink();
    }
    if (runs.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('My runs', style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 8),
        for (final run in runs)
          RunCard(
            run: run,
            onOpenStop: (stop) => Navigator.of(context).push(MaterialPageRoute(
              builder: (_) => OrderDetailsScreen(order: stop, onChanged: _refreshData),
            )),
          ),
        const SizedBox(height: 8),
      ],
    );
  }

  void _viewAllOrders(BuildContext context) {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (context) => const TransactionsPage()),
    );
  }

// Future<void> _handleLogout() async {
//   final confirmed = await showDialog<bool>(
//     context: context,
//     builder: (_) => AlertDialog(
//       title: const Text('Logout'),
//       content: const Text('Are you sure you want to log out?'),
//       actions: [
//         TextButton(
//           child: const Text('Cancel'),
//           onPressed: () => Navigator.pop(context, false),
//         ),
//         ElevatedButton(
//           child: const Text('Logout'),
//           onPressed: () => Navigator.pop(context, true),
//         ),
//       ],
//     ),
//   );
//
//   if (confirmed == true) {
//     await SessionManager.logout();
//     if (mounted) {
//       Navigator.pushAndRemoveUntil(
//         context,
//         MaterialPageRoute(builder: (_) => const SplashScreen()),
//             (route) => false,
//       );
//     }
//   }
// }

}
