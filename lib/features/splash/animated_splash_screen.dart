import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

/// Menampilkan splash animasi lalu berpindah ke [next] dengan transisi fade.
class SplashGate extends StatefulWidget {
  const SplashGate({super.key, required this.next});
  final Widget next;

  @override
  State<SplashGate> createState() => _SplashGateState();
}

class _SplashGateState extends State<SplashGate> {
  bool _done = false;

  @override
  Widget build(BuildContext context) => AnimatedSwitcher(
    duration: const Duration(milliseconds: 450),
    child: _done
        ? KeyedSubtree(key: const ValueKey('next'), child: widget.next)
        : AnimatedSplashScreen(
            key: const ValueKey('splash'),
            onFinished: () {
              if (mounted) setState(() => _done = true);
            },
          ),
  );
}

class AnimatedSplashScreen extends StatefulWidget {
  const AnimatedSplashScreen({super.key, required this.onFinished});
  final VoidCallback onFinished;

  static const duration = Duration(milliseconds: 5000);

  @override
  State<AnimatedSplashScreen> createState() => _AnimatedSplashScreenState();
}

class _AnimatedSplashScreenState extends State<AnimatedSplashScreen>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  final _world = _SplashWorld.instance;
  bool _finished = false;

  @override
  void initState() {
    super.initState();
    _controller =
        AnimationController(vsync: this, duration: AnimatedSplashScreen.duration)
          ..addStatusListener((status) {
            if (status == AnimationStatus.completed) _finish();
          })
          ..forward();
  }

  void _finish() {
    if (_finished) return;
    _finished = true;
    widget.onFinished();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _finish,
      child: Scaffold(
        backgroundColor: _SplashColors.navy,
        body: AnimatedBuilder(
          animation: _controller,
          builder: (context, _) {
            final t = _controller.value * 5.0;
            return LayoutBuilder(
              builder: (context, box) {
                final size = box.biggest;
                return Stack(
                  fit: StackFit.expand,
                  children: [
                    CustomPaint(painter: _RidePainter(_world, t)),
                    _BrandLayer(t: t, size: size),
                    IgnorePointer(
                      child: ColoredBox(
                        color: Colors.black.withValues(
                          alpha: 1 - _ease(_seg(t, 0, 0.25)),
                        ),
                      ),
                    ),
                  ],
                );
              },
            );
          },
        ),
      ),
    );
  }
}

class _SplashColors {
  static const navy = Color(0xFF0D1B2A);
  static const road = Color(0xFF172E3D);
  static const cream = Color(0xFFF5EBD5);
  static const cyan = Color(0xFF00BCD4);
}

double _seg(double t, double a, double b) => ((t - a) / (b - a)).clamp(0.0, 1.0);
double _ease(double t) => 1 - math.pow(1 - t.clamp(0.0, 1.0), 3).toDouble();

const double _rideEnd = 3.1;

/// Lapisan logo, teks, dan loading bar yang muncul setelah perjalanan.
class _BrandLayer extends StatelessWidget {
  const _BrandLayer({required this.t, required this.size});
  final double t;
  final Size size;

