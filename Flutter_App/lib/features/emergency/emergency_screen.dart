import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/providers.dart';
import '../../core/constants/protocol_constants.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/command_utils.dart';
import '../../domain/models/device_snapshot.dart';
import '../../shared/widgets/command_helper.dart';
import '../../shared/widgets/section_card.dart';
import '../../shared/widgets/status_pill.dart';

class EmergencyScreen extends ConsumerWidget {
  const EmergencyScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final snap =
        ref.watch(deviceSnapshotProvider).value ?? const DeviceSnapshot();
    final inFlight = ref.watch(inFlightCommandsProvider);
    final role = ref.watch(authControllerProvider).effectiveRole;
    final latched = snap.isEmergencyLatched;
    final em = snap.emergency;
    final stopBusy =
        inFlight.contains(ProtocolActions.emergencyStop) ||
        snap.isActionPending(ProtocolActions.emergencyStop);
    final resetBusy =
        inFlight.contains(ProtocolActions.emergencyReset) ||
        snap.isActionPending(ProtocolActions.emergencyReset);
    final canRearm = role.canControl && snap.isLive && latched && !resetBusy;

    return ListView(
      padding: const EdgeInsets.all(AppSpacing.md),
      children: [
        if (latched) ...[
          Container(
            key: const Key('emergency_latched_banner'),
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: AppColors.emergency.withValues(alpha: 0.18),
              borderRadius: BorderRadius.circular(AppSpacing.radius),
              border: Border.all(color: AppColors.emergency, width: 1.8),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Row(
                  children: [
                    Icon(
                      Icons.warning_rounded,
                      color: AppColors.emergency,
                      size: 26,
                    ),
                    SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'EMERGENCY STOP LATCHED',
                        style: TextStyle(
                          color: AppColors.emergency,
                          fontSize: 16,
                          fontWeight: FontWeight.w900,
                          letterSpacing: 0.4,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  'Cause: ${em.cause.isEmpty ? snap.reportedState.safetyLock : em.cause}\n'
                  'Reason: ${em.reason.isEmpty ? 'Safety latch engaged' : em.reason}\n'
                  'Triggered by: ${em.by.isEmpty ? '—' : em.by}\n'
                  'Since: ${formatEpochMs(em.sinceMs)}',
                  style: const TextStyle(fontSize: 12.5, height: 1.5),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
        ],

        SectionCard(
          padding: const EdgeInsets.all(20),
          child: Column(
            children: [
              const StatusPill(
                label: 'PRIORITY-10 SAFETY OVERRIDE',
                color: AppColors.emergency,
                icon: Icons.priority_high_rounded,
              ),
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                height: 112,
                child: FilledButton(
                  key: const Key('emergency_big_stop_button'),
                  style: FilledButton.styleFrom(
                    backgroundColor: AppColors.emergency,
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(20),
                    ),
                  ),
                  onPressed: stopBusy
                      ? null
                      : () => triggerEmergencyStopFlow(context, ref),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      if (stopBusy)
                        const SizedBox(
                          width: 28,
                          height: 28,
                          child: CircularProgressIndicator(
                            strokeWidth: 3,
                            color: Colors.white,
                          ),
                        )
                      else
                        const Icon(Icons.stop_circle_rounded, size: 42),
                      const SizedBox(width: 12),
                      Flexible(
                        child: Text(
                          stopBusy ? 'SENDING...' : 'EMERGENCY STOP',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 22,
                            fontWeight: FontWeight.w900,
                            letterSpacing: 0.8,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  key: const Key('emergency_rearm_button'),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size.fromHeight(48),
                    foregroundColor: AppColors.warning,
                    side: BorderSide(
                      color: canRearm
                          ? AppColors.warning
                          : Theme.of(context).dividerColor,
                    ),
                  ),
                  onPressed: canRearm
                      ? () => triggerEmergencyResetFlow(context, ref)
                      : null,
                  icon: resetBusy
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.lock_reset_rounded),
                  label: Text(
                    resetBusy
                        ? 'Sending...'
                        : 'Rearm System (Requires RESET)',
                  ),
                ),
              ),
              if (!latched) ...[
                const SizedBox(height: 8),
                Text(
                  'Emergency latch is currently clear. Rearming is enabled only when latched and live.',
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 16),

        SectionCard(
          borderColor: AppColors.warning.withValues(alpha: 0.5),
          child: const Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.electrical_services_rounded, color: AppColors.warning),
              SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Important Safety Disclaimer',
                      style: TextStyle(
                        fontWeight: FontWeight.w800,
                        color: AppColors.warning,
                        fontSize: 13.5,
                      ),
                    ),
                    SizedBox(height: 4),
                    Text(
                      'Remote Emergency Stop depends on Wi-Fi / internet connectivity and ESP32 responsiveness. It is NOT a substitute for the physical power cutoff switch / hardware E-stop on the exhibition rig. Always keep the physical mains/battery disconnect switch within reach.',
                      style: TextStyle(fontSize: 12.5, height: 1.45),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
