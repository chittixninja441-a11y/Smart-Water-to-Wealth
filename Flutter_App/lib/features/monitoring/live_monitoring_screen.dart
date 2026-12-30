import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/providers.dart';
import '../../core/services/demo_controller.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/command_utils.dart';
import '../../domain/models/device_snapshot.dart';
import '../../domain/models/telemetry.dart';
import '../../shared/widgets/connectivity_banner.dart';
import '../../shared/widgets/section_card.dart';
import '../../shared/widgets/status_pill.dart';

class LiveMonitoringScreen extends ConsumerStatefulWidget {
  const LiveMonitoringScreen({super.key});

  @override
  ConsumerState<LiveMonitoringScreen> createState() =>
      _LiveMonitoringScreenState();
}

class _LiveMonitoringScreenState extends ConsumerState<LiveMonitoringScreen> {
  int _windowMinutes = 5;

  @override
  Widget build(BuildContext context) {
    final snap =
        ref.watch(deviceSnapshotProvider).value ?? const DeviceSnapshot();
    final demo = ref.watch(demoControllerProvider);
    final simMode = demo.simActive;
    final history = simMode ? demo.simHistory : snap.history;
    final tel = snap.telemetry;
    final settings = snap.settings;
    final anchor = history.isNotEmpty &&
            DateTime.now().difference(history.last.timestamp).abs() >
                Duration(minutes: _windowMinutes)
        ? history.last.timestamp
        : DateTime.now();
    final cutoff = anchor.subtract(Duration(minutes: _windowMinutes));
    final visible = history.where((s) => s.timestamp.isAfter(cutoff)).toList();
    final gasAlertFault = snap.activeAlerts.any(
      (a) => a.active && a.type == 'GAS_SENSOR_FAULT',
    );
    final gasFault = !simMode && ((tel?.gas.isFault ?? false) || gasAlertFault);
    final gasWarmup = !simMode && !gasFault && (tel?.gas.isWarmup ?? false);
    final effectiveLive = simMode || snap.isLive;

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
            subtitle: simMode
                ? 'DEMO / SIMULATION — not real ADC'
                : 'raw ADC — not ppm',
            icon: Icons.air_rounded,
            unit: 'ADC',
            decimals: 0,
            currentValue: simMode
                ? demo.simGasRaw
                : (snap.isLive && tel?.gas.raw != null && !tel!.gas.isFault
                      ? tel.gas.raw!.toDouble()
                      : null),
            threshold: settings.gasThresholdRaw.toDouble(),
            color: AppColors.cyan,
            samples: visible,
            valueSelector: (s) => s.gasFault ? null : s.gasRaw,
            isFault: gasFault || gasWarmup,
            faultLabel: gasFault
                ? 'No data / Sensor fault'
                : 'Sensor warming up (${tel?.gas.warmupLeftS ?? 0}s)',
            badge: simMode ? 'DEMO SIM' : null,
            isLive: effectiveLive,
            height: chartHeight,
          ),
          _MetricChartCard(
            title: 'Temperature',
            subtitle: simMode
                ? 'DEMO / SIMULATION — not real DHT11'
                : 'DHT11 ambient / oven simulation',
            icon: Icons.thermostat_rounded,
            unit: '°C',
            decimals: 1,
            currentValue: simMode
                ? demo.simTempC
                : (snap.isLive && tel?.dht.tempC != null && !tel!.dht.isFault
                      ? tel.dht.tempC
                      : null),
            threshold: settings.tempThresholdC,
            color: AppColors.running,
            samples: visible,
            valueSelector: (s) => s.dhtFault ? null : s.tempC,
            isFault: !simMode && (tel?.dht.isFault ?? false),
            faultLabel: 'No data / DHT11 fault',
            badge: simMode ? 'DEMO SIM' : null,
            isLive: effectiveLive,
            height: chartHeight,
          ),
          _MetricChartCard(
            title: 'Humidity',
            subtitle: simMode
                ? 'DEMO / SIMULATION — not real DHT11'
                : 'DHT11 relative humidity',
            icon: Icons.water_drop_rounded,
            unit: '%',
            decimals: 0,
            currentValue: simMode
                ? demo.simHumidity
                : (snap.isLive &&
                          tel?.dht.humidity != null &&
                          !tel!.dht.isFault
                      ? tel.dht.humidity
                      : null),
            color: AppColors.info,
            samples: visible,
            valueSelector: (s) => s.dhtFault ? null : s.humidity,
            isFault: !simMode && (tel?.dht.isFault ?? false),
            faultLabel: 'No data / DHT11 fault',
            badge: simMode ? 'DEMO SIM' : null,
            isLive: effectiveLive,
            height: chartHeight,
          ),
          _MetricChartCard(
            title: 'Turbidity',
            subtitle: simMode
                ? 'DEMO / SIMULATION — estimated clarity'
                : 'Estimated water clarity',
            icon: Icons.opacity_rounded,
            unit: 'NTU',
            decimals: 1,
            currentValue: simMode
                ? demo.simTurbidity
                : (snap.isLive ? tel?.turbidity.ntu : null),
            color: AppColors.warning,
            samples: visible,
            valueSelector: (s) => s.turbidityNtu,
            isFault: false,
            faultLabel: 'No simulated samples yet',
            badge: simMode ? 'DEMO SIM' : 'SIMULATED',
            isLive: effectiveLive,
            height: chartHeight,
          ),
          _MetricChartCard(
            title: 'Water pH',
            subtitle: simMode
                ? 'DEMO / SIMULATION — no physical pH probe'
                : 'Estimated water pH (no probe)',
            icon: Icons.science_outlined,
            unit: 'pH',
            decimals: 1,
            currentValue: simMode
                ? simulatedPhFromNtu(demo.simTurbidity)
                : (snap.isLive && tel?.turbidity.ntu != null
                      ? simulatedPhFromNtu(tel!.turbidity.ntu!)
                      : null),
            color: AppColors.teal,
            samples: visible,
            valueSelector: (s) => s.turbidityNtu != null
                ? simulatedPhFromNtu(s.turbidityNtu!)
                : null,
            isFault: false,
            faultLabel: 'No simulated samples yet',
            badge: simMode ? 'DEMO SIM' : 'SIMULATED',
            isLive: effectiveLive,
            height: chartHeight,
          ),
        ];

        return ListView(
          padding: const EdgeInsets.all(AppSpacing.md),
          children: [
            if (simMode) ...[
              Container(
                key: const Key('monitoring_demo_sim_banner'),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppColors.warning.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: AppColors.warning.withValues(alpha: 0.65),
                  ),
                ),
                child: Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  alignment: WrapAlignment.spaceBetween,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          Icons.science_rounded,
                          color: AppColors.warning,
                          size: 20,
                        ),
                        const SizedBox(width: 8),
                        Flexible(
                          child: Text(
                            'DEMO / SIMULATION DATA — Not real sensor readings (${demo.simSecondsLeft}s left)',
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w800,
                              color: AppColors.warning,
                            ),
                          ),
                        ),
                      ],
                    ),
                    OutlinedButton.icon(
                      onPressed: () => ref
                          .read(demoControllerProvider.notifier)
                          .stopSimulationDemo(
                            reason: 'Sensor simulation stopped.',
                          ),
                      icon: const Icon(Icons.stop_rounded, size: 16),
                      label: const Text('Stop Demo'),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
            ] else if (!snap.isLive) ...[
              CachedDataBanner(status: snap.connectionStatus),
              const SizedBox(height: 12),
            ],
            Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              alignment: WrapAlignment.spaceBetween,
              children: [
                Text(
                  simMode
                      ? 'Demo Simulation Trends (${visible.length} pts)'
                      : 'Live Sensor Trends (${visible.length} pts)',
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
            if (!simMode) ...[
              _DualTankWaterCard(
                waterLevel: tel?.waterLevel ?? const WaterLevelReading(),
                isLive: snap.isLive,
              ),
              const SizedBox(height: 12),
            ],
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

class _DualTankWaterCard extends StatelessWidget {
  final WaterLevelReading waterLevel;
  final bool isLive;

  const _DualTankWaterCard({
    required this.waterLevel,
    required this.isLive,
  });

  @override
  Widget build(BuildContext context) {
    final active = isLive && waterLevel.enabled;
    final stateColor = !active
        ? AppColors.darkTextMuted
        : ((waterLevel.hasFault || waterLevel.lockLow)
              ? AppColors.emergency
              : (waterLevel.lockOverflow
                    ? AppColors.warning
                    : (waterLevel.state == 'PUMPING'
                          ? AppColors.running
                          : AppColors.info)));

    Widget tankBar({
      required String label,
      required String pinLabel,
      required int pct,
      required int raw,
      required int offRaw,
      required bool fault,
      required bool alert,
      required String alertText,
      required Color barColor,
    }) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 4,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                '$label ($pinLabel)',
                style: const TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
              Text(
                active
                    ? (fault
                          ? 'FAULT • off $offRaw / on $raw'
                          : '$pct%  •  raw $raw (off $offRaw)')
                    : '--',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: (fault || alert) && active
                      ? barColor
                      : AppColors.darkTextMuted,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: LinearProgressIndicator(
              value: active ? (pct / 100.0).clamp(0.0, 1.0) : 0.0,
              minHeight: 10,
              backgroundColor: barColor.withValues(alpha: 0.14),
              valueColor: AlwaysStoppedAnimation<Color>(barColor),
            ),
          ),
          if (active && fault) ...[
            const SizedBox(height: 4),
            Text(
              'Sensor wiring fault: signal stays HIGH while D32 power is OFF — check S/+/GND.',
              style: const TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                color: AppColors.emergency,
              ),
            ),
          ] else if (active && alert) ...[
            const SizedBox(height: 4),
            Text(
              alertText,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                color: barColor,
              ),
            ),
          ],
          if (active && !fault && raw >= 4080) ...[
            const SizedBox(height: 2),
            const Text(
              'Reading saturated at MAX (4095) — if sensor is dry, check S/+ swap, GND, or moisture.',
              style: TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.w600,
                color: AppColors.warning,
              ),
            ),
          ],
        ],
      );
    }

    return SectionCard(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 6,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              const Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.waves_rounded, color: AppColors.info, size: 20),
                  SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      'Stage 3 Dual-Tank Water Level',
                      style: TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ],
              ),
              StatusPill(
                label: !isLive
                    ? 'OFFLINE'
                    : (waterLevel.enabled ? waterLevel.stateLabel : 'DISABLED'),
                color: stateColor,
                compact: true,
              ),
            ],
          ),
          const SizedBox(height: 12),
          tankBar(
            label: 'Lower Tank (Dry-Run)',
            pinLabel: 'D34 / GPIO34',
            pct: waterLevel.lowerPct,
            raw: waterLevel.lowerRaw,
            offRaw: waterLevel.lowerOffRaw,
            fault: waterLevel.lowerFault,
            alert: waterLevel.lockLow,
            alertText: 'Low water detected — Stage 3 pump cutoff active',
            barColor: (waterLevel.lowerFault || waterLevel.lockLow)
                ? AppColors.emergency
                : AppColors.info,
          ),
          const SizedBox(height: 12),
          tankBar(
            label: 'Upper Tank (Overflow)',
            pinLabel: 'VP / GPIO36',
            pct: waterLevel.upperPct,
            raw: waterLevel.upperRaw,
            offRaw: waterLevel.upperOffRaw,
            fault: waterLevel.upperFault,
            alert: waterLevel.lockOverflow,
            alertText: 'Tank full / overflow risk — Stage 3 pump cutoff active',
            barColor: waterLevel.upperFault
                ? AppColors.emergency
                : (waterLevel.lockOverflow
                      ? AppColors.warning
                      : AppColors.cyan),
          ),
          const SizedBox(height: 8),
          const Text(
            'Pulsed 3.3V anti-corrosion supply on D32 (GPIO32). Run "water" on Serial CLI to calibrate dry/wet raw thresholds.',
            style: TextStyle(fontSize: 11, color: AppColors.darkTextMuted),
          ),
        ],
      ),
    );
  }
}

