import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../domain/models/device_snapshot.dart';
import '../../domain/models/telemetry.dart';
import '../constants/protocol_constants.dart';

/// State for the app-side Exhibition Demo & Simulated Sensor Preview.
///
/// Safety guarantees:
/// - Real hardware test runs stages ONE AT A TIME via the normal command path
///   (Stage 1 and Stage 4 NEVER overlap; Stage 2 MQ-2 is read-only).
/// - Default full 5-stage demo completes in **60 seconds (1:00)**:
///   S1 Mix (12s) → 2s pause → S2 Gas Check (8s) → S3 Pump (12s) → 2s pause →
///   S4 Bioplastic (12s) → 2s pause → S5 Heat-Sim LED (10s) → ALL OFF.
/// - Simulated sensor data is strictly in-memory UI preview (OFF by default,
///   clearly labeled `DEMO / SIMULATION`, auto-stops after 120s, and never
///   writes to Firebase or suppresses real safety alarms).
class DemoState {
  final bool sequenceRunning;
  final int currentStep; // 0 idle, 1..5 active stage
  final String stepLabel;
  final bool inPause;
  final int stepSecondsLeft;
  final int totalSecondsLeft;
  final int totalDurationS;
  final String? sequenceMessage;
  final String? sequenceError;

  final bool simActive;
  final int simTick;
  final int simSecondsLeft;
  final List<TelemetrySample> simHistory;
  final double simGasRaw;
  final double simTempC;
  final double simHumidity;
  final double simTurbidity;

  const DemoState({
    this.sequenceRunning = false,
    this.currentStep = 0,
    this.stepLabel = '',
    this.inPause = false,
    this.stepSecondsLeft = 0,
    this.totalSecondsLeft = 0,
    this.totalDurationS = DemoController.defaultTotalDurationS,
    this.sequenceMessage,
    this.sequenceError,
    this.simActive = false,
    this.simTick = 0,
    this.simSecondsLeft = 0,
    this.simHistory = const [],
    this.simGasRaw = 320,
    this.simTempC = 27.5,
    this.simHumidity = 48,
    this.simTurbidity = 78,
  });

  double get progress {
    if (!sequenceRunning) return 0;
    if (totalDurationS <= 0) return (currentStep / 5).clamp(0.0, 1.0);
    final elapsed = (totalDurationS - totalSecondsLeft).clamp(0, totalDurationS);
    return (elapsed / totalDurationS).clamp(0.02, 1.0);
  }

  DemoState copyWith({
    bool? sequenceRunning,
    int? currentStep,
    String? stepLabel,
    bool? inPause,
    int? stepSecondsLeft,
    int? totalSecondsLeft,
    int? totalDurationS,
    String? sequenceMessage,
    bool clearMessage = false,
    String? sequenceError,
    bool clearError = false,
    bool? simActive,
    int? simTick,
    int? simSecondsLeft,
    List<TelemetrySample>? simHistory,
    double? simGasRaw,
    double? simTempC,
    double? simHumidity,
    double? simTurbidity,
  }) {
    return DemoState(
      sequenceRunning: sequenceRunning ?? this.sequenceRunning,
      currentStep: currentStep ?? this.currentStep,
      stepLabel: stepLabel ?? this.stepLabel,
      inPause: inPause ?? this.inPause,
      stepSecondsLeft: stepSecondsLeft ?? this.stepSecondsLeft,
      totalSecondsLeft: totalSecondsLeft ?? this.totalSecondsLeft,
      totalDurationS: totalDurationS ?? this.totalDurationS,
      sequenceMessage: clearMessage
          ? null
          : (sequenceMessage ?? this.sequenceMessage),
      sequenceError: clearError ? null : (sequenceError ?? this.sequenceError),
      simActive: simActive ?? this.simActive,
      simTick: simTick ?? this.simTick,
      simSecondsLeft: simSecondsLeft ?? this.simSecondsLeft,
      simHistory: simHistory ?? this.simHistory,
      simGasRaw: simGasRaw ?? this.simGasRaw,
      simTempC: simTempC ?? this.simTempC,
      simHumidity: simHumidity ?? this.simHumidity,
      simTurbidity: simTurbidity ?? this.simTurbidity,
    );
  }
}

class DemoController extends Notifier<DemoState> {
  static const int defaultSimDurationS = 120;
  // 12 + 2 + 8 + 12 + 2 + 12 + 2 + 10 = 60 seconds (exact 1 minute)
  static const int defaultStageOnS = 12;
  static const int defaultGasCheckS = 8;
  static const int defaultStage5S = 10;
  static const int defaultPauseS = 2;
  static const int defaultTotalDurationS =
      defaultStageOnS * 3 + defaultGasCheckS + defaultStage5S + defaultPauseS * 3;

