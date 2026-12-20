import 'package:flutter/material.dart';
import 'package:mechanix_terminal/core/utils/constants.dart';
import 'package:mechanix_terminal/features/data/settings.dart';
import 'package:mechanix_terminal/features/widgets/color_tile.dart';
import 'package:mechanix_terminal/features/widgets/settings_tile.dart';
import 'package:mechanix_terminal/l10n/app_localizations.dart';
import 'package:widgets/widgets.dart';

class TerminalSettingsPage extends StatefulWidget {
  final AppSettings settings;
  final ValueChanged<AppSettings> onSettingsChanged;

  const TerminalSettingsPage({
    super.key,
    required this.settings,
    required this.onSettingsChanged,
  });

  @override
  State<TerminalSettingsPage> createState() => _TerminalSettingsPageState();
}

class _TerminalSettingsPageState extends State<TerminalSettingsPage> {
  late double _fontSize;
  late String _fontFamily;
  late int _colorFg;
  late int _colorBg;
  late int _colorCursor;
  late int _colorSelection;
  late String _themeName;

  @override
  void initState() {
    super.initState();
    final s = widget.settings;
    _fontSize = s.fontSize;
    _fontFamily = s.fontFamily ?? 'monospace';
    _colorFg = _parseColorToInt(s.colorForeground) ?? 0xCDD6F4;
    _colorBg = _parseColorToInt(s.colorBackground) ?? 0x1E1E2E;
    _colorCursor = _parseColorToInt(s.colorCursor) ?? 0xF5C2E7;
    _colorSelection = _parseColorToInt(s.colorSelection) ?? 0x45475A;
    _themeName = _detectTheme();
  }

  /// Parses a hex color string
  int? _parseColorToInt(String? hexString) {
    if (hexString == null) return null;
    final clean = hexString.replaceFirst('#', '');
    return int.tryParse(clean, radix: 16);
  }

  /// Identifies the active theme name by comparing current background and foreground colors.
  String _detectTheme() {
    for (final t in terminalThemes) {
      if (t.bg == _colorBg && t.fg == _colorFg) return t.name;
    }
    return 'custom';
  }

  /// Applies a preset terminal color theme
  void _applyTheme(TermTheme t) {
    setState(() {
      _themeName = t.name;
      _colorFg = t.fg;
      _colorBg = t.bg;
      _colorCursor = t.cursor;
      _colorSelection = t.selection;
    });
  }

  /// Saves modified terminal preferences and notifies parent listeners.
  void _applySettings() {
    final updated = AppSettings(
      id: widget.settings.id,
      fontSize: _fontSize,
      fontFamily: _fontFamily,
      colorForeground: '#${_colorFg.toRadixString(16).padLeft(6, '0')}',
      colorBackground: '#${_colorBg.toRadixString(16).padLeft(6, '0')}',
      colorCursor: '#${_colorCursor.toRadixString(16).padLeft(6, '0')}',
      colorSelection: '#${_colorSelection.toRadixString(16).padLeft(6, '0')}',
    );
    widget.onSettingsChanged(updated);
    Navigator.pop(context);
  }

  void _showThemePicker() {
    final colorScheme = context.colorScheme;

    MechanixBottomSheet.showModal(
      context: context,
      builder: (_) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ...terminalThemes.map(
            (t) => MechanixListTile(
              key: ValueKey<String>(t.name),
              contentPadding: _tilePadding,
              leadingWidgets: [
                Container(
                  width: 32,
                  height: 32,
                  decoration: BoxDecoration(
                    color: Color(0xFF000000 | t.bg),
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(color: colorScheme.outlineVariant),
                  ),
                  child: Center(
                    child: Text(
                      'A',
                      style: TextStyle(
                        color: Color(0xFF000000 | t.fg),
                        fontFamily: 'monospace',
                        fontSize: 14,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ),
              ],
              labelText: t.name,
              trailingWidgets: [
                if (_themeName == t.name)
                  Icon(Icons.check, color: colorScheme.primary, size: 18),
              ],
              onTap: () {
                _applyTheme(t);
                Navigator.pop(context);
              },
            ),
          ),
          const SizedBox(height: 24),
        ],
      ),
    );
  }

  void _showFontPicker() {
    final colorScheme = context.colorScheme;
    final textTheme = context.textTheme;

    MechanixBottomSheet.showModal(
      context: context,
      builder: (_) {
        double tempFontSize = _fontSize;
        String tempFontFamily = _fontFamily;

        return StatefulBuilder(
          builder: (context, modalSetState) {
            return Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 20,
                    vertical: 8,
                  ),
                  child: Text(
                    'Font Size: ${_fontSize.round()}px',
                    style: textTheme.bodyMedium?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: MechanixSlider(
                    value: tempFontSize,
                    min: 8,
                    max: 32,
                    divisions: 24,
                    labelFormatter: (v) => '${v.round()}px',
                    onChanged: (v) {
                      modalSetState(() {
                        tempFontSize = v;
                      });
                      setState(() {
                        _fontSize = v;
                      });
                    },
                  ),
                ),
                const MechanixDivider(space: 0),
                ...fontFamilies.map(
                  (f) => MechanixListTile(
                    key: ValueKey<String>(f),
                    contentPadding: _tilePadding,
                    label: Text(
                      f,
                      style: f == 'monospace'
                          ? const TextStyle(fontFamily: 'monospace')
                          : null,
                    ),
                    trailingWidgets: [
                      if (tempFontFamily == f)
                        Icon(Icons.check, color: colorScheme.primary, size: 18),
                    ],
                    onTap: () {
                      modalSetState(() {
                        tempFontFamily = f;
                      });
                      setState(() {
                        _fontFamily = f;
                      });
                      Navigator.pop(context);
                    },
                  ),
                ),
                const SizedBox(height: 24),
              ],
            );
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;

    return Scaffold(
      appBar: MechanixAppBar(
        automaticallyImplyLeading: false,
        leading: MechanixIconButton.standard(
          type: IconButtonType.rounded,
          size: IconButtonSize.small,
          icon: Icons.arrow_back_ios_new,
          onPressed: () => Navigator.pop(context),
        ),
        title: Text(l10n.settings),
        actionsPadding: const EdgeInsets.symmetric(horizontal: 8.0),
        actions: [
          MechanixButton.text(label: l10n.apply, onPressed: _applySettings),
        ],
      ),
      body: ListView(
        children: [
          _SectionHeader(l10n.customize),
          const MechanixDivider(space: 0),
          SettingsTile(
            label: l10n.theme,
            value: _themeName,
            onTap: _showThemePicker,
          ),
          const MechanixDivider(space: 0),
          SettingsTile(
            label: l10n.font,
            value: "$_fontFamily ${_fontSize.toInt()}px",
            onTap: _showFontPicker,
          ),
          _SectionHeader(l10n.color),
          const MechanixDivider(space: 0),
          ColorTile(label: l10n.foreground, color: _colorFg),
          const MechanixDivider(space: 0),
          ColorTile(label: l10n.background, color: _colorBg),
          const MechanixDivider(space: 0),
          ColorTile(label: l10n.cursor, color: _colorCursor),
          const MechanixDivider(space: 0),
          ColorTile(label: l10n.selection, color: _colorSelection),
        ],
      ),
    );
  }
}

const _tilePadding = EdgeInsets.symmetric(horizontal: 20, vertical: 8);

class _SectionHeader extends StatelessWidget {
  final String title;

  const _SectionHeader(this.title);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(left: 20.0, top: 16.0, bottom: 12.0),
      child: Text(
        title,
        style: context.textTheme.labelLarge?.copyWith(
          color: context.colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }
}
