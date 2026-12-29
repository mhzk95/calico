import 'dart:convert';

enum SavedKind { link, note, image, password }

class SavedItem {
  const SavedItem({
    required this.id,
    required this.kind,
    required this.title,
    required this.value,
    this.description = '',
    this.group = '',
    this.preview,
  });
  final String id, title, value, description, group;
  final SavedKind kind;
  final LinkMetadata? preview;
  Map<String, dynamic> toJson() => {
    'id': id,
    'kind': kind.name,
    'title': title,
    'value': value,
    if (description.isNotEmpty) 'description': description,
    if (group.isNotEmpty) 'group': group,
    if (preview != null) 'preview': preview,
  };
  factory SavedItem.read(Map<String, dynamic> data) {
    final item = SavedItem(
      id: data['id'],
      kind:
          SavedKind.values.where((k) => k.name == data['kind']).firstOrNull ??
          (throw const FormatException('Invalid collection item')),
      title: data['title'],
      value: data['value'],
      description: data['description'] ?? '',
      group: data['group'] ?? '',
      preview: data['preview'] == null
          ? null
          : LinkMetadata.read(data['preview']),
    );
    if (item.id.isEmpty ||
        item.value.isEmpty ||
        item.title.isEmpty ||
        (item.kind == SavedKind.link && webLink(item.value) == null) ||
        (item.kind == SavedKind.password && item.group.isEmpty)) {
      throw const FormatException('Invalid collection item');
    }
    if (item.kind == SavedKind.image) base64.normalize(item.value);
    return item;
  }
}

Uri? webLink(String text) {
  final uri = Uri.tryParse(text.trim());
  return uri != null &&
          ['http', 'https'].contains(uri.scheme) &&
          uri.host.isNotEmpty &&
          uri.userInfo.isEmpty
      ? uri
      : null;
}

class LinkMetadata {
  const LinkMetadata({
    this.title = '',
    this.description = '',
    this.site = '',
    this.author = '',
    this.published = '',
    this.type = '',
    this.thumbnail = '',
    this.resolvedUrl = '',
  });
  final String title,
      description,
      site,
      author,
      published,
      type,
      thumbnail,
      resolvedUrl;

  Map<String, String> toJson() => {
    'title': title,
    'description': description,
    'site': site,
    'author': author,
    'published': published,
    'type': type,
    'thumbnail': thumbnail,
    'resolvedUrl': resolvedUrl,
  }..removeWhere((_, value) => value.isEmpty);

  factory LinkMetadata.read(Map<String, dynamic> data) {
    if (data['thumbnail'] case final String encoded) base64.normalize(encoded);
    return LinkMetadata(
      title: data['title'] ?? '',
      description: data['description'] ?? '',
      site: data['site'] ?? '',
      author: data['author'] ?? '',
      published: data['published'] ?? '',
      type: data['type'] ?? '',
      thumbnail: data['thumbnail'] ?? '',
      resolvedUrl: data['resolvedUrl'] ?? '',
    );
  }
}