  @override
  Widget build(BuildContext context) {
    final logoP = _ease(_seg(t, _rideEnd + 0.1, _rideEnd + 1.0));
    final titleP = _ease(_seg(t, _rideEnd + 0.7, _rideEnd + 1.4));
    final tagP = _ease(_seg(t, _rideEnd + 1.0, _rideEnd + 1.7));
    final barP = _ease(_seg(t, _rideEnd + 1.0, 4.95));
    final unit = size.width / 1080;
    final logoSize = math.min(size.width * 0.8, size.height * 0.42);
    return IgnorePointer(
      child: Stack(
        children: [
          Align(
            alignment: const Alignment(0, -0.1),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Opacity(
                  opacity: logoP,
                  child: Transform.scale(
                    scale: 0.88 + 0.12 * logoP,
                    child: SizedBox.square(
                      dimension: logoSize,
                      child: ClipPath(
                        clipper: _CircleClipper(),
                        child: Image.asset(
                          'assets/branding/liverride-app-icon.png',
                          fit: BoxFit.cover,
                          filterQuality: FilterQuality.high,
                        ),
                      ),
                    ),
                  ),
                ),
                SizedBox(height: 18 * unit),
                Opacity(
                  opacity: titleP,
                  child: Transform.translate(
                    offset: Offset(0, (1 - titleP) * 36 * unit),
                    child: Text(
                      'LiveRide',
                      style: GoogleFonts.poppins(
                        fontSize: 112 * unit,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                        height: 1.15,
                      ),
                    ),
                  ),
                ),
                Opacity(
                  opacity: tagP * 0.9,
                  child: Transform.translate(
                    offset: Offset(0, (1 - tagP) * 28 * unit),
                    child: Text(
                      'Touring bareng, tetap terhubung',
                      textAlign: TextAlign.center,
                      style: GoogleFonts.poppins(
                        fontSize: 42 * unit,
                        fontWeight: FontWeight.w500,
                        color: _SplashColors.cyan,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (titleP > 0)
            Positioned(
              left: 0,
              right: 0,
              bottom: size.height * 0.1,
              child: Center(
                child: Container(
                  width: 400 * unit,
                  height: 8 * unit.clamp(0.5, 2.0),
                  decoration: BoxDecoration(
                    color: const Color(0xFF284655),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  alignment: Alignment.centerLeft,
                  child: FractionallySizedBox(
                    widthFactor: barP,
                    child: Container(
                      decoration: BoxDecoration(
                        color: _SplashColors.cyan,
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _CircleClipper extends CustomClipper<Path> {
  @override
  Path getClip(Size size) => Path()
    ..addOval(
      Rect.fromCircle(
        center: size.center(Offset.zero),
        radius: size.width * 0.408,
      ),
    );

  @override
  bool shouldReclip(covariant CustomClipper<Path> oldClipper) => false;
}

/// Data statis dunia (jalur jalan, pohon) yang dihitung sekali.
class _SplashWorld {
  _SplashWorld._() {
    final ys = <double>[];
    for (double y = 3900; y > 200; y -= 3) {
      ys.add(y);
    }
    n = ys.length;
    px = Float64List(n);
    py = Float64List(n);
    arc = Float64List(n);
    for (var i = 0; i < n; i++) {
      final y = ys[i];
      py[i] = y;
      px[i] = roadX(y);
      if (i > 0) {
        arc[i] = arc[i - 1] + math.sqrt(
          math.pow(px[i] - px[i - 1], 2) + math.pow(py[i] - py[i - 1], 2),
        );
      }
    }
    total = arc[n - 1];

    roadPath = Path()..moveTo(px[0], py[0]);
    for (var i = 1; i < n; i++) {
      roadPath.lineTo(px[i], py[i]);
    }
    for (final side in const [-1.0, 1.0]) {
      final p = Path();
      for (var i = 0; i < n; i++) {
        final a = math.max(0, i - 1), b = math.min(n - 1, i + 1);
        var dx = px[b] - px[a], dy = py[b] - py[a];
        final len = math.sqrt(dx * dx + dy * dy) + 1e-6;
        final nx = -dy / len, ny = dx / len;
        final x = px[i] + side * nx * 100, y = py[i] + side * ny * 100;
        i == 0 ? p.moveTo(x, y) : p.lineTo(x, y);
      }
      edgePaths.add(p);
    }
    var acc = 0.0;
    var drawing = false;
    for (var i = 0; i < n - 1; i++) {
      acc += arc[i + 1] - arc[i];
      final on = (acc ~/ 70) % 2 == 0;
      if (on) {
        if (!drawing) dashPath.moveTo(px[i], py[i]);
        dashPath.lineTo(px[i + 1], py[i + 1]);
        drawing = true;
      } else {
        drawing = false;
      }
    }

    final rng = math.Random(7);
    for (var i = 0; i < 900; i++) {
      final y = rng.nextDouble() * worldH;
      final side = rng.nextBool() ? -1.0 : 1.0;
      final off = (170 + rng.nextDouble() * 530) * side;
      final r = 14 + rng.nextDouble() * 32;
      final shade = 0.6 + rng.nextDouble() * 0.4;
      trees.add(
        _Tree(
          roadX(y) + off,
          y,
          r,
          Color.fromARGB(
            255,
            (12 * shade).round(),
            (60 * shade + 20).round(),
            (70 * shade + 25).round(),
          ),
          Color.fromARGB(
            255,
            (12 * shade + 4).round(),
            (60 * shade + 42).round(),
            (70 * shade + 47).round(),
          ),
        ),
      );
    }
    trees.sort((a, b) => a.y.compareTo(b.y));
  }

  static final instance = _SplashWorld._();

  static const double worldW = 1500;
  static const double worldH = 4300;

  static double roadX(double y) =>
      750 + 260 * math.sin(y / 380) + 90 * math.sin(y / 150 + 1);

  late final int n;
  late final Float64List px, py, arc;
  late final double total;
  late final Path roadPath;
  final edgePaths = <Path>[];
  final dashPath = Path();
  final trees = <_Tree>[];

  int _indexFor(double s) {
    var lo = 0, hi = n - 1;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (arc[mid] < s) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    return lo;
  }

  ({double x, double y}) pointAt(double s) {
    s = s.clamp(0.0, total - 1);
    final i = math.max(1, _indexFor(s));
    final f = (s - arc[i - 1]) / math.max(1e-6, arc[i] - arc[i - 1]);
    return (
      x: px[i - 1] + (px[i] - px[i - 1]) * f,
      y: py[i - 1] + (py[i] - py[i - 1]) * f,
    );
  }

  /// Arah gerak dalam radian (0 = menghadap atas, positif = searah jarum jam).
  double headingAt(double s) {
    final a = pointAt(s);
    final b = pointAt(math.min(s + 12, total - 1));
    return math.atan2(b.x - a.x, -(b.y - a.y));
  }
}
class _Tree {
  const _Tree(this.x, this.y, this.r, this.color, this.highlight);
  final double x, y, r;
  final Color color, highlight;
}

class _RidePainter extends CustomPainter {
  _RidePainter(this.world, this.t);
  final _SplashWorld world;
  final double t;

  @override
  void paint(Canvas canvas, Size size) {
    if (t >= _rideEnd + 1.0) return;
    final scale = size.width / 1080;
    final viewH = size.height / scale;
    final u = _seg(t, 0, _rideEnd);
    final prog = (u * u * (3 - 2 * u)) * 0.35 + u * 0.65;
    final s = 40 + prog * world.total * 0.8;
    final m = world.pointAt(s);
    final heading = world.headingAt(s);

    final camX = (750 + 0.75 * (m.x - 750) - 540).clamp(
      0.0,
      _SplashWorld.worldW - 1080,
    );
    final camY = (m.y - viewH * 0.6).clamp(0.0, _SplashWorld.worldH - viewH);

    canvas.save();
    canvas.clipRect(Offset.zero & size);
    canvas.scale(scale);
    canvas.translate(-camX, -camY);

    // pepohonan
    final tp = Paint();
    for (final tr in world.trees) {
      if (tr.y < camY - 80 || tr.y > camY + viewH + 80) continue;
      if (tr.x < camX - 80 || tr.x > camX + 1160) continue;
      canvas.drawCircle(Offset(tr.x, tr.y), tr.r, tp..color = tr.color);
      canvas.drawOval(
        Rect.fromLTRB(
          tr.x - tr.r * .55,
          tr.y - tr.r * .6,
          tr.x + tr.r * .35,
          tr.y + tr.r * .3,
        ),
        tp..color = tr.highlight,
      );
    }

    // jalan
    canvas.drawPath(
      world.roadPath,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 230
        ..strokeJoin = StrokeJoin.round
        ..strokeCap = StrokeCap.round
        ..isAntiAlias = true
        ..color = _SplashColors.road,
    );
    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 7
      ..strokeJoin = StrokeJoin.round
      ..isAntiAlias = true
      ..color = _SplashColors.cream;
    for (final e in world.edgePaths) {
      canvas.drawPath(e, line);
    }
    canvas.drawPath(world.dashPath, line);

    // jejak rute cyan
    final k0 = world._indexFor(math.max(0, s - 1600));
    final k1 = world._indexFor(s);
    if (k1 - k0 > 2) {
      final trail = Path()..moveTo(world.px[k0], world.py[k0]);
      for (var i = k0 + 1; i <= k1; i++) {
        trail.lineTo(world.px[i], world.py[i]);
      }
      Paint stroke(double w, Color c, {double blur = 0}) => Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = w
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..blendMode = BlendMode.plus
        ..color = c
        ..maskFilter = blur > 0 ? MaskFilter.blur(BlurStyle.normal, blur) : null;
      canvas.drawPath(
        trail,
        stroke(16, _SplashColors.cyan.withValues(alpha: 0.9), blur: 18),
      );
      canvas.drawPath(
        trail,
        stroke(16, _SplashColors.cyan.withValues(alpha: 0.55)),
      );
      canvas.drawPath(
        trail,
        stroke(5, const Color(0xFFAAF5FF).withValues(alpha: 0.9)),
      );
    }

    // cahaya lampu depan
    final gx = m.x + math.sin(heading) * 190;
    final gy = m.y - math.cos(heading) * 190;
    canvas.drawCircle(
      Offset(gx, gy),
      330,
      Paint()
        ..blendMode = BlendMode.plus
        ..shader = const RadialGradient(
          colors: [Color(0xFF283728), Color(0x00000000)],
        ).createShader(Rect.fromCircle(center: Offset(gx, gy), radius: 330)),
    );

    // motor
    final bikeOpacity = 1 - _ease(_seg(t, _rideEnd, _rideEnd + 0.6));
    if (bikeOpacity > 0) {
      canvas.saveLayer(
        null,
        Paint()..color = Colors.white.withValues(alpha: bikeOpacity),
      );
      canvas.save();
      canvas.translate(m.x, m.y);
      canvas.rotate(heading);
      canvas.scale(2.4);
      canvas.translate(-50, -110);
      _paintBike(canvas);
      canvas.restore();
      canvas.restore();
    }
    canvas.restore();

    // tepi memudar (vignette)
    canvas.save();
    canvas.translate(size.width / 2, size.height / 2);
    canvas.scale(size.width / 2, size.height / (2 * math.sqrt(0.85)));
    canvas.drawRect(
      Rect.fromLTRB(-3, -3, 3, 3),
      Paint()
        ..shader = RadialGradient(
          colors: [
            _SplashColors.navy.withValues(alpha: 0),
            _SplashColors.navy.withValues(alpha: 0),
            _SplashColors.navy.withValues(alpha: 0.2),
            _SplashColors.navy.withValues(alpha: 0.5),
            _SplashColors.navy.withValues(alpha: 0.97),
          ],
          stops: const [0, 0.28, 0.46, 0.64, 0.88],
        ).createShader(Rect.fromCircle(center: Offset.zero, radius: 1)),
    );
    canvas.restore();

    // transisi ke latar navy untuk logo
    final cover = _ease(_seg(t, _rideEnd - 0.2, _rideEnd + 0.7));
    if (cover > 0) {
      canvas.drawRect(
        Offset.zero & size,
        Paint()..color = _SplashColors.navy.withValues(alpha: cover),
      );
    }
  }

  // Koordinat desain motor: 100 lebar x 220 tinggi, depan di y kecil.
  void _paintBike(Canvas c) {
    const dark = Color(0xFF081620);
    const cy = Color(0xFF00BCD4);
    const cyd = Color(0xFF008CA0);
    const jk = Color(0xFF1B3A4B);
    const jkh = Color(0xFF2E647D);
    const helmet = Color(0xFFF5EBD5);

    void fillStroke(Path p, Color fill, [Color? stroke, double w = 0]) {
      c.drawPath(p, Paint()..color = fill..isAntiAlias = true);
      if (stroke != null && w > 0) {
        c.drawPath(
          p,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = w
            ..color = stroke
            ..isAntiAlias = true,
        );
      }
    }

    void rr(double x0, double y0, double x1, double y1, double r, Color fill,
        [Color? stroke, double w = 0]) {
      fillStroke(
        Path()..addRRect(
          RRect.fromLTRBR(x0, y0, x1, y1, Radius.circular(r)),
        ),
        fill,
        stroke,
        w,
      );
    }

    void oval(double x0, double y0, double x1, double y1, Color fill,
        [Color? stroke, double w = 0]) {
      fillStroke(
        Path()..addOval(Rect.fromLTRB(x0, y0, x1, y1)),
        fill,
        stroke,
        w,
      );
    }

    void ln(double x0, double y0, double x1, double y1, Color col, double w) {
      c.drawLine(
        Offset(x0, y0),
        Offset(x1, y1),
        Paint()
          ..color = col
          ..strokeWidth = w
          ..strokeCap = StrokeCap.butt
          ..isAntiAlias = true,
      );
    }

    // bayangan
    c.drawOval(
      Rect.fromLTRB(26, 24, 80, 205),
      Paint()
        ..color = Colors.black.withValues(alpha: 0.35)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4),
    );
    // roda
    rr(44, 6, 56, 54, 5, dark, cy, 1);
    rr(41, 158, 59, 216, 7, dark, cy, 1);
    ln(50, 44, 50, 72, const Color(0xFF5A8291), 4);
    // tas samping
    rr(20, 118, 38, 178, 6, cyd, dark, 1.5);
    rr(62, 118, 80, 178, 6, cyd, dark, 1.5);
    rr(23, 124, 35, 140, 3, cy);
    rr(65, 124, 77, 140, 3, cy);
    // bodi
    fillStroke(
      Path()
        ..moveTo(50, 34)
        ..lineTo(62, 58)
        ..lineTo(65, 98)
        ..lineTo(59, 122)
        ..lineTo(41, 122)
        ..lineTo(35, 98)
        ..lineTo(38, 58)
        ..close(),
      cy,
      dark,
      1,
    );
    oval(36, 62, 64, 74, const Color(0xFFB4F0F8));
    oval(44, 40, 56, 52, const Color(0xFFFFEB96));
    // tangki dan jok
    oval(39, 80, 61, 124, cyd, dark, 1);
    rr(40, 118, 60, 170, 8, dark, jkh, 1);
    ln(46, 207, 54, 207, const Color(0xFFFF6B35), 4);
    // lutut
    oval(30, 100, 44, 124, jk, dark, 1);
    oval(56, 100, 70, 124, jk, dark, 1);
    // stang dan spion
    ln(12, 78, 88, 78, dark, 5);
    oval(5, 62, 18, 72, cy, dark, 1);
    oval(82, 62, 95, 72, cy, dark, 1);
    ln(12, 78, 12, 68, dark, 2);
    ln(88, 78, 88, 68, dark, 2);
    // torso dan ransel
    oval(33, 82, 67, 134, jk, dark, 1.2);
    ln(50, 86, 50, 128, cy, 2.5);
    rr(40, 126, 60, 156, 7, const Color(0xFF0E2834), cy, 1);
    // lengan
    ln(38, 94, 16, 79, jk, 9);
    ln(62, 94, 84, 79, jk, 9);
    ln(38, 94, 16, 79, jkh, 2);
    ln(62, 94, 84, 79, jkh, 2);
    oval(8, 73, 22, 85, cy, dark, 1);
    oval(78, 73, 92, 85, cy, dark, 1);
    // helm
    oval(36, 78, 64, 108, helmet, dark, 1.5);
    c.drawArc(
      Rect.fromLTRB(36, 78, 64, 108),
      215 * math.pi / 180,
      110 * math.pi / 180,
      true,
      Paint()..color = const Color(0xFF0A1E2D),
    );
    ln(50, 84, 50, 106, cy, 3);
  }

  @override
  bool shouldRepaint(covariant _RidePainter old) => old.t != t;
}
