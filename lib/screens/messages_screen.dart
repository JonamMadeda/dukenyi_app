import 'dart:async' show unawaited;

import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../repositories/shop_store.dart';
import '../theme/dukenyicolors.dart';
import '../widgets/common.dart';

const _messagesReadAtKey = 'messagesReadAtIso';

/// When this device's attendant last opened the messages inbox.
/// Null (never opened) means every message counts as unread.
Future<DateTime?> loadMessagesReadAt() async {
  final prefs = await SharedPreferences.getInstance();
  final value = prefs.getString(_messagesReadAtKey);
  return value == null ? null : DateTime.tryParse(value);
}

Future<void> markMessagesRead() async {
  final prefs = await SharedPreferences.getInstance();
  await prefs.setString(_messagesReadAtKey, DateTime.now().toIso8601String());
}

/// Owner screen: compose broadcast messages to attendant phones and
/// see what has been sent.
class OwnerMessagesScreen extends StatefulWidget {
  final ShopStore store;
  final String? authorName;
  const OwnerMessagesScreen({super.key, required this.store, this.authorName});

  @override
  State<OwnerMessagesScreen> createState() => _OwnerMessagesScreenState();
}

class _OwnerMessagesScreenState extends State<OwnerMessagesScreen> {
  final _controller = TextEditingController();
  bool _busy = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    if (_busy) return;
    final text = _controller.text.trim();
    if (text.isEmpty) {
      showMessage(context, 'Write a message first.');
      return;
    }
    setState(() => _busy = true);
    try {
      widget.store.createMessage(text, authorName: widget.authorName);
    } on ArgumentError catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        showMessage(context, e.message.toString());
      }
      return;
    }
    final saved = await persistChanges(context, widget.store,
        successMessage: 'Message sent to attendants.');
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (saved) _controller.clear();
    });
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Message attendants')),
        body: ListenableBuilder(
          listenable: widget.store,
          builder: (context, _) {
            final messages = widget.store.messages;
            return ListView(
              padding: const EdgeInsets.all(20),
              children: [
                ShopCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text('New message',
                          style: Theme.of(context).textTheme.titleMedium),
                      const SizedBox(height: 12),
                      TextField(
                        controller: _controller,
                        enabled: !_busy,
                        maxLength: 500,
                        minLines: 3,
                        maxLines: 5,
                        decoration: const InputDecoration(
                          labelText: 'Message',
                          hintText:
                              'e.g. We close early today at 6pm. Please hand over cash before leaving.',
                          counterText: '',
                        ),
                      ),
                      const SizedBox(height: 12),
                      FilledButton.icon(
                        onPressed: _busy ? null : _send,
                        icon: const Icon(Icons.send, size: 18),
                        label: Text(_busy ? 'Sending…' : 'Send to attendants'),
                      ),
                    ],
                  ),
                ),
                const SectionHeader('Sent messages'),
                if (messages.isEmpty)
                  const EmptyState('No messages sent yet.')
                else
                  for (final message in messages)
                    ShopCard(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(message.text),
                          const SizedBox(height: 6),
                          Text(
                            dateLabel(message.createdAt),
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
              ],
            );
          },
        ),
      );
}

/// Attendant inbox: broadcast messages from the shop owner. Opening
/// it marks everything read for the bell badge.
class AttendantMessagesScreen extends StatefulWidget {
  final ShopStore store;
  const AttendantMessagesScreen({super.key, required this.store});

  @override
  State<AttendantMessagesScreen> createState() =>
      _AttendantMessagesScreenState();
}

class _AttendantMessagesScreenState extends State<AttendantMessagesScreen> {
  @override
  void initState() {
    super.initState();
    unawaited(markMessagesRead());
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Messages')),
        body: ListenableBuilder(
          listenable: widget.store,
          builder: (context, _) {
            final messages = widget.store.messages;
            if (messages.isEmpty) {
              return const EmptyState('No messages from the shop owner yet.');
            }
            return ListView(
              padding: const EdgeInsets.all(20),
              children: [
                for (final message in messages)
                  ShopCard(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Icon(Icons.campaign_outlined,
                            color: DukenyiColors.primary),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(message.text),
                              const SizedBox(height: 6),
                              Text(
                                '${message.authorName ?? 'Shop owner'} · ${dateLabel(message.createdAt)}',
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            );
          },
        ),
      );
}
