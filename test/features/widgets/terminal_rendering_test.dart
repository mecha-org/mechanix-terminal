import 'dart:async';
import 'dart:typed_data';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mechanix_terminal/core/utils/constants.dart';
import 'package:mechanix_terminal/features/data/settings.dart';
import 'package:mechanix_terminal/features/data/terminal_screen.dart';
import 'package:mechanix_terminal/features/screen/terminal_tabs_screen.dart';
import 'package:mechanix_terminal/features/widgets/terminal_painter.dart';
import 'package:mechanix_terminal/features/widgets/terminal_view.dart';
import 'package:mechanix_terminal/src/rust/frb_generated.dart';
import 'package:mechanix_terminal/src/rust/terminal.dart';

TerminalRow _plainRow(int index, String text, int cols) => TerminalRow(
  index: index,
  text: text,
  fgColors: Uint32List(cols),
  bgColors: Uint32List(cols),
  flags: Uint16List(cols),
);

TerminalUpdate _fullUpdate({
  required int rows,
  required int cols,
  required String Function(int) line,
  bool isClosed = false,
}) => TerminalUpdate(
  rows: rows,
  cols: cols,
  full: true,
  changedRows: List.generate(rows, (i) => _plainRow(i, line(i), cols)),
  cursorX: 0,
  cursorY: 0,
  cursorVisible: true,
  isClosed: isClosed,
);

class MockRustLibApi implements RustLibApi {
  final StreamController<int> streamController = StreamController<int>.broadcast();
  TerminalUpdate? currentUpdate;
  final Map<int, TerminalUpdate> updates = {};
  int _nextId = 1;

  @override
  int crateApiSimpleAddTerminal({required int rows, required int cols, String? cwd}) {
    final id = _nextId++;
    if (currentUpdate != null) {
      updates[id] = currentUpdate!;
    }
    return id;
  }

  @override
  Stream<int> crateApiSimpleCreateTerminalStream() => streamController.stream;

  @override
  String? crateApiSimpleGetTerminalCwd({required int id}) => '/home/test';

  @override
  TerminalUpdate? crateApiSimpleGetTerminalUpdate({required int id, required bool forceFull}) =>
      updates[id] ?? currentUpdate;

  @override
  Future<void> crateApiSimpleInitApp() async {}

  @override
  bool crateApiSimpleIsTerminalClosed({required int id}) =>
      updates[id]?.isClosed ?? currentUpdate?.isClosed ?? false;

  @override
  void crateApiSimplePasteTerminal({required int id, required String input}) {}

  @override
  void crateApiSimpleRemoveTerminal({required int id}) {}

  @override
  void crateApiSimpleResizeTerminal({required int id, required int rows, required int cols}) {}

  @override
  bool crateApiSimpleScrollTerminal({required int id, required int lines}) {
    scrolledLines.add(lines);
    return scrollMoves;
  }

  /// Whether the view can still move; false at the top or bottom of the history.
  bool scrollMoves = true;

  bool isAppCursorValue = false;
  bool isAltScreenValue = false;
  final List<int> scrolledLines = [];
  final List<({int id, String input})> sentInputs = [];
  final List<({int id, String normalSeq, String appSeq})> sentKeys = [];
  final List<({int id, String normalSeq, String appSeq})> scrollKeys = [];

  // Selection calls as 'start row,col,L|R', 'update row,col,L|R' or 'clear'.
  final List<String> selectionCalls = [];
  String? selectionText;

  void clearRecords() {
    scrolledLines.clear();
    sentInputs.clear();
    sentKeys.clear();
    scrollKeys.clear();
    selectionCalls.clear();
    selectionText = null;
    isAltScreenValue = false;
    scrollMoves = true;
  }

  @override
  void crateApiSimpleStartTerminalSelection({
    required int id,
    required int row,
    required int col,
    required bool rightHalf,
  }) => selectionCalls.add('start $row,$col,${rightHalf ? 'R' : 'L'}');

  @override
  void crateApiSimpleUpdateTerminalSelection({
    required int id,
    required int row,
    required int col,
    required bool rightHalf,
  }) => selectionCalls.add('update $row,$col,${rightHalf ? 'R' : 'L'}');

  @override
  void crateApiSimpleClearTerminalSelection({required int id}) => selectionCalls.add('clear');

  @override
  String? crateApiSimpleGetTerminalSelectionText({required int id}) => selectionText;

  @override
  bool crateApiSimpleIsTerminalAppCursor({required int id}) => isAppCursorValue;

  @override
  bool crateApiSimpleIsTerminalAltScreen({required int id}) => isAltScreenValue;

  @override
  void crateApiSimpleSendInput({required int id, required String input}) {
    sentInputs.add((id: id, input: input));
  }

  @override
  void crateApiSimpleSendKey({required int id, required String normalSeq, required String appSeq}) {
    sentKeys.add((id: id, normalSeq: normalSeq, appSeq: appSeq));
  }

  @override
  void crateApiSimpleSendScrollKey({required int id, required String normalSeq, required String appSeq}) {
    scrollKeys.add((id: id, normalSeq: normalSeq, appSeq: appSeq));
  }

