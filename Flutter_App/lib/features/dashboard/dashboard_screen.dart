import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/providers.dart';
import '../../core/constants/protocol_constants.dart';
import '../../core/services/demo_controller.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/command_utils.dart';
import '../../domain/models/connection_status.dart';
import '../../domain/models/device_snapshot.dart';
import '../../domain/models/telemetry.dart';
import '../../shared/widgets/command_helper.dart';
import '../../shared/widgets/connectivity_banner.dart';
import '../../shared/widgets/section_card.dart';
import '../../shared/widgets/status_pill.dart';

class DashboardScreen extends ConsumerWidget {
  final VoidCallback? onNavigateControls;
  final VoidCallback? onNavigateMonitor;
  final VoidCallback? onNavigateAlerts;
  final VoidCallback? onNavigateOled;
  final VoidCallback? onNavigateEmergency;
  final VoidCallback? onNavigateSettings;

  const DashboardScreen({
    super.key,
    this.onNavigateControls,
    this.onNavigateMonitor,
    this.onNavigateAlerts,
    this.onNavigateOled,
    this.onNavigateEmergency,
    this.onNavigateSettings,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final snapAsync = ref.watch(deviceSnapshotProvider);
    final snap = snapAsync.value ?? const DeviceSnapshot();
    final inFlight = ref.watch(inFlightCommandsProvider);
    final role = ref.watch(authControllerProvider).effectiveRole;
    final connectionMode = ref.watch(
      appPreferencesProvider.select((p) => p.connectionMode),
    );
    final demo = ref.watch(demoControllerProvider);
    final simMode = demo.simActive;
    final tel = snap.telemetry;
    final activeAlerts = snap.unacknowledgedActiveAlerts;
    final gasFault =
        !simMode &&
        ((tel?.gas.isFault == true) ||
            snap.activeAlerts.any(
              (a) => a.active && a.type == 'GAS_SENSOR_FAULT',
            ));
    final headlineColor = switch (snap.connectionStatus.state) {
      LivenessState.cloudConnected => AppColors.running,
      LivenessState.localConnected => AppColors.cyan,
      LivenessState.reconnecting ||
      LivenessState.staleTelemetry => AppColors.warning,
      _ => AppColors.emergency,
    };
    final allOffBusy =
        inFlight.contains(ProtocolActions.allOff) ||
        snap.isActionPending(ProtocolActions.allOff);
    final pingBusy =
        inFlight.contains(ProtocolActions.ping) ||
        snap.isActionPending(ProtocolActions.ping);

    return ListView(
      padding: const EdgeInsets.all(AppSpacing.md),
      children: [
        // Top emergency strip + connectivity status
        if (snap.isEmergencyLatched) ...[
          _EmergencyLatchedBanner(onOpen: onNavigateEmergency),
          const SizedBox(height: 12),
        ],
        CachedDataBanner(status: snap.connectionStatus),
        if (!snap.isLive) const SizedBox(height: 12),

        // Hero status card (E-STOP already lives in the top AppBar)
        SectionCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  ConnectivityChip(
                    status: snap.connectionStatus,
                    onTap: () => showConnectivityModeSheet(
                      context,
                      ref,
                      onOpenSettings: onNavigateSettings,
                    ),
                  ),
                  StatusPill(
                    label: role.label,
                    color: role.canControl
                        ? AppColors.cyan
                        : AppColors.warning,
                    icon: role.canControl
                        ? Icons.verified_user_outlined
                        : Icons.visibility_outlined,
                  ),
                  if (snap.meta?.fwVersion.isNotEmpty == true)
                    StatusPill(
                      label: 'v${snap.meta!.fwVersion}',
                      color: AppColors.teal,
                    ),
                ],
              ),
              const SizedBox(height: 10),
              Text(
                snap.isLive
                    ? snap.connectionStatus.primaryHeadline()
                    : (snap.connectionStatus.state == LivenessState.reconnecting
                          ? 'Connecting…'
                          : 'Device Offline'),
                key: const Key('home_status_headline'),
                style: Theme.of(context).textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.w900,
                  color: headlineColor,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                snap.isLive
                    ? 'Outputs ON: ${snap.reportedState.activeOutputCount}/4 • Uptime ${formatUptime(snap.heartbeat?.uptimeMs ?? tel?.uptimeMs ?? 0)}'
                    : 'Waiting for ESP32 heartbeat…',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              if (snap.reportedState.hasSafetyLock) ...[
                const SizedBox(height: 8),
                StatusPill(
                  label:
                      'Lock: ${safetyLockLabel(snap.reportedState.safetyLock)}',
                  color: AppColors.emergency,
                  icon: Icons.lock_rounded,
                ),
              ],
              const SizedBox(height: 12),
              _ConnectivityModeBar(
                selected: connectionMode,
                onSelect: (m) => ref
                    .read(appPreferencesProvider.notifier)
                    .setConnectionMode(m),
                onManage: onNavigateSettings,
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),

        // Sensor summary KPIs
        LayoutBuilder(
          builder: (context, constraints) {
            final cols = constraints.maxWidth >= 820
                ? 4
                : (constraints.maxWidth >= 420 ? 2 : 1);
            final cardWidth = (constraints.maxWidth - (cols - 1) * 12) / cols;

            return Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [
                SizedBox(
                  width: cardWidth,
                  child: _SensorKpiCard(
                    label: 'MQ-2 Gas (raw ADC)',
                    value: simMode
                        ? '${demo.simGasRaw.round()}'
                        : (snap.isLive && tel?.gas.raw != null && !gasFault
                              ? '${tel!.gas.raw}'
                              : (gasFault ? 'FAULT' : '--')),
                    sublabel: simMode
                        ? 'DEMO / SIMULATION — not real ADC'
                        : (gasFault
                              ? 'Sensor fault: gas protection NOT working'
                              : (tel?.gas.isWarmup == true
                                    ? 'Warming up (${tel!.gas.warmupLeftS}s)'
                                    : 'Not ppm • Thr ${tel?.gas.threshold ?? snap.settings.gasThresholdRaw}')),
                    icon: gasFault ? Icons.error_rounded : Icons.air_rounded,
                    color: simMode
                        ? AppColors.warning
                        : ((gasFault || tel?.gas.isAlarm == true)
                              ? AppColors.emergency
                              : (tel?.gas.isWarmup == true
                                    ? AppColors.warning
                                    : AppColors.cyan)),
                    badge: simMode ? 'DEMO SIM' : null,
                  ),
                ),
                SizedBox(
                  width: cardWidth,
                  child: _SensorKpiCard(
                    label: 'Temperature',
                    value: simMode
                        ? '${demo.simTempC.toStringAsFixed(1)} °C'
                        : (snap.isLive &&
                                  tel?.dht.tempC != null &&
                                  !tel!.dht.isFault
                              ? '${tel.dht.tempC!.toStringAsFixed(1)} °C'
                              : (tel?.dht.isFault == true ? 'FAULT' : '--')),
                    sublabel: simMode
                        ? 'DEMO / SIMULATION — not real DHT11'
                        : 'DHT11 • Thr ${(tel?.dht.tempThresholdC ?? snap.settings.tempThresholdC).toStringAsFixed(0)} °C',
                    icon: Icons.thermostat_rounded,
                    color: simMode
                        ? AppColors.warning
                        : (tel?.dht.isAlarm == true
                              ? AppColors.emergency
                              : AppColors.running),
                    badge: simMode ? 'DEMO SIM' : null,
                  ),
                ),
                SizedBox(
                  width: cardWidth,
                  child: _SensorKpiCard(
                    label: 'Humidity',
                    value: simMode
                        ? '${demo.simHumidity.round()} %'
                        : (snap.isLive &&
                                  tel?.dht.humidity != null &&
                                  !tel!.dht.isFault
                              ? '${tel.dht.humidity!.toStringAsFixed(0)} %'
                              : (tel?.dht.isFault == true ? 'FAULT' : '--')),
                    sublabel: simMode
                        ? 'DEMO / SIMULATION — not real DHT11'
                        : 'DHT11 relative humidity',
                    icon: Icons.water_rounded,
                    color: simMode ? AppColors.warning : AppColors.info,
                    badge: simMode ? 'DEMO SIM' : null,
                  ),
                ),
                SizedBox(
                  width: cardWidth,
                  child: _SensorKpiCard(
                    label: 'Turbidity',
                    value: simMode
                        ? '${demo.simTurbidity.toStringAsFixed(1)} NTU'
                        : (snap.isLive && tel?.turbidity.ntu != null
                              ? '${tel!.turbidity.ntu!.toStringAsFixed(1)} NTU'
                              : '--'),
                    sublabel: simMode
                        ? 'DEMO / SIMULATION value'
                        : 'SIMULATED value',
                    icon: Icons.opacity_rounded,
                    color: AppColors.warning,
                    badge: simMode ? 'DEMO SIM' : 'SIMULATED',
                  ),
                ),
                SizedBox(
                  width: cardWidth,
                  child: _SensorKpiCard(
                    label: 'Water pH',
                    value: simMode
                        ? 'pH ${simulatedPhFromNtu(demo.simTurbidity).toStringAsFixed(1)}'
                        : (snap.isLive && tel?.turbidity.ntu != null
                              ? 'pH ${simulatedPhFromNtu(tel!.turbidity.ntu!).toStringAsFixed(1)}'
                              : '--'),
                    sublabel: simMode
                        ? 'DEMO / SIMULATION (no probe)'
                        : 'SIMULATED value (no probe)',
                    icon: Icons.science_outlined,
                    color: AppColors.teal,
                    badge: simMode ? 'DEMO SIM' : 'SIMULATED',
                  ),
                ),
                SizedBox(
                  width: cardWidth,
                  child: _SensorKpiCard(
                    label: 'Lower Tank',
                    value: (!simMode &&
                            snap.isLive &&
                            (tel?.waterLevel.enabled ?? false))
                        ? (tel!.waterLevel.lowerFault
                              ? 'FAULT'
                              : '${tel.waterLevel.lowerPct}%')
                        : '--',
                    sublabel: (!simMode &&
                            snap.isLive &&
                            (tel?.waterLevel.enabled ?? false))
                        ? (tel!.waterLevel.lowerFault
                              ? 'Signal HIGH while D32 OFF (rawOff ${tel.waterLevel.lowerOffRaw})'
                              : 'D34 raw ${tel.waterLevel.lowerRaw} • ${tel.waterLevel.lockLow ? "DRY-RUN CUTOFF" : (tel.waterLevel.lowerRaw >= 4080 ? "MAX (check S/+/wet)" : "Dry-run OK")}')
                        : (simMode
                              ? 'Not simulated'
                              : ((tel?.waterLevel.enabled ?? false)
                                    ? 'Waiting for live data'
                                    : 'Sensor disabled')),
                    icon: Icons.waves_rounded,
                    color: (!simMode &&
                            snap.isLive &&
                            ((tel?.waterLevel.lowerFault ?? false) ||
                                (tel?.waterLevel.lockLow ?? false)))
                        ? AppColors.emergency
                        : AppColors.info,
                    badge: (!simMode &&
                            snap.isLive &&
                            (tel?.waterLevel.enabled ?? false))
                        ? (tel!.waterLevel.lowerFault
                              ? 'FAULT'
                              : (tel.waterLevel.lockLow ? 'LOW' : null))
                        : null,
                  ),
                ),
                SizedBox(
                  width: cardWidth,
                  child: _SensorKpiCard(
                    label: 'Upper Tank',
                    value: (!simMode &&
                            snap.isLive &&
                            (tel?.waterLevel.enabled ?? false))
                        ? (tel!.waterLevel.upperFault
                              ? 'FAULT'
                              : '${tel.waterLevel.upperPct}%')
                        : '--',
                    sublabel: (!simMode &&
                            snap.isLive &&
                            (tel?.waterLevel.enabled ?? false))
                        ? (tel!.waterLevel.upperFault
                              ? 'Signal HIGH while D32 OFF (rawOff ${tel.waterLevel.upperOffRaw})'
                              : 'VP(36) raw ${tel.waterLevel.upperRaw} • ${tel.waterLevel.lockOverflow ? "OVERFLOW CUTOFF" : (tel.waterLevel.upperRaw >= 4080 ? "MAX (check S/+/wet)" : "Overflow OK")}')
                        : (simMode
                              ? 'Not simulated'
                              : ((tel?.waterLevel.enabled ?? false)
                                    ? 'Waiting for live data'
                                    : 'Sensor disabled')),
                    icon: Icons.water_rounded,
                    color: (!simMode &&
                            snap.isLive &&
                            (tel?.waterLevel.upperFault ?? false))
                        ? AppColors.emergency
                        : ((!simMode &&
                                  snap.isLive &&
                                  (tel?.waterLevel.lockOverflow ?? false))
                              ? AppColors.warning
                              : AppColors.cyan),
                    badge: (!simMode &&
                            snap.isLive &&
                            (tel?.waterLevel.enabled ?? false))
                        ? (tel!.waterLevel.upperFault
                              ? 'FAULT'
                              : (tel.waterLevel.lockOverflow ? 'FULL' : null))
                        : null,
                  ),
                ),
              ],
            );
          },
        ),
        const SizedBox(height: 16),

        // Five-stage interactive process overview
        SectionHeader(
          title: 'Process Stages',
          subtitle: 'Tap a stage card to inspect controls. Physical feedback sensors are not installed.',
          icon: Icons.account_tree_rounded,
          accent: AppColors.teal,
        ),
        const SizedBox(height: 12),
        LayoutBuilder(
          builder: (context, constraints) {
            final cols = constraints.maxWidth >= 960
                ? 3
                : (constraints.maxWidth >= 560 ? 2 : 1);
            final w = (constraints.maxWidth - (cols - 1) * 12) / cols;
            return Wrap(
              spacing: 12,
              runSpacing: 12,
              children: kStageDescriptors.map((stage) {
                final on = snap.reportedState.isStageOn(stage.stageNumber);
                final speed = snap.reportedState.stageSpeed(stage.stageNumber);
                final pending =
                    snap.isStagePending(stage.stageNumber) ||
                    inFlight.contains(
                      '${ProtocolActions.stageSet}:${stage.stageNumber}',
                    ) ||
                    inFlight.contains(
                      '${ProtocolActions.setSpeed}:${stage.stageNumber}',
                    );
                return SizedBox(
                  width: w,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(AppSpacing.radius),
                    onTap: onNavigateControls,
                    child: _StageOverviewCard(
                      stage: stage,
                      isLive: snap.isLive,
                      reportedOn: on,
                      speed: speed,
                      pending: pending,
                      gasFault: stage.stageNumber == 2 && gasFault,
                    ),
                  ),
                );
              }).toList(),
            );
          },
        ),
        const SizedBox(height: 16),

        // Active alarms + Quick actions
        LayoutBuilder(
          builder: (context, constraints) {
            final isWide = constraints.maxWidth >= 700;
            final alarmsCard = SectionCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SectionHeader(
                    title: 'Active Alarms (${activeAlerts.length})',
                    icon: Icons.notifications_active_outlined,
                    accent: activeAlerts.isEmpty
                        ? AppColors.running
                        : AppColors.emergency,
                    trailing: TextButton(
                      onPressed: onNavigateAlerts,
                      child: const Text('View all'),
                    ),
                  ),
                  const SizedBox(height: 10),
                  if (activeAlerts.isEmpty)
                    const Text(
                      'No active alarms reported.',
                      style: TextStyle(color: AppColors.running, fontSize: 13),
                    )
                  else
                    ...activeAlerts
                        .take(3)
                        .map(
                          (a) => Padding(
                            padding: const EdgeInsets.only(bottom: 6),
                            child: Row(
                              children: [
                                Icon(
                                  a.isCritical
                                      ? Icons.error_rounded
                                      : Icons.warning_amber_rounded,
                                  size: 16,
                                  color: a.isCritical
                                      ? AppColors.emergency
                                      : AppColors.warning,
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    '${alertTypeTitle(a.type)}: ${a.message}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(fontSize: 12.5),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                ],
              ),
            );

            final actionsCard = SectionCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const SectionHeader(
                    title: 'Quick Actions',
                    subtitle: 'Instant controls & views',
                    icon: Icons.bolt_rounded,
                    accent: AppColors.cyan,
                  ),
                  const SizedBox(height: 12),
                  LayoutBuilder(
                    builder: (context, actConstraints) {
                      final cols = actConstraints.maxWidth >= 560
                          ? 3
                          : (actConstraints.maxWidth >= 240 ? 2 : 1);
                      const gap = 8.0;
                      final tileW =
                          (actConstraints.maxWidth - gap * (cols - 1)) / cols;
                      final canAct = role.canControl && snap.isLive;
                      final tiles = [
                        _QuickActionTile(
                          title: allOffBusy ? 'Sending...' : 'All OFF',
                          subtitle: allOffBusy
                              ? 'Waiting for ESP32'
                              : 'Stop all outputs',
                          icon: Icons.power_settings_new_rounded,
                          accent: AppColors.emergency,
                          highlighted: true,
                          enabled: canAct && !allOffBusy,
                          busy: allOffBusy,
                          onTap: () => dispatchCommandWithFeedback(
                            context,
                            ref,
                            action: ProtocolActions.allOff,
                          ),
                        ),
                        _QuickActionTile(
                          title: 'Controls',
                          subtitle: 'Stage panel',
                          icon: Icons.tune_rounded,
                          accent: AppColors.teal,
                          onTap: onNavigateControls,
                        ),
                        _QuickActionTile(
                          title: 'Graphs',
                          subtitle: '4 live charts',
                          icon: Icons.show_chart_rounded,
                          accent: AppColors.cyan,
                          onTap: onNavigateMonitor,
                        ),
                        _QuickActionTile(
                          title: 'OLED',
                          subtitle: 'Display mode',
                          icon: Icons.monitor_rounded,
                          accent: AppColors.running,
                          onTap: onNavigateOled,
                        ),
                        _QuickActionTile(
                          title: pingBusy ? 'Sending...' : 'PING',
                          subtitle: pingBusy
                              ? 'Waiting for ESP32'
                              : 'Test link',
                          icon: Icons.network_ping_rounded,
                          accent: AppColors.cyan,
                          enabled: canAct && !pingBusy,
                          busy: pingBusy,
                          onTap: () => dispatchCommandWithFeedback(
                            context,
                            ref,
                            action: ProtocolActions.ping,
                          ),
                        ),
                      ];
                      return Wrap(
                        spacing: gap,
                        runSpacing: gap,
                        children: tiles
                            .map((t) => SizedBox(width: tileW, child: t))
                            .toList(),
                      );
                    },
                  ),
                ],
              ),
            );

            if (isWide) {
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: alarmsCard),
                  const SizedBox(width: 12),
                  Expanded(child: actionsCard),
                ],
              );
            }
            return Column(
              children: [alarmsCard, const SizedBox(height: 12), actionsCard],
            );
          },
        ),
      ],
    );
  }
}

