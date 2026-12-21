import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import '../theme/dukenyicolors.dart';
import '../widgets/common.dart';

/// Break-glass viewer for a shop's snapshot, reached only through the
/// admin's audited "Access shop data" action (reason required, logged
/// server-side in admin_access_log before the data was returned).
class ShopDataViewerScreen extends StatelessWidget {
  final String shopId;
  final String reason;
  final Map<String, dynamic> data;
  const ShopDataViewerScreen({
    super.key,
    required this.shopId,
    required this.reason,
    required this.data,
  });

  List<Map<String, dynamic>> _rows(String key) {
    final value = data[key];
    if (value is! List) return const [];
    return value.whereType<Map<String, dynamic>>().toList();
  }

  int _saleTotal(Map<String, dynamic> sale) {
    final items = sale['items'];
    if (items is! List) return 0;
    var total = 0;
    for (final item in items) {
      if (item is Map) {
        final qty = (item['quantity'] as num?)?.toInt() ?? 0;
        final sell = (item['sell'] as num?)?.toInt() ?? 0;
        total += qty * sell;
      }
    }
    return total;
  }

  Widget _statCard(String label, String value) => ShopCard(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(label.toUpperCase(),
              style: const TextStyle(
                  color: DukenyiColors.textSecondary,
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 0.8)),
          const SizedBox(height: 4),
          Text(value,
              style: const TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.2,
                  fontFeatures: [FontFeature.tabularFigures()])),
        ]),
      );

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final sales = _rows('sales');
    final products = _rows('products');
    final restocks = _rows('restocks');
    final expenses = _rows('expenses');
    final liveSales =
        sales.where((s) => s['voided'] != true).toList(growable: false);
    final revenue = liveSales.fold<int>(0, (sum, s) => sum + _saleTotal(s));
    final recentSales = [...sales]..sort((a, b) {
        final da = DateTime.tryParse(a['date']?.toString() ?? '');
        final db = DateTime.tryParse(b['date']?.toString() ?? '');
        return (db ?? DateTime.fromMillisecondsSinceEpoch(0))
            .compareTo(da ?? DateTime.fromMillisecondsSinceEpoch(0));
      });

    return Scaffold(
      appBar: AppBar(title: const Text('Shop data (audited access)')),
      body: ListView(padding: const EdgeInsets.fromLTRB(16, 20, 16, 24), children: [
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: DukenyiColors.accent.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(16),
          ),
          child: Row(children: [
            const Icon(Icons.lock_open_outlined, color: DukenyiColors.accent),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                'Break-glass access — logged\n'
                'Reason: $reason\n'
                'Shop: $shopId',
                style: textTheme.bodyMedium,
              ),
            ),
          ]),
        ),
        const SizedBox(height: 16),
        Row(children: [
          Expanded(child: _statCard('Sales records', '${sales.length}')),
          const SizedBox(width: 12),
          Expanded(child: _statCard('Revenue (non-voided)', money(revenue))),
        ]),
        const SizedBox(height: 10),
        Row(children: [
          Expanded(child: _statCard('Products', '${products.length}')),
          const SizedBox(width: 12),
          Expanded(child: _statCard('Restocks', '${restocks.length}')),
        ]),
        const SizedBox(height: 10),
        _statCard('Expenses recorded', '${expenses.length}'),
        const SizedBox(height: 20),
        Text('Products', style: textTheme.titleMedium),
        const SizedBox(height: 8),
        if (products.isEmpty)
          const EmptyState('No products in this snapshot.')
        else
          for (final p in products)
            ShopCard(
              child: ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(p['name']?.toString() ?? ''),
                subtitle: Text(
                    '${p['quantity'] ?? 0} in stock · min ${p['threshold'] ?? 0}'),
                trailing: Text(money((p['sell'] as num?)?.toInt() ?? 0),
                    style: const TextStyle(
                        fontWeight: FontWeight.w600,
                        fontFeatures: [FontFeature.tabularFigures()])),
              ),
            ),
        const SizedBox(height: 12),
        Text('Recent sales', style: textTheme.titleMedium),
        const SizedBox(height: 8),
        if (recentSales.isEmpty)
          const EmptyState('No sales in this snapshot.')
        else
          for (final s in recentSales.take(20))
            ShopCard(
              child: Row(children: [
                Expanded(
                    child: Text(
                        '${_dateLabel(s)} · ${s['payment'] ?? ''}${s['voided'] == true ? ' · voided' : ''}')),
                Text(money(_saleTotal(s)),
                    style: const TextStyle(
                        fontWeight: FontWeight.w600,
                        fontFeatures: [FontFeature.tabularFigures()])),
              ]),
            ),
        const SizedBox(height: 16),
        OutlinedButton.icon(
          onPressed: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => _RawJsonPage(
                text: const JsonEncoder.withIndent('  ').convert(data),
              ),
            ),
          ),
          icon: const Icon(Icons.code),
          label: const Text('View raw snapshot JSON'),
        ),
      ]),
    );
  }

  String _dateLabel(Map<String, dynamic> sale) {
    final parsed = DateTime.tryParse(sale['date']?.toString() ?? '');
    return parsed == null ? '' : dateLabel(parsed);
  }
}

class _RawJsonPage extends StatelessWidget {
  final String text;
  const _RawJsonPage({required this.text});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Raw snapshot JSON')),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: SelectableText(
          text,
          style: const TextStyle(fontSize: 11, fontFamily: 'monospace'),
        ),
      ),
    );
  }
}
