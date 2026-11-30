import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'study_document.dart';

/// Local recovery for a conflicting board. Writes and removal are ordered so
/// an older checkpoint cannot replace a later one or restore a cleared draft.
class StudyRecoveryDraft {
  StudyRecoveryDraft(this.key);

  final String key;
  Future<void> _writes = Future.value();
  ({StudyDocument document, int edit, Future<void> write})? _checkpoint;

  Future<String?> read() async {
    await _writes;
    return (await SharedPreferences.getInstance()).getString(key);
  }

  Future<void> checkpoint(StudyDocument document) {
    final edit = document.edit;
    final previous = _checkpoint;
    if (previous != null &&
        identical(previous.document, document) &&
        previous.edit == edit) {
      return previous.write;
    }
    final snapshot = jsonEncode(document.json(includeView: false));
    final write = _replace(snapshot)
        .catchError((Object error, StackTrace stack) {
          if (identical(_checkpoint?.document, document) &&
              _checkpoint?.edit == edit) {
            _checkpoint = null;
          }
          Error.throwWithStackTrace(error, stack);
        });
    _checkpoint = (document: document, edit: edit, write: write);
    return write;
  }

  Future<void> clear() {
    _checkpoint = null;
    return _replace(null);
  }

  Future<void> _replace(String? snapshot) {
    final write = _writes.then((_) async {
      final prefs = await SharedPreferences.getInstance();
      final ok = snapshot == null
          ? await prefs.remove(key)
          : await prefs.setString(key, snapshot);
      if (!ok) throw StateError('Local canvas draft update failed');
    });
    _writes = write.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return write;
  }
}
