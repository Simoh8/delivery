// widgets/order_item_card.dart
import 'package:flutter/material.dart';
import 'package:delivery/models/order.dart';
import 'package:delivery/pages/transactions_page.dart';

class OrderItemCard extends StatelessWidget {
  final OrderItemModel order;

  /// Called when the job changed on the details screen.
  final VoidCallback? onChanged;

  const OrderItemCard({super.key, required this.order, this.onChanged});

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 8),
      child: ListTile(
        leading: CircleAvatar(
          backgroundColor: order.statusColor.withOpacity(0.2),
          child: Icon(order.statusIcon, color: order.statusColor),
        ),
        title: Text(order.customerName),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(order.deliveryAddress),
            Text('${order.formattedAmount} • ${order.itemCountString}'),
          ],
        ),
        trailing: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(order.formattedOrderTime),
            const SizedBox(height: 4),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                color: order.statusColor,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                order.pendingSync ? '${order.statusString} · pending sync' : order.statusString,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 12,
                ),
              ),
            ),
          ],
        ),
        onTap: () => _showOrderDetails(context, order),
      ),
    );
  }

  void _showOrderDetails(BuildContext context, OrderItemModel order) {
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => OrderDetailsScreen(order: order, onChanged: onChanged)),
    );
  }
}
