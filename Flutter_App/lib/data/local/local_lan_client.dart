import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../../core/config/app_config.dart';
import '../../core/utils/command_utils.dart';
import '../../core/utils/hmac_signer.dart';
import '../../core/utils/result.dart';
import '../../domain/models/command_ack.dart';
import '../../domain/models/device_command.dart';
import '../../domain/models/paired_device.dart';
import '../storage/secure_kv_store.dart';

/// Client for the ESP32 Local LAN HTTP API (DATABASE_SCHEMA §4).
///
/// SECURITY:
/// - PIN is NEVER transmitted; only HMAC-SHA256 `proof` is sent.
/// - `sessionKey` is derived locally and persisted only in [SecureKvStore].
/// - Secrets (PIN, sessionKey, Wi-Fi password, cloud password) are never logged.
class LocalLanClient {
  final http.Client _client;
  final SecureKvStore _secureStore;
  final Duration _timeout;
  final void Function(int bytes)? onBytesReceived;
  Future<void> _requestLock = Future<void>.value();

  LocalLanClient({
    required this._client,
    required this._secureStore,
    this._timeout = AppConfig.localRequestTimeout,
    this.onBytesReceived,
  });

  Uri _uri(String ip, String path, {Map<String, String>? query}) {
    final cleanIp = ip
        .trim()
        .replaceFirst(RegExp(r'^https?://'), '')
        .split('/')
        .first;
    final cleanPath = path.startsWith('/') ? path : '/$path';
    return Uri(
      scheme: 'http',
      host: cleanIp,
      port: AppConfig.defaultLocalPort,
      path: cleanPath,
      queryParameters: query,
    );
  }

  /// Unsigned probe to verify device reachability and read metadata.
  Future<Result<DiscoveredDevice>> getInfo(String ip) async {
    try {
      final res = await _client.get(_uri(ip, '/api/info')).timeout(_timeout);
      onBytesReceived?.call(res.bodyBytes.length);
      if (res.statusCode >= 200 && res.statusCode < 300) {
        final map = asStringMap(jsonDecode(res.body));
        return Ok(DiscoveredDevice.fromJson(map, fallbackIp: ip.trim()));
      }
      return Err(
        AppFailure(
          code: 'HTTP_${res.statusCode}',
          message: 'Device responded with HTTP ${res.statusCode}.',
          statusCode: res.statusCode,
        ),
      );
    } catch (_) {
      return const Err(
        AppFailure(
          code: 'UNREACHABLE',
          message: 'Could not reach ESP32 at that IP address.',
        ),
      );
    }
  }

