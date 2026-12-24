import '../../core/constants/protocol_constants.dart';

class AuthSession {
  final String uid;
  final String email;
  final String idToken;
  final String refreshToken;
  final DateTime expiresAt;
  final UserRole role;

  const AuthSession({
    required this.uid,
    required this.email,
    required this.idToken,
    required this.refreshToken,
    required this.expiresAt,
    this.role = UserRole.unknown,
  });

  bool isExpired({Duration margin = const Duration(seconds: 60)}) {
    return DateTime.now().isAfter(expiresAt.subtract(margin));
  }

  AuthSession copyWith({
    String? idToken,
    String? refreshToken,
    DateTime? expiresAt,
    UserRole? role,
  }) {
    return AuthSession(
      uid: uid,
      email: email,
      idToken: idToken ?? this.idToken,
      refreshToken: refreshToken ?? this.refreshToken,
      expiresAt: expiresAt ?? this.expiresAt,
      role: role ?? this.role,
    );
  }
}
