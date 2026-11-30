import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/api.dart';

import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';

import '../../core/app_state.dart';
import '../../core/models.dart';
import '../../theme/tokens.dart';
import '../../widgets/states.dart';
import '../../core/study_reference.dart';
import '../../widgets/coursive_markdown.dart';
import '../../l10n/l10n.dart';

/// Markdown note editor with live preview. Saves through daemon, which writes
/// the note as a Markdown file with front matter and indexes it.
class NoteEditor extends StatefulWidget {
  const NoteEditor({
    super.key,
    this.note,
    this.courseId = '',
    this.lectureId = '',
    this.timestamp,
    this.onSaved,
    required this.onRef,
    this.onClose,
    this.edit = false,
  });
  final Note? note;
  final String courseId, lectureId;

  /// Returns the current playback time in ms, enabling "insert timestamp".
  final int Function()? timestamp;
  final ValueChanged<Note>? onSaved;

  /// The host opens references in its current reading or playback context.
  final ValueChanged<CoursiveRef> onRef;
  final VoidCallback? onClose;

  /// Open in writing mode even when the note has content.
  final bool edit;

  @override
  State<NoteEditor> createState() => _NoteEditorState();
}

class _NoteEditorState extends State<NoteEditor> {
  late final _title = TextEditingController(text: widget.note?.title ?? '');
  late final _body = TextEditingController(text: widget.note?.body ?? '');
  // Existing notes open in reading mode so timestamps are tappable.
  late bool _preview =
      !widget.edit && (widget.note?.body ?? '').trim().isNotEmpty;
  bool _saving = false;
  bool _dirty = false;
  late Note? _saved = widget.note;
  int _reloadVersion = 0;
  bool _refreshAfterSave = false;
  StreamSubscription? _updates;

  @override
  void initState() {
    super.initState();
    _updates = context.read<AppState>().events.listen((e) {
      if (e['type'] != 'notes_changed') return;
      if (_saving) {
        _refreshAfterSave = true;
      } else if (!_dirty && _saved != null) {
        unawaited(_reload());
      }
    });
  }

  Future<void> _reload() async {
    final version = ++_reloadVersion;
    try {
      final r = await context.read<AppState>().api.get(
        '/api/notes/${_saved!.id}',
      );
      if (!mounted || _dirty || version != _reloadVersion) return;
      final note = Note((r as Map).cast<String, dynamic>());
      _saved = note;
      if (_title.text != note.title) _title.text = note.title;
      if (_body.text != note.body) _body.text = note.body;
      setState(() {});
    } catch (_) {}
  }

  String get _lectureId => widget.lectureId.isNotEmpty
      ? widget.lectureId
      : widget.note?.lectureId ?? '';

  bool get _hasEdits =>
      _title.text != (_saved?.title ?? '') ||
      _body.text != (_saved?.body ?? '');

  void _mark() {
    final dirty = _hasEdits;
    if (_dirty != dirty) setState(() => _dirty = dirty);
  }

  @override
  void dispose() {
    _updates?.cancel();
    _title.dispose();
    _body.dispose();
    super.dispose();
  }

  void _insertTimestamp() {
    final ms = widget.timestamp!();
    final s = ms ~/ 1000;
    final h = s ~/ 3600, m = (s % 3600) ~/ 60, sec = s % 60;
    String two(int n) => n.toString().padLeft(2, '0');
    final tag = h > 0
        ? '[${two(h)}:${two(m)}:${two(sec)}] '
        : '[${two(m)}:${two(sec)}] ';
    final sel = _body.selection;
    final text = _body.text;
    final at = sel.isValid ? sel.start : text.length;
    final prefix = at > 0 && text[at - 1] != '\n' ? '\n' : '';
    final ins = '$prefix$tag';
    _body.value = TextEditingValue(
      text: text.replaceRange(at, sel.isValid ? sel.end : at, ins),
      selection: TextSelection.collapsed(offset: at + ins.length),
    );
    _mark();
  }

