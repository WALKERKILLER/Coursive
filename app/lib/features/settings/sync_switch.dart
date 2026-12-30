import '../../core/api.dart';

/// Changes what the library syncs with and follows the check to its end.
/// Returns null once [active] turns false or the learner keeps the library
/// that [confirm] would set aside.
Future<Map<String, dynamic>?> switchSync(
  ApiCall call,
  Map<String, Object?> settings, {
  required bool Function() active,
  required Future<bool> Function(String message) confirm,
  void Function(int? generation)? checking,

  /// Try again while the other device still prepares its library.
  bool patient = false,
}) async {
  var request = settings;
  while (true) {
    Map<String, dynamic> read(Object? v) => (v as Map).cast<String, dynamic>();
    var status = read(await call('PUT', '/api/sync', {...request, 'switch': true}));
    Map<String, dynamic> transition() => (status['switching'] as Map? ?? const {}).cast<String, dynamic>();
    final generation = transition()['generation'];
    if (generation is int) checking?.call(generation);
    while (active() && transition()['generation'] == generation && transition()['state'] == 'checking') {
      await Future<void>.delayed(const Duration(milliseconds: 150));
      if (!active()) return null;
      status = read(await call('GET', '/api/sync'));
    }
    final result = transition();
    if (!active() || result['generation'] != generation || result['state'] == 'cancelled') return null;
    if (result['state'] == 'confirm_join' && request['adopt'] != true) {
      if (!await confirm('${result['error']}') || !active()) return null;
      checking?.call(null);
      request = {...request, 'adopt': true, 'confirm_generation': generation};
      continue;
    }
    if (patient && result['state'] == 'waiting') {
      await Future<void>.delayed(const Duration(seconds: 1));
      if (!active()) return null;
      request = settings;
      continue;
    }
    if (result['error'] != null) throw StateError('${result['error']}');
    return status;
  }
}
