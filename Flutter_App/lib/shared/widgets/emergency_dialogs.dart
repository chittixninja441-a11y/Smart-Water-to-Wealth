import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_theme.dart';

/// Shows confirmation dialog before dispatching `EMERGENCY_STOP`.
Future<String?> showEmergencyStopConfirmDialog(BuildContext context) async {
  final controller = TextEditingController(text: 'Operator emergency stop');
  try {
    return await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        title: const Row(
          children: [
            Icon(Icons.emergency_rounded, color: AppColors.emergency, size: 26),
            SizedBox(width: 8),
            Expanded(child: Text('Trigger Emergency Stop?')),
          ],
        ),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'This sends a priority-10 EMERGENCY_STOP command to immediately shut down all ESP32 outputs and latch the emergency lock.',
              ),
              const SizedBox(height: 12),
              TextField(
                controller: controller,
                maxLength: 80,
                decoration: const InputDecoration(
                  labelText: 'Reason (optional, ≤ 80 chars)',
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'Reminder: Remote E-stop depends on connectivity and is NOT a substitute for the physical power cutoff switch.',
                style: TextStyle(
                  fontSize: 11.5,
                  color: AppColors.warning,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(null),
            child: const Text('Cancel'),
          ),
          FilledButton.icon(
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.emergency,
              foregroundColor: Colors.white,
            ),
            onPressed: () {
              final reason = controller.text.trim();
              Navigator.of(ctx)
                  .pop(reason.isEmpty ? 'Operator emergency stop' : reason);
            },
            icon: const Icon(Icons.stop_circle_rounded),
            label: const Text('STOP ALL NOW'),
          ),
        ],
      ),
    );
  } finally {
    controller.dispose();
  }
}

/// Shows rearm dialog requiring the user to literally type `RESET`.
Future<bool> showEmergencyResetDialog(BuildContext context) async {
  final result = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => const _EmergencyResetDialog(),
  );
  return result ?? false;
}

class _EmergencyResetDialog extends StatefulWidget {
  const _EmergencyResetDialog();

  @override
  State<_EmergencyResetDialog> createState() => _EmergencyResetDialogState();
}

class _EmergencyResetDialogState extends State<_EmergencyResetDialog> {
  final _ctrl = TextEditingController();
  bool _matches = false;

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Row(
        children: [
          Icon(Icons.lock_reset_rounded, color: AppColors.warning),
          SizedBox(width: 8),
          Expanded(child: Text('Rearm Emergency Latch')),
        ],
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Rearming clears the emergency latch ONLY — outputs will remain OFF until commanded individually. The ESP32 will refuse rearm if a gas or temperature alarm is still active.',
            ),
            const SizedBox(height: 12),
            const Text(
              'Type RESET to confirm:',
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 8),
            TextField(
              key: const Key('rearm_confirm_field'),
              controller: _ctrl,
              autofocus: true,
              textCapitalization: TextCapitalization.characters,
              decoration: const InputDecoration(hintText: 'RESET'),
              onChanged: (value) {
                final ok = value.trim() == 'RESET';
                if (ok != _matches) {
                  setState(() => _matches = ok);
                }
              },
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('rearm_submit_button'),
          onPressed: _matches ? () => Navigator.of(context).pop(true) : null,
          child: const Text('Rearm System'),
        ),
      ],
    );
  }
}
