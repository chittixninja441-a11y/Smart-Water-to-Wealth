import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/providers.dart';
import '../../core/config/app_config.dart';
import '../../core/constants/protocol_constants.dart';
import '../../core/theme/app_theme.dart';
import '../../domain/models/command_ack.dart';
import 'emergency_dialogs.dart';

/// Computes a stable double-tap lock key for a command dispatch.
String commandLockKey(String action, Map<String, dynamic> params) {
  final stage = params['stage'];
  if (stage != null) {
    return '$action:$stage';
  }
  return action;
}

/// Shared helper to dispatch a command with immediate "Sending..." feedback,
/// double-tap protection, and acknowledgement-only success reporting.
Future<CommandAck?> dispatchCommandWithFeedback(
  BuildContext context,
  WidgetRef ref, {
  required String action,
  Map<String, dynamic> params = const {},
  int ttlMs = 25000,
  int priority = 0,
  String? lockKey,
}) async {
  final effectiveLockKey = lockKey ?? commandLockKey(action, params);
  final inFlight = ref.read(inFlightCommandsProvider);
  if (inFlight.contains(effectiveLockKey)) {
    return null;
  }

  final inFlightNotifier = ref.read(inFlightCommandsProvider.notifier);
  final feedbackNotifier = ref.read(lastCommandFeedbackProvider.notifier);
  final repo = ref.read(deviceRepositoryProvider);
  final messenger = ScaffoldMessenger.maybeOf(context);

  inFlightNotifier.start(effectiveLockKey);
  messenger?.removeCurrentSnackBar();
  final loadingSnack = messenger?.showSnackBar(
    SnackBar(
      duration: Duration(milliseconds: ttlMs + 2000),
      content: Row(
        children: [
          const SizedBox(
            width: 16,
            height: 16,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text('Sending $action... waiting for ESP32.'),
          ),
        ],
      ),
    ),
  );

  CommandAck? ack;
  try {
    ack = await repo.sendCommand(
      action,
      params: params,
      ttlMs: ttlMs,
      priority: priority,
    );
  } finally {
    loadingSnack?.close();
    try {
      inFlightNotifier.finish(effectiveLockKey);
    } catch (_) {
      // ProviderContainer may already be disposed during screen teardown.
    }
  }

  try {
    feedbackNotifier.setAck(ack);
  } catch (_) {}

  if (!context.mounted) return ack;
  final postMessenger = ScaffoldMessenger.maybeOf(context);
  if (postMessenger == null) return ack;

  postMessenger.removeCurrentSnackBar();
  if (ack == null) {
    postMessenger.showSnackBar(
      SnackBar(
        content: Text('$action timed out awaiting ESP32 acknowledgement.'),
        backgroundColor: AppColors.warning,
      ),
    );
  } else if (ack.isExecuted) {
    postMessenger.showSnackBar(
      SnackBar(content: Text('${ack.action}: ${ack.displayMessage}')),
    );
  } else if (ack.isPartial) {
    postMessenger.showSnackBar(
      SnackBar(
        content: Text('${ack.action}: ${ack.displayMessage}'),
        backgroundColor: AppColors.warning,
      ),
    );
  } else {
    postMessenger.showSnackBar(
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
  if (ref.read(inFlightCommandsProvider).contains(ProtocolActions.emergencyStop)) {
    return;
  }
  final reason = await showEmergencyStopConfirmDialog(context);
  if (reason == null || !context.mounted) return;
  await dispatchCommandWithFeedback(
    context,
    ref,
    action: ProtocolActions.emergencyStop,
    params: {'reason': reason},
    ttlMs: AppConfig.emergencyCommandTtlMs,
    priority: 10,
  );
}

Future<void> triggerEmergencyResetFlow(
  BuildContext context,
  WidgetRef ref,
) async {
  if (ref
      .read(inFlightCommandsProvider)
      .contains(ProtocolActions.emergencyReset)) {
    return;
  }
  final confirmed = await showEmergencyResetDialog(context);
  if (!confirmed || !context.mounted) return;
  await dispatchCommandWithFeedback(
    context,
    ref,
    action: ProtocolActions.emergencyReset,
    params: const {'confirm': 'RESET-EMERGENCY'},
  );
}
