import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_staggered_grid_view/flutter_staggered_grid_view.dart';

import 'collection_item.dart';
import 'device.dart';
import 'editor.dart';
import 'link_preview.dart';
import 'ledger.dart';
import 'style.dart';

class CollectionEditor extends StatefulWidget {
  const CollectionEditor({
    super.key,
    required this.kind,
    required this.commit,
    this.original,
    this.sharedText = '',
    this.image,
    this.group = '',
    this.groups = const [],
    this.refreshPreview = false,
  });
  final SavedKind kind;
  final Commit commit;
  final SavedItem? original;
  final String sharedText, group;
  final List<String> groups;
  final Uint8List? image;
  final bool refreshPreview;
  @override
  State<CollectionEditor> createState() => _CollectionEditorState();
}

class _CollectionEditorState extends State<CollectionEditor> {
  late final kind = widget.kind;
  late final titleInput = TextEditingController(text: widget.original?.title);
  late final group = TextEditingController(
    text: widget.original?.group ?? widget.group,
  );
  late final value = TextEditingController(
    text: kind == SavedKind.image
        ? ''
        : widget.original?.value ?? widget.sharedText,
  );
  late Uint8List? image =
      widget.image ??
      (kind == SavedKind.image && widget.original != null
          ? base64Decode(widget.original!.value)
          : null);
  bool busy = false, visible = false;
  String? error;

  @override
  void dispose() {
    titleInput.dispose();
    group.dispose();
    value.dispose();
    super.dispose();
  }

