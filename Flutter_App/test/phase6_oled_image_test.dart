import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:smart_waste_to_wealth/app/providers.dart';
import 'package:smart_waste_to_wealth/core/config/app_config.dart';
import 'package:smart_waste_to_wealth/core/constants/protocol_constants.dart';
import 'package:smart_waste_to_wealth/core/theme/app_theme.dart';
import 'package:smart_waste_to_wealth/core/utils/oled_image_converter.dart';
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
      commandId: 'c1766500000000-00000002',
      action: action,
      source: 'cloud',
      sender: 'uid-op',
      status: 'EXECUTED',
      result: action == ProtocolActions.setOledImage
          ? 'OLED image saved & displayed'
          : 'display mode ${params['mode']}',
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

Uint8List _makeSolidRgba(int w, int h, int r, int g, int b, {int a = 255}) {
  final out = Uint8List(w * h * 4);
  for (var i = 0; i < w * h; i++) {
    out[i * 4] = r;
    out[i * 4 + 1] = g;
    out[i * 4 + 2] = b;
    out[i * 4 + 3] = a;
  }
  return out;
}

void main() {
  test('OledBitmap preserves aspect ratio, uses LSB-first XBM, threshold, invert, and exact 1024B/1368B64', () {
    // 64x64 white square -> centered horizontally inside 128x64 (x = 32..95).
    final square = _makeSolidRgba(64, 64, 255, 255, 255);
    final bmp = OledBitmap.fromRgba(
      rgba: square,
      srcWidth: 64,
      srcHeight: 64,
      threshold: 128,
      invert: false,
    );

    expect(bmp.xbmBytes.length, 1024);
    expect(bmp.base64Data.length, 1368);
    expect(bmp.base64Data.endsWith('=='), isTrue);
    expect(bmp.sha256Hex, sha256.convert(base64Decode(bmp.base64Data)).toString());
    expect(bmp.isPixelLit(0, 32), isFalse);
    expect(bmp.isPixelLit(31, 32), isFalse);
    expect(bmp.isPixelLit(32, 32), isTrue);
    expect(bmp.isPixelLit(95, 32), isTrue);
    expect(bmp.isPixelLit(96, 32), isFalse);

    // Inverted flips every single pixel.
    final inv = OledBitmap.fromRgba(
      rgba: square,
      srcWidth: 64,
      srcHeight: 64,
      threshold: 128,
      invert: true,
    );
    expect(inv.isPixelLit(0, 32), isTrue);
    expect(inv.isPixelLit(64, 32), isFalse);
    expect(inv.sha256Hex, isNot(equals(bmp.sha256Hex)));

    // Threshold strictly controls luminance cutoff (gray 120).
    final gray = _makeSolidRgba(128, 64, 120, 120, 120);
    final litLowThr = OledBitmap.fromRgba(
      rgba: gray,
      srcWidth: 128,
      srcHeight: 64,
      threshold: 100,
    );
    final offHighThr = OledBitmap.fromRgba(
      rgba: gray,
      srcWidth: 128,
      srcHeight: 64,
      threshold: 150,
    );
    expect(litLowThr.xbmBytes.every((b) => b == 0xFF), isTrue);
    expect(offHighThr.xbmBytes.every((b) => b == 0x00), isTrue);

    // Exact LSB-first bit order check: only pixel x=0, y=0 white.
    final onePx = _makeSolidRgba(128, 64, 0, 0, 0);
    onePx[0] = 255;
    onePx[1] = 255;
    onePx[2] = 255;
    final oneBmp = OledBitmap.fromRgba(
      rgba: onePx,
      srcWidth: 128,
      srcHeight: 64,
      threshold: 128,
    );
    expect(oneBmp.xbmBytes[0], 0x01);
    expect(oneBmp.xbmBytes[1], 0x00);
  });

  test('DisplayState parses IMAGE mode, hasImage, and imageHash', () {
    final hash = 'b' * 64;
    final ds = DisplayState.fromJson({
      'mode': 'IMAGE',
      'hasImage': true,
      'imageHash': hash,
      'detected': true,
      'driver': 'SH1106',
    });
    expect(ds.mode, DisplayMode.image);
    expect(ds.hasImage, isTrue);
    expect(ds.imageHash, hash);
  });

  testWidgets('OLED image pick, invert, send SET_OLED_IMAGE, and Restore College Logo work without overflow at 360x640 large text', (tester) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    SharedPreferences.setMockInitialValues({});
    final prefs = await PreferencesStore.open();
    final repo = _RecordingRepo(
      DeviceSnapshot(
        display: const DisplayState(
          detected: true,
          driver: 'SH1106',
          i2cAddress: '0x3C',
          hasImage: false,
        ),
        connectionStatus: ConnectionStatus(
          state: LivenessState.cloudConnected,
          activePath: 'cloud',
          lastHeartbeatChangeAt: DateTime.now(),
          lastHeartbeatSeq: 9,
        ),
      ),
    );
    addTearDown(repo.dispose);

    final src = DecodedOledSource(
      rgba: _makeSolidRgba(100, 100, 240, 240, 240),
      width: 100,
      height: 100,
      fileName: 'sample.png',
    );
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
          authControllerProvider.overrideWith(() => _FakeAuth(authState)),
          deviceRepositoryProvider.overrideWithValue(repo),
          deviceSnapshotProvider.overrideWith((ref) => repo.snapshots),
          oledImagePickerOverrideProvider.overrideWithValue(() async => src),
        ],
        child: MaterialApp(
          theme: AppTheme.dark(),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: const TextScaler.linear(1.5),
            ),
            child: child!,
          ),
          home: const Scaffold(body: OledScreen()),
        ),
      ),
    );
    await repo.start();
    await tester.pumpAndSettle();

    // Pick image
    final pickBtn = find.byKey(const Key('oled_pick_image_button'));
    await tester.scrollUntilVisible(pickBtn, 250, scrollable: find.byType(Scrollable).first);
    await tester.ensureVisible(pickBtn);
    await tester.pumpAndSettle();
    await tester.tap(pickBtn);
    await tester.pumpAndSettle();

    expect(find.textContaining('sample.png'), findsOneWidget);
    expect(find.byType(OledBitmapPreview), findsWidgets);

    // Toggle invert before sending
    final invertSwitch = find.byKey(const Key('oled_invert_switch'));
    await tester.scrollUntilVisible(invertSwitch, 200, scrollable: find.byType(Scrollable).first);
    await tester.ensureVisible(invertSwitch);
    await tester.pumpAndSettle();
    await tester.tap(invertSwitch);
    await tester.pumpAndSettle();

    // Send Image
    final sendBtn = find.byKey(const Key('oled_send_image_button'));
    await tester.scrollUntilVisible(sendBtn, 200, scrollable: find.byType(Scrollable).first);
    await tester.ensureVisible(sendBtn);
    await tester.pumpAndSettle();
    await tester.tap(sendBtn);
    await tester.pumpAndSettle();

    final expectedBmp = src.toBitmap(threshold: 128, invert: true);
    expect(repo.sent, isNotEmpty);
    final (imgAction, imgParams) = repo.sent.first;
    expect(imgAction, ProtocolActions.setOledImage);
    expect(imgParams['image'], expectedBmp.base64Data);
    expect((imgParams['image'] as String).length, 1368);
    expect(imgParams['sha256'], expectedBmp.sha256Hex);
    expect(imgParams['width'], 128);
    expect(imgParams['height'], 64);

    // Restore College Logo
    final restoreBtn = find.byKey(const Key('oled_restore_logo_button'));
    await tester.scrollUntilVisible(restoreBtn, -200, scrollable: find.byType(Scrollable).first);
    await tester.ensureVisible(restoreBtn);
    await tester.pumpAndSettle();
    await tester.tap(restoreBtn);
    await tester.pumpAndSettle();

    expect(repo.sent.length, 2);
    final (logoAction, logoParams) = repo.sent[1];
    expect(logoAction, ProtocolActions.setDisplay);
    expect(logoParams['mode'], 'LOGO');
    expect(logoParams['durationS'], 0);
    expect(tester.takeException(), isNull);
  });
}