  final Duration stageOnDuration;
  final Duration gasCheckDuration;
  final Duration stage5Duration;
  final Duration interStagePause;
  final Duration simTickInterval;

  int _seqGen = 0;
  Timer? _simTimer;
  Completer<void>? _sleepCompleter;

  DemoController({
    this.stageOnDuration = const Duration(seconds: defaultStageOnS),
    this.gasCheckDuration = const Duration(seconds: defaultGasCheckS),
    this.stage5Duration = const Duration(seconds: defaultStage5S),
    this.interStagePause = const Duration(seconds: defaultPauseS),
    this.simTickInterval = const Duration(seconds: 1),
  });

  int get plannedTotalSeconds =>
      ((stageOnDuration.inMilliseconds * 3 +
                  gasCheckDuration.inMilliseconds +
                  stage5Duration.inMilliseconds +
                  interStagePause.inMilliseconds * 3) /
              1000)
          .ceil();

  @override
  DemoState build() {
    ref.onDispose(() {
      _seqGen++;
      _simTimer?.cancel();
      _simTimer = null;
      _wakeSleep();
    });

    // Real critical alarms always abort both hardware demo and simulation preview.
    ref.listen<AsyncValue<DeviceSnapshot>>(deviceSnapshotProvider, (_, next) {
      final snap = next.value;
      if (snap == null) return;
      final critical = _hasCriticalAlarm(snap);
      if (critical) {
        if (state.simActive) {
          stopSimulationDemo(reason: 'Stopped: real safety alarm active.');
        }
        if (state.sequenceRunning) {
          unawaited(
            stopHardwareSequence(
              sendAllOff: false,
              reason: 'Stopped: real safety alarm active.',
            ),
          );
        }
      }
    });

    return DemoState(totalDurationS: plannedTotalSeconds);
  }

  bool _hasCriticalAlarm(DeviceSnapshot snap) {
    if (snap.isEmergencyLatched) return true;
    return snap.activeAlerts.any(
      (a) =>
          a.active &&
          (a.type == 'GAS_HIGH' ||
              a.type == 'TEMP_HIGH' ||
              a.type == 'EMERGENCY_STOP' ||
              a.type == 'SAFE_MODE'),
    );
  }

  void _wakeSleep() {
    final c = _sleepCompleter;
    _sleepCompleter = null;
    if (c != null && !c.isCompleted) {
      c.complete();
    }
  }

  Future<bool> _delayWithCountdown(Duration duration, int gen) async {
    if (!ref.mounted || gen != _seqGen) return false;
    if (duration < const Duration(seconds: 1)) {
      final completer = Completer<void>();
      _sleepCompleter = completer;
      final timer = Timer(duration, () {
        if (!completer.isCompleted) completer.complete();
      });
      await completer.future;
      timer.cancel();
      if (identical(_sleepCompleter, completer)) _sleepCompleter = null;
      return ref.mounted && gen == _seqGen;
    }

    var remainingMs = duration.inMilliseconds;
    while (remainingMs > 0 && ref.mounted && gen == _seqGen) {
      final chunkMs = remainingMs >= 1000 ? 1000 : remainingMs;
      final completer = Completer<void>();
      _sleepCompleter = completer;
      final timer = Timer(Duration(milliseconds: chunkMs), () {
        if (!completer.isCompleted) completer.complete();
      });
      await completer.future;
      timer.cancel();
      if (identical(_sleepCompleter, completer)) _sleepCompleter = null;
      if (!ref.mounted || gen != _seqGen) return false;
      remainingMs -= chunkMs;
      final stepLeft = (state.stepSecondsLeft - 1).clamp(0, 999);
      final totalLeft = (state.totalSecondsLeft - 1).clamp(0, 999);
      state = state.copyWith(
        stepSecondsLeft: stepLeft,
        totalSecondsLeft: totalLeft,
      );
    }
    return ref.mounted && gen == _seqGen;
  }

