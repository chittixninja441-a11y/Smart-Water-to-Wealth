import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/providers.dart';
import '../../core/constants/protocol_constants.dart';
import '../../core/theme/app_theme.dart';
import '../../domain/models/connection_status.dart';
import 'status_pill.dart';

class ConnectivityChip extends StatelessWidget {
  final ConnectionStatus status;
  final bool compact;
  final VoidCallback? onTap;

  const ConnectivityChip({
    super.key,
    required this.status,
    this.compact = false,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final color = switch (status.state) {
      LivenessState.cloudConnected => AppColors.running,
      LivenessState.localConnected => AppColors.cyan,
      LivenessState.reconnecting => AppColors.warning,
      LivenessState.staleTelemetry => AppColors.warning,
      LivenessState.deviceOffline => AppColors.emergency,
      LivenessState.authFailed => AppColors.emergency,
      LivenessState.lastKnownCached => AppColors.darkTextMuted,
      LivenessState.unconfigured => AppColors.darkTextMuted,
    };

    final icon = switch (status.state) {
      LivenessState.cloudConnected => Icons.cloud_done_rounded,
      LivenessState.localConnected => Icons.wifi_rounded,
      LivenessState.reconnecting => Icons.sync_rounded,
      LivenessState.staleTelemetry => Icons.schedule_rounded,
      LivenessState.deviceOffline => Icons.cloud_off_rounded,
      LivenessState.authFailed => Icons.lock_outline_rounded,
      LivenessState.lastKnownCached => Icons.history_rounded,
      LivenessState.unconfigured => Icons.settings_input_antenna_rounded,
    };

    final shortLabel = switch (status.state) {
      LivenessState.cloudConnected => 'Cloud Live',
      LivenessState.localConnected => 'LAN Live',
      LivenessState.reconnecting => 'Reconnecting',
      LivenessState.staleTelemetry => 'Stale',
      LivenessState.deviceOffline => 'Offline',
      LivenessState.authFailed => 'Auth Fail',
      LivenessState.lastKnownCached => 'Cached',
      LivenessState.unconfigured => 'Not Set',
    };

    final pill = StatusPill(
      label: compact ? shortLabel : status.state.label,
      color: color,
      icon: icon,
      compact: compact,
    );

    return Tooltip(
      message: onTap != null
          ? '${status.detail ?? status.state.label} (tap to switch mode)'
          : (status.detail ?? status.state.label),
      child: onTap == null
          ? pill
          : InkWell(
              borderRadius: BorderRadius.circular(999),
              onTap: onTap,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(child: pill),
                  if (!compact) ...[
                    const SizedBox(width: 2),
                    Icon(Icons.arrow_drop_down_rounded, size: 18, color: color),
                  ],
                ],
              ),
            ),
    );
  }
}

