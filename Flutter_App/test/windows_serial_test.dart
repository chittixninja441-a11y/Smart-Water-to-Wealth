import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:smart_waste_to_wealth/core/theme/app_theme.dart';
import 'package:smart_waste_to_wealth/data/services/windows_serial_service.dart';
import 'package:smart_waste_to_wealth/features/serial/serial_monitor_screen.dart';

class _StubSerialService extends WindowsSerialService {
  final bool supported;
  _StubSerialService({this.supported = true});

  @override
  bool get isPlatformSupported => supported;

  @override
  Future<List<String>> listPorts() async => const ['COM3'];
}

void main() {
  test('maskOutgoingCommand masks wifi, cloud, and pin secrets', () {
    expect(
      WindowsSerialService.maskOutgoingCommand('wifi MyNet SuperSecret'),
      'wifi MyNet ********',
    );
    expect(
      WindowsSerialService.maskOutgoingCommand(
        'cloud AIzaKey https://db esp32@x.com Pass123 w2w-esp32-01',
      ),
      'cloud ******** ******** esp32@x.com ******** w2w-esp32-01',
    );
    expect(
      WindowsSerialService.maskOutgoingCommand('cloud AIzaKey'),
      'cloud ********',
    );
    expect(
      WindowsSerialService.maskOutgoingCommand('cloud AIzaKey https://db'),
      'cloud ******** ********',
    );
    expect(
      WindowsSerialService.maskOutgoingCommand('cloud AIzaKey https://db esp32@x.com'),
      'cloud ******** ******** esp32@x.com',
    );
    expect(
      WindowsSerialService.maskOutgoingCommand('pin 246810'),
      'pin ********',
    );
    expect(WindowsSerialService.maskOutgoingCommand('status'), 'status');
    expect(
      WindowsSerialService.maskOutgoingCommand('mode hybrid'),
      'mode hybrid',
    );
  });

  testWidgets('SerialMonitorScreen renders without overflow on 1280x800', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          windowsSerialServiceProvider.overrideWithValue(_StubSerialService()),
        ],
        child: MaterialApp(
          theme: AppTheme.dark(),
          home: const Scaffold(body: SerialMonitorScreen()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('ESP32 USB Serial Monitor'), findsOneWidget);
    expect(find.byKey(const Key('serial_connect_button')), findsOneWidget);
    expect(find.text('status'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('SerialMonitorScreen shows desktop notice when unsupported', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          windowsSerialServiceProvider.overrideWithValue(
            _StubSerialService(supported: false),
          ),
        ],
        child: MaterialApp(
          theme: AppTheme.dark(),
          home: const Scaffold(body: SerialMonitorScreen()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('USB Serial Monitor'), findsOneWidget);
    expect(find.byKey(const Key('serial_connect_button')), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
