part of 'study_canvas.dart';

extension _CanvasEditing on StudyCanvasState {
  StudyPaperLease _acquirePaper(StudyCard root) {
    final base = file_path.normalize(widget.pdfLibraryRoot!);
    final source = file_path.normalize(file_path.join(base, root.source));
    final scope = widget.standalone
        ? 'notebooks/${widget.notebookId}'
        : widget.ctl.lecture!.dir;
    final folder = file_path.normalize(
      file_path.join(base, scope, 'courseware'),
    );
    if (!file_path.isWithin(base, source) || !file_path.isWithin(base, folder))
      throw StateError(l10n.pdfDockChanged);
    final title = file_path.basenameWithoutExtension(root.title);
    final output = file_path.join(folder, title + l10n.pdfDockSuffix + '.pdf');
    return _papers.acquire(source, output, () async {
      await Directory(folder).create(recursive: true);
      return widget.openCanvasPDF(source, output);
    });
  }

  Future<void> _setPDFView(StudyCard c, String view) async {
    if (_importing ||
        !await flush() ||
        !mounted ||
        !document!.cards.contains(c)) {
      return;
    }
    if (view == 'column') {
      await _expandPDFColumn(c);
      return;
    }
    try {
      if (c.pdfColumn.isNotEmpty) {
        document!.collapsePDFColumn(c.id);
      } else {
        document!.checkpoint();
      }
      c.pdfPaged = view == 'paged';
      if (c.collapsed) {
        c.collapsed = false;
        c.rect = Rect.fromLTWH(
          c.rect.left,
          c.rect.top,
          c.rect.width,
          math.max(240, c.expandedH),
        );
      }
      document!.changed();
      await flush();
    } catch (e) {
      if (mounted) _toast('$e');
    }
  }

  Future<dynamic> _loadPDFPage(StudyCard card, int page) => widget.standalone
      ? widget.api.get(
          '${widget.api.notebookCanvasPath(widget.notebookId!)}/pdf-page',
          {'source': card.source, 'page': '$page'},
        )
      : widget.api.studyPDFPage(widget.ctl.lectureId, card.source, page);

  Future<Map> _expandedPage(StudyCard root, int page) async {
    try {
      return await _loadPDFPage(root, page) as Map;
    } catch (_) {
      if (!_inlinePDF) rethrow;
    }
    final lease = _acquirePaper(root);
    try {
      final pdf = await lease.document;
      final rel = file_path.join(
        file_path.dirname(root.source),
        'canvas-page-$page.png',
      );
      final target = File(file_path.join(widget.pdfLibraryRoot!, rel));
      await target.parent.create(recursive: true);
      if (!await target.exists()) {
        final tmp = File('${target.path}.${studyId()}.tmp');
        try {
          await tmp.writeAsBytes(await pdf.render(page), flush: true);
          await tmp.rename(target.path);
        } finally {
          if (await tmp.exists()) await tmp.delete();
        }
      }
      final size = pdf.sizes[page - 1];
      return {
        'file': rel,
        'width': size.width,
        'height': size.height,
        'text': page == root.page ? root.text : '',
      };
    } finally {
      await lease.release();
    }
  }

  Future<void> _expandPDFColumn(StudyCard root) async {
    if (_importing) return;
    final d = document!;
    _update(() => _importing = true);
    try {
      d.beginPDFColumn(root);
      if (!await flush()) return;
      for (var page = 1; page <= root.pageCount; page++) {
        if (!mounted || !d.cards.contains(root) || root.pdfColumn != root.id) {
          return;
        }
        if (d.pdfPages(root.id).any((c) => c.page == page)) continue;
        _update(() => _status = '正在展开课件 $page / ${root.pageCount} 页');
        final data = await _expandedPage(root, page);
        if (!mounted || !d.cards.contains(root) || root.pdfColumn != root.id) {
          return;
        }
        d.appendPDFPage(root, page, data);
        if (!await flush()) return;
      }
    } catch (e) {
      if (mounted) _toast('展开未完成：$e。已展开的页面和笔迹已保留，可点击“继续展开整列”重试');
    } finally {
      if (mounted) {
        _update(() {
          _importing = false;
        });
      }
    }
  }

