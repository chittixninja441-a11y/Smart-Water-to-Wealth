import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../../core/config/app_config.dart';
import '../../core/constants/protocol_constants.dart';
import '../../core/utils/result.dart';
import '../../domain/models/auth_session.dart';
import '../storage/secure_kv_store.dart';

/// Firebase Identity Toolkit & Secure Token REST client (cross-platform:
/// Android & Windows use the exact same HTTPS REST implementation).
class FirebaseAuthClient {
  final http.Client _client;
  final SecureKvStore _secureStore;
  final Duration _timeout;

  AuthSession? _session;
  Completer<Result<AuthSession>>? _refreshInFlight;

  FirebaseAuthClient({
    required this._client,
    required this._secureStore,
    this._timeout = const Duration(seconds: 12),
  });

  AuthSession? get currentSession => _session;

  Future<Result<AuthSession>> signInWithPassword({
    required FirebaseConfig config,
    required String email,
    required String password,
  }) async {
    final cfgError = config.validate();
    if (cfgError != null) {
      return Err(AppFailure(code: 'CONFIG_INVALID', message: cfgError));
    }

    final uri = Uri.parse(
      'https://identitytoolkit.googleapis.com/v1/accounts:signInWithPassword'
      '?key=${Uri.encodeQueryComponent(config.apiKey.trim())}',
    );

    try {
      final res = await _client
          .post(
            uri,
            headers: const {'Content-Type': 'application/json'},
            body: jsonEncode({
              'email': email.trim(),
              'password': password,
              'returnSecureToken': true,
            }),
          )
          .timeout(_timeout);

      final body = _decodeJson(res.body);
      if (res.statusCode >= 200 && res.statusCode < 300) {
        final idToken = (body['idToken'] ?? '').toString();
        final refreshToken = (body['refreshToken'] ?? '').toString();
        final uid = (body['localId'] ?? '').toString();
        final resolvedEmail = (body['email'] ?? email.trim()).toString();
        final expiresIn =
            int.tryParse((body['expiresIn'] ?? '3600').toString()) ?? 3600;

        if (idToken.isEmpty || refreshToken.isEmpty || uid.isEmpty) {
          return const Err(
            AppFailure(
              code: 'INVALID_RESPONSE',
              message: 'Incomplete authentication response from Firebase.',
            ),
          );
        }

        final role = await fetchRole(
          config: config,
          uid: uid,
          idToken: idToken,
        );

        final session = AuthSession(
          uid: uid,
          email: resolvedEmail,
          idToken: idToken,
          refreshToken: refreshToken,
          expiresAt: DateTime.now().add(Duration(seconds: expiresIn)),
          role: role,
        );
        _session = session;
        await _persistSession(session);
        return Ok(session);
      }

      final errorObj = body['error'];
      final rawCode = errorObj is Map
          ? (errorObj['message'] ?? '').toString()
          : 'HTTP_${res.statusCode}';
      return Err(
        AppFailure(
          code: rawCode,
          message: friendlyAuthErrorMessage(rawCode),
          statusCode: res.statusCode,
        ),
      );
    } on TimeoutException {
      return Err(
        AppFailure(
          code: 'NETWORK_ERROR',
          message: friendlyAuthErrorMessage('NETWORK_ERROR'),
        ),
      );
    } on SocketException {
      return Err(
        AppFailure(
          code: 'NETWORK_ERROR',
          message: friendlyAuthErrorMessage('NETWORK_ERROR'),
        ),
      );
    } on http.ClientException {
      return Err(
        AppFailure(
          code: 'NETWORK_ERROR',
          message: friendlyAuthErrorMessage('NETWORK_ERROR'),
        ),
      );
    } catch (e) {
      return Err(
        AppFailure(
          code: 'UNKNOWN',
          message: 'Sign-in failed. Please verify configuration and try again.',
        ),
      );
    }
  }

