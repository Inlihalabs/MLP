import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../localization/app_localizations.dart';
import '../theme/app_dimensions.dart';

class FoundationScreen extends StatelessWidget {
  const FoundationScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final localizations = context.watch<AppLocalizations>();

    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final textTheme = theme.textTheme;

    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(AppDimensions.spacingXl),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.check_circle_outline,
                  size: 64,
                  color: colorScheme.primary,
                ),
                const SizedBox(height: AppDimensions.spacingXl),
                Text(
                  localizations.t('app.name'),
                  style: textTheme.headlineMedium,
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: AppDimensions.spacingMd),
                Text(
                  localizations.t('foundation.title'),
                  style: textTheme.titleMedium,
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: AppDimensions.spacingSm),
                Text(
                  localizations.t('app.tagline'),
                  style: textTheme.bodyMedium,
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: AppDimensions.spacingXxl),
                Text(
                  localizations.t('common.language'),
                  style: textTheme.labelLarge,
                ),
                const SizedBox(height: AppDimensions.spacingSm),
                SegmentedButton<String>(
                  segments: const [
                    ButtonSegment(value: 'en', label: Text('English')),
                    ButtonSegment(value: 'vi', label: Text('Tiếng Việt')),
                  ],
                  selected: {localizations.currentLanguageCode},
                  onSelectionChanged: (selection) async {
                    await localizations.setLocale(Locale(selection.first));
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
