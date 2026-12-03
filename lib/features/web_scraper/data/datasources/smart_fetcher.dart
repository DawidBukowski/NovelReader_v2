import 'package:sentry_flutter/sentry_flutter.dart';

import 'html_fetcher.dart';
import 'readability_parser.dart';
import 'webview_fetcher.dart';

/// Tries a fast HTTP fetch first; falls back to a headless WebView when the
/// HTTP response has too little extractable content (JS-rendered pages) or
/// when the server rejects the plain HTTP request outright.
class SmartFetcher {
  SmartFetcher({
    Future<String> Function(String url)? htmlFetch,
    Future<String> Function(String url)? webViewFetch,
  }) : _htmlFetch = htmlFetch ?? HtmlFetcher().fetch,
       _webViewFetch = webViewFetch ?? WebViewFetcher().fetch;

  final Future<String> Function(String url) _htmlFetch;
  final Future<String> Function(String url) _webViewFetch;

  Future<String> fetch(String url) async {
    final transaction = Sentry.startTransaction(
      'web_scraper.fetch',
      'task',
      bindToScope: true,
    );
    final uri = Uri.tryParse(url);
    if (uri != null && uri.host.isNotEmpty) {
      transaction.setData('url.host', uri.host);
    }

    try {
      final httpSpan = transaction.startChild(
        'http.fetch',
        description: 'HtmlFetcher',
      );
      try {
        final html = await _htmlFetch(url);
        final (_, body) = ReadabilityParser().parse(html);
        httpSpan.setData('body.length', body.length);
        // Below 300 characters, content is likely a JS-rendered page shell.
        if (body.length >= 300) {
          await httpSpan.finish(status: const SpanStatus.ok());
          await transaction.finish(status: const SpanStatus.ok());
          return html;
        }
        await httpSpan.finish(status: const SpanStatus.ok());
      } on ArgumentError catch (error) {
        httpSpan.throwable = error;
        await httpSpan.finish(status: const SpanStatus.internalError());
        rethrow;
      } catch (error) {
        httpSpan.throwable = error;
        await httpSpan.finish(status: const SpanStatus.internalError());
        Sentry.addBreadcrumb(
          Breadcrumb(
            category: 'web_scraper',
            message: 'HTTP fetch fell back to WebView',
            level: SentryLevel.info,
            data: {'host': uri?.host},
          ),
        );
      }

      final webViewSpan = transaction.startChild(
        'webview.fetch',
        description: 'WebViewFetcher',
      );
      try {
        final html = await _webViewFetch(url);
        await webViewSpan.finish(status: const SpanStatus.ok());
        await transaction.finish(status: const SpanStatus.ok());
        return html;
      } catch (error) {
        webViewSpan.throwable = error;
        await webViewSpan.finish(status: const SpanStatus.internalError());
        rethrow;
      }
    } catch (error) {
      transaction.throwable = error;
      await transaction.finish(status: const SpanStatus.internalError());
      rethrow;
    }
  }
}