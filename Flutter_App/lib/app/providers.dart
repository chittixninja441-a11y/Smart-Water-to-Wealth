import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../core/config/app_config.dart';
import '../core/constants/protocol_constants.dart';
import '../core/utils/result.dart';
import '../data/firebase/firebase_auth_client.dart';
import '../data/firebase/rtdb_client.dart';
import '../data/local/local_lan_client.dart';
import '../data/local/udp_discovery_service.dart';
import '../data/repositories/cloud_device_repository.dart';
import '../data/repositories/device_repository.dart';
import '../data/repositories/feedback_repository.dart';
import '../data/repositories/hybrid_device_repository.dart';
import '../data/repositories/local_device_repository.dart';
import '../data/services/update_service.dart';
import '../data/storage/preferences_store.dart';
import '../data/storage/secure_kv_store.dart';
import '../domain/models/auth_session.dart';
import '../domain/models/command_ack.dart';
import '../domain/models/connection_status.dart';
import '../domain/models/device_snapshot.dart';
import '../domain/models/display_state.dart';
import '../domain/models/feedback_entry.dart';
import '../domain/models/paired_device.dart';

// ---------------------------------------------------------------------------
// Core infrastructure providers (overridable in tests)
// ---------------------------------------------------------------------------

final secureKvStoreProvider = Provider<SecureKvStore>((ref) {
  return FlutterSecureKvStore();
});

final preferencesStoreProvider = Provider<PreferencesStore>((ref) {
  throw UnimplementedError(
    'preferencesStoreProvider must be overridden in main()',
  );
});

final httpClientProvider = Provider<http.Client>((ref) {
  final client = http.Client();
  ref.onDispose(client.close);
  return client;
});

final udpDiscoveryServiceProvider = Provider<UdpDiscoveryService>((ref) {
  return const UdpDiscoveryService();
});

final appVersionProvider = FutureProvider<String>((ref) async {
  try {
    final info = await PackageInfo.fromPlatform();
    if (info.version.trim().isNotEmpty) {
      return info.version.trim();
    }
  } catch (_) {}
  return AppConfig.appVersionFallback;
});

// ---------------------------------------------------------------------------
// App Preferences
// ---------------------------------------------------------------------------

class AppPreferencesNotifier extends Notifier<AppPreferences> {
  PreferencesStore get _store => ref.read(preferencesStoreProvider);

  @override
  AppPreferences build() {
    return _store.load();
  }

  Future<void> setThemeMode(ThemeMode mode) async {
    await _store.saveThemeMode(mode);
    state = state.copyWith(themeMode: mode);
  }

  Future<void> setConnectionMode(ConnectionMode mode) async {
    await _store.saveConnectionMode(mode);
    state = state.copyWith(connectionMode: mode);
  }

  Future<void> setFirebaseConfig(FirebaseConfig config) async {
    await _store.saveFirebaseConfig(config);
    state = state.copyWith(firebaseConfig: config);
  }

  Future<void> setTeamMembers(List<String> members) async {
    await _store.saveTeamMembers(members);
    state = state.copyWith(teamMembers: List.unmodifiable(members));
  }

  Future<void> setUpdateCheckEnabled(bool enabled) async {
    await _store.saveUpdateCheckEnabled(enabled);
    state = state.copyWith(updateCheckEnabled: enabled);
  }

  Future<void> setLastManualIp(String ip) async {
    await _store.saveLastManualIp(ip);
    state = state.copyWith(lastManualIp: ip.trim());
  }

  void addBandwidthBytes(int delta) {
    if (delta <= 0) return;
    unawaited(_store.addBandwidthBytes(delta));
    state = state.copyWith(
      bandwidthTotalBytes: state.bandwidthTotalBytes + delta,
    );
  }

  Future<void> setOledModeEnabled(DisplayMode mode, bool enabled) async {
    final next = {...state.disabledOledModes};
    if (enabled) {
      next.remove(mode.wireValue);
    } else {
      next.add(mode.wireValue);
    }
    final frozen = Set<String>.unmodifiable(next);
    await _store.saveDisabledOledModes(frozen);
    state = state.copyWith(disabledOledModes: frozen);
  }
}

