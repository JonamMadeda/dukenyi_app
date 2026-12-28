import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../models/team_records.dart';
import '../repositories/shop_store.dart';
import '../theme/dukenyicolors.dart';
import '../widgets/common.dart';
import 'attendant_dashboard.dart';

/// End-of-shift handover for an attendant: declares the cash counted
/// in the till (plus any opening float) against today's expected
/// collections. Recorded in the store so it syncs to the owner, who
/// sees it on the Daily Closing screen.
class HandoverScreen extends StatefulWidget {
  final ShopStore store;
  final String? operatorId;
  final String? operatorName;
  const HandoverScreen({
    super.key,
    required this.store,
    this.operatorId,
    this.operatorName,
  });

  @override
  State<HandoverScreen> createState() => _HandoverScreenState();
}

class _HandoverScreenState extends State<HandoverScreen> {
  final _floatController = TextEditingController();
  final _declaredController = TextEditingController();
  final _noteController = TextEditingController();
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _floatController.dispose();
    _declaredController.dispose();
    _noteController.dispose();
    super.dispose();
  }

  bool _isMine(HandoverRecord handover) => widget.operatorId != null
      ? handover.operatorId == widget.operatorId
      : handover.operatorId == null &&
          handover.operatorName == widget.operatorName;

  HandoverRecord? _todayHandover() {
    final now = DateTime.now();
    for (final handover in widget.store.handovers) {
      if (_isMine(handover) &&
          handover.day.year == now.year &&
          handover.day.month == now.month &&
          handover.day.day == now.day) {
        return handover;
      }
    }
    return null;
  }

  int? _parseOptionalAmount(String text) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return 0;
    return int.tryParse(trimmed);
  }

  int get _openingFloat => _parseOptionalAmount(_floatController.text) ?? 0;

  Future<void> _shareRecord(HandoverRecord handover) {
    final name = handover.operatorName;
    final difference = handover.cashDifference;
    final text = [
      'Dukenyi handover — ${dateLabel(handover.recordedAt)}',
      if (name != null) 'Attendant: $name',
      'Opening float: ${money(handover.openingFloat)}',
      'Cash counted: ${money(handover.declaredCash)}',
      'Expected till: ${money(handover.expectedTillCash)}',
      'Difference: ${difference < 0 ? 'Short by ${money(-difference)}' : money(difference)}',
      'M-Pesa expected: ${money(handover.expectedMpesa)}',
      if (handover.note.isNotEmpty) 'Note: ${handover.note}',
    ].join('\n');
    return shareText(
      context,
      text,
      subject: 'Dukenyi handover',
      fallbackMessage:
          'Handover copied. Paste it into a message to the shop owner.',
    );
  }

  Future<void> _submit() async {
    if (_busy) return;
    final openingFloat = _parseOptionalAmount(_floatController.text);
    final declaredText = _declaredController.text.trim();
    final declared = declaredText.isEmpty ? null : int.tryParse(declaredText);
    if (openingFloat == null || openingFloat < 0) {
      setState(() => _error =
          'Enter the opening float as a whole KSh amount (0 if none).');
      return;
    }
    if (declared == null || declared < 0) {
      setState(() => _error = 'Enter the cash counted in the till.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      widget.store.recordHandover(
        operatorId: widget.operatorId,
        operatorName: widget.operatorName,
        openingFloat: openingFloat,
        declaredCash: declared,
        note: _noteController.text,
      );
    } on ArgumentError catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = e.message.toString();
        });
      }
      return;
    }
    final saved = await persistChanges(context, widget.store,
        successMessage: 'Handover recorded. The shop owner can see it.');
    if (!mounted) return;
    if (saved) {
      Navigator.pop(context, true);
    } else {
      setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('End-of-shift handover')),
        body: ListenableBuilder(
          listenable: widget.store,
          builder: (context, _) => _buildBody(context),
        ),
      );

  Widget _buildBody(BuildContext context) {
    final existing = _todayHandover();
    if (existing != null) return _completedView(context, existing);
    final activity = attendantTodayActivity(widget.store, widget.operatorId);
    final expectedTill = activity.cash + _openingFloat;
    final declared = _declaredController.text.trim().isEmpty
        ? null
        : int.tryParse(_declaredController.text.trim());
    final difference = declared == null ? null : declared - expectedTill;
    final textTheme = Theme.of(context).textTheme;
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Text(
          'Count the cash in the till, then record it here. The owner '
          'sees this handover with your expected amounts.',
          style: textTheme.bodySmall,
        ),
        const SizedBox(height: 16),
        ShopCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Expected today', style: textTheme.titleMedium),
              const SizedBox(height: 12),
              _amountRow('Cash sales (net of refunds)', activity.cash),
              const SizedBox(height: 6),
              _amountRow('M-Pesa expected', activity.mpesa),
              const SizedBox(height: 6),
              Text(
                '${activity.salesCount} ${activity.salesCount == 1 ? 'sale' : 'sales'} · '
                '${activity.itemCount} items',
                style: textTheme.bodySmall,
              ),
            ],
          ),
        ),
        ShopCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                controller: _floatController,
                enabled: !_busy,
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                onChanged: (_) => setState(() => _error = null),
                decoration: const InputDecoration(
                  labelText: 'Opening float in the till (KSh)',
                  helperText:
                      'Cash already in the till at opening. Leave blank for none.',
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _declaredController,
                enabled: !_busy,
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                onChanged: (_) => setState(() => _error = null),
                decoration: const InputDecoration(
                  labelText: 'Cash counted in the till (KSh)',
                  prefixText: 'KSh ',
                ),
              ),
              if (difference != null) ...[
                const SizedBox(height: 8),
                Text(
                  difference == 0
                      ? 'Matches the expected till cash.'
                      : difference < 0
                          ? 'Short by ${money(-difference)} against the expected till.'
                          : 'Over by ${money(difference)} against the expected till.',
                  style: TextStyle(
                    color: difference == 0
                        ? DukenyiColors.success
                        : difference < 0
                            ? DukenyiColors.error
                            : DukenyiColors.accent,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ],
          ),
        ),
        ShopCard(
          child: TextField(
            controller: _noteController,
            enabled: !_busy,
            maxLength: 200,
            maxLines: 2,
            onChanged: (_) => setState(() => _error = null),
            decoration: const InputDecoration(
              labelText: 'Note for the owner (optional)',
              hintText: 'e.g. Small cash sale not in the system',
              counterText: '',
            ),
          ),
        ),
        if (_error != null) ...[
          Text(_error!, style: const TextStyle(color: DukenyiColors.error)),
          const SizedBox(height: 12),
        ],
        FilledButton(
          onPressed: _busy ? null : _submit,
          child: Text(_busy ? 'Saving…' : 'Record handover'),
        ),
      ],
    );
  }

  Widget _amountRow(String label, int amount) => Row(children: [
        Expanded(child: Text(label)),
        Text(
          money(amount),
          style: const TextStyle(
            fontWeight: FontWeight.w600,
            fontFeatures: [FontFeature.tabularFigures()],
          ),
        ),
      ]);

  Widget _completedView(BuildContext context, HandoverRecord handover) {
    final textTheme = Theme.of(context).textTheme;
    final difference = handover.cashDifference;
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        const Icon(Icons.check_circle_outline,
            size: 48, color: DukenyiColors.success),
        const SizedBox(height: 12),
        Text(
          'Handed over today',
          textAlign: TextAlign.center,
          style: textTheme.titleLarge,
        ),
        const SizedBox(height: 4),
        Text(
          dateLabel(handover.recordedAt),
          textAlign: TextAlign.center,
          style: textTheme.bodySmall,
        ),
        const SizedBox(height: 20),
        ShopCard(
          child: Column(children: [
            _amountRow('Cash counted', handover.declaredCash),
            const SizedBox(height: 6),
            _amountRow('Opening float', handover.openingFloat),
            const SizedBox(height: 6),
            _amountRow('Cash sales (net)', handover.expectedCash),
            const SizedBox(height: 6),
            _amountRow('Expected till cash', handover.expectedTillCash),
            const SizedBox(height: 6),
            _amountRow('M-Pesa expected', handover.expectedMpesa),
            const Divider(height: 20),
            _amountRow(
              'Difference',
              difference,
            ),
            if (handover.note.isNotEmpty) ...[
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerLeft,
                child:
                    Text('Note: ${handover.note}', style: textTheme.bodySmall),
              ),
            ],
          ]),
        ),
        FilledButton.icon(
          onPressed: () => _shareRecord(handover),
          icon: const Icon(Icons.share_outlined),
          label: const Text('Share handover'),
        ),
      ],
    );
  }
}
