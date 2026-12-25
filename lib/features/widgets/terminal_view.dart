import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mechanix_terminal/core/utils/constants.dart';
import 'package:mechanix_terminal/features/data/settings.dart';
import 'package:mechanix_terminal/features/data/terminal_screen.dart';
import 'package:mechanix_terminal/features/widgets/terminal_painter.dart';
import 'package:mechanix_terminal/src/rust/api/simple.dart';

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

  // ── TEXT SELECTION STATE ───────────────────────────────────────────────────
  // The selection lives in Rust (alacritty) in history lines, so it stays on
  // its text when the view scrolls or new output arrives. Updates carry the
  // part on screen for drawing.
  bool _isSelecting = false;
  _CellPoint? _selectionEnd; // Last end sent to Rust.
  Offset _selectionPosition = Offset.zero; // Where the dragging pointer is.

  // Dragging a selection past the top or bottom edge scrolls the view, as in
  // Alacritty: a tick every 15 ms, one more line per 20 px past a 5 px zone.
  static const double _edgeScrollZone = 5;
  static const double _edgeScrollStep = 20;
  static const Duration _edgeScrollInterval = Duration(milliseconds: 15);
  Timer? _edgeScrollTimer;
  int _edgeScrollLines = 0;

  /// Cell size and grid position from the last layout, for pointer handlers.
  _GridMetrics _grid = const (
    cellWidth: 1,
    cellHeight: 1,
    left: 0,
    top: 0,
    height: 0,
  );

  // ── SCROLL STATE ───────────────────────────────────────────────────────────
  double _scrollRemainder = 0;
  int? _touchPointer;
  double _lastTouchY = 0;

  // ── TOUCH GESTURE STATE ────────────────────────────────────────────────────
  // A finger first moving sideways selects; first moving up or down scrolls.
  Offset _touchStart = Offset.zero;
  _TouchMode _touchMode = _TouchMode.undecided;

  /// How far a finger moves before it counts as a scroll or a selection
  /// (Alacritty's MAX_TAP_DISTANCE). Shorter touches are taps.
  static const double _touchDecideDistance = 20;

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
    _edgeScrollTimer?.cancel();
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

  // ── SCROLL HELPERS ─────────────────────────────────────────────────────────

  /// Scrolls by [dy] pixels; positive moves towards older text.
  void _scrollBy(double dy, double charHeight) {
    _scrollRemainder += dy / charHeight;
    final lines = _scrollRemainder.truncate();
    if (lines == 0) return;
    _scrollRemainder -= lines;

    if (!isTerminalAltScreen(id: widget.terminalId)) {
      scrollTerminal(id: widget.terminalId, lines: lines);
      return;
    }

    // The alternate screen (man, less, vim) has no history, so send arrow keys.
    final key =
        appCursorKeys[lines > 0
            ? LogicalKeyboardKey.arrowUp
            : LogicalKeyboardKey.arrowDown]!;
    // Scroll keys keep the selection; only typed keys clear it.
    sendScrollKey(
      id: widget.terminalId,
      normalSeq: key.normalSeq * lines.abs(),
      appSeq: key.appSeq * lines.abs(),
    );
  }

  /// A scroll amount larger than any history; Alacritty clamps it to the top or bottom.
  static const int _scrollToEdge = 1 << 30;

  /// Handles Shift+PageUp/PageDown/Home/End on the normal screen.
  /// Returns false on the alternate screen so the program receives the key.
  bool _scrollByKey(LogicalKeyboardKey key) {
    final page = _screen.rows > 1 ? _screen.rows - 1 : 1;
    final lines = switch (key) {
      LogicalKeyboardKey.pageUp => page,
      LogicalKeyboardKey.pageDown => -page,
      LogicalKeyboardKey.home => _scrollToEdge,
      LogicalKeyboardKey.end => -_scrollToEdge,
      _ => 0,
    };
    if (lines == 0 || isTerminalAltScreen(id: widget.terminalId)) return false;
    scrollTerminal(id: widget.terminalId, lines: lines);
    return true;
  }

  void _startTouch(PointerDownEvent event) {
    // Follow only the first finger so a second one cannot make the view jump.
    if (_touchPointer != null) return;
    _touchPointer = event.pointer;
    _touchStart = event.localPosition;
    _touchMode = _TouchMode.undecided;
    _lastTouchY = event.localPosition.dy;
    _scrollRemainder = 0;

    if (!_focusNode.hasFocus) {
      _focusNode.requestFocus();
    }
  }

  /// Follows the finger. The first movement past [_touchDecideDistance]
  /// decides the gesture until the finger lifts: sideways (checked first, as
  /// in Alacritty) selects from where it touched, up or down scrolls.
  void _updateTouch(PointerMoveEvent event, double charHeight) {
    if (event.pointer != _touchPointer) return;
    final position = event.localPosition;

    switch (_touchMode) {
      case _TouchMode.undecided:
        final delta = position - _touchStart;
        if (delta.dx.abs() > _touchDecideDistance) {
          _touchMode = _TouchMode.select;
          _beginSelection(_touchStart, position);
        } else if (delta.dy.abs() > _touchDecideDistance) {
          _touchMode = _TouchMode.scroll;
          // Count the distance from the touch, so the view does not jump.
          _scrollBy(delta.dy, charHeight);
          _lastTouchY = position.dy;
        }
      case _TouchMode.scroll:
        _scrollBy(position.dy - _lastTouchY, charHeight);
        _lastTouchY = position.dy;
      case _TouchMode.select:
        _extendSelection(position);
    }
  }

  void _endTouch(PointerEvent event) {
    if (event.pointer != _touchPointer) return;
    _touchPointer = null;
    if (_touchMode == _TouchMode.select) {
      _finishSelection();
    } else if (_touchMode == _TouchMode.undecided && event is PointerUpEvent) {
      // A tap clears the selection, like a click.
      clearTerminalSelection(id: widget.terminalId);
    }
    _touchMode = _TouchMode.undecided;
  }

  // ── SELECTION ──────────────────────────────────────────────────────────────

  /// Starts a selection at [start] and drags its end to [position].
  void _beginSelection(Offset start, Offset position) {
    _isSelecting = true;
    final point = _cellAt(start);
    startTerminalSelection(
      id: widget.terminalId,
      row: point.row,
      col: point.col,
      rightHalf: point.right,
    );
    _selectionEnd = point;
    _extendSelection(position);
  }

  /// Follows the dragging pointer, scrolling when it is past an edge.
  void _extendSelection(Offset position) {
    _selectionPosition = position;
    _updateEdgeScroll(position.dy);
    _sendSelectionEnd();
  }

  /// Moves the selection end to the pointer. Only a new cell or cell half is
  /// sent, unless [force] says the text under the pointer has moved.
  void _sendSelectionEnd({bool force = false}) {
    final point = _cellAt(_selectionPosition);
    if (!force && point == _selectionEnd) return;
    _selectionEnd = point;
    updateTerminalSelection(
      id: widget.terminalId,
      row: point.row,
      col: point.col,
      rightHalf: point.right,
    );
  }

  /// Ends a drag and copies the selected text. As in Alacritty, a selection
  /// of blank cells stays highlighted but copies nothing, and an empty one
  /// (a click) is simply not drawn.
  void _finishSelection() {
    _isSelecting = false;
    _stopEdgeScroll();
    final text = getTerminalSelectionText(id: widget.terminalId);
    if (text != null && text.trim().isNotEmpty) {
      Clipboard.setData(ClipboardData(text: text));
    }
  }

  /// Alacritty's update_selection_scrolling: past the top or bottom of the
  /// text, scroll one line per tick plus one per [_edgeScrollStep] pixels.
  void _updateEdgeScroll(double y) {
    final grid = _grid;
    final top = math.max(_edgeScrollZone, grid.top);
    final bottom = math.min(
      grid.height - _edgeScrollZone,
      grid.top + _screen.rows * grid.cellHeight,
    );
    final double distance;
    if (y < top) {
      distance = top - y + _edgeScrollStep;
    } else if (y >= bottom) {
      distance = bottom - y - _edgeScrollStep;
    } else {
      _stopEdgeScroll();
      return;
    }
    _edgeScrollLines = (distance / _edgeScrollStep).truncate();
    _edgeScrollTimer ??= Timer.periodic(_edgeScrollInterval, (_) {
      // At the top or bottom of the history the view cannot move, and the
      // text under the pointer stays the same.
      if (scrollTerminal(id: widget.terminalId, lines: _edgeScrollLines)) {
        _sendSelectionEnd(force: true);
      }
    });
  }

  void _stopEdgeScroll() {
    _edgeScrollTimer?.cancel();
    _edgeScrollTimer = null;
  }

  // ── SELECTION HELPERS ──────────────────────────────────────────────────────

  /// The cell under [position], clamped to the screen, and whether the
  /// position is in its right half (past the grid counts as right, as in
  /// Alacritty's cell_side).
  _CellPoint _cellAt(Offset position) {
    final grid = _grid;
    final x = position.dx - grid.left;
    final col = (x / grid.cellWidth).floor();
    final row = ((position.dy - grid.top) / grid.cellHeight).floor();
    final lastCol = math.max(_screen.cols - 1, 0);
    final right =
        col > lastCol ||
        (col >= 0 && x - col * grid.cellWidth > grid.cellWidth / 2);
    return (
      col: col.clamp(0, lastCol),
      row: row.clamp(0, math.max(_screen.rows - 1, 0)),
      right: right,
    );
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

    return LayoutBuilder(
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

        _grid = (
          cellWidth: charWidth,
          cellHeight: charHeight,
          left: horizontalPadding,
          top: verticalPadding,
          height: availableHeight,
        );

        return Listener(
          behavior: HitTestBehavior.opaque,
          // ── Mouse-wheel and touchpad scrolling ──────────────────────────────────────────────
          onPointerSignal: (pointerSignal) {
            if (pointerSignal is PointerScrollEvent) {
              _scrollBy(-pointerSignal.scrollDelta.dy, charHeight);
              // The text under a dragging mouse moved, so follow it.
              if (_isSelecting) _sendSelectionEnd(force: true);
            }
          },
          // ── Pointer down: track finger (touch) or start selection (mouse) ─────
          onPointerDown: (event) {
            if (event.kind == PointerDeviceKind.touch) {
              _startTouch(event);
            } else if (event.buttons == kPrimaryMouseButton) {
              if (!_focusNode.hasFocus) {
                _focusNode.requestFocus();
              }
              _beginSelection(event.localPosition, event.localPosition);
            }
          },
          // ── Pointer move: scroll (touch) or extend selection (mouse) ──────────
          onPointerMove: (event) {
            if (event.kind == PointerDeviceKind.touch) {
              _updateTouch(event, charHeight);
            } else if (_isSelecting && event.buttons == kPrimaryMouseButton) {
              _extendSelection(event.localPosition);
            }
          },
          onPointerCancel: (event) {
            if (event.kind == PointerDeviceKind.touch) {
              _endTouch(event);
            } else if (_isSelecting) {
              _finishSelection();
            }
          },
          onPointerUp: (event) {
            if (event.kind == PointerDeviceKind.touch) {
              _endTouch(event);
            } else if (_isSelecting) {
              _finishSelection();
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

                    // Typed and pasted input clears the selection in Rust.
                    // Copy selection to clipboard, including lines scrolled out of view.
                    if (isCopy) {
                      final text = getTerminalSelectionText(
                        id: widget.terminalId,
                      );
                      if (text != null && text.trim().isNotEmpty) {
                        Clipboard.setData(ClipboardData(text: text));
                      }
                      return KeyEventResult.handled;
                    }

                    // Paste clipboard into terminal
                    if (isPaste) {
                      Clipboard.getData(Clipboard.kTextPlain).then((data) {
                        final text = data?.text;
                        if (text != null && text.isNotEmpty) {
                          pasteTerminal(id: widget.terminalId, input: text);
                        }
                      });
                      return KeyEventResult.handled;
                    }

                    // Shift+PageUp/PageDown/Home/End scroll the history on the normal screen.
                    if (isShift &&
                        !isCtrl &&
                        !isAlt &&
                        !isMeta &&
                        _scrollByKey(key)) {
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
                                selectionStart: _screen.selectionStart,
                                selectionEnd: _screen.selectionEnd,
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

/// A cell, and whether a pointer is in its right half.
typedef _CellPoint = ({int col, int row, bool right});

typedef _GridMetrics = ({
  double cellWidth,
  double cellHeight,
  double left,
  double top,
  double height,
});

/// What a finger on the terminal is doing, decided by its first movement.
enum _TouchMode { undecided, scroll, select }

class _TabIntent extends Intent {
  const _TabIntent();
}