final appPreferencesProvider =
    NotifierProvider<AppPreferencesNotifier, AppPreferences>(
      AppPreferencesNotifier.new,
    );

/// Tracks bytes downloaded in the current app session.
class SessionBandwidthNotifier extends Notifier<int> {
  @override
  int build() => 0;

  void addBytes(int delta) {
    if (delta <= 0) return;
    state += delta;
  }
}

final sessionBandwidthProvider =
    NotifierProvider<SessionBandwidthNotifier, int>(
      SessionBandwidthNotifier.new,
    );

// ---------------------------------------------------------------------------
// Auth & Local-Only Session State
// ---------------------------------------------------------------------------

class AuthState {
  final AuthSession? session;
  final bool isLoading;
  final bool isInitialized;
  final bool localModeBypass; // Entered Local Wi-Fi Mode without cloud login
  final String? errorMessage;

  const AuthState({
    this.session,
    this.isLoading = false,
    this.isInitialized = false,
    this.localModeBypass = false,
    this.errorMessage,
  });

  bool get isAuthenticated => session != null;
  bool get canEnterApp => isAuthenticated || localModeBypass;

  UserRole get effectiveRole {
    if (session != null) return session!.role;
    if (localModeBypass) return UserRole.localPaired;
    return UserRole.unknown;
  }

  AuthState copyWith({
    AuthSession? session,
    bool clearSession = false,
    bool? isLoading,
    bool? isInitialized,
    bool? localModeBypass,
    String? errorMessage,
    bool clearError = false,
  }) {
    return AuthState(
      session: clearSession ? null : (session ?? this.session),
      isLoading: isLoading ?? this.isLoading,
      isInitialized: isInitialized ?? this.isInitialized,
      localModeBypass: localModeBypass ?? this.localModeBypass,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
    );
  }
}

final firebaseAuthClientProvider = Provider<FirebaseAuthClient>((ref) {
  return FirebaseAuthClient(
    client: ref.watch(httpClientProvider),
    secureStore: ref.watch(secureKvStoreProvider),
  );
});

class AuthController extends Notifier<AuthState> {
  int _authGen = 0;

  @override
  AuthState build() {
    Future.microtask(_restore);
    return const AuthState();
  }

  Future<void> _restore() async {
    final gen = _authGen;
    final config = ref.read(appPreferencesProvider).firebaseConfig;
    if (!config.isConfigured) {
      if (!ref.mounted || gen != _authGen) return;
      state = state.copyWith(isInitialized: true);
      return;
    }
    state = state.copyWith(isLoading: true, clearError: true);
    final res = await ref
        .read(firebaseAuthClientProvider)
        .restoreSession(config);
    if (!ref.mounted || gen != _authGen) return;
    switch (res) {
      case Ok(:final value):
        state = state.copyWith(
          session: value,
          isLoading: false,
          isInitialized: true,
        );
      case Err():
        // Stay on login screen silently when stored refresh token is stale.
        state = state.copyWith(
          clearSession: true,
          isLoading: false,
          isInitialized: true,
        );
    }
  }

  Future<bool> signIn(String email, String password) async {
    final gen = ++_authGen;
    state = state.copyWith(isLoading: true, clearError: true);
    final config = ref.read(appPreferencesProvider).firebaseConfig;
    final res = await ref
        .read(firebaseAuthClientProvider)
        .signInWithPassword(config: config, email: email, password: password);
    if (!ref.mounted || gen != _authGen) return false;
    switch (res) {
      case Ok(:final value):
        state = state.copyWith(
          session: value,
          isLoading: false,
          isInitialized: true,
          localModeBypass: false,
          clearError: true,
        );
        return true;
      case Err(:final failure):
        state = state.copyWith(
          isLoading: false,
          isInitialized: true,
          errorMessage: failure.message,
        );
        return false;
    }
  }

