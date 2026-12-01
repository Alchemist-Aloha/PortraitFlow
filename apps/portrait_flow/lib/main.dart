import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'camera_screen.dart';
import 'editor_screen.dart';
import 'export_screen.dart';
import 'home_screen.dart';
import 'studio.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const PortraitFlow());
}

class PortraitFlow extends StatefulWidget {
  const PortraitFlow({super.key});

  @override
  State<PortraitFlow> createState() => _PortraitFlowState();
}

class _PortraitFlowState extends State<PortraitFlow> {
  late Future<LocalProjects> _opening = LocalProjects.open();
  final _router = GoRouter(
    routes: [
      GoRoute(path: '/', builder: (_, _) => const HomeScreen()),
      GoRoute(
        path: '/camera',
        redirect: (_, state) => state.extra is DocumentPreset ? null : '/',
        builder: (_, state) =>
            CameraScreen(preset: state.extra! as DocumentPreset),
      ),
      GoRoute(
        path: '/edit/:id',
        builder: (_, state) => StoredEditorScreen(
          key: ValueKey(state.pathParameters['id']),
          id: state.pathParameters['id']!,
          instant: state.extra is OpenPortrait
              ? state.extra! as OpenPortrait
              : null,
        ),
      ),
      GoRoute(
        path: '/export',
        redirect: (_, state) => state.extra is ExportPortrait ? null : '/',
        builder: (_, state) {
          final job = state.extra! as ExportPortrait;
          return ExportScreen(
            presetName: job.preset.name,
            photoSize: job.preset.size,
            renderPhoto: job.render,
            printOnOpen: job.printOnOpen,
          );
        },
      ),
    ],
  );

  @override
  void dispose() {
    _router.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<LocalProjects>(
    future: _opening,
    builder: (context, snapshot) {
      if (snapshot.data case final store?) {
        return ProviderScope(
          overrides: [projectsProvider.overrideWithValue(store)],
          child: MaterialApp.router(
            title: 'PortraitFlow',
            theme: _theme(Brightness.light),
            darkTheme: _theme(Brightness.dark),
            debugShowCheckedModeBanner: false,
            routerConfig: _router,
          ),
        );
      }
      return MaterialApp(
        title: 'PortraitFlow',
        theme: _theme(Brightness.light),
        darkTheme: _theme(Brightness.dark),
        debugShowCheckedModeBanner: false,
        home: Scaffold(
          body: Center(
            child: snapshot.hasError
                ? Padding(
                    padding: const EdgeInsets.all(20),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Text(
                          'Could not open local project storage. Check that this app can write to local storage.',
                        ),
                        const SizedBox(height: 12),
                        FilledButton(
                          onPressed: () =>
                              setState(() => _opening = LocalProjects.open()),
                          child: const Text('Retry'),
                        ),
                      ],
                    ),
                  )
                : const CircularProgressIndicator(
                    semanticsLabel: 'Opening local projects',
                  ),
          ),
        ),
      );
    },
  );
}

ThemeData _theme(Brightness brightness) {
  final colors = ColorScheme.fromSeed(
    seedColor: const Color(0xff2b5b84),
    brightness: brightness,
    dynamicSchemeVariant: DynamicSchemeVariant.neutral,
  );
  final theme = ThemeData(
    colorScheme: colors,
    fontFamily: 'Inter',
    useMaterial3: true,
  );
  final typography = theme.textTheme.apply(
    fontFeatures: [const FontFeature.tabularFigures()],
  );
  return theme.copyWith(
    textTheme: typography,
    appBarTheme: AppBarThemeData(
      backgroundColor: colors.surface,
      surfaceTintColor: Colors.transparent,
      titleTextStyle: typography.titleLarge?.copyWith(
        color: colors.onSurface,
        fontWeight: FontWeight.w700,
      ),
    ),
    inputDecorationTheme: InputDecorationThemeData(
      filled: true,
      fillColor: colors.surfaceContainerLowest,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: BorderSide(color: colors.outlineVariant),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: BorderSide(color: colors.outlineVariant),
      ),
    ),
  );
}
