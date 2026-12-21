import 'package:flutter/material.dart';
import 'package:mechanix_terminal/src/rust/terminal.dart' show SearchResult;

class TerminalSearchBar extends StatelessWidget {
  static const double height = 40;

  final TextEditingController controller;
  final FocusNode focusNode;
  final SearchResult? result;
  final ValueChanged<String> onChanged;
  final VoidCallback onPrevious;
  final VoidCallback onNext;
  final VoidCallback onClose;
  final Color background;
  final Color foreground;

  const TerminalSearchBar({
    super.key,
    required this.controller,
    required this.focusNode,
    required this.result,
    required this.onChanged,
    required this.onPrevious,
    required this.onNext,
    required this.onClose,
    required this.background,
    required this.foreground,
  });

  /// Blank while the field is empty, "0/0" when nothing is found.
  String get _counter {
    if (controller.text.isEmpty) return '';
    final found = result;
    if (found == null || found.total == 0) return '0/0';
    return '${found.index}/${found.total}';
  }

  @override
  Widget build(BuildContext context) {
    final hasMatches = (result?.total ?? 0) > 0;
    final dim = foreground.withValues(alpha: 0.6);

    return Container(
      height: height,
      decoration: BoxDecoration(
        color: Color.alphaBlend(foreground.withValues(alpha: 0.08), background),
        border: Border(
          top: BorderSide(color: foreground.withValues(alpha: 0.2)),
        ),
      ),
      child: Row(
        children: [
          const SizedBox(width: 10),
          Icon(Icons.search, size: 18, color: dim),
          const SizedBox(width: 8),
          Expanded(
            child: TextField(
              key: const ValueKey('search_field'),
              controller: controller,
              focusNode: focusNode,
              onChanged: onChanged,
              onEditingComplete: () {},
              cursorColor: foreground,
              style: TextStyle(color: foreground, fontSize: 14),
              decoration: const InputDecoration.collapsed(hintText: null),
            ),
          ),
          Text(
            _counter,
            key: const ValueKey('search_counter'),
            style: TextStyle(color: dim, fontSize: 13),
          ),
          const SizedBox(width: 4),
          _SearchButton(
            key: const ValueKey('search_previous'),
            icon: Icons.keyboard_arrow_up,
            tooltip: 'Previous match',
            color: foreground,
            onPressed: hasMatches ? onPrevious : null,
          ),
          _SearchButton(
            key: const ValueKey('search_next'),
            icon: Icons.keyboard_arrow_down,
            tooltip: 'Next match',
            color: foreground,
            onPressed: hasMatches ? onNext : null,
          ),
          _SearchButton(
            key: const ValueKey('search_close'),
            icon: Icons.close,
            tooltip: 'Close search',
            color: foreground,
            onPressed: onClose,
          ),
        ],
      ),
    );
  }
}

class _SearchButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final Color color;
  final VoidCallback? onPressed;

  const _SearchButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.color,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    return IconButton(
      icon: Icon(icon),
      iconSize: 20,
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints.tightFor(
        width: TerminalSearchBar.height,
        height: TerminalSearchBar.height,
      ),
      color: color,
      disabledColor: color.withValues(alpha: 0.3),
      tooltip: tooltip,
      onPressed: onPressed,
    );
  }
}
