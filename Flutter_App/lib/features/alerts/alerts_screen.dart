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

    final active = snap.activeAlerts
        .where((a) => a.active && matches(a))
        .toList();
    final history = snap.alertLog.where(matches).toList();

    return ListView(
      padding: const EdgeInsets.all(AppSpacing.md),
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          alignment: WrapAlignment.spaceBetween,
          children: [
            Wrap(
              spacing: 6,
              children: ['ALL', 'CRITICAL', 'WARNING', 'INFO'].map((lvl) {
                return ChoiceChip(
                  label: Text(lvl),
                  selected: _filter == lvl,
                  onSelected: (_) => setState(() => _filter = lvl),
                );
              }).toList(),
            ),
            Wrap(
              spacing: 8,
              children: [
                if (role.canControl && snap.isLive)
                  Builder(
                    builder: (ctx) {
                      final busy = ref
                          .watch(inFlightCommandsProvider)
                          .contains(ProtocolActions.silenceBuzzer);
                      return OutlinedButton.icon(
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
                                width: 14,
                                height: 14,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(Icons.volume_off_rounded, size: 16),
                        label: Text(busy ? 'Sending...' : 'Silence 60s'),
                      );
                    },
                  ),
                TextButton.icon(
                  onPressed: repo.clearAcknowledgedAppAlerts,
                  icon: const Icon(Icons.cleaning_services_outlined, size: 16),
                  label: const Text('Clear Acked'),
                ),
              ],
            ),
          ],
        ),
        const SizedBox(height: 12),

        // Active alarms
        SectionHeader(
          title: 'Active Alerts (${active.length})',
          icon: Icons.notifications_active_rounded,
          accent: active.isEmpty ? AppColors.running : AppColors.emergency,
        ),
        const SizedBox(height: 10),
        if (active.isEmpty)
          const SectionCard(
            child: Text(
              'No active alerts matching the selected filter.',
              style: TextStyle(color: AppColors.running),
            ),
          )
        else
          ...active.map(
            (alert) => Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: _AlertCard(
                alert: alert,
                onAck: alert.isAppSide && !alert.acknowledged
                    ? () => repo.acknowledgeAppAlert(alert.type)
                    : null,
              ),
            ),
          ),

        const SizedBox(height: 18),

        // History log
        SectionHeader(
          title: 'Alert History (${history.length})',
          subtitle: 'Bounded device ring buffer (last 50 entries)',
          icon: Icons.history_rounded,
          accent: AppColors.cyan,
        ),
        const SizedBox(height: 10),
        if (history.isEmpty)
          const SectionCard(child: Text('No historical alerts recorded yet.'))
        else
          ...history.map(
            (alert) => Padding(
              padding: const EdgeInsets.only(bottom: 8),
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
      padding: const EdgeInsets.all(14),
      borderColor: alert.active && !alert.acknowledged
          ? color.withValues(alpha: 0.55)
          : null,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            alert.isCritical
                ? Icons.error_rounded
                : (alert.isWarning
                      ? Icons.warning_amber_rounded
                      : Icons.info_outline_rounded),
            color: color,
            size: 20,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      alertTypeTitle(alert.type),
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 13.5,
                      ),
                    ),
                    StatusPill(label: alert.level, color: color, compact: true),
                    if (alert.isAppSide)
                      const StatusPill(
                        label: 'APP',
                        color: AppColors.cyan,
                        compact: true,
                      ),
                    if (alert.acknowledged)
                      const StatusPill(
                        label: 'ACKED',
                        color: AppColors.darkTextMuted,
                        compact: true,
                      ),
                  ],
                ),
                const SizedBox(height: 4),
                if (alert.active && alert.type.toUpperCase() == 'GAS_SENSOR_FAULT') ...[
                  const Text(
                    'Sensor fault: gas protection NOT working',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w800,
                      color: AppColors.emergency,
                    ),
                  ),
                  const SizedBox(height: 2),
                ],
                Text(
                  alert.message.isEmpty ? '—' : alert.message,
                  style: const TextStyle(fontSize: 12.5),
                ),
                const SizedBox(height: 4),
                Text(
                  'Since: ${formatEpochMs(alert.sinceMs)}'
                  '${alert.clearedAtMs > 0 ? ' • Cleared: ${formatEpochMs(alert.clearedAtMs)}' : ''}',
                  style: Theme.of(context).textTheme.bodySmall
                      ?.copyWith(fontSize: 11),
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
