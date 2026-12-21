import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mechanix_terminal/core/utils/constants.dart';
import 'package:mechanix_terminal/features/data/settings.dart';
import 'package:mechanix_terminal/features/data/terminal_screen.dart';
import 'package:mechanix_terminal/features/widgets/terminal_painter.dart';
import 'package:mechanix_terminal/features/widgets/terminal_search_bar.dart';
import 'package:mechanix_terminal/src/rust/api/simple.dart';
import 'package:mechanix_terminal/src/rust/terminal.dart'
    show SearchResult, TerminalRow;

class TerminalView extends StatefulWidget {
  final int terminalId;
  final AppSettings settings;
  final TabController tabController;
  final int index;
  final Stream<int>? terminalStream;
  final VoidCallback? onClosed;

  const TerminalView({
    super.key,
    required this.terminalId,
    required this.settings,
    required this.tabController,
    required this.index,
    this.terminalStream,
    this.onClosed,
  });

  @override
  State<TerminalView> createState() => _TerminalViewState();
}

class _TerminalViewState extends State<TerminalView>
    with AutomaticKeepAliveClientMixin {
  TerminalScreen _screen = TerminalScreen();
  StreamSubscription? _subscription;
  final FocusNode _focusNode = FocusNode();

  // ── SEARCH STATE ───────────────────────────────────────────────────────────
  bool _searchOpen = false;
  final TextEditingController _searchText = TextEditingController();
  final FocusNode _searchFocus = FocusNode();
  SearchResult? _searchResult;

  // ── TEXT SELECTION STATE ───────────────────────────────────────────────────
  // Cell coordinates (col, row) for selection anchor and active end.
  ({int col, int row})? _selectionStart;
  ({int col, int row})? _selectionEnd;
  bool _isSelecting = false;

  // ── MULTI-TAP STATE ────────────────────────────────────────────────────────
  int _tapCount = 0;
  Timer? _tapTimer;
  Offset? _lastTapPosition;
  ({int col, int row})? _lastTapCell;
  int? _tapPointer;

  bool get _isActive => widget.tabController.index == widget.index;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _focusNode.addListener(_handleFocusChange);
    widget.tabController.addListener(_handleTabChange);

    if (_isActive) {
      _activateTerminal();
    }

    _subscription = widget.terminalStream?.listen(_onStreamEvent);
    _loadFullScreen();
  }

  // A fresh view holds no rows, so ask Rust to resend the whole screen.
  void _loadFullScreen() {
    _screen = TerminalScreen();
    final update = getTerminalUpdate(id: widget.terminalId, forceFull: true);
    if (update == null) return;
    _screen.apply(update);
    if (update.isClosed) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          widget.onClosed?.call();
        }
      });
    }
  }

  @override
  void didUpdateWidget(covariant TerminalView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.tabController != widget.tabController) {
      oldWidget.tabController.removeListener(_handleTabChange);
      widget.tabController.addListener(_handleTabChange);

      if (_isActive) {
        _activateTerminal();
        _fetchLatestFrame();
      }
    }
    if (oldWidget.terminalId != widget.terminalId ||
        oldWidget.terminalStream != widget.terminalStream) {
      _subscription?.cancel();
      _subscription = widget.terminalStream?.listen(_onStreamEvent);
      _loadFullScreen();
    }
  }

  @override
  void dispose() {
    _focusNode.removeListener(_handleFocusChange);
    widget.tabController.removeListener(_handleTabChange);
    _subscription?.cancel();
    _tapTimer?.cancel();
    _searchText.dispose();
    _searchFocus.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  void _onStreamEvent(int id) {
    if (id != widget.terminalId || !mounted) return;

    // Inactive tabs skip frame fetch; only check closure for background tab cleanup.
    if (!_isActive) {
      if (isTerminalClosed(id: widget.terminalId)) {
        widget.onClosed?.call();
      }
      return;
    }

    _applyLatestUpdate();
  }

  // Fetches latest buffered output when tab becomes active.
  void _fetchLatestFrame() {
    if (!mounted) return;
    _applyLatestUpdate();
  }

  // Patches only the rows Rust reports as changed since the last update.
  void _applyLatestUpdate() {
    final update = getTerminalUpdate(id: widget.terminalId, forceFull: false);
    if (update == null) return;
    if (update.isClosed) {
      widget.onClosed?.call();
      return;
    }
    setState(() {
      _screen.apply(update);
    });
  }

  void _handleFocusChange() {
    if (mounted) {
      setState(() {});
    }
  }

  void _handleTabChange() {
    if (_isActive) {
      _activateTerminal();
      _fetchLatestFrame();
    }
  }

  void _activateTerminal() {
    setActiveTerminal(id: widget.terminalId);

    if (mounted) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_focusNode.hasFocus) {
          _focusNode.requestFocus();
        }
      });
    }
  }

  // ── SELECTION HELPERS ──────────────────────────────────────────────────────

  /// Characters that end a word on double-tap, as in Alacritty.
  static const String _wordSeparators = ',│`|:"\' ()[]{}<>\t';

  /// The character in each column of [line]. Rust leaves wide-character
  /// spacers out of the row text, so a spacer column holds ''.
  static List<String> _cellChars(TerminalRow? line, int cols) {
    final cells = List<String>.filled(cols, ' ');
    if (line == null) return cells;
    final chars = line.text.characters.toList();
    int charIdx = 0;
    for (int x = 0; x < cols; x++) {
      final isSpacer = x < line.flags.length && (line.flags[x] & 512) != 0;
      if (isSpacer) {
        cells[x] = '';
      } else if (charIdx < chars.length) {
        cells[x] = chars[charIdx++];
      }
    }
    return cells;
  }

  /// Whether row [y] continues on the next row (bit 7 of its last cell: WRAPLINE).
  bool _rowWraps(int y) {
    final flags = _screen.lines[y]?.flags;
    return flags != null && flags.isNotEmpty && (flags.last & 128) != 0;
  }

  /// A spacer belongs to the wide character before it, so it counts as a word.
  static bool _isWordChar(String c) =>
      c.isEmpty || !_wordSeparators.contains(c);

  /// The word under [cell], following wrapped rows, or null on a space or separator.
  ({({int col, int row}) start, ({int col, int row}) end})? _wordAt(
    ({int col, int row}) cell,
  ) {
    final screen = _screen;
    final rowCells = <int, List<String>>{};
    String at(int col, int row) => rowCells.putIfAbsent(
      row,
      () => _cellChars(screen.lines[row], screen.cols),
    )[col];

    if (!_isWordChar(at(cell.col, cell.row))) return null;

    var start = cell;
    while (true) {
      if (start.col > 0 && _isWordChar(at(start.col - 1, start.row))) {
        start = (col: start.col - 1, row: start.row);
      } else if (start.col == 0 &&
          start.row > 0 &&
          _rowWraps(start.row - 1) &&
          _isWordChar(at(screen.cols - 1, start.row - 1))) {
        start = (col: screen.cols - 1, row: start.row - 1);
      } else {
        break;
      }
    }

    var end = cell;
    while (true) {
      if (end.col < screen.cols - 1 && _isWordChar(at(end.col + 1, end.row))) {
        end = (col: end.col + 1, row: end.row);
      } else if (end.col == screen.cols - 1 &&
          end.row < screen.rows - 1 &&
          _rowWraps(end.row) &&
          _isWordChar(at(0, end.row + 1))) {
        end = (col: 0, row: end.row + 1);
      } else {
        break;
      }
    }
    return (start: start, end: end);
  }

  /// The whole line under [cell], including the rows it wraps across.
  ({({int col, int row}) start, ({int col, int row}) end}) _lineAt(
    ({int col, int row}) cell,
  ) {
    int top = cell.row;
    while (top > 0 && _rowWraps(top - 1)) {
      top--;
    }
    int bottom = cell.row;
    while (bottom < _screen.rows - 1 && _rowWraps(bottom)) {
      bottom++;
    }
    return (
      start: (col: 0, row: top),
      end: (col: _screen.cols - 1, row: bottom),
    );
  }

  int _countTap(PointerDownEvent event, ({int col, int row}) cell) {
    final last = _lastTapPosition;
    final isNear = event.kind == PointerDeviceKind.touch
        ? last != null &&
              (event.localPosition - last).distance <= kDoubleTapSlop
        : cell == _lastTapCell;
    final isQuick = _tapTimer?.isActive ?? false;

    _tapTimer?.cancel();
    _lastTapPosition = event.localPosition;
    _lastTapCell = cell;
    return isNear && isQuick ? _tapCount % 3 + 1 : 1;
  }

  /// Copies the current selection to the clipboard, if it holds any text.
  void _copySelection() {
    if (_screen.isEmpty) return;
    final text = _extractSelection(_screen);
    if (text.trim().isNotEmpty) {
      Clipboard.setData(ClipboardData(text: text));
    }
  }

  // ── SEARCH HELPERS ─────────────────────────────────────────────────────────
  void _openSearch() {
    setState(() => _searchOpen = true);
    _searchText.selection = TextSelection(
      baseOffset: 0,
      extentOffset: _searchText.text.length,
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _searchOpen) _searchFocus.requestFocus();
    });
  }

  void _runSearch(String query) {
    if (query.isEmpty) {
      clearTerminalSearch(id: widget.terminalId);
      _showMatch(null);
    } else {
      _showMatch(searchTerminal(id: widget.terminalId, query: query));
    }
  }

  /// Moves to the previous (older) or next (newer) match.
  void _stepSearch({required bool backward}) {
    if (!_searchOpen || _searchText.text.isEmpty) return;
    _showMatch(searchTerminalStep(id: widget.terminalId, backward: backward));
  }

  /// Shows the match as the selection, so Ctrl+Shift+C copies it.
  void _showMatch(SearchResult? result) {
    final found = result != null && result.total > 0;
    setState(() {
      _searchResult = result;
      _selectionStart = found
          ? (col: result.startCol, row: result.startRow)
          : null;
      _selectionEnd = found ? (col: result.endCol, row: result.endRow) : null;
    });
  }

  /// Closes the bar; the last match stays selected.
  void _closeSearch() {
    clearTerminalSearch(id: widget.terminalId);
    setState(() {
      _searchOpen = false;
      _searchResult = null;
    });
    _focusNode.requestFocus();
  }

  /// Ctrl+Shift+F/G/H/J from the terminal or the bar; Enter, Shift+Enter and
  /// Esc only while the bar has focus.
  KeyEventResult _handleSearchKey(FocusNode node, KeyEvent event) {
    final shortcut = searchShortcutFor(event);
    if (shortcut != null) {
      switch (shortcut) {
        case SearchShortcut.open:
          _openSearch();
        case SearchShortcut.next:
          _stepSearch(backward: false);
        case SearchShortcut.previous:
          _stepSearch(backward: true);
        case SearchShortcut.clearHighlight:
          setState(() {
            _selectionStart = null;
            _selectionEnd = null;
          });
      }
      return KeyEventResult.handled;
    }

    if (!_searchFocus.hasFocus || event is KeyUpEvent) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter) {
      // Enter goes to the next match, Shift+Enter to the previous one.
      _stepSearch(backward: HardwareKeyboard.instance.isShiftPressed);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.escape) {
      _closeSearch();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  /// Pastes the clipboard into the terminal (Ctrl+Shift+V and middle-click).
  Future<void> _pasteClipboard() async {
    final text = (await Clipboard.getData(Clipboard.kTextPlain))?.text;
    if (mounted && text != null && text.isNotEmpty) {
      pasteTerminal(id: widget.terminalId, input: text);
    }
  }

  /// Convert a pixel offset to a terminal cell coordinate.
  ({int col, int row}) _pixelToCell(
    Offset position,
    double charWidth,
    double charHeight, {
    double padLeft = 0.0,
    double padTop = 0.0,
  }) {
    final screen = _screen;
    int col = ((position.dx - padLeft) / charWidth).floor();
    int row = ((position.dy - padTop) / charHeight).floor();
    if (!screen.isEmpty) {
      col = col.clamp(0, screen.cols - 1);
      row = row.clamp(0, screen.rows - 1);
    } else {
      col = col.clamp(0, 9999);
      row = row.clamp(0, 9999);
    }
    return (col: col, row: row);
  }

  /// Extract the plain-text content of the current selection from [screen].
  String _extractSelection(TerminalScreen screen) {
    final start = _selectionStart;
    final end = _selectionEnd;
    if (start == null || end == null) return '';

    // Normalise so startCell always comes before endCell in reading order.
    final ({int col, int row}) a;
    final ({int col, int row}) b;
    if (start.row < end.row || (start.row == end.row && start.col <= end.col)) {
      a = start;
      b = end;
    } else {
      a = end;
      b = start;
    }

    final buffer = StringBuffer();
    for (int y = a.row; y <= b.row; y++) {
      if (y >= screen.rows) break;
      final line = screen.lines[y];
      final cells = _cellChars(line, screen.cols);
      final flags = line?.flags;

      final startCol = (y == a.row) ? a.col.clamp(0, screen.cols - 1) : 0;
      final endCol = (y == b.row)
          ? b.col.clamp(0, screen.cols - 1)
          : screen.cols - 1;

      bool isWrapped = false;
      if (y < b.row && flags != null && flags.isNotEmpty) {
        isWrapped = (flags[flags.length - 1] & 128) != 0; // bit 7: WRAPLINE
      }

      for (int x = startCol; x <= endCol; x++) {
        buffer.write(cells[x]); // a wide-character spacer is ''
      }

      if (y < b.row && !isWrapped) {
        buffer.write('\n');
      }
    }

    // Trim trailing spaces on each line, like a real terminal.
    return buffer.toString().split('\n').map((l) => l.trimRight()).join('\n');
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);

    final fontSize = widget.settings.fontSize;
    final fontFamily = widget.settings.fontFamily ?? fontFamilies[0];

    // Compute char metrics once here with fixed strut/height so pointer handlers and painter agree.
    final measureStyle = ui.TextStyle(
      fontFamily: fontFamily,
      fontFamilyFallback: const ['monospace'],
      fontSize: fontSize,
      height: 1.0,
    );
    final measureParaStyle = ui.ParagraphStyle(
      fontSize: fontSize,
      fontFamily: fontFamily,
      height: 1.0,
    );
    final measurePb = ui.ParagraphBuilder(measureParaStyle)
      ..pushStyle(measureStyle)
      ..addText('X');
    final charMeasure = measurePb.build()
      ..layout(const ui.ParagraphConstraints(width: double.infinity));
    final double charWidth = charMeasure.maxIntrinsicWidth;
    final double charHeight = charMeasure.height;

    final terminal = LayoutBuilder(
      builder: (context, constraints) {
        final availableWidth = constraints.maxWidth;
        final availableHeight = constraints.maxHeight;

        final cols = (availableWidth / charWidth).floor().clamp(10, 500);
        final rows = (availableHeight / charHeight).floor().clamp(5, 200);

        final gridWidth = cols * charWidth;
        final gridHeight = rows * charHeight;

        final horizontalPadding = ((availableWidth - gridWidth) / 2.0).clamp(
          0.0,
          double.infinity,
        );
        final verticalPadding = ((availableHeight - gridHeight) / 2.0).clamp(
          0.0,
          double.infinity,
        );

        if (_screen.isEmpty || _screen.rows != rows || _screen.cols != cols) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) {
              resizeTerminal(id: widget.terminalId, rows: rows, cols: cols);
            }
          });
        }

        final activeTheme = terminalThemes.firstWhere(
          (t) =>
              _parseHexColor(widget.settings.colorBackground)?.toARGB32() ==
                  (0xFF000000 | t.bg) ||
              _parseHexColor(widget.settings.colorForeground)?.toARGB32() ==
                  (0xFF000000 | t.fg),
          orElse: () => terminalThemes[0],
        );

        final backgroundColor =
            _parseHexColor(widget.settings.colorBackground) ??
            Theme.of(context).scaffoldBackgroundColor;
        final paintStyle = TerminalPaintStyle(
          fontSize: fontSize,
          cellWidth: charWidth,
          cellHeight: charHeight,
          textColor:
              _parseHexColor(widget.settings.colorForeground) ??
              Theme.of(context).textTheme.bodyMedium?.color ??
              Colors.white,
          backgroundColor: backgroundColor,
          cursorColor:
              _parseHexColor(widget.settings.colorCursor) ?? Colors.white70,
          fontFamily: fontFamily,
          terminalId: widget.terminalId,
          colorPalette: activeTheme.palette,
        );

        return Listener(
          behavior: HitTestBehavior.opaque,
          // ── Mouse-wheel scrolling ──────────────────────────────────────────────
          onPointerSignal: (pointerSignal) {
            if (pointerSignal is PointerScrollEvent) {
              // Negate the dy to match Alacritty's scroll direction:
              // Flutter: dy < 0 is wheel UP, dy > 0 is wheel DOWN
              // Alacritty: positive delta scrolls UP (into history), negative delta scrolls DOWN
              final int lines = (-pointerSignal.scrollDelta.dy / charHeight)
                  .round();
              if (lines != 0) {
                scrollTerminal(id: widget.terminalId, lines: lines);
              }
            }
          },
          // ── Left-button down: start selection ─────────────────────────────────
          onPointerDown: (event) {
            // Middle-click pastes, as in other Linux terminals. flutter-elinux
            // has no primary selection, but every selection here is copied to
            // the clipboard, so this pastes the last text selected.
            if (event.kind == PointerDeviceKind.mouse &&
                event.buttons == kMiddleMouseButton) {
              if (!_focusNode.hasFocus) {
                _focusNode.requestFocus();
              }
              _pasteClipboard();
              return;
            }
            final isPrimary =
                event.buttons == kPrimaryMouseButton ||
                event.kind == PointerDeviceKind.touch;
            if (isPrimary) {
              if (!_focusNode.hasFocus) {
                _focusNode.requestFocus();
              }
              final cell = _pixelToCell(
                event.localPosition,
                charWidth,
                charHeight,
                padLeft: horizontalPadding,
                padTop: verticalPadding,
              );
              _tapCount = _countTap(event, cell);
              // Double-tap selects a word, triple-tap a line; a single tap
              // starts a drag selection.
              final range = switch (_tapCount) {
                2 => _wordAt(cell),
                3 => _lineAt(cell),
                _ => (start: cell, end: cell),
              };
              _tapPointer = event.pointer;
              setState(() {
                _isSelecting = _tapCount == 1;
                _selectionStart = range?.start;
                _selectionEnd = range?.end;
              });
            }
          },
          // ── Left-button drag: extend selection ────────────────────────────────
          onPointerMove: (event) {
            final isPrimary =
                event.buttons == kPrimaryMouseButton ||
                event.kind == PointerDeviceKind.touch;
            if (_isSelecting && isPrimary) {
              final cell = _pixelToCell(
                event.localPosition,
                charWidth,
                charHeight,
                padLeft: horizontalPadding,
                padTop: verticalPadding,
              );
              setState(() {
                _selectionEnd = cell;
              });
            }
          },
          // ── Left-button up: finish & copy ─────────────────────────────────────
          onPointerUp: (event) {
            if (event.pointer == _tapPointer) {
              _tapPointer = null;
              // The next press counts up only within the double-tap time.
              _tapTimer = Timer(kDoubleTapTimeout, () {});
              // A word or line from a double or triple tap stays selected,
              // even when it is a single character.
              if (_tapCount > 1) {
                _copySelection();
                return;
              }
            }
            if (_isSelecting) {
              final isSingleTap =
                  _selectionStart != null &&
                  _selectionEnd != null &&
                  _selectionStart!.col == _selectionEnd!.col &&
                  _selectionStart!.row == _selectionEnd!.row;

              setState(() {
                _isSelecting = false;
                if (isSingleTap) {
                  _selectionStart = null;
                  _selectionEnd = null;
                }
              });

              if (!isSingleTap) {
                _copySelection();
              }
            }
          },
          child: Shortcuts(
            shortcuts: <ShortcutActivator, Intent>{
              const SingleActivator(LogicalKeyboardKey.tab): const _TabIntent(),
            },
            child: Actions(
              actions: <Type, Action<Intent>>{
                _TabIntent: CallbackAction<_TabIntent>(
                  onInvoke: (intent) {
                    sendInput(id: widget.terminalId, input: '\t');
                    return null;
                  },
                ),
              },
              child: Focus(
                focusNode: _focusNode,
                autofocus: true,
                onKeyEvent: (FocusNode node, KeyEvent event) {
                  // App shortcuts (tabs, zoom) and search keys go up, not to the shell.
                  if (appShortcutFor(event) != null ||
                      searchShortcutFor(event) != null) {
                    return KeyEventResult.ignored;
                  }
                  final key = event.logicalKey;
                  if (event is KeyDownEvent || event is KeyRepeatEvent) {
                    final isAlt = HardwareKeyboard.instance.isAltPressed;
                    final isCtrl = HardwareKeyboard.instance.isControlPressed;
                    final isShift = HardwareKeyboard.instance.isShiftPressed;
                    final isMeta = HardwareKeyboard.instance.isMetaPressed;

                    final isKeyC =
                        key == LogicalKeyboardKey.keyC ||
                        event.physicalKey == PhysicalKeyboardKey.keyC ||
                        key.keyLabel.toLowerCase() == 'c';
                    final isKeyV =
                        key == LogicalKeyboardKey.keyV ||
                        event.physicalKey == PhysicalKeyboardKey.keyV ||
                        key.keyLabel.toLowerCase() == 'v';

                    final isCopy =
                        (isCtrl && isShift && isKeyC) || (isMeta && isKeyC);
                    final isPaste =
                        (isCtrl && isShift && isKeyV) || (isMeta && isKeyV);

                    final isModifier =
                        key == LogicalKeyboardKey.controlLeft ||
                        key == LogicalKeyboardKey.controlRight ||
                        key == LogicalKeyboardKey.shiftLeft ||
                        key == LogicalKeyboardKey.shiftRight ||
                        key == LogicalKeyboardKey.altLeft ||
                        key == LogicalKeyboardKey.altRight ||
                        key == LogicalKeyboardKey.metaLeft ||
                        key == LogicalKeyboardKey.metaRight;

                    // Clear selection on any key except modifiers and Copy/Paste shortcuts
                    if (!isCopy && !isPaste && !isModifier) {
                      if (_selectionStart != null) {
                        setState(() {
                          _selectionStart = null;
                          _selectionEnd = null;
                        });
                      }
                    }

                    // Copy selection to clipboard
                    if (isCopy) {
                      if (!_screen.isEmpty) {
                        final text = _extractSelection(_screen);
                        if (text.trim().isNotEmpty) {
                          Clipboard.setData(ClipboardData(text: text));
                        }
                      }
                      return KeyEventResult.handled;
                    }

                    // Paste clipboard into terminal
                    if (isPaste) {
                      _pasteClipboard();
                      return KeyEventResult.handled;
                    }

                    // Only switch tabs with Alt+digit if multiple tabs exist
                    if (isAlt && !isCtrl && !isShift) {
                      final int? targetIndex = switch (key) {
                        LogicalKeyboardKey.digit1 => 0,
                        LogicalKeyboardKey.digit2 => 1,
                        LogicalKeyboardKey.digit3 => 2,
                        LogicalKeyboardKey.digit4 => 3,
                        LogicalKeyboardKey.digit5 => 4,
                        LogicalKeyboardKey.digit6 => 5,
                        LogicalKeyboardKey.digit7 => 6,
                        LogicalKeyboardKey.digit8 => 7,
                        LogicalKeyboardKey.digit9 => 8,
                        LogicalKeyboardKey.digit0 => 9,
                        _ => null,
                      };

                      if (targetIndex != null &&
                          widget.tabController.length > 1 &&
                          targetIndex < widget.tabController.length) {
                        widget.tabController.animateTo(targetIndex);
                        return KeyEventResult.handled;
                      }
                    }

                    final inputResult = resolveTerminalInput(event);
                    if (inputResult is TerminalAppCursorInput) {
                      sendKey(
                        id: widget.terminalId,
                        normalSeq: inputResult.normalSeq,
                        appSeq: inputResult.appSeq,
                      );
                      return KeyEventResult.handled;
                    } else if (inputResult is TerminalNormalInput) {
                      sendInput(id: widget.terminalId, input: inputResult.text);
                      return KeyEventResult.handled;
                    }
                  } else if (event is KeyUpEvent) {
                    if (key == LogicalKeyboardKey.tab) {
                      return KeyEventResult.handled;
                    }
                  }
                  return KeyEventResult.ignored;
                },
                child: Container(
                  color: backgroundColor,
                  child: Padding(
                    padding: EdgeInsets.only(
                      left: horizontalPadding,
                      top: verticalPadding,
                    ),
                    // Flutter tracks damage per layer, so the grid is split into one layer
                    // per row plus small selection and cursor layers. A change then damages
                    // only the rows or cells it touches instead of the whole terminal.
                    child: Stack(
                      clipBehavior: Clip.none,
                      children: [
                        for (int y = 0; y < _screen.rows; y++)
                          Positioned(
                            left: 0,
                            top: y * charHeight,
                            width: gridWidth,
                            height: charHeight,
                            child: RepaintBoundary(
                              child: CustomPaint(
                                painter: TerminalRowPainter(
                                  _screen.lines[y],
                                  paintStyle,
                                ),
                              ),
                            ),
                          ),
                        Positioned.fill(
                          child: RepaintBoundary(
                            child: CustomPaint(
                              painter: TerminalSelectionPainter(
                                selectionStart: _selectionStart,
                                selectionEnd: _selectionEnd,
                                rows: _screen.rows,
                                cols: _screen.cols,
                                cellWidth: charWidth,
                                cellHeight: charHeight,
                              ),
                            ),
                          ),
                        ),
                        Positioned.fill(
                          child: RepaintBoundary(
                            child: CustomPaint(
                              painter: TerminalCursorPainter.fromScreen(
                                _screen,
                                isFocused: _focusNode.hasFocus,
                                style: paintStyle,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );

    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: _handleSearchKey,
      child: Column(
        children: [
          Expanded(child: terminal),
          if (_searchOpen)
            TerminalSearchBar(
              controller: _searchText,
              focusNode: _searchFocus,
              result: _searchResult,
              onChanged: _runSearch,
              onPrevious: () => _stepSearch(backward: true),
              onNext: () => _stepSearch(backward: false),
              onClose: _closeSearch,
              background:
                  _parseHexColor(widget.settings.colorBackground) ??
                  Theme.of(context).scaffoldBackgroundColor,
              foreground:
                  _parseHexColor(widget.settings.colorForeground) ??
                  Colors.white,
            ),
        ],
      ),
    );
  }

  Color? _parseHexColor(String? hexString) {
    if (hexString == null) return null;
    final buffer = StringBuffer();
    if (hexString.length == 6 || hexString.length == 7) buffer.write('ff');
    buffer.write(hexString.replaceFirst('#', ''));
    final parsed = int.tryParse(buffer.toString(), radix: 16);
    if (parsed == null) return null;
    return Color(parsed);
  }
}

class _TabIntent extends Intent {
  const _TabIntent();
}
