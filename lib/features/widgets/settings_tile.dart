import 'package:flutter/material.dart';
import 'package:widgets/widgets.dart';

class SettingsTile extends StatelessWidget {
  final String label, value;
  final VoidCallback onTap;

  const SettingsTile({
    super.key,
    required this.label,
    required this.value,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final mutedColor = context.colorScheme.onSurfaceVariant;

    return MechanixListTile(
      onTap: onTap,
      contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
      labelText: label,
      trailingText: value,
      trailingTextColor: mutedColor,
      trailingWidgets: [Icon(Icons.chevron_right, color: mutedColor, size: 18)],
    );
  }
}
