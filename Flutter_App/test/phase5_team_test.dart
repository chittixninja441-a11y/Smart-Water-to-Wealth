import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:smart_waste_to_wealth/app/providers.dart';
import 'package:smart_waste_to_wealth/core/config/app_config.dart';
import 'package:smart_waste_to_wealth/core/constants/protocol_constants.dart';
import 'package:smart_waste_to_wealth/core/theme/app_theme.dart';
import 'package:smart_waste_to_wealth/data/repositories/device_repository.dart';
import 'package:smart_waste_to_wealth/data/storage/preferences_store.dart';
import 'package:smart_waste_to_wealth/data/storage/secure_kv_store.dart';
import 'package:smart_waste_to_wealth/domain/models/auth_session.dart';
import 'package:smart_waste_to_wealth/domain/models/command_ack.dart';
import 'package:smart_waste_to_wealth/domain/models/connection_status.dart';
import 'package:smart_waste_to_wealth/domain/models/device_snapshot.dart';
import 'package:smart_waste_to_wealth/domain/models/display_state.dart';
import 'package:smart_waste_to_wealth/features/oled/oled_screen.dart';

class _RecordingRepo implements DeviceRepository {
  final _ctrl = StreamController<DeviceSnapshot>.broadcast();
  final List<(String action, Map<String, dynamic> params)> sent = [];
  final DeviceSnapshot _snap;

  _RecordingRepo(this._snap);

  @override
  Stream<DeviceSnapshot> get snapshots => _ctrl.stream;

  @override
  DeviceSnapshot get currentSnapshot => _snap;

  @override
  Future<void> start() async => _ctrl.add(_snap);

  @override
  Future<void> stop() async {}

  @override
  Future<void> refresh() async => _ctrl.add(_snap);

  @override
  Future<CommandAck?> sendCommand(
    String action, {
    Map<String, dynamic> params = const {},
    int ttlMs = AppConfig.defaultCommandTtlMs,
    int priority = 0,
  }) async {
    sent.add((action, params));
    return CommandAck(
      commandId: 'c1766500000000-00000001',
      action: action,
      source: 'cloud',
      sender: 'uid-op',
      status: 'EXECUTED',
      result: 'display mode TEAM',
    );
  }

  @override
  void acknowledgeAppAlert(String alertType) {}

  @override
  void clearAcknowledgedAppAlerts() {}

  @override
  void dispose() => _ctrl.close();
}

class _FakeAuth extends AuthController {
  final AuthState _state;
  _FakeAuth(this._state);

  @override
  AuthState build() => _state;
}

void main() {
  test('defaultTeamMembers matches exact 5-member list', () {
    expect(
      AppConfig.defaultTeamMembers,
      equals([
        'Ankit Patel',
        'Sagar Lahre',
        'Ebenezer Kshitij Lakra',
        'Harsh Jaiswal',
        'MD. Kaif',
      ]),
    );
    expect(AppConfig.defaultTeamMembers, isNot(contains('Siddhika Tiwari')));
    expect(AppConfig.defaultTeamMembers, isNot(contains('Jwala Sharma')));
  });

  test('PreferencesStore migrates saved legacy 7-member default list to 5 members', () async {
    SharedPreferences.setMockInitialValues({
      'w2w_team_members': jsonEncode(AppConfig.legacyDefaultTeamMembers),
    });
    final store = await PreferencesStore.open();
    final loaded = store.load();
    expect(loaded.teamMembers, equals(AppConfig.defaultTeamMembers));

    final sp = await SharedPreferences.getInstance();
    expect(
      jsonDecode(sp.getString('w2w_team_members')!),
      equals(AppConfig.defaultTeamMembers),
    );
  });

  test('PreferencesStore preserves custom saved team list without overwriting', () async {
    const custom = ['Ankit Patel', 'Custom Guest', 'Team Lead'];
    SharedPreferences.setMockInitialValues({
      'w2w_team_members': jsonEncode(custom),
    });
    final store = await PreferencesStore.open();
    final loaded = store.load();
    expect(loaded.teamMembers, equals(custom));
  });

  test('DisplayMode.fromWire parses TEAM', () {
    expect(DisplayMode.fromWire('TEAM'), DisplayMode.team);
    expect(DisplayMode.team.wireValue, 'TEAM');
  });

  testWidgets('OLED Show Team on OLED sends TEAM mode with empty text for default 5 and pages preview', (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    SharedPreferences.setMockInitialValues({});
    final prefs = await PreferencesStore.open();
    final repo = _RecordingRepo(
      DeviceSnapshot(
        connectionStatus: ConnectionStatus(
          state: LivenessState.cloudConnected,
          activePath: 'cloud',
          lastHeartbeatChangeAt: DateTime.now(),
          lastHeartbeatSeq: 5,
        ),
      ),
    );
    addTearDown(repo.dispose);
    final authState = AuthState(
      isInitialized: true,
      session: AuthSession(
        uid: 'uid-op',
        email: 'op@example.com',
        idToken: 'tok',
        refreshToken: 'rt',
        expiresAt: DateTime.now().add(const Duration(hours: 1)),
        role: UserRole.operator,
      ),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          preferencesStoreProvider.overrideWithValue(prefs),
          secureKvStoreProvider.overrideWithValue(InMemorySecureKvStore()),
          deviceRepositoryProvider.overrideWithValue(repo),
          deviceSnapshotProvider.overrideWith((ref) => repo.snapshots),
          authControllerProvider.overrideWith(() => _FakeAuth(authState)),
        ],
        child: MaterialApp(
          theme: AppTheme.dark(),
          home: const Scaffold(body: OledScreen()),
        ),
      ),
    );
    await repo.start();
    await tester.pump();

    await tester.tap(find.byKey(const Key('oled_show_team_button')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(repo.sent.length, 1);
    expect(repo.sent.first.$1, ProtocolActions.setDisplay);
    expect(repo.sent.first.$2['mode'], 'TEAM');
    expect(repo.sent.first.$2['text'], '');

    expect(find.text('PROJECT TEAM'), findsOneWidget);
    expect(find.text('1/3'), findsOneWidget);
    expect(find.text('Ankit Patel'), findsOneWidget);

    await tester.tap(find.text('Next Page'));
    await tester.pump();
    expect(find.text('2/3'), findsOneWidget);
    expect(find.text('Ebenezer Kshitij Lakra'), findsOneWidget);

    await tester.tap(find.text('Next Page'));
    await tester.pump();
    expect(find.text('3/3'), findsOneWidget);
    expect(find.text('MD. Kaif'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
