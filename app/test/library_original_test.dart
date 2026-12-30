import 'dart:io';

import 'package:coursive/core/open_path.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  test('opens canvas assets and shared materials, and nothing outside them', () async {
    final root = Directory((await Directory.systemTemp.createTemp('library-')).resolveSymbolicLinksSync());
    addTearDown(() => root.delete(recursive: true));
    String write(String rel) {
      final file = File(p.join(root.path, rel))..createSync(recursive: true);
      return file.path;
    }

    const asset = 'spaces/a/canvases/b/study-assets/c/source.docx';
    const shared = 'spaces/a/materials/课件/slides.pptx';
    final assetFile = write(asset);
    final sharedFile = write(shared);
    final private = write('spaces/a/canvases/b/canvas.json');
    expect(await libraryOriginal(root.path, asset), assetFile);
    expect(await libraryOriginal(root.path, shared), sharedFile);
    expect(await libraryOriginal(root.path, 'spaces/a/canvases/b/canvas.json'), isNull);
    expect(await libraryOriginal(root.path, 'spaces/a/materials/../canvases/b/canvas.json'), isNull);
    expect(await libraryOriginal(root.path, '/etc/hosts'), isNull);

    if (Platform.isWindows) return;
    Link(p.join(root.path, 'spaces/a/materials/link.pptx')).createSync(private);
    expect(await libraryOriginal(root.path, 'spaces/a/materials/link.pptx'), isNull);
  });
}