  Future<void> pick() async {
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final bytes = await device.invokeMethod<Uint8List>('pickCollectionImage');
      if (mounted && bytes != null) setState(() => image = bytes);
    } on PlatformException {
      if (mounted) {
        setState(
          () => error = 'Could not read that image. Try a different file.',
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> save() async {
    final raw = kind == SavedKind.password ? value.text : value.text.trim();
    final uri = kind == SavedKind.link ? webLink(raw) : null;
    final heading = titleInput.text.trim();
    final problem = switch (kind) {
      SavedKind.link when uri == null => 'Enter an http or https link.',
      SavedKind.note when raw.isEmpty => 'Write a note first.',
      SavedKind.image when image == null => 'Choose an image first.',
      SavedKind.password
          when heading.isEmpty || group.text.trim().isEmpty || raw.isEmpty =>
        'Enter a heading, item name and password.',
      _ => null,
    };
    if (problem != null) {
      setState(() => error = problem);
      return;
    }
    setState(() {
      busy = true;
      error = null;
    });
    final old = widget.original;
    final shouldFetch = uri != null;
    final preview = shouldFetch ? await linkPreview(uri) : null;
    if (!mounted) return;
    if (widget.refreshPreview && preview == null) {
      setState(() {
        busy = false;
        error =
            'The site didn’t return a preview. Your saved link is still available.';
      });
      return;
    }
    final defaultTitle =
        kind == SavedKind.link &&
        old != null &&
        (old.title == webLink(old.value)?.host ||
            old.title == old.preview?.title);
    final useHeading =
        heading.isNotEmpty && (!defaultTitle || heading != old.title);
    final item = SavedItem(
      id: old?.id ?? DateTime.now().microsecondsSinceEpoch.toString(),
      kind: kind,
      title: useHeading
          ? heading
          : switch (kind) {
              SavedKind.link =>
                preview?.title.isNotEmpty == true
                    ? preview!.title
                    : old?.value == raw
                    ? old!.title
                    : uri!.host,
              SavedKind.note => String.fromCharCodes(
                raw.split('\n').first.runes.take(64),
              ),
              SavedKind.image => 'Saved image',
              SavedKind.password => heading,
            },
      value: kind == SavedKind.image ? base64Encode(image!) : raw,
      preview: preview ?? (old?.value == raw ? old?.preview : null),
      description: preview?.description.isNotEmpty == true
          ? preview!.description
          : (old?.value == raw ? old?.description ?? '' : ''),
      group: kind == SavedKind.password ? group.text.trim() : '',
    );
    var tooLarge = false;
    final ok = await widget.commit((book) {
      final index = book.collection.indexWhere((other) => other.id == item.id);
      if (old != null && index < 0) throw StateError('Item removed');
      if (index < 0) {
        book.collection.insert(0, item);
      } else {
        book.collection[index] = item;
      }
      if (utf8.encode(book.encode()).length > 30 * 1024 * 1024) {
        tooLarge = true;
        throw StateError('Collection full');
      }
    });
    if (!mounted) return;
    if (ok) {
      if (shouldFetch && preview == null) {
        notice(context, 'Link saved. Preview unavailable from this site.');
      }
      Navigator.pop(context, true);
    } else {
      setState(() {
        busy = false;
        error = tooLarge
            ? 'Collection storage is full. Remove an image or choose a smaller one.'
            : 'Could not save. Please try again.';
      });
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !busy,
    child: Sheet([
      Text(
        '${widget.original == null ? 'Save' : 'Edit'} ${kind.name}',
        style: title(24),
      ),
      if (kind == SavedKind.password) ...[
        TextField(
          controller: group,
          decoration: const InputDecoration(
            labelText: 'Heading',
            hintText: 'Personal accounts',
          ),
        ),
        if (widget.groups.isNotEmpty)
          Wrap(
            spacing: 6,
            children: [
              for (final name in widget.groups)
                ActionChip(
                  label: Text(name),
                  onPressed: () => group.text = name,
                ),
            ],
          ),
      ],
      TextField(
        controller: titleInput,
        decoration: InputDecoration(
          labelText: kind == SavedKind.password
              ? 'Item name'
              : 'Title (optional)',
        ),
      ),
      if (kind == SavedKind.image) ...[
        if (image != null)
          Image.memory(
            image!,
            height: 170,
            cacheWidth: 480,
            fit: BoxFit.contain,
          ),
        if (image != null)
          Text(
            '${(image!.length / 1000).ceil()} KB · compressed copy',
            style: body(13),
          ),
        OutlinedButton.icon(
          onPressed: busy ? null : pick,
          icon: const Icon(Icons.photo_library_outlined),
          label: Text(image == null ? 'Choose image' : 'Change image'),
        ),
      ] else
        TextField(
          controller: value,
          obscureText: kind == SavedKind.password && !visible,
          autocorrect: kind != SavedKind.password,
          enableSuggestions: kind != SavedKind.password,
          keyboardType: switch (kind) {
            SavedKind.link => TextInputType.url,
            SavedKind.password => TextInputType.visiblePassword,
            _ => TextInputType.multiline,
          },
          minLines: kind == SavedKind.note ? 3 : 1,
          maxLines: kind == SavedKind.note ? 10 : 1,
          decoration: InputDecoration(
            labelText: switch (kind) {
              SavedKind.link => 'Link',
              SavedKind.note => 'Note',
              _ => 'Password',
            },
            suffixIcon: kind != SavedKind.password
                ? null
                : IconButton(
                    tooltip: visible ? 'Hide password' : 'Show password',
                    onPressed: () => setState(() => visible = !visible),
                    icon: Icon(
                      visible ? Icons.visibility_off : Icons.visibility,
                    ),
                  ),
          ),
        ),
      if (error != null) Text(error!),
      FilledButton(
        onPressed: busy ? null : save,
        child: Text(
          busy
              ? (kind == SavedKind.link ? 'Fetching preview…' : 'Working…')
              : widget.refreshPreview
              ? 'Refresh preview'
              : 'Save',
        ),
      ),
    ]),
  );
}

class SavedCollection extends StatefulWidget {
  const SavedCollection({super.key, required this.items, required this.commit});
  final List<SavedItem> items;
  final Commit commit;
  @override
  State<SavedCollection> createState() => _SavedCollectionState();
}

class _SavedCollectionState extends State<SavedCollection> {
  bool passwords = false;
  SavedKind? filter;
  Future<void> edit(
    SavedKind kind, {
    SavedItem? item,
    String group = '',
    bool refresh = false,
  }) async {
    await sheet<bool>(
      context,
      CollectionEditor(
        kind: kind,
        original: item,
        group: group,
        refreshPreview: refresh,
        groups: widget.items
            .where((i) => i.kind == SavedKind.password)
            .map((i) => i.group)
            .toSet()
            .toList(),
        commit: widget.commit,
      ),
    );
  }

  Future<void> remove(SavedItem item) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete saved item?'),
        content: Text(item.title),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (yes == true && mounted) {
      await widget.commit(
        (b) => b.collection.removeWhere((i) => i.id == item.id),
      );
    }
  }

  Future<void> detail(SavedItem item) async {
    final action = await sheet<String>(
      context,
      Sheet([
        if (item.preview?.thumbnail.isNotEmpty == true)
          _CardImage(value: item.preview!.thumbnail, ratio: 16 / 9),
        Text(item.title, style: title(26)),
        if (item.preview case final meta?)
          for (final (label, value) in [
            ('Page title', meta.title == item.title ? '' : meta.title),
            ('Site', meta.site),
            ('Author', meta.author),
            ('Published', _published(meta.published)),
            ('Type', meta.type),
            (
              'Destination',
              meta.resolvedUrl == item.value ? '' : meta.resolvedUrl,
            ),
          ])
            if (value.isNotEmpty)
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(label, style: body(12)),
                  SelectableText(value),
                ],
              ),
        if (item.kind == SavedKind.image)
          SizedBox(
            height: MediaQuery.sizeOf(context).height * .55,
            child: InteractiveViewer(
              maxScale: 10,
              child: Image.memory(
                base64Decode(item.value),
                fit: BoxFit.contain,
              ),
            ),
          ),
        if (item.kind != SavedKind.image) SelectableText(item.value),
        if (item.description.isNotEmpty) Text(item.description),
        if (item.kind == SavedKind.link)
          FilledButton.icon(
            icon: const Icon(Icons.open_in_new),
            label: const Text('Open link'),
            onPressed: () async {
              final ok = await device.invokeMethod<bool>(
                'openSavedLink',
                item.value,
              );
              if (mounted && ok != true) {
                notice(context, 'Could not open this link.');
              }
            },
          ),
        if (item.kind == SavedKind.link)
          OutlinedButton.icon(
            icon: const Icon(Icons.refresh_rounded),
            onPressed: () => Navigator.pop(context, 'refresh'),
            label: const Text('Refresh preview'),
          ),
        TextButton(
          onPressed: () => Navigator.pop(context, 'edit'),
          child: const Text('Edit'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context, 'delete'),
          child: const Text('Delete'),
        ),
      ]),
    );
    if (!mounted) return;
    if (action == 'edit' || action == 'refresh') {
      await edit(item.kind, item: item, refresh: action == 'refresh');
    }
    if (action == 'delete') await remove(item);
  }

  @override
  Widget build(BuildContext context) {
    final items = widget.items
        .where(
          (item) =>
              item.kind != SavedKind.password &&
              (filter == null || filter == item.kind),
        )
        .toList();
    final groups = <String, List<SavedItem>>{};
    for (final i in widget.items.where((i) => i.kind == SavedKind.password)) {
      (groups[i.group] ??= []).add(i);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 14,
      children: [
        SegmentedButton<bool>(
          segments: const [
            ButtonSegment(
              value: false,
              label: Text('Collection'),
              icon: Icon(Icons.dashboard_outlined),
            ),
            ButtonSegment(
              value: true,
              label: Text('Passwords'),
              icon: Icon(Icons.key),
            ),
          ],
          selected: {passwords},
          onSelectionChanged: (s) => setState(() => passwords = s.first),
        ),
        if (passwords) ...[
          FilledButton.icon(
            onPressed: () => edit(SavedKind.password),
            icon: const Icon(Icons.add),
            label: const Text('Add password'),
          ),
          if (groups.isEmpty)
            const Text(
              'Group passwords under a heading such as Personal or Work.',
            ),
          for (final group in groups.entries)
            Panel(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(child: Text(group.key, style: title(20))),
                      IconButton(
                        tooltip: 'Add password to heading',
                        onPressed: () =>
                            edit(SavedKind.password, group: group.key),
                        icon: const Icon(Icons.add),
                      ),
                    ],
                  ),
                  for (final item in group.value)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.key_outlined),
                      title: Text(item.title),
                      onTap: () => edit(item.kind, item: item),
                      trailing: IconButton(
                        tooltip: 'Delete password',
                        onPressed: () => remove(item),
                        icon: const Icon(Icons.delete_outline),
                      ),
                    ),
                ],
              ),
            ),
        ] else ...[
          Row(
            spacing: 12,
            children: [
              Expanded(child: Text('Collection', style: title(29))),
              PopupMenuButton<SavedKind>(
                tooltip: 'Add to collection',
                icon: const Icon(Icons.add_rounded),
                style: IconButton.styleFrom(
                  backgroundColor: Theme.of(context).colorScheme.primary,
                  foregroundColor: Theme.of(context).colorScheme.onPrimary,
                ),
                onSelected: edit,
                itemBuilder: (_) => [
                  for (final kind in _collectionKinds)
                    PopupMenuItem(value: kind, child: Text('Add ${kind.name}')),
                ],
              ),
            ],
          ),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              for (final (kind, label) in [
                (null, 'All'),
                (SavedKind.link, 'Links'),
                (SavedKind.note, 'Notes'),
                (SavedKind.image, 'Images'),
              ])
                ChoiceChip(
                  label: Text(label),
                  showCheckmark: false,
                  selected: filter == kind,
                  onSelected: (_) => setState(() => filter = kind),
                ),
            ],
          ),
          if (items.isEmpty)
            Panel(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 8,
                children: [
                  Icon(
                    filter == null
                        ? Icons.bookmarks_outlined
                        : _appearance(filter!).$1,
                  ),
                  Text(
                    filter == null
                        ? 'Nothing saved yet'
                        : 'No ${filter!.name}s yet',
                    style: title(22),
                  ),
                  if (filter == null)
                    const Text(
                      'Share a link or image to Calico, or add a note here.',
                    ),
                  if (filter case final kind?)
                    TextButton(
                      onPressed: () => edit(kind),
                      child: Text('Add ${kind.name}'),
                    ),
                ],
              ),
            ),
          LayoutBuilder(
            builder: (context, bounds) {
              final minWidth = MediaQuery.textScalerOf(context).scale(150);
              return MasonryGridView.count(
                key: ValueKey(filter),
                padding: EdgeInsets.zero,
                primary: false,
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                crossAxisCount: ((bounds.maxWidth + 12) / (minWidth + 12))
                    .floor()
                    .clamp(1, 3),
                mainAxisSpacing: 12,
                crossAxisSpacing: 12,
                itemCount: items.length,
                itemBuilder: (context, index) => _CollectionCard(
                  key: ValueKey(items[index].id),
                  item: items[index],
                  index: index,
                  onTap: () => detail(items[index]),
                ),
              );
            },
          ),
        ],
      ],
    );
  }
}