  /// Full PIN challenge-response pairing flow (DATABASE_SCHEMA §4.1).
  Future<Result<PairedDevice>> pairWithPin({
    required String ip,
    required String pin,
    required String clientName,
    String? deviceName,
  }) async {
    if (!isValidPin(pin)) {
      return const Err(
        AppFailure(
          code: 'INVALID_PIN',
          message: 'PIN must be 6–8 numeric digits.',
        ),
      );
    }

    try {
      // Step 1: GET /api/pair/challenge
      final chRes = await _client
          .get(_uri(ip, '/api/pair/challenge'))
          .timeout(_timeout);
      onBytesReceived?.call(chRes.bodyBytes.length);
      if (chRes.statusCode == 429) {
        return const Err(
          AppFailure(
            code: 'LOCKED_OUT',
            message: 'Too many failed attempts. Wait 60 s and retry.',
            statusCode: 429,
          ),
        );
      }
      if (chRes.statusCode < 200 || chRes.statusCode >= 300) {
        return Err(
          AppFailure(
            code: 'CHALLENGE_FAILED',
            message: 'Pairing challenge failed (HTTP ${chRes.statusCode}).',
            statusCode: chRes.statusCode,
          ),
        );
      }
      final chMap = asStringMap(jsonDecode(chRes.body));
      final challenge = (chMap['challenge'] ?? '').toString();
      final deviceId = (chMap['deviceId'] ?? '').toString();
      if (challenge.isEmpty) {
        return const Err(
          AppFailure(
            code: 'INVALID_RESPONSE',
            message: 'Device returned an empty pairing challenge.',
          ),
        );
      }

      // Step 2: Derive proof & sessionKey locally (PIN is NEVER sent).
      final clientNonce = HmacSigner.generateRandomHex(byteLength: 16);
      final proof = HmacSigner.derivePairProof(
        pin: pin.trim(),
        challenge: challenge,
        clientNonce: clientNonce,
      );
      final sessionKey = HmacSigner.deriveSessionKey(
        pin: pin.trim(),
        challenge: challenge,
        clientNonce: clientNonce,
      );

      // Step 3: POST /api/pair
      final pairBody = jsonEncode({
        'clientNonce': clientNonce,
        'proof': proof,
        'clientName': clientName.trim().isEmpty ? 'W2W App' : clientName.trim(),
      });
      final pairRes = await _client
          .post(
            _uri(ip, '/api/pair'),
            headers: const {'Content-Type': 'application/json'},
            body: pairBody,
          )
          .timeout(_timeout);
      onBytesReceived?.call(pairRes.bodyBytes.length);

      if (pairRes.statusCode == 429) {
        return const Err(
          AppFailure(
            code: 'LOCKED_OUT',
            message: 'Pairing locked for 60 s after 5 failed attempts.',
            statusCode: 429,
          ),
        );
      }
      if (pairRes.statusCode == 401 || pairRes.statusCode == 403) {
        return const Err(
          AppFailure(
            code: 'INVALID_PIN',
            message: 'Incorrect pairing PIN.',
            statusCode: 401,
          ),
        );
      }
      if (pairRes.statusCode < 200 || pairRes.statusCode >= 300) {
        return Err(
          AppFailure(
            code: 'PAIR_FAILED',
            message: 'Pairing rejected (HTTP ${pairRes.statusCode}).',
            statusCode: pairRes.statusCode,
          ),
        );
      }

      final pairMap = asStringMap(jsonDecode(pairRes.body));
      final pairId = (pairMap['pairId'] ?? '').toString();
      if (pairId.isEmpty) {
        return const Err(
          AppFailure(
            code: 'INVALID_RESPONSE',
            message: 'Device did not return a pairId.',
          ),
        );
      }

      final cleanIp = ip
          .trim()
          .replaceFirst(RegExp(r'^https?://'), '')
          .split('/')
          .first;
      final paired = PairedDevice(
        pairId: pairId,
        deviceId: (pairMap['deviceId'] ?? deviceId).toString(),
        name: deviceName ?? 'Smart Waste-to-Wealth',
        ip: cleanIp,
        sessionKey: sessionKey,
        counter: asInt(pairMap['counter'], 0),
        pairedAtMs: DateTime.now().millisecondsSinceEpoch,
      );
      await savePairedDevice(paired);
      return Ok(paired);
    } on TimeoutException {
      return const Err(
        AppFailure(
          code: 'TIMEOUT',
          message: 'Timed out contacting ESP32 for pairing.',
        ),
      );
    } on SocketException catch (e) {
      final hint = e.osError?.message.trim();
      return Err(
        AppFailure(
          code: 'UNREACHABLE',
          message:
              'ESP32 not reachable (turn Mobile Data OFF when on W2W-Setup Wi-Fi)${hint != null && hint.isNotEmpty ? ' — $hint' : ''}.',
        ),
      );
    } catch (e) {
      return Err(
        AppFailure(
          code: 'PAIR_ERROR',
          message: 'Pairing failed unexpectedly (${e.runtimeType}).',
        ),
      );
    }
  }

