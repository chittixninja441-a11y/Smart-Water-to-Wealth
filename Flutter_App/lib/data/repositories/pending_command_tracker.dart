import 'dart:async';

import '../../domain/models/alert_item.dart';
import '../../domain/models/command_ack.dart';
import '../../domain/models/device_command.dart';

/// Tracks pending commands by `commandId`, resolves matching acks, and fires
/// `COMMAND_TIMEOUT` app-side alerts if no ack arrives within `ttlMs`.
class PendingCommandTracker {
  final Map<String, PendingCommand> _pending = {};
  final Map<String, Timer> _timers = {};
  final Map<String, Completer<CommandAck?>> _waiters = {};
  final void Function(AlertItem timeoutAlert)? onTimeout;
  final void Function()? onChanged;

  PendingCommandTracker({this.onTimeout, this.onChanged});

  Map<String, PendingCommand> get pending => Map.unmodifiable(_pending);

  Future<CommandAck?> track(PendingCommand command) {
    _pending[command.commandId] = command;
    final completer = Completer<CommandAck?>();
    _waiters[command.commandId] = completer;

    _timers[command.commandId] = Timer(
      Duration(milliseconds: command.ttlMs),
      () => _handleTimeout(command.commandId),
    );
    onChanged?.call();
    return completer.future;
  }

  bool resolve(CommandAck ack) {
    final id = ack.commandId;
    final had = _pending.containsKey(id);
    _pending.remove(id);
    _timers.remove(id)?.cancel();
    final waiter = _waiters.remove(id);
    if (waiter != null && !waiter.isCompleted) {
      waiter.complete(ack);
    }
    if (had) onChanged?.call();
    return had;
  }

  void _handleTimeout(String commandId) {
    final cmd = _pending.remove(commandId);
    _timers.remove(commandId);
    final waiter = _waiters.remove(commandId);
    if (waiter != null && !waiter.isCompleted) {
      waiter.complete(null);
    }
    if (cmd != null) {
      onTimeout?.call(
        AlertItem(
          type: 'COMMAND_TIMEOUT',
          active: true,
          level: 'WARNING',
          message:
              '${cmd.action} (${cmd.commandId}) received no ack within ${(cmd.ttlMs / 1000).round()} s.',
          sinceMs: DateTime.now().millisecondsSinceEpoch,
          isAppSide: true,
        ),
      );
      onChanged?.call();
    }
  }

  void cancelAll() {
    for (final timer in _timers.values) {
      timer.cancel();
    }
    _timers.clear();
    _pending.clear();
    for (final waiter in _waiters.values) {
      if (!waiter.isCompleted) waiter.complete(null);
    }
    _waiters.clear();
  }
}
