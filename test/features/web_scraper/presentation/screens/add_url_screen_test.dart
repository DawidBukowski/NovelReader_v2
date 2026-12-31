import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:open_reader/features/web_scraper/presentation/providers/scraper_providers.dart';
import 'package:open_reader/features/web_scraper/presentation/screens/add_url_screen.dart';

void main() {
  final errorCases = [
    (
      'JavaScript or bot blocking',
      'Could not extract article content. The page may require JavaScript or block bots.',
      'Could not fetch content. This page may require JavaScript or block automated access.',
    ),
    (
      'invalid URL',
      ArgumentError(
        'URL must use HTTP(S), include a host, and not target a private IP.',
      ),
      'Please enter a valid public HTTP or HTTPS URL.',
    ),
    (
      'timeout',
      TimeoutException('Timed out fetching URL.'),
      'Fetching the page took too long. Please try again.',
    ),
    (
      'too many redirects',
      Exception('Too many redirects while fetching URL.'),
      'The page redirected too many times and could not be fetched.',
    ),
    (
      'non-HTML response',
      Exception('URL did not return HTML content.'),
      'The URL did not return an HTML page.',
    ),
    (
      'empty content',
      'Fetched page is empty.',
      'The page returned no content.',
    ),
    (
      'fallback error',
      'Unexpected failure',
      'Failed to fetch and save the article. Please try a different URL.',
    ),
  ];

  for (final (label, error, expectedMessage) in errorCases) {
    testWidgets('_friendlyError maps $label to clear English', (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            fetchAndSaveArticleUseCaseProvider.overrideWith(
              () => _FakeFetchAndSaveArticleUseCase(
                (_) async => throw error,
              ),
            ),
          ],
          child: const MaterialApp(home: AddUrlScreen()),
        ),
      );

      await tester.enterText(
        find.byType(TextFormField),
        'https://example.com/article',
      );
      await tester.tap(find.text('Fetch & Save'));
      await tester.pumpAndSettle();

      expect(find.text(expectedMessage), findsOneWidget);
    });
  }

  testWidgets('does not call setState when a failed fetch finishes after dispose',
      (tester) async {
    final result = Completer<int>();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          fetchAndSaveArticleUseCaseProvider.overrideWith(
            () => _FakeFetchAndSaveArticleUseCase((_) => result.future),
          ),
        ],
        child: const MaterialApp(home: AddUrlScreen()),
      ),
    );

    await tester.enterText(
      find.byType(TextFormField),
      'https://example.com/article',
    );
    await tester.tap(find.text('Fetch & Save'));
    await tester.pump();

    Navigator.of(tester.element(find.byType(AddUrlScreen))).pushReplacement(
      MaterialPageRoute<void>(
        builder: (_) => const Scaffold(body: Text('Another screen')),
      ),
    );
    await tester.pumpAndSettle();

    result.completeError(Exception('Unexpected failure'));
    await tester.pump();

    expect(tester.takeException(), isNull);
  });
}

class _FakeFetchAndSaveArticleUseCase extends FetchAndSaveArticleUseCase {
  _FakeFetchAndSaveArticleUseCase(this.action);

  final Future<int> Function(String url) action;

  @override
  void build() {}

  @override
  Future<int> fetchAndSave(String url) => action(url);
}
