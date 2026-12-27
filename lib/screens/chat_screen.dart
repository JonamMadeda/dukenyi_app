import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../models/userrole.dart';
import '../theme/dukenyicolors.dart';
import '../theme/dukenyisizes.dart';

/// AI chatbot page.
///
/// UI only for now: messages are kept locally and the assistant replies
/// with a placeholder saying the AI service is not connected yet. The API
/// key/integration will replace the placeholder reply in [_send] later;
/// the page intentionally takes no store/API arguments yet so wiring it
/// up later does not change the navigation. [role] already scopes the
/// greeting and suggested questions — attendants are never prompted
/// with owner-only topics (expenses, shop-wide sales) — and the real
/// integration must gate its data access by the same role.
class ChatScreen extends StatefulWidget {
  final UserRole role;
  const ChatScreen({super.key, this.role = UserRole.owner});

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatMessage {
  final String text;
  final bool isUser;
  final DateTime time;

  const _ChatMessage({
    required this.text,
    required this.isUser,
    required this.time,
  });
}

class _ChatScreenState extends State<ChatScreen> {
  static const _ownerSuggestions = [
    'How did we sell today?',
    "What's low in stock?",
    'Top sellers this month',
    'Expenses this week',
  ];

  /// Attendant-safe questions: stock, prices and their own sales only.
  static const _attendantSuggestions = [
    "What's low in stock?",
    'How do I record a sale?',
    'What did I sell today?',
    'How do refunds work?',
  ];

  List<String> get _suggestions => widget.role == UserRole.attendant
      ? _attendantSuggestions
      : _ownerSuggestions;

  static const _placeholderReply =
      "I'm not connected to the AI service yet, so I can't answer that yet. "
      'Once connected, I will answer using your live shop data.';

  final _controller = TextEditingController();
  final _scrollController = ScrollController();
  final List<_ChatMessage> _messages = [];

  @override
  void initState() {
    super.initState();
    _messages.add(_ChatMessage(
      text: widget.role == UserRole.attendant
          ? "Hi! I'm Dukenyi AI. Ask me about stock levels, prices or "
              'the sales you recorded.\n\n'
              "I'm not connected yet — this preview shows how the chat will work."
          : "Hi! I'm Dukenyi AI. Ask me about today's sales, low stock, "
              'top sellers or expenses.\n\n'
              "I'm not connected yet — this preview shows how the chat will work.",
      isUser: false,
      time: DateTime.now(),
    ));
  }

  bool _typing = false;
  Timer? _typingTimer;

  @override
  void dispose() {
    _typingTimer?.cancel();
    _controller.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        _scrollController.jumpTo(_scrollController.position.maxScrollExtent);
      }
    });
  }

  void _send([String? preset]) {
    final text = (preset ?? _controller.text).trim();
    if (text.isEmpty) return;
    _controller.clear();
    setState(() {
      _messages
          .add(_ChatMessage(text: text, isUser: true, time: DateTime.now()));
      _typing = true;
    });
    _scrollToBottom();
    _typingTimer?.cancel();
    _typingTimer = Timer(const Duration(milliseconds: 700), () {
      if (!mounted) return;
      setState(() {
        _messages.add(_ChatMessage(
          text: _placeholderReply,
          isUser: false,
          time: DateTime.now(),
        ));
        _typing = false;
      });
      _scrollToBottom();
    });
  }

  @override
  Widget build(BuildContext context) => Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
            child: Row(
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: const BoxDecoration(
                    color: DukenyiColors.primary,
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(Icons.auto_awesome, color: Colors.white),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Dukenyi AI',
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                      Text(
                        widget.role == UserRole.attendant
                            ? 'Stock, prices and your sales'
                            : 'Sales, stock and expense questions',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          SizedBox(
            height: DukenyiSizes.buttonHeight,
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Row(
                children: [
                  for (final suggestion in _suggestions)
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ActionChip(
                        label: Text(suggestion),
                        onPressed: _typing ? null : () => _send(suggestion),
                      ),
                    ),
                ],
              ),
            ),
          ),
          Expanded(
            child: ListView.builder(
              controller: _scrollController,
              padding: const EdgeInsets.all(20),
              itemCount: _messages.length + (_typing ? 1 : 0),
              itemBuilder: (context, index) => index >= _messages.length
                  ? _typingBubble()
                  : _messageBubble(_messages[index]),
            ),
          ),
          Container(
            decoration: const BoxDecoration(
              color: DukenyiColors.surface,
              border: Border(top: BorderSide(color: DukenyiColors.border)),
            ),
            child: SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 10),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _controller,
                            textInputAction: TextInputAction.send,
                            onSubmitted: (_) => _send(),
                            decoration: const InputDecoration(
                              hintText: 'Message Dukenyi AI...',
                              // Global search-field size/border from
                              // the theme + size tokens.
                              isDense: true,
                              contentPadding: DukenyiSizes.searchFieldPadding,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        ValueListenableBuilder<TextEditingValue>(
                          valueListenable: _controller,
                          builder: (context, value, _) => IconButton(
                            tooltip: 'Send message',
                            style: IconButton.styleFrom(
                              backgroundColor: DukenyiColors.primary,
                              foregroundColor: Colors.white,
                              disabledBackgroundColor: DukenyiColors.border,
                              disabledForegroundColor:
                                  DukenyiColors.textSecondary,
                            ),
                            onPressed: value.text.trim().isEmpty
                                ? null
                                : () => _send(),
                            icon: const Icon(Icons.send),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'AI is not connected yet. Once connected, answers '
                      'will use your shop data — always confirm important '
                      'figures in Summary, Sales and Stock.',
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            fontSize: 11,
                            color: DukenyiColors.textSecondary,
                          ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      );

  Widget _messageBubble(_ChatMessage message) {
    if (message.isUser) {
      return Align(
        alignment: Alignment.centerRight,
        child: Container(
          constraints: BoxConstraints(
            maxWidth: MediaQuery.sizeOf(context).width * 0.78,
          ),
          margin: const EdgeInsets.only(bottom: 10),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: DukenyiColors.primary,
            borderRadius: BorderRadius.circular(16),
          ),
          child: Text(
            message.text,
            style: const TextStyle(
                color: Colors.white, fontSize: 14, height: 1.35),
          ),
        ),
      );
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const CircleAvatar(
          radius: 16,
          backgroundColor: DukenyiColors.primary,
          child: Icon(Icons.auto_awesome, size: 16, color: Colors.white),
        ),
        const SizedBox(width: 8),
        Flexible(
          child: Container(
            margin: const EdgeInsets.only(bottom: 10),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: DukenyiColors.surface,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: DukenyiColors.border),
            ),
            child: Text(
              message.text,
              style: const TextStyle(
                color: DukenyiColors.textPrimary,
                fontSize: 14,
                height: 1.35,
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _typingBubble() => Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const CircleAvatar(
            radius: 16,
            backgroundColor: DukenyiColors.primary,
            child: Icon(Icons.auto_awesome, size: 16, color: Colors.white),
          ),
          const SizedBox(width: 8),
          Container(
            margin: const EdgeInsets.only(bottom: 10),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            decoration: BoxDecoration(
              color: DukenyiColors.surface,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: DukenyiColors.border),
            ),
            child: const Text(
              '•••',
              style: TextStyle(
                color: DukenyiColors.textSecondary,
                fontSize: 14,
                letterSpacing: 2,
              ),
            ),
          ),
        ],
      );
}
