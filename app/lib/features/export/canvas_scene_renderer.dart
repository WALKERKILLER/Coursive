import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:pdf/pdf.dart';

import 'export_snapshot.dart';
import 'ink_geometry.dart';
import 'png_stream.dart';

class CanvasSceneRenderer {
  CanvasSceneRenderer(this.snapshot);
  final ExportSnapshot snapshot;
  late final Map<String, ExportCard> byId = {
    for (final c in snapshot.cards) c.id: c,
  };
  late final Rect bounds = measure();
  Rect measure() {
    final parts = [
      for (final c in snapshot.cards) c.bounds,
      for (final s in snapshot.strokes) s.bounds,
    ];
    if (parts.isEmpty) return const Rect.fromLTWH(0, 0, 720, 480);
    return parts.reduce((a, b) => a.expandToInclude(b)).inflate(24);
  }

  Future<void> png(File file, {int dpi = 192}) async {
    if (dpi < 1 || dpi > 1200) throw RangeError.range(dpi, 1, 1200);
    final scale = dpi / 96;
    await streamPng(
      file,
      (bounds.width * scale).ceil(),
      (bounds.height * scale).ceil(),
      dpi,
      (x, y, w, h) => _pixels(
        bounds.topLeft + Offset(x / scale, y / scale),
        scale,
        w,
        h,
        ink: true,
      ),
    );
  }

  static const pageWidth = 720.0, pageHeight = 1008.0;
  Iterable<Rect> get pages sync* {
    for (var y = bounds.top; y < bounds.bottom; y += pageHeight) {
      for (var x = bounds.left; x < bounds.right; x += pageWidth) {
        final page = Rect.fromLTWH(x, y, pageWidth, pageHeight);
        if (snapshot.connections.isNotEmpty ||
            snapshot.cards.any((c) => c.bounds.overlaps(page)) ||
            snapshot.strokes.any((s) => s.bounds.overlaps(page)) ||
            page.topLeft == bounds.topLeft) {
          yield page;
        }
      }
    }
  }

  Future<void> pdf(File target, {bool compress = true}) async {
    final doc = PdfDocument(compress: compress);
    const scale = .75, margin = 24.0;
    const pageFormat = PdfPageFormat(
      pageWidth * scale + 2 * margin,
      pageHeight * scale + 2 * margin,
    );
    for (final page in pages) {
      final g = PdfPage(doc, pageFormat: pageFormat).getGraphics();
      g.saveContext();
      g.drawRect(margin, margin, pageWidth * scale, pageHeight * scale);
      g.clipPath();
      // Flutter shapes Unicode including platform font fallback. Render the paper
      // in small 288 dpi tiles, then add the real pressure paths as PDF graphics.
      if (snapshot.cards.isNotEmpty) {
        const resolution = 3.0;
        for (var y = 0; y < pageHeight; y += 336) {
          for (var x = 0; x < pageWidth; x += 360) {
            final start = page.topLeft + Offset(x.toDouble(), y.toDouble());
            if (snapshot.connections.isEmpty &&
                !snapshot.cards.any(
                  (c) => c.bounds.overlaps(start & const Size(360, 336)),
                )) {
              continue;
            }
            const width = 1080, height = 1008;
            final rgba = await _pixels(
              start,
              resolution,
              width,
              height,
              ink: false,
            );
            final rgb = Uint8List(width * height * 3);
            for (int i = 0, j = 0; i < rgba.length; i += 4) {
              rgb[j++] = rgba[i];
              rgb[j++] = rgba[i + 1];
              rgb[j++] = rgba[i + 2];
            }
            final tile = _losslessTile(doc, width, height, rgb);
            g.drawImage(
              tile,
              margin + x * scale,
              margin + (pageHeight - y - 336) * scale,
              360 * scale,
              336 * scale,
            );
          }
        }
      }
      double px(Offset p) => margin + (p.dx - page.left) * scale;
      double py(Offset p) => margin + (page.bottom - p.dy) * scale;
      g.setLineJoin(PdfLineJoin.round);
      for (final stroke in snapshot.strokes.where(
        (s) => s.bounds.overlaps(page),
      )) {
        for (final path in inkPaths(stroke)) {
          final color = path.color;
          g.setColor(PdfColor(color.r, color.g, color.b));
          g.setGraphicState(PdfGraphicState(opacity: color.a));
          g.setLineCap(path.square ? PdfLineCap.square : PdfLineCap.round);
          final start = path.points.first;
          if (path.points.length == 1) {
            final r = path.width * scale / 2;
            if (path.square) {
              g.drawRect(px(start) - r, py(start) - r, 2 * r, 2 * r);
            } else {
              g.drawEllipse(px(start), py(start), r, r);
            }
            g.fillPath();
          } else {
            g.setLineWidth(path.width * scale);
            g.moveTo(px(start), py(start));
            for (final p in path.points.skip(1)) {
              g.lineTo(px(p), py(p));
            }
            g.strokePath();
          }
        }
      }
      g.restoreContext();
    }
    await target.writeAsBytes(
      await doc.save(enableEventLoopBalancing: true),
      flush: true,
    );
  }

