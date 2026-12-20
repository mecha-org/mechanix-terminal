class AppSettings {
  double fontSize;
  String? fontFamily;
  String? colorForeground;
  String? colorBackground;
  String? colorCursor;
  String? colorSelection;

  AppSettings({
    this.fontSize = 14.0,
    this.fontFamily = 'JetBrains Mono',
    this.colorForeground = '#FFFFFF',
    this.colorBackground = '#000000',
    this.colorCursor = '#FFFFFF',
    this.colorSelection = '#264F78',
  });

  /// Missing or invalid values keep their default, so one bad value does not lose the rest.
  factory AppSettings.fromJson(Map<String, dynamic> json) {
    final settings = AppSettings();
    String? text(String key, String? fallback) {
      final value = json[key];
      return value is String ? value : fallback;
    }

    final fontSize = json['fontSize'];
    return AppSettings(
      fontSize: fontSize is num ? fontSize.toDouble() : settings.fontSize,
      fontFamily: text('fontFamily', settings.fontFamily),
      colorForeground: text('colorForeground', settings.colorForeground),
      colorBackground: text('colorBackground', settings.colorBackground),
      colorCursor: text('colorCursor', settings.colorCursor),
      colorSelection: text('colorSelection', settings.colorSelection),
    );
  }

  Map<String, dynamic> toJson() => {
    'fontSize': fontSize,
    'fontFamily': fontFamily,
    'colorForeground': colorForeground,
    'colorBackground': colorBackground,
    'colorCursor': colorCursor,
    'colorSelection': colorSelection,
  };
}