class _EmergencyLatchedBanner extends StatelessWidget {
  final VoidCallback? onOpen;
  const _EmergencyLatchedBanner({this.onOpen});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.emergency.withValues(alpha: 0.18),
        borderRadius: BorderRadius.circular(AppSpacing.radiusSm),
        border: Border.all(color: AppColors.emergency, width: 1.5),
      ),
      child: Row(
        children: [
          const Icon(Icons.emergency_rounded, color: AppColors.emergency),
          const SizedBox(width: 10),
          const Expanded(
            child: Text(
              'EMERGENCY STOP LATCHED — all outputs locked OFF until rearmed.',
              style: TextStyle(
                color: AppColors.emergency,
                fontWeight: FontWeight.w800,
                fontSize: 12.5,
              ),
            ),
          ),
          TextButton(onPressed: onOpen, child: const Text('Open')),
        ],
      ),
    );
  }
}

class _SensorKpiCard extends StatelessWidget {
  final String label;
  final String value;
  final String sublabel;
  final IconData icon;
  final Color color;
  final String? badge;

  const _SensorKpiCard({
    required this.label,
    required this.value,
    required this.sublabel,
    required this.icon,
    required this.color,
    this.badge,
  });

  @override
  Widget build(BuildContext context) {
    return SectionCard(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 17, color: color),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall
                      ?.copyWith(fontWeight: FontWeight.w700),
                ),
              ),
              if (badge != null)
                StatusPill(
                  label: badge!,
                  color: AppColors.warning,
                  compact: true,
                ),
            ],
          ),
          const SizedBox(height: 8),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              value,
              style: TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.w900,
                color: color,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
          const SizedBox(height: 2),
          Text(
            sublabel,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              fontSize: 11,
              color: color == AppColors.emergency ? AppColors.emergency : null,
              fontWeight: color == AppColors.emergency ? FontWeight.w700 : null,
            ),
          ),
        ],
      ),
    );
  }
}

