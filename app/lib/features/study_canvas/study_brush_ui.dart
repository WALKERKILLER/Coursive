part of 'study_canvas.dart';

Map<String, String> get _brushNames => {
  'ballpoint': l10n.studyBallpointPen,
  'fountain': l10n.studyFountainPen,
  'pencil': l10n.studyPencil,
  'brush': l10n.studySoftBrush,
  'highlighter': l10n.studyHighlighter,
};
const _penPalette = [
  0xff26354a,
  0xff000000,
  0xff566473,
  0xff9aa4b0,
  0xffe65365,
  0xffb72c45,
  0xffea7b3c,
  0xffffb449,
  0xffffd34f,
  0xffe4e99a,
  0xffb1d75c,
  0xff3ba97e,
  0xff2d8986,
  0xff43c9d7,
  0xff2382ce,
  0xff3c5bb3,
  0xff6254d7,
  0xff9a68ce,
  0xffc964b3,
  0xfff2a7ca,
  0xffb38e72,
  0xff7d5f4c,
  0xffffffff,
  0xffcbd4e4,
];

extension _StudyBrushUI on StudyCanvasState {
  Future<void> _loadBrushSettings() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!mounted) return;
      final kinds = prefs.getStringList('study.selection.kinds');
      if (kinds != null) {
        _selected.kinds
          ..clear()
          ..addAll(
            StudySelectionKind.values.where((k) => kinds.contains(k.name)),
          );
      }
      final raw = prefs.getString('study.brush-presets.v1');
      if (!mounted || raw == null || raw.length > 32000) return;
      final data = jsonDecode(raw) as Map;
      final values = [
        for (final p in (data['presets'] as List).take(20))
          StudyPenPreset.fromJson(p as Map),
      ];
      if (values.isEmpty) return;
      for (final pen in values) {
        if (_brushNames.values.contains(pen.name)) {
          pen.name = _brushNames[pen.brush.family]!;
        }
      }
      _update(() {
        void restoreWidths(String key, List<double> slots, double maximum) {
          final widths = data[key];
          if (widths is List && widths.length == slots.length) {
            for (var i = 0; i < slots.length; i++) {
              final value = widths[i];
              if (value is num && value.isFinite) {
                slots[i] = value.toDouble().clamp(.2, maximum);
              }
            }
          }
        }

        restoreWidths('quick_widths', _palette.normalWidths, 20);
        restoreWidths('highlight_widths', _palette.highlightWidths, 80);
        _palette.presets = values;
        _palette.selectPreset(
          ((data['selected'] as num? ?? 0).toInt()).clamp(0, values.length - 1),
          startDrawing: false,
        );
        _palette.eraserSize = ((data['eraser_size'] as num? ?? 18).toDouble())
            .clamp(3, 100);
        _palette.pressureEraser = data['pressure_eraser'] != false;
        _palette.predictionEnabled = data['prediction'] != false;
        _palette.penButtons = data['pen_buttons'] != false;
        _palette.pressureThreshold =
            ((data['pressure_threshold'] as num? ?? .8).toDouble()).clamp(
              .55,
              .98,
            );
        _palette.eraserMode =
            const {'partial', 'stroke', 'lasso'}.contains(data['eraser_mode'])
            ? '${data['eraser_mode']}'
            : 'partial';
      });
      unawaited(_configureStylus());
    } catch (_) {
      /* Invalid optional preferences do not prevent opening the canvas. */
    }
  }

  Future<void> _saveBrushSettings() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        'study.brush-presets.v1',
        jsonEncode({
          'presets': _palette.presets.map((p) => p.json()).toList(),
          'selected': _palette.presetIndex,
          'quick_widths': _palette.normalWidths,
          'highlight_widths': _palette.highlightWidths,
          'eraser_size': _palette.eraserSize,
          'eraser_mode': _palette.eraserMode,
          'pressure_eraser': _palette.pressureEraser,
          'prediction': _palette.predictionEnabled,
          'pen_buttons': _palette.penButtons,
          'pressure_threshold': _palette.pressureThreshold,
        }),
      );
    } catch (_) {
      if (mounted) _toast(l10n.studyPenPreferencesUnsaved);
    }
  }

  void _pickPen(int index, {int? color, double? width}) {
    _update(() {
      if (_selected.wholeCardSelected) {
        _selected.cardIds.clear();
        _selected.detail.clear();
        _selected.bounds = null;
        _selected.region = null;
        _scene.value++;
      }
      _selected.ready = false;
      _eraser.cursor = null;
      _cursor.value++;
      _palette.selectPreset(index);
      if (color != null) _palette.current.color = color;
      if (width != null) _palette.current.width = width;
    });
    unawaited(_saveBrushSettings());
  }

  void _chooseTool(StudyTool tool) {
    if (_edges.editing != null) _dismissConnection();
    if (_edges.press != null && tool != _palette.tool) {
      _edges.press = null;
      _clearCardLink();
    }
    if (_palette.tool == tool &&
        (tool == StudyTool.pen ||
            tool == StudyTool.highlighter ||
            tool == StudyTool.eraser)) {
      if (_palette.isInk && _selected.wholeCardSelected) {
        _pickPen(_palette.presetIndex);
        return;
      }
      _penSettings(eraser: tool == StudyTool.eraser);
      return;
    }
    _eraser.cursor = null;
    if (_selected.ready && tool == StudyTool.select) {
      // Keep the entity IDs for the grips. The crop belonged to the lasso.
      _selected.region = null;
      _selected.polygon = [];
      _selected.detail.objectId = null;
      _selected.detail.region = null;
      _selected.bounds = _boundsOfSelection();
      _composer.open = false;
      _composer.snapshot = null;
    }
    _selected.ready = false;
    _cursor.value++;
    if (tool == StudyTool.pen || tool == StudyTool.highlighter) {
      final index = _palette.presets.indexWhere(
        (p) =>
            (p.brush.family == 'highlighter') ==
            (tool == StudyTool.highlighter),
      );
      if (index >= 0) {
        _pickPen(index);
        return;
      }
    }
    _update(() => _palette.tool = tool);
  }

  _PenControls _penControls(StateSetter refresh, {bool compact = false}) =>
      _PenControls(_palette, compact, (action) {
        _update(action);
        refresh(() {});
        unawaited(_saveBrushSettings());
      });

  Future<void> _advancedPenSettings({bool eraser = false, int tab = 0}) =>
      showDialog<void>(
        context: context,
        barrierColor: Colors.black.withValues(alpha: .08),
        builder: (_) => _PenBox(
          placement: _chromeLayout.penPlacement,
          initialTab: eraser ? 3 : tab,
          controls: _penControls,
        ),
      );
}

