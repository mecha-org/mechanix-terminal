import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mechanix_terminal/features/data/settings.dart';
import 'package:mechanix_terminal/features/screen/settings_screen.dart';
import 'package:mechanix_terminal/features/widgets/terminal_view.dart';
import 'package:mechanix_terminal/src/rust/api/simple.dart';
import 'package:widgets/widgets.dart';

class TerminalTabs extends StatefulWidget {
  final AppSettings settings;
  final ValueChanged<AppSettings> onSettingsChanged;
  final Stream<int>? terminalStream;

  const TerminalTabs({
    super.key,
    required this.settings,
    required this.onSettingsChanged,
    this.terminalStream,
  });

  @override
  State<TerminalTabs> createState() => _TerminalTabsState();
}

class _TerminalTabsState extends State<TerminalTabs>
    with TickerProviderStateMixin {
  final List<int> _terminalIds = [];
  TabController? _tabController;

  @override
  void initState() {
    super.initState();
    _addTab();
  }

  @override
  void dispose() {
    _tabController?.dispose();
    super.dispose();
  }

  /// Spawns a new terminal session in the Rust backend and activates a new tab.
  void _addTab() {
    setState(() {
      final id = addTerminal(rows: 24, cols: 80);
      if (id != 0) {
        _terminalIds.add(id);

        _tabController?.dispose();
        _tabController = TabController(
          length: _terminalIds.length,
          vsync: this,
          initialIndex: _terminalIds.length - 1,
        );
      }
    });
  }

  /// Closes the specified terminal session, reaps its child process in Rust,
  /// and adjusts the active tab index. If all tabs are closed, exits the app.
  void _removeTab(int id) {
    setState(() {
      final indexToRemove = _terminalIds.indexOf(id);
      if (indexToRemove == -1) return;

      final activeId =
          _tabController != null && _tabController!.index < _terminalIds.length
          ? _terminalIds[_tabController!.index]
          : null;

      // Drop terminal session in Rust
      removeTerminal(id: id);
      _terminalIds.remove(id);

      // If last tab is closed, exit the application cleanly
      if (_terminalIds.isEmpty) {
        _tabController?.dispose();
        _tabController = null;
        SystemNavigator.pop();
        return;
      }

      // If active tab still exists, find its shifted index;
      // otherwise clamp to stay within valid tab bounds.
      final newIndex = (activeId == id || activeId == null)
          ? indexToRemove.clamp(0, _terminalIds.length - 1)
          : _terminalIds.indexOf(activeId).clamp(0, _terminalIds.length - 1);

      _tabController?.dispose();
      _tabController = TabController(
        length: _terminalIds.length,
        vsync: this,
        initialIndex: newIndex,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_terminalIds.isEmpty) {
      return const Scaffold(body: SizedBox.shrink());
    }

    final background =
        _parseHexColor(widget.settings.colorBackground) ?? Colors.black;
    final foreground =
        _parseHexColor(widget.settings.colorForeground) ?? Colors.white;
    final iconTheme = IconThemeData(color: foreground);

    return Scaffold(
      backgroundColor: background,
      appBar: AppBar(
        toolbarHeight: 52,
        titleSpacing: 0,
        backgroundColor: background,
        foregroundColor: foreground,
        iconTheme: iconTheme,
        actionsIconTheme: iconTheme,
        actionsPadding: const EdgeInsets.symmetric(horizontal: 8.0),
        title: TabBar(
          controller: _tabController,
          isScrollable: true,
          tabAlignment: TabAlignment.start,
          labelPadding: const EdgeInsets.symmetric(horizontal: 8.0),
          labelColor: foreground,
          unselectedLabelColor: foreground.withValues(alpha: 0.6),
          indicatorColor: foreground,
          dividerColor: Colors.transparent,
          overlayColor: const WidgetStatePropertyAll(Colors.transparent),
          splashFactory: NoSplash.splashFactory,
          tabs: _terminalIds
              .asMap()
              .entries
              .map(
                (e) => Tab(
                  key: ValueKey('tab_${e.value}'),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const SizedBox(width: 8),
                      Text("Tab ${e.key + 1}"),
                      _TabBarButton(
                        icon: Icons.close,
                        size: IconButtonSize.xSmall,
                        color: foreground,
                        tooltip: 'Close Tab',
                        onPressed: () => _removeTab(e.value),
                      ),
                    ],
                  ),
                ),
              )
              .toList(),
        ),
        actions: [
          _TabBarButton(
            icon: Icons.add,
            color: foreground,
            tooltip: 'Add Tab',
            onPressed: _addTab,
          ),
          _TabBarButton(
            icon: Icons.settings,
            color: foreground,
            tooltip: 'Settings',
            onPressed: () {
              Navigator.push(
                context,
                MaterialPageRoute(
                  fullscreenDialog: true,
                  builder: (_) => TerminalSettingsPage(
                    settings: widget.settings,
                    onSettingsChanged: widget.onSettingsChanged,
                  ),
                ),
              );
            },
          ),
        ],
      ),

      body: TabBarView(
        controller: _tabController,
        physics: const NeverScrollableScrollPhysics(),
        children: _terminalIds.asMap().entries.map((entry) {
          return TerminalView(
            key: ValueKey('term_${entry.value}'),
            terminalId: entry.value,
            settings: widget.settings,
            tabController: _tabController!,
            index: entry.key,
            terminalStream: widget.terminalStream,
            onClosed: () => _removeTab(entry.value),
          );
        }).toList(),
      ),
    );
  }
}

class _TabBarButton extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String tooltip;
  final VoidCallback onPressed;
  final IconButtonSize size;

  const _TabBarButton({
    required this.icon,
    required this.color,
    required this.tooltip,
    required this.onPressed,
    this.size = IconButtonSize.small,
  });

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: MechanixIconButton.standard(
        type: IconButtonType.rounded,
        size: size,
        showFocusIndicator: false,
        icon: icon,
        foregroundColor: color,
        hoverForegroundColor: color,
        pressedForegroundColor: color,
        hoverColor: Colors.transparent,
        pressedColor: Colors.transparent,
        onPressed: onPressed,
      ),
    );
  }
}

Color? _parseHexColor(String? hex) {
  final rgb = int.tryParse(hex?.replaceFirst('#', '') ?? '', radix: 16);
  return rgb == null ? null : Color(0xFF000000 | rgb);
}
