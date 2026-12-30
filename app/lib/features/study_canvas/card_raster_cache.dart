import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import 'model/study_document.dart';

/// Only plain values cross the isolate boundary. Never serialize the document
/// to render a card: saving prunes responses and includes the moving camera.
List<Object?> rasterContent(
  StudyDocument document,
  StudyCard card,
  String appearance,
  int edge,
) => [
  1, // PNG and renderer version
  appearance,
  edge,
  card.fields(),
  card.text, // Linked notes omit the text from their saved representation.
  card.rect.width,
  card.rect.height,
  document.paperScroll[card.id] ?? 0.0,
  for (final mark in document.inkOnCard(card.id))
    [document.visible(mark.layer), mark.json()],
];

Object? _ordered(Object? value) {
  if (value is Map) {
    return {
      for (final key in value.keys.toList()..sort()) key: _ordered(value[key]),
    };
  }
  if (value is List) return value.map(_ordered).toList();
  return value;
}

String rasterKey(List<Object?> fields) =>
    sha256.convert(utf8.encode(jsonEncode(_ordered(fields)))).toString();

List<String> rasterKeys(List<List<Object?>> batch) =>
    batch.map(rasterKey).toList();

/// A process-wide queue serializes the size check, eviction and publication
/// across notebooks. Cache failure must never prevent opening a notebook.
class CardRasterCache {
  static const limit = 128 * 1024 * 1024;
  static const _fileLimit = 12 * 1024 * 1024;
  static Future<void> _tail = Future.value();
  static final _name = RegExp(r'^[a-f0-9]{64}$');
  static const _signature = [137, 80, 78, 71, 13, 10, 26, 10];

  static Future<T?> _serial<T>(Future<T?> Function() operation) {
    final result = _tail.then((_) async {
      try {
        return await operation();
      } catch (_) {
        return null;
      }
    });
    _tail = result.then<void>((_) {});
    return result;
  }

  // There is deliberately no path argument or library-directory fallback.
  late final _temporary = getTemporaryDirectory();
  Future<Directory?> _root() async {
    final temporary = await _temporary;
    if (!temporary.isAbsolute) return null;
    final dir = Directory('${temporary.path}/coursive-card-rasters');
    final type = await FileSystemEntity.type(dir.path, followLinks: false);
    if (type == FileSystemEntityType.notFound ||
        type == FileSystemEntityType.directory) {
      return dir;
    }
    return null;
  }

  bool enabled = false;

  Future<bool> available() async {
    final dir = await _root();
    enabled = dir != null;
    return dir != null && await dir.exists();
  }

  final _touch = <String>{}, _bad = <String>{};

  Future<ui.Image?> read(String key, int edge, bool Function() idle) async {
    if (!_name.hasMatch(key)) return null;
    final bytes = await _serial<Uint8List>(() async {
      final dir = await _root();
      if (dir == null) return null;
      final file = File('${dir.path}/$key.png');
      if (await FileSystemEntity.type(file.path, followLinks: false) !=
          FileSystemEntityType.file) {
        return null;
      }
      final size = await file.length();
      if (size < 33 || size > _fileLimit) {
        _bad.add(key);
        return null;
      }
      return file.readAsBytes();
    });
    if (bytes == null) {
      if (_bad.isNotEmpty && idle()) await maintain(idle);
      return null;
    }
    ui.Codec? codec;
    try {
      final data = ByteData.sublistView(bytes);
      final w = data.getUint32(16), h = data.getUint32(20);
      if (w == 0 ||
          h == 0 ||
          w > edge + 1 ||
          h > edge + 1 ||
          (w < edge && h < edge) ||
          !listEquals(bytes.sublist(0, 8), _signature)) {
        throw const FormatException();
      }
      codec = await ui.instantiateImageCodec(bytes);
      if (codec.frameCount != 1) throw const FormatException();
      final image = (await codec.getNextFrame()).image;
      _touch.add(key);
      return image;
    } catch (_) {
      _bad.add(key);
      if (idle()) await maintain(idle);
      return null;
    } finally {
      codec?.dispose();
    }
  }

  Future<void> maintain(bool Function() idle) async {
    if (!idle() || (_touch.isEmpty && _bad.isEmpty)) return;
    await _serial<void>(() async {
      final dir = await _root();
      if (dir == null) return;
      for (final key in {..._bad, ..._touch}) {
        final file = File('${dir.path}/$key.png');
        final type = await FileSystemEntity.type(file.path, followLinks: false);
        if (!idle()) return;
        if (type == FileSystemEntityType.file) {
          if (_bad.contains(key)) {
            await file.delete();
          } else {
            await file.setLastModified(DateTime.now());
          }
        }
        _bad.remove(key);
        _touch.remove(key);
      }
    });
  }

  Future<void> write(String key, Uint8List png, bool Function() idle) async {
    if (!idle() ||
        !_name.hasMatch(key) ||
        png.isEmpty ||
        png.length > _fileLimit) {
      return;
    }
    await _serial<void>(() async {
      final dir = await _root();
      if (dir == null || !idle()) return;
      await dir.create();
      final file = File('${dir.path}/$key.png');
      final tmp = File('${dir.path}/$key.tmp');
      // Other windows can have their own Dart engine. Hold a filesystem
      // lock until the temporary file has become part of the inventory.
      if (!idle()) return;
      final guard = File('${dir.path}/.lock');
      final type = await FileSystemEntity.type(guard.path, followLinks: false);
      if (!idle() ||
          (type != FileSystemEntityType.notFound &&
              type != FileSystemEntityType.file)) {
        return;
      }
      final lock = await guard.open(mode: FileMode.append);
      try {
        await lock.lock(FileLock.blockingExclusive);
        final files = <(File, FileStat)>[];
        var total = png.length;
        await for (final item in dir.list(followLinks: false)) {
          if (!idle()) return;
          if (item is! File || item.path.endsWith('/.lock')) continue;
          final stat = await item.stat();
          if (!idle()) return;
          if (item.path.endsWith('.tmp') ||
              stat.size > _fileLimit ||
              stat.size < 33) {
            await item.delete();
            continue;
          }
          total += stat.size;
          files.add((item, stat));
        }
        if (await FileSystemEntity.type(tmp.path, followLinks: false) !=
            FileSystemEntityType.notFound) {
          return;
        }
        files.sort((a, b) => a.$2.modified.compareTo(b.$2.modified));
        for (final (victim, stat) in files) {
          if (total <= limit) break;
          if (!idle()) return;
          await victim.delete();
          total -= stat.size;
        }
        if (!idle()) return;
        await tmp.writeAsBytes(png, flush: true);
        if (!idle()) return;
        await tmp.rename(file.path);
        _bad.remove(key);
      } finally {
        await lock.close();
      }
    });
  }
}
