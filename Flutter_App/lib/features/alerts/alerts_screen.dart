import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/providers.dart';
import '../../core/constants/protocol_constants.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/command_utils.dart';
import '../../domain/models/alert_item.dart';
import '../../domain/models/device_snapshot.dart';
import '../../shared/widgets/command_helper.dart';
import '../../shared/widgets/section_card.dart';
import '../../shared/widgets/status_pill.dart';

class AlertsScreen extends ConsumerStatefulWidget {
  const AlertsScreen({super.key});

  @override
  ConsumerState<AlertsScreen> createState() => _AlertsScreenState();
}

class _AlertsScreenState extends ConsumerState<AlertsScreen> {
  String _filter = 'ALL';

  @override
  Widget build(BuildContext context) {
    final snap =
        ref.watch(deviceSnapshotProvider).value ?? const DeviceSnapshot();
    final repo = ref.read(deviceRepositoryProvider);
    final role = ref.watch(authControllerProvider).effectiveRole;

    bool matches(AlertItem a) =>
        _filter == 'ALL' || a.level.toUpperCase() == _filter;

    final derivedWaterAlerts = <AlertItem>[];
    final wl = snap.telemetry?.waterLevel;
    if (snap.isLive && wl != null && wl.enabled) {
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      if (wl.lowerFault) {
        derivedWaterAlerts.add(
          AlertItem(
            type: 'WATER_LOWER_FAULT',
            active: true,
            level: 'CRITICAL',
            message:
                'Lower tank (D34) signal stays HIGH while D32 power is OFF (rawOff=${wl.lowerOffRaw}). Check S/+/GND wiring.',
            value: wl.lowerOffRaw.toDouble(),
            sinceMs: nowMs,
          ),
        );
      } else if (wl.lowerRaw >= 4080) {
        derivedWaterAlerts.add(
          AlertItem(
            type: 'WATER_LOWER_MAX',
            active: true,
            level: 'WARNING',
            message:
                'Lower tank (D34) saturated at MAX (raw=${wl.lowerRaw}). If sensor is dry, check S/+ swap, GND, or moisture.',
            value: wl.lowerRaw.toDouble(),
            sinceMs: nowMs,
          ),
        );
      }
      if (wl.upperFault) {
        derivedWaterAlerts.add(
          AlertItem(
            type: 'WATER_UPPER_FAULT',
            active: true,
            level: 'CRITICAL',
            message:
                'Upper tank (VP/GPIO36) signal stays HIGH while D32 power is OFF (rawOff=${wl.upperOffRaw}). Check S/+/GND wiring.',
            value: wl.upperOffRaw.toDouble(),
            sinceMs: nowMs,
          ),
        );
      } else if (wl.upperRaw >= 4080) {
        derivedWaterAlerts.add(
          AlertItem(
            type: 'WATER_UPPER_MAX',
            active: true,
            level: 'WARNING',
            message:
                'Upper tank (VP/GPIO36) saturated at MAX (raw=${wl.upperRaw}). If sensor is dry, check S/+ swap, GND, or moisture.',
            value: wl.upperRaw.toDouble(),
            sinceMs: nowMs,
          ),
        );
      }
    }

    final allActive = [
      ...derivedWaterAlerts,
      ...snap.activeAlerts.where((a) => a.active),
    ];
    final active = allActive.where(matches).toList();
    final history = snap.alertLog.where(matches).toList();
    final allActiveCount = allActive.length;

    const filters = [
      ('ALL', 'All'),
      ('CRITICAL', 'Crit'),
      ('WARNING', 'Warn'),
      ('INFO', 'Info'),
    ];

    return ListView(
      padding: const EdgeInsets.all(AppSpacing.md),
      children: [
        // Single sleek horizontal bar: filters + compact actions
        Row(
          children: [
            Expanded(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    for (final (key, label) in filters) ...[
                      ChoiceChip(
                        visualDensity: VisualDensity.compact,
                        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        label: Text(
                          key == 'ALL' ? '$label ($allActiveCount)' : label,
                          style: const TextStyle(fontSize: 12),
                        ),
                        selected: _filter == key,
                        onSelected: (_) => setState(() => _filter = key),
                      ),
                      const SizedBox(width: 6),
                    ],
                  ],
                ),
              ),
            ),
            if (role.canControl && snap.isLive)
              Builder(
                builder: (ctx) {
                  final busy = ref
                      .watch(inFlightCommandsProvider)
                      .contains(ProtocolActions.silenceBuzzer);
                  return IconButton(
                    tooltip: 'Silence buzzer 60s',
                    onPressed: busy
                        ? null
                        : () => dispatchCommandWithFeedback(
                            context,
                            ref,
                            action: ProtocolActions.silenceBuzzer,
                            params: const {'durationS': 60},
                          ),
                    icon: busy
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.volume_off_rounded, size: 20),
                  );
                },
              ),
            IconButton(
              tooltip: 'Clear acknowledged',
              onPressed: repo.clearAcknowledgedAppAlerts,
              icon: const Icon(Icons.cleaning_services_outlined, size: 20),
            ),
          ],
        ),
        const SizedBox(height: 10),

        // Active alarms
        SectionHeader(
          title: 'Active (${active.length})',
          icon: Icons.notifications_active_rounded,
          accent: active.isEmpty ? AppColors.running : AppColors.emergency,
        ),
        const SizedBox(height: 8),
        if (active.isEmpty)
          const SectionCard(
            padding: EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            child: Row(
              children: [
                Icon(Icons.check_circle_rounded, color: AppColors.running, size: 18),
                SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'All clear — no active alerts.',
                    style: TextStyle(
                      color: AppColors.running,
                      fontWeight: FontWeight.w600,
                      fontSize: 13,
                    ),
                  ),
                ),
              ],
            ),
          )
        else
          ...active.map(
            (alert) => Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: _AlertCard(
                alert: alert,
                onAck: alert.isAppSide && !alert.acknowledged
                    ? () => repo.acknowledgeAppAlert(alert.type)
                    : null,
              ),
            ),
          ),

        const SizedBox(height: 14),

        // History log
        SectionHeader(
          title: 'Alert History (${history.length})',
          icon: Icons.history_rounded,
          accent: AppColors.cyan,
        ),
        const SizedBox(height: 8),
        if (history.isEmpty)
          const SectionCard(
            padding: EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            child: Text(
              'No past alerts yet.',
              style: TextStyle(fontSize: 12.5),
            ),
          )
        else
          ...history.map(
            (alert) => Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: _AlertCard(alert: alert),
            ),
          ),
      ],
    );
  }
}

