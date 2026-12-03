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
    final tx = Sentry.startTransaction(
      'web_scraper.fetch',
      'task',
      bindToScope: true,
    );
    final uri = Uri.tryParse(url);
    if (uri != null && uri.host.isNotEmpty) {
      tx.setData('url.host', uri.host);
    }

    try {
      final httpSpan = tx.startChild('http.fetch', description: 'HtmlFetcher');
      try {
        final html = await HtmlFetcher().fetch(url);
        final (_, body) = ReadabilityParser().parse(html);
        httpSpan.setData('body.length', body.length);
        // 300-char threshold: below this the content is likely a shell page
        // with no real article text (e.g. a JS-only SPA or a bot-detection wall).
        if (body.length >= 300) {
          await httpSpan.finish(status: const SpanStatus.ok());
          await tx.finish(status: const SpanStatus.ok());
          return html;
        }
        await httpSpan.finish(status: const SpanStatus.ok());
      } catch (e) {
        httpSpan.throwable = e;
        await httpSpan.finish(status: const SpanStatus.internalError());
        Sentry.addBreadcrumb(Breadcrumb(
          category: 'web_scraper',
          message: 'HTTP fetch fell back to WebView',
          level: SentryLevel.info,
          data: {'host': uri?.host},
        ));
      }

      final webviewSpan =
          tx.startChild('webview.fetch', description: 'WebViewFetcher');
      try {
        final html = await WebViewFetcher().fetch(url);
        await webviewSpan.finish(status: const SpanStatus.ok());
        await tx.finish(status: const SpanStatus.ok());
        return html;
      } catch (e) {
        webviewSpan.throwable = e;
        await webviewSpan.finish(status: const SpanStatus.internalError());
        rethrow;
      }
    } catch (e) {
      tx.throwable = e;
      await tx.finish(status: const SpanStatus.internalError());
      rethrow;
    }
  }
}