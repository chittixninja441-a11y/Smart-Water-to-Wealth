import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:smart_waste_to_wealth/core/config/app_config.dart';
import 'package:smart_waste_to_wealth/core/constants/protocol_constants.dart';
import 'package:smart_waste_to_wealth/core/utils/result.dart';
import 'package:smart_waste_to_wealth/data/firebase/firebase_auth_client.dart';
import 'package:smart_waste_to_wealth/data/firebase/sse_parser.dart';
import 'package:smart_waste_to_wealth/data/local/local_lan_client.dart';
import 'package:smart_waste_to_wealth/data/repositories/device_repository.dart';
import 'package:smart_waste_to_wealth/data/repositories/hybrid_device_repository.dart';
import 'package:smart_waste_to_wealth/data/services/windows_serial_service.dart';
import 'package:smart_waste_to_wealth/data/storage/secure_kv_store.dart';
import 'package:smart_waste_to_wealth/domain/models/auth_session.dart';
import 'package:smart_waste_to_wealth/domain/models/command_ack.dart';
import 'package:smart_waste_to_wealth/domain/models/connection_status.dart';
import 'package:smart_waste_to_wealth/domain/models/device_command.dart';
import 'package:smart_waste_to_wealth/domain/models/device_snapshot.dart';
import 'package:smart_waste_to_wealth/domain/models/paired_device.dart';

class _FakeRepo implements DeviceRepository {
  final _ctrl = StreamController<DeviceSnapshot>.broadcast();
  DeviceSnapshot _snap;
  int refreshCalls = 0;

  _FakeRepo(this._snap);

  void emit(DeviceSnapshot next) {
    _snap = next;
    _ctrl.add(next);
  }

  @override
  Stream<DeviceSnapshot> get snapshots => _ctrl.stream;

  @override
  DeviceSnapshot get currentSnapshot => _snap;

  @override
  Future<void> start() async => _ctrl.add(_snap);

  @override
  Future<void> stop() async {}

  @override
  Future<void> refresh() async => refreshCalls++;

  @override
  Future<CommandAck?> sendCommand(
    String action, {
    Map<String, dynamic> params = const {},
    int ttlMs = AppConfig.defaultCommandTtlMs,
    int priority = 0,
  }) async => null;

  @override
  void acknowledgeAppAlert(String alertType) {}

  @override
  void clearAcknowledgedAppAlerts() {}

  @override
  void dispose() => _ctrl.close();
}

