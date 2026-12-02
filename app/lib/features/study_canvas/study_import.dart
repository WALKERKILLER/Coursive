part of 'study_canvas.dart';

Future<Uint8List?> _readClipboardImage() => Pasteboard.image;

String? _clipboardImageExtension(Uint8List bytes) {
  bool matches(List<int> signature, [int at = 0]) =>
      bytes.length >= at + signature.length &&
      listEquals(bytes.sublist(at, at + signature.length), signature);
  if (matches([137, 80, 78, 71, 13, 10, 26, 10])) return 'png';
  if (matches([255, 216, 255])) return 'jpg';
  if (matches(ascii.encode('GIF87a')) || matches(ascii.encode('GIF89a'))) return 'gif';
  if (matches(ascii.encode('RIFF')) && matches(ascii.encode('WEBP'), 8)) return 'webp';
  return null;
}

class _StudyImportFile {
  _StudyImportFile(this.name, this.length, this.openRead);
  factory _StudyImportFile.local(XFile file) =>
      _StudyImportFile(file.name, file.length, file.openRead);
  final String name;
  final Future<int> Function() length;
  final Stream<List<int>> Function() openRead;
}

Future<_StudyImportFile?> _clipboardFile(Future<Uint8List?> Function() read) async {
  Uint8List? bytes;
  try {
    bytes = await read();
  } on MissingPluginException {
    return null;
  }
  if (bytes == null || bytes.isEmpty) return null;
  if (bytes.length > 300 << 20) throw FormatException(l10n.studyFileTooLarge);
  var extension = _clipboardImageExtension(bytes);
  if (extension == null) {
    final codec = await ui.instantiateImageCodec(bytes);
    try {
      final frame = await codec.getNextFrame();
      try {
        final png = await frame.image.toByteData(format: ui.ImageByteFormat.png);
        if (png == null) throw FormatException(l10n.studyShelfUnsupported);
        bytes = png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes);
      } finally {
        frame.image.dispose();
      }
    } finally {
      codec.dispose();
    }
    extension = 'png';
  }
  final image = bytes;
  return _StudyImportFile('${l10n.commonImage}-${studyId()}.$extension',
      () async => image.length, () => Stream.value(image));
}
