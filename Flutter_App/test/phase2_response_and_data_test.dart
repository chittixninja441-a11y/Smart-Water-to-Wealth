import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:smart_waste_to_wealth/app/providers.dart';
import 'package:smart_waste_to_wealth/core/config/app_config.dart';
import 'package:smart_waste_to_wealth/core/constants/protocol_constants.dart';
import 'package:smart_waste_to_wealth/core/theme/app_theme.dart';
import 'package:smart_waste_to_wealth/data/firebase/firebase_auth_client.dart';
import 'package:smart_waste_to_wealth/data/firebase/rtdb_client.dart';
import 'package:smart_waste_to_wealth/data/firebase/sse_parser.dart';
import 'package:smart_waste_to_wealth/data/local/local_lan_client.dart';
import 'package:smart_waste_to_wealth/data/repositories/cloud_device_repository.dart';
import 'package:smart_waste_to_wealth/data/repositories/device_repository.dart';
import 'package:smart_waste_to_wealth/data/repositories/local_device_repository.dart';
import 'package:smart_waste_to_wealth/data/storage/preferences_store.dart';
import 'package:smart_waste_to_wealth/data/storage/secure_kv_store.dart';
import 'package:smart_waste_to_wealth/domain/models/auth_session.dart';
import 'package:smart_waste_to_wealth/domain/models/command_ack.dart';
import 'package:smart_waste_to_wealth/domain/models/connection_status.dart';
import 'package:smart_waste_to_wealth/domain/models/device_command.dart';
import 'package:smart_waste_to_wealth/domain/models/device_snapshot.dart';
import 'package:smart_waste_to_wealth/domain/models/paired_device.dart';
import 'package:smart_waste_to_wealth/features/controls/controls_screen.dart';

class _RecordingRtdbClient extends RtdbClient {
  void Function(SseEvent event)? lastOnEvent;

  _RecordingRtdbClient(http.Client client) : super(client: client);

  @override
  SseSubscription subscribe({
    required FirebaseConfig config,
    required String path,
    required Future<String?> Function({bool forceRefresh}) getToken,
    required void Function(SseEvent event) onEvent,
    void Function(bool reconnecting, String? error)? onConnectionState,
    Duration idleTimeout = const Duration(seconds: 60),
  }) {
    lastOnEvent = onEvent;
    onConnectionState?.call(false, null);
    return SseSubscription();
  }
}

class _DelayedFakeRepo implements DeviceRepository {
  final _ctrl = StreamController<DeviceSnapshot>.broadcast();
  final List<String> sentActions = [];
  Completer<CommandAck?>? pendingCompleter;
  final DeviceSnapshot _snap;

  _DelayedFakeRepo(this._snap);

  @override
  Stream<DeviceSnapshot> get snapshots => _ctrl.stream;

  @override
  DeviceSnapshot get currentSnapshot => _snap;

  @override
  Future<void> start() async => _ctrl.add(_snap);

  @override
  Future<void> stop() async {}

  @override
  Future<void> refresh() async {}

  @override
  Future<CommandAck?> sendCommand(
    String action, {
    Map<String, dynamic> params = const {},
    int ttlMs = AppConfig.defaultCommandTtlMs,
    int priority = 0,
  }) async {
    sentActions.add(action);
    final c = Completer<CommandAck?>();
    pendingCompleter = c;
    return c.future;
  }

  @override
  void acknowledgeAppAlert(String alertType) {}

  @override
  void clearAcknowledgedAppAlerts() {}

  @override
  void dispose() => _ctrl.close();
}

class _FakeAuthController extends AuthController {
  final AuthState _initial;
  _FakeAuthController(this._initial);

  @override
  AuthState build() => _initial;
}

const _paired = PairedDevice(
  pairId: 'a1b2c3d4',
  deviceId: 'w2w-esp32-01',
  name: 'W2W',
  ip: '192.168.4.1',
  sessionKey:
      '0d70f8777f222547228a86e19543ff1c965d3a325a3282d14d55165fdd40f2e0',
  counter: 10,
  pairedAtMs: 0,
);