  @override
  void crateApiSimpleSetActiveTerminal({required int id}) {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final mockApi = MockRustLibApi();

  setUpAll(() {
    RustLib.initMock(api: mockApi);
  });

  group('Terminal Rendering Tests', () {
    test('TerminalScreen keeps unchanged rows identical across partial updates', () {
      final screen = TerminalScreen()
        ..apply(_fullUpdate(rows: 3, cols: 5, line: (i) => 'Row $i'));
      final row0 = screen.lines[0];
      final row2 = screen.lines[2];

      screen.apply(
        TerminalUpdate(
          rows: 3,
          cols: 5,
          full: false,
          changedRows: [_plainRow(1, 'Edit!', 5)],
          cursorX: 4,
          cursorY: 1,
          cursorVisible: false,
          isClosed: false,
        ),
      );

      expect(identical(screen.lines[0], row0), isTrue);
      expect(identical(screen.lines[2], row2), isTrue);
      expect(screen.lines[1]!.text, 'Edit!');
      expect((screen.cursorX, screen.cursorY), (4, 1));
      expect(screen.cursorVisible, isFalse);
    });

    test('TerminalScreen drops held rows on a full update with a new size', () {
      final screen = TerminalScreen()
        ..apply(_fullUpdate(rows: 3, cols: 5, line: (i) => 'Row $i'));
      screen.apply(_fullUpdate(rows: 2, cols: 4, line: (i) => 'New$i'));

      expect((screen.rows, screen.cols), (2, 4));
      expect(screen.lines.map((r) => r!.text), ['New0', 'New1']);
    });

    testWidgets('TerminalRowPainter paints styled ANSI runs with custom palette', (
      WidgetTester tester,
    ) async {
      final rows = [
        TerminalRow(
          index: 0,
          text: 'RedFg',
          fgColors: Uint32List.fromList([0x01000001, 0x01000001, 0x01000001, 0x01000001, 0x01000001]), // Tagged Red
          bgColors: Uint32List(5),
          flags: Uint16List.fromList([1, 1, 1, 1, 1]), // bold
        ),
        TerminalRow(
          index: 1,
          text: 'BgClr',
          fgColors: Uint32List(5),
          bgColors: Uint32List.fromList([0x01000004, 0x01000004, 0x01000004, 0, 0]), // Tagged Blue
          flags: Uint16List(5),
        ),
        TerminalRow(
          index: 2,
          text: 'Under',
          fgColors: Uint32List.fromList([0x01000006, 0x01000006, 0x01000006, 0x01000006, 0x01000006]), // Tagged Cyan
          bgColors: Uint32List(5),
          flags: Uint16List.fromList([4, 4, 4, 4, 4]), // underline
        ),
      ];

      final customPalette = Uint32List.fromList([
        0x1E1E2E, // 0: Black
        0xF38BA8, // 1: Red (Catppuccin Pinkish Red)
        0xA6E3A1, // 2: Green
        0xF9E2AF, // 3: Yellow
        0x89B4FA, // 4: Blue
        0xF5C2E7, // 5: Magenta
        0x94E2D5, // 6: Cyan
        0xBAC2DE, // 7: White
        0x585B70, // 8: Bright Black
        0xF38BA8, // 9: Bright Red
        0xA6E3A1, // 10: Bright Green
        0xF9E2AF, // 11: Bright Yellow
        0x89B4FA, // 12: Bright Blue
        0xF5C2E7, // 13: Bright Magenta
        0x94E2D5, // 14: Bright Cyan
        0xA6ADC8, // 15: Bright White
      ]);

      final style = TerminalPaintStyle(
        fontSize: 14.0,
        cellWidth: 8.4,
        cellHeight: 16.8,
        textColor: Colors.white,
        backgroundColor: const Color(0xFF1E1E2E),
        cursorColor: Colors.pink,
        fontFamily: 'monospace',
        terminalId: 1,
        colorPalette: customPalette,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Stack(
              children: [
                Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final row in rows)
                      CustomPaint(
                        size: const Size(200, 16.8),
                        painter: TerminalRowPainter(row, style),
                      ),
                  ],
                ),
                CustomPaint(
                  size: const Size(200, 100),
                  painter: TerminalSelectionPainter(
                    selectionStart: (col: 0, row: 0),
                    selectionEnd: (col: 3, row: 0),
                    rows: 3,
                    cols: 5,
                    cellWidth: 8.4,
                    cellHeight: 16.8,
                  ),
                ),
              ],
            ),
          ),
        ),
      );

