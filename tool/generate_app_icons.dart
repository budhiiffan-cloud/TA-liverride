import 'dart:io';
import 'dart:math' as math;

import 'package:image/image.dart' as img;

/// Run from the project root: dart run tool/generate_app_icons.dart.
/// Generates Android resources from the approved, unmodified source artwork.
void main() {
  final source = img.decodePng(
    File('assets/branding/liverride-app-icon.png').readAsBytesSync(),
  );
  if (source == null || source.width != source.height) {
    throw StateError('Expected a square PNG app icon.');
  }
  final corner = source.getPixel(0, 0);
  final background = img.ColorRgb8(
    corner.r.toInt(),
    corner.g.toInt(),
    corner.b.toInt(),
  );
  final hex = [
    corner.r,
    corner.g,
    corner.b,
  ].map((channel) => channel.toInt().toRadixString(16).padLeft(2, '0')).join();
  void save(String path, img.Image image) {
    final file = File(path);
    file.parent.createSync(recursive: true);
    file.writeAsBytesSync(img.encodePng(image));
  }

  img.Image foreground(int size) {
    final canvas = img.Image(width: size, height: size, numChannels: 4);
    // Android displays the center 72dp of the 108dp adaptive layer. Keep the
    // artwork within that region; its own margins protect the circular mask.
    final contentSize = (size * 2 / 3).round();
    final content = img.copyResize(
      source,
      width: contentSize,
      height: contentSize,
      interpolation: img.Interpolation.cubic,
    );
    return img.compositeImage(
      canvas,
      content,
      dstX: (size - contentSize) ~/ 2,
      dstY: (size - contentSize) ~/ 2,
    );
  }

  const root = 'android/app/src/main/res';
  const densities = {
    'mdpi': (48, 108),
    'hdpi': (72, 162),
    'xhdpi': (96, 216),
    'xxhdpi': (144, 324),
    'xxxhdpi': (192, 432),
  };
  for (final entry in densities.entries) {
    save(
      '$root/mipmap-${entry.key}/ic_launcher.png',
      img.copyResize(
        source,
        width: entry.value.$1,
        height: entry.value.$1,
        interpolation: img.Interpolation.cubic,
      ),
    );
    save(
      '$root/mipmap-${entry.key}/ic_launcher_foreground.png',
      foreground(entry.value.$2),
    );
  }
  final adaptive = File('$root/mipmap-anydpi-v26/ic_launcher.xml');
  adaptive.parent.createSync(recursive: true);
  adaptive.writeAsStringSync('''<?xml version="1.0" encoding="utf-8"?>
<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">
    <background android:drawable="@color/liverride_launcher_background" />
    <foreground android:drawable="@mipmap/ic_launcher_foreground" />
</adaptive-icon>
''');
  File('$root/values/launcher_colors.xml')
      .writeAsStringSync('''<?xml version="1.0" encoding="utf-8"?>
<resources>
    <color name="liverride_launcher_background">#$hex</color>
</resources>
''');

  final preview = img.Image(width: 640, height: 320, numChannels: 3);
  img.fill(preview, color: img.ColorRgb8(235, 239, 242));
  final layer = foreground(432);
  final visible = img.copyResize(
    img.copyCrop(layer, x: 72, y: 72, width: 288, height: 288),
    width: 256,
    height: 256,
  );
  final flattened = img.Image(width: 256, height: 256, numChannels: 3);
  img.fill(flattened, color: background);
  img.compositeImage(flattened, visible);
  for (var y = 0; y < 256; y++) {
    for (var x = 0; x < 256; x++) {
      final dx = (x + 0.5 - 128) / 128;
      final dy = (y + 0.5 - 128) / 128;
      final pixel = flattened.getPixel(x, y);
      if (dx * dx + dy * dy <= 1) preview.setPixel(x + 32, y + 32, pixel);
      if (math.pow(dx.abs(), 4) + math.pow(dy.abs(), 4) <= 1) {
        preview.setPixel(x + 352, y + 32, pixel);
      }
    }
  }
  save('artifacts/app_icon_android_preview.png', preview);
  stdout.writeln(
    'Generated 5 legacy + 5 adaptive PNGs and Android XML resources.',
  );
}