void main() {
  group('LocalLanClient command priority & monotonic HMAC counter', () {
    test(
      'commands and EMERGENCY_STOP do not wait behind slow status polls and keep counters strictly increasing',
      () async {
        final pollGate = Completer<void>();
        final seenOrder = <String>[];
        final seenCounters = <int>[];

        final client = MockClient((req) async {
          final counter = int.parse(req.headers['X-W2W-Counter'] ?? '0');
          seenCounters.add(counter);

          if (req.url.path == '/api/status') {
            seenOrder.add('poll:$counter');
            if (seenCounters.length == 1) {
              await pollGate.future;
              // Simulate ESP32 rejecting the older poll after EMERGENCY_STOP ran.
              return http.Response('{"error":"REPLAY"}', 409);
            }
            return http.Response(jsonEncode({'heartbeat': {'seq': 2}}), 200);
          }

          if (req.url.path == '/api/command') {
            final body = jsonDecode(req.body) as Map<String, dynamic>;
            final action = body['action'] as String;
            seenOrder.add('$action:$counter');
            return http.Response(
              jsonEncode({
                'commandId': body['commandId'],
                'action': action,
                'source': 'local',
                'sender': _paired.pairId,
                'status': 'EXECUTED',
                'error': 'NONE',
                'result': 'OK',
                'revision': counter,
              }),
              200,
            );
          }
          return http.Response('not found', 404);
        });

        final kv = InMemorySecureKvStore();
        final lan = LocalLanClient(client: client, secureStore: kv);
        await lan.savePairedDevice(_paired);

        // Start a slow status poll first.
        final slowPollFuture = lan.getStatus(_paired);
        await Future<void>.delayed(const Duration(milliseconds: 10));

        // Fire STAGE_SET, a second status poll, and EMERGENCY_STOP while first poll hangs.
        final stageCmdFuture = lan.sendCommand(
          _paired,
          const DeviceCommand(
            commandId: 'c1766500000001-ab12cd34',
            deviceId: 'w2w-esp32-01',
            sender: 'a1b2c3d4',
            senderRole: 'local',
            source: 'local',
            action: 'STAGE_SET',
            params: {'stage': 1, 'on': true},
            createdAtEstimateMs: 1766500000001,
          ),
        );
        final queuedPollFuture = lan.getStatus(_paired);
        final estopFuture = lan.sendCommand(
          _paired,
          const DeviceCommand(
            commandId: 'c1766500000002-ab12cd34',
            deviceId: 'w2w-esp32-01',
            sender: 'a1b2c3d4',
            senderRole: 'local',
            source: 'local',
            action: 'EMERGENCY_STOP',
            params: {'reason': 'urgent'},
            priority: 10,
            createdAtEstimateMs: 1766500000002,
          ),
        );

        // Both commands must complete while the first poll is STILL hanging!
        final stageRes = await stageCmdFuture;
        final estopRes = await estopFuture;
        expect(stageRes.isOk, isTrue);
        expect(estopRes.isOk, isTrue);

        // Now release the first slow poll.
        pollGate.complete();
        final slowPollRes = await slowPollFuture;
        final queuedPollRes = await queuedPollFuture;

        expect(slowPollRes.isErr, isTrue);
        expect(slowPollRes.failureOrNull!.code, 'STALE_POLL');
        expect(queuedPollRes.isOk, isTrue);

        // Strictly increasing HMAC counters across every single request.
        for (var i = 1; i < seenCounters.length; i++) {
          expect(seenCounters[i], greaterThan(seenCounters[i - 1]));
        }
        expect(seenCounters, equals([11, 12, 13, 14]));
        expect(seenOrder.first, startsWith('poll:11'));
        expect(seenOrder.last, startsWith('poll:14'));
      },
    );
  });

  group('CloudDeviceRepository SSE PUT/PATCH merge, nested paths, null delete', () {
    late CloudDeviceRepository repo;
    late _RecordingRtdbClient rtdb;

    setUp(() async {
      const cfg = FirebaseConfig(
        apiKey: 'test-key',
        databaseUrl: 'https://test-w2w-default-rtdb.firebaseio.com',
        deviceId: 'w2w-esp32-01',
      );
      final mockClient = MockClient((_) async => http.Response('null', 200));
      final authClient = FirebaseAuthClient(
        client: mockClient,
        secureStore: InMemorySecureKvStore(),
      );
      rtdb = _RecordingRtdbClient(mockClient);
      repo = CloudDeviceRepository(
        config: cfg,
        authClient: authClient,
        rtdbClient: rtdb,
      );
      await repo.start();

      rtdb.lastOnEvent?.call(
        const SseEvent(
          event: 'put',
          rawData: '',
          path: '/',
          data: {
            'meta': {'deviceId': 'w2w-esp32-01', 'fwVersion': '4.0.0'},
            'heartbeat': {'seq': 10, 'uptimeMs': 10000, 'online': true},
            'reportedState': {
              'revision': 3,
              'stage1': {'on': true, 'speed': 70, 'rampPct': 70},
              'stage3': {'on': true},
            },
            'alerts': {
              'active': {
                'GAS_SENSOR_FAULT': {
                  'type': 'GAS_SENSOR_FAULT',
                  'active': true,
                  'level': 'WARNING',
                  'message': 'Unplugged',
                  'since': 1700000000000,
                },
              },
              'log': {
                'a00': {
                  'type': 'GAS_SENSOR_FAULT',
                  'active': true,
                  'level': 'WARNING',
                  'message': 'Initial fault',
                  'since': 1700000000000,
                },
              },
            },
            'acknowledgements': {
              'c1766500000001-00000001': {
                'commandId': 'c1766500000001-00000001',
                'action': 'STAGE_SET',
                'status': 'EXECUTED',
              },
            },
          },
        ),
      );
    });

    tearDown(() => repo.dispose());

    test('PATCH merges sibling fields, nested slash paths, and null delete; PUT replaces', () {
      // Revision-only PATCH preserves stage1 and stage3.
      rtdb.lastOnEvent?.call(
        const SseEvent(
          event: 'patch',
          rawData: '',
          path: '/reportedState',
          data: {'revision': 4},
        ),
      );
      expect(repo.currentSnapshot.reportedState.revision, 4);
      expect(repo.currentSnapshot.reportedState.stage1.on, isTrue);
      expect(repo.currentSnapshot.reportedState.stage1.speed, 70);
      expect(repo.currentSnapshot.reportedState.stage3.on, isTrue);

      // Slash-delimited nested PATCH updates only stage1/speed.
      rtdb.lastOnEvent?.call(
        const SseEvent(
          event: 'patch',
          rawData: '',
          path: '/reportedState',
          data: {'stage1/speed': 85},
        ),
      );
      expect(repo.currentSnapshot.reportedState.stage1.on, isTrue);
      expect(repo.currentSnapshot.reportedState.stage1.speed, 85);
      expect(repo.currentSnapshot.reportedState.stage3.on, isTrue);

      // Child-path PATCH merges inside /reportedState/stage1.
      rtdb.lastOnEvent?.call(
        const SseEvent(
          event: 'patch',
          rawData: '',
          path: '/reportedState/stage1',
          data: {'rampPct': 50},
        ),
      );
      expect(repo.currentSnapshot.reportedState.stage1.on, isTrue);
      expect(repo.currentSnapshot.reportedState.stage1.speed, 85);
      expect(repo.currentSnapshot.reportedState.stage1.rampPct, 50);

      // Null in PATCH deletes only stage3.
      rtdb.lastOnEvent?.call(
        const SseEvent(
          event: 'patch',
          rawData: '',
          path: '/reportedState',
          data: {'stage3': null},
        ),
      );
      expect(repo.currentSnapshot.reportedState.stage3.on, isFalse);
      expect(repo.currentSnapshot.reportedState.stage1.on, isTrue);

      // PUT replaces the entire targeted node (omitted stages reset to false).
      rtdb.lastOnEvent?.call(
        const SseEvent(
          event: 'put',
          rawData: '',
          path: '/reportedState',
          data: {'revision': 9},
        ),
      );
      expect(repo.currentSnapshot.reportedState.revision, 9);
      expect(repo.currentSnapshot.reportedState.stage1.on, isFalse);
      expect(repo.currentSnapshot.reportedState.stage3.on, isFalse);
    });

    test('Alert PATCH preserves other alerts, merges nested message, handles null delete and log slots', () {
      rtdb.lastOnEvent?.call(
        const SseEvent(
          event: 'patch',
          rawData: '',
          path: '/alerts/active',
          data: {
            'TEMP_HIGH': {
              'type': 'TEMP_HIGH',
              'active': true,
              'level': 'CRITICAL',
              'message': 'Overheat',
              'since': 1700000005000,
            },
          },
        ),
      );
      expect(repo.currentSnapshot.activeAlerts.length, 2);

      rtdb.lastOnEvent?.call(
        const SseEvent(
          event: 'patch',
          rawData: '',
          path: '/alerts/active/GAS_SENSOR_FAULT',
          data: {'message': 'Check divider'},
        ),
      );
      final gasAlert = repo.currentSnapshot.activeAlerts.firstWhere(
        (a) => a.type == 'GAS_SENSOR_FAULT',
      );
      expect(gasAlert.active, isTrue);
      expect(gasAlert.level, 'WARNING');
      expect(gasAlert.message, 'Check divider');

      // Delete one alert via null inside PATCH without removing the other.
      rtdb.lastOnEvent?.call(
        const SseEvent(
          event: 'patch',
          rawData: '',
          path: '/alerts/active',
          data: {'GAS_SENSOR_FAULT': null},
        ),
      );
      expect(repo.currentSnapshot.activeAlerts.length, 1);
      expect(repo.currentSnapshot.activeAlerts.first.type, 'TEMP_HIGH');

      // Updating existing alert log slot a00 replaces in place (no duplicate).
      rtdb.lastOnEvent?.call(
        const SseEvent(
          event: 'put',
          rawData: '',
          path: '/alerts/log/a00',
          data: {
            'type': 'GAS_SENSOR_FAULT',
            'active': false,
            'level': 'WARNING',
            'message': 'Cleared',
            'since': 1700000000000,
          },
        ),
      );
      expect(repo.currentSnapshot.alertLog.length, 1);
      expect(repo.currentSnapshot.alertLog.first.message, 'Cleared');

      // PUT null removes acknowledgement.
      rtdb.lastOnEvent?.call(
        const SseEvent(
          event: 'put',
          rawData: '',
          path: '/acknowledgements/c1766500000001-00000001',
          data: null,
        ),
      );
      expect(repo.currentSnapshot.acks, isEmpty);
    });
  });

  group('LocalDeviceRepository stop guard', () {
    test('does not create poll timer if stop() runs during initial refresh()', () async {
      final firstStatusGate = Completer<void>();
      var statusCalls = 0;

      final client = MockClient((req) async {
        if (req.url.path == '/api/status') {
          statusCalls++;
          if (statusCalls == 1) {
            await firstStatusGate.future;
          }
          return http.Response(jsonEncode({'heartbeat': {'seq': statusCalls}}), 200);
        }
        return http.Response('not found', 404);
      });

      final lan = LocalLanClient(
        client: client,
        secureStore: InMemorySecureKvStore(),
      );
      await lan.savePairedDevice(_paired);

      final repo = LocalDeviceRepository(
        lanClient: lan,
        pairedDevice: _paired,
      );
      addTearDown(repo.dispose);

      final startFuture = repo.start();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(statusCalls, 1);

      // Stop before the initial refresh finishes.
      await repo.stop();
      firstStatusGate.complete();
      await startFuture;

      // Wait longer than localPollInterval; no periodic timer must have started.
      await Future<void>.delayed(
        AppConfig.localPollInterval + const Duration(milliseconds: 300),
      );
      expect(statusCalls, 1);
    });
  });

  group('UI immediate Sending state, double-tap lock, ack-only success', () {
    testWidgets(
      'shows Sending... immediately, blocks double tap, reports success only after ack',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        SharedPreferences.setMockInitialValues({});
        final prefs = await PreferencesStore.open();
        final snap = DeviceSnapshot(
          connectionStatus: ConnectionStatus(
            state: LivenessState.cloudConnected,
            activePath: 'cloud',
            lastHeartbeatChangeAt: DateTime.now(),
            lastHeartbeatSeq: 5,
          ),
        );
        final repo = _DelayedFakeRepo(snap);
        final authState = AuthState(
          isInitialized: true,
          session: AuthSession(
            uid: 'uid-op',
            email: 'op@example.com',
            idToken: 'tok',
            refreshToken: 'rt',
            expiresAt: DateTime.now().add(const Duration(hours: 1)),
            role: UserRole.operator,
          ),
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              preferencesStoreProvider.overrideWithValue(prefs),
              secureKvStoreProvider.overrideWithValue(InMemorySecureKvStore()),
              deviceRepositoryProvider.overrideWithValue(repo),
              deviceSnapshotProvider.overrideWith((ref) => repo.snapshots),
              authControllerProvider.overrideWith(
                () => _FakeAuthController(authState),
              ),
              updateCheckProvider.overrideWith(_FixedUpdateNotifier.new),
            ],
            child: MaterialApp(
              theme: AppTheme.dark(),
              home: const Scaffold(body: ControlsScreen()),
            ),
          ),
        );
        await repo.start();
        await tester.pump();

        // Tap All OFF once.
        await tester.tap(find.text('All OFF'));
        await tester.pump();

        // Must immediately show "Sending..." and NOT show success yet.
        expect(find.text('Sending...'), findsWidgets);
        expect(find.textContaining('Sending ALL_OFF'), findsOneWidget);
        expect(find.textContaining('ALL_OFF: OK'), findsNothing);
        expect(repo.sentActions, equals([ProtocolActions.allOff]));

        // Attempting to tap again while in flight must be blocked.
        await tester.tap(find.text('Sending...').first, warnIfMissed: false);
        await tester.pump();
        expect(repo.sentActions.length, 1);

        // Now deliver the ESP32 acknowledgement.
        repo.pendingCompleter!.complete(
          const CommandAck(
            commandId: 'c1766500000000-00000001',
            action: ProtocolActions.allOff,
            source: 'cloud',
            sender: 'uid-op',
            status: 'EXECUTED',
            result: 'all outputs OFF',
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        expect(find.textContaining('ALL_OFF: all outputs OFF'), findsOneWidget);
        expect(find.text('All OFF'), findsOneWidget);
      },
    );
  });
}

class _FixedUpdateNotifier extends UpdateCheckNotifier {
  @override
  UpdateCheckState build() => const UpdateCheckState();
}
