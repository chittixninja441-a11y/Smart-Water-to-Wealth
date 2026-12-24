import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:smart_waste_to_wealth/core/utils/command_utils.dart';
import 'package:smart_waste_to_wealth/core/utils/hmac_signer.dart';
import 'package:smart_waste_to_wealth/core/utils/semver.dart';
import 'package:smart_waste_to_wealth/data/firebase/sse_parser.dart';
import 'package:smart_waste_to_wealth/data/repositories/pending_command_tracker.dart';
import 'package:smart_waste_to_wealth/data/services/update_service.dart';
import 'package:smart_waste_to_wealth/domain/models/alert_item.dart';
import 'package:smart_waste_to_wealth/domain/models/command_ack.dart';
import 'package:smart_waste_to_wealth/domain/models/connection_status.dart';
import 'package:smart_waste_to_wealth/domain/models/device_command.dart';
import 'package:smart_waste_to_wealth/domain/models/device_settings.dart';
import 'package:smart_waste_to_wealth/domain/models/update_info.dart';

void main() {
  group('HMAC-SHA256 signing & pairing', () {
    test('matches shared test vector (and firmware vector file if present)', () {
      const pin = '246810';
      const challenge = '00112233445566778899aabbccddeeff';
      const clientNonce = 'ffeeddccbbaa99887766554433221100';
      const method = 'POST';
      const path = '/api/command';
      const counter = 7;
      const body =
          '{"commandId":"c1766500000000-ab12cd34","action":"PING","params":{},"ttlMs":15000}';

      final proof = HmacSigner.derivePairProof(
        pin: pin,
        challenge: challenge,
        clientNonce: clientNonce,
      );
      final sessionKey = HmacSigner.deriveSessionKey(
        pin: pin,
        challenge: challenge,
        clientNonce: clientNonce,
      );
      final sig = HmacSigner.signLocalRequest(
        sessionKey: sessionKey,
        method: method,
        path: path,
        counter: counter,
        body: body,
      );

      expect(
        proof,
        'd663edcaa9b3756f60e95a89c4ad34fe34e42e5efdece1bc211c3a35aee57d13',
      );
      expect(
        sessionKey,
        '0d70f8777f222547228a86e19543ff1c965d3a325a3282d14d55165fdd40f2e0',
      );
      expect(
        sig,
        '46a232bad7464cc9aebf1bb63173cb9f3f79a159aecdb049a1188c581696c090',
      );

      // Cross-check directly against firmware agent's Tests/hmac_test_vectors.json.
      final vectorFile = File('../Tests/hmac_test_vectors.json');
      expect(
        vectorFile.existsSync(),
        isTrue,
        reason: 'Shared vector file must exist',
      );
      final raw =
          jsonDecode(vectorFile.readAsStringSync()) as Map<String, dynamic>;
      final pairing = raw['pairing'] as Map<String, dynamic>;
      final signing = raw['requestSigning'] as Map<String, dynamic>;

      final derivedProof = HmacSigner.derivePairProof(
        pin: pairing['pin'] as String,
        challenge: pairing['challenge'] as String,
        clientNonce: pairing['clientNonce'] as String,
      );
      final derivedSessionKey = HmacSigner.deriveSessionKey(
        pin: pairing['pin'] as String,
        challenge: pairing['challenge'] as String,
        clientNonce: pairing['clientNonce'] as String,
      );
      final derivedSig = HmacSigner.signLocalRequest(
        sessionKey: derivedSessionKey,
        method: signing['method'] as String,
        path: signing['path'] as String,
        counter: signing['counter'] as int,
        body: signing['body'] as String,
      );

      expect(derivedProof, pairing['proof']);
      expect(derivedSessionKey, pairing['sessionKey']);
      expect(derivedSig, signing['signature']);
    });
  });

  group('Command ID & ack parsing', () {
    test(
      'generateCommandId matches protocol regex and produces unique ids',
      () {
        final a = generateCommandId();
        final b = generateCommandId();
        expect(isValidCommandId(a), isTrue, reason: 'Invalid format: $a');
        expect(isValidCommandId(b), isTrue, reason: 'Invalid format: $b');
        expect(a, isNot(b));
        expect(isValidCommandId('bad-id'), isFalse);
      },
    );

    test('CommandAck parses CONFLICT_CONTROL_LEASE and PARTIAL', () {
      final conflict = CommandAck.fromJson({
        'commandId': 'c1766500000000-ab12cd34',
        'action': 'STAGE_SET',
        'source': 'cloud',
        'sender': 'u1',
        'status': 'REJECTED',
        'error': 'CONFLICT_CONTROL_LEASE',
      });
      expect(conflict.isConflictLease, isTrue);
      expect(conflict.isExecuted, isFalse);
      expect(conflict.displayMessage.toLowerCase(), contains('control lease'));

      final partial = CommandAck.fromJson({
        'commandId': 'c1766500000001-ab12cd34',
        'action': 'ALL_ON',
        'status': 'PARTIAL',
        'result': 'Stage 4 skipped',
        'error': 'POWER_BUDGET_UNVERIFIED',
      });
      expect(partial.isPartial, isTrue);
      expect(partial.isOkOrPartial, isTrue);
      expect(partial.displayMessage, contains('Stage 4 skipped'));
    });

    test('OLED text validation enforces <= 63 printable ASCII', () {
      expect(isValidOledText('Welcome to LCIT 2026!'), isTrue);
      expect(isValidOledText('A' * 63), isTrue);
      expect(isValidOledText('A' * 64), isFalse);
      expect(isValidOledText('Bad\nnewline'), isFalse);
      expect(isValidOledText('Emoji \u{1F600}'), isFalse);
      expect(sanitizeOledText('Hi\nLCIT'), 'HiLCIT');
    });
  });

  group('LivenessEvaluator (DATABASE_SCHEMA §2.10)', () {
    test('first read is cached; transitions live -> stale -> offline', () {
      final ev = LivenessEvaluator();
      final t0 = DateTime.utc(2026, 12, 23, 12, 0, 0);

      // First read must NOT mark live.
      expect(ev.recordHeartbeat(100, t0), isFalse);
      expect(
        ev
            .evaluate(now: t0, isLocalPath: false, telemetryIntervalMs: 3000)
            .state,
        LivenessState.lastKnownCached,
      );

      // Same seq still cached.
      expect(
        ev.recordHeartbeat(100, t0.add(const Duration(seconds: 3))),
        isFalse,
      );
      expect(
        ev
            .evaluate(
              now: t0.add(const Duration(seconds: 3)),
              isLocalPath: false,
              telemetryIntervalMs: 3000,
            )
            .state,
        LivenessState.lastKnownCached,
      );

      // Seq change marks live (cloud / local).
      final t1 = t0.add(const Duration(seconds: 4));
      expect(ev.recordHeartbeat(101, t1), isTrue);
      expect(
        ev
            .evaluate(
              now: t1.add(const Duration(seconds: 5)),
              isLocalPath: false,
              telemetryIntervalMs: 3000,
            )
            .state,
        LivenessState.cloudConnected,
      );
      expect(
        ev
            .evaluate(
              now: t1.add(const Duration(seconds: 5)),
              isLocalPath: true,
              telemetryIntervalMs: 3000,
            )
            .state,
        LivenessState.localConnected,
      );

      // No change for 15s -> stale telemetry.
      expect(
        ev
            .evaluate(
              now: t1.add(const Duration(seconds: 15)),
              isLocalPath: false,
              telemetryIntervalMs: 3000,
            )
            .state,
        LivenessState.staleTelemetry,
      );

      // No change for 35s -> device offline.
      expect(
        ev
            .evaluate(
              now: t1.add(const Duration(seconds: 35)),
              isLocalPath: false,
              telemetryIntervalMs: 3000,
            )
            .state,
        LivenessState.deviceOffline,
      );
    });
  });

  group('PendingCommandTracker', () {
    test('resolves matching ack before timeout', () async {
      AlertItem? timeoutAlert;
      final tracker = PendingCommandTracker(onTimeout: (a) => timeoutAlert = a);
      final fut = tracker.track(
        PendingCommand(
          commandId: 'c1766500000000-00000001',
          action: 'PING',
          source: 'cloud',
          sentAt: DateTime.now(),
          ttlMs: 500,
        ),
      );
      expect(tracker.pending.length, 1);

      tracker.resolve(
        const CommandAck(
          commandId: 'c1766500000000-00000001',
          action: 'PING',
          source: 'cloud',
          sender: 'esp32',
          status: 'EXECUTED',
          result: 'OK',
        ),
      );
      final ack = await fut;
      expect(ack?.isExecuted, isTrue);
      expect(tracker.pending, isEmpty);
      expect(timeoutAlert, isNull);
    });

    test(
      'fires COMMAND_TIMEOUT alert when no ack arrives within ttlMs',
      () async {
        AlertItem? timeoutAlert;
        final tracker = PendingCommandTracker(
          onTimeout: (a) => timeoutAlert = a,
        );
        final fut = tracker.track(
          PendingCommand(
            commandId: 'c1766500000000-00000002',
            action: 'STAGE_SET',
            stage: 1,
            source: 'cloud',
            sentAt: DateTime.now(),
            ttlMs: 40,
          ),
        );
        final ack = await fut;
        expect(ack, isNull);
        expect(timeoutAlert, isNotNull);
        expect(timeoutAlert!.type, 'COMMAND_TIMEOUT');
        expect(timeoutAlert!.isAppSide, isTrue);
        expect(tracker.pending, isEmpty);
      },
    );
  });

  group('SseParser', () {
    test('parses put, patch, keep-alive, and auth_revoked across chunks', () {
      final parser = SseParser();
      final events = <SseEvent>[];
      events.addAll(parser.addChunk('event: put\r\n'));
      events.addAll(parser.addChunk('data: {"path":"/","data":{"seq":12}}\r'));
      events.addAll(parser.addChunk('\n\r\n'));
      events.addAll(parser.addChunk('event: keep-alive\ndata: null\n\n'));
      events.addAll(
        parser.addChunk(
          'event: patch\ndata: {"path":"/stage1","data":{"on":true}}\n\n'
          'event: auth_revoked\ndata: null\n\n',
        ),
      );

      expect(events.length, 4);
      expect(events[0].isPut, isTrue);
      expect(events[0].path, '/');
      expect((events[0].data as Map)['seq'], 12);
      expect(events[1].isKeepAlive, isTrue);
      expect(events[2].isPatch, isTrue);
      expect(events[2].path, '/stage1');
      expect(events[3].isAuthRevoked, isTrue);
    });
  });

  group('Update version compare & asset selection', () {
    test('compares semantic versions properly', () {
      final v400 = SemanticVersion.tryParse('v4.0.0')!;
      final v401 = SemanticVersion.tryParse('v4.0.1')!;
      final v410 = SemanticVersion.tryParse('4.1.0+5')!;
      final v410Beta = SemanticVersion.tryParse('v4.1.0-beta.1')!;

      expect(v401.isNewerThan(v400), isTrue);
      expect(v400.isNewerThan(v401), isFalse);
      expect(v410.isNewerThan(v401), isTrue);
      expect(v410.isNewerThan(v410Beta), isTrue);
      expect(v400.compareTo(SemanticVersion.tryParse('4.0.0+99')!), 0);
    });

    test('selects matching APK or Windows zip asset', () {
      const assets = [
        ReleaseAsset(
          name: 'SmartWasteToWealth-v4.1.0.apk',
          downloadUrl: 'https://example.com/app.apk',
        ),
        ReleaseAsset(
          name: 'SmartWasteToWealth-v4.1.0-windows-x64.zip',
          downloadUrl: 'https://example.com/win.zip',
        ),
        ReleaseAsset(
          name: 'w2w-firmware-v4.1.0.bin',
          downloadUrl: 'https://example.com/fw.bin',
        ),
      ];

      expect(
        UpdateInfo.selectPlatformAsset(
          assets,
          isAndroid: true,
          isWindows: false,
        )?.name,
        'SmartWasteToWealth-v4.1.0.apk',
      );
      expect(
        UpdateInfo.selectPlatformAsset(
          assets,
          isAndroid: false,
          isWindows: true,
        )?.name,
        'SmartWasteToWealth-v4.1.0-windows-x64.zip',
      );
      expect(
        UpdateService.isNewerAvailable(
          SemanticVersion.tryParse('4.0.0')!,
          UpdateInfo.fromGitHubJson(
            {
              'tag_name': 'v4.1.0',
              'body': 'Notes',
              'html_url': 'https://example.com',
              'assets': [
                {
                  'name': 'SmartWasteToWealth-v4.1.0.apk',
                  'browser_download_url': 'https://example.com/app.apk',
                  'size': 1234,
                },
              ],
            },
            isAndroid: true,
            isWindows: false,
          ),
        ),
        isTrue,
      );
    });
  });

  group('DeviceSettings validation', () {
    test('accepts defaults and rejects out-of-range values', () {
      expect(const DeviceSettings().validate(), isEmpty);
      expect(
        const DeviceSettings(
          gasThresholdRaw: 50,
          tempThresholdC: 99,
        ).validate().length,
        2,
      );
      expect(
        const DeviceSettings(failsafeTimeoutS: 0).validate(isAdmin: false),
        isNotEmpty,
      );
      expect(
        const DeviceSettings(failsafeTimeoutS: 0).validate(isAdmin: true),
        isEmpty,
      );
    });
  });
}
