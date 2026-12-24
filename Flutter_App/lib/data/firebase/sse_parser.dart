import 'dart:convert';

/// Parsed Server-Sent Event emitted by Firebase RTDB REST streaming.
class SseEvent {
  final String event; // put | patch | keep-alive | cancel | auth_revoked
  final String rawData;
  final String? path;
  final dynamic data;

  const SseEvent({
    required this.event,
    required this.rawData,
    this.path,
    this.data,
  });

  bool get isPut => event == 'put';
  bool get isPatch => event == 'patch';
  bool get isKeepAlive => event == 'keep-alive';
  bool get isCancel => event == 'cancel';
  bool get isAuthRevoked => event == 'auth_revoked';

  @override
  String toString() => 'SseEvent($event, path=$path)';
}

/// Incremental parser for Firebase RTDB `text/event-stream` responses.
class SseParser {
  String _buffer = '';
  String _currentEvent = 'message';
  final List<String> _dataLines = [];

  /// Feeds an arbitrary chunk of decoded UTF-8 text and returns all completed events.
  List<SseEvent> addChunk(String chunk) {
    _buffer += chunk;
    final events = <SseEvent>[];

    while (true) {
      final idxN = _buffer.indexOf('\n');
      final idxR = _buffer.indexOf('\r');
      int newlineIdx = -1;
      int consume = 1;

      if (idxN == -1 && idxR == -1) {
        break;
      } else if (idxR != -1 && (idxN == -1 || idxR < idxN)) {
        newlineIdx = idxR;
        consume = (idxR + 1 < _buffer.length && _buffer[idxR + 1] == '\n')
            ? 2
            : 1;
      } else {
        newlineIdx = idxN;
        consume = 1;
      }

      // If '\r' is the very last character in the buffer, wait for next chunk
      // in case '\n' follows.
      if (idxR == _buffer.length - 1 && idxN == -1) {
        break;
      }

      final line = _buffer.substring(0, newlineIdx);
      _buffer = _buffer.substring(newlineIdx + consume);

      final dispatched = _processLine(line);
      if (dispatched != null) events.add(dispatched);
    }

    return events;
  }

  /// Flushes any remaining buffered line when stream closes.
  List<SseEvent> close() {
    final events = <SseEvent>[];
    if (_buffer.isNotEmpty) {
      final ev = _processLine(_buffer);
      _buffer = '';
      if (ev != null) events.add(ev);
    }
    if (_dataLines.isNotEmpty || _currentEvent != 'message') {
      final ev = _dispatch();
      if (ev != null) events.add(ev);
    }
    return events;
  }

  SseEvent? _processLine(String line) {
    if (line.isEmpty) {
      return _dispatch();
    }
    if (line.startsWith(':')) {
      return null; // SSE comment
    }
    final colonIdx = line.indexOf(':');
    final field = colonIdx == -1 ? line : line.substring(0, colonIdx);
    var value = colonIdx == -1 ? '' : line.substring(colonIdx + 1);
    if (value.startsWith(' ')) {
      value = value.substring(1);
    }

    if (field == 'event') {
      _currentEvent = value.trim();
    } else if (field == 'data') {
      _dataLines.add(value);
    }
    return null;
  }

  SseEvent? _dispatch() {
    final event = _currentEvent;
    final rawData = _dataLines.join('\n');
    _currentEvent = 'message';
    _dataLines.clear();

    if (rawData.isEmpty && event == 'message') return null;

    String? path;
    dynamic parsedData;
    if ((event == 'put' || event == 'patch') && rawData.isNotEmpty) {
      try {
        final decoded = jsonDecode(rawData);
        if (decoded is Map) {
          path = decoded['path']?.toString();
          parsedData = decoded['data'];
        }
      } catch (_) {
        // Keep rawData if malformed JSON appears.
      }
    }

    return SseEvent(
      event: event,
      rawData: rawData,
      path: path,
      data: parsedData,
    );
  }
}
