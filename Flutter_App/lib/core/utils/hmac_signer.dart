import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';

/// Pure-Dart HMAC-SHA256 implementation for the Local LAN API
/// (DATABASE_SCHEMA §4.1 & §4.2).
///
/// The pairing PIN is NEVER transmitted over the network; both sides derive
/// `proof` and `sessionKey` independently.
class HmacSigner {
  HmacSigner._();

  /// Computes lowercase hex HMAC-SHA256(key, message) using UTF-8 bytes.
  static String hmacSha256Hex(String key, String message) {
    final hmac = Hmac(sha256, utf8.encode(key));
    return hmac.convert(utf8.encode(message)).toString();
  }

  /// `proof = HMAC_SHA256(key = PIN, msg = challenge + ":" + clientNonce)`
  static String derivePairProof({
    required String pin,
    required String challenge,
    required String clientNonce,
  }) {
    return hmacSha256Hex(pin, '$challenge:$clientNonce');
  }

  /// `sessionKey = HMAC_SHA256(key = PIN, msg = challenge + ":" + clientNonce + ":session")`
  static String deriveSessionKey({
    required String pin,
    required String challenge,
    required String clientNonce,
  }) {
    return hmacSha256Hex(pin, '$challenge:$clientNonce:session');
  }

  /// `sig = hex(HMAC_SHA256(sessionKey, METHOD + "\n" + PATH + "\n" + COUNTER + "\n" + BODY))`
  static String signLocalRequest({
    required String sessionKey,
    required String method,
    required String path,
    required int counter,
    required String body,
  }) {
    final canonical = '${method.toUpperCase()}\n$path\n$counter\n$body';
    return hmacSha256Hex(sessionKey, canonical);
  }

  /// Generates [byteLength] cryptographically secure random bytes as lowercase hex.
  static String generateRandomHex({int byteLength = 16, Random? random}) {
    final rng = random ?? Random.secure();
    final buf = StringBuffer();
    for (var i = 0; i < byteLength; i++) {
      buf.write(rng.nextInt(256).toRadixString(16).padLeft(2, '0'));
    }
    return buf.toString();
  }
}
