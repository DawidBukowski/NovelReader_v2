import 'dart:async';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:sentry_flutter/sentry_flutter.dart';

class HtmlFetcher {
  HtmlFetcher({
    http.Client? client,
    Future<List<InternetAddress>> Function(String host)? lookupHost,
    Duration timeout = const Duration(seconds: 20),
  }) : _client = client,
       _lookupHost = lookupHost ?? ((host) => InternetAddress.lookup(host)),
       _timeout = timeout;

  final http.Client? _client;
  final Future<List<InternetAddress>> Function(String host) _lookupHost;
  final Duration _timeout;

  static Uri validateUrl(String url) {
    final trimmedUrl = url.trim();
    final uri = Uri.tryParse(trimmedUrl);
    if (uri == null ||
        (uri.scheme.toLowerCase() != 'http' &&
            uri.scheme.toLowerCase() != 'https') ||
        uri.host.isEmpty ||
        uri.host.contains('%') ||
        _isNonPublicHostname(uri.host) ||
        _isNonPublicIpAddress(uri.host)) {
      throw ArgumentError(
        'URL must use HTTP(S), include a host, and not target a private IP.',
      );
    }
    return uri;
  }

  static bool _isNonPublicHostname(String host) {
    final normalizedHost = host.toLowerCase();
    final hostnameWithoutTrailingDots = normalizedHost.replaceFirst(
      RegExp(r'\.+$'),
      '',
    );
    if (hostnameWithoutTrailingDots == 'localhost' ||
        hostnameWithoutTrailingDots.endsWith('.localhost')) {
      return true;
    }

    final labels = hostnameWithoutTrailingDots.split('.');
    final numericOrHexLabel = RegExp(r'^(?:[0-9]+|0x[0-9a-f]+)$');
    if (!labels.every(numericOrHexLabel.hasMatch)) return false;

    final address = InternetAddress.tryParse(hostnameWithoutTrailingDots);
    if (address == null || address.type != InternetAddressType.IPv4) {
      return true;
    }

    final octets = address.rawAddress;
    return labels.length != 4 ||
        normalizedHost != hostnameWithoutTrailingDots ||
        !labels.every(
          (label) => RegExp(r'^(0|[1-9][0-9]*)$').hasMatch(label),
        ) ||
        labels.asMap().entries.any(
          (entry) => entry.value != octets[entry.key].toString(),
        );
  }

  static bool _isNonPublicIpAddress(String host) {
    var address = host.toLowerCase();
    if (address.startsWith('[') && address.endsWith(']')) {
      address = address.substring(1, address.length - 1);
    }

    final zoneIndex = address.indexOf('%');
    if (zoneIndex != -1) address = address.substring(0, zoneIndex);
    final ipAddress = InternetAddress.tryParse(address);
    if (ipAddress == null) return false;

    final bytes = ipAddress.rawAddress;
    if (bytes.length == 4) return _isNonPublicIpv4(bytes);

    if (bytes.every((part) => part == 0) ||
        (bytes.take(15).every((part) => part == 0) && bytes.last == 1)) {
      return true;
    }
    if ((bytes[0] & 0xfe) == 0xfc ||
        ((bytes[0] & 0xff) == 0xfe && (bytes[1] & 0xc0) == 0x80)) {
      return true;
    }
    if (bytes[0] == 0xfe && (bytes[1] & 0xc0) == 0xc0) return true;
    if (bytes[0] == 0x20 &&
        bytes[1] == 0x01 &&
        bytes[2] == 0x0d &&
        bytes[3] == 0xb8) {
      return true;
    }

    final isIpv4Mapped =
        bytes.take(10).every((part) => part == 0) &&
        bytes[10] == 0xff &&
        bytes[11] == 0xff;
    final isIpv4Compatible = bytes.take(12).every((part) => part == 0);
    if (isIpv4Mapped || isIpv4Compatible) {
      return _isNonPublicIpv4(bytes.sublist(12));
    }

    final isIpv4Translated =
        bytes.take(8).every((part) => part == 0) &&
        bytes[8] == 0xff &&
        bytes[9] == 0xff &&
        bytes[10] == 0 &&
        bytes[11] == 0;
    if (isIpv4Translated) return _isNonPublicIpv4(bytes.sublist(12));

    final isNat64 =
        bytes[0] == 0x00 &&
        bytes[1] == 0x64 &&
        bytes[2] == 0xff &&
        bytes[3] == 0x9b &&
        bytes.sublist(4, 12).every((part) => part == 0);
    if (isNat64) return _isNonPublicIpv4(bytes.sublist(12));

    if (bytes[0] == 0x20 && bytes[1] == 0x02) {
      return _isNonPublicIpv4(bytes.sublist(2, 6));
    }
    return (bytes[0] & 0xe0) != 0x20;
  }

