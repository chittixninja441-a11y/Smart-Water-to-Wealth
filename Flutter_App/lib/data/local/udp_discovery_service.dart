import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../../core/config/app_config.dart';
import '../../core/utils/command_utils.dart';
import '../../domain/models/paired_device.dart';

/// UDP broadcast discovery service on port 4210 (DATABASE_SCHEMA §4).
class UdpDiscoveryService {
  const UdpDiscoveryService();

  Future<List<DiscoveredDevice>> discover({
    Duration timeout = const Duration(seconds: 2),
  }) async {
    final found = <String, DiscoveredDevice>{};
    RawDatagramSocket? socket;
    try {
      socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
      socket.broadcastEnabled = true;

      final payload = utf8.encode(AppConfig.udpDiscoveryMessage);
      final targets = <InternetAddress>{
        InternetAddress('255.255.255.255'),
        InternetAddress(AppConfig.defaultSoftApIp),
      };

      // Also broadcast on active IPv4 interface /24 subnets where available.
      try {
        final interfaces = await NetworkInterface.list(
          type: InternetAddressType.IPv4,
        );
        for (final iface in interfaces) {
          for (final addr in iface.addresses) {
            final parts = addr.address.split('.');
            if (parts.length == 4 && parts[0] != '127') {
              targets.add(
                InternetAddress('${parts[0]}.${parts[1]}.${parts[2]}.255'),
              );
            }
          }
        }
      } catch (_) {}

      final sub = socket.listen((event) {
        if (event != RawSocketEvent.read) return;
        final datagram = socket?.receive();
        if (datagram == null) return;
        try {
          final raw = utf8.decode(datagram.data, allowMalformed: true).trim();
          final decoded = jsonDecode(raw);
          if (decoded is Map) {
            final map = asStringMap(decoded);
            if ((map['svc'] ?? '').toString() == 'w2w') {
              final dev = DiscoveredDevice.fromJson(
                map,
                fallbackIp: datagram.address.address,
              );
              if (dev.ip.isNotEmpty) {
                found[dev.ip] = dev;
              }
            }
          }
        } catch (_) {}
      });

      for (final target in targets) {
        try {
          socket.send(payload, target, AppConfig.udpDiscoveryPort);
        } catch (_) {}
      }

      await Future<void>.delayed(timeout);
      await sub.cancel();
    } catch (_) {
      // Discovery may fail when network permissions or Wi-Fi are unavailable.
    } finally {
      socket?.close();
    }
    return found.values.toList();
  }
}