class _PenBox extends StatefulWidget {
  const _PenBox({
    required this.placement,
    required this.initialTab,
    required this.controls,
  });
  final StudyDockPlacement placement;
  final int initialTab;
  final _PenControls Function(StateSetter) controls;
  @override
  State<_PenBox> createState() => _PenBoxState();
}

class _PenBoxState extends State<_PenBox> {
  late final controls = widget.controls(setState);
  StudyPenPalette get palette => controls.palette;
  StudyPenPreset get pen => palette.current;
  String get hexColor =>
      (pen.color & 0xffffff).toRadixString(16).padLeft(6, '0').toUpperCase();
  late final hex = TextEditingController(text: hexColor);

  @override
  void dispose() {
    hex.dispose();
    super.dispose();
  }

  Widget _brushChoices() => Wrap(
    spacing: 8,
    runSpacing: 8,
    children: [
      for (final entry in _brushNames.entries)
        ChoiceChip(
          selected: pen.brush.family == entry.key,
          label: Text(entry.value),
          onSelected: (_) => controls.change(() {
            pen.brush = pen.brush.copyWith(
              family: entry.key,
              opacity: entry.key == 'highlighter' ? .35 : 1,
            );
            palette.tool = palette.brushTool;
            if (_brushNames.values.contains(pen.name)) pen.name = entry.value;
          }),
        ),
    ],
  );

  Widget _colors() => Wrap(
    spacing: 12,
    runSpacing: 12,
    children: [
      for (final color in _penPalette)
        InkWell(
          onTap: () => controls.change(() {
            pen.color = color;
            hex.text = hexColor;
          }),
          child: _PenSwatch(color: color, selected: pen.color == color),
        ),
    ],
  );

