import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:provider/provider.dart';

import '../core/app_state.dart';

/// Tells the assistant what the user is looking at while this route is the
/// visible one (top of its navigator and in the selected shell tab), and
/// withdraws it once the route is covered, popped or in a hidden tab.
class ReportScreen extends StatefulWidget {
  const ReportScreen({super.key, required this.value, required this.child});
  final Map<String, String> value;
  final Widget child;

  @override
  State<ReportScreen> createState() => _ReportScreenState();
}

class _ReportScreenState extends State<ReportScreen> {
  ScreenContext? _screen;

  @override
  void initState() {
    super.initState();
    _screen = context.read<ScreenContext?>();
  }

  @override
  Widget build(BuildContext context) {
    final current = ModalRoute.of(context)?.isCurrent ?? true;
    final visible = TickerMode.valuesOf(context).enabled;
    final value = widget.value;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      current && visible
          ? _screen?.report(this, value)
          : _screen?.retract(this);
    });
    return widget.child;
  }

  @override
  void dispose() {
    final screen = _screen;
    // Route disposal runs while Flutter locks the widget tree.
    if (screen != null) scheduleMicrotask(() => screen.retract(this));
    super.dispose();
  }
}
