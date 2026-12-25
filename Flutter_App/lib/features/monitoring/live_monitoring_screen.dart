import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/providers.dart';
import '../../core/constants/protocol_constants.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/command_utils.dart';
import '../../domain/models/connection_status.dart';
import '../../domain/models/device_snapshot.dart';
import '../../domain/models/display_state.dart';
import '../../domain/models/telemetry.dart';
import '../../shared/widgets/command_helper.dart';
import '../../shared/widgets/connectivity_banner.dart';
import '../../shared/widgets/section_card.dart';
import '../../shared/widgets/status_pill.dart';

enum _MonitorTab {
  overview('Overview'),
  sensors('Sensors'),
  outputs('Outputs'),
  network('Network & Cloud'),
  events('Alerts & Feed');

  final String label;
  const _MonitorTab(this.label);
}

class LiveMonitoringScreen extends ConsumerStatefulWidget {
  const LiveMonitoringScreen({super.key});

  @override
  ConsumerState<LiveMonitoringScreen> createState() =>
      _LiveMonitoringScreenState();
}

class _LiveMonitoringScreenState extends ConsumerState<LiveMonitoringScreen> {
  _MonitorTab _tab = _MonitorTab.overview;
  int _windowMinutes = 5;

  @override
  Widget build(BuildContext context) {
    final snap =
        ref.watch(deviceSnapshotProvider).value ?? const DeviceSnapshot();
    final feed = ref.watch(liveActivityFeedProvider);
    final role = ref.watch(authControllerProvider).effectiveRole;
    final sessionBytes = ref.watch(sessionBandwidthProvider);
    final totalBytes = ref.watch(
      appPreferencesProvider.select((p) => p.bandwidthTotalBytes),
    );
    final history = snap.history;
    final cutoff = DateTime.now().subtract(Duration(minutes: _windowMinutes));
    final visible = history.where((s) => s.timestamp.isAfter(cutoff)).toList();

    return ListView(
      padding: const EdgeInsets.all(AppSpacing.md),
      children: [
        if (!snap.isLive) ...[
          CachedDataBanner(status: snap.connectionStatus),
          const SizedBox(height: 12),
        ],

        // Top section selector covering Sensors, Outputs, Network/Cloud, OLED, Alerts & Feed
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: _MonitorTab.values.map((t) {
              return Padding(
                padding: const EdgeInsets.only(right: 8),
                child: ChoiceChip(
                  label: Text(t.label),
                  selected: _tab == t,
                  onSelected: (_) => setState(() => _tab = t),
                ),
              );
            }).toList(),
          ),
        ),
        const SizedBox(height: 12),

        switch (_tab) {
          _MonitorTab.overview => _buildOverview(
            context,
            snap: snap,
            feed: feed,
            roleCanControl: role.canControl,
            sessionBytes: sessionBytes,
            totalBytes: totalBytes,
            visible: visible,
          ),
          _MonitorTab.sensors => _buildSensorsSection(context, snap, visible),
          _MonitorTab.outputs => _buildOutputsSection(context, snap),
          _MonitorTab.network => _buildNetworkSection(
            context,
            snap: snap,
            roleCanControl: role.canControl,
            sessionBytes: sessionBytes,
            totalBytes: totalBytes,
          ),
          _MonitorTab.events => _buildEventsSection(context, snap, feed),
        },
      ],
    );
  }

  Widget _buildOverview(
    BuildContext context, {
    required DeviceSnapshot snap,
    required List<LiveEventEntry> feed,
    required bool roleCanControl,
    required int sessionBytes,
    required int totalBytes,
    required List<TelemetrySample> visible,
  }) {
    final tel = snap.telemetry;
    final rep = snap.reportedState;
    final activeAlerts = snap.unacknowledgedActiveAlerts;
    final gasFault = tel?.gas.isFault == true;
    final dhtFault = tel?.dht.isFault == true;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Compact live KPI row: Sensors + Stage Outputs + Cloud/Network + Alerts
        LayoutBuilder(
          builder: (context, c) {
            final cols = c.maxWidth >= 900 ? 4 : (c.maxWidth >= 460 ? 2 : 1);
            final w = (c.maxWidth - (cols - 1) * 12) / cols;
            return Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [
                SizedBox(
                  width: w,
                  child: _MiniStatCard(
                    title: 'MQ-2 Gas',
                    value: snap.isLive && tel?.gas.raw != null && !gasFault
                        ? '${tel!.gas.raw} ADC'
                        : (gasFault ? 'FAULT' : '--'),
                    subtitle: gasFault
                        ? 'Protection offline'
                        : '${tel?.gas.voltage?.toStringAsFixed(2) ?? '--'} V • ${tel?.gas.state ?? 'WAIT'}',
                    color: gasFault || tel?.gas.isAlarm == true
                        ? AppColors.emergency
                        : AppColors.cyan,
                    icon: Icons.air_rounded,
                  ),
                ),
                SizedBox(
                  width: w,
                  child: _MiniStatCard(
                    title: 'Temp / Humidity',
                    value:
                        snap.isLive && tel?.dht.tempC != null && !dhtFault
                        ? '${tel!.dht.tempC!.toStringAsFixed(1)} °C'
                        : (dhtFault ? 'FAULT' : '--'),
                    subtitle: dhtFault
                        ? 'DHT11 read error'
                        : 'Humidity ${tel?.dht.humidity?.toStringAsFixed(0) ?? '--'}%',
                    color: dhtFault || tel?.dht.isAlarm == true
                        ? AppColors.emergency
                        : AppColors.running,
                    icon: Icons.thermostat_rounded,
                  ),
                ),
                SizedBox(
                  width: w,
                  child: _MiniStatCard(
                    title: 'Active Outputs',
                    value: '${rep.activeOutputCount}/4 ON',
                    subtitle:
                        'Rev #${rep.revision} • ${safetyLockLabel(rep.safetyLock)}',
                    color: rep.hasSafetyLock
                        ? AppColors.emergency
                        : (rep.activeOutputCount > 0
                              ? AppColors.running
                              : AppColors.teal),
                    icon: Icons.bolt_rounded,
                  ),
                ),
                SizedBox(
                  width: w,
                  child: _MiniStatCard(
                    title: 'Network / Alerts',
                    value: snap.connectionStatus.activePath == 'cloud'
                        ? 'Cloud Live'
                        : (snap.connectionStatus.activePath == 'local'
                              ? 'LAN Live'
                              : 'Offline'),
                    subtitle:
                        'RSSI ${tel?.net.rssi ?? 0} dBm • ${activeAlerts.length} alert(s)',
                    color: activeAlerts.isNotEmpty
                        ? AppColors.emergency
                        : (snap.isLive ? AppColors.cyan : AppColors.warning),
                    icon: Icons.wifi_tethering_rounded,
                  ),
                ),
              ],
            );
          },
        ),
        const SizedBox(height: 12),

        // Quick OLED Control Card right inside Live Monitoring
        _buildQuickOledCard(context, snap, roleCanControl),
        const SizedBox(height: 12),

        // Outputs & Network side by side on wide screens
        LayoutBuilder(
          builder: (context, c) {
            final isWide = c.maxWidth >= 820;
            final outCard = _buildOutputsSection(context, snap);
            final netCard = _buildNetworkSection(
              context,
              snap: snap,
              roleCanControl: roleCanControl,
              sessionBytes: sessionBytes,
              totalBytes: totalBytes,
              includeOledCard: false,
            );
            if (isWide) {
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: outCard),
                  const SizedBox(width: 12),
                  Expanded(child: netCard),
                ],
              );
            }
            return Column(
              children: [outCard, const SizedBox(height: 12), netCard],
            );
          },
        ),
        const SizedBox(height: 12),

        // Live Alerts & Stage Notifications Feed
        _buildEventsSection(context, snap, feed, maxFeedItems: 8),
        const SizedBox(height: 12),

        // Compact sensor trend graphs
        _buildSensorsSection(context, snap, visible),
      ],
    );
  }

  Widget _buildQuickOledCard(
    BuildContext context,
    DeviceSnapshot snap,
    bool roleCanControl,
  ) {
    final display = snap.display;
    final busy =
        snap.isActionPending(ProtocolActions.setDisplay) ||
        ref.watch(inFlightCommandsProvider).contains(ProtocolActions.setDisplay);
    final canAct = roleCanControl && snap.isLive && !busy;

    Future<void> switchOled(DisplayMode mode) => dispatchCommandWithFeedback(
      context,
      ref,
      action: ProtocolActions.setDisplay,
      params: {'mode': mode.wireValue, 'text': '', 'durationS': 0},
    );

    return SectionCard(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SectionHeader(
            title: 'OLED Control (Live)',
            subtitle: display.detected
                ? '${display.driver} @ ${display.i2cAddress} • Showing ${display.mode.label}'
                : 'OLED not detected on ESP32',
            icon: Icons.monitor_rounded,
            accent: AppColors.cyan,
            trailing: TextButton(
              onPressed: () =>
                  ref.read(navigationIndexProvider.notifier).setIndex(5),
              child: const Text('Full Panel'),
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              DisplayMode.auto,
              DisplayMode.team,
              DisplayMode.logo,
              DisplayMode.telemetry,
              DisplayMode.alerts,
            ].map((m) {
              return ChoiceChip(
                label: Text(m.label),
                selected: display.mode == m,
                onSelected: canAct ? (_) => switchOled(m) : null,
              );
            }).toList(),
          ),
        ],
      ),
    );
  }

  Widget _buildOutputsSection(BuildContext context, DeviceSnapshot snap) {
    final rep = snap.reportedState;
    final gasFault = snap.telemetry?.gas.isFault == true;
    return SectionCard(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SectionHeader(
            title: 'Outputs & Stages (Live)',
            subtitle:
                'Reported by ESP32 • Rev #${rep.revision} • No feedback sensor',
            icon: Icons.account_tree_rounded,
            accent: AppColors.running,
          ),
          const SizedBox(height: 10),
          ...kStageDescriptors.map((stage) {
            final n = stage.stageNumber;
            final on = rep.isStageOn(n);
            final spd = rep.stageSpeed(n);
            final ramp = rep.stageRampPct(n);
            final isS2 = !stage.switchable;
            final color = (isS2 && gasFault)
                ? AppColors.emergency
                : (isS2
                      ? AppColors.cyan
                      : (on ? AppColors.running : AppColors.darkTextMuted));
            final badgeText = isS2
                ? (gasFault ? 'FAULT' : (snap.telemetry?.gas.state ?? 'MON'))
                : (!snap.isLive
                      ? 'WAIT'
                      : (on
                            ? (stage.supportsSpeed ? 'ON $spd% ($ramp%)' : 'ON')
                            : 'OFF'));
            return Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Icon(stage.icon, size: 17, color: color),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      alignment: WrapAlignment.spaceBetween,
                      children: [
                        Text(
                          'S$n • ${stage.shortTitle} (${stage.actuatorLabel})',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        StatusPill(
                          label: badgeText,
                          color: color,
                          compact: true,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            );
          }),
          const Divider(height: 16),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              StatusPill(
                label: rep.buzzer.silenced
                    ? 'Buzzer Muted (${rep.buzzer.silenceLeftS}s)'
                    : 'Buzzer Armed',
                color: rep.buzzer.silenced
                    ? AppColors.warning
                    : AppColors.running,
                compact: true,
              ),
              if (rep.buzzer.isTesting)
                StatusPill(
                  label: 'Test: ${rep.buzzer.testPattern}',
                  color: AppColors.cyan,
                  compact: true,
                ),
              StatusPill(
                label: 'Lock: ${safetyLockLabel(rep.safetyLock)}',
                color: rep.hasSafetyLock
                    ? AppColors.emergency
                    : AppColors.darkTextMuted,
                compact: true,
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildNetworkSection(
    BuildContext context, {
    required DeviceSnapshot snap,
    required bool roleCanControl,
    required int sessionBytes,
    required int totalBytes,
    bool includeOledCard = true,
  }) {
    final tel = snap.telemetry;
    final net = tel?.net;
    final hb = snap.heartbeat;
    final pathColor = switch (snap.connectionStatus.state) {
      LivenessState.cloudConnected => AppColors.running,
      LivenessState.localConnected => AppColors.cyan,
      LivenessState.reconnecting ||
      LivenessState.staleTelemetry => AppColors.warning,
      _ => AppColors.emergency,
    };

    return Column(
      children: [
        SectionCard(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SectionHeader(
                title: 'Networking & Cloud',
                subtitle: snap.connectionStatus.primaryHeadline(),
                icon: Icons.cloud_queue_rounded,
                accent: pathColor,
              ),
              const SizedBox(height: 10),
              _InfoRow('Active Path', snap.connectionStatus.activePath.toUpperCase()),
              _InfoRow('ESP32 Mode', net?.mode ?? snap.settings.connectionMode),
              _InfoRow('Wi-Fi', net?.wifi == true ? 'Connected' : 'Down'),
              _InfoRow('IP Address', net?.ip.isNotEmpty == true ? net!.ip : '--'),
              _InfoRow('Signal (RSSI)', '${net?.rssi ?? 0} dBm'),
              _InfoRow('Cloud Link', net?.cloud == true ? 'ONLINE' : 'OFFLINE / WAIT'),
              _InfoRow('Free Heap', tel != null ? '${(tel.heap / 1024).toStringAsFixed(1)} KB' : '--'),
              _InfoRow('Firmware', snap.meta?.fwVersion.isNotEmpty == true ? 'v${snap.meta!.fwVersion}' : '--'),
              _InfoRow('Uptime', formatUptime(hb?.uptimeMs ?? tel?.uptimeMs ?? 0)),
              _InfoRow('Heartbeat Seq', '#${hb?.seq ?? 0}'),
              _InfoRow('Data Used', '${formatBytes(sessionBytes)} session • ${formatBytes(totalBytes)} total'),
            ],
          ),
        ),
        if (includeOledCard) ...[
          const SizedBox(height: 12),
          _buildQuickOledCard(context, snap, roleCanControl),
        ],
      ],
    );
  }

  Widget _buildEventsSection(
    BuildContext context,
    DeviceSnapshot snap,
    List<LiveEventEntry> feed, {
    int maxFeedItems = 30,
  }) {
    final activeAlerts = snap.unacknowledgedActiveAlerts;
    final visibleFeed = feed.take(maxFeedItems).toList();

    return SectionCard(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SectionHeader(
            title: 'Alerts & Stage Notifications (${visibleFeed.length})',
            subtitle: 'Live stream of stage switches, sensor alerts & cloud status',
            icon: Icons.notifications_active_outlined,
            accent: activeAlerts.isEmpty
                ? AppColors.cyan
                : AppColors.emergency,
            trailing: visibleFeed.isEmpty
                ? null
                : TextButton(
                    onPressed: () =>
                        ref.read(liveActivityFeedProvider.notifier).clear(),
                    child: const Text('Clear'),
                  ),
          ),
          const SizedBox(height: 8),
          if (activeAlerts.isNotEmpty) ...[
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: activeAlerts.map((a) {
                return StatusPill(
                  label: '${alertTypeTitle(a.type)} (${a.level})',
                  color: a.isCritical ? AppColors.emergency : AppColors.warning,
                  compact: true,
                );
              }).toList(),
            ),
            const SizedBox(height: 10),
          ],
          if (visibleFeed.isEmpty)
            Text(
              'Waiting for live stage switches, OLED updates, or alert events...',
              style: Theme.of(context).textTheme.bodySmall,
            )
          else
            ...visibleFeed.map((e) {
              final c = e.severity == 'CRITICAL'
                  ? AppColors.emergency
                  : (e.severity == 'WARNING'
                        ? AppColors.warning
                        : (e.category == 'STAGE'
                              ? AppColors.running
                              : AppColors.cyan));
              return Padding(
                padding: const EdgeInsets.only(bottom: 7),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      margin: const EdgeInsets.only(top: 4),
                      width: 8,
                      height: 8,
                      decoration: BoxDecoration(
                        color: c,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${e.title}  •  ${formatClock(e.timestamp)}',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: c,
                            ),
                          ),
                          if (e.detail.isNotEmpty)
                            Text(
                              e.detail,
                              style: Theme.of(context).textTheme.bodySmall
                                  ?.copyWith(fontSize: 11.5),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              );
            }),
        ],
      ),
    );
  }

  Widget _buildSensorsSection(
    BuildContext context,
    DeviceSnapshot snap,
    List<TelemetrySample> visible,
  ) {
    final tel = snap.telemetry;
    final settings = snap.settings;

    return LayoutBuilder(
      builder: (context, constraints) {
        final isLandscape = constraints.maxWidth > constraints.maxHeight;
        final useGrid =
            constraints.maxWidth >= 780 ||
            (isLandscape && constraints.maxWidth >= 580);
        final chartHeight = constraints.maxHeight < 440 ? 185.0 : 230.0;

        final charts = [
          _MetricChartCard(
            title: 'MQ-2 Gas',
            subtitle: 'raw ADC — not ppm',
            unit: 'ADC',
            decimals: 0,
            currentValue:
                snap.isLive && tel?.gas.raw != null && !tel!.gas.isFault
                ? tel.gas.raw!.toDouble()
                : null,
            threshold: settings.gasThresholdRaw.toDouble(),
            color: AppColors.cyan,
            samples: visible,
            valueSelector: (s) => s.gasFault ? null : s.gasRaw,
            isFault: tel?.gas.isFault ?? false,
            faultLabel: tel?.gas.isWarmup == true
                ? 'Sensor warming up (${tel!.gas.warmupLeftS}s)'
                : 'No data / Sensor fault',
            isLive: snap.isLive,
            height: chartHeight,
          ),
          _MetricChartCard(
            title: 'Temperature',
            subtitle: 'DHT11 ambient / oven simulation',
            unit: '°C',
            decimals: 1,
            currentValue:
                snap.isLive && tel?.dht.tempC != null && !tel!.dht.isFault
                ? tel.dht.tempC
                : null,
            threshold: settings.tempThresholdC,
            color: AppColors.running,
            samples: visible,
            valueSelector: (s) => s.dhtFault ? null : s.tempC,
            isFault: tel?.dht.isFault ?? false,
            faultLabel: 'No data / DHT11 fault',
            isLive: snap.isLive,
            height: chartHeight,
          ),
          _MetricChartCard(
            title: 'Humidity',
            subtitle: 'DHT11 relative humidity',
            unit: '%',
            decimals: 0,
            currentValue:
                snap.isLive && tel?.dht.humidity != null && !tel!.dht.isFault
                ? tel.dht.humidity
                : null,
            color: AppColors.info,
            samples: visible,
            valueSelector: (s) => s.dhtFault ? null : s.humidity,
            isFault: tel?.dht.isFault ?? false,
            faultLabel: 'No data / DHT11 fault',
            isLive: snap.isLive,
            height: chartHeight,
          ),
          _MetricChartCard(
            title: 'Turbidity',
            subtitle: 'Estimated water clarity',
            unit: 'NTU',
            decimals: 1,
            currentValue: snap.isLive ? tel?.turbidity.ntu : null,
            color: AppColors.warning,
            samples: visible,
            valueSelector: (s) => s.turbidityNtu,
            isFault: false,
            faultLabel: 'No simulated samples yet',
            badge: 'SIMULATED',
            isLive: snap.isLive,
            height: chartHeight,
          ),
        ];

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              alignment: WrapAlignment.spaceBetween,
              children: [
                Text(
                  'Live Sensor Trends (${visible.length} pts)',
                  style: Theme.of(context).textTheme.titleMedium
                      ?.copyWith(fontWeight: FontWeight.w800),
                ),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: SegmentedButton<int>(
                    segments: const [
                      ButtonSegment(value: 2, label: Text('2m')),
                      ButtonSegment(value: 5, label: Text('5m')),
                      ButtonSegment(value: 15, label: Text('15m')),
                    ],
                    selected: {_windowMinutes},
                    onSelectionChanged: (s) =>
                        setState(() => _windowMinutes = s.first),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            if (useGrid)
              Column(
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(child: charts[0]),
                      const SizedBox(width: 12),
                      Expanded(child: charts[1]),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(child: charts[2]),
                      const SizedBox(width: 12),
                      Expanded(child: charts[3]),
                    ],
                  ),
                ],
              )
            else
              ...charts.map(
                (c) => Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: c,
                ),
              ),
          ],
        );
      },
    );
  }
}

