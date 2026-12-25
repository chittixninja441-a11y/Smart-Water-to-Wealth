import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';

/// Monochrome 128x64 OLED bitmap packed in LSB-first XBM format for U8g2
/// `drawXBMP(0, 0, 128, 64, bytes)`.
class OledBitmap {
  static const int width = 128;
  static const int height = 64;
  static const int bytesPerRow = width ~/ 8; // 16
  static const int byteLength = bytesPerRow * height; // 1024
  static const int base64Length = 1368;

  final Uint8List xbmBytes;
  final String base64Data;
  final String sha256Hex;

  OledBitmap._({
    required this.xbmBytes,
    required this.base64Data,
    required this.sha256Hex,
  }) : assert(xbmBytes.length == byteLength),
       assert(base64Data.length == base64Length);

  /// Wraps raw 1024-byte XBM data after verifying exact length.
  factory OledBitmap.fromXbmBytes(Uint8List bytes) {
    if (bytes.length != byteLength) {
      throw ArgumentError('OLED bitmap must be exactly $byteLength bytes.');
    }
    final copy = Uint8List.fromList(bytes);
    return OledBitmap._(
      xbmBytes: copy,
      base64Data: base64Encode(copy),
      sha256Hex: sha256.convert(copy).toString(),
    );
  }

  /// Returns whether pixel `(x, y)` is lit (`true`) or off (`false`).
  bool isPixelLit(int x, int y) {
    if (x < 0 || x >= width || y < 0 || y >= height) return false;
    final byteIdx = y * bytesPerRow + (x >> 3);
    return ((xbmBytes[byteIdx] >> (x & 7)) & 1) == 1;
  }

  /// Converts RGBA pixels of any dimension into a centered, aspect-ratio-
  /// preserving 128x64 monochrome XBM bitmap using [threshold] (`0..255`) and
  /// optional [invert].
  factory OledBitmap.fromRgba({
    required Uint8List rgba,
    required int srcWidth,
    required int srcHeight,
    int threshold = 128,
    bool invert = false,
  }) {
    if (srcWidth <= 0 || srcHeight <= 0) {
      throw ArgumentError('Source image dimensions must be positive.');
    }
    if (rgba.length < srcWidth * srcHeight * 4) {
      throw ArgumentError('RGBA buffer smaller than declared image dimensions.');
    }

    final thr = threshold.clamp(0, 255);
    final out = Uint8List(byteLength);

    // Aspect-ratio-preserving "contain" fit centered inside 128x64.
    final scaleX = width / srcWidth;
    final scaleY = height / srcHeight;
    final scale = scaleX < scaleY ? scaleX : scaleY;
    final drawW = (srcWidth * scale).round().clamp(1, width);
    final drawH = (srcHeight * scale).round().clamp(1, height);
    final offsetX = (width - drawW) ~/ 2;
    final offsetY = (height - drawH) ~/ 2;

    for (var y = 0; y < height; y++) {
      for (var x = 0; x < width; x++) {
        final inBounds =
            x >= offsetX &&
            x < offsetX + drawW &&
            y >= offsetY &&
            y < offsetY + drawH;

        double lum = 0.0;
        if (inBounds) {
          // Box-average source pixels mapped to this destination pixel so fine
          // edges and logos stay legible when downscaling.
          final srcX0 = ((x - offsetX) * srcWidth / drawW).floor().clamp(
            0,
            srcWidth - 1,
          );
          final srcX1 = (((x - offsetX + 1) * srcWidth / drawW).ceil()).clamp(
            srcX0 + 1,
            srcWidth,
          );
          final srcY0 = ((y - offsetY) * srcHeight / drawH).floor().clamp(
            0,
            srcHeight - 1,
          );
          final srcY1 = (((y - offsetY + 1) * srcHeight / drawH).ceil()).clamp(
            srcY0 + 1,
            srcHeight,
          );

          double sum = 0.0;
          int count = 0;
          for (var sy = srcY0; sy < srcY1; sy++) {
            final rowOff = sy * srcWidth * 4;
            for (var sx = srcX0; sx < srcX1; sx++) {
              final i = rowOff + sx * 4;
              final a = rgba[i + 3] / 255.0;
              final r = rgba[i] * a;
              final g = rgba[i + 1] * a;
              final b = rgba[i + 2] * a;
              sum += 0.299 * r + 0.587 * g + 0.114 * b;
              count++;
            }
          }
          lum = count > 0 ? sum / count : 0.0;
        }

        bool lit = lum >= thr;
        if (invert) lit = !lit;
        if (lit) {
          final byteIdx = y * bytesPerRow + (x >> 3);
          out[byteIdx] |= (1 << (x & 7));
        }
      }
    }

    return OledBitmap.fromXbmBytes(out);
  }
}

/// Decoded source image cached in memory so threshold/invert slider changes
/// re-quantize instantaneously without re-decoding PNG/JPEG bytes.
class DecodedOledSource {
  final Uint8List rgba;
  final int width;
  final int height;
  final String fileName;

  const DecodedOledSource({
    required this.rgba,
    required this.width,
    required this.height,
    required this.fileName,
  });

  /// Decodes PNG, JPEG, WebP, GIF, or BMP using Flutter's built-in `dart:ui`
  /// codec (works on both Android and Windows with zero extra native decoders).
  static Future<DecodedOledSource> decode(
    Uint8List encodedBytes, {
    required String fileName,
  }) async {
    if (encodedBytes.isEmpty) {
      throw const FormatException('Selected file is empty.');
    }
    final probeCodec = await ui.instantiateImageCodec(encodedBytes);
    final probeFrame = await probeCodec.getNextFrame();
    final origW = probeFrame.image.width;
    final origH = probeFrame.image.height;
    probeFrame.image.dispose();
    probeCodec.dispose();

    if (origW <= 0 || origH <= 0) {
      throw const FormatException('Invalid image dimensions.');
    }

    // Cap decode size to avoid excessive memory usage on large phone photos
    // while preserving aspect ratio (single dimension passed to codec).
    final maxDim = origW >= origH ? origW : origH;
    final ui.Codec codec;
    if (maxDim > 512) {
      if (origW >= origH) {
        codec = await ui.instantiateImageCodec(encodedBytes, targetWidth: 512);
      } else {
        codec = await ui.instantiateImageCodec(encodedBytes, targetHeight: 512);
      }
    } else {
      codec = await ui.instantiateImageCodec(encodedBytes);
    }

    final frame = await codec.getNextFrame();
    final image = frame.image;
    try {
      final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      if (data == null) {
        throw const FormatException('Could not extract RGBA pixels from image.');
      }
      return DecodedOledSource(
        rgba: Uint8List.fromList(data.buffer.asUint8List()),
        width: image.width,
        height: image.height,
        fileName: fileName,
      );
    } finally {
      image.dispose();
      codec.dispose();
    }
  }

  OledBitmap toBitmap({int threshold = 128, bool invert = false}) {
    return OledBitmap.fromRgba(
      rgba: rgba,
      srcWidth: width,
      srcHeight: height,
      threshold: threshold,
      invert: invert,
    );
  }
}
