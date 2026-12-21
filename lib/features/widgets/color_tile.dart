import 'package:flutter/material.dart';
import 'package:widgets/widgets.dart';

class ColorTile extends StatelessWidget {
  final String label;
  final int color;

  const ColorTile({super.key, required this.label, required this.color});

  @override
  Widget build(BuildContext context) {
    final colorScheme = context.colorScheme;
    final textTheme = context.textTheme;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
      child: Row(
        children: [
          Text(
            label,
            style: textTheme.bodyLarge?.copyWith(color: colorScheme.onSurface),
          ),
          const Spacer(),
          Container(
            width: 24,
            height: 24,
            decoration: BoxDecoration(
              color: Color(0xFF000000 | color),
              borderRadius: BorderRadius.circular(4),
              border: Border.all(color: colorScheme.outlineVariant),
            ),
          ),
          const SizedBox(width: 10),
          Text(
            '#${color.toRadixString(16).toUpperCase().padLeft(6, '0')}',
            style: textTheme.bodySmall?.copyWith(
              color: colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}
