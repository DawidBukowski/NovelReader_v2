import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:open_reader/features/web_scraper/data/datasources/html_fetcher.dart';
import 'package:open_reader/features/web_scraper/data/datasources/smart_fetcher.dart';
import 'package:open_reader/features/web_scraper/data/datasources/webview_fetcher.dart';

void main() {
  test('downloads HTML from the requested URL', () async {
    final client = MockClient((request) async {
      expect(request.url, Uri.parse('https://example.com/article'));
      return http.Response(
        '<html><body>Article content</body></html>',
        200,
        headers: {'content-type': 'text/html; charset=utf-8'},
      );
    });
    addTearDown(client.close);

    final result = await HtmlFetcher(
      client: client,
      lookupHost: _publicLookup,
    ).fetch('  https://example.com/article  ');

    expect(result, '<html><body>Article content</body></html>');
  });

  group('HtmlFetcher URL validation', () {
    test('accepts HTTP and HTTPS URLs with a host', () {
      expect(
        HtmlFetcher.validateUrl('http://example.com').scheme,
        'http',
      );
      expect(
        HtmlFetcher.validateUrl('https://example.com/article').host,
        'example.com',
      );
      expect(
        HtmlFetcher.validateUrl('  https://example.com/article  ').host,
        'example.com',
      );
      expect(
        HtmlFetcher.validateUrl('http://8.8.8.8').host,
        '8.8.8.8',
      );
    });

    test('rejects malformed, non-HTTP, and hostless URLs', () {
      for (final url in [
        'not a URL',
        'ftp://example.com',
        'http://',
        'https:example.com',
      ]) {
        expect(() => HtmlFetcher.validateUrl(url), throwsArgumentError);
      }
    });

    test('rejects private and local IP addresses', () {
      for (final url in [
        'http://10.0.0.1',
        'http://172.16.0.1',
        'http://192.168.1.1',
        'http://127.0.0.1',
        'http://169.254.1.1',
        'http://[::1]',
        'http://[::]',
        'http://[fc00::1]',
        'http://[fe80::1]',
        'http://[fec0::1]',
        'http://[2001:db8::1]',
        'http://[::ffff:192.168.1.1]',
        'http://[::ffff:0:127.0.0.1]',
        'http://[64:ff9b::127.0.0.1]',
        'http://[2002:7f00:0001::]',
        'http://localhost',
        'http://sub.localhost',
        'http://localhost.',
        'http://127.0.0.1.',
        'http://0177.0.0.1',
        'http://127.1',
        'http://2130706433',
        'http://0x7f.0.0.1',
        'http://[fe80::1%25eth0]',
        'http://192.0.2.1',
        'http://198.18.0.1',
        'http://203.0.113.1',
        'http://224.0.0.1',
        'http://255.255.255.255',
      ]) {
        expect(() => HtmlFetcher.validateUrl(url), throwsArgumentError);
      }
    });

    test('SmartFetcher rejects invalid URLs before fallback', () async {
      await expectLater(
        SmartFetcher().fetch('ftp://example.com'),
        throwsArgumentError,
      );
      await expectLater(
        SmartFetcher().fetch('http://127.0.0.1'),
        throwsArgumentError,
      );
    });

    test('HtmlFetcher rejects invalid URLs before making a request', () async {
      await expectLater(
        HtmlFetcher().fetch('not a URL'),
        throwsArgumentError,
      );
    });

    test('rejects hostnames that resolve to any non-public address', () async {
      var requests = 0;
      final client = MockClient((_) async {
        requests++;
        return http.Response(
          '<html>Should not be requested</html>',
          200,
          headers: {'content-type': 'text/html'},
        );
      });
      addTearDown(client.close);

      await expectLater(
        HtmlFetcher(
          client: client,
          lookupHost: (_) async => [
            InternetAddress.tryParse('93.184.216.34')!,
            InternetAddress.tryParse('127.0.0.1')!,
          ],
        ).fetch('https://example.com/article'),
        throwsArgumentError,
      );
      expect(requests, 0);
    });

    test(
      'WebViewFetcher rejects invalid URLs before creating a WebView',
      () async {
        await expectLater(
          WebViewFetcher().fetch('http://localhost'),
          throwsArgumentError,
        );
      },
    );

    test('HTTP redirects to private addresses are rejected', () async {
      var requests = 0;
      final client = MockClient((request) async {
        requests++;
        return http.Response(
          '',
          302,
          headers: {'location': 'http://127.0.0.1/'},
        );
      });
      addTearDown(client.close);

      await expectLater(
        HtmlFetcher(
          client: client,
          lookupHost: _publicLookup,
        ).fetch('https://example.com/article'),
        throwsArgumentError,
      );
      expect(requests, 1);
    });

    test('rechecks DNS results for redirect hosts', () async {
      var requests = 0;
      final client = MockClient((_) async {
        requests++;
        return http.Response(
          '',
          302,
          headers: {'location': 'http://internal.example/'},
        );
      });
      addTearDown(client.close);

      await expectLater(
        HtmlFetcher(
          client: client,
          lookupHost: (host) async => [
            InternetAddress.tryParse(
              host == 'example.com' ? '93.184.216.34' : '10.0.0.1',
            )!,
          ],
        ).fetch('https://example.com/article'),
        throwsArgumentError,
      );
      expect(requests, 1);
    });
  });

  group('HtmlFetcher response handling', () {
    for (final statusCode in [404, 500]) {
      test('throws for HTTP $statusCode', () async {
        final client = MockClient(
          (_) async => http.Response(
            '<html>Error</html>',
            statusCode,
            headers: {'content-type': 'text/html'},
          ),
        );
        addTearDown(client.close);

        await expectLater(
          HtmlFetcher(
            client: client,
            lookupHost: _publicLookup,
          ).fetch('https://example.com/article'),
          throwsA(
            isA<Exception>().having(
              (error) => error.toString(),
              'message',
              contains('HTTP $statusCode'),
            ),
          ),
        );
      });
    }

    test('throws when the HTML response is empty', () async {
      final client = MockClient(
        (_) async => http.Response(
          ' \n\t',
          200,
          headers: {'content-type': 'text/html'},
        ),
      );
      addTearDown(client.close);

      await expectLater(
        HtmlFetcher(
          client: client,
          lookupHost: _publicLookup,
        ).fetch('https://example.com/article'),
        throwsA(
          isA<Exception>().having(
            (error) => error.toString(),
            'message',
            contains('Fetched page is empty.'),
          ),
        ),
      );
    });

    test('follows a successful redirect with a relative location', () async {
      final requests = <Uri>[];
      final client = MockClient((request) async {
        requests.add(request.url);
        if (request.url.path == '/article') {
          return http.Response(
            '',
            301,
            headers: {'location': '/final'},
          );
        }
        return http.Response(
          '<html><body>Article content</body></html>',
          200,
          headers: {'content-type': 'text/html'},
        );
      });
      addTearDown(client.close);

      final result = await HtmlFetcher(
        client: client,
        lookupHost: _publicLookup,
      ).fetch('https://example.com/article');

      expect(result, '<html><body>Article content</body></html>');
      expect(requests, [
        Uri.parse('https://example.com/article'),
        Uri.parse('https://example.com/final'),
      ]);
    });

    test('throws after the redirect limit is exceeded', () async {
      var requests = 0;
      final client = MockClient((_) async {
        requests++;
        return http.Response(
          '',
          302,
          headers: {'location': '/redirect-$requests'},
        );
      });
      addTearDown(client.close);

      await expectLater(
        HtmlFetcher(
          client: client,
          lookupHost: _publicLookup,
        ).fetch('https://example.com/article'),
        throwsA(
          isA<Exception>().having(
            (error) => error.toString(),
            'message',
            contains('Too many redirects'),
          ),
        ),
      );
      expect(requests, 6);
    });

    for (final contentType in ['application/json', 'application/pdf']) {
      test('rejects $contentType responses', () async {
        final client = MockClient(
          (_) async => http.Response(
            'not HTML',
            200,
            headers: {'content-type': contentType},
          ),
        );
        addTearDown(client.close);

        await expectLater(
          HtmlFetcher(
            client: client,
            lookupHost: _publicLookup,
          ).fetch('https://example.com/article'),
          throwsA(
            isA<Exception>().having(
              (error) => error.toString(),
              'message',
              contains('URL did not return HTML content.'),
            ),
          ),
        );
      });
    }

    test('times out when the HTTP response takes too long', () async {
      final client = MockClient((_) async {
        await Future<void>.delayed(const Duration(milliseconds: 50));
        return http.Response(
          '<html><body>Article</body></html>',
          200,
          headers: {'content-type': 'text/html'},
        );
      });
      addTearDown(client.close);

      await expectLater(
        HtmlFetcher(
          client: client,
          lookupHost: _publicLookup,
          timeout: const Duration(milliseconds: 5),
        ).fetch('https://example.com/article'),
        throwsA(isA<TimeoutException>()),
      );
    });
  });

  group('SmartFetcher fallback', () {
    test('uses WebView when the HTTP fetch fails', () async {
      var webViewCalled = false;
      final fetcher = SmartFetcher(
        htmlFetch: (_) async => throw Exception('HTTP fetch failed'),
        webViewFetch: (_) async {
          webViewCalled = true;
          return 'WebView content';
        },
      );

      expect(
        await fetcher.fetch('https://example.com/article'),
        'WebView content',
      );
      expect(webViewCalled, isTrue);
    });

    test('uses WebView when extracted content is too short', () async {
      var webViewCalled = false;
      final fetcher = SmartFetcher(
        htmlFetch: (_) async =>
            '<html><body><p>${'article text ' * 15}</p></body></html>',
        webViewFetch: (_) async {
          webViewCalled = true;
          return 'Rendered content';
        },
      );

      expect(
        await fetcher.fetch('https://example.com/article'),
        'Rendered content',
      );
      expect(webViewCalled, isTrue);
    });
  });
}

Future<List<InternetAddress>> _publicLookup(String host) async {
  expect(host, 'example.com');
  return [InternetAddress.tryParse('93.184.216.34')!];
}
