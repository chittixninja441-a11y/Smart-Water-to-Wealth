import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/command_utils.dart';
import '../../data/services/windows_serial_service.dart';
import '../../shared/widgets/section_card.dart';
import '../../shared/widgets/status_pill.dart';

final windowsSerialServiceProvider = Provider<WindowsSerialService>((ref) {
  final svc = WindowsSerialService();
  ref.onDispose(svc.dispose);
  return svc;
});

class SerialMonitorScreen extends ConsumerStatefulWidget {
  const SerialMonitorScreen({super.key});

  @override
  ConsumerState<SerialMonitorScreen> createState() =>
      _SerialMonitorScreenState();
}

class _SerialMonitorScreenState extends ConsumerState<SerialMonitorScreen> {
  static const int _maxLines = 1000;

  final _scrollCtrl = ScrollController();
  final _cmdCtrl = TextEditingController();
  final _filterCtrl = TextEditingController();
  final List<SerialLogLine> _logs = [];

  List<String> _ports = const [];
  String? _selectedPort;
  int _baudRate = 115200;
  bool _dtrRts = false;
  bool _autoScroll = true;
  bool _showTimestamps = true;
  bool _loadingPorts = false;
  bool _connecting = false;
  bool _connected = false;

  StreamSubscription<SerialLogLine>? _lineSub;
  StreamSubscription<bool>? _stateSub;

  @override
  void initState() {
    super.initState();
    final svc = ref.read(windowsSerialServiceProvider);
    _connected = svc.isConnected;
    _selectedPort = svc.activePort;
    _lineSub = svc.lines.listen(_onLine);
    _stateSub = svc.connectionChanges.listen((val) {
      if (!mounted) return;
      setState(() => _connected = val);
    });
    if (svc.isPlatformSupported) {
      unawaited(_refreshPorts());
    }
  }

  @override
  void dispose() {
    _lineSub?.cancel();
    _stateSub?.cancel();
    _scrollCtrl.dispose();
    _cmdCtrl.dispose();
    _filterCtrl.dispose();
    super.dispose();
  }

