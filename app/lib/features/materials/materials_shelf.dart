part of 'materials_page.dart';

class _ShelfHeader extends StatelessWidget {
  const _ShelfHeader({required this.summary, this.actions});
  final String summary;
  final Widget? actions;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: Space.md),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: Space.lg,
        runSpacing: Space.md,
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(l10n.panelMaterials, style: theme.textTheme.headlineMedium),
              const SizedBox(height: Space.xs),
              Text(
                summary,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
          ?actions,
        ],
      ),
    );
  }
}

class _ShelfActions extends StatelessWidget {
  const _ShelfActions({
    required this.onImport,
    required this.onCreate,
    required this.showMore,
  });
  final VoidCallback? onImport, onCreate;
  final bool showMore;

  @override
  Widget build(BuildContext context) {
    const target = Size(48, 48);
    final padding = EdgeInsets.symmetric(
      horizontal: context.isCompact ? Space.md : Space.lg,
    );
    return Wrap(
      spacing: Space.sm,
      runSpacing: Space.sm,
      alignment: showMore ? WrapAlignment.start : WrapAlignment.center,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        FilledButton.icon(
          style: FilledButton.styleFrom(minimumSize: target, padding: padding),
          onPressed: onImport,
          icon: const Icon(Icons.add),
          label: Text(l10n.spaceImport),
        ),
        OutlinedButton(
          style: OutlinedButton.styleFrom(
            minimumSize: target,
            padding: padding,
          ),
          onPressed: onCreate,
          child: Text(l10n.localCourseCreate),
        ),
        if (showMore)
          PopupMenuButton<String>(
            key: const ValueKey('materials-more'),
            tooltip: l10n.commonMore,
            onSelected: (item) {
              if (item == 'index') {
                final api = context.read<AppState>().api;
                showDialog<void>(
                  context: context,
                  builder: (_) => _LibraryIndex(api: api),
                );
              } else {
                ShellScope.of(context).goTo(Tabs.tasks);
              }
            },
            itemBuilder: (_) => [
              PopupMenuItem(
                value: 'index',
                child: Text(l10n.spaceStorageIndex),
              ),
              PopupMenuItem(
                value: 'automation',
                child: Text(l10n.shelfAutomation),
              ),
            ],
            child: const SizedBox.square(
              dimension: 48,
              child: Icon(Icons.more_horiz),
            ),
          ),
      ],
    );
  }
}

class _EmptyShelf extends StatelessWidget {
  const _EmptyShelf({required this.actions});
  final Widget actions;
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ContentWidth(
      max: 640,
      child: Padding(
        padding: const EdgeInsets.all(Space.lg),
        child: Card.filled(
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: Space.lg,
              vertical: Space.xxl,
            ),
            child: Column(
              children: [
                Icon(
                  Icons.library_books_outlined,
                  size: 48,
                  color: theme.colorScheme.primary,
                ),
                const SizedBox(height: Space.lg),
                Text(
                  l10n.coursesEmptyTitle,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.titleLarge,
                ),
                const SizedBox(height: Space.sm),
                Text(
                  l10n.coursesEmptyBody,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyLarge?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: Space.xl),
                actions,
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _UnfiledItem extends StatelessWidget {
  const _UnfiledItem({
    required this.title,
    required this.icon,
    required this.onOpen,
    required this.onMove,
  });
  final String title;
  final IconData icon;
  final VoidCallback onOpen;
  final VoidCallback? onMove;

  @override
  Widget build(BuildContext context) => ContentWidth(
    max: 1280,
    child: ListTile(
      contentPadding: EdgeInsets.symmetric(
        horizontal: context.isCompact ? Space.md : Space.lg,
      ),
      minTileHeight: 60,
      leading: Icon(icon, color: Theme.of(context).colorScheme.primary),
      title: Text(title, maxLines: 2, overflow: TextOverflow.ellipsis),
      onTap: onOpen,
      trailing: onMove == null
          ? const Icon(Icons.chevron_right)
          : TextButton(
              style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
              onPressed: onMove,
              child: Text(l10n.shelfMove),
            ),
    ),
  );
}
