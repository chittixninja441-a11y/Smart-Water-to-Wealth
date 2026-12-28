import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

/// One line captured from (or sent to) the Windows USB serial monitor.
class SerialLogLine {
  final DateTime timestamp;
  final String text;
  final bool isTx;
  final bool isSystem;
  final bool isError;

  const SerialLogLine({
    required this.timestamp,
    required this.text,
    this.isTx = false,
    this.isSystem = false,
    this.isError = false,
  });
}

/// Pure-Dart Windows USB serial transport powered by PowerShell's
/// `System.IO.Ports.SerialPort` — zero native C++ plugins, zero CMake changes,
/// and completely inert on Android/non-Windows platforms.
class WindowsSerialService {
  static final RegExp _portPattern = RegExp(r'^COM[1-9][0-9]{0,2}$');
  static const List<int> supportedBaudRates = [
    9600,
    57600,
    115200,
    230400,
    460800,
    921600,
  ];

  final _lineController = StreamController<SerialLogLine>.broadcast();
  final _stateController = StreamController<bool>.broadcast();

  Process? _process;
  Directory? _txDir;
  int _txSeq = 0;
  StreamSubscription<String>? _stdoutSub;
  StreamSubscription<String>? _stderrSub;
  Future<void> _txChain = Future<void>.value();
  int _sessionToken = 0;
  bool _disposed = false;
  bool _connected = false;
  String? _activePort;
  int _activeBaud = 115200;

  Stream<SerialLogLine> get lines => _lineController.stream;
  Stream<bool> get connectionChanges => _stateController.stream;
  bool get isConnected => _connected;
  String? get activePort => _activePort;
  int get activeBaud => _activeBaud;

  static bool get isSupported => !kIsWeb && Platform.isWindows;
  bool get isPlatformSupported => isSupported;

  /// Masks credentials inside `wifi`, `cloud`, and `pin` CLI commands before
  /// echoing transmitted text to the UI log.
  static String maskOutgoingCommand(String raw) {
    final trimmed = raw.trim();
    final parts = trimmed.split(RegExp(r'\s+'));
    if (parts.isEmpty) return trimmed;
    final cmd = parts.first.toLowerCase();
    if (cmd == 'wifi' && parts.length >= 3) {
      return '${parts[0]} ${parts[1]} ********';
    }
    if (cmd == 'cloud' && parts.length >= 2) {
      final out = <String>[parts[0], '********'];
      if (parts.length >= 3) out.add('********');
      if (parts.length >= 4) out.add(parts[3]);
      if (parts.length >= 5) out.add('********');
      if (parts.length >= 6) out.add(parts[5]);
      return out.join(' ');
    }
    if (cmd == 'pin' && parts.length >= 2) {
      return '${parts[0]} ********';
    }
    return trimmed;
  }

  /// Lists available Windows COM ports (e.g. `['COM3', 'COM5']`).
  Future<List<String>> listPorts() async {
    if (!isSupported) return const [];
    try {
      final res = await Process.run(
        'powershell.exe',
        const [
          '-NoProfile',
          '-NonInteractive',
          '-Command',
          '[System.IO.Ports.SerialPort]::GetPortNames() | Sort-Object',
        ],
      ).timeout(const Duration(seconds: 6));
      if (res.exitCode != 0) return const [];
      final ports = res.stdout
          .toString()
          .split(RegExp(r'\r?\n'))
          .map((e) => e.trim().toUpperCase())
          .where((e) => _portPattern.hasMatch(e))
          .toSet()
          .toList();
      ports.sort((a, b) {
        final na = int.tryParse(a.substring(3)) ?? 0;
        final nb = int.tryParse(b.substring(3)) ?? 0;
        return na.compareTo(nb);
      });
      return ports;
    } catch (_) {
      return const [];
    }
  }

