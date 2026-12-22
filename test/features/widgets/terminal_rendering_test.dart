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
  void crateApiSimpleScrollTerminal({required int id, required int lines}) {}

  bool isAppCursorValue = false;
  bool isAltScreenValue = false;
  final List<({int id, String input})> sentInputs = [];
  final List<({int id, String normalSeq, String appSeq})> sentKeys = [];

  void clearRecords() {
    sentInputs.clear();
    sentKeys.clear();
  }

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

  group('Link detection', () {
    List<String> cells(String text) => text.characters.toList();
    // The link covering the first cell of [part] in [text].
    String? linkOn(String text, String part) => linkAt(cells(text), text.indexOf(part))?.url;

    test('finds https, http and www addresses', () {
      expect(linkOn('go to https://example.com/a?b=1 now', 'example'), 'https://example.com/a?b=1');
      expect(linkOn('http://example.com', 'http'), 'http://example.com');
      expect(linkOn('see www.example.com', 'www'), 'https://www.example.com');
      expect(linkOn('see www.example.com', '.com'), 'https://www.example.com');
    });

    test('leaves trailing punctuation and quotes out', () {
      expect(linkOn('Read https://example.com/docs.', 'docs'), 'https://example.com/docs');
      expect(linkOn('one https://example.com, two', 'example'), 'https://example.com');
      expect(linkOn("'https://example.com'", 'example'), 'https://example.com');
      expect(linkOn('(see https://example.com)', 'example'), 'https://example.com');
    });

    test('keeps brackets the address opened', () {
      expect(
        linkOn('https://en.wikipedia.org/wiki/Dart_(language).', 'wiki/'),
        'https://en.wikipedia.org/wiki/Dart_(language)',
      );
      expect(linkOn('https://example.com/a[1]', 'example'), 'https://example.com/a[1]');
    });

    test('finds nothing next to the address', () {
      expect(linkOn('see https://example.com', 'see'), isNull);
      expect(linkAt(cells('see https://example.com'), 3), isNull); // the space
      expect(linkOn('https://a.com https://b.com', 'b.com'), 'https://b.com');
    });

    test('ignores other schemes and plain text', () {
      expect(linkOn('file:///etc/passwd', 'etc'), isNull);
      expect(linkOn('ssh://host/path', 'host'), isNull);
      expect(linkOn('javascript:alert(1)', 'alert'), isNull);
      expect(linkOn('example.com', 'example'), isNull);
      expect(linkOn('https://', 'https'), isNull);
      expect(linkOn('https://.', 'https'), isNull);
    });

    test('maps cells after wide characters correctly', () {
      // '日本' takes four cells: each character is followed by a spacer ('').
      final row = ['日', '', '本', '', ' ', ...cells('https://x.jp')];
      expect(linkAt(row, 5)?.url, 'https://x.jp');
      expect(linkAt(row, row.length - 1)?.url, 'https://x.jp');
      expect(linkAt(row, 1), isNull);
    });

    test('gives the first and last cell of the address', () {
      final text = cells('Read https://example.com/docs. Done');
      expect(linkAt(text, 10), (url: 'https://example.com/docs', start: 5, end: 28));
      // After wide characters the cells, not the characters, are counted.
      final row = ['日', '', '本', '', ' ', ...cells('https://x.jp'), '.'];
      expect(linkAt(row, 6), (url: 'https://x.jp', start: 5, end: 16));
      // A wide character inside the address takes its spacer with it.
      final wide = [...cells('https://a.jp/'), '日', '', ' '];
      expect(linkAt(wide, 0), (url: 'https://a.jp/日', start: 0, end: 14));
    });
  });

  group('Open links', () {
    late Offset origin;
    late Size cell;
    late List<String> opened;
    String? copied;

    TerminalRow row(int index, String text, {bool wraps = false, List<int> spacers = const []}) {
      final flags = Uint16List(20);
      for (final x in spacers) {
        flags[x] = 512;
      }
      if (wraps) flags[19] = 128;
      return TerminalRow(
        index: index,
        text: text.padRight(20 - spacers.length),
        fgColors: Uint32List(20),
        bgColors: Uint32List(20),
        flags: flags,
      );
    }

    Future<void> pumpTerminal(WidgetTester tester) async {
      opened = [];
      final original = openLink;
      openLink = (url) async => opened.add(url);
      addTearDown(() => openLink = original);
      copied = null;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String?;
        }
        return null;
      });
      addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));

      mockApi.currentUpdate = TerminalUpdate(
        rows: 5,
        cols: 20,
        full: true,
        changedRows: [
          row(0, 'see https://a.io/x.'),
          // https://example.com/long wraps from row 1 onto row 2.
          row(1, 'at https://example.c', wraps: true),
          row(2, 'om/long done'),
          row(3, '日本 https://x.jp', spacers: [1, 3]),
          row(4, ''),
        ],
        cursorX: 0,
        cursorY: 4,
        cursorVisible: true,
        isClosed: false,
      );
      // Another test may have left a screen for terminal 1.
      mockApi.updates[1] = mockApi.currentUpdate!;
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

      final first = find.byWidgetPredicate((w) => w is CustomPaint && w.painter is TerminalRowPainter).first;
      final style = (tester.widget<CustomPaint>(first).painter! as TerminalRowPainter).style;
      origin = tester.getTopLeft(first);
      cell = Size(style.cellWidth, style.cellHeight);
    }

    Offset at(int col, int row) => origin + Offset((col + 0.5) * cell.width, (row + 0.5) * cell.height);

    Future<void> ctrlClick(WidgetTester tester, Offset position) async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.tapAt(position, kind: PointerDeviceKind.mouse);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
    }

    testWidgets('a tap on a web address opens it without the full stop', (tester) async {
      await pumpTerminal(tester);

      await tester.tapAt(at(10, 0));
      await tester.pump();

      expect(opened, ['https://a.io/x']);
    });

    testWidgets('a Ctrl+click opens the web address', (tester) async {
      await pumpTerminal(tester);

      await ctrlClick(tester, at(6, 0));

      expect(opened, ['https://a.io/x']);
    });

    testWidgets('a plain mouse click does not open it', (tester) async {
      await pumpTerminal(tester);

      await tester.tapAt(at(10, 0), kind: PointerDeviceKind.mouse);
      await tester.pump();

      expect(opened, isEmpty);
    });

    testWidgets('a tap beside the address opens nothing', (tester) async {
      await pumpTerminal(tester);

      await tester.tapAt(at(1, 0));
      await tester.pump();

      expect(opened, isEmpty);
    });

    testWidgets('a drag that starts on the address selects instead of opening', (tester) async {
      await pumpTerminal(tester);

      final finger = await tester.startGesture(at(4, 0));
      await finger.moveTo(at(14, 0));
      await finger.up();
      await tester.pump();

      expect(opened, isEmpty);
      expect(copied, 'https://a.i');
    });

    testWidgets('an address wrapped onto the next row opens in full', (tester) async {
      await pumpTerminal(tester);

      await tester.tapAt(at(2, 2));
      await tester.pump();
      await ctrlClick(tester, at(5, 1));

      expect(opened, ['https://example.com/long', 'https://example.com/long']);
    });

    testWidgets('an address after wide characters opens, and copies stay right', (tester) async {
      await pumpTerminal(tester);

      await tester.tapAt(at(8, 3));
      await tester.pump();
      expect(opened, ['https://x.jp']);

      // Selecting the row copies the wide characters once each.
      final finger = await tester.startGesture(at(0, 3));
      await finger.moveTo(at(16, 3));
      await finger.up();
      await tester.pump();
      expect(copied, '日本 https://x.jp');
    });
  });

  group('Link hover', () {
    late Offset origin;
    late Size cell;

    TerminalRow row(int index, String text, {bool wraps = false}) {
      final flags = Uint16List(20);
      if (wraps) flags[19] = 128;
      return TerminalRow(
        index: index,
        text: text.padRight(20),
        fgColors: Uint32List(20),
        bgColors: Uint32List(20),
        flags: flags,
      );
    }

    TerminalUpdate screen(List<TerminalRow> rows) => TerminalUpdate(
      rows: 4,
      cols: 20,
      full: true,
      changedRows: rows,
      cursorX: 0,
      cursorY: 3,
      cursorVisible: true,
      isClosed: false,
    );

    final linkScreen = [
      row(0, 'see https://a.io/x.'),
      // https://example.com/long wraps from row 1 onto row 2.
      row(1, 'at https://example.c', wraps: true),
      row(2, 'om/long done'),
      row(3, ''),
    ];

    Future<void> pumpTerminal(WidgetTester tester, {Stream<int>? stream}) async {
      final original = openLink;
      openLink = (url) async {};
      addTearDown(() => openLink = original);
      mockApi.currentUpdate = screen(linkScreen);
      // Another test may have left a screen for terminal 1.
      mockApi.updates[1] = mockApi.currentUpdate!;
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
              terminalStream: stream,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final first = find.byWidgetPredicate((w) => w is CustomPaint && w.painter is TerminalRowPainter).first;
      final style = (tester.widget<CustomPaint>(first).painter! as TerminalRowPainter).style;
      origin = tester.getTopLeft(first);
      cell = Size(style.cellWidth, style.cellHeight);
    }

    Offset at(int col, int row) => origin + Offset((col + 0.5) * cell.width, (row + 0.5) * cell.height);

    TerminalSelectionPainter overlay(WidgetTester tester) => tester
        .widgetList<CustomPaint>(find.byType(CustomPaint))
        .map((w) => w.painter)
        .whereType<TerminalSelectionPainter>()
        .single;

    MouseCursor cursor(WidgetTester tester) => tester
        .widget<MouseRegion>(
          find.descendant(
            of: find.byType(TerminalView),
            matching: find.byWidgetPredicate((w) => w is MouseRegion && w.onExit != null),
          ),
        )
        .cursor;

    Future<TestGesture> mouseAt(WidgetTester tester, Offset position) async {
      // Adding a mouse sends no hover, so start on the empty last row and move.
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: at(0, 3));
      await mouse.moveTo(position);
      await tester.pump();
      return mouse;
    }

    testWidgets('hovering a web address shows a hand and underlines it', (tester) async {
      await pumpTerminal(tester);
      final mouse = await mouseAt(tester, at(1, 0));
      addTearDown(mouse.removePointer);
      expect(overlay(tester).link, isNull);
      expect(cursor(tester), MouseCursor.defer);

      await mouse.moveTo(at(8, 0));
      await tester.pump();

      // "https://a.io/x" without the full stop: cells 4 to 17 of row 0.
      expect(overlay(tester).link, (start: (col: 4, row: 0), end: (col: 17, row: 0)));
      expect(cursor(tester), SystemMouseCursors.click);
    });

    testWidgets('a wrapped address is underlined on both rows', (tester) async {
      await pumpTerminal(tester);
      final mouse = await mouseAt(tester, at(2, 2));
      addTearDown(mouse.removePointer);

      expect(overlay(tester).link, (start: (col: 3, row: 1), end: (col: 6, row: 2)));
    });

    testWidgets('moving off the address removes the hand and the underline', (tester) async {
      await pumpTerminal(tester);
      final mouse = await mouseAt(tester, at(8, 0));
      addTearDown(mouse.removePointer);

      await mouse.moveTo(at(1, 0));
      await tester.pump();

      expect(overlay(tester).link, isNull);
      expect(cursor(tester), MouseCursor.defer);
    });

    testWidgets('moving along the same address does not rebuild', (tester) async {
      await pumpTerminal(tester);
      final mouse = await mouseAt(tester, at(8, 0));
      addTearDown(mouse.removePointer);
      final before = overlay(tester);

      await mouse.moveTo(at(12, 0));
      await tester.pump();

      expect(identical(overlay(tester), before), isTrue);
    });

    testWidgets('leaving the terminal clears the hover', (tester) async {
      await pumpTerminal(tester);
      final mouse = await mouseAt(tester, at(8, 0));
      expect(cursor(tester), SystemMouseCursors.click);

      await mouse.removePointer();
      await tester.pump();

      expect(overlay(tester).link, isNull);
      expect(cursor(tester), MouseCursor.defer);
    });

    testWidgets('new output that moves the address away clears the underline', (tester) async {
      await pumpTerminal(tester, stream: mockApi.streamController.stream);
      final mouse = await mouseAt(tester, at(8, 0));
      addTearDown(mouse.removePointer);
      expect(overlay(tester).link, isNotNull);

      mockApi.updates[1] = screen([row(0, 'plain text'), row(1, ''), row(2, ''), row(3, '')]);
      mockApi.streamController.add(1);
      // The event arrives during this pump; the rebuild it asks for is the next frame.
      await tester.pump();
      await tester.pump();

      expect(overlay(tester).link, isNull);
      expect(cursor(tester), MouseCursor.defer);
    });

    testWidgets('a finger tap does not underline', (tester) async {
      await pumpTerminal(tester);

      await tester.tapAt(at(8, 0));
      await tester.pump();

      expect(overlay(tester).link, isNull);
    });
  });

  group('Links only in output', () {
    late Offset origin;
    late Size cell;
    late List<String> opened;
    const command = r'~ $ echo "https://github.com"';

    TerminalRow row(int index, String text) => TerminalRow(
      index: index,
      text: text.padRight(40),
      fgColors: Uint32List(40),
      bgColors: Uint32List(40),
      flags: Uint16List(40),
    );

    // [lines] from the top; the cursor sits on row [cursorY].
    TerminalUpdate screen(List<String> lines, int cursorY) => TerminalUpdate(
      rows: 4,
      cols: 40,
      full: true,
      changedRows: [for (int i = 0; i < 4; i++) row(i, i < lines.length ? lines[i] : '')],
      cursorX: 0,
      cursorY: cursorY,
      cursorVisible: true,
      isClosed: false,
    );

    Future<void> pumpTerminal(WidgetTester tester, TerminalUpdate first) async {
      opened = [];
      final original = openLink;
      openLink = (url) async => opened.add(url);
      addTearDown(() => openLink = original);
      mockApi.clearRecords();
      mockApi.currentUpdate = first;
      mockApi.updates[1] = first;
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
              terminalStream: mockApi.streamController.stream,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final firstRow = find.byWidgetPredicate((w) => w is CustomPaint && w.painter is TerminalRowPainter).first;
      final style = (tester.widget<CustomPaint>(firstRow).painter! as TerminalRowPainter).style;
      origin = tester.getTopLeft(firstRow);
      cell = Size(style.cellWidth, style.cellHeight);
    }

    Offset at(int col, int row) => origin + Offset((col + 0.5) * cell.width, (row + 0.5) * cell.height);

    Future<void> show(WidgetTester tester, TerminalUpdate update) async {
      mockApi.updates[1] = update;
      mockApi.streamController.add(1);
      await tester.pump();
      await tester.pump();
    }

    Future<void> pressEnter(WidgetTester tester) async {
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
    }

    ({({int col, int row}) start, ({int col, int row}) end})? underline(WidgetTester tester) => tester
        .widgetList<CustomPaint>(find.byType(CustomPaint))
        .map((w) => w.painter)
        .whereType<TerminalSelectionPainter>()
        .single
        .link;

    Future<TestGesture> mouseAt(WidgetTester tester, Offset position) async {
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: at(0, 3));
      await mouse.moveTo(position);
      await tester.pump();
      return mouse;
    }

    testWidgets('the line being typed has no link', (tester) async {
      await pumpTerminal(tester, screen([command], 0));
      final mouse = await mouseAt(tester, at(15, 0));
      addTearDown(mouse.removePointer);

      expect(underline(tester), isNull);
      await tester.tapAt(at(15, 0));
      await tester.pump();
      expect(opened, isEmpty);
    });

    testWidgets('after Enter the command has no link but its output does', (tester) async {
      await pumpTerminal(tester, screen([command], 0));
      await pressEnter(tester);
      expect(mockApi.sentInputs.last.input, '\r');
      await show(tester, screen([command, 'https://github.com', r'~ $'], 2));

      final mouse = await mouseAt(tester, at(15, 0));
      addTearDown(mouse.removePointer);
      expect(underline(tester), isNull);

      await mouse.moveTo(at(5, 1));
      await tester.pump();
      expect(underline(tester), (start: (col: 0, row: 1), end: (col: 17, row: 1)));

      await tester.tapAt(at(15, 0));
      await tester.tapAt(at(5, 1));
      await tester.pump();
      expect(opened, ['https://github.com']);
    });

    testWidgets('Enter inside a full-screen program remembers nothing', (tester) async {
      mockApi.isAltScreenValue = true;
      addTearDown(() => mockApi.isAltScreenValue = false);
      await pumpTerminal(tester, screen([command], 0));
      await pressEnter(tester);
      await show(tester, screen([command, ''], 1));

      final mouse = await mouseAt(tester, at(15, 0));
      addTearDown(mouse.removePointer);

      expect(underline(tester), isNotNull);
    });

    testWidgets('only the newest 200 command lines are remembered', (tester) async {
      await pumpTerminal(tester, screen([command], 0));
      await pressEnter(tester);
      for (int i = 0; i < 200; i++) {
        await show(tester, screen([command, 'cmd $i'], 1));
        await pressEnter(tester);
      }
      await show(tester, screen([command, 'cmd 199', ''], 2));

      // The first command was dropped, so its address links again.
      final mouse = await mouseAt(tester, at(15, 0));
      addTearDown(mouse.removePointer);
      expect(underline(tester), isNotNull);
    });

    testWidgets('a repeated command stays remembered', (tester) async {
      await pumpTerminal(tester, screen([command], 0));
      await pressEnter(tester);
      for (int i = 0; i < 199; i++) {
        await show(tester, screen([command, 'cmd $i'], 1));
        await pressEnter(tester);
      }
      // Running it again makes it the newest, so the next command does not drop it.
      await show(tester, screen([command], 0));
      await pressEnter(tester);
      await show(tester, screen(['x', 'cmd 200'], 1));
      await pressEnter(tester);
      await show(tester, screen([command, 'cmd 200', ''], 2));

      final mouse = await mouseAt(tester, at(15, 0));
      addTearDown(mouse.removePointer);
      expect(underline(tester), isNull);
    });
  });
}