  Future<void> _collapsePDFColumn(String id) async {
    try {
      document!.collapsePDFColumn(id);
      await flush();
    } catch (e) {
      if (mounted) _toast('$e');
    }
  }

  StudyCard? _liveTextCard(StudyDocument doc, StudyCard card) => doc.cards
      .where(
        (c) =>
            c.id == card.id &&
            c.type == card.type &&
            c.documentId == card.documentId &&
            c.generation == card.generation,
      )
      .firstOrNull;

  Future<Map> _readEditableNote(StudyCard card) async {
    final current = await widget.api.get(
      '/api/notes/${Uri.encodeComponent(card.documentId)}',
    ) as Map;
    final scope = card.lessonNote
        ? widget._player?.lectureId
        : widget._player?.course?.id;
    if (scope == null ||
        current[card.lessonNote ? 'lecture_id' : 'course_id'] != scope) {
      throw StateError(l10n.studyEvidenceMissing);
    }
    return current;
  }

  Future<void> _text([StudyCard? card, TextRange? passage]) async {
    if (_textSaving) return;
    final request = ++_textOpenRequest;
    if (card != null && _textCard?.id == card.id) {
      _textFocus.requestFocus();
      return;
    }
    if (_textCard != null && !await _saveText()) return;
    if (!mounted || request != _textOpenRequest) return;
    final d = document!;
    if (card != null) {
      final shown = card.text;
      if (card.linkedNote || card.lessonNote) {
        try {
          final note = await _readEditableNote(card);
          if (!mounted || document != d || request != _textOpenRequest) return;
          card = _liveTextCard(d, card);
          if (card == null) return;
          final body = note['body'] as String? ?? '';
          if (body != shown) passage = null;
          if (card.text != body) {
            _rebaseMarkdownNotes(card, body);
            card.text = body;
            d.changed();
          }
        } catch (e) {
          if (mounted && request == _textOpenRequest) _toast('$e');
          return;
        }
      } else {
        card = _liveTextCard(d, card);
        if (card == null) return;
      }
    }
    if (!d.editable(card?.layer ?? d.activeLayer)) {
      _toast(l10n.studyLocked);
      return;
    }
    final center = _world(_viewport.center(Offset.zero));
    final target =
        card ??
        StudyCard(
          id: studyId(),
          type: 'text',
          layer: d.activeLayer,
          rect: Rect.fromCenter(center: center, width: 480, height: 360),
          title: l10n.studyTextCard,
          text: '',
        );
    if (target != _textCard) {
      _textBase = target.text;
      _textInput.value = TextEditingValue(
        text: target.text,
        selection: TextSelection.collapsed(
          offset: target.markdownReader ? 0 : target.text.length,
        ),
      );
    }
    if (passage != null &&
        passage.isValid &&
        passage.end <= _textInput.text.length) {
      _textInput.selection = TextSelection(
        baseOffset: passage.start,
        extentOffset: passage.end,
      );
    }
    _clearSelection();
    _update(() {
      _textCard = target;
      _newText = card == null;
      _tool = StudyTool.select;
      if (target.collapsed) _setCardCollapsed(target, false);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _textCard == target) _textFocus.requestFocus();
    });
  }

  void _endText() {
    _textFocus.unfocus();
    _update(() {
      _textCard = null;
      _newText = false;
    });
  }

  Future<bool> _saveText() async {
    final editing = _textCard;
    if (editing == null) return true;
    if (_textSaving) return false;
    final d = document!;
    var text = _textInput.text;
    if (text == _textBase) {
      _endText();
      return true;
    }
    var card = _newText ? editing : _liveTextCard(d, editing);
    if (card == null) {
      _toast(l10n.studyEvidenceMissing);
      return false;
    }
    if (!card.linkedNote && !card.lessonNote && card.text != _textBase) {
      _toast('这张卡片的正文已更新，当前输入已保留');
      return false;
    }
    if (!d.editable(card.layer)) {
      _toast(l10n.studyLocked);
      return false;
    }
    if (utf8.encode(text).length > 800000) {
      _toast(l10n.studyTextSizeLimit);
      return false;
    }
    if (card.lessonNote || card.linkedNote) {
      _update(() => _textSaving = true);
      try {
        final current = await _readEditableNote(card);
        if (!mounted || document != d || _liveTextCard(d, card) == null) {
          return false;
        }
        if ((current['body'] ?? '') != _textBase) {
          _toast('讲义原文已更新，当前输入已保留。可复制草稿后重新编辑。');
          return false;
        }
        final saved = await widget.api.put('/api/notes', {
          ...current.cast<String, dynamic>(),
          'body': text,
          'base_body': _textBase,
          'base_title': ?(current['title'] as String?),
        }) as Map;
        text = saved['body'] as String? ?? '';
      } catch (e) {
        if (mounted) _toast('$e');
        return false;
      } finally {
        if (mounted) _update(() => _textSaving = false);
      }
      if (!mounted || document != d) return false;
      card = _liveTextCard(d, card);
      if (card == null) return false;
    } else {
      d.checkpoint();
    }
    _rebaseMarkdownNotes(card, text);
    card.text = text;
    if (_newText) d.cards.add(card);
    _endText();
    d.changed();
    return true;
  }

  Widget _textEditor(StudyCard card) => CallbackShortcuts(
    bindings: {
      const SingleActivator(LogicalKeyboardKey.keyS, meta: true): () =>
          unawaited(_saveText()),
      const SingleActivator(LogicalKeyboardKey.keyS, control: true): () =>
          unawaited(_saveText()),
      const SingleActivator(LogicalKeyboardKey.escape): () {
        if (!_textSaving && _textInput.value.composing.isCollapsed) _endText();
      },
    },
    child: Column(
      children: [
        Expanded(
          child: TextField(
            key: const ValueKey('study-inline-text'),
            controller: _textInput,
            focusNode: _textFocus,
            autofocus: true,
            readOnly: _textSaving,
            maxLines: null,
            minLines: null,
            expands: true,
            textAlignVertical: TextAlignVertical.top,
            maxLength: card.markdownReader ? 800000 : 200000,
            decoration: InputDecoration(
              border: InputBorder.none,
              counterText: '',
              contentPadding: const EdgeInsets.all(12),
              hintText: l10n.studyTextHint,
            ),
          ),
        ),
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            IconButton(
              tooltip: l10n.commonCancel,
              icon: const Icon(Icons.close, size: 18),
              onPressed: _textSaving ? null : _endText,
            ),
            IconButton(
              tooltip: l10n.commonSave,
              icon: const Icon(Icons.check, size: 18),
              onPressed: _textSaving ? null : _saveText,
            ),
          ],
        ),
      ],
    ),
  );

  Future<void> _ask() async {
    final single = _singleFrameCard;
    if (single != null && !_selectionReady && !widget.standalone) {
      _selectionBounds = _regionSelection = single.visualBounds;
      _selectionPolygon = single.corners;
      _cropOnly = false;
      _selectionReady = true;
      _tool = StudyTool.region;
    }
    if (_selectionReady &&
        _selectionBounds != null &&
        _tool == StudyTool.region) {
      _update(() => _quickAsk = true);
      if (_quickImages &&
          (!_hasSelectedImage || _detail.strokeIds.isNotEmpty)) {
        await _previewQuickVision();
      }
    } else {
      await _openConversation();
    }
  }

  Future<void> _sendQuickQuestion({_QuickStudyAction? action}) async {
    final text = _quickInput.text.trim();
    if ((text.isEmpty && action == null) || _quickSending) return;
    _update(() {
      _quickSending = true;
      _quickError = null;
    });
    try {
      if (_selection.isEmpty &&
          _detail.objectId == null &&
          _detail.strokeIds.isEmpty) {
        throw FormatException(l10n.studySelectionNeedsSource);
      }
      await _startConversation(
        send: switch (action) {
          null => text,
          _QuickStudyAction.outline =>
            text.isEmpty ? l10n.outlineAsk : '${l10n.outlineAsk}：$text',
          _QuickStudyAction.handout =>
            text.isEmpty
                ? l10n.studyHandoutPrompt
                : '${l10n.studyHandoutPrompt}\n\n$text',
        },
        task: action == _QuickStudyAction.outline ? 'propose_outline' : null,
        selectionBounds: action == null ? _regionSelection : null,
        allowImages: _quickImages,
        captureRegion: !_hasSelectedImage || _detail.strokeIds.isNotEmpty,
        snapshot: _quickImages ? _quickSnapshot : null,
      );
      if (!mounted) return;
      _quickInput.clear();
      _update(() {
        _quickAsk = false;
        _quickImages = false;
        _quickSnapshot = null;
        _tool = StudyTool.select;
      });
    } catch (e) {
      if (mounted) _update(() => _quickError = l10n.studyQuickSendFailed('$e'));
    } finally {
      if (mounted) _update(() => _quickSending = false);
    }
  }

  /// The player's full side panel (outline, AI tools) as a dialog.
  void _openPlayerPanel() => showDialog<void>(
    context: context,
    builder: (_) => Dialog(
      child: SizedBox(
        width: 480,
        height: math.min(600, _viewport.height - 48),
        child: widget.panel,
      ),
    ),
  );

  void _layers() {
    showModalBottomSheet(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, update) => SafeArea(
          child: SizedBox(
            height: 330,
            child: Column(
              children: [
                ListTile(
                  title: Text(l10n.studyLayers),
                  trailing: IconButton(
                    tooltip: l10n.studyAddLayer,
                    icon: const Icon(Icons.add),
                    onPressed: () {
                      final d = document!;
                      if (d.layers.length >= 32) return;
                      d.checkpoint();
                      final l = StudyLayer(
                        studyId(),
                        l10n.studyLayerName(d.layers.length + 1),
                      );
                      d.layers.add(l);
                      d.activeLayer = l.id;
                      d.changed();
                      update(() {});
                    },
                  ),
                ),
                Expanded(
                  child: ListView(
                    children: [
                      for (final l in document!.layers)
                        ListTile(
                          selected: document!.activeLayer == l.id,
                          title: Text(l.name),
                          onTap: () {
                            _update(() => document!.activeLayer = l.id);
                            update(() {});
                          },
                          leading: IconButton(
                            tooltip: l10n.studyToggleVisible,
                            icon: Icon(
                              l.visible
                                  ? Icons.visibility_outlined
                                  : Icons.visibility_off_outlined,
                            ),
                            onPressed: () {
                              document!.checkpoint();
                              l.visible = !l.visible;
                              document!.changed();
                              update(() {});
                            },
                          ),
                          trailing: IconButton(
                            tooltip: l10n.studyToggleLocked,
                            icon: Icon(
                              l.locked
                                  ? Icons.lock_outline
                                  : Icons.lock_open_outlined,
                            ),
                            onPressed: () {
                              document!.checkpoint();
                              l.locked = !l.locked;
                              document!.changed();
                              update(() {});
                            },
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _moveDock(String id, StudyDockPlacement next) {
    _update(() {
      switch (id) {
        case 'ai':
          _aiPlacement = next;
          _stageOpen = true;
        default:
          _penPlacement = next;
          _dockSmall = false;
      }
    });
    unawaited(_saveLayout());
  }
}
