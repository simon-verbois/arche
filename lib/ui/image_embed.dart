import 'dart:async';
import 'dart:convert';
import 'dart:isolate';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:image/image.dart' as img;

/// Largest base64 text one embedded image may add to a Markdown file. A longer
/// single line makes the editor sluggish and the file heavy to sync.
const embeddedImageLimit = 300 * 1024;

// Longest side in pixels and JPEG quality, tried from the sharpest down until
// the image fits the limit.
const _steps = [(1200, 80), (900, 70), (640, 60), (480, 50)];

/// Reduces [bytes] (any format the phone can decode) and returns the Markdown
/// that embeds it as a `data:` URI, or null when it cannot be read or stays too
/// big. Photos become JPEG, pictures with transparency or flat colors PNG,
/// whichever is smaller.
Future<String?> embeddedImage(
  Uint8List bytes,
  String name, {
  int limit = embeddedImageLimit,
}) async {
  ui.ImageDescriptor? descriptor;
  try {
    descriptor = await ui.ImageDescriptor.encoded(
      await ui.ImmutableBuffer.fromUint8List(bytes),
    );
    final alt = name
        .replaceFirst(RegExp(r'\.[^.]*$'), '')
        .replaceAll(RegExp(r'[\[\]()\n\r]'), ' ')
        .trim();
    for (final (side, quality) in _steps) {
      final longest = descriptor.width > descriptor.height
          ? descriptor.width
          : descriptor.height;
      final scale = longest > side ? side / longest : 1.0;
      final codec = await descriptor.instantiateCodec(
        targetWidth: (descriptor.width * scale).round().clamp(1, side),
        targetHeight: (descriptor.height * scale).round().clamp(1, side),
      );
      final frame = (await codec.getNextFrame()).image;
      final pixels = (await frame.toByteData(
        format: ui.ImageByteFormat.rawStraightRgba,
      ))!.buffer.asUint8List();
      final width = frame.width, height = frame.height;
      frame.dispose();
      codec.dispose();
      final (mime, data) = await Isolate.run(
        () => _encode(pixels, width, height, quality),
      );
      final encoded = base64Encode(data);
      if (encoded.length <= limit) {
        return '![$alt](data:$mime;base64,$encoded)';
      }
    }
    return null;
  } catch (_) {
    return null;
  } finally {
    descriptor?.dispose();
  }
}

(String, Uint8List) _encode(
  Uint8List rgba,
  int width,
  int height,
  int quality,
) {
  final image = img.Image.fromBytes(
    width: width,
    height: height,
    bytes: rgba.buffer,
    numChannels: 4,
  );
  final png = img.encodePng(image);
  var transparent = false;
  for (var i = 3; i < rgba.length; i += 4) {
    if (rgba[i] < 255) {
      transparent = true;
      break;
    }
  }
  if (transparent) return ('image/png', png);
  final jpg = img.encodeJpg(image, quality: quality);
  return jpg.length < png.length ? ('image/jpeg', jpg) : ('image/png', png);
}

/// The picture of a space: [bytes] (any format the phone can decode) reduced to
/// at most 1200 pixels on its longest side and encoded as PNG, or null when it
/// cannot be read.
Future<Uint8List?> spaceImagePng(Uint8List bytes) async {
  ui.ImageDescriptor? descriptor;
  try {
    descriptor = await ui.ImageDescriptor.encoded(
      await ui.ImmutableBuffer.fromUint8List(bytes),
    );
    const side = 1200;
    final longest = descriptor.width > descriptor.height
        ? descriptor.width
        : descriptor.height;
    final scale = longest > side ? side / longest : 1.0;
    final codec = await descriptor.instantiateCodec(
      targetWidth: (descriptor.width * scale).round().clamp(1, side),
      targetHeight: (descriptor.height * scale).round().clamp(1, side),
    );
    final frame = (await codec.getNextFrame()).image;
    final pixels = (await frame.toByteData(
      format: ui.ImageByteFormat.rawStraightRgba,
    ))!.buffer.asUint8List();
    final width = frame.width, height = frame.height;
    frame.dispose();
    codec.dispose();
    return await Isolate.run(
      () => Uint8List.fromList(
        img.encodePng(
          img.Image.fromBytes(
            width: width,
            height: height,
            bytes: pixels.buffer,
            numChannels: 4,
          ),
        ),
      ),
    );
  } catch (_) {
    return null;
  } finally {
    descriptor?.dispose();
  }
}