  Future<Result<void>> resetPassword(String email) async {
    final config = ref.read(appPreferencesProvider).firebaseConfig;
    return ref
        .read(firebaseAuthClientProvider)
        .sendPasswordResetEmail(config: config, email: email);
  }

  void enterLocalMode() {
    ++_authGen;
    final prefs = ref.read(appPreferencesProvider.notifier);
    if (ref.read(appPreferencesProvider).connectionMode ==
        ConnectionMode.cloud) {
      unawaited(prefs.setConnectionMode(ConnectionMode.local));
    }
    state = state.copyWith(
      localModeBypass: true,
      isInitialized: true,
      clearError: true,
    );
  }

  void leaveLocalBypassToLogin() {
    ++_authGen;
    state = state.copyWith(localModeBypass: false, clearError: true);
  }

  Future<void> signOut() async {
    final gen = ++_authGen;
    await ref.read(firebaseAuthClientProvider).signOut();
    if (!ref.mounted || gen != _authGen) return;
    ref.read(lastCommandFeedbackProvider.notifier).setAck(null);
    ref.read(liveActivityFeedProvider.notifier).clear();
    ref.read(inFlightCommandsProvider.notifier).clear();
    state = const AuthState(isInitialized: true);
  }
}

final authControllerProvider = NotifierProvider<AuthController, AuthState>(
  AuthController.new,
);

// ---------------------------------------------------------------------------
// Local LAN Client & Paired Device State
// ---------------------------------------------------------------------------

final localLanClientProvider = Provider<LocalLanClient>((ref) {
  return LocalLanClient(
    client: ref.watch(httpClientProvider),
    secureStore: ref.watch(secureKvStoreProvider),
    onBytesReceived: (bytes) {
      ref.read(sessionBandwidthProvider.notifier).addBytes(bytes);
      ref.read(appPreferencesProvider.notifier).addBandwidthBytes(bytes);
    },
  );
});

class PairedDeviceNotifier extends Notifier<PairedDevice?> {
  int _pairGen = 0;

  @override
  PairedDevice? build() {
    Future.microtask(_load);
    return null;
  }

  Future<void> _load() async {
    final gen = _pairGen;
    final device = await ref.read(localLanClientProvider).loadPairedDevice();
    if (!ref.mounted || gen != _pairGen) return;
    state = device;
  }

  Future<void> setPaired(PairedDevice device) async {
    final gen = ++_pairGen;
    await ref.read(localLanClientProvider).savePairedDevice(device);
    if (!ref.mounted || gen != _pairGen) return;
    state = device;
  }

  Future<void> unpair() async {
    final gen = ++_pairGen;
    await ref.read(localLanClientProvider).clearPairedDevice();
    if (!ref.mounted || gen != _pairGen) return;
    state = null;
  }
}

final pairedDeviceProvider =
    NotifierProvider<PairedDeviceNotifier, PairedDevice?>(
      PairedDeviceNotifier.new,
    );

// ---------------------------------------------------------------------------
// Device Repository & Live Snapshot Stream
// ---------------------------------------------------------------------------

final rtdbClientProvider = Provider<RtdbClient>((ref) {
  return RtdbClient(
    client: ref.watch(httpClientProvider),
    onBytesReceived: (bytes) {
      ref.read(sessionBandwidthProvider.notifier).addBytes(bytes);
      ref.read(appPreferencesProvider.notifier).addBandwidthBytes(bytes);
    },
  );
});

