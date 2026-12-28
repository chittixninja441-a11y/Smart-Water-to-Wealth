import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/config/app_config.dart';
import '../core/constants/protocol_constants.dart';
import '../core/theme/app_theme.dart';
import '../data/services/windows_serial_service.dart';
import '../domain/models/device_snapshot.dart';
import '../features/about/about_screen.dart';
import '../features/alerts/alerts_screen.dart';
import '../features/controls/controls_screen.dart';
import '../features/dashboard/dashboard_screen.dart';
import '../features/emergency/emergency_screen.dart';
import '../features/feedback/feedback_screen.dart';
import '../features/login/login_screen.dart';
import '../features/monitoring/live_monitoring_screen.dart';
import '../features/oled/oled_screen.dart';
import '../features/serial/serial_monitor_screen.dart';
import '../features/settings/settings_screen.dart';
import '../shared/widgets/command_helper.dart';
import '../shared/widgets/connectivity_banner.dart';
import '../shared/widgets/update_banner.dart';
import 'providers.dart';

class _NavDestination {
  final String label;
  final IconData icon;
  final IconData selectedIcon;

  const _NavDestination({
    required this.label,
    required this.icon,
    required this.selectedIcon,
  });
}

const List<_NavDestination> _destinations = [
  _NavDestination(
    label: 'Dashboard',
    icon: Icons.dashboard_outlined,
    selectedIcon: Icons.dashboard_rounded,
  ),
  _NavDestination(
    label: 'Controls',
    icon: Icons.tune_outlined,
    selectedIcon: Icons.tune_rounded,
  ),
  _NavDestination(
    label: 'Monitor',
    icon: Icons.show_chart_outlined,
    selectedIcon: Icons.show_chart_rounded,
  ),
  _NavDestination(
    label: 'Alerts',
    icon: Icons.notifications_outlined,
    selectedIcon: Icons.notifications_rounded,
  ),
  _NavDestination(
    label: 'Emergency',
    icon: Icons.emergency_outlined,
    selectedIcon: Icons.emergency_rounded,
  ),
  _NavDestination(
    label: 'OLED',
    icon: Icons.monitor_outlined,
    selectedIcon: Icons.monitor_rounded,
  ),
  _NavDestination(
    label: 'Settings',
    icon: Icons.settings_outlined,
    selectedIcon: Icons.settings_rounded,
  ),
  _NavDestination(
    label: 'About',
    icon: Icons.info_outline_rounded,
    selectedIcon: Icons.info_rounded,
  ),
  _NavDestination(
    label: 'USB Serial',
    icon: Icons.usb_outlined,
    selectedIcon: Icons.usb_rounded,
  ),
  _NavDestination(
    label: 'Feedback',
    icon: Icons.qr_code_2_outlined,
    selectedIcon: Icons.qr_code_2_rounded,
  ),
];

class AppRoot extends ConsumerWidget {
  const AppRoot({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final auth = ref.watch(authControllerProvider);
    if (!auth.isInitialized) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    if (!auth.canEnterApp) {
      return const LoginScreen();
    }
    return const AppShell();
  }
}

class AppShell extends ConsumerStatefulWidget {
  const AppShell({super.key});

  @override
  ConsumerState<AppShell> createState() => _AppShellState();
}

class _AppShellState extends ConsumerState<AppShell> {
  bool _seededTransitions = false;
  final Map<int, bool> _prevStageOn = {};
  final Set<String> _prevActiveAlertTypes = {};
  String _prevDisplayMode = '';