  Future<void> startHardwareSequence() async {
    if (state.sequenceRunning) return;
    final role = ref.read(authControllerProvider).effectiveRole;
    final snap =
        ref.read(deviceSnapshotProvider).value ?? const DeviceSnapshot();
    if (!role.canControl) {
      state = state.copyWith(
        sequenceError: 'Operator or admin role required to run hardware test.',
        clearMessage: true,
      );
      return;
    }
    if (!snap.isLive) {
      state = state.copyWith(
        sequenceError: 'Connect to the ESP32 before running the hardware test.',
        clearMessage: true,
      );
      return;
    }
    if (_hasCriticalAlarm(snap)) {
      state = state.copyWith(
        sequenceError:
            'Cannot start demo while emergency or safety alarm is active.',
        clearMessage: true,
      );
      return;
    }

    final gen = ++_seqGen;
    final repo = ref.read(deviceRepositoryProvider);
    final totalS = plannedTotalSeconds;
    state = state.copyWith(
      sequenceRunning: true,
      currentStep: 0,
      inPause: false,
      stepLabel: 'Starting 1-minute safe sequence...',
      stepSecondsLeft: 0,
      totalDurationS: totalS,
      totalSecondsLeft: totalS,
      clearError: true,
      clearMessage: true,
    );

    Future<bool> runStageSwitch({
      required int step,
      required String label,
      required int stage,
      required Duration onDuration,
      int? speed,
      bool pauseAfter = true,
    }) async {
      if (!ref.mounted || gen != _seqGen) return false;
      final onSecs = (onDuration.inMilliseconds / 1000).ceil();
      state = state.copyWith(
        currentStep: step,
        inPause: false,
        stepLabel: label,
        stepSecondsLeft: onSecs,
      );
      final onAck = await repo.sendCommand(
        ProtocolActions.stageSet,
        params: {
          'stage': stage,
          'on': true,
          'speed': ?speed,
        },
      );
      if (!ref.mounted || gen != _seqGen) return false;
      if (onAck == null || !onAck.isOkOrPartial) {
        final msg = onAck?.displayMessage ?? 'No acknowledgement from ESP32.';
        state = state.copyWith(
          sequenceRunning: false,
          currentStep: 0,
          inPause: false,
          stepLabel: '',
          stepSecondsLeft: 0,
          totalSecondsLeft: 0,
          sequenceError: 'Stage $stage failed: $msg',
        );
        await repo.sendCommand(ProtocolActions.allOff);
        return false;
      }
      final keptRunning = await _delayWithCountdown(onDuration, gen);
      if (!keptRunning) return false;

      final offAck = await repo.sendCommand(
        ProtocolActions.stageSet,
        params: {'stage': stage, 'on': false},
      );
      if (!ref.mounted || gen != _seqGen) return false;
      if (offAck == null || !offAck.isOkOrPartial) {
        await repo.sendCommand(ProtocolActions.allOff);
      }
      if (pauseAfter) {
        final pauseSecs = (interStagePause.inMilliseconds / 1000).ceil();
        state = state.copyWith(
          inPause: true,
          stepLabel: 'Safety pause before next stage...',
          stepSecondsLeft: pauseSecs,
        );
        return _delayWithCountdown(interStagePause, gen);
      }
      return true;
    }

    // Strict sequential order so Stage 1 and Stage 4 NEVER overlap.
    if (!await runStageSwitch(
      step: 1,
      label: 'Stage 1/5: Mixing Motor (40% PWM)',
      stage: 1,
      onDuration: stageOnDuration,
      speed: 40,
    )) {
      return;
    }

    // Stage 2 is always-on MQ-2 monitoring (read-only check, never switched).
    if (!ref.mounted || gen != _seqGen) return;
    final latestGas =
        ref.read(deviceSnapshotProvider).value?.telemetry?.gas;
    final gasNote = latestGas == null
        ? 'no reading yet'
        : (latestGas.isFault
              ? 'sensor fault'
              : 'raw ${latestGas.raw ?? '--'}');
    final gasSecs = (gasCheckDuration.inMilliseconds / 1000).ceil();
    state = state.copyWith(
      currentStep: 2,
      inPause: false,
      stepLabel: 'Stage 2/5: MQ-2 Gas Check ($gasNote)',
      stepSecondsLeft: gasSecs,
    );
    if (!await _delayWithCountdown(gasCheckDuration, gen)) return;

    if (!await runStageSwitch(
      step: 3,
      label: 'Stage 3/5: Water Pump (Relay Ch.1)',
      stage: 3,
      onDuration: stageOnDuration,
    )) {
      return;
    }

    if (!await runStageSwitch(
      step: 4,
      label: 'Stage 4/5: Bioplastic Motor (40% PWM)',
      stage: 4,
      onDuration: stageOnDuration,
      speed: 40,
    )) {
      return;
    }

    if (!await runStageSwitch(
      step: 5,
      label: 'Stage 5/5: Heat-Sim LED (Relay Ch.2)',
      stage: 5,
      onDuration: stage5Duration,
      pauseAfter: false,
    )) {
      return;
    }

    if (!ref.mounted || gen != _seqGen) return;
    await repo.sendCommand(ProtocolActions.allOff);
    if (!ref.mounted || gen != _seqGen) return;
    state = state.copyWith(
      sequenceRunning: false,
      currentStep: 0,
      inPause: false,
      stepLabel: '',
      stepSecondsLeft: 0,
      totalSecondsLeft: 0,
      sequenceMessage:
          '1-minute 5-stage demo finished. All outputs set to OFF.',
      clearError: true,
    );
  }

