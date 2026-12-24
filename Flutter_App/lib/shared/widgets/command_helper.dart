import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/providers.dart';
import '../../core/constants/protocol_constants.dart';
import '../../core/theme/app_theme.dart';
import '../../domain/models/command_ack.dart';
import 'emergency_dialogs.dart';

/// Shared helper to dispatch a command and surface the ack via SnackBar.
Future<CommandAck?> dispatchCommandWithFeedback(
  BuildContext context,
  WidgetRef ref, {
  required String action,
  Map<String, dynamic> params = const {},
  int ttlMs = 15000,
  int priority = 0,
}) async {
  final repo = ref.read(deviceRepositoryProvider);
  final ack = await repo.sendCommand(
    action,
    params: params,
    ttlMs: ttlMs,
    priority: priority,
  );
  ref.read(lastCommandFeedbackProvider.notifier).setAck(ack);

  if (!context.mounted) return ack;
  final messenger = ScaffoldMessenger.maybeOf(context);
  if (messenger == null) return ack;

  messenger.hideCurrentSnackBar();
  if (ack == null) {
    messenger.showSnackBar(
      SnackBar(
        content: Text('$action timed out awaiting ESP32 acknowledgement.'),
        backgroundColor: AppColors.warning,
      ),
    );
  } else if (ack.isExecuted) {
    messenger.showSnackBar(
      SnackBar(content: Text('${ack.action}: ${ack.displayMessage}')),
    );
  } else if (ack.isPartial) {
    messenger.showSnackBar(
      SnackBar(
        content: Text('${ack.action}: ${ack.displayMessage}'),
        backgroundColor: AppColors.warning,
      ),
    );
  } else {
    messenger.showSnackBar(
      SnackBar(
        content: Text('${ack.action} rejected: ${ack.displayMessage}'),
        backgroundColor: AppColors.emergency,
      ),
    );
  }
  return ack;
}

Future<void> triggerEmergencyStopFlow(
  BuildContext context,
  WidgetRef ref,
) async {
  final reason = await showEmergencyStopConfirmDialog(context);
  if (reason == null || !context.mounted) return;
  await dispatchCommandWithFeedback(
    context,
    ref,
    action: ProtocolActions.emergencyStop,
    params: {'reason': reason},
    ttlMs: 20000,
    priority: 10,
  );
}

Future<void> triggerEmergencyResetFlow(
  BuildContext context,
  WidgetRef ref,
) async {
  final confirmed = await showEmergencyResetDialog(context);
  if (!confirmed || !context.mounted) return;
  await dispatchCommandWithFeedback(
    context,
    ref,
    action: ProtocolActions.emergencyReset,
    params: const {'confirm': 'RESET-EMERGENCY'},
  );
}