  void _trackLiveEvents(DeviceSnapshot snap) {
    if (!snap.isLive) return;
    final rep = snap.reportedState;
    final currentAlerts = snap.activeAlerts
        .where((a) => a.active)
        .map((a) => a.type)
        .toSet();
    if (!_seededTransitions) {
      _seededTransitions = true;
      for (final s in [1, 3, 4, 5]) {
        _prevStageOn[s] = rep.isStageOn(s);
      }
      _prevActiveAlertTypes.addAll(currentAlerts);
      _prevDisplayMode = snap.display.mode.wireValue;
      return;
    }

    final feed = ref.read(liveActivityFeedProvider.notifier);
    for (final s in [1, 3, 4, 5]) {
      final nowOn = rep.isStageOn(s);
      final before = _prevStageOn[s];
      if (before != null && before != nowOn) {
        _prevStageOn[s] = nowOn;
        feed.addEvent(
          LiveEventEntry(
            timestamp: DateTime.now(),
            category: 'STAGE',
            title: 'Stage $s ${nowOn ? 'ON' : 'OFF'}',
            detail: 'Reported by ESP32 (rev #${rep.revision})',
          ),
        );
      }
    }
    for (final alert in snap.activeAlerts.where((a) => a.active)) {
      if (!_prevActiveAlertTypes.contains(alert.type)) {
        feed.addEvent(
          LiveEventEntry(
            timestamp: DateTime.now(),
            category: 'ALERT',
            title: alertTypeTitle(alert.type),
            detail: alert.message,
            severity: alert.level,
          ),
        );
      }
    }
    _prevActiveAlertTypes
      ..clear()
      ..addAll(currentAlerts);
    if (snap.display.mode.wireValue != _prevDisplayMode &&
        snap.display.revision > 0) {
      _prevDisplayMode = snap.display.mode.wireValue;
      feed.addEvent(
        LiveEventEntry(
          timestamp: DateTime.now(),
          category: 'OLED',
          title: 'OLED → ${snap.display.mode.label}',
          detail: snap.display.text.isEmpty ? 'Default mode' : snap.display.text,
        ),
      );
    }
  }