  /// Opens [portName] at [baudRate] without resetting the ESP32 unless
  /// [enableDtrRts] is explicitly true.
  Future<void> connect({
    required String portName,
    int baudRate = 115200,
    bool enableDtrRts = false,
  }) async {
    if (!isSupported) {
      _emitSystem(
        'USB Serial Monitor is supported on Windows desktop only.',
        isError: true,
      );
      return;
    }
    final normalizedPort = portName.trim().toUpperCase();
    if (!_portPattern.hasMatch(normalizedPort)) {
      _emitSystem('Invalid COM port name: "$portName".', isError: true);
      return;
    }
    final safeBaud = supportedBaudRates.contains(baudRate) ? baudRate : 115200;

    if (_disposed) return;
    final token = ++_sessionToken;
    await _disconnectInternal();
    if (_disposed || token != _sessionToken) return;

    final txDir = await Directory.systemTemp.createTemp('w2w_serial_');
    if (_disposed || token != _sessionToken) {
      try {
        await txDir.delete(recursive: true);
      } catch (_) {}
      return;
    }
    _txDir = txDir;
    _txSeq = 0;
    final escapedTxDir = txDir.path.replaceAll("'", "''");
    final dtrFlag = enableDtrRts ? r'$true' : r'$false';
    // Uses a temp command queue directory instead of Console.In.ReadLineAsync()
    // because ReadLineAsync() blocks synchronously on redirected stdin in
    // Windows PowerShell 5.1 (.NET Framework SyncTextReader), freezing RX logs.
    final script = '''
\$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
\$txDir = '$escapedTxDir'
try {
  \$port = New-Object System.IO.Ports.SerialPort '$normalizedPort', $safeBaud, 'None', 8, 'One'
  \$port.Encoding = [System.Text.Encoding]::UTF8
  \$port.NewLine = "`n"
  \$port.DtrEnable = $dtrFlag
  \$port.RtsEnable = $dtrFlag
  \$port.ReadTimeout = 100
  \$port.WriteTimeout = 1000
  \$port.Open()
  [Console]::Out.WriteLine('__W2W_OPENED__')
  [Console]::Out.Flush()

  \$buf = New-Object System.Text.StringBuilder
  \$maxBuf = 8192
  \$stop = \$false
  while (\$port.IsOpen -and -not \$stop) {
    try {
      \$chunk = \$port.ReadExisting()
      if (\$chunk -and \$chunk.Length -gt 0) {
        [void]\$buf.Append(\$chunk)
        if (\$chunk.Contains("`n") -or \$buf.Length -ge \$maxBuf) {
          \$text = \$buf.ToString()
          \$idx = \$text.IndexOf("`n")
          while (\$idx -ge 0) {
            \$line = \$text.Substring(0, \$idx).TrimEnd("`r")
            [Console]::Out.WriteLine(\$line)
            [Console]::Out.Flush()
            \$text = \$text.Substring(\$idx + 1)
            \$idx = \$text.IndexOf("`n")
          }
          [void]\$buf.Clear()
          if (\$text.Length -ge \$maxBuf) {
            [Console]::Out.WriteLine(\$text)
            [Console]::Out.Flush()
          } else {
            [void]\$buf.Append(\$text)
          }
        }
      }
    } catch [System.TimeoutException] {
    } catch {
      [Console]::Error.WriteLine("SERIAL_ERR: \$_")
      [Console]::Error.Flush()
      exit 2
    }

    if (Test-Path -LiteralPath \$txDir) {
      \$files = Get-ChildItem -LiteralPath \$txDir -Filter '*.cmd' -File -ErrorAction SilentlyContinue | Sort-Object Name
      foreach (\$f in \$files) {
        \$cmd = ''
        try {
          \$cmd = [System.IO.File]::ReadAllText(\$f.FullName, [System.Text.Encoding]::UTF8).TrimEnd("`r", "`n")
        } catch {
        } finally {
          Remove-Item -LiteralPath \$f.FullName -Force -ErrorAction SilentlyContinue
        }
        if (\$cmd -eq '__W2W_QUIT__') {
          \$stop = \$true
          break
        }
        if (\$cmd.Length -gt 0) {
          try { \$port.WriteLine(\$cmd) } catch {
            [Console]::Error.WriteLine("WRITE_ERR: \$_")
            [Console]::Error.Flush()
          }
        }
      }
    } else {
      break
    }
    Start-Sleep -Milliseconds 25
  }
  if (\$buf.Length -gt 0) {
    [Console]::Out.WriteLine(\$buf.ToString())
    [Console]::Out.Flush()
  }
} catch {
  [Console]::Error.WriteLine("SERIAL_ERR: \$_")
  [Console]::Error.Flush()
  exit 2
} finally {
  if (\$port -and \$port.IsOpen) { \$port.Close() }
  if (\$port) { \$port.Dispose() }
}
''';

    try {
      _activePort = normalizedPort;
      _activeBaud = safeBaud;
      _emitSystem('Opening $normalizedPort at $safeBaud baud...');

      final proc = await Process.start(
        'powershell.exe',
        ['-NoProfile', '-NonInteractive', '-Command', script],
        mode: ProcessStartMode.normal,
      );
      if (_disposed || token != _sessionToken) {
        proc.kill();
        return;
      }
      _process = proc;

      _stdoutSub = proc.stdout
          .transform(const Utf8Decoder(allowMalformed: true))
          .transform(const LineSplitter())
          .listen((line) {
            if (_disposed || token != _sessionToken) return;
            if (line == '__W2W_OPENED__') {
              _setConnected(true);
              _emitSystem(
                'Connected to $normalizedPort @ $safeBaud baud'
                '${enableDtrRts ? ' (DTR/RTS ON)' : ' (no auto-reset)'}.',
              );
              return;
            }
            _emit(SerialLogLine(timestamp: DateTime.now(), text: line));
          });

      _stderrSub = proc.stderr
          .transform(const Utf8Decoder(allowMalformed: true))
          .transform(const LineSplitter())
          .listen((errLine) {
            if (_disposed || token != _sessionToken) return;
            if (errLine.trim().isEmpty) return;
            _emitSystem(errLine, isError: true);
          });

      unawaited(
        proc.exitCode.then((code) {
          if (_disposed || token != _sessionToken) return;
          if (_process == proc) {
            _process = null;
            final wasOpen = _connected;
            _setConnected(false);
            if (wasOpen || code != 0) {
              _emitSystem(
                code == 0
                    ? 'Disconnected from $normalizedPort.'
                    : 'Serial session ended (exit $code). Check cable or close VS Code monitor.',
                isError: code != 0,
              );
            }
          }
        }),
      );
    } catch (e) {
      if (_disposed || token != _sessionToken) return;
      _setConnected(false);
      _emitSystem('Failed to open serial monitor: $e', isError: true);
    }
  }