  static bool _isNonPublicIpv4(List<int> address) {
    final first = address[0];
    final second = address[1];
    final third = address[2];
    return first == 0 ||
        first == 10 ||
        first == 127 ||
        (first == 100 && second >= 64 && second <= 127) ||
        (first == 169 && second == 254) ||
        (first == 172 && second >= 16 && second <= 31) ||
        (first == 192 &&
            ((second == 0 && third == 0) ||
                (second == 0 && third == 2) ||
                second == 168 ||
                (second == 88 && third == 99))) ||
        (first == 198 &&
            (second == 18 ||
                second == 19 ||
                (second == 51 && third == 100))) ||
        (first == 203 && second == 0 && third == 113) ||
        first >= 224;
  }

  static Future<void> validatePublicHost(
    String host, {
    Future<List<InternetAddress>> Function(String host)? lookupHost,
  }) async {
    if (InternetAddress.tryParse(host) != null) return;
    final resolveHost =
        lookupHost ?? ((host) => InternetAddress.lookup(host));
    final addresses = await resolveHost(host);
    if (addresses.isEmpty || addresses.any(_isNonPublicResolvedAddress)) {
      throw ArgumentError(
        'URL host must resolve only to public IP addresses.',
      );
    }
  }

  static bool _isNonPublicResolvedAddress(InternetAddress address) {
    final bytes = address.rawAddress;
    if (bytes.length == 4) return _isNonPublicIpv4(bytes);
    return _isNonPublicIpAddress(address.address);
  }

  Future<String> fetch(String url) async {
    var uri = validateUrl(url);
    late http.Response response;
    final ownsClient = _client == null;
    final http.Client client = ownsClient
        ? SentryHttpClient(client: http.Client())
        : _client!;
    final stopwatch = Stopwatch()..start();
    Duration remainingTimeout() {
      final remaining = _timeout - stopwatch.elapsed;
      if (remaining.inMicroseconds <= 0) {
        throw TimeoutException('Timed out fetching URL.');
      }
      return remaining;
    }

    try {
      for (var redirects = 0; ; redirects++) {
        await validatePublicHost(uri.host, lookupHost: _lookupHost)
            .timeout(remainingTimeout());
        final request = http.Request('GET', uri)
          ..followRedirects = false
          ..headers.addAll({
            'User-Agent':
                'Mozilla/5.0 (Windows NT 10.0; Win64; x64) '
                'AppleWebKit/537.36 (KHTML, like Gecko) '
                'Chrome/124.0.0.0 Safari/537.36',
            'Accept':
                'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
            'Accept-Language': 'en-US,en;q=0.9',
            'Cache-Control': 'no-cache',
          });
        final streamedResponse = await client
            .send(request)
            .timeout(remainingTimeout());
        response = await http.Response.fromStream(streamedResponse)
            .timeout(remainingTimeout());

        final location = response.headers['location'];
        if (![301, 302, 303, 307, 308].contains(response.statusCode) ||
            location == null) {
          break;
        }
        if (redirects >= 5) {
          throw Exception('Too many redirects while fetching URL.');
        }
        uri = validateUrl(uri.resolve(location).toString());
      }

      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw Exception('Failed to fetch URL (HTTP ${response.statusCode})');
      }

      final contentType = response.headers['content-type'] ?? '';
      if (!contentType.toLowerCase().contains('text/html')) {
        throw Exception('URL did not return HTML content.');
      }

      if (response.body.trim().isEmpty) {
        throw Exception('Fetched page is empty.');
      }

      return response.body;
    } finally {
      if (ownsClient) client.close();
    }
  }
}