class _StageOverviewCard extends StatelessWidget {
  final StageDescriptor stage;
  final bool isLive;
  final bool reportedOn;
  final int speed;
  final bool pending;
  final bool gasFault;

  const _StageOverviewCard({
    required this.stage,
    required this.isLive,
    required this.reportedOn,
    required this.speed,
    required this.pending,
    this.gasFault = false,
  });

  @override
  Widget build(BuildContext context) {
    final activeColor = gasFault
        ? AppColors.emergency
        : (!stage.switchable
              ? AppColors.cyan
              : (reportedOn ? AppColors.running : AppColors.darkTextMuted));

    final stateText = gasFault
        ? 'FAULT'
        : (!stage.switchable
              ? 'Monitoring'
              : (!isLive
                    ? 'Unknown'
                    : (reportedOn
                          ? (stage.supportsSpeed
                                ? 'Output ON ($speed%)'
                                : 'Output ON')
                          : 'Output OFF')));

    return SectionCard(
      padding: const EdgeInsets.all(14),
      borderColor: gasFault
          ? AppColors.emergency.withValues(alpha: 0.7)
          : ((isLive && reportedOn && stage.switchable)
                ? AppColors.running.withValues(alpha: 0.55)
                : null),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: activeColor.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(stage.icon, size: 18, color: activeColor),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Stage ${stage.stageNumber}',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                    color: activeColor,
                  ),
                ),
              ),
              if (pending)
                const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              else
                StatusPill(label: stateText, color: activeColor, compact: true),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            stage.title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
          ),
          const SizedBox(height: 2),
          Text(
            gasFault
                ? 'Sensor fault: gas protection NOT working'
                : stage.actuatorLabel,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: gasFault ? AppColors.emergency : null,
              fontWeight: gasFault ? FontWeight.w700 : null,
            ),
          ),
        ],
      ),
    );
  }
}

