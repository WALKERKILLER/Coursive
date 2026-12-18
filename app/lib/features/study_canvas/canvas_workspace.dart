import '../../widgets/states.dart';

import 'dart:async';

import 'package:flutter/material.dart' hide DrawerController;

import 'study_brush_ui.dart';
import 'study_canvas.dart';
import 'study_canvas_camera.dart';
import 'study_canvas_conversations.dart';
import 'study_canvas_editing.dart';
import 'study_canvas_input.dart';
import 'study_canvas_scene.dart';
import 'study_canvas_storage.dart';
import 'study_desk.dart';
import 'study_document.dart';
import 'study_document_time.dart';
import 'study_evidence.dart';
import 'study_import.dart';
import 'study_material_reader.dart';
import 'study_toolbar_ui.dart';

/// Only the Flutter lifecycle boundary depends on a mounted widget.
abstract interface class CanvasMount implements TickerProvider {
  StudyCanvas get widget;
  BuildContext get context;
  bool get mounted;
  void update(VoidCallback action);
  void toast(String message, {ToastKind kind});
  Future<bool> flush({bool commitEditor, bool allowLocalRecovery});
}

/// One instance per open canvas. Each controller owns its own interaction
/// state. Retained overlays share this scope, never the Flutter State.
class CanvasWorkspace {
  CanvasWorkspace(this.mount) : context = mount.context;
  final CanvasMount mount;
  StudyCanvas get widget => mount.widget;
  final BuildContext context;
  bool get mounted => mount.mounted;
  StudyChrome get chrome => StudyChrome.of(context);
  DocumentModel? get document => edits.document;
  void update(VoidCallback action) => mount.update(action);
  void toast(String message, {ToastKind kind = ToastKind.info}) => mount.toast(message, kind: kind);
  late final repository = DocumentRepository(this);
  late final viewport = ViewportController(this);
  late final input = InkInputController(this);
  late final edits = EditingController(this);
  late final scene = SceneRenderer(this);
  late final tools = DrawingTools(this);
  late final reader = MaterialReaderController(this);
  late final drawer = DrawerController(this);
  late final media = MediaController(this);
  late final bars = CanvasChrome(this);
  late final transfer = ImportExportService(this);
  late final desk = DeskController(this);
  late final evidence = EvidenceController(this);
}

abstract class CanvasComponent {
  CanvasComponent(this.canvasScope);
  final CanvasWorkspace canvasScope;
  DocumentModel? get document => canvasScope.document;
  StudyCanvas get widget => canvasScope.widget;
  BuildContext get context => canvasScope.context;
  StudyChrome get chrome => canvasScope.chrome;
  bool get mounted => canvasScope.mounted;
  void update(VoidCallback action) => canvasScope.update(action);
  void toast(String message, {ToastKind kind = ToastKind.info}) => canvasScope.toast(message, kind: kind);
}
