// =====================================================================
// KOMPAS KIBLAT (aplikasi 2.6)
// Arah kiblat dihitung dari lokasi HP (atau kota pilihan di Waktu Sholat)
// ke Ka'bah; arah HP dari sensor magnet + akselerometer (sensors_plus).
// =====================================================================
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:sensors_plus/sensors_plus.dart';

import 'main.dart';
import 'sholat.dart';

const double _kabahLat = 21.422487;
const double _kabahLng = 39.826206;

/// Arah kiblat (derajat dari Utara, searah jarum jam) dari titik [lat],[lng].
double arahKiblat(double lat, double lng) {
  final p1 = lat * math.pi / 180, p2 = _kabahLat * math.pi / 180;
  final dl = (_kabahLng - lng) * math.pi / 180;
  final y = math.sin(dl);
  final x = math.cos(p1) * math.tan(p2) - math.sin(p1) * math.cos(dl);
  return (math.atan2(y, x) * 180 / math.pi + 360) % 360;
}

void _pesan(ScaffoldMessengerState? m, IconData ikon, String teks) {
  m
    ?..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(
      behavior: SnackBarBehavior.floating,
      duration: const Duration(seconds: 4),
      backgroundColor: const Color(0xEE2B2118),
      content: Row(children: [
        Icon(ikon, color: kGold2, size: 20),
        const SizedBox(width: 10),
        Expanded(child: Text(teks, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600))),
      ]),
    ));
}

/// Tombol kompas di beranda: cek lokasi HP, lalu tampilkan kompas kiblat.
Future<void> bukaKompas(BuildContext context) async {
  final pesan = ScaffoldMessenger.maybeOf(context);
  var aktif = true;
  try {
    aktif = await kSholat.invokeMethod<bool>('lokasiAktif') ?? true;
  } catch (_) {}
  if (!aktif) {
    _pesan(pesan, Icons.location_off_rounded, 'Lokasi HP belum aktif. Nyalakan lokasi agar arah kiblat tepat, lalu ketuk kompas lagi.');
    try {
      await kSholat.invokeMethod('bukaLokasi');
    } catch (_) {}
    return;
  }
  var st = await Permission.locationWhenInUse.status;
  if (!st.isGranted) {
    st = await Permission.locationWhenInUse.request();
    if (!st.isGranted) {
      _pesan(pesan, Icons.location_disabled_rounded, 'Izinkan akses lokasi untuk aplikasi Safari Maulid agar arah kiblat bisa dihitung.');
      if (st.isPermanentlyDenied) await openAppSettings();
      return;
    }
  }
  if (!context.mounted) return;
  HapticFeedback.selectionClick();
  showGeneralDialog(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Tutup',
    barrierColor: Colors.black.withValues(alpha: .55),
    transitionDuration: const Duration(milliseconds: 280),
    pageBuilder: (c, a1, a2) => const KompasKiblat(),
    transitionBuilder: (c, anim, a2, child) => FadeTransition(
      opacity: anim,
      child: ScaleTransition(scale: Tween(begin: .85, end: 1.0).animate(CurvedAnimation(parent: anim, curve: Curves.easeOutBack)), child: child),
    ),
  );
}

/// Tombol kompas kecil (di sebelah judul "Menu Utama").
class TombolKompas extends StatelessWidget {
  const TombolKompas({super.key});
  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: () => bukaKompas(context),
        child: Ink(
          padding: const EdgeInsets.fromLTRB(8, 5, 12, 5),
          decoration: BoxDecoration(
            gradient: const LinearGradient(colors: [Color(0xFF8B1A1A), kMaroon]),
            borderRadius: BorderRadius.circular(20),
            boxShadow: [BoxShadow(color: kMaroon.withValues(alpha: .25), blurRadius: 6, offset: const Offset(0, 2))],
          ),
          child: const Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.explore_rounded, color: Color(0xFFE3C77D), size: 19),
            SizedBox(width: 5),
            Text('Kiblat', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 12.5)),
          ]),
        ),
      ),
    );
  }
}

class KompasKiblat extends StatefulWidget {
  const KompasKiblat({super.key});
  @override
  State<KompasKiblat> createState() => _KompasKiblatState();
}

class _KompasKiblatState extends State<KompasKiblat> {
  StreamSubscription? _sAcc, _sMag;
  List<double>? _acc, _mag;
  double? _arahHp; // derajat dari Utara
  double _sin = 0, _cos = 1;
  double? _lat, _lng;
  String _tempat = '';
  bool _cariLokasi = false;
  bool _tanpaSensor = false;
  bool _pas = false;
  Timer? _cekSensor;