  Future<void> _save({bool asCopy = false}) async {
    if (_saving) return;
    final title = _title.text;
    final body = _body.text;
    final base = asCopy ? null : _saved;
    bool retryAsCopy = false;
    _reloadVersion++;
    setState(() => _saving = true);
    try {
      final r = await context.read<AppState>().api.put('/api/notes', {
        if (base != null) 'id': base.id,
        if (base != null) 'base_body': base.body,
        if (base != null) 'base_title': base.title,
        'course_id': widget.note?.courseId ?? widget.courseId,
        'lecture_id': widget.note?.lectureId ?? widget.lectureId,
        'title': title.trim().isEmpty ? l10n.noteUntitled : title.trim(),
        'body': body,
        'source': widget.note?.source.isNotEmpty == true
            ? widget.note!.source
            : 'user',
      });
      if (!mounted) return;
      final n = Note((r as Map).cast<String, dynamic>());
      _saved = n;
      if (_title.text == title && title != n.title) _title.text = n.title;
      if (_body.text == body && body != n.body) _body.text = n.body;
      setState(() => _dirty = _hasEdits);
      widget.onSaved?.call(n);
      if (mounted) showSnack(context, l10n.noteSaved);
    } catch (e) {
      if (e is ApiError && e.status == 409 && mounted) {
        final keep = await showDialog<bool>(
          context: context,
          builder: (c) => AlertDialog(
            title: const Text('笔记已在另一端更新'),
            content: const Text('本机文字仍保留在编辑器中，可以另存一份，避免覆盖另一端。'),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(c, false),
                child: const Text('继续编辑'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(c, true),
                child: const Text('另存为新笔记'),
              ),
            ],
          ),
        );
        retryAsCopy = keep == true;
      } else if (mounted) {
        showSnack(context, l10n.commonSaveFailed(e));
      }
    } finally {
      if (mounted) {
        setState(() => _saving = false);
        if (_refreshAfterSave && !_dirty && _saved != null) {
          unawaited(_reload());
        }
        _refreshAfterSave = false;
      }
    }
    if (retryAsCopy && mounted) await _save(asCopy: true);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            if (widget.onClose != null)
              IconButton(
                onPressed: widget.onClose,
                icon: const Icon(Icons.arrow_back_rounded),
                tooltip: l10n.commonBack,
              ),
            Expanded(
              child: TextField(
                controller: _title,
                onChanged: (_) => _mark(),
                style: tt.titleLarge,
                decoration: InputDecoration(
                  hintText: l10n.commonTitle,
                  border: InputBorder.none,
                  filled: false,
                  isDense: true,
                ),
              ),
            ),
            SegmentedButton<bool>(
              showSelectedIcon: false,
              segments: [
                ButtonSegment(
                  value: false,
                  icon: Icon(Icons.edit_outlined, size: 18),
                  tooltip: l10n.commonEdit,
                ),
                ButtonSegment(
                  value: true,
                  icon: Icon(Icons.visibility_outlined, size: 18),
                  tooltip: l10n.commonPreview,
                ),
              ],
              selected: {_preview},
              onSelectionChanged: (s) => setState(() => _preview = s.first),
            ),
          ],
        ),
        const SizedBox(height: Space.sm),
        Expanded(
          child: AnimatedSwitcher(
            duration: Motion.durationOf(context, Motion.medium1),
            child: _preview
                ? Container(
                    key: const ValueKey('p'),
                    padding: const EdgeInsets.all(Space.lg),
                    decoration: BoxDecoration(
                      color: cs.surfaceContainerLow,
                      borderRadius: BorderRadius.circular(Corners.lg),
                    ),
                    child: SingleChildScrollView(
                      child: CoursiveMarkdown(
                        _body.text.isEmpty ? l10n.noteEmptyPreview : _body.text,
                        style: tt.bodyMedium?.copyWith(height: 1.7),
                        lectureId: _lectureId,
                        baseDir: widget.note == null
                            ? ''
                            : p.posix.dirname(widget.note!.path),
                        onRef: widget.onRef,
                      ),
                    ),
                  )
                : TextField(
                    key: const ValueKey('e'),
                    controller: _body,
                    onChanged: (_) => _mark(),
                    maxLines: null,
                    expands: true,
                    textAlignVertical: TextAlignVertical.top,
                    style: tt.bodyMedium?.copyWith(height: 1.6),
                    decoration: InputDecoration(
                      hintText: l10n.noteEditorHint(
                        widget.timestamp != null
                            ? l10n.noteEditorHintTimestamp
                            : '',
                      ),
                      alignLabelWithHint: true,
                    ),
                  ),
          ),
        ),
        const SizedBox(height: Space.sm),
        Row(
          children: [
            if (widget.timestamp != null)
              TextButton.icon(
                onPressed: _insertTimestamp,
                icon: const Icon(Icons.more_time_rounded, size: 18),
                label: Text(l10n.noteInsertTime),
              ),
            const Spacer(),
            AnimatedOpacity(
              opacity: _dirty ? 1 : 0,
              duration: Motion.durationOf(context, Motion.short4),
              child: Text(
                l10n.noteUnsaved,
                style: tt.labelSmall?.copyWith(color: cs.onSurfaceVariant),
              ),
            ),
            const SizedBox(width: Space.sm),
            FilledButton.icon(
              onPressed: _saving || !_dirty && _saved != null ? null : _save,
              icon: _saving
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.check_rounded, size: 18),
              label: Text(l10n.commonSave),
            ),
          ],
        ),
      ],
    );
  }
}
