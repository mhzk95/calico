import 'dart:convert';
import 'dart:io';
import 'dart:typed_data' show BytesBuilder;

import 'package:flutter/services.dart';
import 'package:html/parser.dart' as html;

import 'collection_item.dart';
import 'device.dart';

bool _publicAddress(InternetAddress address) {
  final b = address.rawAddress;
  if (b.length == 16) {
    return b[0] & 0xe0 == 0x20 && !(b[0] == 0x20 && b[1] == 2);
  }
  return ![0, 10, 127].contains(b[0]) &&
      b[0] < 224 &&
      !(b[0] == 169 && b[1] == 254) &&
      !(b[0] == 172 && b[1] >= 16 && b[1] <= 31) &&
      !(b[0] == 192 && b[1] == 168) &&
      !(b[0] == 100 && b[1] >= 64 && b[1] <= 127);
}

class _PreviewClient {
  final client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 4)
    ..userAgent =
        'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 '
        '(KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36';

  _PreviewClient() {
    client.findProxy = (_) => 'DIRECT';
    client.connectionFactory = (uri, _, _) async {
      if (uri.userInfo.isNotEmpty || ![80, 443].contains(uri.port)) {
        throw const FormatException();
      }
      final addresses = await InternetAddress.lookup(uri.host);
      if (addresses.isEmpty || !addresses.every(_publicAddress)) {
        throw const FormatException();
      }
      // Try IPv4 first on mobile networks with incomplete IPv6 routing.
      addresses.sort(
        (a, b) => a.rawAddress.length.compareTo(b.rawAddress.length),
      );
      final connection = await Socket.startConnect(addresses.first, uri.port);
      if (uri.scheme == 'http') return connection;
      final secured = connection.socket.then((socket) async {
        try {
          return await SecureSocket.secure(socket, host: uri.host);
        } catch (_) {
          socket.destroy();
          rethrow;
        }
      });
      return ConnectionTask.fromSocket(secured, connection.cancel);
    };
  }

  Future<({Uri uri, Uint8List bytes, ContentType? contentType})?> get(
    Uri uri, {
    required bool image,
  }) async {
    var target = uri;
    for (var i = 0; i < 6; i++) {
      // Validate every redirect before opening a socket.
      if (webLink(target.toString()) == null) return null;
      final req = await client.getUrl(target);
      req.followRedirects = false;
      req.persistentConnection = false;
      req.headers.set(
        HttpHeaders.acceptHeader,
        image ? 'image/*' : 'text/html,application/xhtml+xml',
      );
      final response = await req.close();
      if (response.isRedirect) {
        final next = response.headers.value('location');
        if (next == null) return null;
        target = target.resolve(next);
        continue;
      }
      final type = response.headers.contentType;
      final mime = type?.mimeType;
      if (response.statusCode != 200 ||
          (image
              ? mime?.startsWith('image/') != true
              : mime != null &&
                    mime != 'text/html' &&
                    mime != 'application/xhtml+xml')) {
        return null;
      }
      final bytes = BytesBuilder(copy: false);
      final limit = image ? 2 * 1024 * 1024 : 512 * 1024;
      if (image && response.contentLength > limit) return null;
      await for (final chunk in response) {
        final remaining = limit - bytes.length;
        if (chunk.length >= remaining) {
          if (image) return null;
          bytes.add(chunk.sublist(0, remaining));
          break;
        }
        bytes.add(chunk);
      }
      return (uri: target, bytes: bytes.takeBytes(), contentType: type);
    }
    return null;
  }
}

