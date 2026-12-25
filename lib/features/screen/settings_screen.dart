import 'dart:io';

import 'package:flutter/material.dart';
import 'package:mechanix_terminal/core/utils/constants.dart';
import 'package:mechanix_terminal/features/data/settings.dart';
import 'package:mechanix_terminal/features/widgets/color_tile.dart';
import 'package:mechanix_terminal/features/widgets/settings_tile.dart';
import 'package:mechanix_terminal/l10n/app_localizations.dart';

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

  static const _surface = Color(0xFF25262B);
  static const _border = Color(0xFF2C2D32);
  static const _textPrimary = Color(0xFFCDD6F4);
  static const _textMuted = Color(0xFF6C7086);
  static const _accent = Color(0xFFFFAB40);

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
    showModalBottomSheet(
      context: context,
      backgroundColor: _surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (_) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const SizedBox(height: 12),
          Container(
            width: 40,
            height: 4,
            decoration: BoxDecoration(
              color: _textMuted,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(height: 16),
          ...terminalThemes.map(
            (t) => ListTile(
              leading: Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  color: Color(0xFF000000 | t.bg),
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: _border),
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
              title: Text(
                t.name,
                style: const TextStyle(
                  color: _textPrimary,
                  fontFamily: 'monospace',
                  fontSize: 14,
                ),
              ),
              trailing: _themeName == t.name
                  ? const Icon(Icons.check, color: _accent, size: 18)
                  : null,
              onTap: () {
                _applyTheme(t);
                Navigator.pop(context);
              },
              splashColor: Colors.transparent,
              hoverColor: Colors.white.withValues(alpha: 0.05),
            ),
          ),
          const SizedBox(height: 24),
        ],
      ),
    );
  }

  void _showFontPicker() {
    showModalBottomSheet(
      context: context,
      backgroundColor: _surface,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (_) => _FontPickerSheet(
        initialFontSize: _fontSize,
        initialFontFamily: _fontFamily,
        onFontSizeChanged: (v) {
          setState(() {
            _fontSize = v;
          });
        },
        onFontFamilySelected: (f) {
          setState(() {
            _fontFamily = f;
          });
          Navigator.pop(context);
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    const bgColor = Color(0xFF141414); // Dark background
    const textColor = Colors.white70;
    const accentColor = Colors.deepOrange;

    final buttonStyle = ButtonStyle(
      minimumSize: const WidgetStatePropertyAll(Size(48, 48)),
      tapTargetSize: MaterialTapTargetSize.padded,
      splashFactory: NoSplash.splashFactory,
      overlayColor: WidgetStateProperty.resolveWith<Color?>((
        Set<WidgetState> states,
      ) {
        if (states.contains(WidgetState.pressed)) {
          return Colors.white.withValues(alpha: 0.2);
        }
        if (states.contains(WidgetState.hovered) ||
            states.contains(WidgetState.focused)) {
          return Colors.white.withValues(alpha: 0.05);
        }
        return null;
      }),
    );

    return Scaffold(
      backgroundColor: bgColor,
      appBar: AppBar(
        backgroundColor: bgColor,
        elevation: 0,
        toolbarHeight: 52,
        automaticallyImplyLeading: false,
        leadingWidth: 56,
        leading: IconButton(
          style: buttonStyle,
          constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
          icon: const Icon(Icons.arrow_back_ios, size: 16, color: textColor),
          onPressed: () => Navigator.pop(context),
        ),
        titleSpacing: 0,
        title: Text(
          AppLocalizations.of(context)!.settings,
          style: const TextStyle(
            color: textColor,
            fontSize: 16,
            fontFamily: 'monospace',
          ),
        ),
        actionsPadding: const EdgeInsets.symmetric(horizontal: 8.0),
        actions: [
          TextButton(
            style: buttonStyle,
            onPressed: _applySettings,
            child: Text(
              AppLocalizations.of(context)!.apply,
              style: const TextStyle(
                color: accentColor,
                fontSize: 16,
                fontFamily: 'monospace',
              ),
            ),
          ),
        ],
      ),
      body: ListView(
        children: [
          _buildSectionHeader(
            AppLocalizations.of(context)!.customize,
            textColor,
          ),
          _buildDivider(),
          SettingsTile(
            label: AppLocalizations.of(context)!.theme,
            value: _themeName,
            onTap: _showThemePicker,
          ),
          _buildDivider(),
          SettingsTile(
            label: AppLocalizations.of(context)!.font,
            value: "$_fontFamily ${_fontSize.toInt()}px",
            onTap: _showFontPicker,
          ),
          _buildSectionHeader(AppLocalizations.of(context)!.color, textColor),

          _buildDivider(),
          ColorTile(
            label: AppLocalizations.of(context)!.foreground,
            color: _colorFg,
          ),
          _buildDivider(),
          ColorTile(
            label: AppLocalizations.of(context)!.background,
            color: _colorBg,
          ),
          _buildDivider(),
          ColorTile(
            label: AppLocalizations.of(context)!.cursor,
            color: _colorCursor,
          ),
          _buildDivider(),
          ColorTile(
            label: AppLocalizations.of(context)!.selection,
            color: _colorSelection,
          ),
        ],
      ),
    );
  }

  Widget _buildSectionHeader(String title, Color color) {
    return Padding(
      padding: const EdgeInsets.only(left: 20.0, top: 16.0, bottom: 12.0),
      child: Text(
        title,
        style: TextStyle(
          color: color.withValues(alpha: 0.5),
          fontSize: 14,
          fontWeight: FontWeight.w500,
          fontFamily: 'monospace',
        ),
      ),
    );
  }

  Widget _buildDivider() {
    return const Divider(height: 1, thickness: 1, color: Color(0xFF2C2C2C));
  }
}

/// Parses `fc-list :spacing=100:charset=0041,0030 family` output into a sorted,
/// deduplicated list of monospace font family names.
List<String> parseMonospaceFontFamilies(
  String output, {
  String? currentFontFamily,
}) {
  final seen = <String>{'monospace'};
  final systemFonts = <String>[];

  for (final rawLine in output.split('\n')) {
    final name = rawLine.split(',').first.trim();
    if (name.isEmpty) continue;
    final key = name.toLowerCase();
    if (seen.add(key)) {
      systemFonts.add(name);
    }
  }

  if (systemFonts.isEmpty) {
    final fallback = <String>['monospace'];
    for (final name in fontFamilies) {
      if (seen.add(name.toLowerCase())) {
        fallback.add(name);
      }
    }
    if (currentFontFamily != null &&
        currentFontFamily.trim().isNotEmpty &&
        seen.add(currentFontFamily.trim().toLowerCase())) {
      fallback.add(currentFontFamily.trim());
    }
    return fallback;
  }

  systemFonts.sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
  final result = <String>['monospace', ...systemFonts];

  if (currentFontFamily != null &&
      currentFontFamily.trim().isNotEmpty &&
      seen.add(currentFontFamily.trim().toLowerCase())) {
    result.add(currentFontFamily.trim());
  }

  return result;
}

Future<List<String>> _loadSystemMonospaceFonts(String currentFontFamily) async {
  try {
    final result = await Process.run('fc-list', const [
      ':spacing=100:charset=0041,0030',
      'family',
    ]);
    if (result.exitCode != 0) {
      return parseMonospaceFontFamilies(
        '',
        currentFontFamily: currentFontFamily,
      );
    }
    return parseMonospaceFontFamilies(
      result.stdout.toString(),
      currentFontFamily: currentFontFamily,
    );
  } catch (_) {
    return parseMonospaceFontFamilies('', currentFontFamily: currentFontFamily);
  }
}

class _FontPickerSheet extends StatefulWidget {
  final double initialFontSize;
  final String initialFontFamily;
  final ValueChanged<double> onFontSizeChanged;
  final ValueChanged<String> onFontFamilySelected;

  const _FontPickerSheet({
    required this.initialFontSize,
    required this.initialFontFamily,
    required this.onFontSizeChanged,
    required this.onFontFamilySelected,
  });

  @override
  State<_FontPickerSheet> createState() => _FontPickerSheetState();
}

class _FontPickerSheetState extends State<_FontPickerSheet> {
  static const _border = Color(0xFF2C2D32);
  static const _textPrimary = Color(0xFFCDD6F4);
  static const _textMuted = Color(0xFF6C7086);
  static const _accent = Color(0xFFFFAB40);

  late double _tempFontSize;
  late String _tempFontFamily;
  late List<String> _families;

  @override
  void initState() {
    super.initState();
    _tempFontSize = widget.initialFontSize;
    _tempFontFamily = widget.initialFontFamily;
    _families = parseMonospaceFontFamilies(
      '',
      currentFontFamily: widget.initialFontFamily,
    );
    _loadFonts();
  }

  Future<void> _loadFonts() async {
    final loaded = await _loadSystemMonospaceFonts(_tempFontFamily);
    if (!mounted) return;
    setState(() {
      _families = loaded;
    });
  }

  @override
  Widget build(BuildContext context) {
    final maxHeight = MediaQuery.sizeOf(context).height * 0.6;

    return SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 12),
            Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: _textMuted,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            const SizedBox(height: 8),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
              child: Text(
                'Font Size: ${_tempFontSize.round()}px',
                style: const TextStyle(
                  color: _textMuted,
                  fontFamily: 'monospace',
                  fontSize: 13,
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Slider(
                value: _tempFontSize,
                min: 8,
                max: 32,
                divisions: 24,
                activeColor: _accent,
                inactiveColor: _border,
                label: '${_tempFontSize.round()}px',
                onChanged: (v) {
                  setState(() {
                    _tempFontSize = v;
                  });
                  widget.onFontSizeChanged(v);
                },
              ),
            ),
            const Divider(color: _border, height: 1),
            Flexible(
              child: ListView.builder(
                shrinkWrap: true,
                itemCount: _families.length,
                itemBuilder: (context, index) {
                  final f = _families[index];
                  return ListTile(
                    key: ValueKey<String>(f),
                    title: Text(
                      f,
                      style: TextStyle(
                        color: _textPrimary,
                        fontFamily: f,
                        fontFamilyFallback: const ['monospace'],
                        fontSize: 14,
                      ),
                    ),
                    trailing: _tempFontFamily == f
                        ? const Icon(Icons.check, color: _accent, size: 18)
                        : null,
                    onTap: () {
                      setState(() {
                        _tempFontFamily = f;
                      });
                      widget.onFontFamilySelected(f);
                    },
                    splashColor: Colors.transparent,
                    hoverColor: Colors.white.withValues(alpha: 0.05),
                  );
                },
              ),
            ),
            const SizedBox(height: 16),
          ],
        ),
      ),
    );
  }
}
