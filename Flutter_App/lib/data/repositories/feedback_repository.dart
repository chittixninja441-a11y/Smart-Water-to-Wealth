import '../../core/config/app_config.dart';
import '../../core/utils/result.dart';
import '../../domain/models/feedback_entry.dart';
import '../firebase/firebase_auth_client.dart';
import '../firebase/rtdb_client.dart';

/// Reads & moderates exhibition QR feedback under `/feedback` on Firebase RTDB.
class FeedbackRepository {
  final FirebaseConfig config;
  final FirebaseAuthClient authClient;
  final RtdbClient rtdbClient;

  const FeedbackRepository({
    required this.config,
    required this.authClient,
    required this.rtdbClient,
  });

  Future<Result<List<FeedbackEntry>>> fetchAll() async {
    final sessionRes = await authClient.ensureValidSession(config);
    switch (sessionRes) {
      case Err(:final failure):
        return Err(failure);
      case Ok(:final value):
        final res = await rtdbClient.getJson(
          config: config,
          path: 'feedback',
          idToken: value.idToken,
        );
        return switch (res) {
          Ok(:final value) => Ok(FeedbackEntry.listFromRtdb(value)),
          Err(:final failure) => Err(failure),
        };
    }
  }

  Future<Result<void>> deleteEntry(String entryId) async {
    final sessionRes = await authClient.ensureValidSession(config);
    switch (sessionRes) {
      case Err(:final failure):
        return Err(failure);
      case Ok(:final value):
        return rtdbClient.deleteJson(
          config: config,
          path: 'feedback/$entryId',
          idToken: value.idToken,
        );
    }
  }
}
