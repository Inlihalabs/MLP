import 'package:flutter/material.dart';

import '../localization/app_localizations.dart';

class StartupErrorScreen extends StatelessWidget {
  const StartupErrorScreen({
    super.key,
    this.localizations,
    required this.onRetry,
  });

  final AppLocalizations? localizations;

  final VoidCallback onRetry;

  String _translate(String key, String fallback) {
    final localization = localizations;

    if (localization == null || !localization.isInitialized) {
      return fallback;
    }

    final translated = localization.t(key);

    return translated == key ? fallback : translated;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.error_outline,
                  size: 64,
                  color: theme.colorScheme.error,
                ),
                const SizedBox(height: 24),
                Text(
                  _translate('startup.error_title', 'Unable to start'),
                  style: theme.textTheme.headlineSmall,
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 12),
                Text(
                  _translate(
                    'startup.error_message',
                    'The application could not start. '
                        'Please try again.',
                  ),
                  style: theme.textTheme.bodyMedium,
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 24),
                FilledButton.icon(
                  onPressed: onRetry,
                  icon: const Icon(Icons.refresh),
                  label: Text(_translate('startup.retry', 'Try again')),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