final deviceRepositoryProvider = Provider<DeviceRepository>((ref) {
  final (apiKey, dbUrl, deviceId, connectionMode) = ref.watch(
    appPreferencesProvider.select(
      (p) => (
        p.firebaseConfig.apiKey,
        p.firebaseConfig.databaseUrl,
        p.firebaseConfig.deviceId,
        p.connectionMode,
      ),
    ),
  );
  final firebaseConfig = FirebaseConfig(
    apiKey: apiKey,
    databaseUrl: dbUrl,
    deviceId: deviceId,
  );
  final (sessionUid, localModeBypass) = ref.watch(
    authControllerProvider.select((a) => (a.session?.uid, a.localModeBypass)),
  );
  final paired = ref.watch(pairedDeviceProvider);
  final authClient = ref.watch(firebaseAuthClientProvider);
  final rtdbClient = ref.watch(rtdbClientProvider);
  final lanClient = ref.watch(localLanClientProvider);

  final canUseCloud = firebaseConfig.isConfigured && sessionUid != null;
  final canUseLocal = paired != null;

  DeviceRepository repo;
  if (!canUseCloud && !canUseLocal) {
    repo = OfflineDeviceRepository(
      status: ConnectionStatus(
        state: firebaseConfig.isConfigured
            ? LivenessState.lastKnownCached
            : LivenessState.unconfigured,
        activePath: 'none',
        detail: localModeBypass
            ? 'No ESP32 paired yet. Open Settings → Local Wi-Fi Pairing.'
            : 'Configure Firebase and sign in, or pair an ESP32 in Local Wi-Fi Mode.',
      ),
    );
  } else {
    final cloudRepo = canUseCloud
        ? CloudDeviceRepository(
            config: firebaseConfig,
            authClient: authClient,
            rtdbClient: rtdbClient,
          )
        : null;
    final localRepo = canUseLocal
        ? LocalDeviceRepository(lanClient: lanClient, pairedDevice: paired)
        : null;
    repo = HybridDeviceRepository(
      mode: connectionMode,
      cloudRepo: cloudRepo,
      localRepo: localRepo,
    );
  }

  unawaited(repo.start());
  ref.onDispose(repo.dispose);
  return repo;
});

final deviceSnapshotProvider = StreamProvider<DeviceSnapshot>((ref) {
  final repo = ref.watch(deviceRepositoryProvider);
  return repo.snapshots;
});

/// Convenience action feedback banner for the latest command result.
class LastCommandFeedbackNotifier extends Notifier<CommandAck?> {
  @override
  CommandAck? build() => null;

  void setAck(CommandAck? ack) {
    state = ack;
  }
}

final lastCommandFeedbackProvider =
    NotifierProvider<LastCommandFeedbackNotifier, CommandAck?>(
      LastCommandFeedbackNotifier.new,
    );

/// Live in-session event item for stage changes, alerts, and network transitions.
class LiveEventEntry {
  final DateTime timestamp;
  final String category; // STAGE | ALERT | NETWORK | OLED
  final String title;
  final String detail;
  final String severity; // INFO | WARNING | CRITICAL

  const LiveEventEntry({
    required this.timestamp,
    required this.category,
    required this.title,
    required this.detail,
    this.severity = 'INFO',
  });
}

class LiveActivityFeedNotifier extends Notifier<List<LiveEventEntry>> {
  @override
  List<LiveEventEntry> build() => const [];

  void addEvent(LiveEventEntry entry) {
    final next = [entry, ...state];
    state = List.unmodifiable(next.length > 60 ? next.sublist(0, 60) : next);
  }

  void clear() => state = const [];
}

final liveActivityFeedProvider =
    NotifierProvider<LiveActivityFeedNotifier, List<LiveEventEntry>>(
      LiveActivityFeedNotifier.new,
    );

/// Tracks command lock keys currently in flight so buttons show "Sending..."
/// immediately and ignore double taps until the ESP32 acknowledges.
class InFlightCommandsNotifier extends Notifier<Set<String>> {
  @override
  Set<String> build() => const <String>{};

  void start(String key) {
    if (state.contains(key)) return;
    state = {...state, key};
  }

  void finish(String key) {
    if (!state.contains(key)) return;
    final next = {...state}..remove(key);
    state = Set.unmodifiable(next);
  }

  void clear() {
    if (state.isEmpty) return;
    state = const <String>{};
  }
}

final inFlightCommandsProvider =
    NotifierProvider<InFlightCommandsNotifier, Set<String>>(
      InFlightCommandsNotifier.new,
    );

// ---------------------------------------------------------------------------
// App Navigation Index
// ---------------------------------------------------------------------------