  Future<Uint8List> _pixels(
    Offset origin,
    double scale,
    int w,
    int h, {
    required bool ink,
  }) async {
    final clip = origin & Size(w / scale, h / scale);
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder)
      ..scale(scale)
      ..translate(-origin.dx, -origin.dy);
    canvas.drawColor(const Color(0xffffffff), BlendMode.src);
    for (final edge in snapshot.connections) {
      final from = byId[edge.from], to = byId[edge.to];
      if (from == null || to == null) continue;
      final a = from.bounds.center, b = to.bounds.center;
      final paint = Paint()
        ..strokeWidth = 2
        ..color = Color(edge.color == 0 ? 0xff526b80 : edge.color);
      canvas.drawLine(a, b, paint);
      if (edge.label.isNotEmpty && edge.showLabel) {
        _text(
          canvas,
          edge.label,
          Rect.fromCenter(center: (a + b) / 2, width: 160, height: 36),
          13,
        );
      }
    }
    final decoded = <ui.Image>[];
    ui.Picture? picture;
    try {
      for (final c in snapshot.cards.where((c) => c.bounds.overlaps(clip))) {
        final rect = c.contentBounds ?? c.bounds;
        canvas.save();
        canvas.translate(rect.center.dx, rect.center.dy);
        canvas.rotate(c.rotation);
        canvas.translate(-rect.center.dx, -rect.center.dy);
        final shape = RRect.fromRectAndRadius(rect, const Radius.circular(9));
        canvas.drawRRect(shape, Paint()..color = const Color(0xfffbfcfe));
        canvas.save();
        canvas.clipRRect(shape);
        if (c.image case final bytes?) {
          final codec = await ui.instantiateImageCodec(
            bytes,
            targetWidth: math.min(3072, (scale * rect.width).ceil()),
            allowUpscaling: false,
          );
          try {
            final image = (await codec.getNextFrame()).image;
            decoded.add(image);
            paintImage(
              canvas: canvas,
              rect: rect,
              image: image,
              fit: BoxFit.contain,
              filterQuality: FilterQuality.high,
            );
          } finally {
            codec.dispose();
          }
        } else {
          _text(
            canvas,
            c.title,
            Rect.fromLTWH(rect.left + 14, rect.top + 11, rect.width - 28, 25),
            17,
            bold: true,
          );
          _text(
            canvas,
            c.markdown,
            Rect.fromLTWH(
              rect.left + 14,
              rect.top + 45,
              rect.width - 28,
              rect.height - 56,
            ),
            14,
          );
        }
        canvas.restore();
        canvas.drawRRect(
          shape,
          Paint()
            ..color = const Color(0xffcad4de)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1,
        );
        canvas.restore();
      }
      if (ink) {
        for (final stroke in snapshot.strokes.where(
          (s) => s.bounds.overlaps(clip),
        )) {
          for (final path in inkPaths(stroke)) {
            path.draw(canvas);
          }
        }
      }
      picture = recorder.endRecording();
      final image = await picture.toImage(w, h);
      try {
        final data = (await image.toByteData(
          format: ui.ImageByteFormat.rawRgba,
        ))!;
        return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
      } finally {
        image.dispose();
      }
    } finally {
      (picture ?? recorder.endRecording()).dispose();
      for (final image in decoded) {
        image.dispose();
      }
    }
  }

  void _text(
    Canvas canvas,
    String text,
    Rect rect,
    double size, {
    bool bold = false,
  }) {
    if (rect.isEmpty || text.isEmpty) return;
    final painter = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          color: const Color(0xff172333),
          fontSize: size,
          fontWeight: bold ? FontWeight.w600 : FontWeight.normal,
          height: 1.35,
        ),
      ),
      textDirection: TextDirection.ltr,
    );
    try {
      painter.layout(maxWidth: rect.width);
      canvas.save();
      canvas.clipRect(rect);
      painter.paint(canvas, rect.topLeft);
      canvas.restore();
    } finally {
      painter.dispose();
    }
  }
}

// Use the encoded-stream constructor, replacing its default JPEG filter with
// PDF's lossless FlateDecode. Only compressed tiles live until document.save.
PdfImage _losslessTile(PdfDocument doc, int w, int h, Uint8List rgb) {
  final data = Uint8List.fromList(zlib.encode(rgb));
  return PdfImage.jpegStream(
    doc,
    width: w,
    height: h,
    length: data.length,
    write: (out) => out.putBytes(data),
  )..params['/Filter'] = const PdfName('/FlateDecode');
}
