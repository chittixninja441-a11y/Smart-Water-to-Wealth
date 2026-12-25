import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:smart_waste_to_wealth/core/config/app_config.dart';
import 'package:smart_waste_to_wealth/core/utils/hmac_signer.dart';
import 'package:smart_waste_to_wealth/data/firebase/firebase_auth_client.dart';
import 'package:smart_waste_to_wealth/data/firebase/rtdb_client.dart';
import 'package:smart_waste_to_wealth/data/local/local_lan_client.dart';
import 'package:smart_waste_to_wealth/data/repositories/cloud_device_repository.dart';
import 'package:smart_waste_to_wealth/data/storage/secure_kv_store.dart';
import 'package:smart_waste_to_wealth/domain/models/device_command.dart';
import 'package:smart_waste_to_wealth/domain/models/paired_device.dart';

const _testConfig = FirebaseConfig(
  apiKey: 'test-api-key',
  databaseUrl: 'https://test-project-default-rtdb.firebaseio.com',
  deviceId: 'w2w-esp32-01',
);

void main() {
  group('FirebaseAuthClient (MockClient)', () {
    test('maps Identity Toolkit errors to friendly messages', () async {
      final errors = {
        'EMAIL_NOT_FOUND': 'No account found',
        'INVALID_PASSWORD': 'Incorrect password',
        'INVALID_LOGIN_CREDENTIALS': 'Invalid email or password',
        'USER_DISABLED': 'disabled',
        'TOO_MANY_ATTEMPTS_TRY_LATER': 'Too many failed attempts',
      };

      for (final entry in errors.entries) {
        final client = MockClient((req) async {
          return http.Response(
            jsonEncode({
              'error': {'message': entry.key},
            }),
            400,
          );
        });
        final auth = FirebaseAuthClient(
          client: client,
          secureStore: InMemorySecureKvStore(),
        );
        final res = await auth.signInWithPassword(
          config: _testConfig,
          email: 'op@example.com',
          password: 'secret',
        );
        expect(res.isErr, isTrue);
        expect(res.failureOrNull!.message, contains(entry.value));
      }
    });

    test('signs in, reads role, and refreshes expired token', () async {
      var refreshCalled = false;
      final client = MockClient((req) async {
        if (req.url.path.contains('accounts:signInWithPassword')) {
          return http.Response(
            jsonEncode({
              'idToken': 'id-1',
              'refreshToken': 'rt-1',
              'localId': 'uid-op',
              'email': 'op@example.com',
              'expiresIn': '3600',
            }),
            200,
          );
        }
        if (req.url.path.contains('/roles/uid-op.json')) {
          return http.Response('"operator"', 200);
        }
        if (req.url.host == 'securetoken.googleapis.com') {
          refreshCalled = true;
          expect(req.body, contains('grant_type=refresh_token'));
          expect(req.body, contains('refresh_token=rt-1'));
          return http.Response(
            jsonEncode({
              'id_token': 'id-2',
              'refresh_token': 'rt-2',
              'user_id': 'uid-op',
              'expires_in': '3600',
            }),
            200,
          );
        }
        return http.Response('not found', 404);
      });

      final kv = InMemorySecureKvStore();
      final auth = FirebaseAuthClient(client: client, secureStore: kv);
      final signIn = await auth.signInWithPassword(
        config: _testConfig,
        email: 'op@example.com',
        password: 'pw',
      );
      expect(signIn.isOk, isTrue);
      expect(signIn.valueOrNull!.role.wireValue, 'operator');
      expect(await kv.read(SecureKeys.authRefreshToken), 'rt-1');

      final refreshed = await auth.ensureValidSession(
        _testConfig,
        forceRefresh: true,
      );
      expect(refreshCalled, isTrue);
      expect(refreshed.valueOrNull!.idToken, 'id-2');
      expect(await kv.read(SecureKeys.authRefreshToken), 'rt-2');
    });
  });

  group('CloudDeviceRepository command PUT body', () {
    test(
      'sends createdAt server value, sender, deviceId, ttlMs, priority',
      () async {
        Map<String, dynamic>? putBody;
        Map<String, dynamic>? patchBody;
        final client = MockClient((req) async {
          if (req.url.path.contains('accounts:signInWithPassword')) {
            return http.Response(
              jsonEncode({
                'idToken': 'id-1',
                'refreshToken': 'rt-1',
                'localId': 'uid-op',
                'email': 'op@example.com',
                'expiresIn': '3600',
              }),
              200,
            );
          }
          if (req.url.path.contains('/roles/uid-op.json')) {
            return http.Response('"operator"', 200);
          }
          if (req.method == 'PUT' && req.url.path.contains('/commands/')) {
            putBody = jsonDecode(req.body) as Map<String, dynamic>;
            return http.Response(req.body, 200);
          }
          if (req.method == 'PATCH' && req.url.path.contains('/desiredState')) {
            patchBody = jsonDecode(req.body) as Map<String, dynamic>;
            return http.Response(req.body, 200);
          }
          return http.Response('null', 200);
        });

        final auth = FirebaseAuthClient(
          client: client,
          secureStore: InMemorySecureKvStore(),
        );
        await auth.signInWithPassword(
          config: _testConfig,
          email: 'op@example.com',
          password: 'pw',
        );
        final rtdb = RtdbClient(client: client);
        final repo = CloudDeviceRepository(
          config: _testConfig,
          authClient: auth,
          rtdbClient: rtdb,
        );

        final fut = repo.sendCommand(
          'EMERGENCY_STOP',
          params: const {'reason': 'Test stop'},
        );
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(putBody, isNotNull);
        expect(putBody!['createdAt'], const {'.sv': 'timestamp'});
        expect(putBody!['sender'], 'uid-op');
        expect(putBody!['senderRole'], 'operator');
        expect(putBody!['source'], 'cloud');
        expect(putBody!['deviceId'], 'w2w-esp32-01');
        expect(putBody!['ttlMs'], AppConfig.emergencyCommandTtlMs);
        expect(putBody!['priority'], 10);
        expect(patchBody, isNotNull);

        repo.dispose();
        await fut;
      },
    );
  });

  group('LocalLanClient pairing, HMAC, 409 resync, and conflict surfacing', () {
    test(
      'pairing never transmits PIN and derives matching sessionKey',
      () async {
        String? seenPairBody;
        final client = MockClient((req) async {
          if (req.url.path == '/api/pair/challenge') {
            return http.Response(
              jsonEncode({
                'deviceId': 'w2w-esp32-01',
                'challenge': '00112233445566778899aabbccddeeff',
                'expiresInS': 60,
              }),
              200,
            );
          }
          if (req.url.path == '/api/pair') {
            seenPairBody = req.body;
            return http.Response(
              jsonEncode({
                'pairId': 'a1b2c3d4',
                'deviceId': 'w2w-esp32-01',
                'counter': 0,
              }),
              200,
            );
          }
          return http.Response('not found', 404);
        });

        final lan = LocalLanClient(
          client: client,
          secureStore: InMemorySecureKvStore(),
        );
        final res = await lan.pairWithPin(
          ip: '192.168.4.1',
          pin: '246810',
          clientName: 'Test Phone',
        );
        expect(res.isOk, isTrue);
        expect(seenPairBody, isNotNull);
        expect(seenPairBody!, isNot(contains('246810')));
        final parsed = jsonDecode(seenPairBody!) as Map<String, dynamic>;
        expect(
          parsed['proof'],
          HmacSigner.derivePairProof(
            pin: '246810',
            challenge: '00112233445566778899aabbccddeeff',
            clientNonce: parsed['clientNonce'] as String,
          ),
        );
      },
    );

    test('retries once on HTTP 409 counter resync and surfaces CONFLICT_CONTROL_LEASE', () async {
      final countersSeen = <String>[];
      final client = MockClient((req) async {
        if (req.url.path == '/api/command') {
          countersSeen.add(req.headers['X-W2W-Counter'] ?? '');
          if (countersSeen.length == 1) {
            return http.Response('{"error":"REPLAY"}', 409);
          }
          return http.Response(
            jsonEncode({
              'commandId': 'c1766500000000-ab12cd34',
              'action': 'STAGE_SET',
              'source': 'local',
              'sender': 'a1b2c3d4',
              'status': 'REJECTED',
              'error': 'CONFLICT_CONTROL_LEASE',
              'revision': 5,
            }),
            200,
          );
        }
        if (req.url.path == '/api/pair/counter') {
          return http.Response(jsonEncode({'counter': 41}), 200);
        }
        return http.Response('not found', 404);
      });

      final kv = InMemorySecureKvStore();
      final lan = LocalLanClient(client: client, secureStore: kv);
      final paired = PairedDevice(
        pairId: 'a1b2c3d4',
        deviceId: 'w2w-esp32-01',
        name: 'W2W',
        ip: '192.168.4.1',
        sessionKey:
            '0d70f8777f222547228a86e19543ff1c965d3a325a3282d14d55165fdd40f2e0',
        counter: 10,
        pairedAtMs: 0,
      );
      await lan.savePairedDevice(paired);

      final res = await lan.sendCommand(
        paired,
        const DeviceCommand(
          commandId: 'c1766500000000-ab12cd34',
          deviceId: 'w2w-esp32-01',
          sender: 'a1b2c3d4',
          senderRole: 'local',
          source: 'local',
          action: 'STAGE_SET',
          params: {'stage': 1, 'on': true},
          createdAtEstimateMs: 1766500000000,
        ),
      );

      expect(countersSeen, ['11', '42']);
      expect(res.isOk, isTrue);
      expect(res.valueOrNull!.isConflictLease, isTrue);
      expect(
        res.valueOrNull!.displayMessage.toLowerCase(),
        contains('control lease'),
      );
    });
  });
}
