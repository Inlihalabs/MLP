import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../localization/app_localizations.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final localizations = context.watch<AppLocalizations>();

    return Scaffold(
      appBar: AppBar(title: Text(localizations.t('navigation.settings'))),
      body: const SafeArea(child: SizedBox.expand()),
    );
  }
}
