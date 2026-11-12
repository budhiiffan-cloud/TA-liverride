import 'dart:async';

class LatestSampleSender<T> {
  LatestSampleSender({
    required this.send,
    required this.onState,
    this.delays = const [
      Duration(seconds: 1),
      Duration(seconds: 2),
      Duration(seconds: 4),
    ],
  });
  final Future<void> Function(T) send;
  final void Function(String) onState;
  final List<Duration> delays;
  T? _pending;
  bool _running = false;
  bool _closed = false;
  Timer? _retry;
  Timer? _slow;
  Completer<void>? _waiting;
  void add(T sample) {
    if (_closed) return;
    _pending = sample;
    if (!_running) unawaited(_drain());
  }

  Future<void> _drain() async {
    _running = true;
    try {
      while (!_closed && _pending != null) {
        var sample = _pending as T;
        _pending = null;
        for (var attempt = 0; !_closed; attempt++) {
          try {
            onState('Mengirim posisi…');
            _slow = Timer(const Duration(seconds: 10), () {
              if (!_closed) onState('Pengiriman lambat; menunggu server.');
            });
            try {
              await send(sample);
            } finally {
              _slow?.cancel();
            }
            if (!_closed) onState('Posisi berhasil terkirim');
            break;
          } catch (_) {
            if (_closed) break;
            if (attempt >= delays.length) {
              onState('Pengiriman gagal. Menunggu sampel GPS berikutnya.');
              _pending = null;
              break;
            }
            onState('Pengiriman terganggu. Mencoba kembali…');
            final waiting = Completer<void>();
            _waiting = waiting;
            _retry = Timer(delays[attempt], () {
              if (!waiting.isCompleted) waiting.complete();
            });
            await waiting.future;
            _waiting = null;
            if (_pending != null) {
              sample = _pending as T;
              _pending = null;
            }
          }
        }
      }
    } finally {
      _running = false;
    }
  }

  void close() {
    _closed = true;
    _pending = null;
    _retry?.cancel();
    _slow?.cancel();
    final waiting = _waiting;
    if (waiting != null && !waiting.isCompleted) waiting.complete();
  }
}