void main() {
  const testPairing = PairedDevice(
    pairId: 'pair01',
    deviceId: 'w2w-esp32-01',
    name: 'Test ESP32',
    ip: '192.168.4.1',
    sessionKey:
        '00112233445566778899aabbccddeeff00112233445566778899aabbccddeeff',
    counter: 0,
    pairedAtMs: 1700000000000,
  );

  test('LocalLanClient returns INVALID_RESPONSE on malformed JSON', () async {
    final mock = MockClient((req) async {
      return http.Response('{not-valid-json', 200);
    });
    final client = LocalLanClient(
      client: mock,
      secureStore: InMemorySecureKvStore(),
    );

    final statusRes = await client.getStatus(testPairing);
    expect(statusRes, isA<Err<Map<String, dynamic>>>());
    expect((statusRes as Err).failure.code, 'INVALID_RESPONSE');

    const cmd = DeviceCommand(
      commandId: 'c1766500001000-00000001',
      deviceId: 'w2w-esp32-01',
      sender: 'pair01',
      senderRole: 'operator',
      source: 'local',
      action: 'PING',
      createdAtEstimateMs: 1766500001000,
    );
    final cmdRes = await client.sendCommand(testPairing, cmd);
    expect(cmdRes, isA<Err<CommandAck>>());
    expect((cmdRes as Err).failure.code, 'INVALID_RESPONSE');
  });

  test('LocalLanClient 409 resync picks max(cur, serverCounter)', () async {
    final sentCounters = <int>[];
    var statusCalls = 0;
    final mock = MockClient((req) async {
      if (req.url.path == '/api/pair/counter') {
        return http.Response(jsonEncode({'counter': 50}), 200);
      }
      if (req.url.path == '/api/status') {
        statusCalls++;
        final c = int.parse(req.headers['X-W2W-Counter']!);
        sentCounters.add(c);
        if (statusCalls == 1) {
          return http.Response('{"error":"REPLAY"}', 409);
        }
        return http.Response(jsonEncode({'ok': true}), 200);
      }
      return http.Response('{}', 200);
    });

    final client = LocalLanClient(
      client: mock,
      secureStore: InMemorySecureKvStore(),
    );
    final results = await Future.wait([
      client.getStatus(testPairing),
      client.getStatus(testPairing),
    ]);
    expect(sentCounters.contains(51), isTrue);
    expect(results.any((r) => r is Ok<Map<String, dynamic>>), isTrue);
  });

  test(
    'FirebaseAuthClient preserves role on transient 500 and downgrades on 200 null',
    () async {
      final store = InMemorySecureKvStore();
      var roleStatus = 200;
      var roleBody = '"admin"';
      final mock = MockClient((req) async {
        if (req.url.host.contains('identitytoolkit')) {
          return http.Response(
            jsonEncode({
              'idToken': 'tok1',
              'refreshToken': 'ref1',
              'localId': 'uid1',
              'email': 'a@b.com',
              'expiresIn': '3600',
            }),
            200,
          );
        }
        if (req.url.host.contains('securetoken')) {
          return http.Response(
            jsonEncode({
              'id_token': 'tok2',
              'refresh_token': 'ref2',
              'user_id': 'uid1',
              'expires_in': '3600',
            }),
            200,
          );
        }
        if (req.url.path == '/roles/uid1.json') {
          return http.Response(roleBody, roleStatus);
        }
        return http.Response('{}', 404);
      });

      final auth = FirebaseAuthClient(client: mock, secureStore: store);
      const cfg = FirebaseConfig(
        apiKey: 'dummy-api-key',
        databaseUrl: 'https://example-default-rtdb.firebaseio.com',
        deviceId: 'w2w-esp32-01',
      );

      final signedIn = await auth.signInWithPassword(
        config: cfg,
        email: 'a@b.com',
        password: 'pw',
      );
      expect(signedIn, isA<Ok<AuthSession>>());
      expect((signedIn as Ok<AuthSession>).value.role, UserRole.admin);

      roleStatus = 500;
      roleBody = 'error';
      final refreshed500 = await auth.refreshSession(
        config: cfg,
        refreshToken: 'ref1',
      );
      expect(refreshed500, isA<Ok<AuthSession>>());
      expect((refreshed500 as Ok<AuthSession>).value.role, UserRole.admin);

      roleStatus = 200;
      roleBody = 'null';
      final refreshedNull = await auth.refreshSession(
        config: cfg,
        refreshToken: 'ref2',
      );
      expect(refreshedNull, isA<Ok<AuthSession>>());
      expect((refreshedNull as Ok<AuthSession>).value.role, UserRole.viewer);
    },
  );

  test(
    'HybridDeviceRepository keeps local during grace window and merges pending/acks',
    () async {
      const cloudAck = CommandAck(
        commandId: 'c1',
        action: 'STAGE_SET',
        source: 'cloud',
        sender: 'u1',
        status: 'EXECUTED',
        result: 'stage1 ON',
      );
      final localPending = PendingCommand(
        commandId: 'c2',
        action: 'PING',
        source: 'local',
        sentAt: DateTime.now(),
        ttlMs: 15000,
      );

      final localRepo = _FakeRepo(
        DeviceSnapshot(
          connectionStatus: const ConnectionStatus(
            state: LivenessState.localConnected,
            activePath: 'local',
          ),
          pendingCommands: {'c2': localPending},
        ),
      );
      final cloudRepo = _FakeRepo(
        const DeviceSnapshot(
          connectionStatus: ConnectionStatus(
            state: LivenessState.cloudConnected,
            activePath: 'cloud',
          ),
          acks: {'c1': cloudAck},
        ),
      );

      final hybrid = HybridDeviceRepository(
        mode: ConnectionMode.hybrid,
        cloudRepo: cloudRepo,
        localRepo: localRepo,
        failoverGrace: const Duration(milliseconds: 120),
      );
      addTearDown(hybrid.dispose);

      await hybrid.start();
      await Future<void>.delayed(Duration.zero);
      expect(hybrid.currentSnapshot.connectionStatus.activePath, 'local');
      expect(hybrid.currentSnapshot.acks.containsKey('c1'), isTrue);
      expect(hybrid.currentSnapshot.pendingCommands.containsKey('c2'), isTrue);

      localRepo.emit(
        DeviceSnapshot(
          connectionStatus: const ConnectionStatus(
            state: LivenessState.deviceOffline,
            activePath: 'local',
          ),
          pendingCommands: {'c2': localPending},
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(hybrid.currentSnapshot.connectionStatus.activePath, 'local');

      await Future<void>.delayed(const Duration(milliseconds: 160));
      expect(hybrid.currentSnapshot.connectionStatus.activePath, 'cloud');
      expect(hybrid.currentSnapshot.acks.containsKey('c1'), isTrue);
      expect(hybrid.currentSnapshot.pendingCommands.containsKey('c2'), isTrue);

      await hybrid.refresh();
      expect(localRepo.refreshCalls, 1);
      expect(cloudRepo.refreshCalls, 1);
    },
  );

  test('RtdbClient streaming UTF-8 handles split multi-byte chars', () async {
    final full = utf8.encode('event: put\ndata: {"path":"/","data":"27°C"}\n\n');
    // Split directly across the 2-byte UTF-8 sequence for '°' (0xC2 0xB0).
    final degIdx = full.indexOf(0xC2);
    final chunk1 = full.sublist(0, degIdx + 1);
    final chunk2 = full.sublist(degIdx + 1);

    final decoded = await Stream<List<int>>.fromIterable([chunk1, chunk2])
        .transform(const Utf8Decoder(allowMalformed: true))
        .join();
    final parser = SseParser();
    final events = [...parser.addChunk(decoded), ...parser.close()];
    expect(events, hasLength(1));
    expect(events.first.path, '/');
    expect(events.first.data, '27°C');
  });

  test('WindowsSerialService rejects COM0 port name', () async {
    final svc = WindowsSerialService();
    addTearDown(svc.dispose);
    final errors = <SerialLogLine>[];
    final sub = svc.lines.listen(errors.add);
    addTearDown(sub.cancel);

    await svc.connect(portName: 'COM0');
    await Future<void>.delayed(Duration.zero);
    expect(svc.isConnected, isFalse);
    expect(
      errors.any(
        (l) =>
            l.isError &&
            (l.text.contains('COM0') || l.text.contains('Windows desktop')),
      ),
      isTrue,
    );
  });
}
