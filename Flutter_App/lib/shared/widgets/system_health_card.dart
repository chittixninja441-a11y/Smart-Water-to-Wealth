import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/providers.dart';
import '../../core/constants/protocol_constants.dart';
import '../../core/theme/app_theme.dart';
import '../../domain/models/device_snapshot.dart';
import '../../domain/models/diag_report.dart';
import 'command_helper.dart';
import 'section_card.dart';
import 'status_pill.dart';

/// Non-moving ESP32 Self-Run Diagnostics card ("System Health").
class SystemHealthCard extends ConsumerWidget {
  const SystemHealthCard({super.key});

  Color _statusColor(String status) {
    switch (status.toUpperCase()) {
      case 'PASS':
        return AppColors.running;
      case 'FAIL':
        return AppColors.emergency;
      default:
        return AppColors.warning;
    }
  }

  String _overallLabel(DiagReport? diag) {
    if (diag == null || diag.seq == 0) return 'NOT RUN';
    if (diag.isPass) return 'ALL PASS';
    if (diag.isFail) return 'ACTION NEEDED';
    return 'WARNINGS';
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final snap =
        ref.watch(deviceSnapshotProvider).value ?? const DeviceSnapshot();
    final role = ref.watch(authControllerProvider).effectiveRole;
    final inFlight = ref.watch(inFlightCommandsProvider);
    final diag = snap.diag;
    final busy =
        inFlight.contains(ProtocolActions.runDiag) ||
        snap.isActionPending(ProtocolActions.runDiag);
    final canRun = role.canControl && snap.isLive && !busy;
    final hasReport = diag != null && diag.seq > 0;
    final overallColor = hasReport
        ? _statusColor(diag.overall)
        : AppColors.darkTextMuted;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final rows = hasReport
        ? [
            ('OLED Display', Icons.monitor_rounded, diag.oled),
            ('DHT11 Sensor', Icons.thermostat_rounded, diag.dht11),
            ('MQ-2 Gas Sensor', Icons.air_rounded, diag.mq2),
            ('Water Lower (D34)', Icons.waves_rounded, diag.waterLower),
            ('Water Upper (VP)', Icons.water_rounded, diag.waterUpper),
            ('L298N Motor Driver', Icons.precision_manufacturing_rounded, diag.l298n),
            ('2-Ch Relay Module', Icons.bolt_rounded, diag.relays),
            ('Config / NVS', Icons.memory_rounded, diag.nvs),
            ('Wi-Fi & Cloud', Icons.wifi_rounded, diag.network),
            ('Heap & Stability', Icons.speed_rounded, diag.memory),
            ('Buzzer (BC547)', Icons.volume_up_rounded, diag.buzzer),
          ]
        : const <(String, IconData, DiagCheckItem)>[];

    return SectionCard(
      borderColor: hasReport
          ? overallColor.withValues(alpha: 0.45)
          : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SectionHeader(
            title: 'System Health',
            subtitle: 'Safe non-moving self-check — motors & pump stay OFF',
            icon: Icons.health_and_safety_rounded,
            accent: hasReport ? overallColor : AppColors.cyan,
            trailing: StatusPill(
              label: _overallLabel(diag),
              color: overallColor,
              compact: true,
            ),
          ),
          const SizedBox(height: 12),
          if (!hasReport)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: (isDark ? AppColors.darkBg : AppColors.lightCardSubtle),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: isDark ? AppColors.darkBorder : AppColors.lightBorder,
                ),
              ),
              child: Text(
                snap.isLive
                    ? 'No diagnostic report received yet. Tap "Run Check" to probe OLED, sensors, NVS, network, memory, and buzzer.'
                    : 'Connect to the ESP32 to view the boot check or run a fresh self-test.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            )
          else ...[
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                _MetaChip(label: '#${diag.seq}', icon: Icons.tag_rounded),
                _MetaChip(
                  label: diag.sourceLabel,
                  icon: Icons.play_circle_outline_rounded,
                ),
                _MetaChip(
                  label: '${(diag.freeHeap / 1024).round()} KB heap',
                  icon: Icons.developer_board_rounded,
                ),
                _MetaChip(
                  label: 'Reset: ${diag.resetReason}',
                  icon: Icons.restart_alt_rounded,
                ),
                if (diag.abnormalResets > 0)
                  _MetaChip(
                    label: '${diag.abnormalResets} abnormal',
                    icon: Icons.warning_amber_rounded,
                    color: AppColors.warning,
                  ),
              ],
            ),
            const SizedBox(height: 10),
            Container(
              decoration: BoxDecoration(
                color: isDark ? AppColors.darkBg : AppColors.lightCardSubtle,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: isDark ? AppColors.darkBorder : AppColors.lightBorder,
                ),
              ),
              child: Column(
                children: [
                  for (var i = 0; i < rows.length; i++) ...[
                    _DiagRow(
                      label: rows[i].$1,
                      icon: rows[i].$2,
                      item: rows[i].$3,
                      color: _statusColor(rows[i].$3.status),
                    ),
                    if (i != rows.length - 1)
                      Divider(
                        height: 1,
                        indent: 46,
                        color: isDark
                            ? AppColors.darkBorder.withValues(alpha: 0.7)
                            : AppColors.lightBorder,
                      ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 8),
            Text(
              '${diag.passCount} passed • ${diag.warnCount} warnings • ${diag.failCount} failed',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton.icon(
                key: const Key('diag_run_check_button'),
                onPressed: canRun
                    ? () => dispatchCommandWithFeedback(
                        context,
                        ref,
                        action: ProtocolActions.runDiag,
                        params: const {'chirpBuzzer': false},
                      )
                    : null,
                icon: busy
                    ? const SizedBox(
                        width: 15,
                        height: 15,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.fact_check_rounded, size: 18),
                label: Text(busy ? 'Checking...' : 'Run Check'),
              ),
              OutlinedButton.icon(
                key: const Key('diag_run_chirp_button'),
                onPressed: canRun
                    ? () => dispatchCommandWithFeedback(
                        context,
                        ref,
                        action: ProtocolActions.runDiag,
                        params: const {'chirpBuzzer': true},
                      )
                    : null,
                icon: const Icon(Icons.notifications_active_outlined, size: 18),
                label: const Text('Check + 50ms Beep'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _MetaChip extends StatelessWidget {
  final String label;
  final IconData icon;
  final Color? color;

  const _MetaChip({
    required this.label,
    required this.icon,
    this.color,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final fg = color ?? (isDark ? AppColors.darkTextMuted : AppColors.lightTextMuted);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: fg.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: fg.withValues(alpha: 0.25)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 12, color: fg),
          const SizedBox(width: 4),
          Text(
            label,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: fg,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}

class _DiagRow extends StatelessWidget {
  final String label;
  final IconData icon;
  final DiagCheckItem item;
  final Color color;

  const _DiagRow({
    required this.label,
    required this.icon,
    required this.item,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      child: Row(
        children: [
          Container(
            width: 28,
            height: 28,
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Icon(icon, size: 15, color: color),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                Text(
                  item.detail,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    fontSize: 11,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          StatusPill(
            label: item.status,
            color: color,
            compact: true,
          ),
        ],
      ),
    );
  }
}