  Future<Result<void>> sendPasswordResetEmail({
    required FirebaseConfig config,
    required String email,
  }) async {
    if (config.apiKey.trim().isEmpty) {
      return const Err(
        AppFailure(
          code: 'CONFIG_INVALID',
          message: 'Firebase Web API Key is not configured.',
        ),
      );
    }
    final uri = Uri.parse(
      'https://identitytoolkit.googleapis.com/v1/accounts:sendOobCode'
      '?key=${Uri.encodeQueryComponent(config.apiKey.trim())}',
    );
    try {
      final res = await _client
          .post(
            uri,
            headers: const {'Content-Type': 'application/json'},
            body: jsonEncode({
              'requestType': 'PASSWORD_RESET',
              'email': email.trim(),
            }),
          )
          .timeout(_timeout);
      if (res.statusCode >= 200 && res.statusCode < 300) {
        return const Ok(null);
      }
      final body = _decodeJson(res.body);
      final rawCode = body['error'] is Map
          ? (body['error']['message'] ?? '').toString()
          : 'HTTP_${res.statusCode}';
      return Err(
        AppFailure(
          code: rawCode,
          message: friendlyAuthErrorMessage(rawCode),
          statusCode: res.statusCode,
        ),
      );
    } catch (_) {
      return Err(
        AppFailure(
          code: 'NETWORK_ERROR',
          message: friendlyAuthErrorMessage('NETWORK_ERROR'),
        ),
      );
    }
  }

  /// Restores a previously persisted session via refresh token (if present).
  Future<Result<AuthSession?>> restoreSession(FirebaseConfig config) async {
    final refreshToken = await _secureStore.read(SecureKeys.authRefreshToken);
    if (refreshToken == null || refreshToken.isEmpty) {
      return const Ok(null);
    }
    if (config.validate() != null) {
      return const Ok(null);
    }
    final refreshed = await refreshSession(
      config: config,
      refreshToken: refreshToken,
    );
    return switch (refreshed) {
      Ok(:final value) => Ok(value),
      Err(:final failure) => Err(failure),
    };
  }

  /// Ensures a non-expired idToken; refreshes automatically before expiry.
  Future<Result<AuthSession>> ensureValidSession(
    FirebaseConfig config, {
    bool forceRefresh = false,
  }) async {
    final existing = _session;
    if (existing == null) {
      final rt = await _secureStore.read(SecureKeys.authRefreshToken);
      if (rt == null || rt.isEmpty) {
        return const Err(
          AppFailure(code: 'SIGNED_OUT', message: 'Not signed in.'),
        );
      }
      return refreshSession(config: config, refreshToken: rt);
    }
    if (!forceRefresh && !existing.isExpired()) {
      return Ok(existing);
    }
    return refreshSession(config: config, refreshToken: existing.refreshToken);
  }

  /// Refreshes ID token via `securetoken.googleapis.com/v1/token` with
  /// single-flight deduplication and retry/backoff for transient errors.
  Future<Result<AuthSession>> refreshSession({
    required FirebaseConfig config,
    required String refreshToken,
    int maxAttempts = 3,
  }) async {
    if (_refreshInFlight != null) {
      return _refreshInFlight!.future;
    }

    final completer = Completer<Result<AuthSession>>();
    _refreshInFlight = completer;

    try {
      final result = await _performRefreshWithBackoff(
        config: config,
        refreshToken: refreshToken,
        maxAttempts: maxAttempts,
      );
      completer.complete(result);
      return result;
    } finally {
      _refreshInFlight = null;
    }
  }