  Widget _tab(List<Widget> children) => SingleChildScrollView(
    padding: const EdgeInsets.all(24),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: children,
    ),
  );

  @override
  Widget build(BuildContext context) {
    final screen = MediaQuery.sizeOf(context), edge = widget.placement.edge;
    final hint = TextStyle(
      fontSize: 12,
      color: Theme.of(context).colorScheme.onSurfaceVariant,
    );
    return Dialog(
      alignment: widget.placement.alignment,
      insetPadding: EdgeInsets.fromLTRB(
        edge == StudyDockEdge.left ? 76 : 12,
        edge == StudyDockEdge.top ? 76 : 24,
        edge == StudyDockEdge.right ? 76 : 12,
        edge == StudyDockEdge.bottom ? 76 : 24,
      ),
      child: SizedBox(
        width: math.min(400, screen.width - 100),
        height: math.min(620, screen.height - 48),
        child: DefaultTabController(
          length: 4,
          initialIndex: widget.initialTab,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: Row(
                  children: [
                    Text(
                      l10n.studyPenBox,
                      style: const TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const Spacer(),
                    TextButton.icon(
                      onPressed: controls.savePreset,
                      icon: const Icon(Icons.add, size: 16),
                      label: Text(
                        l10n.studyFavoritePenCount(palette.presets.length),
                      ),
                    ),
                    IconButton(
                      tooltip: l10n.studyDeletePenPreset,
                      icon: const Icon(Icons.delete_outline, size: 19),
                      onPressed: palette.presets.length <= 1
                          ? null
                          : () => controls.change(() {
                              palette.removeCurrent();
                              hex.text = hexColor;
                            }),
                    ),
                  ],
                ),
              ),
              TabBar(
                tabs: [
                  Tab(text: l10n.studyBrushTab),
                  Tab(text: l10n.commonColor),
                  Tab(text: l10n.studyWidthTab),
                  Tab(text: l10n.studyEraserTab),
                ],
              ),
              controls.preview(context),
              Expanded(
                child: TabBarView(
                  children: [
                    _tab([
                      _brushChoices(),
                      const SizedBox(height: 20),
                      controls.shapeAssist,
                      ...controls.brushResponse,
                      if (pen.brush.family == 'highlighter')
                        SegmentedButton<bool>(
                          segments: [
                            ButtonSegment(
                              value: false,
                              label: Text(l10n.studyRoundNib),
                            ),
                            ButtonSegment(
                              value: true,
                              label: Text(l10n.studyFlatNib),
                            ),
                          ],
                          selected: {pen.brush.squareTip},
                          onSelectionChanged: (choice) => controls.change(
                            () => pen.brush = pen.brush.copyWith(
                              squareTip: choice.first,
                            ),
                          ),
                        ),
                      const SizedBox(height: 12),
                      Text(l10n.studyBrushResponseHint, style: hint),
                    ]),
                    _tab([
                      _colors(),
                      const SizedBox(height: 24),
                      TextField(
                        controller: hex,
                        maxLength: 6,
                        decoration: InputDecoration(
                          prefixText: '#',
                          labelText: l10n.studyHexColor,
                        ),
                        onChanged: (value) {
                          if (RegExp(r'^[0-9a-fA-F]{6}$').hasMatch(value)) {
                            controls.change(
                              () => pen.color =
                                  0xff000000 | int.parse(value, radix: 16),
                            );
                          }
                        },
                      ),
                    ]),
                    _tab([
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (final width in const [1, 2, 3, 5, 8, 12, 20, 32])
                            ChoiceChip(
                              selected: (pen.width - width).abs() < .05,
                              label: Text('$width'),
                              onSelected: (_) => controls.change(
                                () => pen.width = width.toDouble(),
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 24),
                      controls.width,
                      Text(l10n.studyPenWidthHint, style: hint),
                    ]),
                    _tab([
                      ...controls.eraserSettings,
                      Text(l10n.studyEraserModesHint, style: hint),
                    ]),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PenSwatch extends StatelessWidget {
  const _PenSwatch({
    required this.color,
    required this.selected,
    this.compact = false,
  });
  final int color;
  final bool selected, compact;
  @override
  Widget build(BuildContext context) {
    final ink = Color(color), chrome = StudyChrome.of(context);
    final size = compact ? 16.0 : 38.0;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: ink,
        shape: compact ? BoxShape.rectangle : BoxShape.circle,
        borderRadius: compact ? BorderRadius.circular(4) : null,
        border: Border.all(
          color: compact && color != 0xffffffff
              ? Colors.transparent
              : selected && !compact
              ? chrome.accent
              : chrome.line,
          width: selected && !compact ? 3 : 1,
        ),
      ),
      child: selected
          ? Icon(
              Icons.check,
              size: compact ? 13 : 18,
              color: ink.computeLuminance() > (compact ? .55 : .5)
                  ? Colors.black
                  : Colors.white,
            )
          : null,
    );
  }
}

class _PenControls {
  const _PenControls(this.palette, this.compact, this.change);

  final StudyPenPalette palette;
  final bool compact;
  final StateSetter change;

  Widget preview(BuildContext context) {
    final pen = palette.current;
    final label = Text(
      l10n.studyLiveInkPreview,
      style: TextStyle(
        fontSize: compact ? 12 : 10,
        color: compact
            ? StudyChrome.of(context).ink
            : Theme.of(context).colorScheme.onSurfaceVariant,
      ),
    );
    final paper = SizedBox(
      width: double.infinity,
      height: compact ? 42 : 100,
      child: CustomPaint(
        painter: _BrushPreview(pen.color, pen.width, pen.brush),
        child: compact
            ? null
            : Align(
                alignment: Alignment.bottomRight,
                child: Padding(padding: const EdgeInsets.all(8), child: label),
              ),
      ),
    );
    return compact
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [label, paper],
          )
        : paper;
  }

  VoidCallback? get savePreset {
    if (palette.presets.length >= 20) return null;
    return () => change(() {
      final preset = StudyPenPreset(
        '${_brushNames[palette.current.brush.family]} ${palette.presets.length + 1}',
        palette.current.color,
        palette.current.width,
        palette.current.brush,
        shapeAssist: palette.current.shapeAssist,
      );
      palette.presets.add(preset);
      palette.presetIndex = palette.presets.length - 1;
    });
  }

  Widget _slider(
    String label,
    double value,
    double min,
    double max,
    ValueChanged<double> set, {
    int digits = 2,
  }) {
    final display = value.toStringAsFixed(digits);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(child: Text(label)),
            Text(display),
          ],
        ),
        Semantics(
          label: label,
          child: Slider(
            value: value.clamp(min, max),
            min: min,
            max: max,
            semanticFormatterCallback: (number) =>
                number.toStringAsFixed(digits),
            onChanged: (number) => change(() => set(number)),
          ),
        ),
      ],
    );
  }

  Widget get width => _slider(
    l10n.studyBrushWidth,
    palette.current.width,
    .2,
    compact && palette.current.brush.family != 'highlighter' ? 20 : 80,
    (v) => palette.current.width = v,
    digits: 1,
  );

  List<Widget> get brushResponse {
    final brush = palette.current.brush;
    return [
      if (!compact ||
          (brush.family != 'ballpoint' && brush.family != 'highlighter'))
        _slider(
          l10n.studyBrushPressure,
          brush.pressure,
          0,
          1,
          (v) => palette.current.brush = palette.current.brush.copyWith(
            pressure: v,
          ),
        ),
      if (!compact || brush.family == 'highlighter' || brush.family == 'pencil')
        _slider(
          l10n.studyBrushOpacity,
          brush.opacity,
          .05,
          1,
          (v) => palette.current.brush = palette.current.brush.copyWith(
            opacity: v,
          ),
        ),
      _slider(
        l10n.studyBrushSmoothing,
        brush.smoothing,
        0,
        1,
        (v) => palette.current.brush = palette.current.brush.copyWith(
          smoothing: v,
        ),
      ),
    ];
  }

  Widget get shapeAssist => SwitchListTile(
    key: const ValueKey('study-shape-assist'),
    contentPadding: EdgeInsets.zero,
    title: Text(l10n.studyShapeAssist),
    subtitle: Text(
      compact ? l10n.studyShapeAssistQuickHint : l10n.studyShapeAssistHoldHint,
    ),
    value: palette.current.shapeAssist,
    onChanged: (v) => change(() => palette.current.shapeAssist = v),
  );

  List<Widget> get eraserSettings => [
    Wrap(
      spacing: 6,
      children: [
        for (final mode in {
          'partial': l10n.studyErasePartial,
          'stroke': l10n.studyEraseStroke,
          'lasso': l10n.studyEraseLasso,
        }.entries)
          ChoiceChip(
            label: Text(mode.value),
            selected: palette.eraserMode == mode.key,
            onSelected: (_) => change(() {
              palette.eraserMode = mode.key;
              palette.tool = StudyTool.eraser;
            }),
          ),
      ],
    ),
    const SizedBox(height: 16),
    _slider(
      l10n.studyEraserRadius,
      palette.eraserSize,
      3,
      100,
      (v) => palette.eraserSize = v,
    ),
    SwitchListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(l10n.studyPressureEraser),
      subtitle: compact ? null : Text(l10n.studyPressureEraserHint),
      value: palette.pressureEraser,
      onChanged: (v) => change(() => palette.pressureEraser = v),
    ),
    if (!compact && palette.pressureEraser)
      _slider(
        l10n.studyEraserThreshold,
        palette.pressureThreshold,
        .55,
        .98,
        (v) => palette.pressureThreshold = v,
      ),
  ];
}

class _BrushPreview extends CustomPainter {
  _BrushPreview(this.color, this.width, this.brush);
  final int color;
  final double width;
  final StudyBrush brush;
  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    final paper =
        Color(color).computeLuminance() > .88 && brush.family != 'highlighter'
        ? const Color(0xff404348)
        : Colors.white;
    canvas.drawRect(Offset.zero & size, Paint()..color = paper);
    final points = [
      for (var i = 0; i < 100; i++)
        InkPoint(
          Offset(
            24 + (size.width - 48) * i / 99,
            size.height / 2 +
                math.sin(i / 99 * math.pi * 3) * math.min(18, size.height * .3),
          ),
          .1 + .9 * math.sin(i / 99 * math.pi),
        ),
    ];
    paintInk(
      canvas,
      points,
      color,
      width,
      brush.family == 'highlighter' ? 'highlighter' : 'pen',
      brush: brush,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_BrushPreview old) =>
      old.color != color || old.width != width || old.brush != brush;
}
