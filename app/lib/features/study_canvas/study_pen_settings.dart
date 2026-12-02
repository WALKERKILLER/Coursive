import 'study_brush.dart';

enum StudyTool { pan, select, pen, highlighter, eraser, region }

class StudyPenPalette {
  StudyTool tool = StudyTool.select;
  int color = 0xff25344a;
  double penWidth = 3;
  final normalWidths = <double>[1, 3, 6];
  final highlightWidths = <double>[12, 22, 32];
  List<double> get widthSlots =>
      brush.family == 'highlighter' ? highlightWidths : normalWidths;
  StudyBrush brush = const StudyBrush();
  double eraserSize = 18;
  int presetIndex = 0;
  List<StudyPenPreset> presets;
  String eraserMode = 'partial';
  double pressureThreshold = .8;
  bool pressureEraser = true;
  bool predictionEnabled = true;
  bool penButtons = true;
  StudyTool get brushTool =>
      brush.family == 'highlighter' ? StudyTool.highlighter : StudyTool.pen;
  bool get isInk => tool == StudyTool.pen || tool == StudyTool.highlighter;
  bool get usesDrawingSurface =>
      isInk || tool == StudyTool.eraser || tool == StudyTool.region;

  StudyPenPalette(Map<String, String> names)
    : presets = StudyPenPreset.defaults(names);

  void selectPreset(int index) {
    final preset = presets[index];
    presetIndex = index;
    color = preset.color;
    penWidth = preset.width;
    brush = preset.brush;
    tool = brushTool;
  }
}