  Future<Result<AuthSession>> _performRefreshWithBackoff({
    required FirebaseConfig config,
    required String refreshToken,
    required int maxAttempts,
  }) async {
    final uri = Uri.parse(
      'https://securetoken.googleapis.com/v1/token'
      '?key=${Uri.encodeQueryComponent(config.apiKey.trim())}',
    );
    final savedEmail =
        _session?.email ?? await _secureStore.read(SecureKeys.authEmail) ?? '';

    var delay = const Duration(milliseconds: 500);
    for (var attempt = 1; attempt <= maxAttempts; attempt++) {
      try {
        final res = await _client
            .post(
              uri,
              headers: const {
                'Content-Type': 'application/x-www-form-urlencoded',
              },
              body:
                  'grant_type=refresh_token&refresh_token=${Uri.encodeQueryComponent(refreshToken)}',
            )
            .timeout(_timeout);

        final body = _decodeJson(res.body);
        if (res.statusCode >= 200 && res.statusCode < 300) {
          final idToken = (body['id_token'] ?? '').toString();
          final newRefresh = (body['refresh_token'] ?? refreshToken).toString();
          final uid = (body['user_id'] ?? _session?.uid ?? '').toString();
          final expiresIn =
              int.tryParse((body['expires_in'] ?? '3600').toString()) ?? 3600;

          if (idToken.isEmpty || uid.isEmpty) {
            return const Err(
              AppFailure(
                code: 'INVALID_RESPONSE',
                message: 'Token refresh returned incomplete credentials.',
              ),
            );
          }

          final fetchedRole = await _fetchRoleOrNull(
            config: config,
            uid: uid,
            idToken: idToken,
          );
          final role = fetchedRole ?? _session?.role ?? UserRole.viewer;
          final session = AuthSession(
            uid: uid,
            email: savedEmail,
            idToken: idToken,
            refreshToken: newRefresh,
            expiresAt: DateTime.now().add(Duration(seconds: expiresIn)),
            role: role,
          );
          _session = session;
          await _persistSession(session);
          return Ok(session);
        }

        final errObj = body['error'];
        final rawCode = errObj is Map
            ? (errObj['message'] ?? '').toString()
            : 'HTTP_${res.statusCode}';

        // Permanent auth errors should not be retried — purge stale stored
        // tokens so a fresh login cleanly replaces them.
        if (res.statusCode >= 400 && res.statusCode < 500) {
          final upper = rawCode.toUpperCase();
          if (upper.contains('INVALID_REFRESH_TOKEN') ||
              upper.contains('TOKEN_EXPIRED') ||
              upper.contains('USER_DISABLED') ||
              upper.contains('USER_NOT_FOUND') ||
              upper.contains('INVALID_GRANT')) {
            await signOut();
          }
          return Err(
            AppFailure(
              code: rawCode,
              message: friendlyAuthErrorMessage(rawCode),
              statusCode: res.statusCode,
            ),
          );
        }
      } catch (_) {
        if (attempt == maxAttempts) {
          return Err(
            AppFailure(
              code: 'NETWORK_ERROR',
              message: friendlyAuthErrorMessage('NETWORK_ERROR'),
            ),
          );
        }
      }

      if (attempt < maxAttempts) {
        await Future<void>.delayed(delay);
        delay *= 2;
      }
    }

    return Err(
      AppFailure(
        code: 'NETWORK_ERROR',
        message: friendlyAuthErrorMessage('NETWORK_ERROR'),
      ),
    );
  }

  /// Reads `/roles/{uid}.json`; defaults to [UserRole.viewer] if missing or forbidden
  /// so unauthorized users safely get read-only UI.
  Future<UserRole> fetchRole({
    required FirebaseConfig config,
    required String uid,
    required String idToken,
  }) async {
    return await _fetchRoleOrNull(
          config: config,
          uid: uid,
          idToken: idToken,
        ) ??
        UserRole.viewer;
  }

  /// Returns `null` on transient network/5xx errors so callers can preserve
  /// an existing session's role rather than silently downgrading to viewer.
  Future<UserRole?> _fetchRoleOrNull({
    required FirebaseConfig config,
    required String uid,
    required String idToken,
  }) async {
    final dbUrl = config.normalizedDatabaseUrl;
    if (dbUrl.isEmpty || uid.isEmpty) return UserRole.viewer;
    final uri = Uri.parse(
      '$dbUrl/roles/$uid.json?auth=${Uri.encodeQueryComponent(idToken)}',
    );
    try {
      final res = await _client.get(uri).timeout(_timeout);
      if (res.statusCode >= 200 && res.statusCode < 300) {
        final decoded = jsonDecode(res.body);
        if (decoded is String) {
          return UserRole.fromWire(decoded);
        }
        // Explicit null/non-string means no role assigned -> viewer.
        return UserRole.viewer;
      }
      if (res.statusCode == 403 || res.statusCode == 404) {
        return UserRole.viewer;
      }
      // Transient 401/408/429/5xx -> preserve existing role on refresh.
      return null;
    } catch (_) {
      return null;
    }
  }

  Future<void> signOut() async {
    _session = null;
    await _secureStore.delete(SecureKeys.authRefreshToken);
    await _secureStore.delete(SecureKeys.authEmail);
    await _secureStore.delete(SecureKeys.authUid);
  }

  Future<void> _persistSession(AuthSession session) async {
    await _secureStore.write(SecureKeys.authRefreshToken, session.refreshToken);
    await _secureStore.write(SecureKeys.authEmail, session.email);
    await _secureStore.write(SecureKeys.authUid, session.uid);
  }

  Map<String, dynamic> _decodeJson(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) return decoded;
    } catch (_) {}
    return const {};
  }
}
