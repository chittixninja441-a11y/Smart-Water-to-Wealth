import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:http/http.dart' as http;

import '../../core/config/app_config.dart';
import '../../core/utils/result.dart';
import 'sse_parser.dart';

/// Firebase Realtime Database REST + SSE streaming client.
class RtdbClient {
  final http.Client _client;
  final void Function(int bytes)? onBytesReceived;
  final Duration _timeout;

  RtdbClient({
    required this._client,
    this.onBytesReceived,
    this._timeout = const Duration(seconds: 12),
  });

  Uri buildUri(
    FirebaseConfig config,
    String path, {
    required String idToken,
    Map<String, String>? extraQuery,
  }) {
    final cleanPath = path.startsWith('/') ? path.substring(1) : path;
    final qp = <String, String>{'auth': idToken, ...?extraQuery};
    final base = Uri.parse('${config.normalizedDatabaseUrl}/$cleanPath.json');
    return base.replace(queryParameters: qp);
  }

  Future<Result<dynamic>> getJson({
    required FirebaseConfig config,
    required String path,
    required String idToken,
    Map<String, String>? query,
  }) async {
    final uri = buildUri(config, path, idToken: idToken, extraQuery: query);
    try {
      final res = await _client.get(uri).timeout(_timeout);
      onBytesReceived?.call(res.bodyBytes.length);
      if (res.statusCode == 401 || res.statusCode == 403) {
        return Err(
          AppFailure(
            code: 'AUTH_ERROR',
            message: 'Database access denied (${res.statusCode}).',
            statusCode: res.statusCode,
          ),
        );
      }
      if (res.statusCode < 200 || res.statusCode >= 300) {
        return Err(
          AppFailure(
            code: 'HTTP_${res.statusCode}',
            message: 'Database read failed (${res.statusCode}).',
            statusCode: res.statusCode,
          ),
        );
      }
      return Ok(jsonDecode(res.body));
    } catch (e) {
      return const Err(
        AppFailure(
          code: 'NETWORK_ERROR',
          message: 'Failed to reach Firebase RTDB.',
        ),
      );
    }
  }

  Future<Result<void>> putJson({
    required FirebaseConfig config,
    required String path,
    required String idToken,
    required Object? body,
  }) async {
    final uri = buildUri(config, path, idToken: idToken);
    try {
      final res = await _client
          .put(
            uri,
            headers: const {'Content-Type': 'application/json'},
            body: jsonEncode(body),
          )
          .timeout(_timeout);
      onBytesReceived?.call(res.bodyBytes.length);
      if (res.statusCode == 401 || res.statusCode == 403) {
        return Err(
          AppFailure(
            code: 'AUTH_ERROR',
            message:
                'Write denied by Firebase security rules (${res.statusCode}).',
            statusCode: res.statusCode,
          ),
        );
      }
      if (res.statusCode < 200 || res.statusCode >= 300) {
        return Err(
          AppFailure(
            code: 'HTTP_${res.statusCode}',
            message: 'Database write failed (${res.statusCode}).',
            statusCode: res.statusCode,
          ),
        );
      }
      return const Ok(null);
    } catch (_) {
      return const Err(
        AppFailure(
          code: 'NETWORK_ERROR',
          message: 'Failed to send command to Firebase.',
        ),
      );
    }
  }

  Future<Result<void>> patchJson({
    required FirebaseConfig config,
    required String path,
    required String idToken,
    required Map<String, dynamic> body,
  }) async {
    final uri = buildUri(config, path, idToken: idToken);
    try {
      final res = await _client
          .patch(
            uri,
            headers: const {'Content-Type': 'application/json'},
            body: jsonEncode(body),
          )
          .timeout(_timeout);
      onBytesReceived?.call(res.bodyBytes.length);
      if (res.statusCode >= 200 && res.statusCode < 300) {
        return const Ok(null);
      }
      if (res.statusCode == 401 || res.statusCode == 403) {
        return Err(
          AppFailure(
            code: 'AUTH_ERROR',
            message:
                'Write denied by Firebase security rules (${res.statusCode}).',
            statusCode: res.statusCode,
          ),
        );
      }
      return Err(
        AppFailure(
          code: 'HTTP_${res.statusCode}',
          message: 'Database patch failed (${res.statusCode}).',
          statusCode: res.statusCode,
        ),
      );
    } catch (_) {
      return const Err(
        AppFailure(
          code: 'NETWORK_ERROR',
          message: 'Network error during patch.',
        ),
      );
    }
  }

  Future<Result<void>> deleteJson({
    required FirebaseConfig config,
    required String path,
    required String idToken,
  }) async {
    final uri = buildUri(config, path, idToken: idToken);
    try {
      final res = await _client.delete(uri).timeout(_timeout);
      onBytesReceived?.call(res.bodyBytes.length);
      if (res.statusCode >= 200 && res.statusCode < 300) {
        return const Ok(null);
      }
      if (res.statusCode == 401 || res.statusCode == 403) {
        return Err(
          AppFailure(
            code: 'AUTH_ERROR',
            message:
                'Delete denied by Firebase security rules (${res.statusCode}).',
            statusCode: res.statusCode,
          ),
        );
      }
      return Err(
        AppFailure(
          code: 'HTTP_${res.statusCode}',
          message: 'Database delete failed (${res.statusCode}).',
          statusCode: res.statusCode,
        ),
      );
    } catch (_) {
      return const Err(
        AppFailure(
          code: 'NETWORK_ERROR',
          message: 'Network error during delete.',
        ),
      );
    }
  }

