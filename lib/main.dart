import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app.dart';
import 'core/core.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  LocalStore store;
  try {
    store = await FileLocalStore.openDefault();
  } catch (_) {
    store = MemoryLocalStore();
  }

  runApp(
    ProviderScope(
      overrides: <Override>[
        localStoreProvider.overrideWithValue(store),
      ],
      child: const FuckUestcApp(enableAutoUpdateCheck: true),
    ),
  );
}