  /// Unsigned counter resync endpoint (DATABASE_SCHEMA §4.2).
  Future<Result<int>> getServerCounter(PairedDevice device) async {
    try {
      final res = await _client
          .get(
            _uri(
              device.ip,
              '/api/pair/counter',
              query: {'pairId': device.pairId},
            ),
          )
          .timeout(_timeout);
      onBytesReceived?.call(res.bodyBytes.length);
      if (res.statusCode >= 200 && res.statusCode < 300) {
        final map = asStringMap(jsonDecode(res.body));
        return Ok(asInt(map['counter'], 0));
      }
      return Err(
        AppFailure(
          code: 'COUNTER_SYNC_FAILED',
          message: 'Counter sync failed (HTTP ${res.statusCode}).',
          statusCode: res.statusCode,
        ),
      );
    } catch (_) {
      return const Err(
        AppFailure(
          code: 'UNREACHABLE',
          message: 'Could not sync pairing counter with device.',
        ),
      );
    }
  }

  Future<Result<Map<String, dynamic>>> getStatus(PairedDevice device) async {
    final res = await _signedRequest(
      device: device,
      method: 'GET',
      path: '/api/status',
      body: '',
    );
    return switch (res) {
      Ok(:final value) => Ok(asStringMap(jsonDecode(value.response.body))),
      Err(:final failure) => Err(failure),
    };
  }

  Future<Result<CommandAck>> sendCommand(
    PairedDevice device,
    DeviceCommand command,
  ) async {
    final body = jsonEncode(command.toLocalJson());
    final res = await _signedRequest(
      device: device,
      method: 'POST',
      path: '/api/command',
      body: body,
    );
    return switch (res) {
      Ok(:final value) => Ok(
        CommandAck.fromJson(
          asStringMap(jsonDecode(value.response.body)),
          fallbackCommandId: command.commandId,
        ),
      ),
      Err(:final failure) => Err(failure),
    };
  }

  Future<Result<void>> setWifi(
    PairedDevice device, {
    required String ssid,
    required String password,
  }) async {
    final body = jsonEncode({'ssid': ssid.trim(), 'password': password});
    final res = await _signedRequest(
      device: device,
      method: 'POST',
      path: '/api/wifi',
      body: body,
    );
    return switch (res) {
      Ok() => const Ok(null),
      Err(:final failure) => Err(failure),
    };
  }

  Future<Result<void>> setCloud(
    PairedDevice device, {
    required String apiKey,
    required String databaseUrl,
    required String email,
    required String password,
    required String deviceId,
  }) async {
    final body = jsonEncode({
      'apiKey': apiKey.trim(),
      'databaseUrl': databaseUrl.trim(),
      'email': email.trim(),
      'password': password,
      'deviceId': deviceId.trim(),
    });
    final res = await _signedRequest(
      device: device,
      method: 'POST',
      path: '/api/cloud',
      body: body,
    );
    return switch (res) {
      Ok() => const Ok(null),
      Err(:final failure) => Err(failure),
    };
  }

  Future<Result<void>> changePin(
    PairedDevice device, {
    required String newPin,
  }) async {
    if (!isValidPin(newPin)) {
      return const Err(
        AppFailure(
          code: 'INVALID_PIN',
          message: 'New PIN must be 6–8 numeric digits.',
        ),
      );
    }
    final res = await _signedRequest(
      device: device,
      method: 'POST',
      path: '/api/pin',
      body: jsonEncode({'newPin': newPin.trim()}),
    );
    return switch (res) {
      Ok() => const Ok(null),
      Err(:final failure) => Err(failure),
    };
  }

  Future<Result<void>> reboot(PairedDevice device) async {
    final res = await _signedRequest(
      device: device,
      method: 'POST',
      path: '/api/reboot',
      body: jsonEncode({'confirm': 'REBOOT'}),
    );
    return switch (res) {
      Ok() => const Ok(null),
      Err(:final failure) => Err(failure),
    };
  }

  Future<PairedDevice?> loadPairedDevice() async {
    final raw = await _secureStore.read(SecureKeys.pairedDeviceJson);
    if (raw == null || raw.isEmpty) return null;
    try {
      final map = asStringMap(jsonDecode(raw));
      final dev = PairedDevice.fromJson(map);
      if (dev.pairId.isEmpty || dev.sessionKey.isEmpty || dev.ip.isEmpty) {
        return null;
      }
      return dev;
    } catch (_) {
      return null;
    }
  }

