part of 'study_canvas.dart';

String _blockRevision(StudyCard card) => jsonEncode([
  card.type,
  card.generation,
  card.commitId,
  card.blocks.map((b) => b.json()).toList(),
]);

// Escape delimiters within individual values so editing a different cell never
// splits a historical multiline cell or changes its literal backslashes.
String _fieldText(String value) => value.replaceAllMapped(
  RegExp(r'[\\\n\r\t]'),
  (m) => switch (m[0]) {
    '\n' => r'\n',
    '\t' => r'\t',
    '\r' => r'\r',
    _ => r'\\',
  },
);
String _readField(String value) => value.replaceAllMapped(
  RegExp(r'\\([nrt\\])'),
  (m) => switch (m[1]) {
    'n' => '\n',
    't' => '\t',
    'r' => '\r',
    _ => '\\',
  },
);

class _StructuredNoteReader extends StatefulWidget {
  const _StructuredNoteReader({
    required this.card,
    required this.title,
    required this.body,
    required this.aside,
    required this.close,
    required this.closeAside,
    required this.editable,
    required this.save,
  });
  final StudyCard card;
  final String title;
  final Widget body;
  final Widget? aside;
  final VoidCallback close, closeAside;
  final bool editable;
  final bool Function(String, List<StudyBlock>) save;

  @override
  State<_StructuredNoteReader> createState() => _StructuredNoteReaderState();
}

class _StructuredNoteReaderState extends State<_StructuredNoteReader> {
  List<StudyBlock>? _draft;
  String _base = '';
  String? _error;

  void _edit() => setState(() {
    _base = _blockRevision(widget.card);
    _draft = widget.card.blocks.map((b) => b.copy()).toList();
    _error = null;
  });

  void _save() {
    final blocks = _draft!;
    for (final b in blocks) {
      if (utf8.encode(b.text + b.hint + b.answer).length > 48000 ||
          b.items.length > 30 ||
          b.columns.length > 8 ||
          b.rows.length > 30 ||
          (b.type == 'table' && b.columns.isEmpty) ||
          b.rows.any((r) => r.length != b.columns.length) ||
          [
            ...b.items,
            ...b.columns,
            ...b.rows.expand((r) => r),
          ].any((v) => utf8.encode(v).length > 8000)) {
        setState(() => _error = l10n.studyBlockInvalid);
        return;
      }
    }
    if (widget.save(_base, blocks)) setState(() => _draft = null);
  }

  @override
  Widget build(BuildContext context) {
    final draft = _draft;
    return _MaterialFocusScaffold(
      title: widget.title,
      close: widget.close,
      aside: draft == null ? widget.aside : null,
      closeAside: widget.closeAside,
      actions: [
        if (draft == null && widget.editable)
          IconButton(
            onPressed: _edit,
            tooltip: l10n.commonEdit,
            icon: const Icon(Icons.edit_outlined),
          ),
        if (draft != null) ...[
          TextButton(
            onPressed: () => setState(() => _draft = null),
            child: Text(l10n.commonCancel),
          ),
          TextButton(
            onPressed: widget.editable ? _save : null,
            child: Text(l10n.commonSave),
          ),
        ],
      ],
      body: draft == null
          ? widget.body
          : ListView(
              padding: const EdgeInsets.all(24),
              children: [
                if (_error case final error?)
                  Text(
                    error,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                for (var i = 0; i < draft.length; i++)
                  _BlockFields(key: ValueKey(i), block: draft[i]),
              ],
            ),
    );
  }
}

class _BlockFields extends StatelessWidget {
  const _BlockFields({super.key, required this.block});
  final StudyBlock block;

  @override
  Widget build(BuildContext context) {
    final b = block;
    final list = b.type == 'list' || b.type == 'steps';
    final table = b.type == 'table';
    final text = table
        ? [
            b.columns,
            ...b.rows,
          ].map((r) => r.map(_fieldText).join('\t')).join('\n')
        : list
        ? b.items.map(_fieldText).join('\n')
        : b.text;
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        children: [
          TextFormField(
            initialValue: text,
            minLines: 1,
            maxLines: null,
            decoration: InputDecoration(
              labelText: table
                  ? l10n.studyBlockTableInput
                  : list
                  ? l10n.studyBlockListInput
                  : null,
            ),
            onChanged: (value) {
              if (table) {
                final cells = value
                    .split('\n')
                    .map((s) => s.split('\t').map(_readField).toList());
                b.columns = cells.first;
                b.rows = cells.skip(1).toList();
              } else if (list) {
                b.items = value.split('\n').map(_readField).toList();
              } else {
                b.text = value;
              }
            },
          ),
          if (b.type == 'exercise') ...[
            TextFormField(
              initialValue: b.hint,
              maxLines: null,
              decoration: InputDecoration(labelText: l10n.practiceHint),
              onChanged: (v) => b.hint = v,
            ),
            TextFormField(
              initialValue: b.answer,
              maxLines: null,
              decoration: InputDecoration(
                labelText: l10n.practiceCorrectAnswer,
              ),
              onChanged: (v) => b.answer = v,
            ),
          ],
        ],
      ),
    );
  }
}