class _MiniStatCard extends StatelessWidget {
  final String title;
  final String value;
  final String subtitle;
  final Color color;
  final IconData icon;

  const _MiniStatCard({
    required this.title,
    required this.value,
    required this.subtitle,
    required this.color,
    required this.icon,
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
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall
                      ?.copyWith(fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              value,
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w900,
                color: color,
              ),
            ),
          ),
          const SizedBox(height: 2),
          Text(
            subtitle,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(fontSize: 11),
          ),
        ],
      ),
    );
  }
}

class _InfoRow extends StatelessWidget {
  final String label;
  final String value;
  const _InfoRow(this.label, this.value);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2.5),
      child: Row(
        children: [
          Expanded(
            flex: 2,
            child: Text(
              label,
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(fontWeight: FontWeight.w600),
            ),
          ),
          Expanded(
            flex: 3,
            child: Text(
              value,
              textAlign: TextAlign.right,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
  }
}

class _MetricChartCard extends StatelessWidget {
  final String title;
  final String subtitle;
  final String unit;
  final int decimals;
  final double? currentValue;
  final double? threshold;
  final Color color;
  final List<TelemetrySample> samples;
  final double? Function(TelemetrySample) valueSelector;
  final bool isFault;
  final String faultLabel;
  final String? badge;
  final bool isLive;
  final double height;

  const _MetricChartCard({
    required this.title,
    required this.subtitle,
    required this.unit,
    required this.decimals,
    required this.currentValue,
    this.threshold,
    required this.color,
    required this.samples,
    required this.valueSelector,
    required this.isFault,
    required this.faultLabel,
    this.badge,
    required this.isLive,
    required this.height,
  });

  @override
  Widget build(BuildContext context) {
    final spots = <FlSpot>[];
    final validValues = <double>[];
    int? baseMs;
    if (samples.isNotEmpty) {
      baseMs = samples.first.timestamp.millisecondsSinceEpoch;
      for (final s in samples) {
        final v = valueSelector(s);
        if (v == null || !v.isFinite) {
          spots.add(FlSpot.nullSpot);
        } else {
          final x = (s.timestamp.millisecondsSinceEpoch - baseMs) / 1000.0;
          spots.add(FlSpot(x, v));
          validValues.add(v);
        }
      }
    }

    final displayVal = !isLive
        ? '—'
        : (currentValue == null
              ? (isFault ? 'FAULT' : '--')
              : '${currentValue!.toStringAsFixed(decimals)} $unit');

    return SectionCard(
      padding: const EdgeInsets.all(14),
      child: SizedBox(
        height: height,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 13.5,
                        ),
                      ),
                      Text(
                        subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodySmall
                            ?.copyWith(fontSize: 10.5),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 6),
                Flexible(
                  child: Wrap(
                    spacing: 6,
                    runSpacing: 2,
                    alignment: WrapAlignment.end,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      if (badge != null)
                        StatusPill(
                          label: badge!,
                          color: AppColors.warning,
                          compact: true,
                        ),
                      Text(
                        displayVal,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontWeight: FontWeight.w900,
                          fontSize: 15,
                          color: isFault ? AppColors.emergency : color,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Expanded(
              child: (validValues.isEmpty || baseMs == null)
                  ? Center(
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 8,
                        ),
                        decoration: BoxDecoration(
                          color:
                              (isFault
                                      ? AppColors.emergency
                                      : AppColors.darkTextMuted)
                                  .withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(
                          faultLabel,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            color: isFault
                                ? AppColors.emergency
                                : AppColors.darkTextMuted,
                          ),
                        ),
                      ),
                    )
                  : _buildLineChart(context, spots, validValues, baseMs),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildLineChart(
    BuildContext context,
    List<FlSpot> spots,
    List<double> validValues,
    int baseMs,
  ) {
    var minY = validValues.reduce(math.min);
    var maxY = validValues.reduce(math.max);
    if (threshold != null) {
      minY = math.min(minY, threshold!);
      maxY = math.max(maxY, threshold!);
    }
    final span = (maxY - minY).abs();
    final pad = span < 1 ? 5.0 : span * 0.15;
    final chartMinY = math.max(0.0, minY - pad);
    final chartMaxY = maxY + pad;

    final finiteSpots = spots.where((p) => p != FlSpot.nullSpot).toList();
    final maxX = math.max(finiteSpots.last.x, 10.0);
    final lineColor = isLive ? color : AppColors.darkTextMuted;

    return Stack(
      children: [
        LineChart(
          LineChartData(
            minX: 0,
            maxX: maxX,
            minY: chartMinY,
            maxY: chartMaxY,
            clipData: const FlClipData.all(),
            borderData: FlBorderData(show: false),
            gridData: FlGridData(
              show: true,
              drawVerticalLine: false,
              getDrawingHorizontalLine: (_) => FlLine(
                color: Theme.of(context).dividerColor.withValues(alpha: 0.3),
                strokeWidth: 1,
              ),
            ),
            extraLinesData: threshold == null
                ? null
                : ExtraLinesData(
                    horizontalLines: [
                      HorizontalLine(
                        y: threshold!,
                        color: AppColors.warning.withValues(alpha: 0.9),
                        strokeWidth: 1.5,
                        dashArray: [5, 4],
                        label: HorizontalLineLabel(
                          show: true,
                          alignment: Alignment.topRight,
                          style: const TextStyle(
                            color: AppColors.warning,
                            fontSize: 9.5,
                            fontWeight: FontWeight.w700,
                          ),
                          labelResolver: (_) =>
                              'Thr ${threshold!.toStringAsFixed(decimals)}',
                        ),
                      ),
                    ],
                  ),
            titlesData: FlTitlesData(
              topTitles: const AxisTitles(
                sideTitles: SideTitles(showTitles: false),
              ),
              rightTitles: const AxisTitles(
                sideTitles: SideTitles(showTitles: false),
              ),
              leftTitles: AxisTitles(
                sideTitles: SideTitles(
                  showTitles: true,
                  reservedSize: 38,
                  getTitlesWidget: (v, _) => Text(
                    v.toStringAsFixed(decimals == 0 ? 0 : 1),
                    style: const TextStyle(fontSize: 9.5),
                  ),
                ),
              ),
              bottomTitles: AxisTitles(
                sideTitles: SideTitles(
                  showTitles: true,
                  reservedSize: 18,
                  interval: math.max(maxX / 2, 5),
                  getTitlesWidget: (v, _) {
                    final dt = DateTime.fromMillisecondsSinceEpoch(
                      baseMs + (v * 1000).round(),
                    );
                    return Padding(
                      padding: const EdgeInsets.only(top: 3),
                      child: Text(
                        formatClock(dt),
                        style: const TextStyle(fontSize: 9),
                      ),
                    );
                  },
                ),
              ),
            ),
            lineBarsData: [
              LineChartBarData(
                spots: spots,
                isCurved: false,
                color: lineColor,
                barWidth: 2.2,
                dotData: FlDotData(show: finiteSpots.length <= 2),
                belowBarData: BarAreaData(
                  show: true,
                  color: lineColor.withValues(alpha: 0.14),
                ),
              ),
            ],
          ),
          duration: Duration.zero,
        ),
        if (isFault)
          Positioned(
            top: 4,
            left: 42,
            child: StatusPill(
              label: faultLabel,
              color: AppColors.emergency,
              compact: true,
            ),
          ),
      ],
    );
  }
}
