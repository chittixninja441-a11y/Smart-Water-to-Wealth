import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/providers.dart';
import '../../core/services/demo_controller.dart';
import '../../core/theme/app_theme.dart';
import '../../domain/models/device_snapshot.dart';
import 'section_card.dart';
import 'status_pill.dart';

/// Exhibition helper card offering:
/// 1) A safe sequential 5-stage hardware test (Stage 1 & 4 never overlap), and
/// 2) An opt-in, clearly labeled `DEMO / SIMULATION` sensor trend preview.
class DemoModeCard extends ConsumerWidget {
  const DemoModeCard({super.key});

  String _formatRemaining(int seconds) {
    final m = (seconds ~/ 60).toString().padLeft(2, '0');
    final s = (seconds % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final demo = ref.watch(demoControllerProvider);
    final ctrl = ref.read(demoControllerProvider.notifier);
    final snap =
        ref.watch(deviceSnapshotProvider).value ?? const DeviceSnapshot();
    final role = ref.watch(authControllerProvider).effectiveRole;
    final locked =
        snap.isEmergencyLatched ||
        snap.reportedState.safetyLock.toUpperCase() != 'NONE';
    final canRunHw =
        role.canControl && snap.isLive && !locked && !demo.sequenceRunning;

    return SectionCard(
      borderColor: demo.simActive
          ? AppColors.warning.withValues(alpha: 0.7)
          : (demo.sequenceRunning
                ? AppColors.cyan.withValues(alpha: 0.65)
                : null),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SectionHeader(
            title: 'Exhibition Demo & Simulation',
            subtitle:
                'Run a safe 5-stage test or preview clearly labeled dummy Gas & Heat graphs.',
            icon: Icons.play_lesson_rounded,
            accent: AppColors.cyan,
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              const Text(
                '5-Stage Hardware Test',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800),
              ),
              if (demo.sequenceRunning)
                StatusPill(
                  label: 'Step ${demo.currentStep}/5',
                  color: AppColors.cyan,
                  compact: true,
                ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            'Runs Stage 1 (40%, 3s) -> Stage 2 MQ-2 check -> Stage 3 pump (3s) -> Stage 4 (40%, 3s) -> Stage 5 LED (3s), then ALL OFF.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          if (demo.sequenceRunning) ...[
            const SizedBox(height: 8),
            LinearProgressIndicator(
              value: (demo.currentStep / 5).clamp(0.1, 1.0),
              color: AppColors.cyan,
            ),
            const SizedBox(height: 4),
            Text(
              demo.stepLabel,
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: AppColors.cyan,
              ),
            ),
          ],
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton.icon(
                key: const Key('demo_start_sequence_button'),
                onPressed: canRunHw ? () => ctrl.startHardwareSequence() : null,
                icon: const Icon(Icons.play_arrow_rounded, size: 18),
                label: const Text('Run 5-Stage Test'),
              ),
              OutlinedButton.icon(
                key: const Key('demo_stop_sequence_button'),
                onPressed: demo.sequenceRunning
                    ? () => ctrl.stopHardwareSequence()
                    : null,
                icon: const Icon(Icons.stop_rounded, size: 18),
                label: const Text('Stop Test'),
              ),
            ],
          ),
          const Divider(height: 22),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              const Text(
                'Sensor Simulation Preview',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800),
              ),
              if (demo.simActive)
                StatusPill(
                  label: 'SIM ACTIVE • ${_formatRemaining(demo.simSecondsLeft)}',
                  color: AppColors.warning,
                  icon: Icons.science_rounded,
                  compact: true,
                ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            'Shows clearly labeled DEMO / SIMULATION Gas, Temperature, Humidity & Turbidity trends in Live Monitoring only. Never writes to Firebase or overrides real alarms.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton.icon(
                key: const Key('demo_toggle_sim_button'),
                style: demo.simActive
                    ? OutlinedButton.styleFrom(
                        foregroundColor: AppColors.warning,
                        side: const BorderSide(color: AppColors.warning),
                      )
                    : null,
                onPressed: () {
                  if (demo.simActive) {
                    ctrl.stopSimulationDemo(
                      reason: 'Sensor simulation stopped.',
                    );
                  } else {
                    ctrl.startSimulationDemo();
                  }
                },
                icon: Icon(
                  demo.simActive
                      ? Icons.stop_circle_outlined
                      : Icons.science_outlined,
                  size: 18,
                ),
                label: Text(
                  demo.simActive
                      ? 'Stop Sensor Simulation'
                      : 'Start Sensor Simulation',
                ),
              ),
            ],
          ),
          if (demo.sequenceError != null) ...[
            const SizedBox(height: 8),
            Text(
              demo.sequenceError!,
              style: const TextStyle(
                fontSize: 12,
                color: AppColors.emergency,
                fontWeight: FontWeight.w700,
              ),
            ),
          ] else if (demo.sequenceMessage != null) ...[
            const SizedBox(height: 8),
            Text(
              demo.sequenceMessage!,
              style: const TextStyle(
                fontSize: 12,
                color: AppColors.running,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