class _MetricChartCard extends StatelessWidget {
  final String title;
  final String subtitle;
  final IconData icon;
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
    required this.icon,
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
      borderColor: isLive && !isFault ? color.withValues(alpha: 0.34) : null,
      child: SizedBox(
        height: height,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 30,
                  height: 30,
                  decoration: BoxDecoration(
                    color: (isFault ? AppColors.emergency : color)
                        .withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: (isFault ? AppColors.emergency : color)
                          .withValues(alpha: 0.3),
                    ),
                  ),
                  child: Icon(
                    icon,
                    size: 16,
                    color: isFault ? AppColors.emergency : color,
                  ),
                ),
                const SizedBox(width: 9),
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
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 9,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: (isFault ? AppColors.emergency : color)
                              .withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: (isFault ? AppColors.emergency : color)
                                .withValues(alpha: 0.32),
                          ),
                        ),
                        child: Text(
                          displayVal,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontWeight: FontWeight.w900,
                            fontSize: 13.5,
                            color: isFault ? AppColors.emergency : color,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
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
            right: 4,
            child: Align(
              alignment: Alignment.topLeft,
              child: StatusPill(
                label: faultLabel,
                color: AppColors.emergency,
                compact: true,
              ),
            ),
          ),
      ],
    );
  }
}
