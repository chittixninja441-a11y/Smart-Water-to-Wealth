import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'app/app_shell.dart';
import 'app/providers.dart';
import 'core/config/app_config.dart';
import 'core/theme/app_theme.dart';
import 'data/storage/preferences_store.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final prefsStore = await PreferencesStore.open();
  runApp(
    ProviderScope(
      overrides: [preferencesStoreProvider.overrideWithValue(prefsStore)],
      child: const SmartWasteToWealthApp(),
    ),
  );
}

class SmartWasteToWealthApp extends ConsumerWidget {
  const SmartWasteToWealthApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final themeMode = ref.watch(
      appPreferencesProvider.select((p) => p.themeMode),
    );
    return MaterialApp(
      title: '${AppConfig.appName} — ${AppConfig.developerName}',
      debugShowCheckedModeBanner: false,
      themeMode: themeMode,
      theme: AppTheme.light(),
      darkTheme: AppTheme.dark(),
      home: const AppRoot(),
    );
  }
}
