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
  Future<void> _counterLock = Future<void>.value();
  final Map<String, int> _lastIssuedCounters = {};
  final List<_PrioritySignedTask> _pendingQueue = [];
  int _taskSeq = 0;
  int _inFlightCommands = 0;
  int _inFlightPolls = 0;
  bool _drainingQueue = false;

  LocalLanClient({
    required this._client,
    required this._secureStore,
    this._timeout = AppConfig.localRequestTimeout,
    this.onBytesReceived,
  });

  Uri _uri(String ip, String path, {Map<String, String>? query}) {
    var cleanHost = ip
        .trim()
        .replaceFirst(RegExp(r'^https?://'), '')
        .split('/')
        .first;
    var port = AppConfig.defaultLocalPort;
    if (':'.allMatches(cleanHost).length == 1) {
      final parts = cleanHost.split(':');
      final parsedPort = int.tryParse(parts[1]);
      cleanHost = parts[0].trim();
      if (parsedPort != null && parsedPort >= 1 && parsedPort <= 65535) {
        port = parsedPort;
      }
    }
    final cleanPath = path.startsWith('/') ? path : '/$path';
    return Uri(
      scheme: 'http',
      host: cleanHost,
      port: port,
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
      _lastIssuedCounters[paired.pairId] = paired.counter;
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
      priority: _RequestPriority.poll,
    );
    return switch (res) {
      Ok(:final value) => _tryDecodeJsonMap(value.response.body),
      Err(:final failure) => Err(failure),
    };
  }

  Result<Map<String, dynamic>> _tryDecodeJsonMap(String raw) {
    try {
      return Ok(asStringMap(jsonDecode(raw)));
    } catch (_) {
      return const Err(
        AppFailure(
          code: 'INVALID_RESPONSE',
          message: 'Device returned malformed JSON.',
        ),
      );
    }
  }

  Future<Result<CommandAck>> sendCommand(
    PairedDevice device,
    DeviceCommand command,
  ) async {
    final body = jsonEncode(command.toLocalJson());
    final isEmergency =
        command.action == 'EMERGENCY_STOP' || command.priority >= 10;
    final res = await _signedRequest(
      device: device,
      method: 'POST',
      path: '/api/command',
      body: body,
      priority: isEmergency
          ? _RequestPriority.emergency
          : _RequestPriority.command,
    );
    return switch (res) {
      Ok(:final value) => switch (_tryDecodeJsonMap(value.response.body)) {
        Ok(:final value) => Ok(
          CommandAck.fromJson(value, fallbackCommandId: command.commandId),
        ),
        Err(:final failure) => Err(failure),
      },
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
    _lastIssuedCounters.clear();
    return _secureStore.delete(SecureKeys.pairedDeviceJson);
  }

  Future<T> _withCounterLock<T>(Future<T> Function() fn) {
    final prev = _counterLock;
    final completer = Completer<void>();
    _counterLock = prev.then((_) => completer.future);
    return prev.then((_) async {
      try {
        return await fn();
      } finally {
        completer.complete();
      }
    });
  }

  Future<(PairedDevice, int)> _allocateNextCounter(PairedDevice device) {
    return _withCounterLock(() async {
      final persisted = await loadPairedDevice();
      final active = (persisted != null && persisted.pairId == device.pairId)
          ? persisted
          : device;
      final cached = _lastIssuedCounters[active.pairId] ?? 0;
      final base = active.counter > cached ? active.counter : cached;
      final nextCounter = base + 1;
      _lastIssuedCounters[active.pairId] = nextCounter;
      final updated = active.copyWith(counter: nextCounter);
      await savePairedDevice(updated);
      return (updated, nextCounter);
    });
  }

  Future<Result<_SignedCallResult>> _signedRequest({
    required PairedDevice device,
    required String method,
    required String path,
    required String body,
    int priority = _RequestPriority.command,
    bool isRetryAfter409 = false,
  }) {
    final completer = Completer<Result<_SignedCallResult>>();
    final task = _PrioritySignedTask(
      seq: ++_taskSeq,
      priority: priority,
      run: () => _executeSignedRequest(
        device: device,
        method: method,
        path: path,
        body: body,
        priority: priority,
        isRetryAfter409: isRetryAfter409,
      ),
      completer: completer,
    );
    _pendingQueue.add(task);
    _pendingQueue.sort((a, b) {
      final p = b.priority.compareTo(a.priority);
      return p != 0 ? p : a.seq.compareTo(b.seq);
    });
    _pumpQueue();
    return completer.future;
  }

  void _pumpQueue() {
    if (_drainingQueue) return;
    _drainingQueue = true;
    try {
      while (_pendingQueue.isNotEmpty) {
        final next = _pendingQueue.first;
        // Emergency commands dispatch immediately even if a poll or normal
        // command is currently in flight. Normal commands dispatch immediately
        // if only status polls are in flight (never wait behind slow polls).
        // Status polls wait until nothing else is in flight.
        final canStart = switch (next.priority) {
          _RequestPriority.emergency => true,
          _RequestPriority.command => _inFlightCommands == 0,
          _ => _inFlightCommands == 0 && _inFlightPolls == 0,
        };
        if (!canStart) break;

        _pendingQueue.removeAt(0);
        if (next.priority == _RequestPriority.poll) {
          _inFlightPolls++;
        } else {
          _inFlightCommands++;
        }
        unawaited(
          next
              .run()
              .then((res) {
                if (!next.completer.isCompleted) next.completer.complete(res);
              })
              .catchError((Object e, StackTrace st) {
                if (!next.completer.isCompleted) {
                  next.completer.completeError(e, st);
                }
              })
              .whenComplete(() {
                if (next.priority == _RequestPriority.poll) {
                  _inFlightPolls--;
                } else {
                  _inFlightCommands--;
                }
                _pumpQueue();
              }),
        );
      }
    } finally {
      _drainingQueue = false;
    }
  }

  Future<Result<_SignedCallResult>> _executeSignedRequest({
    required PairedDevice device,
    required String method,
    required String path,
    required String body,
    required int priority,
    bool isRetryAfter409 = false,
  }) async {
    // Allocate a strictly increasing HMAC counter under the fast counter lock
    // (does NOT hold the lock across the HTTP round-trip).
    final (updated, nextCounter) = await _allocateNextCounter(device);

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

      // DATABASE_SCHEMA §4.2: on 409 REPLAY, handle preemption cleanly.
      if (response.statusCode == 409) {
        final latestIssued = _lastIssuedCounters[updated.pairId] ?? nextCounter;
        if (latestIssued > nextCounter) {
          // A higher-priority command jumped ahead and reached the ESP32 first.
          if (priority == _RequestPriority.poll) {
            return const Err(
              AppFailure(
                code: 'STALE_POLL',
                message: 'Status poll superseded by newer command.',
                statusCode: 409,
              ),
            );
          }
          if (!isRetryAfter409) {
            return await _executeSignedRequest(
              device: updated,
              method: method,
              path: path,
              body: body,
              priority: priority,
              isRetryAfter409: true,
            );
          }
        }
        if (!isRetryAfter409) {
          final synced = await getServerCounter(updated);
          if (synced case Ok(:final value)) {
            final resynced = await _withCounterLock(() async {
              final cur = _lastIssuedCounters[updated.pairId] ?? 0;
              final targetCounter = cur > value ? cur : value;
              _lastIssuedCounters[updated.pairId] = targetCounter;
              final saved = updated.copyWith(counter: targetCounter);
              await savePairedDevice(saved);
              return saved;
            });
            return await _executeSignedRequest(
              device: resynced,
              method: method,
              path: path,
              body: body,
              priority: priority,
              isRetryAfter409: true,
            );
          }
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

abstract final class _RequestPriority {
  static const int poll = 0;
  static const int command = 1;
  static const int emergency = 2;
}

class _PrioritySignedTask {
  final int seq;
  final int priority;
  final Future<Result<_SignedCallResult>> Function() run;
  final Completer<Result<_SignedCallResult>> completer;

  const _PrioritySignedTask({
    required this.seq,
    required this.priority,
    required this.run,
    required this.completer,
  });
}

class _SignedCallResult {
  final http.Response response;
  final PairedDevice device;

  const _SignedCallResult({required this.response, required this.device});
}
