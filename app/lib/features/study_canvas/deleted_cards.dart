import 'package:flutter/material.dart';

import '../../core/api.dart';
import '../../core/contracts.g.dart';
import '../../core/format.dart';
import '../../l10n/l10n.dart';
import '../../theme/tokens.dart';
import '../../widgets/adaptive_sheet.dart';
import '../../widgets/states.dart';

/// Lists the cards deleted from a canvas lately and restores one. Returns the
/// ID of the restored card.
Future<String?> showDeletedCardsSheet(
  BuildContext context, {
  required Future<DeletedCards> Function(int offset) load,
  required Future<void> Function(DeletedCard card) restore,
}) => showAdaptiveSheet<String>(context, builder: (_) => _DeletedCardsSheet(load, restore));

class _DeletedCardsSheet extends StatefulWidget {
  const _DeletedCardsSheet(this.load, this.restore);
  final Future<DeletedCards> Function(int offset) load;
  final Future<void> Function(DeletedCard card) restore;
  @override
  State<_DeletedCardsSheet> createState() => _DeletedCardsSheetState();
}

class _DeletedCardsSheetState extends State<_DeletedCardsSheet> {
  final _cards = <DeletedCard>[];
  int _offset = 0;
  bool _loading = false, _more = false;
  Object? _failed;
  String? _restoring, _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _failed = null;
    });
    try {
      final page = await widget.load(_offset);
      if (!mounted) return;
      setState(() {
        final known = {for (final c in _cards) c.id};
        _cards.addAll(page.cards.where((c) => !known.contains(c.id)));
        _offset += 50;
        _more = page.more;
      });
    } catch (e) {
      if (mounted) setState(() => _failed = e);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _restore(DeletedCard card) async {
    setState(() {
      _restoring = card.id;
      _error = null;
    });
    try {
      await widget.restore(card);
      if (mounted) Navigator.pop(context, card.id);
    } catch (e) {
      if (mounted) setState(() => _error = errorText(e));
    } finally {
      if (mounted) setState(() => _restoring = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: sheetPadding(context),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(l10n.studyDeletedCards, style: theme.textTheme.titleLarge),
          const SizedBox(height: Space.xs),
          Text(
            l10n.studyDeletedHint,
            style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
          const SizedBox(height: Space.lg),
          if (_error case final error?) ...[InlineError(text: error), const SizedBox(height: Space.md)],
          Flexible(child: _body()),
          const SizedBox(height: Space.md),
          Align(
            alignment: AlignmentDirectional.centerEnd,
            child: TextButton(onPressed: () => Navigator.pop(context), child: Text(l10n.commonClose)),
          ),
        ],
      ),
    );
  }

  Widget _body() {
    if (_cards.isEmpty) {
      if (_failed case final error?) return ErrorState(error: error, onRetry: _load);
      if (_loading) return const Padding(padding: EdgeInsets.all(Space.xl), child: CenteredLoader());
      return EmptyState(icon: Icons.restore_from_trash_outlined, title: l10n.studyDeletedNone);
    }
    return ListView.builder(
      shrinkWrap: true,
      itemCount: _cards.length + (_more ? 1 : 0),
      itemBuilder: (_, i) => i < _cards.length ? _row(_cards[i]) : _next(),
    );
  }

  Widget _next() => Center(
    child: TextButton(
      onPressed: _loading ? null : _load,
      child: Text(_failed == null ? l10n.commonMore : l10n.commonRetry),
    ),
  );

  Widget _row(DeletedCard card) {
    final title = card.title.isEmpty ? l10n.commonUntitled : card.title;
    final when = fmtRelative(DateTime.fromMillisecondsSinceEpoch(card.deletedAt));
    return ListTile(
      key: ValueKey('deleted-card/${card.id}'),
      contentPadding: EdgeInsets.zero,
      leading: Icon(_icon(card.type)),
      title: Text(card.excerpt.isEmpty ? title : card.excerpt, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(card.excerpt.isEmpty ? when : '$title · $when', maxLines: 1, overflow: TextOverflow.ellipsis),
      trailing: TextButton(
        onPressed: _restoring == null ? () => _restore(card) : null,
        child: Text(l10n.commonRestore),
      ),
    );
  }

  IconData _icon(String type) => switch (type) {
    'pdf' || 'pdfdoc' => Icons.picture_as_pdf_outlined,
    'video' || 'lecture' => Icons.play_circle_outline,
    'image' => Icons.image_outlined,
    'conversation' => Icons.forum_outlined,
    'widget' => Icons.widgets_outlined,
    _ => Icons.article_outlined,
  };
}