  void _onLine(SerialLogLine line) {
    if (!mounted) return;
    setState(() {
      _logs.add(line);
      if (_logs.length > _maxLines) {
        _logs.removeRange(0, _logs.length - _maxLines);
      }
    });
    if (_autoScroll) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_scrollCtrl.hasClients) return;
        _scrollCtrl.jumpTo(_scrollCtrl.position.maxScrollExtent);
      });
    }
  }

  Future<void> _refreshPorts() async {
    setState(() => _loadingPorts = true);
    final found = await ref.read(windowsSerialServiceProvider).listPorts();
    if (!mounted) return;
    setState(() {
      _ports = found;
      _loadingPorts = false;
      if (_selectedPort == null || !found.contains(_selectedPort)) {
        _selectedPort = found.isNotEmpty ? found.first : null;
      }
    });
  }

  Future<void> _toggleConnect() async {
    if (_connecting) return;
    final svc = ref.read(windowsSerialServiceProvider);
    if (_connected) {
      await svc.disconnect();
      return;
    }
    final port = _selectedPort;
    if (port == null || port.isEmpty) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(
          content: Text('No COM port selected. Plug in ESP32 USB and refresh.'),
          backgroundColor: AppColors.warning,
        ),
      );
      return;
    }
    setState(() => _connecting = true);
    try {
      await svc.connect(
        portName: port,
        baudRate: _baudRate,
        enableDtrRts: _dtrRts,
      );
    } finally {
      if (mounted) setState(() => _connecting = false);
    }
  }

  Future<void> _sendCommand([String? quick]) async {
    final cmd = (quick ?? _cmdCtrl.text).trim();
    if (cmd.isEmpty) return;
    if (quick == null) _cmdCtrl.clear();
    await ref.read(windowsSerialServiceProvider).sendLine(cmd);
  }

  Future<void> _copyLogs(List<SerialLogLine> visible) async {
    final buffer = StringBuffer();
    for (final line in visible) {
      if (_showTimestamps) {
        buffer.write('[${formatClock(line.timestamp)}] ');
      }
      buffer.writeln(line.text);
    }
    await Clipboard.setData(ClipboardData(text: buffer.toString()));
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(content: Text('Copied ${visible.length} line(s) to clipboard.')),
    );
  }

  Color _lineColor(SerialLogLine line) {
    if (line.isError) return AppColors.emergency;
    if (line.isTx) return AppColors.gold;
    if (line.isSystem) return AppColors.cyan;
    final upper = line.text.toUpperCase();
    if (upper.contains('[E]') ||
        upper.contains('FAIL') ||
        upper.contains('ERROR') ||
        upper.contains('TASK_WDT') ||
        upper.contains('PANIC')) {
      return AppColors.emergency;
    }
    if (upper.contains('WARN') || upper.contains('BACKOFF')) {
      return AppColors.warning;
    }
    if (upper.contains('[WIFI]') || upper.contains('CONNECTED')) {
      return AppColors.running;
    }
    if (upper.contains('[CLOUD]') || upper.contains('[NTP]')) {
      return AppColors.info;
    }
    return const Color(0xFFD8F3EA);
  }

  @override
  Widget build(BuildContext context) {
    final svc = ref.watch(windowsSerialServiceProvider);
    if (!svc.isPlatformSupported) {
      return ListView(
        padding: const EdgeInsets.all(AppSpacing.md),
        children: const [
          SectionCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SectionHeader(
                  title: 'USB Serial Monitor',
                  subtitle: 'Windows desktop feature',
                  icon: Icons.usb_rounded,
                  accent: AppColors.cyan,
                ),
                SizedBox(height: 10),
                Text(
                  'Direct USB Serial monitoring is available in the Smart Waste-to-Wealth Windows laptop app so you do not need to keep VS Code open.',
                ),
              ],
            ),
          ),
        ],
      );
    }

    final query = _filterCtrl.text.trim().toLowerCase();
    final visible = query.isEmpty
        ? _logs
        : _logs
              .where((l) => l.text.toLowerCase().contains(query))
              .toList(growable: false);

    return Padding(
      padding: const EdgeInsets.all(AppSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Connection toolbar card
          SectionCard(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SectionHeader(
                  title: 'ESP32 USB Serial Monitor',
                  subtitle:
                      'Live laptop logs directly from USB (no VS Code required)',
                  icon: Icons.usb_rounded,
                  accent: _connected ? AppColors.running : AppColors.cyan,
                  trailing: StatusPill(
                    label: _connected
                        ? '${_selectedPort ?? 'COM'} @ $_baudRate'
                        : 'Disconnected',
                    color: _connected
                        ? AppColors.running
                        : AppColors.darkTextMuted,
                    compact: true,
                  ),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    SizedBox(
                      width: 168,
                      child: DropdownButtonFormField<String>(
                        initialValue: _ports.contains(_selectedPort)
                            ? _selectedPort
                            : null,
                        isDense: true,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: 'COM Port',
                          contentPadding: EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 8,
                          ),
                        ),
                        hint: Text(_ports.isEmpty ? 'No port' : 'Select'),
                        items: _ports
                            .map(
                              (p) => DropdownMenuItem(value: p, child: Text(p)),
                            )
                            .toList(),
                        onChanged: _connected
                            ? null
                            : (v) => setState(() => _selectedPort = v),
                      ),
                    ),
                    IconButton.outlined(
                      tooltip: 'Refresh COM ports',
                      onPressed: (_connected || _loadingPorts)
                          ? null
                          : _refreshPorts,
                      icon: _loadingPorts
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.refresh_rounded),
                    ),
                    SizedBox(
                      width: 160,
                      child: DropdownButtonFormField<int>(
                        initialValue: _baudRate,
                        isDense: true,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: 'Baud',
                          contentPadding: EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 8,
                          ),
                        ),
                        items: WindowsSerialService.supportedBaudRates
                            .map(
                              (b) => DropdownMenuItem(
                                value: b,
                                child: Text('$b'),
                              ),
                            )
                            .toList(),
                        onChanged: (_connected || _connecting)
                            ? null
                            : (v) {
                                if (v != null) setState(() => _baudRate = v);
                              },
                      ),
                    ),
                    FilledButton.icon(
                      key: const Key('serial_connect_button'),
                      style: _connected
                          ? FilledButton.styleFrom(
                              backgroundColor: AppColors.emergency,
                              foregroundColor: Colors.white,
                            )
                          : null,
                      onPressed: _connecting ? null : _toggleConnect,
                      icon: _connecting
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : Icon(
                              _connected
                                  ? Icons.link_off_rounded
                                  : Icons.usb_rounded,
                            ),
                      label: Text(
                        _connecting
                            ? 'Connecting…'
                            : (_connected ? 'Disconnect' : 'Connect'),
                      ),
                    ),
                    OutlinedButton.icon(
                      onPressed: visible.isEmpty
                          ? null
                          : () => _copyLogs(visible),
                      icon: const Icon(Icons.copy_rounded, size: 17),
                      label: const Text('Copy'),
                    ),
                    TextButton.icon(
                      onPressed: _logs.isEmpty
                          ? null
                          : () => setState(_logs.clear),
                      icon: const Icon(Icons.delete_outline_rounded, size: 17),
                      label: const Text('Clear'),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 12,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    FilterChip(
                      label: const Text('Auto-scroll'),
                      selected: _autoScroll,
                      onSelected: (v) => setState(() => _autoScroll = v),
                      visualDensity: VisualDensity.compact,
                    ),
                    FilterChip(
                      label: const Text('Timestamps'),
                      selected: _showTimestamps,
                      onSelected: (v) => setState(() => _showTimestamps = v),
                      visualDensity: VisualDensity.compact,
                    ),
                    FilterChip(
                      label: const Text('Reset on connect (DTR/RTS)'),
                      selected: _dtrRts,
                      onSelected: _connected
                          ? null
                          : (v) => setState(() => _dtrRts = v),
                      visualDensity: VisualDensity.compact,
                    ),
                    SizedBox(
                      width: 190,
                      child: TextField(
                        controller: _filterCtrl,
                        decoration: const InputDecoration(
                          isDense: true,
                          hintText: 'Filter logs...',
                          prefixIcon: Icon(Icons.search_rounded, size: 17),
                          contentPadding: EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 8,
                          ),
                        ),
                        onChanged: (_) => setState(() {}),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),

          // Terminal log output
          Expanded(
            child: Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: const Color(0xFF040B08),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: _connected
                      ? AppColors.running.withValues(alpha: 0.45)
                      : AppColors.darkBorder,
                ),
              ),
              child: visible.isEmpty
                  ? Center(
                      child: Text(
                        _connected
                            ? 'Listening on ${_selectedPort ?? 'COM'} @ $_baudRate...\nType "status" below or wait for ESP32 output.'
                            : 'Select your ESP32 COM port (e.g. COM3) and click Connect.\nClose VS Code Serial Monitor first if it holds the port.',
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 12.5,
                          color: AppColors.darkTextMuted,
                        ),
                      ),
                    )
                  : ListView.builder(
                      controller: _scrollCtrl,
                      itemCount: visible.length,
                      itemBuilder: (ctx, i) {
                        final item = visible[i];
                        final prefix = _showTimestamps
                            ? '[${formatClock(item.timestamp)}] '
                            : '';
                        return SelectableText(
                          '$prefix${item.text}',
                          style: TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 12,
                            height: 1.35,
                            color: _lineColor(item),
                          ),
                        );
                      },
                    ),
            ),
          ),
          const SizedBox(height: 10),

          // Quick CLI chips + command input
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: const [
              'status',
              'mode hybrid',
              'mode local',
              'mode cloud',
            ].map((cmd) {
              return ActionChip(
                label: Text(cmd, style: const TextStyle(fontSize: 11.5)),
                onPressed: _connected ? () => _sendCommand(cmd) : null,
                visualDensity: VisualDensity.compact,
              );
            }).toList(),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _cmdCtrl,
                  enabled: _connected,
                  decoration: const InputDecoration(
                    hintText: 'Send ESP32 Serial command (e.g. status)...',
                    isDense: true,
                    prefixIcon: Icon(Icons.terminal_rounded, size: 18),
                  ),
                  onSubmitted: (_) => _sendCommand(),
                ),
              ),
              const SizedBox(width: 8),
              FilledButton.icon(
                onPressed: _connected ? () => _sendCommand() : null,
                icon: const Icon(Icons.send_rounded, size: 16),
                label: const Text('Send'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