  void _openMoreSheet(BuildContext context, WidgetRef ref) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final idx in [
                4,
                5,
                9,
                if (!kIsWeb &&
                    Platform.isWindows &&
                    WindowsSerialService.isSupported)
                  8,
                6,
                7,
              ])
                ListTile(
                  leading: Icon(_destinations[idx].selectedIcon),
                  title: Text(_destinations[idx].label),
                  onTap: () {
                    Navigator.of(ctx).pop();
                    ref.read(navigationIndexProvider.notifier).setIndex(idx);
                  },
                ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<AsyncValue<DeviceSnapshot>>(deviceSnapshotProvider, (_, next) {
      final value = next.value;
      if (value != null) {
        _trackLiveEvents(value);
      }
    });
    final index = ref
        .watch(navigationIndexProvider)
        .clamp(0, _destinations.length - 1);
    final snap =
        ref.watch(deviceSnapshotProvider).value ?? const DeviceSnapshot();
    final updateState = ref.watch(updateCheckProvider);
    final appVersion =
        ref.watch(appVersionProvider).value ?? AppConfig.appVersionFallback;
    final alertCount = snap.unacknowledgedActiveAlerts.length;

    void goTo(int idx) =>
        ref.read(navigationIndexProvider.notifier).setIndex(idx);

    final body = switch (index) {
      0 => DashboardScreen(
        onNavigateControls: () => goTo(1),
        onNavigateMonitor: () => goTo(2),
        onNavigateAlerts: () => goTo(3),
        onNavigateEmergency: () => goTo(4),
        onNavigateOled: () => goTo(5),
        onNavigateSettings: () => goTo(6),
      ),
      1 => const ControlsScreen(),
      2 => const LiveMonitoringScreen(),
      3 => const AlertsScreen(),
      4 => const EmergencyScreen(),
      5 => const OledScreen(),
      6 => const SettingsScreen(),
      7 => const AboutScreen(),
      8 => const SerialMonitorScreen(),
      9 => const FeedbackScreen(),
      _ => const DashboardScreen(),
    };

    return LayoutBuilder(
      builder: (context, constraints) {
        final useRail =
            constraints.maxWidth >= 720 && constraints.maxHeight >= 520;
        final extendRail = constraints.maxWidth >= 1060;
        final isShort = constraints.maxHeight < 430;
        final compactBar = constraints.maxWidth < 420;

        final topBar = AppBar(
          toolbarHeight: isShort ? 44 : 56,
          title: Row(
            children: [
              if (!useRail && !compactBar) ...[
                Container(
                  width: isShort ? 26 : 32,
                  height: isShort ? 26 : 32,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: AppColors.gold.withValues(alpha: 0.6),
                      width: 1.2,
                    ),
                  ),
                  child: ClipOval(
                    child: Image.asset(
                      AppConfig.emblemAssetPath,
                      fit: BoxFit.cover,
                      errorBuilder: (_, _, _) => Image.asset(
                        AppConfig.logoAssetPath,
                        fit: BoxFit.contain,
                        errorBuilder: (_, _, _) => const Icon(
                          Icons.eco_rounded,
                          size: 16,
                          color: AppColors.tealDark,
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
              ],
              Expanded(
                child: Text(
                  _destinations[index].label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: isShort ? 15 : 18,
                  ),
                ),
              ),
            ],
          ),
          actions: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: compactBar ? 116 : 220),
                child: ConnectivityChip(
                  status: snap.connectionStatus,
                  compact: compactBar || isShort,
                  onTap: () => showConnectivityModeSheet(
                    context,
                    ref,
                    onOpenSettings: () => goTo(6),
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(right: 8, left: 4),
              child: Builder(
                builder: (ctx) {
                  final estopBusy = ref
                      .watch(inFlightCommandsProvider)
                      .contains(ProtocolActions.emergencyStop);
                  return FilledButton.icon(
                    key: const Key('shell_emergency_button'),
                    style: FilledButton.styleFrom(
                      backgroundColor: AppColors.emergency,
                      foregroundColor: Colors.white,
                      padding: EdgeInsets.symmetric(
                        horizontal: compactBar ? 8 : 12,
                        vertical: isShort ? 4 : 8,
                      ),
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    onPressed: estopBusy
                        ? null
                        : () => triggerEmergencyStopFlow(context, ref),
                    icon: estopBusy
                        ? const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Icon(Icons.emergency_rounded, size: 16),
                    label: Text(
                      estopBusy
                          ? (compactBar ? '…' : 'Sending...')
                          : (compactBar ? 'STOP' : 'E-STOP'),
                      style: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        );

        final isDark = Theme.of(context).brightness == Brightness.dark;
        final content = Stack(
          fit: StackFit.expand,
          children: [
            IgnorePointer(
              child: Center(
                child: Opacity(
                  opacity: isDark ? 0.055 : 0.075,
                  child: FractionallySizedBox(
                    widthFactor: 0.62,
                    heightFactor: 0.62,
                    child: Image.asset(
                      AppConfig.emblemAssetPath,
                      fit: BoxFit.contain,
                      errorBuilder: (_, _, _) => const SizedBox.shrink(),
                    ),
                  ),
                ),
              ),
            ),
            Column(
              children: [
                if (updateState.showBanner)
                  UpdateBanner(
                    release: updateState.result!.latestRelease!,
                    onView: () => showUpdateDialog(
                      context,
                      currentVersion: appVersion,
                      release: updateState.result!.latestRelease!,
                    ),
                    onDismiss: () =>
                        ref.read(updateCheckProvider.notifier).dismissBanner(),
                  ),
                Expanded(child: body),
              ],
            ),
          ],
        );

        if (useRail) {
          return Scaffold(
            body: SafeArea(
              child: Row(
                children: [
                  Container(
                    width: extendRail ? 228 : 80,
                    decoration: BoxDecoration(
                      color: Theme.of(context).colorScheme.surface,
                      border: Border(
                        right: BorderSide(
                          color: Theme.of(context).dividerColor,
                        ),
                      ),
                    ),
                    child: Column(
                      children: [
                        // Brand header
                        Padding(
                          padding: EdgeInsets.all(extendRail ? 16 : 12),
                          child: Row(
                            mainAxisAlignment: extendRail
                                ? MainAxisAlignment.start
                                : MainAxisAlignment.center,
                            children: [
                              Container(
                                width: 42,
                                height: 42,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                    color: AppColors.gold.withValues(alpha: 0.65),
                                    width: 1.4,
                                  ),
                                ),
                                child: ClipOval(
                                  child: Image.asset(
                                    AppConfig.emblemAssetPath,
                                    fit: BoxFit.cover,
                                    errorBuilder: (_, _, _) => Image.asset(
                                      AppConfig.logoAssetPath,
                                      fit: BoxFit.contain,
                                      errorBuilder: (_, _, _) => const Icon(
                                        Icons.eco_rounded,
                                        color: AppColors.tealDark,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                              if (extendRail) ...[
                                const SizedBox(width: 10),
                                const Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        'Waste-to-Wealth',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontWeight: FontWeight.w900,
                                          fontSize: 13.5,
                                        ),
                                      ),
                                      Text(
                                        AppConfig.developerName,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 11,
                                          color: AppColors.cyan,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                        const Divider(height: 1),
                        Expanded(
                          child: SingleChildScrollView(
                            child: Padding(
                              padding: const EdgeInsets.symmetric(vertical: 8),
                              child: Column(
                                children: [
                                  for (final i in [
                                    0,
                                    1,
                                    2,
                                    3,
                                    4,
                                    5,
                                    9,
                                    if (!kIsWeb &&
                                        Platform.isWindows &&
                                        WindowsSerialService.isSupported)
                                      8,
                                    6,
                                    7,
                                  ])
                                    Builder(
                                      builder: (_) {
                                        final d = _destinations[i];
                                        final selected = i == index;
                                        final color =
                                            i == 4 && snap.isEmergencyLatched
                                            ? AppColors.emergency
                                            : (selected
                                                  ? AppColors.cyan
                                                  : Theme.of(context)
                                                        .colorScheme
                                                        .onSurface
                                                        .withValues(
                                                          alpha: 0.72,
                                                        ));
                                        return Padding(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 8,
                                            vertical: 2,
                                          ),
                                          child: InkWell(
                                            borderRadius: BorderRadius.circular(
                                              12,
                                            ),
                                            onTap: () => goTo(i),
                                            child: Container(
                                              padding: EdgeInsets.symmetric(
                                                horizontal: extendRail ? 12 : 0,
                                                vertical: 10,
                                              ),
                                              decoration: BoxDecoration(
                                                color: selected
                                                    ? AppColors.teal.withValues(
                                                        alpha: 0.2,
                                                      )
                                                    : Colors.transparent,
                                                borderRadius:
                                                    BorderRadius.circular(12),
                                              ),
                                              child: Row(
                                                mainAxisAlignment: extendRail
                                                    ? MainAxisAlignment.start
                                                    : MainAxisAlignment.center,
                                                children: [
                                                  Badge(
                                                    isLabelVisible:
                                                        i == 3 &&
                                                        alertCount > 0,
                                                    label: Text('$alertCount'),
                                                    child: Icon(
                                                      selected
                                                          ? d.selectedIcon
                                                          : d.icon,
                                                      color: color,
                                                      size: 21,
                                                    ),
                                                  ),
                                                  if (extendRail) ...[
                                                    const SizedBox(width: 12),
                                                    Expanded(
                                                      child: Text(
                                                        d.label,
                                                        maxLines: 1,
                                                        overflow: TextOverflow
                                                            .ellipsis,
                                                        style: TextStyle(
                                                          color: color,
                                                          fontWeight: selected
                                                              ? FontWeight.w800
                                                              : FontWeight.w500,
                                                          fontSize: 13,
                                                        ),
                                                      ),
                                                    ),
                                                  ],
                                                ],
                                              ),
                                            ),
                                          ),
                                        );
                                      },
                                    ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: Scaffold(appBar: topBar, body: content),
                  ),
                ],
              ),
            ),
          );
        }

        // Phone & short-landscape NavigationBar (5 destinations, More -> sheet)
        final navIdx = index < 4 ? index : 4;
        return Scaffold(
          appBar: topBar,
          body: SafeArea(child: content),
          bottomNavigationBar: NavigationBar(
            height: isShort ? 56 : 68,
            selectedIndex: navIdx,
            onDestinationSelected: (idx) {
              if (idx == 4) {
                _openMoreSheet(context, ref);
              } else {
                goTo(idx);
              }
            },
            destinations: [
              const NavigationDestination(
                icon: Icon(Icons.dashboard_outlined),
                selectedIcon: Icon(Icons.dashboard_rounded),
                label: 'Home',
              ),
              const NavigationDestination(
                icon: Icon(Icons.tune_outlined),
                selectedIcon: Icon(Icons.tune_rounded),
                label: 'Controls',
              ),
              const NavigationDestination(
                icon: Icon(Icons.show_chart_outlined),
                selectedIcon: Icon(Icons.show_chart_rounded),
                label: 'Monitor',
              ),
              NavigationDestination(
                icon: Badge(
                  isLabelVisible: alertCount > 0,
                  label: Text('$alertCount'),
                  child: const Icon(Icons.notifications_outlined),
                ),
                selectedIcon: Badge(
                  isLabelVisible: alertCount > 0,
                  label: Text('$alertCount'),
                  child: const Icon(Icons.notifications_rounded),
                ),
                label: 'Alerts',
              ),
              const NavigationDestination(
                icon: Icon(Icons.more_horiz_rounded),
                selectedIcon: Icon(Icons.more_horiz_rounded),
                label: 'More',
              ),
            ],
          ),
        );
      },
    );
  }
}
