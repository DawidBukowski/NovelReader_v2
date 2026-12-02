// lib/main.dart
// =============================================================================

// lib/main.dart

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sentry_flutter/sentry_flutter.dart';

import 'core/router/app_router.dart';

Future<void> main() async {
  await SentryFlutter.init(
    (options) {
      options.dsn = const String.fromEnvironment(
        'SENTRY_DSN',
        defaultValue:
            'https://e9afe3d6892a0d81ed5feba5ff50c554@o4512492301844480.ingest.de.sentry.io/4512531367329872',
      );
      options.sendDefaultPii = true;
      options.environment = const String.fromEnvironment(
        'SENTRY_ENVIRONMENT',
        defaultValue: kReleaseMode ? 'production' : 'development',
      );
      // Sample 100% of traces locally for verification, and 10% in release builds.
      options.tracesSampleRate = kReleaseMode ? 0.1 : 1.0;
    },
    // ✅ runApp() fires immediately — Flutter draws its first frame.
    // AudioService initialises lazily inside audioHandlerProvider.
    appRunner: () => runApp(
      SentryWidget(
        child: const ProviderScope(child: OpenReaderApp()),
      ),
    ),
  );
}

class OpenReaderApp extends ConsumerWidget {
  const OpenReaderApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final router = ref.watch(appRouterProvider);
    return MaterialApp.router(
      title: 'OpenReader',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF5B4CF5),
        ),
        useMaterial3: true,
      ),
      routerConfig: router,
    );
  }
}