      expect(
        find.byWidgetPredicate(
          (w) => w is CustomPaint && w.painter is TerminalRowPainter,
        ),
        findsNWidgets(3),
      );
    });

    test('TerminalRowPainter repaints only when its row or style changes', () {
      TerminalPaintStyle style({double fontSize = 14.0}) => TerminalPaintStyle(
        fontSize: fontSize,
        cellWidth: 8.0,
        cellHeight: 16.0,
        textColor: Colors.white,
        backgroundColor: Colors.black,
        cursorColor: Colors.pink,
        fontFamily: 'monospace',
        terminalId: 1,
      );
      final row = _plainRow(0, 'A', 1);

      final painter = TerminalRowPainter(row, style());
      expect(painter.shouldRepaint(TerminalRowPainter(row, style())), isFalse);
      expect(painter.shouldRepaint(TerminalRowPainter(_plainRow(0, 'A', 1), style())), isTrue);
      expect(painter.shouldRepaint(TerminalRowPainter(row, style(fontSize: 16.0))), isTrue);
    });

    testWidgets('TerminalView renders and handles symmetric padding', (
      WidgetTester tester,
    ) async {
      final settings = AppSettings(
        fontSize: 14.0,
        fontFamily: 'monospace',
        colorForeground: '#CDD6F4',
        colorBackground: '#1E1E2E',
      );
      final tabController = TabController(length: 1, vsync: const TestVSync());

      mockApi.currentUpdate = _fullUpdate(rows: 10, cols: 20, line: (i) => 'Line $i              ');

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 500,
              height: 400,
              child: TerminalView(
                terminalId: 1,
                settings: settings,
                tabController: tabController,
                index: 0,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(TerminalView), findsOneWidget);
      // One isolated layer per row, so a row change damages only that row.
      expect(
        find.byWidgetPredicate(
          (w) =>
              w is RepaintBoundary &&
              w.child is CustomPaint &&
              (w.child as CustomPaint).painter is TerminalRowPainter,
        ),
        findsNWidgets(10),
      );
    });

    testWidgets('TerminalView invokes onClosed when terminalStream emits closed terminal', (
      WidgetTester tester,
    ) async {
      final settings = AppSettings(
        fontSize: 14.0,
        fontFamily: 'monospace',
      );
      final tabController = TabController(length: 1, vsync: const TestVSync());

      mockApi.currentUpdate = _fullUpdate(rows: 10, cols: 20, line: (i) => 'Line $i              ');

      bool closedCalled = false;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 500,
              height: 400,
              child: TerminalView(
                terminalId: 1,
                settings: settings,
                tabController: tabController,
                index: 0,
                terminalStream: mockApi.streamController.stream,
                onClosed: () {
                  closedCalled = true;
                },
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(closedCalled, isFalse);

      // Now simulate terminal process exit
      mockApi.currentUpdate = _fullUpdate(
        rows: 10,
        cols: 20,
        line: (i) => 'Line $i              ',
        isClosed: true,
      );

      mockApi.streamController.add(1);
      await tester.pump();

      expect(closedCalled, isTrue);
    });

    testWidgets('TerminalTabs removes tab when terminal process terminates', (
      WidgetTester tester,
    ) async {
      final settings = AppSettings(
        fontSize: 14.0,
        fontFamily: 'monospace',
      );

      mockApi.currentUpdate = _fullUpdate(rows: 10, cols: 20, line: (i) => 'Line $i              ');

      await tester.pumpWidget(
        MaterialApp(
          home: TerminalTabs(
            settings: settings,
            onSettingsChanged: (_) {},
            terminalStream: mockApi.streamController.stream,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Tab 1'), findsOneWidget);

      // Add a second tab
      await tester.tap(find.byIcon(Icons.add));
      await tester.pumpAndSettle();

      expect(find.text('Tab 1'), findsOneWidget);
      expect(find.text('Tab 2'), findsOneWidget);

      // Now close Tab 2 via shell exit simulation
      mockApi.updates[2] = _fullUpdate(
        rows: 10,
        cols: 20,
        line: (i) => 'Line $i              ',
        isClosed: true,
      );

      mockApi.streamController.add(2);
      await tester.pumpAndSettle();

      expect(find.text('Tab 1'), findsOneWidget);
      expect(find.text('Tab 2'), findsNothing);
    });

    testWidgets('Inactive TerminalView does not update frame until tab becomes active', (
      WidgetTester tester,
    ) async {
      final settings = AppSettings(
        fontSize: 14.0,
        fontFamily: 'monospace',
      );
      final tabController = TabController(length: 2, vsync: const TestVSync(), initialIndex: 0);

      final initialUpdate = _fullUpdate(rows: 10, cols: 20, line: (i) => 'Initial $i           ');
      final updatedUpdate = _fullUpdate(rows: 10, cols: 20, line: (i) => 'Updated $i           ');

      bool firstRowStartsWith(Widget widget, String prefix) {
        if (widget is CustomPaint && widget.painter is TerminalRowPainter) {
          final row = (widget.painter as TerminalRowPainter).row;
          return row != null && row.index == 0 && row.text.startsWith(prefix);
        }
        return false;
      }

      mockApi.updates[2] = initialUpdate;

      // Mount Tab 2 with index = 1 (inactive, tabController.index == 0)
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: TerminalView(
              terminalId: 2,
              settings: settings,
              tabController: tabController,
              index: 1,
              terminalStream: mockApi.streamController.stream,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Update mock screen in backend
      mockApi.updates[2] = updatedUpdate;

      // Stream notification for terminalId 2 while tab is inactive
      mockApi.streamController.add(2);
      await tester.pump();

      // State is NOT updated while inactive
      expect(find.byWidgetPredicate((w) => firstRowStartsWith(w, 'Initial')), findsOneWidget);

      // Now switch tab to active
      tabController.index = 1;
      await tester.pump();

      // Screen catches up immediately on active switch
      expect(find.byWidgetPredicate((w) => firstRowStartsWith(w, 'Updated')), findsOneWidget);
    });
  });

  group('Terminal Keyboard Input Resolution Tests', () {
    test('Unmodified cursor and home/end keys resolve to TerminalAppCursorInput with normal and app sequences', () {
      final up = resolveTerminalInput(const KeyDownEvent(
        physicalKey: PhysicalKeyboardKey.arrowUp,
        logicalKey: LogicalKeyboardKey.arrowUp,
        timeStamp: Duration.zero,
      ));
      expect(up, isA<TerminalAppCursorInput>());
      final upResult = up as TerminalAppCursorInput;
      expect(upResult.normalSeq, '\x1b[A');
      expect(upResult.appSeq, '\x1bOA');

      final down = resolveTerminalInput(const KeyDownEvent(
        physicalKey: PhysicalKeyboardKey.arrowDown,
        logicalKey: LogicalKeyboardKey.arrowDown,
        timeStamp: Duration.zero,
      )) as TerminalAppCursorInput;
      expect(down.normalSeq, '\x1b[B');
      expect(down.appSeq, '\x1bOB');

      final right = resolveTerminalInput(const KeyDownEvent(
        physicalKey: PhysicalKeyboardKey.arrowRight,
        logicalKey: LogicalKeyboardKey.arrowRight,
        timeStamp: Duration.zero,
      )) as TerminalAppCursorInput;
      expect(right.normalSeq, '\x1b[C');
      expect(right.appSeq, '\x1bOC');

      final left = resolveTerminalInput(const KeyDownEvent(
        physicalKey: PhysicalKeyboardKey.arrowLeft,
        logicalKey: LogicalKeyboardKey.arrowLeft,
        timeStamp: Duration.zero,
      )) as TerminalAppCursorInput;
      expect(left.normalSeq, '\x1b[D');
      expect(left.appSeq, '\x1bOD');

      final home = resolveTerminalInput(const KeyDownEvent(
        physicalKey: PhysicalKeyboardKey.home,
        logicalKey: LogicalKeyboardKey.home,
        timeStamp: Duration.zero,
      )) as TerminalAppCursorInput;
      expect(home.normalSeq, '\x1b[H');
      expect(home.appSeq, '\x1bOH');

      final end = resolveTerminalInput(const KeyDownEvent(
        physicalKey: PhysicalKeyboardKey.end,
        logicalKey: LogicalKeyboardKey.end,
        timeStamp: Duration.zero,
      )) as TerminalAppCursorInput;
      expect(end.normalSeq, '\x1b[F');
      expect(end.appSeq, '\x1bOF');
    });

    test('Modified arrow keys resolve to standard xterm modifier sequences', () {
      // Test Shift+ArrowUp (mod = 2)
      final shiftUp = resolveTerminalInput(
        const KeyDownEvent(
          physicalKey: PhysicalKeyboardKey.arrowUp,
          logicalKey: LogicalKeyboardKey.arrowUp,
          timeStamp: Duration.zero,
        ),
        isShift: true,
      );
      expect(shiftUp, isA<TerminalNormalInput>());
      expect((shiftUp as TerminalNormalInput).text, '\x1b[1;2A');

      // Test Shift+Tab (BackTab)
      final shiftTab = resolveTerminalInput(
        const KeyDownEvent(
          physicalKey: PhysicalKeyboardKey.tab,
          logicalKey: LogicalKeyboardKey.tab,
          timeStamp: Duration.zero,
        ),
        isShift: true,
      );
      expect((shiftTab as TerminalNormalInput).text, '\x1b[Z');
    });

    test('Critical Ctrl shortcuts for nano, vim, htop, less resolve correctly', () {
      // Ctrl+O (Nano Save)
      final ctrlO = resolveTerminalInput(
        const KeyDownEvent(
          physicalKey: PhysicalKeyboardKey.keyO,
          logicalKey: LogicalKeyboardKey.keyO,
          timeStamp: Duration.zero,
        ),
        isCtrl: true,
      );
      expect((ctrlO as TerminalNormalInput).text, '\x0f');

      // Ctrl+X (Nano Exit)
      final ctrlX = resolveTerminalInput(
        const KeyDownEvent(
          physicalKey: PhysicalKeyboardKey.keyX,
          logicalKey: LogicalKeyboardKey.keyX,
          timeStamp: Duration.zero,
        ),
        isCtrl: true,
      );
      expect((ctrlX as TerminalNormalInput).text, '\x18');

      // Ctrl+V (Vim Visual Block)
      final ctrlV = resolveTerminalInput(
        const KeyDownEvent(
          physicalKey: PhysicalKeyboardKey.keyV,
          logicalKey: LogicalKeyboardKey.keyV,
          timeStamp: Duration.zero,
        ),
        isCtrl: true,
      );
      expect((ctrlV as TerminalNormalInput).text, '\x16');

      // Ctrl+[ (Vim Escape)
      final ctrlEsc = resolveTerminalInput(
        const KeyDownEvent(
          physicalKey: PhysicalKeyboardKey.bracketLeft,
          logicalKey: LogicalKeyboardKey.bracketLeft,
          timeStamp: Duration.zero,
        ),
        isCtrl: true,
      );
      expect((ctrlEsc as TerminalNormalInput).text, '\x1b');

      // Ctrl+C (SIGINT)
      final ctrlC = resolveTerminalInput(
        const KeyDownEvent(
          physicalKey: PhysicalKeyboardKey.keyC,
          logicalKey: LogicalKeyboardKey.keyC,
          timeStamp: Duration.zero,
        ),
        isCtrl: true,
      );
      expect((ctrlC as TerminalNormalInput).text, '\x03');

      // Ctrl+D (EOF)
      final ctrlD = resolveTerminalInput(
        const KeyDownEvent(
          physicalKey: PhysicalKeyboardKey.keyD,
          logicalKey: LogicalKeyboardKey.keyD,
          timeStamp: Duration.zero,
        ),
        isCtrl: true,
      );
      expect((ctrlD as TerminalNormalInput).text, '\x04');

      // Ctrl+Z (SIGTSTP)
      final ctrlZ = resolveTerminalInput(
        const KeyDownEvent(
          physicalKey: PhysicalKeyboardKey.keyZ,
          logicalKey: LogicalKeyboardKey.keyZ,
          timeStamp: Duration.zero,
        ),
        isCtrl: true,
      );
      expect((ctrlZ as TerminalNormalInput).text, '\x1a');

      // Ctrl+L (Clear screen / redraw)
      final ctrlL = resolveTerminalInput(
        const KeyDownEvent(
          physicalKey: PhysicalKeyboardKey.keyL,
          logicalKey: LogicalKeyboardKey.keyL,
          timeStamp: Duration.zero,
        ),
        isCtrl: true,
      );
      expect((ctrlL as TerminalNormalInput).text, '\x0c');

      // Ctrl+ArrowUp (mod = 5)
      final ctrlUp = resolveTerminalInput(
        const KeyDownEvent(
          physicalKey: PhysicalKeyboardKey.arrowUp,
          logicalKey: LogicalKeyboardKey.arrowUp,
          timeStamp: Duration.zero,
        ),
        isCtrl: true,
      );
      expect((ctrlUp as TerminalNormalInput).text, '\x1b[1;5A');
    });

    test('Standard function keys and navigation keys resolve correctly', () {
      // F1..F4
      expect(
        (resolveTerminalInput(const KeyDownEvent(
          physicalKey: PhysicalKeyboardKey.f1,
          logicalKey: LogicalKeyboardKey.f1,
          timeStamp: Duration.zero,
        )) as TerminalNormalInput).text,
        '\x1bOP',
      );
      // F10 (htop quit)
      expect(
        (resolveTerminalInput(const KeyDownEvent(
          physicalKey: PhysicalKeyboardKey.f10,
          logicalKey: LogicalKeyboardKey.f10,
          timeStamp: Duration.zero,
        )) as TerminalNormalInput).text,
        '\x1b[21~',
      );
      // Enter and Numpad Enter
      expect(
        (resolveTerminalInput(const KeyDownEvent(
          physicalKey: PhysicalKeyboardKey.enter,
          logicalKey: LogicalKeyboardKey.enter,
          timeStamp: Duration.zero,
        )) as TerminalNormalInput).text,
        '\r',
      );
      expect(
        (resolveTerminalInput(const KeyDownEvent(
          physicalKey: PhysicalKeyboardKey.numpadEnter,
          logicalKey: LogicalKeyboardKey.numpadEnter,
          timeStamp: Duration.zero,
        )) as TerminalNormalInput).text,
        '\r',
      );
      // Backspace
      expect(
        (resolveTerminalInput(const KeyDownEvent(
          physicalKey: PhysicalKeyboardKey.backspace,
          logicalKey: LogicalKeyboardKey.backspace,
          timeStamp: Duration.zero,
        )) as TerminalNormalInput).text,
        '\x7f',
      );
    });

    test('Alt combinations prefix escape correctly', () {
      // Alt+X
      final altX = resolveTerminalInput(
        const KeyDownEvent(
          physicalKey: PhysicalKeyboardKey.keyX,
          logicalKey: LogicalKeyboardKey.keyX,
          timeStamp: Duration.zero,
        ),
        isAlt: true,
      );
      expect((altX as TerminalNormalInput).text, '\x1bx');

      // Alt+Enter
      final altEnter = resolveTerminalInput(
        const KeyDownEvent(
          physicalKey: PhysicalKeyboardKey.enter,
          logicalKey: LogicalKeyboardKey.enter,
          timeStamp: Duration.zero,
        ),
        isAlt: true,
      );
      expect((altEnter as TerminalNormalInput).text, '\x1b\r');

      // Alt+Backspace
      final altBk = resolveTerminalInput(
        const KeyDownEvent(
          physicalKey: PhysicalKeyboardKey.backspace,
          logicalKey: LogicalKeyboardKey.backspace,
          timeStamp: Duration.zero,
        ),
        isAlt: true,
      );
      expect((altBk as TerminalNormalInput).text, '\x1b\x7f');
    });
  });

  group('TerminalView Key Dispatch Widget Tests', () {
    testWidgets('TerminalView dispatches ArrowUp via sendKey with both normal and app sequences', (tester) async {
      mockApi.clearRecords();
      final tabController = TabController(length: 1, vsync: const TestVSync());

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: TerminalView(
              terminalId: 1,
              index: 0,
              tabController: tabController,
              settings: AppSettings(fontSize: 14.0, fontFamily: 'monospace'),
              terminalStream: mockApi.streamController.stream,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pump();

      expect(mockApi.sentKeys.length, 1);
      expect(mockApi.sentKeys.first.normalSeq, '\x1b[A');
      expect(mockApi.sentKeys.first.appSeq, '\x1bOA');
      expect(mockApi.sentKeys.first.id, 1);
    });

    testWidgets('TerminalView dispatches F10 and Enter via sendInput', (tester) async {
      mockApi.clearRecords();
      final tabController = TabController(length: 1, vsync: const TestVSync());

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: TerminalView(
              terminalId: 1,
              index: 0,
              tabController: tabController,
              settings: AppSettings(fontSize: 14.0, fontFamily: 'monospace'),
              terminalStream: mockApi.streamController.stream,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.sendKeyEvent(LogicalKeyboardKey.f10);
      await tester.pump();
      expect(mockApi.sentInputs.length, 1);
      expect(mockApi.sentInputs.first.input, '\x1b[21~');

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(mockApi.sentInputs.length, 2);
      expect(mockApi.sentInputs.last.input, '\r');
    });
  });

  group('Scrolling', () {
    const start = Offset(60, 200);

    // Pumps a terminal and returns the height of one row.
    Future<double> pumpTerminal(WidgetTester tester) async {
      mockApi.clearRecords();
      mockApi.currentUpdate = _fullUpdate(rows: 10, cols: 20, line: (i) => 'Line $i'.padRight(20));
      final tabController = TabController(length: 1, vsync: const TestVSync());
      addTearDown(tabController.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: TerminalView(
              terminalId: 1,
              index: 0,
              tabController: tabController,
              settings: AppSettings(fontSize: 14.0, fontFamily: 'monospace'),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final row = find.byWidgetPredicate(
        (w) => w is CustomPaint && w.painter is TerminalRowPainter,
      );
      return tester.getSize(row.first).height;
    }

    int totalLines() => mockApi.scrolledLines.fold(0, (sum, lines) => sum + lines);

    TerminalSelectionPainter selection(WidgetTester tester) => tester
        .widgetList<CustomPaint>(find.byType(CustomPaint))
        .map((w) => w.painter)
        .whereType<TerminalSelectionPainter>()
        .single;

    testWidgets('finger drag scrolls by the distance moved without selecting', (tester) async {
      final rowHeight = await pumpTerminal(tester);

      final finger = await tester.startGesture(start);
      await finger.moveBy(Offset(0, rowHeight * 3.5));
      expect(totalLines(), 3);
      await finger.moveBy(Offset(0, -rowHeight * 5));
      await finger.up();
      await tester.pump();

      expect(totalLines(), -1);
      expect(mockApi.selectionCalls, isEmpty);
    });

    testWidgets('slow finger drag keeps partial lines', (tester) async {
      final rowHeight = await pumpTerminal(tester);

      final finger = await tester.startGesture(start);
      for (int i = 0; i < 9; i++) {
        await finger.moveBy(Offset(0, rowHeight / 4));
      }
      await finger.up();

      expect(totalLines(), 2);
    });

    testWidgets('small touchpad movements add up to whole lines', (tester) async {
      final rowHeight = await pumpTerminal(tester);

      final touchpad = TestPointer(21, PointerDeviceKind.mouse)..hover(start);
      for (int i = 0; i < 9; i++) {
        await tester.sendEventToBinding(touchpad.scroll(Offset(0, -rowHeight / 4)));
      }

      expect(totalLines(), 2);
      expect(mockApi.sentKeys, isEmpty);
    });

    testWidgets('wheel sends arrow keys on the alternate screen', (tester) async {
      final rowHeight = await pumpTerminal(tester);
      mockApi.isAltScreenValue = true;

      final wheel = TestPointer(21, PointerDeviceKind.mouse)..hover(start);
      await tester.sendEventToBinding(wheel.scroll(Offset(0, rowHeight * 3.5)));
      await tester.sendEventToBinding(wheel.scroll(Offset(0, -rowHeight * 2)));

      expect(mockApi.scrolledLines, isEmpty);
      expect(mockApi.sentKeys, isEmpty);
      expect(mockApi.scrollKeys, [
        (id: 1, normalSeq: '\x1b[B' * 3, appSeq: '\x1bOB' * 3),
        (id: 1, normalSeq: '\x1b[A', appSeq: '\x1bOA'),
      ]);
    });

    testWidgets('finger drag sends arrow keys on the alternate screen', (tester) async {
      final rowHeight = await pumpTerminal(tester);
      mockApi.isAltScreenValue = true;

      final finger = await tester.startGesture(start);
      await finger.moveBy(Offset(0, -rowHeight * 2.5));
      await finger.up();

      expect(mockApi.scrolledLines, isEmpty);
      expect(mockApi.sentKeys, isEmpty);
      expect(mockApi.scrollKeys, [
        (id: 1, normalSeq: '\x1b[B' * 2, appSeq: '\x1bOB' * 2),
      ]);
    });

    testWidgets('second finger is ignored', (tester) async {
      final rowHeight = await pumpTerminal(tester);

      final first = await tester.startGesture(start, pointer: 11);
      final second = await tester.startGesture(const Offset(200, 100), pointer: 12);
      await second.moveBy(Offset(0, rowHeight * 4.5));
      await second.up();
      expect(mockApi.scrolledLines, isEmpty);

      await first.moveBy(Offset(0, rowHeight * 2.5));
      await first.up();
      expect(totalLines(), 2);
    });

    testWidgets('cancelled touch does not block the next drag', (tester) async {
      final rowHeight = await pumpTerminal(tester);

      final cancelled = await tester.startGesture(start, pointer: 11);
      await cancelled.cancel();

      final finger = await tester.startGesture(start, pointer: 12);
      await finger.moveBy(Offset(0, rowHeight * 2.5));
      await finger.up();

      expect(totalLines(), 2);
    });

    Future<void> shiftKey(WidgetTester tester, LogicalKeyboardKey key) async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(key);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    }

    testWidgets('Shift+PageUp/PageDown scroll one screen minus one line', (tester) async {
      await pumpTerminal(tester);

      await shiftKey(tester, LogicalKeyboardKey.pageUp);
      await shiftKey(tester, LogicalKeyboardKey.pageDown);

      expect(mockApi.scrolledLines, [9, -9]);
      expect(mockApi.sentInputs, isEmpty);
      expect(mockApi.sentKeys, isEmpty);
    });

    testWidgets('Shift+Home/End jump to the top and bottom of the history', (tester) async {
      await pumpTerminal(tester);

      await shiftKey(tester, LogicalKeyboardKey.home);
      await shiftKey(tester, LogicalKeyboardKey.end);

      expect(mockApi.scrolledLines, [1 << 30, -(1 << 30)]);
      expect(mockApi.sentInputs, isEmpty);
      expect(mockApi.sentKeys, isEmpty);
    });

    testWidgets('holding Shift+PageUp scrolls on every repeat', (tester) async {
      await pumpTerminal(tester);

      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.pageUp);
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.pageUp);
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.pageUp);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.pageUp);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);

      expect(mockApi.scrolledLines, [9, 9, 9]);
    });

    testWidgets('Shift+PageUp goes to the program on the alternate screen', (tester) async {
      await pumpTerminal(tester);
      mockApi.isAltScreenValue = true;

      await shiftKey(tester, LogicalKeyboardKey.pageUp);

      expect(mockApi.scrolledLines, isEmpty);
      expect(mockApi.sentInputs.map((s) => s.input), ['\x1b[5;2~']);
    });

    testWidgets('PageUp without Shift and Ctrl+Shift+PageUp do not scroll', (tester) async {
      await pumpTerminal(tester);

      await tester.sendKeyEvent(LogicalKeyboardKey.pageUp);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await shiftKey(tester, LogicalKeyboardKey.pageUp);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);

      expect(mockApi.scrolledLines, isEmpty);
      expect(mockApi.sentInputs.map((s) => s.input), ['\x1b[5~', '\x1b[5;6~']);
    });

    ({int row, int col, bool right}) cellOf(String call) {
      final parts = call.split(' ').last.split(',');
      return (row: int.parse(parts[0]), col: int.parse(parts[1]), right: parts[2] == 'R');
    }

    List<String> updates() => mockApi.selectionCalls.where((c) => c.startsWith('update')).toList();

    // Records text copied to the clipboard.
    List<String> mockClipboard(WidgetTester tester) {
      final copied = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          copied.add((call.arguments as Map)['text'] as String);
        }
        return null;
      });
      addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
      return copied;
    }

    // Top left corner of the text grid.
    Offset gridOrigin(WidgetTester tester) => tester.getTopLeft(
      find.byWidgetPredicate((w) => w is CustomPaint && w.painter is TerminalRowPainter).first,
    );

    testWidgets('mouse drag selects in Rust and copies its text, then a tap clears it', (tester) async {
      final rowHeight = await pumpTerminal(tester);
      final copied = mockClipboard(tester);
      mockApi.selectionText = 'Line 1\nLine 2';

      final mouse = await tester.startGesture(const Offset(30, 30), kind: PointerDeviceKind.mouse);
      await mouse.moveBy(Offset(40, rowHeight * 2));
      await mouse.up();
      expect(mockApi.scrolledLines, isEmpty);
      expect(mockApi.selectionCalls.first, startsWith('start'));
      final first = cellOf(mockApi.selectionCalls.first);
      expect(cellOf(updates().last).row, first.row + 2);
      expect(copied, ['Line 1\nLine 2']);

      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pump();
      await tester.tapAt(start);
      await tester.pump();
      expect(mockApi.selectionCalls.last, 'clear');

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      expect(mockApi.sentInputs.single.input, '\r');
    });

    testWidgets('mouse click without a drag copies nothing', (tester) async {
      await pumpTerminal(tester);
      final copied = mockClipboard(tester);

      final mouse = await tester.startGesture(const Offset(30, 30), kind: PointerDeviceKind.mouse);
      await mouse.up();

      expect(mockApi.selectionCalls, [startsWith('start')]);
      expect(copied, isEmpty);
    });

    testWidgets('selecting only blank cells keeps the selection and copies nothing', (tester) async {
      await pumpTerminal(tester);
      final copied = mockClipboard(tester);
      mockApi.selectionText = null;

      final finger = await tester.startGesture(start);
      await finger.moveBy(const Offset(60, 0));
      await finger.up();

      expect(mockApi.selectionCalls, isNot(contains('clear')));
      expect(copied, isEmpty);
    });

    testWidgets('the half of the cell pressed is sent, as in Alacritty', (tester) async {
      final rowHeight = await pumpTerminal(tester);
      final origin = gridOrigin(tester);
      // The test font is square, so a cell is as wide as it is high.
      final cell = origin + Offset(rowHeight * 3, rowHeight);

      final left = await tester.startGesture(cell + const Offset(2, 2), kind: PointerDeviceKind.mouse);
      await left.up();
      final right = await tester.startGesture(cell + Offset(rowHeight - 2, 2), kind: PointerDeviceKind.mouse);
      await right.up();

      final starts = mockApi.selectionCalls.where((c) => c.startsWith('start')).toList();
      expect(starts, ['start 1,3,L', 'start 1,3,R']);
    });

    testWidgets('finger moving sideways selects from where it touched and copies on lift', (tester) async {
      await pumpTerminal(tester);
      final copied = mockClipboard(tester);
      mockApi.selectionText = 'Line';

      final finger = await tester.startGesture(start);
      await finger.moveBy(const Offset(10, 0));
      expect(mockApi.selectionCalls, isEmpty);
      await finger.moveBy(const Offset(40, 0));

      final begin = cellOf(mockApi.selectionCalls.first);
      final end = cellOf(updates().last);
      expect(mockApi.selectionCalls.first, startsWith('start'));
      expect(end.row, begin.row);
      expect(end.col, greaterThan(begin.col));

      await finger.up();
      expect(copied, ['Line']);
      expect(mockApi.scrolledLines, isEmpty);
    });

    testWidgets('selecting finger keeps selecting when it then moves down', (tester) async {
      final rowHeight = await pumpTerminal(tester);

      final finger = await tester.startGesture(const Offset(30, 30));
      await finger.moveBy(const Offset(30, 0));
      await finger.moveBy(Offset(0, rowHeight * 3));
      await finger.up();

      expect(cellOf(updates().last).row, cellOf(mockApi.selectionCalls.first).row + 3);
      expect(mockApi.scrolledLines, isEmpty);
    });

    testWidgets('scrolling finger keeps scrolling when it then moves sideways', (tester) async {
      final rowHeight = await pumpTerminal(tester);

      final finger = await tester.startGesture(start);
      await finger.moveBy(Offset(0, rowHeight * 2.5));
      await finger.moveBy(const Offset(80, 0));
      await finger.up();

      expect(totalLines(), 2);
      expect(mockApi.selectionCalls, isEmpty);
    });

    testWidgets('finger moving 20 px or less is a tap that clears the selection', (tester) async {
      await pumpTerminal(tester);

      final finger = await tester.startGesture(start);
      await finger.moveBy(const Offset(20, 0));
      await finger.moveBy(const Offset(-20, 20));
      await finger.up();

      expect(mockApi.scrolledLines, isEmpty);
      expect(mockApi.selectionCalls, ['clear']);
    });

    testWidgets('cancelled touch is not a tap', (tester) async {
      await pumpTerminal(tester);

      final finger = await tester.startGesture(start);
      await finger.cancel();

      expect(mockApi.selectionCalls, isEmpty);
    });

    testWidgets('finger moving sideways selects on the alternate screen without arrow keys', (tester) async {
      await pumpTerminal(tester);
      mockApi.isAltScreenValue = true;

      final finger = await tester.startGesture(start);
      await finger.moveBy(const Offset(40, 0));
      await finger.up();

      expect(mockApi.selectionCalls.first, startsWith('start'));
      expect(mockApi.sentKeys, isEmpty);
      expect(mockApi.scrollKeys, isEmpty);
      expect(mockApi.scrolledLines, isEmpty);
    });

    testWidgets('dragging a selection past the top edge scrolls, faster further out', (tester) async {
      final rowHeight = await pumpTerminal(tester);
      final top = gridOrigin(tester).dy;

      final mouse = await tester.startGesture(Offset(30, top + rowHeight * 3), kind: PointerDeviceKind.mouse);
      await mouse.moveTo(Offset(30, top - 4));
      await tester.pump(const Duration(milliseconds: 15));
      await tester.pump(const Duration(milliseconds: 15));
      expect(mockApi.scrolledLines, [1, 1]);
      // Each tick moves the selection end onto the text now under the pointer.
      expect(updates().length, greaterThanOrEqualTo(3));

      await mouse.moveTo(Offset(30, top - 44));
      await tester.pump(const Duration(milliseconds: 15));
      expect(mockApi.scrolledLines.last, 3);

      // Back inside the text, scrolling stops.
      await mouse.moveTo(Offset(30, top + rowHeight * 3));
      final scrolled = mockApi.scrolledLines.length;
      await tester.pump(const Duration(milliseconds: 60));
      expect(mockApi.scrolledLines.length, scrolled);
      await mouse.up();
    });

    testWidgets('holding a selection at the end of the history sends no selection updates', (tester) async {
      final rowHeight = await pumpTerminal(tester);
      final top = gridOrigin(tester).dy;

      final mouse = await tester.startGesture(Offset(30, top + rowHeight * 3), kind: PointerDeviceKind.mouse);
      await mouse.moveTo(Offset(30, top - 4));
      mockApi.scrollMoves = false; // Already at the top of the history.
      final before = updates().length;
      await tester.pump(const Duration(milliseconds: 15));
      await tester.pump(const Duration(milliseconds: 15));
      await tester.pump(const Duration(milliseconds: 15));

      // The timer still tries to scroll, so moving further out or new history works.
      expect(mockApi.scrolledLines, [1, 1, 1]);
      expect(updates().length, before);
      await mouse.up();
    });

    testWidgets('selecting finger past the bottom edge scrolls towards newer text until it lifts', (tester) async {
      final rowHeight = await pumpTerminal(tester);
      final bottom = gridOrigin(tester).dy + 10 * rowHeight;

      final finger = await tester.startGesture(Offset(30, bottom - rowHeight * 2));
      await finger.moveBy(const Offset(30, 0));
      await finger.moveTo(Offset(60, bottom + 30));
      await tester.pump(const Duration(milliseconds: 15));
      expect(mockApi.scrolledLines, [-2]);

      await finger.up();
      await tester.pump(const Duration(milliseconds: 60));
      expect(mockApi.scrolledLines, [-2]);
    });

    testWidgets('finger scroll on the alternate screen keeps the selection', (tester) async {
      final rowHeight = await pumpTerminal(tester);
      mockClipboard(tester);
      mockApi.isAltScreenValue = true;
      mockApi.selectionText = 'Line';

      final select = await tester.startGesture(const Offset(30, 30));
      await select.moveBy(const Offset(40, 0));
      await select.up();
      final finger = await tester.startGesture(start);
      await finger.moveBy(Offset(0, -rowHeight * 2.5));
      await finger.up();

      expect(mockApi.scrollKeys, hasLength(1));
      // Keys that only scroll go through sendScrollKey, which keeps the selection in Rust.
      expect(mockApi.sentKeys, isEmpty);
      expect(mockApi.selectionCalls, isNot(contains('clear')));
    });

    testWidgets('vertical finger scroll keeps the selection', (tester) async {
      final rowHeight = await pumpTerminal(tester);
      mockClipboard(tester);
      mockApi.selectionText = 'Line';

      final select = await tester.startGesture(const Offset(30, 30));
      await select.moveBy(const Offset(40, 0));
      await select.up();
      final finger = await tester.startGesture(start);
      await finger.moveBy(Offset(0, rowHeight * 2.5));
      await finger.up();

      expect(mockApi.selectionCalls, isNot(contains('clear')));
      expect(totalLines(), 2);
    });

    testWidgets('wheel while dragging a selection moves its end with the text', (tester) async {
      final rowHeight = await pumpTerminal(tester);

      final mouse = await tester.startGesture(const Offset(30, 30), kind: PointerDeviceKind.mouse);
      await mouse.moveBy(Offset(40, rowHeight));
      final before = updates().length;
      await tester.sendEventToBinding(
        PointerScrollEvent(position: const Offset(70, 30), scrollDelta: Offset(0, -rowHeight * 2)),
      );
      expect(totalLines(), 2);
      expect(updates().length, before + 1);
      await mouse.up();
    });

    testWidgets('Ctrl+Shift+C copies the selected text from Rust', (tester) async {
      await pumpTerminal(tester);
      final copied = mockClipboard(tester);
      mockApi.selectionText = 'from history';

      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);

      expect(copied, ['from history']);
      expect(mockApi.sentInputs, isEmpty);
    });

    testWidgets('draws the selection Rust sends', (tester) async {
      await pumpTerminal(tester);
      expect(selection(tester).selectionStart, isNull);

      final update = _fullUpdate(rows: 10, cols: 20, line: (i) => 'Line $i'.padRight(20));
      mockApi.currentUpdate = TerminalUpdate(
        rows: update.rows,
        cols: update.cols,
        full: true,
        changedRows: update.changedRows,
        cursorX: 0,
        cursorY: 0,
        cursorVisible: true,
        isClosed: false,
        selection: const TerminalSelection(startRow: 2, startCol: 1, endRow: 4, endCol: 3),
      );
      // Earlier tests may have stored an update for terminal 1.
      mockApi.updates.remove(1);
      final tabController = TabController(length: 1, vsync: const TestVSync());
      addTearDown(tabController.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: TerminalView(
              key: const ValueKey('with selection'),
              terminalId: 1,
              index: 0,
              tabController: tabController,
              settings: AppSettings(fontSize: 14.0, fontFamily: 'monospace'),
            ),
          ),
        ),
      );

      expect(selection(tester).selectionStart, (col: 1, row: 2));
      expect(selection(tester).selectionEnd, (col: 3, row: 4));
    });
  });
}
