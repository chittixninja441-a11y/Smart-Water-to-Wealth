import 'package:flutter_test/flutter_test.dart';
import 'package:smart_waste_to_wealth/domain/models/telemetry.dart';

void main() {
  group('WaterLevelReading', () {
    test('parses valid payload and clamps percentages', () {
      final reading = WaterLevelReading.fromJson({
        'enabled': true,
        'lowerPct': 120,
        'upperPct': -5,
        'lowerRaw': 2750,
        'upperRaw': 90,
        'state': 'LOCK_OVERFLOW',
        'lockLow': false,
        'lockOverflow': true,
      });

      expect(reading.enabled, isTrue);
      expect(reading.lowerPct, 100);
      expect(reading.upperPct, 0);
      expect(reading.lowerRaw, 2750);
      expect(reading.upperRaw, 90);
      expect(reading.isLocked, isTrue);
      expect(reading.stateLabel, 'OVERFLOW LOCK');
    });

    test('defaults safely when waterLevel field is omitted', () {
      final tel = Telemetry.fromJson({
        'seq': 7,
        'ts': 1700000000000,
      });
      final sample = TelemetrySample.fromTelemetry(tel);

      expect(tel.waterLevel.enabled, isFalse);
      expect(tel.waterLevel.lowerPct, 0);
      expect(tel.waterLevel.upperPct, 0);
      expect(tel.waterLevel.stateLabel, 'READY');
      expect(sample.lowerWaterPct, isNull);
      expect(sample.upperWaterPct, isNull);
    });

    test('maps enabled telemetry into chart sample percentages', () {
      final tel = Telemetry.fromJson({
        'seq': 8,
        'waterLevel': {
          'enabled': true,
          'lowerPct': 62,
          'upperPct': 41,
          'lowerRaw': 1650,
          'upperRaw': 1120,
          'state': 'PUMPING',
          'lockLow': false,
          'lockOverflow': false,
        },
      });
      final sample = TelemetrySample.fromTelemetry(tel);

      expect(tel.waterLevel.stateLabel, 'PUMPING');
      expect(sample.lowerWaterPct, 62.0);
      expect(sample.upperWaterPct, 41.0);
    });

    test('surfaces sensor wiring fault when signal stays high with power off', () {
      final reading = WaterLevelReading.fromJson({
        'enabled': true,
        'lowerPct': 100,
        'upperPct': 0,
        'lowerRaw': 4095,
        'upperRaw': 0,
        'lowerOffRaw': 3900,
        'upperOffRaw': 0,
        'lowerFault': true,
        'upperFault': false,
        'state': 'IDLE_WAIT',
      });

      expect(reading.hasFault, isTrue);
      expect(reading.lowerFault, isTrue);
      expect(reading.lowerOffRaw, 3900);
      expect(reading.stateLabel, 'SENSOR FAULT');
    });
  });
}