const _collectionKinds = [SavedKind.link, SavedKind.note, SavedKind.image];

(IconData, Color) _appearance(SavedKind kind) => switch (kind) {
  SavedKind.link => (Icons.language_rounded, sky),
  SavedKind.note => (Icons.notes_rounded, yellow),
  SavedKind.image => (Icons.photo_outlined, lilac),
  SavedKind.password => (Icons.key_rounded, mint),
};

String _published(String value) {
  final date = DateTime.tryParse(value);
  return date == null
      ? value
      : '${date.day} ${months[date.month - 1]} ${date.year}';
}

class _CollectionCard extends StatelessWidget {
  const _CollectionCard({
    super.key,
    required this.item,
    required this.index,
    required this.onTap,
  });
  final SavedItem item;
  final int index;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context).colorScheme;
    final (icon, accent) = _appearance(item.kind);
    final String? image = item.kind == SavedKind.image
        ? item.value
        : item.preview?.thumbnail;
    final source = item.kind == SavedKind.link
        ? (item.preview?.site.isNotEmpty == true
              ? item.preview!.site
              : Uri.parse(item.value).host)
        : item.kind == SavedKind.note
        ? 'Note'
        : 'Image';
    final snippet = item.kind == SavedKind.note
        ? (item.value == item.title ? '' : item.value)
        : item.description;
    final card = Material(
      color: Color.alphaBlend(accent.withValues(alpha: .13), theme.surface),
      shape: RoundedRectangleBorder(
        side: BorderSide(
          color: Color.alphaBlend(
            accent.withValues(alpha: .27),
            theme.outlineVariant,
          ),
        ),
        borderRadius: BorderRadius.circular(20),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (image != null && image.isNotEmpty)
              _CardImage(
                value: image,
                ratio: item.kind == SavedKind.image ? 5 / 4 : 16 / 10,
              ),
            Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 8,
                children: [
                  Row(
                    spacing: 7,
                    children: [
                      DecoratedBox(
                        decoration: BoxDecoration(
                          color: accent,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.all(5),
                          child: Icon(icon, size: 15, color: ink),
                        ),
                      ),
                      Expanded(
                        child: Text(
                          source,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: body(12, color: theme.onSurfaceVariant),
                        ),
                      ),
                    ],
                  ),
                  Text(
                    item.title,
                    style: title(19),
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                  ),
                  if (snippet.isNotEmpty)
                    Text(
                      snippet,
                      style: body(13, color: theme.onSurfaceVariant),
                      maxLines: item.kind == SavedKind.note ? 7 : 4,
                      overflow: TextOverflow.ellipsis,
                    ),
                  if (item.preview?.author.isNotEmpty == true)
                    Text(
                      item.preview!.author,
                      style: body(11, color: theme.onSurfaceVariant),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
    if (MediaQuery.disableAnimationsOf(context)) return card;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: Duration(milliseconds: 220 + index.clamp(0, 5) * 30),
      curve: Curves.easeOutCubic,
      child: card,
      builder: (context, value, child) => Opacity(
        opacity: value,
        child: Transform.translate(
          offset: Offset(0, (1 - value) * 14),
          child: child,
        ),
      ),
    );
  }
}

class _CardImage extends StatefulWidget {
  const _CardImage({required this.value, required this.ratio});
  final String value;
  final double ratio;
  @override
  State<_CardImage> createState() => _CardImageState();
}

class _CardImageState extends State<_CardImage> {
  late Uint8List bytes = base64Decode(widget.value);

  @override
  void didUpdateWidget(covariant _CardImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.value != oldWidget.value) bytes = base64Decode(widget.value);
  }

  @override
  Widget build(BuildContext context) => AspectRatio(
    aspectRatio: widget.ratio,
    child: Image.memory(
      bytes,
      cacheWidth: 640,
      fit: BoxFit.cover,
      errorBuilder: (_, _, _) =>
          const Center(child: Icon(Icons.broken_image_outlined)),
    ),
  );
}
