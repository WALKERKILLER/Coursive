import 'dart:async';
import 'dart:ui';

import 'package:flutter/foundation.dart';

class StudyCanvasContacts {
  /// Where a finger rests on a card while the hold to move it runs.
  final holdCue = ValueNotifier<Offset?>(null);
  Timer? cardHoldTimer;
  Offset? cardHoldOrigin;
  final readingContacts = <int>{};
  final blockedTouches = <int>{};
  final videoSurfacePointers = <int>{};
  final videoControlPointers = <int>{};
  final pointers = <int, Offset>{};
  final touchPointers = <int>{};
  final stylusPointers = <int>{};
  Offset? start;
  Offset? last;
  Offset? panCamera;
  bool pdfPinching = false;
  bool trackpadReading = false;
  double? pinchDistance;
  double? pinchZoom;
  Offset? pinchWorld;
  void cancelCardHold() {
    cardHoldTimer?.cancel();
    cardHoldTimer = null;
    cardHoldOrigin = null;
    holdCue.value = null;
  }

  bool get touchBlocked => stylusPointers.isNotEmpty;

  void claimStylus() {
    blockedTouches.addAll(touchPointers);
    for (final pointer in touchPointers) {
      pointers.remove(pointer);
    }
    touchPointers.clear();
    readingContacts.clear();
  }

  void dispose() {
    cancelCardHold();
    holdCue.dispose();
  }
}