  @override
  void initState() {
    super.initState();
    final a = SholatApp.i.atur;
    _lat = (a['lat'] as num?)?.toDouble();
    _lng = (a['lng'] as num?)?.toDouble();
    _tempat = SholatApp.i.lokasi;
    _mulaiSensor();
    _perbaruiLokasi();
  }

  Future<void> _perbaruiLokasi() async {
    // kota dipilih manual di Waktu Sholat: pakai kota itu, jangan diganti
    if (!SholatApp.i.auto && _lat != null) return;
    setState(() => _cariLokasi = true);
    final ok = await SholatApp.i.perbaruiLokasi(diam: true);
    if (!mounted) return;
    final a = SholatApp.i.atur;
    setState(() {
      _cariLokasi = false;
      if (ok || _lat == null) {
        _lat = (a['lat'] as num?)?.toDouble() ?? _lat;
        _lng = (a['lng'] as num?)?.toDouble() ?? _lng;
        _tempat = SholatApp.i.lokasi;
      }
    });
  }

  void _mulaiSensor() {
    try {
      _sAcc = accelerometerEventStream(samplingPeriod: SensorInterval.uiInterval).listen((e) {
        final a = _acc;
        _acc = a == null ? [e.x, e.y, e.z] : [a[0] * .8 + e.x * .2, a[1] * .8 + e.y * .2, a[2] * .8 + e.z * .2];
      }, onError: (_) {});
      _sMag = magnetometerEventStream(samplingPeriod: SensorInterval.uiInterval).listen((e) {
        final m = _mag;
        _mag = m == null ? [e.x, e.y, e.z] : [m[0] * .75 + e.x * .25, m[1] * .75 + e.y * .25, m[2] * .75 + e.z * .25];
        _hitungArah();
      }, onError: (_) {
        if (mounted) setState(() => _tanpaSensor = true);
      });
    } catch (_) {
      _tanpaSensor = true;
    }
    _cekSensor = Timer(const Duration(seconds: 3), () {
      if (mounted && _arahHp == null) setState(() => _tanpaSensor = true);
    });
  }

  /// Sama dengan SensorManager.getRotationMatrix + getOrientation (azimuth).
  void _hitungArah() {
    final a = _acc, m = _mag;
    if (a == null || m == null) return;
    final ax = a[0], ay = a[1], az = a[2];
    final ex = m[0], ey = m[1], ez = m[2];
    var hx = ey * az - ez * ay, hy = ez * ax - ex * az, hz = ex * ay - ey * ax;
    final nh = math.sqrt(hx * hx + hy * hy + hz * hz);
    if (nh < 0.1) return;
    hx /= nh;
    hy /= nh;
    hz /= nh;
    final na = math.sqrt(ax * ax + ay * ay + az * az);
    if (na < 0.1) return;
    final gx = ax / na, gy = ay / na, gz = az / na;
    final my = gz * hx - gx * hz;
    final az0 = math.atan2(hy, my); // radian dari Utara
    // penghalus sudut (tanpa lompatan 359° → 0°)
    _sin = _sin * .85 + math.sin(az0) * .15;
    _cos = _cos * .85 + math.cos(az0) * .15;
    final arah = (math.atan2(_sin, _cos) * 180 / math.pi + 360) % 360;
    final kib = _kiblat;
    final pas = kib != null && _selisih(kib, arah).abs() <= 4;
    if (pas && !_pas) HapticFeedback.mediumImpact();
    if (!mounted) return;
    setState(() {
      _arahHp = arah;
      _pas = pas;
      _tanpaSensor = false;
    });
  }

  double? get _kiblat => (_lat == null || _lng == null) ? null : arahKiblat(_lat!, _lng!);

  /// Selisih sudut a - b dalam rentang -180..180.
  double _selisih(double a, double b) => ((a - b + 540) % 360) - 180;

