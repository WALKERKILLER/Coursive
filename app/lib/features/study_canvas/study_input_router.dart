import 'dart:ui';

/// The header is 36 layout pixels tall. Preserve a usable strip when zoomed
/// out, without stealing the body of a thumbnail or a magnified reader.
bool studyHeaderHit(double localY, double height, double scale) =>
    localY >= 0 &&
    localY * scale <
        (36 * scale).clamp(24.0, 48.0).clamp(0.0, height * scale * .48);

enum StudyContactOwner { paper, ink, reading, card, camera, selection }

/// Ownership is resolved once at contact-down. A second touch may explicitly
/// promote navigation to the camera; content never acquires card movement.
StudyContactOwner studyContactOwner({
  required PointerDeviceKind kind,
  required bool header,
  required bool paper,
  required bool reading,
  required bool inkTool,
  required bool lasso,
  bool pan = false,
  bool selectionHandle = false,
}) {
  final pen =
      kind == PointerDeviceKind.stylus ||
      kind == PointerDeviceKind.invertedStylus;
  if (lasso && (pen || kind == PointerDeviceKind.mouse || selectionHandle))
    return StudyContactOwner.selection;
  if (pen) return paper ? StudyContactOwner.paper : StudyContactOwner.ink;
  if (pan) return StudyContactOwner.camera;
  if (header) return StudyContactOwner.card;
  if (kind == PointerDeviceKind.mouse && inkTool)
    return paper ? StudyContactOwner.paper : StudyContactOwner.ink;
  if (reading) return StudyContactOwner.reading;
  return StudyContactOwner.camera;
}
