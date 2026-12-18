import 'package:flutter/material.dart';
import 'package:val_latex_flutter/val_latex_flutter.dart';

import '../../../l10n/l10n.dart';
import '../../../theme/tokens.dart';
import '../fabric_context.dart';
import '../math_eval.dart';
import 'plot.dart';

class FabricMath extends StatelessWidget {
  const FabricMath(this.tex, {super.key});
  final String tex;
  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    scrollDirection: Axis.horizontal,
    child: Math.tex(
      tex,
      parseOptions: const ParseOptions(strict: Strict.ignore, streaming: true),
      textStyle: Theme.of(context).textTheme.titleMedium,
      onError: (_, _) => Text(tex),
    ),
  );
}

final _parameter = RegExp(
  r'^(\S+)\s*\(\s*([-+.\deE]+?)\s*\.\.\s*([-+.\deE]+)\s*,\s*([-+.\deE]+)\s*\)\s*(.*)$',
);

class _Parameter {
  _Parameter(this.id, this.label, this.initial, this.low, this.high, this.step);
  final String id, label;
  final double initial, low, high, step;
  static _Parameter? parse(String key, String text) {
    final id = key.substring(6);
    if (!RegExp(r'^[a-z][a-z0-9_]{0,23}$').hasMatch(id) ||
        {'pi', 'e'}.contains(id)) {
      return null;
    }
    final match = _parameter.firstMatch(text);
    if (match == null) return null;
    final [initial, low, high, step] = [
      for (var i = 1; i <= 4; i++) double.tryParse(match[i]!) ?? double.nan,
    ];
    if (![initial, low, high, step, high - low].every((v) => v.isFinite) ||
        high <= low ||
        initial < low ||
        initial > high ||
        step <= 0 ||
        step > high - low ||
        (high - low) / step > 100000) {
      return null;
    }
    return _Parameter(id, match[5]!, initial, low, high, step);
  }
}

class FabricFormula extends StatefulWidget {
  const FabricFormula(this.view, {super.key});
  final FabricBinding view;
  @override
  State<FabricFormula> createState() => _FormulaState();
}

class _FormulaState extends State<FabricFormula> {
  final _params = <_Parameter>[];
  final _expressions = <MathExpression>[];
  final _invalid = <String>[];
  final _values = <String, double>{};
  int reset = 0;

  @override
  void initState() {
    super.initState();
    _compile();
  }

  @override
  void didUpdateWidget(FabricFormula oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.view.block.source != oldWidget.view.block.source) {
      _compile();
    } else {
      _restore();
    }
  }

  void _restore() {
    final state = widget.view.state;
    for (final p in _params) {
      final value = double.tryParse(state['p_${p.id}'] ?? '');
      _values[p.id] = value != null && value >= p.low && value <= p.high
          ? value
          : p.initial;
    }
  }

  void _compile() {
    _params.clear();
    _values.clear();
    _invalid.clear();
    _expressions.clear();
    final b = widget.view.block;
    for (final (key, text) in b.fields) {
      if (!key.startsWith('param ')) continue;
      final p = _Parameter.parse(key, text);
      if (p == null ||
          b.kind == 'plot' && p.id == 'x' ||
          _params.any((v) => v.id == p.id)) {
        _invalid.add('$key: $text');
      } else {
        _params.add(p);
      }
    }
    _restore();
    final names = {..._values.keys, if (b.kind == 'plot') 'x'};
    for (final expr in b.values('expr')) {
      try {
        _expressions.add(MathExpression.compile(expr, variables: names));
      } on FormatException {
        _invalid.add(expr);
      }
    }
  }

  void _change(_Parameter p, double v) {
    _values[p.id] = v;
    widget.view.set('p_${p.id}', v.toString());
  }

  @override
  Widget build(BuildContext context) {
    final view = widget.view, b = view.block;
    final plot = b.kind == 'plot';
    final theme = Theme.of(context);
    final visual = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (b.value('tex').isNotEmpty)
          FabricMath(b.value('tex'))
        else if (!plot)
          for (final expr in b.values('expr')) FabricMath(expr),
        if (plot && _expressions.isNotEmpty)
          FabricPlot(
            key: ValueKey(reset),
            expressions: _expressions,
            values: Map.of(_values),
            domain: b.value('x'),
            marks: b.values('mark').toList(),
          ),
        if (plot)
          for (final expr in b.values('expr'))
            Text(expr, style: theme.textTheme.bodySmall),
        if (!plot)
          for (final expr in _expressions)
            Text(
              '= ${formatScalar(expr.evaluate(_values))}',
              style: theme.textTheme.titleMedium,
            ),
        for (final s in _invalid) Text(s, style: theme.textTheme.bodySmall),
        for (final s in b.items) view.markdown(s),
      ],
    );
    final controls = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final p in _params) ...[
          Text('${p.id} = ${formatScalar(_values[p.id])}   ${p.label}'),
          Slider(
            min: p.low,
            max: p.high,
            value: _values[p.id]!,
            label: formatScalar(_values[p.id]),
            divisions: ((p.high - p.low) / p.step).ceil().clamp(1, 1000),
            onChanged: (v) => _change(
              p,
              (p.low + ((v - p.low) / p.step).round() * p.step).clamp(
                p.low,
                p.high,
              ),
            ),
          ),
        ],
        if (_params.isNotEmpty || plot)
          Align(
            alignment: AlignmentDirectional.centerEnd,
            child: TextButton.icon(
              onPressed: () {
                for (final p in _params) {
                  _change(p, p.initial);
                }
                setState(() => reset++);
              },
              icon: const Icon(Icons.refresh),
              label: Text(l10n.fabricReset),
            ),
          ),
        if (b.value('note').isNotEmpty) view.markdown(b.value('note')),
      ],
    );
    return LayoutBuilder(
      builder: (_, size) {
        if (view.host.surface == UiFabricSurface.reader &&
            size.maxWidth >= 600) {
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(flex: 3, child: visual),
              const SizedBox(width: Space.md),
              Expanded(flex: 2, child: controls),
            ],
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [visual, controls],
        );
      },
    );
  }
}