  @override
  void dispose() {
    _sAcc?.cancel();
    _sMag?.cancel();
    _cekSensor?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    final ukuran = math.min(mq.size.width - 96, 280.0);
    final kib = _kiblat;
    final arah = _arahHp ?? 0;
    final beda = kib == null ? null : _selisih(kib, arah);
    String petunjuk;
    if (_tanpaSensor) {
      petunjuk = 'Sensor kompas HP tidak terdeteksi. Gunakan arah ${kib?.toStringAsFixed(0) ?? '-'}° dari Utara.';
    } else if (kib == null) {
      petunjuk = 'Mencari lokasi Anda…';
    } else if (_pas) {
      petunjuk = 'Sudah menghadap kiblat';
    } else {
      petunjuk = 'Putar ${beda! > 0 ? 'ke kanan' : 'ke kiri'} ${beda.abs().toStringAsFixed(0)}°';
    }
    final hijau = const Color(0xFF2ECC71);
    return MediaQuery(
      data: mq.copyWith(textScaler: mq.textScaler.clamp(maxScaleFactor: 1.15)),
      child: Center(
        child: Material(
          color: Colors.transparent,
          child: Container(
            width: math.min(mq.size.width - 40, 360),
            padding: const EdgeInsets.fromLTRB(18, 14, 18, 18),
            decoration: BoxDecoration(
              gradient: const LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0xFF5A0D0D), Color(0xFF2A0505)]),
              borderRadius: BorderRadius.circular(28),
              border: Border.all(color: (_pas ? hijau : kGold2).withValues(alpha: .6), width: 1.5),
              boxShadow: [BoxShadow(color: (_pas ? hijau : Colors.black).withValues(alpha: _pas ? .45 : .4), blurRadius: 30, spreadRadius: 2)],
            ),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Row(children: [
                const Icon(Icons.explore_rounded, color: Color(0xFFE3C77D), size: 22),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text('Arah Kiblat', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w900, fontSize: 18)),
                ),
                IconButton(
                  tooltip: 'Tutup',
                  visualDensity: VisualDensity.compact,
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.close_rounded, color: Colors.white70),
                ),
              ]),
              const SizedBox(height: 6),
              SizedBox(
                width: ukuran,
                height: ukuran + 18,
                child: Stack(alignment: Alignment.topCenter, children: [
                  // penunjuk arah HP (tetap di atas)
                  Positioned(
                    top: 0,
                    child: Icon(Icons.arrow_drop_down_rounded, size: 34, color: _pas ? hijau : const Color(0xFFE3C77D)),
                  ),
                  Positioned(
                    top: 18,
                    child: Transform.rotate(
                      angle: -arah * math.pi / 180,
                      child: CustomPaint(
                        size: Size.square(ukuran),
                        painter: _Piringan(kiblat: kib, pas: _pas),
                      ),
                    ),
                  ),
                  // angka di tengah
                  Positioned(
                    top: 18 + ukuran / 2 - 34,
                    child: SizedBox(
                      width: 120,
                      child: Column(children: [
                        Text(kib == null ? '--°' : '${kib.toStringAsFixed(0)}°',
                            style: TextStyle(color: _pas ? hijau : Colors.white, fontSize: 30, fontWeight: FontWeight.w900, height: 1)),
                        const SizedBox(height: 4),
                        const Text('dari Utara', textAlign: TextAlign.center, style: TextStyle(color: Colors.white60, fontSize: 11.5)),
                      ]),
                    ),
                  ),
                ]),
              ),
              const SizedBox(height: 12),
              AnimatedContainer(
                duration: const Duration(milliseconds: 250),
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                decoration: BoxDecoration(
                  color: _pas ? hijau.withValues(alpha: .18) : Colors.white.withValues(alpha: .08),
                  borderRadius: BorderRadius.circular(30),
                ),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Icon(_pas ? Icons.check_circle_rounded : (_tanpaSensor ? Icons.sensors_off_rounded : Icons.screen_rotation_alt_rounded),
                      size: 18, color: _pas ? hijau : const Color(0xFFE3C77D)),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(petunjuk,
                        textAlign: TextAlign.center,
                        style: TextStyle(color: _pas ? hijau : Colors.white, fontWeight: FontWeight.w800, fontSize: 13.5)),
                  ),
                ]),
              ),
              const SizedBox(height: 10),
              Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                Icon(_cariLokasi ? Icons.my_location_rounded : Icons.place_rounded, size: 14, color: Colors.white60),
                const SizedBox(width: 4),
                Flexible(
                  child: Text(_cariLokasi ? 'Memperbarui lokasi…' : _tempat,
                      maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white70, fontSize: 12)),
                ),
              ]),
              const SizedBox(height: 6),
              const Text('Letakkan HP mendatar, jauhkan dari magnet/besi. Bila arah melenceng, gerakkan HP membentuk angka 8.',
                  textAlign: TextAlign.center, style: TextStyle(color: Colors.white54, fontSize: 11, height: 1.35)),
            ]),
          ),
        ),
      ),
    );
  }
}

