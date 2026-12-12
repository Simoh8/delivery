import 'package:intl/intl.dart';

/// Used when the API doesn't send a currency.
const defaultCurrency = 'KES';

final _amount = NumberFormat('#,##0.00', 'en_US');

/// "KES 2,300.00": the API's currency when present, else [defaultCurrency].
String formatMoney(double amount, [String? currency]) {
  final code = (currency == null || currency.trim().isEmpty) ? defaultCurrency : currency.trim();
  return '$code ${_amount.format(amount)}';
}
