import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mechanix_terminal/features/data/settings.dart';
import 'package:mechanix_terminal/features/data/settings_repository.dart';
import 'package:path_provider_linux/path_provider_linux.dart';
import 'package:shared_preferences_linux/shared_preferences_linux.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

class _TempPathProvider extends PathProviderLinux {
  final String directory;
  _TempPathProvider(this.directory);

  @override
  Future<String?> getApplicationSupportPath() async => directory;
}

void main() {
  late Directory directory;
  late File file;

  setUp(() {
    directory = Directory.systemTemp.createTempSync('terminal_settings');
    file = File('${directory.path}/shared_preferences.json');
  });

  tearDown(() => directory.deleteSync(recursive: true));

  // Uses the real Linux storage with nothing cached, as on an app start.
  Future<SettingsRepository> startApp() {
    final pathProvider = _TempPathProvider(directory.path);
    SharedPreferencesAsyncPlatform.instance = SharedPreferencesAsyncLinux()
      ..pathProvider = pathProvider;
    return SettingsRepository.create(pathProvider: pathProvider);
  }

  group('SettingsRepository', () {
    test('returns defaults on first start', () async {
      final repository = await startApp();

      expect(repository.getSettings().toJson(), AppSettings().toJson());
    });

    test('saved settings survive a restart', () async {
      final saved = AppSettings(
        fontSize: 18,
        fontFamily: 'Cantarell',
        colorForeground: '#111111',
        colorBackground: '#EEEEEE',
        colorCursor: '#FF0000',
        colorSelection: '#00FF00',
      );
      await (await startApp()).saveSettings(saved);

      final repository = await startApp();

      expect(repository.getSettings().toJson(), saved.toJson());
    });

    test('damaged file falls back to defaults and can be saved again', () async {
      file.writeAsStringSync('{"settings": "{\\"fontSi');

      final repository = await startApp();
      expect(repository.getSettings().toJson(), AppSettings().toJson());
      expect(File('${file.path}.damaged').existsSync(), isTrue);

      await repository.saveSettings(AppSettings(fontSize: 20));
      expect((await startApp()).getSettings().fontSize, 20);
    });

    test('invalid settings value falls back to defaults', () async {
      file.writeAsStringSync('{"settings": "not json"}');

      final repository = await startApp();

      expect(repository.getSettings().toJson(), AppSettings().toJson());
    });
  });
}