/// Piringan kompas: cincin emas, garis derajat, huruf arah, dan Ka'bah di arah kiblat.
class _Piringan extends CustomPainter {
  final double? kiblat;
  final bool pas;
  _Piringan({required this.kiblat, required this.pas});

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.width / 2;
    const emas = Color(0xFFE3C77D);
    final hijau = const Color(0xFF2ECC71);

    // latar piringan
    canvas.drawCircle(
      c,
      r,
      Paint()
        ..shader = const RadialGradient(colors: [Color(0xFF3B0909), Color(0xFF1E0303)]).createShader(Rect.fromCircle(center: c, radius: r)),
    );
    canvas.drawCircle(c, r - 1.5, Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3
      ..color = (pas ? hijau : emas).withValues(alpha: .85));
    canvas.drawCircle(c, r * .62, Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..color = emas.withValues(alpha: .25));

    // garis derajat
    for (var d = 0; d < 360; d += 5) {
      final besar = d % 30 == 0;
      final a = (d - 90) * math.pi / 180;
      final r1 = r - 8, r2 = r - (besar ? 20 : 13);
      canvas.drawLine(
        c + Offset(math.cos(a), math.sin(a)) * r1,
        c + Offset(math.cos(a), math.sin(a)) * r2,
        Paint()
          ..strokeWidth = besar ? 2 : 1
          ..color = (d == 0 ? const Color(0xFFFF6B6B) : Colors.white).withValues(alpha: besar ? .8 : .35),
      );
    }

    // huruf arah (U T S B)
    const huruf = {0: 'U', 90: 'T', 180: 'S', 270: 'B'};
    huruf.forEach((d, h) {
      final a = (d - 90) * math.pi / 180;
      final p = c + Offset(math.cos(a), math.sin(a)) * (r - 36);
      final tp = TextPainter(
        text: TextSpan(text: h, style: TextStyle(color: d == 0 ? const Color(0xFFFF6B6B) : Colors.white, fontWeight: FontWeight.w900, fontSize: r * .13)),
        textDirection: TextDirection.ltr,
      )..layout();
      canvas.save();
      canvas.translate(p.dx, p.dy);
      canvas.rotate(d * math.pi / 180);
      tp.paint(canvas, Offset(-tp.width / 2, -tp.height / 2));
      canvas.restore();
    });

    final k = kiblat;
    if (k == null) return;
    final a = (k - 90) * math.pi / 180;
    final arahV = Offset(math.cos(a), math.sin(a));

    // jarum kiblat dari tengah ke Ka'bah
    final ujung = c + arahV * (r * .66);
    final warna = pas ? hijau : emas;
    canvas.drawLine(c + arahV * (r * .3), ujung, Paint()
      ..strokeWidth = 4
      ..strokeCap = StrokeCap.round
      ..shader = LinearGradient(colors: [warna.withValues(alpha: 0), warna]).createShader(Rect.fromPoints(c, ujung)));

    // Ka'bah di cincin
    final pk = c + arahV * (r * .8);
    final s = r * .17;
    canvas.save();
    canvas.translate(pk.dx, pk.dy);
    canvas.rotate(k * math.pi / 180);
    if (pas) {
      canvas.drawCircle(Offset.zero, s * 1.1, Paint()..color = hijau.withValues(alpha: .35)..maskFilter = const MaskFilter.blur(BlurStyle.normal, 8));
    }
    final kotak = RRect.fromRectAndRadius(Rect.fromCenter(center: Offset.zero, width: s * 1.25, height: s * 1.35), Radius.circular(s * .12));
    canvas.drawRRect(kotak, Paint()..color = const Color(0xFF111111));
    canvas.drawRRect(kotak, Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2
      ..color = emas);
    canvas.drawRect(Rect.fromCenter(center: Offset(0, -s * .28), width: s * 1.25, height: s * .2), Paint()..color = emas);
    canvas.drawRect(Rect.fromCenter(center: Offset(s * .22, s * .3), width: s * .28, height: s * .42), Paint()..color = emas.withValues(alpha: .9));
    canvas.restore();

    // titik tengah
    canvas.drawCircle(c, 5, Paint()..color = warna);
  }

  @override
  bool shouldRepaint(_Piringan o) => o.kiblat != kiblat || o.pas != pas;
}