class _ConnectivityModeBar extends StatelessWidget {
  final ConnectionMode selected;
  final ValueChanged<ConnectionMode> onSelect;
  final VoidCallback? onManage;

  const _ConnectivityModeBar({
    required this.selected,
    required this.onSelect,
    this.onManage,
  });

  @override
  Widget build(BuildContext context) {
    final modes = const [
      (
        mode: ConnectionMode.hybrid,
        label: 'Auto',
        icon: Icons.auto_awesome_rounded,
        accent: AppColors.cyan,
      ),
      (
        mode: ConnectionMode.local,
        label: 'Direct Wi-Fi',
        icon: Icons.wifi_rounded,
        accent: AppColors.teal,
      ),
      (
        mode: ConnectionMode.cloud,
        label: 'Cloud',
        icon: Icons.cloud_rounded,
        accent: AppColors.running,
      ),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          runSpacing: 4,
          children: [
              Text(
              'LINK MODE',
              style: TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.w800,
                letterSpacing: 0.9,
                color: Theme.of(context).colorScheme.onSurface
                    .withValues(alpha: 0.62),
              ),
            ),
            if (onManage != null)
              InkWell(
                borderRadius: BorderRadius.circular(8),
                onTap: onManage,
                child: const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.tune_rounded, size: 13, color: AppColors.cyan),
                      SizedBox(width: 4),
                      Text(
                        'Pair / Wi-Fi',
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                          color: AppColors.cyan,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: modes.map((m) {
            final isActive = selected == m.mode;
            return InkWell(
              borderRadius: BorderRadius.circular(10),
              onTap: () => onSelect(m.mode),
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 7,
                ),
                decoration: BoxDecoration(
                  color: isActive
                      ? m.accent.withValues(alpha: 0.18)
                      : Theme.of(context).colorScheme.surfaceContainerHighest
                            .withValues(alpha: 0.45),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: isActive ? m.accent : Theme.of(context).dividerColor,
                    width: isActive ? 1.4 : 1,
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      m.icon,
                      size: 15,
                      color: isActive
                          ? m.accent
                          : Theme.of(context).colorScheme.onSurface
                                .withValues(alpha: 0.65),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      m.label,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: isActive
                            ? FontWeight.w800
                            : FontWeight.w600,
                        color: isActive
                            ? m.accent
                            : Theme.of(context).colorScheme.onSurface
                                  .withValues(alpha: 0.85),
                      ),
                    ),
                  ],
                ),
              ),
            );
          }).toList(),
        ),
      ],
    );
  }
}