class NavigationIndexNotifier extends Notifier<int> {
  @override
  int build() => 0;

  void setIndex(int idx) => state = idx;
}

final navigationIndexProvider = NotifierProvider<NavigationIndexNotifier, int>(
  NavigationIndexNotifier.new,
);

// ---------------------------------------------------------------------------
// GitHub Releases Update Checker
// ---------------------------------------------------------------------------

final updateServiceProvider = Provider<UpdateService>((ref) {
  return UpdateService(
    client: ref.watch(httpClientProvider),
    prefsStore: ref.watch(preferencesStoreProvider),
  );
});

class UpdateCheckState {
  final UpdateCheckResult? result;
  final bool checking;
  final bool dismissed;

  const UpdateCheckState({
    this.result,
    this.checking = false,
    this.dismissed = false,
  });

  bool get showBanner =>
      !dismissed &&
      result != null &&
      result!.hasUpdate &&
      result!.latestRelease != null;

  UpdateCheckState copyWith({
    UpdateCheckResult? result,
    bool? checking,
    bool? dismissed,
  }) {
    return UpdateCheckState(
      result: result ?? this.result,
      checking: checking ?? this.checking,
      dismissed: dismissed ?? this.dismissed,
    );
  }
}

class UpdateCheckNotifier extends Notifier<UpdateCheckState> {
  Timer? _periodicTimer;

  @override
  UpdateCheckState build() {
    ref.onDispose(() => _periodicTimer?.cancel());
    Future.microtask(_init);
    return const UpdateCheckState();
  }

  void _init() {
    final enabled = ref.read(appPreferencesProvider).updateCheckEnabled;
    if (enabled) {
      unawaited(checkNow(force: false));
    }
    _periodicTimer?.cancel();
    _periodicTimer = Timer.periodic(AppConfig.updateCheckInterval, (_) {
      if (ref.read(appPreferencesProvider).updateCheckEnabled) {
        unawaited(checkNow(force: false));
      }
    });
  }

  Future<UpdateCheckResult> checkNow({bool force = true}) async {
    state = state.copyWith(checking: true);
    final version = await ref
        .read(appVersionProvider.future)
        .catchError((_) => AppConfig.appVersionFallback);
    final res = await ref
        .read(updateServiceProvider)
        .checkForUpdates(currentVersion: version, force: force);
    if (!ref.mounted) return res;
    state = UpdateCheckState(result: res, checking: false, dismissed: false);
    return res;
  }

  void dismissBanner() {
    state = state.copyWith(dismissed: true);
  }
}

final updateCheckProvider =
    NotifierProvider<UpdateCheckNotifier, UpdateCheckState>(
      UpdateCheckNotifier.new,
    );

// ---------------------------------------------------------------------------
// Exhibition QR Feedback (Firebase RTDB /feedback)
// ---------------------------------------------------------------------------

final feedbackRepositoryProvider = Provider<FeedbackRepository?>((ref) {
  final (apiKey, dbUrl, deviceId) = ref.watch(
    appPreferencesProvider.select(
      (p) => (
        p.firebaseConfig.apiKey,
        p.firebaseConfig.databaseUrl,
        p.firebaseConfig.deviceId,
      ),
    ),
  );
  final sessionUid = ref.watch(
    authControllerProvider.select((a) => a.session?.uid),
  );
  final cfg = FirebaseConfig(
    apiKey: apiKey,
    databaseUrl: dbUrl,
    deviceId: deviceId,
  );
  if (!cfg.isConfigured || sessionUid == null) return null;
  return FeedbackRepository(
    config: cfg,
    authClient: ref.watch(firebaseAuthClientProvider),
    rtdbClient: ref.watch(rtdbClientProvider),
  );
});

final feedbackListProvider = FutureProvider<List<FeedbackEntry>>((ref) async {
  final repo = ref.watch(feedbackRepositoryProvider);
  if (repo == null) return const [];
  final res = await repo.fetchAll();
  return switch (res) {
    Ok(:final value) => value,
    Err(:final failure) => throw Exception(failure.message),
  };
});