/// Interactive bottom sheet to switch Hybrid / Local Wi-Fi / Firebase Cloud mode
/// from anywhere in the app.
Future<void> showConnectivityModeSheet(
  BuildContext context,
  WidgetRef ref, {
  VoidCallback? onOpenSettings,
}) async {
  await showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (ctx) => Consumer(
      builder: (ctx, sheetRef, _) {
        final (connectionMode, cloudConfigured) = sheetRef.watch(
          appPreferencesProvider.select(
            (p) => (p.connectionMode, p.firebaseConfig.isConfigured),
          ),
        );
        final paired = sheetRef.watch(pairedDeviceProvider);

        final options = [
          (
            mode: ConnectionMode.hybrid,
            title: 'Hybrid Mode (Recommended)',
            subtitle: 'Uses paired Local Wi-Fi when reachable, else Firebase.',
            icon: Icons.swap_horiz_rounded,
            accent: AppColors.cyan,
            badge: 'Auto',
          ),
          (
            mode: ConnectionMode.local,
            title: 'Local Wi-Fi Mode (Offline)',
            subtitle: paired != null
                ? 'Paired with ${paired.deviceId} @ ${paired.ip}'
                : 'No internet needed — pair with ESP32 in Settings.',
            icon: Icons.wifi_lock_rounded,
            accent: AppColors.teal,
            badge: paired != null ? 'Paired' : 'Unpaired',
          ),
          (
            mode: ConnectionMode.cloud,
            title: 'Firebase Cloud Mode',
            subtitle: cloudConfigured
                ? 'Worldwide remote access via authenticated cloud link.'
                : 'Cloud link is not configured in this build.',
            icon: Icons.cloud_done_outlined,
            accent: AppColors.running,
            badge: cloudConfigured ? 'Ready' : 'Offline',
          ),
        ];

        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'Connectivity Mode',
                    style: Theme.of(ctx).textTheme.titleMedium
                        ?.copyWith(fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Choose how the app communicates with your ESP32 controller.',
                    style: Theme.of(ctx).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 12),
                  for (final opt in options) ...[
                    _ModeOptionCard(
                      selected: connectionMode == opt.mode,
                      title: opt.title,
                      subtitle: opt.subtitle,
                      icon: opt.icon,
                      accent: opt.accent,
                      badge: opt.badge,
                      onTap: () {
                        sheetRef
                            .read(appPreferencesProvider.notifier)
                            .setConnectionMode(opt.mode);
                        Navigator.of(ctx).pop();
                      },
                    ),
                    const SizedBox(height: 8),
                  ],
                  if (onOpenSettings != null) ...[
                    const SizedBox(height: 4),
                    OutlinedButton.icon(
                      onPressed: () {
                        Navigator.of(ctx).pop();
                        onOpenSettings();
                      },
                      icon: const Icon(Icons.settings_input_antenna_rounded),
                      label: const Text('Wi-Fi Pairing & Connection Settings'),
                    ),
                  ],
                ],
              ),
            ),
          ),
        );
      },
    ),
  );
}

class _ModeOptionCard extends StatelessWidget {
  final bool selected;
  final String title;
  final String subtitle;
  final IconData icon;
  final Color accent;
  final String badge;
  final VoidCallback onTap;

  const _ModeOptionCard({
    required this.selected,
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.accent,
    required this.badge,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: selected
          ? accent.withValues(alpha: 0.14)
          : Theme.of(context).colorScheme.surfaceContainerHighest
                .withValues(alpha: 0.45),
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: selected ? accent : Theme.of(context).dividerColor,
              width: selected ? 1.5 : 1,
            ),
          ),
          child: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.18),
                  borderRadius: BorderRadius.circular(11),
                ),
                child: Icon(icon, color: accent, size: 22),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            title,
                            style: const TextStyle(
                              fontWeight: FontWeight.w800,
                              fontSize: 13.5,
                            ),
                          ),
                        ),
                        StatusPill(label: badge, color: accent, compact: true),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Icon(
                selected
                    ? Icons.check_circle_rounded
                    : Icons.radio_button_unchecked_rounded,
                color: selected ? accent : Theme.of(context).disabledColor,
                size: 20,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class CachedDataBanner extends StatelessWidget {
  final ConnectionStatus status;

  const CachedDataBanner({super.key, required this.status});

  @override
  Widget build(BuildContext context) {
    if (status.isLive) return const SizedBox.shrink();

    final color =
        status.state == LivenessState.deviceOffline ||
            status.state == LivenessState.authFailed
        ? AppColors.emergency
        : AppColors.warning;

    final message = switch (status.state) {
      LivenessState.lastKnownCached => 'Showing last known (cached) state until a fresh heartbeat sequence change is received.',
      LivenessState.staleTelemetry => 'Telemetry is stale — no heartbeat change recently. Displayed values may be outdated.',
      LivenessState.deviceOffline => 'Device offline — no heartbeat update received for over 30 s. Values are NOT live.',
      LivenessState.reconnecting => 'Reconnecting to ESP32 — displayed values are held from the last received frame.',
      LivenessState.authFailed =>
        'Authentication failed. Re-sign in or re-pair your local ESP32.',
      LivenessState.unconfigured => 'No active device link. Sign in for Cloud Mode or pair in Local Wi-Fi Mode.',
      _ => status.state.label,
    };

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(AppSpacing.radiusSm),
        border: Border.all(color: color.withValues(alpha: 0.45)),
      ),
      child: Row(
        children: [
          Icon(Icons.info_outline_rounded, size: 17, color: color),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: TextStyle(
                fontSize: 12,
                color: color,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