  Future<void> stopHardwareSequence({
    bool sendAllOff = true,
    String reason = 'Demo stopped. All outputs set to OFF.',
  }) async {
    _seqGen++;
    _wakeSleep();
    if (ref.mounted) {
      state = state.copyWith(
        sequenceRunning: false,
        currentStep: 0,
        inPause: false,
        stepLabel: '',
        stepSecondsLeft: 0,
        totalSecondsLeft: 0,
        sequenceMessage: reason,
        clearError: true,
      );
    }
    if (sendAllOff) {
      await ref
          .read(deviceRepositoryProvider)
          .sendCommand(ProtocolActions.allOff);
    }
  }

  void startSimulationDemo({int durationS = defaultSimDurationS}) {
    final snap =
        ref.read(deviceSnapshotProvider).value ?? const DeviceSnapshot();
    if (_hasCriticalAlarm(snap)) {
      state = state.copyWith(
        sequenceError:
            'Cannot start simulation while a real safety alarm is active.',
      );
      return;
    }
    _simTimer?.cancel();
    final now = DateTime.now();
    final seeded = <TelemetrySample>[];
    for (var i = 19; i >= 0; i--) {
      seeded.add(
        _sampleForTick(
          20 - i,
          now.subtract(Duration(seconds: i * 3)),
        ),
      );
    }
    final latest = seeded.last;
    state = state.copyWith(
      simActive: true,
      simTick: 20,
      simSecondsLeft: durationS,
      simHistory: List.unmodifiable(seeded),
      simGasRaw: latest.gasRaw ?? 320,
      simTempC: latest.tempC ?? 27.5,
      simHumidity: latest.humidity ?? 48,
      simTurbidity: latest.turbidityNtu ?? 78,
      clearError: true,
    );

    _simTimer = Timer.periodic(simTickInterval, (_) {
      if (!ref.mounted || !state.simActive) {
        _simTimer?.cancel();
        _simTimer = null;
        return;
      }
      final nextLeft = state.simSecondsLeft - 1;
      if (nextLeft <= 0) {
        stopSimulationDemo(
          reason: 'Sensor simulation auto-stopped after demo timer.',
        );
        return;
      }
      final nextTick = state.simTick + 1;
      final sample = _sampleForTick(nextTick, DateTime.now());
      final nextHistory = [...state.simHistory, sample];
      if (nextHistory.length > 100) {
        nextHistory.removeRange(0, nextHistory.length - 100);
      }
      state = state.copyWith(
        simTick: nextTick,
        simSecondsLeft: nextLeft,
        simHistory: List.unmodifiable(nextHistory),
        simGasRaw: sample.gasRaw ?? state.simGasRaw,
        simTempC: sample.tempC ?? state.simTempC,
        simHumidity: sample.humidity ?? state.simHumidity,
        simTurbidity: sample.turbidityNtu ?? state.simTurbidity,
      );
    });
  }

  void stopSimulationDemo({String? reason}) {
    _simTimer?.cancel();
    _simTimer = null;
    if (!ref.mounted) return;
    state = state.copyWith(
      simActive: false,
      simSecondsLeft: 0,
      sequenceMessage: reason ?? state.sequenceMessage,
    );
  }

  TelemetrySample _sampleForTick(int tick, DateTime ts) {
    final phase = (tick % 40) / 40.0 * math.pi * 2;
    final wave = (1 - math.cos(phase)) / 2; // 0..1..0
    final gasRaw = 340.0 + wave * 1650.0; // 340 .. 1990 ADC
    final tempC = 28.0 + wave * 19.0; // 28.0 .. 47.0 °C
    final humidity = 48.0 + wave * 14.0; // 48 .. 62 %
    final turbidity = 78.0 - wave * 62.0; // 78 .. 16 NTU
    return TelemetrySample(
      seq: tick,
      timestamp: ts,
      gasRaw: double.parse(gasRaw.toStringAsFixed(0)),
      tempC: double.parse(tempC.toStringAsFixed(1)),
      humidity: double.parse(humidity.toStringAsFixed(0)),
      turbidityNtu: double.parse(turbidity.toStringAsFixed(1)),
      gasFault: false,
      dhtFault: false,
      turbiditySimulated: true,
    );
  }
}

final demoControllerProvider = NotifierProvider<DemoController, DemoState>(
  DemoController.new,
);