  Future<void> savePairedDevice(PairedDevice device) {
    return _secureStore.write(
      SecureKeys.pairedDeviceJson,
      jsonEncode(device.toJson()),
    );
  }

  Future<void> clearPairedDevice() {
    return _secureStore.delete(SecureKeys.pairedDeviceJson);
  }

  Future<Result<_SignedCallResult>> _signedRequest({
    required PairedDevice device,
    required String method,
    required String path,
    required String body,
    bool isRetryAfter409 = false,
  }) {
    // Serialize counter read/increment/send so concurrent calls (e.g. status
    // polling + command tap) never reuse the same X-W2W-Counter value.
    final prev = _requestLock;
    final completer = Completer<void>();
    _requestLock = prev.then((_) => completer.future);
    return prev.then((_) async {
      try {
        return await _signedRequestLocked(
          device: device,
          method: method,
          path: path,
          body: body,
          isRetryAfter409: isRetryAfter409,
        );
      } finally {
        completer.complete();
      }
    });
  }

  Future<Result<_SignedCallResult>> _signedRequestLocked({
    required PairedDevice device,
    required String method,
    required String path,
    required String body,
    bool isRetryAfter409 = false,
  }) async {
    // Always load latest persisted counter so concurrent callers stay monotonic.
    final persisted = await loadPairedDevice();
    final active = (persisted != null && persisted.pairId == device.pairId)
        ? persisted
        : device;
    final nextCounter = active.counter + 1;
    final updated = active.copyWith(counter: nextCounter);
    await savePairedDevice(updated);

    final sig = HmacSigner.signLocalRequest(
      sessionKey: updated.sessionKey,
      method: method,
      path: path,
      counter: nextCounter,
      body: body,
    );

    final headers = <String, String>{
      'X-W2W-Pair': updated.pairId,
      'X-W2W-Counter': '$nextCounter',
      'X-W2W-Sig': sig,
      if (method == 'POST') 'Content-Type': 'application/json',
    };

    try {
      final uri = _uri(updated.ip, path);
      final http.Response response;
      if (method == 'GET') {
        response = await _client.get(uri, headers: headers).timeout(_timeout);
      } else {
        response = await _client
            .post(uri, headers: headers, body: body)
            .timeout(_timeout);
      }
      onBytesReceived?.call(response.bodyBytes.length);

      // DATABASE_SCHEMA §4.2: on 409 REPLAY, resync counter and retry ONCE.
      if (response.statusCode == 409 && !isRetryAfter409) {
        final synced = await getServerCounter(updated);
        if (synced case Ok(:final value)) {
          final resynced = updated.copyWith(counter: value);
          await savePairedDevice(resynced);
          return await _signedRequestLocked(
            device: resynced,
            method: method,
            path: path,
            body: body,
            isRetryAfter409: true,
          );
        }
      }

      if (response.statusCode == 401 || response.statusCode == 403) {
        return Err(
          AppFailure(
            code: 'UNAUTHORIZED',
            message: 'Local pairing unauthorized or revoked. Please re-pair.',
            statusCode: response.statusCode,
          ),
        );
      }

      if (response.statusCode < 200 || response.statusCode >= 300) {
        return Err(
          AppFailure(
            code: 'HTTP_${response.statusCode}',
            message:
                'Local device rejected request (HTTP ${response.statusCode}).',
            statusCode: response.statusCode,
          ),
        );
      }

      return Ok(_SignedCallResult(response: response, device: updated));
    } on TimeoutException {
      return const Err(
        AppFailure(
          code: 'UNREACHABLE',
          message: 'ESP32 local request timed out.',
        ),
      );
    } on SocketException {
      return const Err(
        AppFailure(
          code: 'UNREACHABLE',
          message: 'ESP32 is not reachable on the local network.',
        ),
      );
    } catch (_) {
      return const Err(
        AppFailure(code: 'LOCAL_ERROR', message: 'Local request failed.'),
      );
    }
  }
}

class _SignedCallResult {
  final http.Response response;
  final PairedDevice device;

  const _SignedCallResult({required this.response, required this.device});
}
