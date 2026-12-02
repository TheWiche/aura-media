import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import '../../../../core/constants/app_constants.dart';
import '../../../../core/services/native_platform_service.dart';
import '../../../../core/services/settings_service.dart';
import '../../../../core/services/share_intent_service.dart';
import '../../../../core/theme/aura_colors.dart';
import '../../../../core/theme/aura_dimensions.dart';
import '../../../../core/theme/aura_typography.dart';
import '../../../../shared/navigation/aura_bottom_navigation.dart';
import '../../../../shared/widgets/aura_logo.dart';
import '../../../settings/presentation/screens/settings_tab.dart';
import '../bloc/download_bloc.dart';
import '../bloc/download_event.dart';
import '../bloc/download_state.dart';
import 'completed_tab.dart';
import 'home_tab.dart';
import 'queue_tab.dart';

class MainScreen extends StatefulWidget {
  final ValueChanged<ThemeMode> onThemeModeChanged;

  const MainScreen({
    super.key,
    required this.onThemeModeChanged,
  });

  @override
  State<MainScreen> createState() => _MainScreenState();
}

class _MainScreenState extends State<MainScreen> with WidgetsBindingObserver {
  int _currentIndex = 0;
  final GlobalKey<HomeTabState> _homeTabKey = GlobalKey<HomeTabState>();
  late ThemeMode _selectedThemeMode;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _selectedThemeMode = SettingsService.instance.getThemeMode();

    ShareIntentService.instance.initialize(
      onUrlReceived: _openIncomingUrlInHome,
    );

    NativePlatformService.instance.setOpenMainUrlHandler(_openIncomingUrlInHome);
    NativePlatformService.instance.getMainOpenUrl().then((url) {
      if (url != null && url.isNotEmpty) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _openIncomingUrlInHome(url);
        });
      }
    });

    NativePlatformService.instance.setQuickActionHandler(_handleQuickAction);
    NativePlatformService.instance.getPendingQuickAction().then((action) {
      if (action != null && action.isNotEmpty) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _handleQuickAction(action);
        });
      }
    });
  }

  void _openIncomingUrlInHome(String url) {
    if (!mounted) return;
    setState(() {
      _currentIndex = 0;
    });
    _homeTabKey.currentState?.handleIncomingUrl(url);
  }

  void _handleQuickAction(String action) {
    if (!mounted) return;
    setState(() {
      _currentIndex = 0;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (action == 'paste_and_analyze') {
        _homeTabKey.currentState?.pasteAndAnalyzeFromClipboard();
      } else if (action == 'listen_music') {
        _homeTabKey.currentState?.openMusicRecognition();
      }
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted) {
      SettingsService.instance.reload();
      context.read<DownloadBloc>().add(const SyncTasksEvent());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    ShareIntentService.instance.dispose();
    super.dispose();
  }

  void _onTabSelected(int index) {
    setState(() {
      _currentIndex = index;
    });
  }

  void _handleThemeModeChanged(ThemeMode mode) {
    setState(() => _selectedThemeMode = mode);
    widget.onThemeModeChanged(mode);
  }

  @override
  Widget build(BuildContext context) {
    final tokens = AuraThemeTokens.of(context);

    return BlocBuilder<DownloadBloc, DownloadState>(
      builder: (context, state) {
        final activeCount = state.activeTasks.length;
        final completedCount = state.completedTasks.length;

        final screens = [
          HomeTab(
            key: _homeTabKey,
            onNavigateToQueue: () => _onTabSelected(1),
            onNavigateToSettings: () => _onTabSelected(3),
          ),
          QueueTab(onNavigateToHome: () => _onTabSelected(0)),
          const CompletedTab(),
          SettingsTab(
            currentThemeMode: _selectedThemeMode,
            onThemeModeChanged: _handleThemeModeChanged,
          ),
        ];

        return Scaffold(
          appBar: AppBar(
            titleSpacing: AuraDimensions.space5,
            title: Row(
              children: [
                const AuraLogo(size: 28),
                const SizedBox(width: AuraDimensions.space2),
                Text(
                  AppConstants.appName,
                  style: AuraTypography.headingMedium.copyWith(
                    color: tokens.textPrimary,
                  ),
                ),
              ],
            ),
            actions: [
              if (state.downloadingCount > 0)
                GestureDetector(
                  onTap: () => _onTabSelected(1),
                  child: Container(
                    margin: const EdgeInsets.only(right: AuraDimensions.space2),
                    padding: const EdgeInsets.symmetric(
                      horizontal: AuraDimensions.space3,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: tokens.primary.withValues(alpha: 0.14),
                      borderRadius: AuraDimensions.radiusFull,
                      border: Border.all(
                        color: tokens.primary.withValues(alpha: 0.35),
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        SizedBox(
                          width: 10,
                          height: 10,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: tokens.primary,
                          ),
                        ),
                        const SizedBox(width: 6),
                        Text(
                          '${state.downloadingCount} activas',
                          style: AuraTypography.metricSmall.copyWith(
                            color: tokens.primary,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              IconButton(
                tooltip: 'Analizar enlace copiado',
                onPressed: () => _handleQuickAction('paste_and_analyze'),
                icon: Icon(
                  Icons.content_paste_go_rounded,
                  color: tokens.textSecondary,
                ),
              ),
              IconButton(
                tooltip: 'Identificar canción',
                onPressed: () => _handleQuickAction('listen_music'),
                icon: Icon(
                  Icons.mic_rounded,
                  color: tokens.primary,
                ),
              ),
              IconButton(
                tooltip: 'Ajustes',
                onPressed: () => _onTabSelected(3),
                icon: Icon(
                  Icons.settings_outlined,
                  color: _currentIndex == 3
                      ? tokens.primary
                      : tokens.textSecondary,
                ),
              ),
              const SizedBox(width: AuraDimensions.space2),
            ],
          ),
          body: IndexedStack(
            index: _currentIndex,
            children: screens,
          ),
          bottomNavigationBar: AuraBottomNavigation(
            currentIndex: _currentIndex,
            activeCount: activeCount,
            completedCount: completedCount,
            onDestinationSelected: _onTabSelected,
          ),
        );
      },
    );
  }
}
