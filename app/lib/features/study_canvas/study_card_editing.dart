part of 'study_canvas.dart';

extension _StudyCardEditing on StudyCanvasState {
  String _cardHeader(StudyCard card) {
    if (card.headerTitle.isNotEmpty) return card.headerTitle;
    if (card.passageNote) {
      final quote = card.sources.firstOrNull?.quote.trim();
      if (quote != null && quote.isNotEmpty) {
        return quote.replaceAll(RegExp(r'\s+'), ' ').characters.take(60).toString();
      }
    }
    if (card.type == 'pdf' && card.pdfColumn.isNotEmpty) {
      return l10n.studyCardPdfPage(card.title, card.page, card.pageCount);
    }
    return card.title;
  }

  Future<String?> _askCardTitle(String initial) async {
    var title = initial;
    return showDialog<String>(
      context: context,
      builder: (ctx) {
        void submit() {
          final value = title.trim();
          if (value.isNotEmpty && value.runes.length <= 240) Navigator.pop(ctx, value);
        }
        return StatefulBuilder(builder: (context, rebuild) => AlertDialog(
          title: Text(l10n.commonRename),
          content: TextFormField(
            initialValue: initial,
            autofocus: true,
            maxLength: 240,
            onChanged: (value) => rebuild(() => title = value),
            onFieldSubmitted: (_) => submit(),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: Text(l10n.commonCancel)),
            FilledButton(onPressed: title.trim().isEmpty || title.trim().runes.length > 240 ? null : submit, child: Text(l10n.commonSave)),
          ],
        ));
      },
    );
  }

  Future<void> _renameCard(StudyCard card) async {
    final d = document!;
    final initial = _cardHeader(card);
    final value = await _askCardTitle(initial);
    if (!mounted || document != d || !d.cards.contains(card) || !d.editable(card.layer) ||
        value == null || value == initial) {
      return;
    }
    d.checkpoint();
    card.headerTitle = value;
    d.changed();
  }

  Future<void> _text([StudyCard? card, TextRange? passage]) async {
    final identity = (card?.id, card?.type, card?.noteId, card?.documentId, card?.generation);
    StudyCard? resolve(StudyDocument? doc) => doc?.cards.where((c) =>
      (c.id, c.type, c.noteId, c.documentId, c.generation) == identity &&
      doc.visible(c.layer) && doc.editable(c.layer)).firstOrNull;

    if (card != null && card.externalNote) {
      try {
        if (!await flush()) {
          if (mounted) _toast(l10n.studyPendingSave);
          return;
        }
        if (!mounted) return;
        final doc = document, target = resolve(document);
        if (doc == null || target == null ||
            !await _cardNotes.openEditor(doc, target)) {
          if (mounted) _toast(l10n.studySelectionChanged);
          return;
        }
        if (!mounted) return;
        card = resolve(document);
        if (card == null || card.text != target.text) {
          _toast(l10n.studySelectionChanged);
          return;
        }
      } catch (e) {
        if (mounted) _toast('$e');
        return;
      }
    }
    if (!mounted) return;
    final original = card?.text;
    final input = TextEditingController(text: original ?? '');
    if (passage != null &&
        passage.isValid &&
        passage.end <= input.text.length) {
      input.selection = TextSelection(
        baseOffset: passage.start,
        extentOffset: passage.end,
      );
    }
    final text = await showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(card == null ? l10n.studyAddText : l10n.studyEditText),
        content: SizedBox(
          width: 500,
          child: TextField(
            controller: input,
            autofocus: true,
            minLines: 5,
            maxLines: 15,
            maxLength: card?.markdownReader == true ? 800000 : 200000,
            decoration: InputDecoration(hintText: l10n.studyTextHint),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c),
            child: Text(l10n.commonCancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, input.text),
            child: Text(l10n.commonSave),
          ),
        ],
      ),
    );
    // Dialog animations can retain the input after the route result completes.
    Future.delayed(const Duration(milliseconds: 400), input.dispose);
    if (!mounted || text == null) return;
    final d = document;
    if (d == null) return;
    if (card != null) {
      card = resolve(d);
      if (card == null || card.text != original) {
        _toast(l10n.studySelectionChanged);
        return;
      }
    }
    if (utf8.encode(text).length > 800000) {
      _toast(l10n.studyFileTooLarge);
      return;
    }
    if (!d.editable(card?.layer ?? d.activeLayer)) {
      _toast(l10n.studyLocked);
      return;
    }
    if (card != null && card.externalNote) {
      try {
        final saved = await _cardNotes.save(d, card, card.noteId, original!, text);
        if (!mounted) return;
        final live = resolve(document);
        if (live == null) {
          _toast(l10n.studySelectionChanged);
          return;
        }
        if (!identical(live, card)) {
          // A sync may replace the object while the daemon commits the note.
          // Read the canonical body once instead of replaying the write.
          if (!await _cardNotes.openEditor(document!, live) || live.text != text) {
            if (mounted) _toast(l10n.studySelectionChanged);
          }
          return;
        }
        if (!saved) {
          _toast(l10n.studySelectionChanged);
          return;
        }
      } catch (e) { if (mounted) _toast('$e'); return; }
    } else {
      d.checkpoint();
      if (card != null) {
        _rebaseMarkdownNotes(card, text);
        if (card.generation == 'office-original' && card.text != text) card.generation = 'office-edited';
        card.text = text;
      }
    }
    if (card == null) {
      final p = _world(_view.size.center(Offset.zero));
      final c = StudyCard(
        id: studyId(),
        type: 'markdown',
        layer: d.activeLayer,
        rect: Rect.fromLTWH(p.dx - 100, p.dy - 100, 480, 360),
        title: l10n.studyTextCard,
        text: text,
      );
      d.cards.add(c);
      _selected.cardIds
        ..clear()
        ..add(c.id);
    }
    d.changed();
  }
}