({LinkMetadata metadata, Uri? image}) parseLinkMetadata(
  String content,
  Uri uri,
) {
  final doc = html.parse(content);
  final tags = <String, String>{};
  for (final node in doc.querySelectorAll('meta')) {
    final key =
        (node.attributes['property'] ??
                node.attributes['name'] ??
                node.attributes['itemprop'])
            ?.toLowerCase();
    final value = node.attributes['content']?.trim();
    if (key != null && value != null && value.isNotEmpty) {
      tags.putIfAbsent(key, () => value);
    }
  }
  String field(List<String?> candidates, int limit) {
    final value = candidates
        .whereType<String>()
        .map((s) => s.trim())
        .firstWhere((s) => s.isNotEmpty, orElse: () => '');
    return String.fromCharCodes(
      value.replaceAll(RegExp(r'\s+'), ' ').runes.take(limit),
    );
  }

  final structured = <String, Object?>{};
  for (final node in doc.querySelectorAll(
    'script[type="application/ld+json"]',
  )) {
    try {
      final data = jsonDecode(node.text);
      final rows = data is List
          ? data
          : data is Map && data['@graph'] is List
          ? data['@graph'] as List
          : [data];
      for (final row in rows.whereType<Map<String, dynamic>>()) {
        if (row.containsKey('headline') || row.containsKey('datePublished')) {
          structured.addAll(row);
          break;
        }
      }
      if (structured.isNotEmpty) break;
    } on FormatException {
      continue;
    }
  }
  String? string(Object? v) => v is String ? v : null;
  Object? author = structured['author'];
  if (author is List) author = author.firstOrNull;
  Object? image = structured['image'];
  if (image is List) image = image.firstOrNull;
  if (image is Map) image = image['url'];
  final picture = field([
    tags['og:image:secure_url'],
    tags['og:image'],
    tags['og:image:url'],
    tags['twitter:image'],
    tags['twitter:image:src'],
    string(image),
  ], 2048);
  final metadata = LinkMetadata(
    title: field([
      tags['og:title'],
      tags['twitter:title'],
      string(structured['headline']),
      doc.querySelector('title')?.text,
      doc.querySelector('h1')?.text,
    ], 200),
    description: field([
      tags['og:description'],
      tags['twitter:description'],
      tags['description'],
      string(structured['description']),
    ], 850),
    site: field([tags['og:site_name'], tags['application-name']], 100),
    author: field([
      tags['author'],
      string(author is Map ? author['name'] : author),
      tags['twitter:creator'],
    ], 120),
    published: field([
      tags['article:published_time'],
      string(structured['datePublished']),
    ], 60),
    type: field([tags['og:type'], string(structured['@type'])], 60),
    resolvedUrl: uri.toString(),
  );
  final base = doc.querySelector('base[href]')?.attributes['href'];
  final imageBase = base == null ? uri : uri.resolve(base);
  return (
    metadata: metadata,
    image: picture.isEmpty
        ? null
        : webLink(imageBase.resolve(picture).toString()),
  );
}

Future<LinkMetadata?> linkPreview(Uri uri) async {
  final request = _PreviewClient();
  try {
    final page = await request
        .get(uri, image: false)
        .timeout(const Duration(seconds: 8));
    if (page == null) return null;
    final charset = page.contentType?.charset;
    final encoding = Encoding.getByName(charset);
    final result = parseLinkMetadata(
      encoding == null || encoding == utf8
          ? utf8.decode(page.bytes, allowMalformed: true)
          : encoding.decode(page.bytes),
      page.uri,
    );
    if (result.image case final picture?) {
      try {
        final artwork = await request
            .get(picture, image: true)
            .timeout(const Duration(seconds: 3));
        if (artwork != null) {
          final thumbnail = await device.invokeMethod<Uint8List>(
            'compressLinkArtwork',
            artwork.bytes,
          );
          if (thumbnail != null) {
            return LinkMetadata.read({
              ...result.metadata.toJson(),
              'thumbnail': base64Encode(thumbnail),
            });
          }
        }
      } on Exception {
        // The text preview is still useful when the image is unavailable.
      }
    }
    return result.metadata;
  } on Exception {
    return null;
  } finally {
    request.client.close(force: true);
  }
}