class _AlertCard extends StatelessWidget {
  final AlertItem alert;
  final VoidCallback? onAck;

  const _AlertCard({required this.alert, this.onAck});

  @override
  Widget build(BuildContext context) {
    final color = alert.isCritical
        ? AppColors.emergency
        : (alert.isWarning ? AppColors.warning : AppColors.info);

    return SectionCard(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      borderColor: alert.active && !alert.acknowledged
          ? color.withValues(alpha: 0.5)
          : null,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Container(
            width: 30,
            height: 30,
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(9),
            ),
            child: Icon(
              alert.isCritical
                  ? Icons.error_rounded
                  : (alert.isWarning
                        ? Icons.warning_amber_rounded
                        : Icons.info_outline_rounded),
              color: color,
              size: 17,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        alertTypeTitle(alert.type),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 13,
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    StatusPill(
                      label: alert.level,
                      color: color,
                      compact: true,
                    ),
                  ],
                ),
                const SizedBox(height: 2),
                if (alert.active &&
                    alert.type.toUpperCase() == 'GAS_SENSOR_FAULT') ...[
                  const Text(
                    'Sensor fault: gas protection NOT working',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                      color: AppColors.emergency,
                    ),
                  ),
                ],
                Text(
                  alert.message.isEmpty ? '—' : alert.message,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11.5,
                    color: Theme.of(context).colorScheme.onSurface
                        .withValues(alpha: 0.8),
                  ),
                ),
                Text(
                  formatEpochMs(alert.sinceMs),
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    fontSize: 10.5,
                  ),
                ),
              ],
            ),
          ),
          if (onAck != null)
            TextButton(onPressed: onAck, child: const Text('Ack')),
        ],
      ),
    );
  }
}