  Future<void> _writeTxCommand(String line) async {
    final dir = _txDir;
    if (dir == null) throw StateError('TX queue not ready');
    final seq = (++_txSeq).toString().padLeft(8, '0');
    final tmp = File('${dir.path}${Platform.pathSeparator}$seq.tmp');
    final dst = '${dir.path}${Platform.pathSeparator}$seq.cmd';
    await tmp.writeAsString(line, flush: true);
    await tmp.rename(dst);
  }

  Future<void> sendLine(String command) {
    final next = _txChain.then((_) async {
      final proc = _process;
      if (_disposed || proc == null || !_connected) {
        _emitSystem('Not connected to any COM port.', isError: true);
        return;
      }
      final clean = command.replaceAll('\r', '').replaceAll('\n', '');
      try {
        await _writeTxCommand(clean);
        _emit(
          SerialLogLine(
            timestamp: DateTime.now(),
            text: '> ${maskOutgoingCommand(clean)}',
            isTx: true,
          ),
        );
      } catch (e) {
        _emitSystem('Send failed: $e', isError: true);
      }
    });
    _txChain = next.catchError((_) {});
    return next;
  }

  Future<void> disconnect() async {
    ++_sessionToken;
    await _disconnectInternal();
  }

  Future<void> _disconnectInternal() async {
    final proc = _process;
    _process = null;
    if (proc != null) {
      try {
        await _txChain;
        await _writeTxCommand('__W2W_QUIT__');
      } catch (_) {}
      try {
        await proc.exitCode.timeout(const Duration(milliseconds: 800));
      } catch (_) {
        proc.kill();
      }
    }
    final dir = _txDir;
    _txDir = null;
    if (dir != null) {
      try {
        await dir.delete(recursive: true);
      } catch (_) {}
    }
    await _stdoutSub?.cancel();
    await _stderrSub?.cancel();
    _stdoutSub = null;
    _stderrSub = null;
    final wasConnected = _connected;
    final prevPort = _activePort;
    _setConnected(false);
    if (wasConnected && prevPort != null) {
      _emitSystem('Closed $prevPort.');
    }
  }

  void _setConnected(bool value) {
    _connected = value;
    if (!_stateController.isClosed) {
      _stateController.add(value);
    }
  }

  void _emitSystem(String text, {bool isError = false}) {
    _emit(
      SerialLogLine(
        timestamp: DateTime.now(),
        text: text,
        isSystem: true,
        isError: isError,
      ),
    );
  }

  void _emit(SerialLogLine line) {
    if (!_lineController.isClosed) {
      _lineController.add(line);
    }
  }

  void dispose() {
    _disposed = true;
    ++_sessionToken;
    unawaited(_disconnectInternal());
    _lineController.close();
    _stateController.close();
  }
}