  /// Opens an auto-reconnecting SSE subscription on [path].
  /// Caller cancels by calling the returned [SseSubscription.cancel].
  SseSubscription subscribe({
    required FirebaseConfig config,
    required String path,
    required Future<String?> Function({bool forceRefresh}) getToken,
    required void Function(SseEvent event) onEvent,
    void Function(bool reconnecting, String? error)? onConnectionState,
    Duration idleTimeout = const Duration(seconds: 60),
  }) {
    final handle = SseSubscription();
    unawaited(
      _runStreamLoop(
        handle: handle,
        config: config,
        path: path,
        getToken: getToken,
        onEvent: onEvent,
        onConnectionState: onConnectionState,
        idleTimeout: idleTimeout,
      ),
    );
    return handle;
  }

  Future<void> _runStreamLoop({
    required SseSubscription handle,
    required FirebaseConfig config,
    required String path,
    required Future<String?> Function({bool forceRefresh}) getToken,
    required void Function(SseEvent event) onEvent,
    void Function(bool reconnecting, String? error)? onConnectionState,
    required Duration idleTimeout,
  }) async {
    var backoffS = AppConfig.reconnectInitialBackoffS;
    var forceRefreshNext = false;

    while (!handle.isCancelled) {
      final token = await getToken(forceRefresh: forceRefreshNext);
      forceRefreshNext = false;
      if (handle.isCancelled) break;

      if (token == null || token.isEmpty) {
        onConnectionState?.call(false, 'Authentication required.');
        await handle.sleep(Duration(seconds: backoffS));
        backoffS = math.min(backoffS * 2, AppConfig.reconnectMaxBackoffS);
        continue;
      }

      final uri = buildUri(config, path, idToken: token);
      final req = http.Request('GET', uri)
        ..headers['Accept'] = 'text/event-stream'
        ..headers['Cache-Control'] = 'no-cache';

      final streamClient = http.Client();
      var clientClosed = false;
      void closeClient() {
        if (clientClosed) return;
        clientClosed = true;
        handle.detachClient(streamClient);
        streamClient.close();
      }

      handle.attachClient(streamClient);

      try {
        final response = await streamClient.send(req).timeout(_timeout);
        if (handle.isCancelled) break;

        if (response.statusCode == 401 || response.statusCode == 403) {
          closeClient();
          onConnectionState?.call(
            true,
            'Token rejected (${response.statusCode})',
          );
          forceRefreshNext = true;
          await handle.sleep(Duration(seconds: backoffS));
          backoffS = math.min(backoffS * 2, AppConfig.reconnectMaxBackoffS);
          continue;
        }

        if (response.statusCode < 200 || response.statusCode >= 300) {
          closeClient();
          onConnectionState?.call(true, 'Stream HTTP ${response.statusCode}');
          await handle.sleep(Duration(seconds: backoffS));
          backoffS = math.min(backoffS * 2, AppConfig.reconnectMaxBackoffS);
          continue;
        }

        backoffS = AppConfig.reconnectInitialBackoffS;
        onConnectionState?.call(false, null);

        final parser = SseParser();
        final decodedStream = response.stream
            .map((bytes) {
              onBytesReceived?.call(bytes.length);
              return bytes;
            })
            .transform(const Utf8Decoder(allowMalformed: true))
            .timeout(idleTimeout);

        await for (final chunk in decodedStream) {
          if (handle.isCancelled) break;
          final events = parser.addChunk(chunk);
          for (final event in events) {
            if (event.isAuthRevoked) {
              forceRefreshNext = true;
              break;
            }
            if (event.isCancel) {
              onConnectionState?.call(
                false,
                'Stream cancelled by server rules.',
              );
              return;
            }
            onEvent(event);
          }
          if (forceRefreshNext) break;
        }
        if (!handle.isCancelled && !forceRefreshNext) {
          for (final event in parser.close()) {
            if (event.isAuthRevoked) {
              forceRefreshNext = true;
              break;
            }
            if (event.isCancel) {
              onConnectionState?.call(
                false,
                'Stream cancelled by server rules.',
              );
              return;
            }
            onEvent(event);
          }
        }
        if (handle.isCancelled) break;
      } catch (_) {
        if (handle.isCancelled) break;
        onConnectionState?.call(true, 'Stream disconnected — reconnecting');
      } finally {
        closeClient();
      }

      if (!handle.isCancelled) {
        await handle.sleep(Duration(seconds: backoffS));
        backoffS = math.min(backoffS * 2, AppConfig.reconnectMaxBackoffS);
      }
    }
  }
}

class SseSubscription {
  bool _cancelled = false;
  http.Client? _activeClient;
  Completer<void>? _sleepCompleter;

  bool get isCancelled => _cancelled;

  void attachClient(http.Client client) {
    _activeClient = client;
  }

  void detachClient(http.Client client) {
    if (identical(_activeClient, client)) _activeClient = null;
  }

  Future<void> sleep(Duration duration) async {
    if (_cancelled) return;
    final completer = Completer<void>();
    _sleepCompleter = completer;
    final timer = Timer(duration, () {
      if (!completer.isCompleted) completer.complete();
    });
    await completer.future;
    timer.cancel();
    if (identical(_sleepCompleter, completer)) _sleepCompleter = null;
  }

  void cancel() {
    _cancelled = true;
    _activeClient?.close();
    _activeClient = null;
    if (_sleepCompleter != null && !_sleepCompleter!.isCompleted) {
      _sleepCompleter!.complete();
    }
  }
}
