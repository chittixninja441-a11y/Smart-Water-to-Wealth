import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:smart_waste_to_wealth/app/providers.dart';
import 'package:smart_waste_to_wealth/core/config/app_config.dart';
import 'package:smart_waste_to_wealth/core/constants/protocol_constants.dart';
import 'package:smart_waste_to_wealth/data/firebase/firebase_auth_client.dart';
import 'package:smart_waste_to_wealth/data/firebase/rtdb_client.dart';
import 'package:smart_waste_to_wealth/data/firebase/sse_parser.dart';
import 'package:smart_waste_to_wealth/data/repositories/cloud_device_repository.dart';
import 'package:smart_waste_to_wealth/data/storage/preferences_store.dart';
import 'package:smart_waste_to_wealth/data/storage/secure_kv_store.dart';
import 'package:smart_waste_to_wealth/domain/models/paired_device.dart';

class _RecordingRtdbClient extends RtdbClient {
  final List<String> subscribedPaths = [];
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
    subscribedPaths.add(path);
    lastOnEvent = onEvent;
    onConnectionState?.call(false, null);
    return SseSubscription();
  }
}

void main() {
  test(
    'deviceRepositoryProvider is NOT recreated when bandwidth bytes update',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefsStore = await PreferencesStore.open();
      await prefsStore.saveFirebaseConfig(
        const FirebaseConfig(
          apiKey: 'test-key',
          databaseUrl: 'https://test-w2w-default-rtdb.firebaseio.com',
          deviceId: 'w2w-esp32-01',
        ),
      );
      await prefsStore.saveConnectionMode(ConnectionMode.hybrid);

      final secureStore = InMemorySecureKvStore();
      await secureStore.write(
        SecureKeys.pairedDeviceJson,
        jsonEncode(
          const PairedDevice(
            pairId: 'a1b2c3d4',
            deviceId: 'w2w-esp32-01',
            name: 'Test ESP32',
            ip: '192.168.4.1',
            sessionKey: '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef',
            counter: 0,
            pairedAtMs: 1700000000000,
          ).toJson(),
        ),
      );

      final mockClient = MockClient((req) async {
        return http.Response(
          jsonEncode({
            'heartbeat': {
              'seq': 1,
              'uptimeMs': 5000,
              'ts': 1700000005000,
              'online': true,
              'fw': '4.0.0',
              'mode': 'HYBRID',
              'rssi': -45,
            },
          }),
          200,
        );
      });

      final container = ProviderContainer(
        overrides: [
          preferencesStoreProvider.overrideWithValue(prefsStore),
          secureKvStoreProvider.overrideWithValue(secureStore),
          httpClientProvider.overrideWithValue(mockClient),
        ],
      );
      addTearDown(container.dispose);

      // Load paired device microtask.
      container.read(pairedDeviceProvider);
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);

      final initialRepo = container.read(deviceRepositoryProvider);
      final initialBytes = container
          .read(appPreferencesProvider)
          .bandwidthTotalBytes;

      // Simulate repeated HTTP / SSE byte callbacks from both clients.
      container.read(rtdbClientProvider).onBytesReceived?.call(512);
      container.read(localLanClientProvider).onBytesReceived?.call(256);
      container.read(appPreferencesProvider.notifier).addBandwidthBytes(1024);
      await Future<void>.delayed(Duration.zero);

      final afterRepo = container.read(deviceRepositoryProvider);
      final afterBytes = container
          .read(appPreferencesProvider)
          .bandwidthTotalBytes;

      expect(afterBytes, greaterThan(initialBytes));
      expect(
        identical(initialRepo, afterRepo),
        isTrue,
        reason: 'Bandwidth updates must never dispose/recreate deviceRepositoryProvider',
      );
    },
  );

  test('CloudDeviceRepository opens exactly 1 SSE stream and routes child events', () async {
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
    final rtdb = _RecordingRtdbClient(mockClient);
    final repo = CloudDeviceRepository(
      config: cfg,
      authClient: authClient,
      rtdbClient: rtdb,
    );
    addTearDown(repo.dispose);

    await repo.start();
    expect(rtdb.subscribedPaths, equals(['devices/w2w-esp32-01']));

    // Initial root put seeds meta, heartbeat, telemetry, alerts, reportedState.
    rtdb.lastOnEvent?.call(
      const SseEvent(
        event: 'put',
        rawData: '',
        path: '/',
        data: {
          'meta': {'deviceId': 'w2w-esp32-01', 'fwVersion': '4.0.0'},
          'heartbeat': {'seq': 10, 'uptimeMs': 10000, 'online': true},
          'telemetry': {
            'latest': {
              'seq': 20,
              'dht': {'tempC': 26.5, 'humidity': 55, 'ok': true},
              'gas': {'raw': 500, 'state': 'NORMAL'},
              'turbidity': {'ntu': 42.0, 'simulated': true},
            },
          },
          'reportedState': {
            'revision': 3,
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
          },
        },
      ),
    );
    expect(repo.currentSnapshot.meta?.fwVersion, '4.0.0');
    expect(repo.currentSnapshot.reportedState.stage3.on, isTrue);
    expect(repo.currentSnapshot.activeAlerts.length, 1);
    expect(repo.currentSnapshot.isLive, isFalse);

    // Child heartbeat seq increment marks live.
    rtdb.lastOnEvent?.call(
      const SseEvent(
        event: 'put',
        rawData: '',
        path: '/heartbeat',
        data: {'seq': 11, 'uptimeMs': 16000, 'online': true},
      ),
    );
    expect(repo.currentSnapshot.isLive, isTrue);

    // Child telemetry update appends history.
    rtdb.lastOnEvent?.call(
      const SseEvent(
        event: 'put',
        rawData: '',
        path: '/telemetry/latest',
        data: {
          'seq': 21,
          'dht': {'tempC': 27.0, 'humidity': 54, 'ok': true},
        },
      ),
    );
    expect(repo.currentSnapshot.telemetry?.seq, 21);
    expect(repo.currentSnapshot.history.length, 2);

    // Child alert removal clears active alert.
    rtdb.lastOnEvent?.call(
      const SseEvent(
        event: 'put',
        rawData: '',
        path: '/alerts/active/GAS_SENSOR_FAULT',
        data: null,
      ),
    );
    expect(repo.currentSnapshot.activeAlerts, isEmpty);
  });
}