class _QuickActionTile extends StatelessWidget {
  final String title;
  final String subtitle;
  final IconData icon;
  final Color accent;
  final bool highlighted;
  final bool enabled;
  final bool busy;
  final VoidCallback? onTap;

  const _QuickActionTile({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.accent,
    this.highlighted = false,
    this.enabled = true,
    this.busy = false,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final active = enabled && onTap != null;
    final tint = active ? accent : Theme.of(context).disabledColor;
    final bg = highlighted && active
        ? accent.withValues(alpha: 0.14)
        : Theme.of(context).colorScheme.surfaceContainerHighest
              .withValues(alpha: active ? 0.55 : 0.25);

    return Material(
      color: bg,
      borderRadius: BorderRadius.circular(13),
      child: InkWell(
        borderRadius: BorderRadius.circular(13),
        onTap: active ? onTap : null,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(13),
            border: Border.all(
              color: highlighted && active
                  ? accent.withValues(alpha: 0.55)
                  : Theme.of(context).dividerColor
                        .withValues(alpha: active ? 0.9 : 0.4),
              width: highlighted && active ? 1.3 : 1,
            ),
          ),
          child: Row(
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: tint.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: busy
                    ? Padding(
                        padding: const EdgeInsets.all(9),
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: accent,
                        ),
                      )
                    : Icon(icon, size: 18, color: tint),
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w800,
                        color: active
                            ? Theme.of(context).colorScheme.onSurface
                            : Theme.of(context).disabledColor,
                      ),
                    ),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 10.5,
                        color: active
                            ? Theme.of(context).colorScheme.onSurface
                                  .withValues(alpha: 0.65)
                            : Theme.of(context).disabledColor,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
