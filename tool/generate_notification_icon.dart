// Generates the Android notification small icon from assets/logo.png.
//
// Android ignores color in that icon and only uses its alpha channel, so the
// logo is flattened to a white silhouette. A plain silhouette would merge the
// pink ribbon into the blue hexagon behind it, so a transparent gap is cut
// around the ribbon. A logo without pink/red parts just gets a plain
// silhouette.
//
// Run from the repository root, after `flutter pub get`:
//   dart run tool/generate_notification_icon.dart
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:image/image.dart' as img;

const _logoPath = 'assets/logo.png';
const _resPath = 'android/app/src/main/res';

/// Pixel size of a 24dp icon at each density.
const _sizes = {
  'mdpi': 24,
  'hdpi': 36,
  'xhdpi': 48,
  'xxhdpi': 72,
  'xxxhdpi': 96,
};

/// Share of the icon the logo fills, leaving 1dp of padding on each side.
const _fill = 22 / 24;

/// Resolution the silhouette is built at before being scaled down.
const _work = 512;

/// Width of the gap around the ribbon, in working pixels.
const _gap = 16;

void main() {
  final decoded = img.decodePng(File(_logoPath).readAsBytesSync());
  if (decoded == null) _fail('$_logoPath is not a valid PNG.');

  final mask = _buildMask(decoded);

  for (final MapEntry(key: density, value: size) in _sizes.entries) {
    final file = File('$_resPath/drawable-$density/ic_notification.png');
    file.parent.createSync(recursive: true);
    file.writeAsBytesSync(img.encodePng(_render(mask, size)));
  }
  stdout.writeln('Generated ic_notification.png for ${_sizes.keys.join(', ')}');
}

Never _fail(String message) {
  stderr.writeln(message);
  exit(1);
}

/// Builds a [_work]-square mask holding 1 where the icon is opaque.
Uint8List _buildMask(img.Image logo) {
  final shape = Uint8List(_work * _work);
  final ribbon = Uint8List(_work * _work);
  final source = logo.convert(format: img.Format.uint8, numChannels: 4);
  // Letterbox non-square logos rather than stretching them.
  final scale = max(source.width, source.height) / _work;
  for (var y = 0; y < _work; y++) {
    for (var x = 0; x < _work; x++) {
      final sx = (x * scale).floor(), sy = (y * scale).floor();
      if (sx >= source.width || sy >= source.height) continue;
      final p = source.getPixel(sx, sy);
      if (p.a < 128) continue;
      shape[y * _work + x] = 1;
      if (p.r - p.b > 8) ribbon[y * _work + x] = 1;
    }
  }

  _checkBackground(shape);

  final cleanRibbon = _smooth(ribbon);
  final nearRibbon = _dilate(cleanRibbon, _gap);
  for (var i = 0; i < shape.length; i++) {
    if (nearRibbon[i] == 1) shape[i] = cleanRibbon[i];
  }
  return _smooth(shape);
}

/// Rejects logos whose silhouette would be a (rounded) rectangle. Must run on
/// the raw shape, since cutting the ribbon gap hides an opaque background.
void _checkBackground(Uint8List shape) {
  final opaque = shape.where((v) => v == 1).length;
  if (opaque == 0) _fail('$_logoPath is fully transparent.');
  final (:left, :top, :right, :bottom) = _bounds(shape);
  if (opaque > (right - left) * (bottom - top) * 0.9) {
    _fail('$_logoPath needs a transparent background, otherwise the '
        'notification icon is a solid block.');
  }
}

/// Bounding box of the opaque part of [mask]; right and bottom are exclusive.
({int left, int top, int right, int bottom}) _bounds(Uint8List mask) {
  var left = _work, top = _work, right = 0, bottom = 0;
  for (var i = 0; i < mask.length; i++) {
    if (mask[i] == 0) continue;
    left = min(left, i % _work);
    right = max(right, i % _work + 1);
    top = min(top, i ~/ _work);
    bottom = max(bottom, i ~/ _work + 1);
  }
  return (left: left, top: top, right: right, bottom: bottom);
}

/// Majority filter that removes specks and jagged edges.
Uint8List _smooth(Uint8List mask) {
  const radius = 2;
  const majority = (2 * radius + 1) * (2 * radius + 1) ~/ 2;
  final out = Uint8List(mask.length);
  for (var y = radius; y < _work - radius; y++) {
    for (var x = radius; x < _work - radius; x++) {
      var count = 0;
      for (var dy = -radius; dy <= radius; dy++) {
        for (var dx = -radius; dx <= radius; dx++) {
          count += mask[(y + dy) * _work + x + dx];
        }
      }
      if (count > majority) out[y * _work + x] = 1;
    }
  }
  return out;
}

/// Grows the mask by [radius] pixels in every direction.
Uint8List _dilate(Uint8List mask, int radius) {
  final out = Uint8List(mask.length);
  for (var y = 0; y < _work; y++) {
    for (var x = 0; x < _work; x++) {
      if (mask[y * _work + x] == 0) continue;
      for (var dy = -radius; dy <= radius; dy++) {
        final ny = y + dy;
        if (ny < 0 || ny >= _work) continue;
        final half = sqrt(radius * radius - dy * dy).floor();
        out.fillRange(ny * _work + max(0, x - half),
            ny * _work + min(_work, x + half + 1), 1);
      }
    }
  }
  return out;
}

/// Crops the mask to its content and centers it in a [size]-square white icon,
/// using the average coverage of each output pixel as its alpha.
img.Image _render(Uint8List mask, int size) {
  final (:left, :top, :right, :bottom) = _bounds(mask);
  final scale = max(right - left, bottom - top) / (size * _fill);
  final originX = (left + right) / 2 - size * scale / 2;
  final originY = (top + bottom) / 2 - size * scale / 2;

  const samples = 16;
  final icon = img.Image(width: size, height: size, numChannels: 4);
  for (final pixel in icon) {
    var hits = 0;
    for (var j = 0; j < samples; j++) {
      final y = (originY + (pixel.y + (j + 0.5) / samples) * scale).floor();
      if (y < 0 || y >= _work) continue;
      for (var i = 0; i < samples; i++) {
        final x = (originX + (pixel.x + (i + 0.5) / samples) * scale).floor();
        if (x >= 0 && x < _work) hits += mask[y * _work + x];
      }
    }
    pixel.setRgba(255, 255, 255, (hits * 255 / (samples * samples)).round());
  }
  return icon;
}
