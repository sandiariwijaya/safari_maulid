// =====================================================================
// WAKTU SHOLAT, ADZAN & IKLAN KALENDER (aplikasi 2.3)
// Perhitungan & penjadwalan adzan ada di Android (tool/android/Sholat.kt),
// sehingga adzan & pengingat waktu istimewa tetap muncul walau aplikasi ditutup.
// =====================================================================
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart' show HeadlessInAppWebView, InAppWebViewSettings, URLRequest, WebUri;
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'main.dart';

const MethodChannel kSholat = MethodChannel('safarimaulid/sholat');

const List<(String, String, IconData)> kWaktu = [
  ('imsak', 'Imsak', Icons.nights_stay_outlined),
  ('subuh', 'Subuh', Icons.brightness_4_outlined),
  ('terbit', 'Terbit', Icons.wb_sunny_outlined),
  ('dhuha', 'Dhuha', Icons.light_mode_outlined),
  ('dzuhur', 'Dzuhur', Icons.light_mode_rounded),
  ('ashar', 'Ashar', Icons.wb_cloudy_outlined),
  ('maghrib', 'Maghrib', Icons.brightness_6_outlined),
  ('isya', 'Isya', Icons.dark_mode_rounded),
];
const Set<String> kWaktuAdzan = {'subuh', 'dzuhur', 'ashar', 'maghrib', 'isya'};
String namaWaktu(String k) => kWaktu.firstWhere((w) => w.$1 == k, orElse: () => (k, k, Icons.schedule)).$2;

/// Kota pilihan bila lokasi HP tidak bisa dipakai.
const List<(String, double, double)> kKota = [
  ('Kota Madiun', -7.6298, 111.5239),
  ('Kab. Madiun (Caruban)', -7.5462, 111.6541),
  ('Magetan', -7.6493, 111.3381),
  ('Ngawi', -7.4039, 111.4461),
  ('Ponorogo', -7.8651, 111.4696),
  ('Pacitan', -8.2047, 111.0912),
  ('Nganjuk', -7.6051, 111.9035),
  ('Kediri', -7.8166, 112.0114),
  ('Surabaya', -7.2575, 112.7521),
  ('Malang', -7.9666, 112.6326),
  ('Solo', -7.5755, 110.8243),
  ('Yogyakarta', -7.7956, 110.3695),
  ('Semarang', -6.9667, 110.4167),
  ('Bandung', -6.9175, 107.6191),
  ('Jakarta', -6.2088, 106.8456),
];

String dua(int n) => n.toString().padLeft(2, '0');

/// Pasaran Jawa (Legi, Pahing, Pon, Wage, Kliwon). 13 Agustus 2026 = Kamis Pahing.
String pasaranJawa(DateTime t) {
  const p = ['Legi', 'Pahing', 'Pon', 'Wage', 'Kliwon'];
  final n = DateTime.utc(t.year, t.month, t.day).difference(DateTime.utc(2026, 8, 13)).inDays;
  return p[((1 + n) % 5 + 5) % 5];
}

/// Jadwal Safari mendatang -> disimpan Android untuk pengingat walau aplikasi ditutup.
Future<void> simpanJadwalNotif(List<Map<String, dynamic>> akan) async {
  try {
    final ringkas = [
      for (final e in akan.take(60))
        {
          't': '${e['tanggal']}',
          'n': '${e['nama_tempat'] ?? ''}'.trim(),
          'a': '${e['alamat'] ?? ''}'.trim(),
          'h': '${e['hijriah'] ?? ''}'.trim(),
        },
    ];
    await kSholat.invokeMethod('simpanJadwal', jsonEncode(ringkas));
  } catch (_) {}
}
String jamMenit(int m) => '${dua((m ~/ 60) % 24)}:${dua(m % 60)}';

/// Data & pengaturan waktu sholat (disimpan di Android agar bisa dipakai saat aplikasi ditutup).
class SholatApp extends ChangeNotifier {
  SholatApp._();
  static final SholatApp i = SholatApp._();

  Map<String, dynamic> atur = {};
  Map<String, int> hariIni = {};
  Map<String, int> besok = {};
  bool memuatLokasi = false;
  bool siap = false;

  bool get adzan => atur['adzan'] != false;
  String get suara => (atur['suara'] ?? 'adzan').toString();
  bool get istimewa => atur['istimewa'] != false;
  bool get tembus => atur['tembus'] != false; // adzan tetap bunyi saat HP senyap
  /// adzan / notif / diam untuk satu waktu sholat
  String suaraWaktu(String w) {
    final sw = atur['sw'];
    final v = sw is Map ? '${sw[w] ?? ''}' : '';
    return (v == 'adzan' || v == 'notif' || v == 'diam') ? v : suara;
  }

  void ubahSuaraWaktu(String w, String v) {
    final m = Map<String, dynamic>.from(atur['sw'] is Map ? atur['sw'] as Map : const {});
    m[w] = v;
    final ww = Map<String, dynamic>.from(atur['w'] is Map ? atur['w'] as Map : const {});
    ww[w] = true;
    simpan({'sw': m, 'w': ww, if (!adzan) 'adzan': true});
  }
  bool get jadwal => atur['jadwal'] != false;
  bool get auto => atur['auto'] != false;
  int get jamIstimewa => (atur['jamIstimewa'] as num?)?.toInt() ?? 360;
  String get lokasi => (atur['nama'] ?? 'Kota Madiun').toString();
  bool aktif(String w) => (atur['w'] is Map) ? (atur['w'][w] == true) : kWaktuAdzan.contains(w);
  int koreksi(String w) => (atur['kor'] is Map) ? ((atur['kor'][w] as num?)?.toInt() ?? 0) : 0;

  Future<void> _muatAtur() async {
    try {
      final s = await kSholat.invokeMethod<String>('atur');
      final j = jsonDecode(s ?? '{}');
      if (j is Map) atur = Map<String, dynamic>.from(j);
    } catch (_) {}
  }

  Future<Map<String, int>> hitung(DateTime t) async {
    try {
      final r = await kSholat.invokeMethod<Map>('hitung', {'y': t.year, 'm': t.month, 'd': t.day});
      return {for (final e in (r ?? const {}).entries) '${e.key}': (e.value as num).toInt()};
    } catch (_) {
      return {};
    }
  }

  Future<void> segarkan() async {
    final n = DateTime.now();
    hariIni = await hitung(n);
    besok = await hitung(n.add(const Duration(days: 1)));
    siap = true;
    notifyListeners();
  }

  /// Dipanggil sekali saat aplikasi dibuka.
  Future<void> mulai() async {
    await _muatAtur();
    await segarkan();
    try {
      final p = await SharedPreferences.getInstance();
      if (!(p.getBool('sholat_izin_awal') ?? false)) {
        await p.setBool('sholat_izin_awal', true);
        await Permission.notification.request();
      }
    } catch (_) {}
    if (auto && await Permission.locationWhenInUse.isGranted) {
      await perbaruiLokasi(diam: true);
    }
    try {
      await kSholat.invokeMethod('jadwalkan');
    } catch (_) {}
  }

  Future<void> simpan(Map<String, dynamic> ubah) async {
    atur.addAll(ubah);
    notifyListeners();
    try {
      await kSholat.invokeMethod('simpanAtur', jsonEncode(ubah));
    } catch (_) {}
    await segarkan();
  }

  void ubahWaktu(String w, bool on) {
    final m = Map<String, dynamic>.from(atur['w'] is Map ? atur['w'] as Map : const {});
    m[w] = on;
    simpan({'w': m});
  }

  void ubahKoreksi(String w, int nilai) {
    final m = Map<String, dynamic>.from(atur['kor'] is Map ? atur['kor'] as Map : const {});
    m[w] = nilai.clamp(-15, 15);
    simpan({'kor': m});
  }

  /// true = lokasi berhasil diperbarui.
  Future<bool> perbaruiLokasi({bool diam = false}) async {
    if (memuatLokasi) return false;
    if (!diam) {
      final st = await Permission.locationWhenInUse.request();
      if (!st.isGranted) return false;
    }
    memuatLokasi = true;
    notifyListeners();
    try {
      final r = await kSholat.invokeMethod<Map>('lokasi').timeout(const Duration(seconds: 40));
      if (r != null) {
        atur['lat'] = r['lat'];
        atur['lng'] = r['lng'];
        atur['nama'] = r['nama'];
        memuatLokasi = false;
        await segarkan();
        return true;
      }
    } catch (_) {}
    memuatLokasi = false;
    notifyListeners();
    return false;
  }

  /// Waktu sholat berikutnya (tanpa imsak, terbit & dhuha): (kode, DateTime)
  (String, DateTime)? berikutnya() {
    final n = DateTime.now();
    final awal = DateTime(n.year, n.month, n.day);
    for (final (hari, data) in [(0, hariIni), (1, besok)]) {
      for (final w in ['subuh', 'dzuhur', 'ashar', 'maghrib', 'isya']) {
        final m = data[w];
        if (m == null) continue;
        final t = awal.add(Duration(days: hari, minutes: m));
        if (t.isAfter(n)) return (w, t);
      }
    }
    return null;
  }
}

/// Jadwal waktu istimewa 90 hari (dari halaman web) -> disimpan Android untuk notifikasi offline.
Future<void> tanganiHariJadwal(List<dynamic> args) async {
  try {
    final daftar = (args.isNotEmpty && args.first is List) ? args.first as List : args;
    await kSholat.invokeMethod('simpanIstimewa', jsonEncode(daftar));
  } catch (_) {}
}

String sisaWaktu(Duration d) {
  final j = d.inHours, m = d.inMinutes % 60;
  if (j > 0) return '$j jam $m menit lagi';
  if (m > 0) return '$m menit lagi';
  return 'sebentar lagi';
}

// ---------------------------------------------------------------------
// Pita kecil di halaman depan: waktu sholat berikutnya
// ---------------------------------------------------------------------
class PitaSholat extends StatefulWidget {
  final Tema tema;
  const PitaSholat({super.key, required this.tema});
  @override
  State<PitaSholat> createState() => _PitaSholatState();
}

class _PitaSholatState extends State<PitaSholat> {
  Timer? _t;
  int _hari = DateTime.now().day;

  @override
  void initState() {
    super.initState();
    _t = Timer.periodic(const Duration(seconds: 20), (_) {
      if (!mounted) return;
      if (DateTime.now().day != _hari) {
        _hari = DateTime.now().day;
        SholatApp.i.segarkan();
      }
      setState(() {});
    });
  }

  @override
  void dispose() {
    _t?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.tema;
    return ListenableBuilder(
      listenable: SholatApp.i,
      builder: (context, _) {
        final s = SholatApp.i;
        final b = s.berikutnya();
        if (!s.siap || b == null) return const SizedBox.shrink();
        return Material(
          color: t.gelap,
          child: InkWell(
            onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const HalamanSholat())),
            child: SizedBox(
              height: 36,
              child: Row(children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  child: Icon(Icons.access_time_filled_rounded, color: t.aksen, size: 19),
                ),
                Expanded(
                  child: Text.rich(
                    TextSpan(children: [
                      TextSpan(text: '${namaWaktu(b.$1)} ${dua(b.$2.hour)}:${dua(b.$2.minute)}', style: TextStyle(color: t.aksen, fontWeight: FontWeight.w900)),
                      TextSpan(text: '  ·  ${sisaWaktu(b.$2.difference(DateTime.now()))}  ·  ${s.lokasi}'),
                    ]),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600, fontSize: 12.5),
                  ),
                ),
                Container(
                  margin: const EdgeInsets.symmetric(horizontal: 8),
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(color: t.aksen, borderRadius: BorderRadius.circular(20)),
                  child: Text('Jadwal →', style: TextStyle(color: t.gelap, fontWeight: FontWeight.w800, fontSize: 11.5)),
                ),
              ]),
            ),
          ),
        );
      },
    );
  }
}

// ---------------------------------------------------------------------
// Halaman Waktu Sholat
// ---------------------------------------------------------------------
class HalamanSholat extends StatefulWidget {
  const HalamanSholat({super.key});
  @override
  State<HalamanSholat> createState() => _HalamanSholatState();
}

class _HalamanSholatState extends State<HalamanSholat> with WidgetsBindingObserver {
  Timer? _t;
  int _geser = 0; // 0 = hari ini, -1 kemarin, 1 besok ...
  Map<String, int> _lain = {};
  Map<String, dynamic> _status = {};

  static const _hari = ['Senin', 'Selasa', 'Rabu', 'Kamis', "Jum'at", 'Sabtu', 'Ahad'];
  static const _bulan = ['Januari', 'Februari', 'Maret', 'April', 'Mei', 'Juni', 'Juli', 'Agustus', 'September', 'Oktober', 'November', 'Desember'];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _t = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
    _awal();
  }

  Future<void> _awal() async {
    await SholatApp.i.segarkan();
    await _cekStatus();
    if (!(await Permission.locationWhenInUse.isGranted) && mounted) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          icon: const Icon(Icons.my_location_rounded),
          title: const Text('Pakai lokasi HP?'),
          content: const Text('Agar jadwal sholat sesuai tempat Anda berada, aplikasi perlu izin lokasi. '
              'Lokasi hanya dipakai di HP untuk menghitung waktu sholat, tidak dikirim ke mana pun.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Pilih kota saja')),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Izinkan')),
          ],
        ),
      );
      if (ok == true) {
        await _perbaruiLokasi();
      } else if (ok == false && mounted) {
        _pilihKota();
      }
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _cekStatus();
  }

  Future<void> _cekStatus() async {
    try {
      final r = await kSholat.invokeMethod<Map>('status');
      if (mounted && r != null) setState(() => _status = {for (final e in r.entries) '${e.key}': e.value});
    } catch (_) {}
  }

  Future<void> _gantiHari(int arah) async {
    final g = _geser + arah;
    final m = g == 0 ? <String, int>{} : await SholatApp.i.hitung(DateTime.now().add(Duration(days: g)));
    if (mounted) setState(() { _geser = g; _lain = m; });
  }

  Future<void> _perbaruiLokasi() async {
    final ok = await SholatApp.i.perbaruiLokasi();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      behavior: SnackBarBehavior.floating,
      content: Text(ok
          ? 'Lokasi diperbarui: ${SholatApp.i.lokasi}'
          : 'Lokasi belum bisa diambil. Nyalakan GPS / lokasi HP, atau pilih kota.'),
    ));
    if (_geser != 0) _gantiHari(0);
    _cekStatus();
  }

  void _pilihKota() {
    showModalBottomSheet(
      context: context,
      showDragHandle: true,
      backgroundColor: kCream,
      builder: (c) => SafeArea(
        child: ListView(shrinkWrap: true, children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Text('Pilih kota', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: kInk)),
          ),
          for (final k in kKota)
            ListTile(
              dense: true,
              leading: const Icon(Icons.location_city_rounded),
              title: Text(k.$1),
              onTap: () {
                Navigator.pop(c);
                SholatApp.i.simpan({'lat': k.$2, 'lng': k.$3, 'nama': k.$1, 'auto': false});
              },
            ),
        ]),
      ),
    );
  }

  Future<void> _pilihJamIstimewa() async {
    final j = SholatApp.i.jamIstimewa;
    final t = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: j ~/ 60, minute: j % 60),
      helpText: 'Jam pengingat waktu istimewa',
      builder: (c, w) => MediaQuery(data: MediaQuery.of(c).copyWith(alwaysUse24HourFormat: true), child: w!),
    );
    if (t != null) SholatApp.i.simpan({'jamIstimewa': t.hour * 60 + t.minute});
  }

  Future<void> _tes() async {
    final st = await Permission.notification.request();
    if (!st.isGranted) {
      _cekStatus();
      return;
    }
    try {
      await kSholat.invokeMethod('tes', 'dzuhur');
    } catch (_) {}
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
      behavior: SnackBarBehavior.floating,
      content: Text('Notifikasi tes dikirim. Usap notifikasi atau ketuk "Hentikan adzan" untuk menghentikan suara.'),
    ));
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _t?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(listenable: SholatApp.i, builder: (context, _) => _bangun(context));
  }

  Widget _bangun(BuildContext context) {
    final s = SholatApp.i;
    final t = Atur.i.tema;
    final now = DateTime.now();
    final tgl = now.add(Duration(days: _geser));
    final data = _geser == 0 ? s.hariIni : _lain;
    final b = s.berikutnya();
    final kodeBerikut = (_geser == 0 && b != null && b.$2.day == now.day) ? b.$1 : null;

    Widget kartu(Widget child, {EdgeInsets? pad}) => Container(
          margin: const EdgeInsets.fromLTRB(12, 0, 12, 12),
          padding: pad ?? const EdgeInsets.all(4),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: const Color(0xFFE8DCC6)),
          ),
          child: child,
        );

    // ---------- kepala ----------
    final kepala = Container(
      margin: const EdgeInsets.fromLTRB(12, 12, 12, 12),
      padding: const EdgeInsets.fromLTRB(16, 14, 10, 14),
      decoration: BoxDecoration(
        gradient: LinearGradient(colors: [t.terang, t.utama, t.gelap], begin: Alignment.topLeft, end: Alignment.bottomRight),
        borderRadius: BorderRadius.circular(18),
        boxShadow: [BoxShadow(color: t.gelap.withValues(alpha: .3), blurRadius: 14, offset: const Offset(0, 6))],
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(Icons.location_on_rounded, color: t.aksen, size: 18),
          const SizedBox(width: 4),
          Expanded(
            child: Text(s.lokasi, maxLines: 2, overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 14)),
          ),
          s.memuatLokasi
              ? const Padding(padding: EdgeInsets.all(12), child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white)))
              : IconButton(
                  tooltip: 'Perbarui lokasi',
                  onPressed: _perbaruiLokasi,
                  icon: Icon(Icons.my_location_rounded, color: t.aksen),
                ),
          IconButton(
            tooltip: 'Pilih kota',
            onPressed: _pilihKota,
            icon: Icon(Icons.location_city_rounded, color: t.aksen),
          ),
        ]),
        const SizedBox(height: 4),
        if (b != null) ...[
          Text('Menuju ${namaWaktu(b.$1)}', style: TextStyle(color: t.aksen, fontWeight: FontWeight.w800, fontSize: 13, letterSpacing: .5)),
          Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
            Text('${dua(b.$2.hour)}:${dua(b.$2.minute)}',
                style: const TextStyle(color: Colors.white, fontSize: 40, fontWeight: FontWeight.w900, height: 1.05)),
            const SizedBox(width: 10),
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Text(() {
                final d = b.$2.difference(now);
                return '− ${dua(d.inHours)}:${dua(d.inMinutes % 60)}:${dua(d.inSeconds % 60)}';
              }(), style: const TextStyle(color: Color(0xFFF1DCD2), fontSize: 16, fontWeight: FontWeight.w700, fontFeatures: [FontFeature.tabularFigures()])),
            ),
          ]),
        ],
      ]),
    );

    // ---------- pilihan tanggal ----------
    final tanggal = Padding(
      padding: const EdgeInsets.fromLTRB(4, 0, 4, 4),
      child: Row(children: [
        IconButton(onPressed: () => _gantiHari(-1), icon: const Icon(Icons.chevron_left_rounded)),
        Expanded(
          child: InkWell(
            onTap: _geser == 0 ? null : () => _gantiHari(-_geser),
            child: Column(children: [
              Text(_geser == 0 ? 'Hari ini' : (_geser == 1 ? 'Besok' : (_geser == -1 ? 'Kemarin' : 'Ketuk untuk kembali ke hari ini')),
                  style: TextStyle(color: t.utama, fontWeight: FontWeight.w800, fontSize: 12)),
              Text('${_hari[tgl.weekday - 1]}, ${tgl.day} ${_bulan[tgl.month - 1]} ${tgl.year}',
                  style: const TextStyle(color: kInk, fontWeight: FontWeight.w700, fontSize: 15)),
            ]),
          ),
        ),
        IconButton(onPressed: () => _gantiHari(1), icon: const Icon(Icons.chevron_right_rounded)),
      ]),
    );

    // ---------- daftar waktu ----------
    final daftar = Column(children: [
      for (final w in kWaktu)
        Builder(builder: (context) {
          final m = data[w.$1];
          final berikut = w.$1 == kodeBerikut;
          final bisaNotif = w.$1 != 'dhuha';
          final on = s.adzan && s.aktif(w.$1);
          return Container(
            margin: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            decoration: BoxDecoration(
              color: berikut ? t.utama : (kWaktuAdzan.contains(w.$1) ? Colors.transparent : const Color(0xFFFBF5E8)),
              borderRadius: BorderRadius.circular(12),
            ),
            child: ListTile(
              dense: true,
              visualDensity: const VisualDensity(vertical: -2),
              leading: Icon(w.$3, color: berikut ? t.aksen : t.utama),
              title: Text(w.$2,
                  style: TextStyle(fontWeight: kWaktuAdzan.contains(w.$1) ? FontWeight.w800 : FontWeight.w600, fontSize: 15.5, color: berikut ? Colors.white : kInk)),
              trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                Text(m == null ? '--:--' : jamMenit(m),
                    style: TextStyle(fontWeight: FontWeight.w900, fontSize: 19, color: berikut ? Colors.white : kInk, fontFeatures: const [FontFeature.tabularFigures()])),
                const SizedBox(width: 4),
                if (kWaktuAdzan.contains(w.$1))
                  PopupMenuButton<String>(
                    tooltip: 'Suara ${w.$2}',
                    onSelected: (v) {
                      if (v == 'mati') {
                        s.ubahWaktu(w.$1, false);
                      } else {
                        s.ubahSuaraWaktu(w.$1, v);
                      }
                    },
                    itemBuilder: (c) => [
                      for (final o in const [
                        ('adzan', 'Adzan', Icons.volume_up_rounded),
                        ('notif', 'Nada notifikasi', Icons.notifications_active_rounded),
                        ('diam', 'Senyap (getar)', Icons.vibration_rounded),
                        ('mati', 'Matikan', Icons.notifications_off_outlined),
                      ])
                        PopupMenuItem(
                          value: o.$1,
                          child: Row(children: [
                            Icon(o.$3, color: t.utama, size: 20),
                            const SizedBox(width: 10),
                            Expanded(child: Text(o.$2)),
                            if ((o.$1 == 'mati' && !on) || (on && o.$1 == s.suaraWaktu(w.$1))) Icon(Icons.check_rounded, color: t.utama, size: 18),
                          ]),
                        ),
                    ],
                    child: Padding(
                      padding: const EdgeInsets.all(10),
                      child: Icon(
                        !on
                            ? Icons.notifications_off_outlined
                            : switch (s.suaraWaktu(w.$1)) {
                                'adzan' => Icons.volume_up_rounded,
                                'diam' => Icons.vibration_rounded,
                                _ => Icons.notifications_active_rounded,
                              },
                        color: berikut ? t.aksen : (on ? t.utama : kMuted),
                      ),
                    ),
                  )
                else if (bisaNotif)
                  IconButton(
                    tooltip: on ? 'Matikan pengingat ${w.$2}' : 'Nyalakan pengingat ${w.$2}',
                    onPressed: () {
                      if (!s.adzan) s.simpan({'adzan': true});
                      s.ubahWaktu(w.$1, !s.aktif(w.$1) || !s.adzan);
                    },
                    icon: Icon(
                      on ? (kWaktuAdzan.contains(w.$1) && s.suara == 'adzan' ? Icons.volume_up_rounded : Icons.notifications_active_rounded) : Icons.notifications_off_outlined,
                      color: berikut ? t.aksen : (on ? t.utama : kMuted),
                    ),
                  )
                else
                  const SizedBox(width: 48),
              ]),
            ),
          );
        }),
    ]);

    // ---------- peringatan izin ----------
    final peringatan = <Widget>[
      if (_status['notif'] == false)
        _Peringatan(ikon: Icons.notifications_off_rounded, teks: 'Notifikasi aplikasi masih mati, adzan tidak akan muncul.', tombol: 'Nyalakan', onTap: () async {
          final st = await Permission.notification.request();
          if (!st.isGranted) await kSholat.invokeMethod('bukaNotif');
          _cekStatus();
        }),
      if (s.adzan && _status['tepat'] == false)
        _Peringatan(ikon: Icons.alarm_off_rounded, teks: 'Izinkan "Alarm & pengingat" agar adzan berbunyi tepat waktu.', tombol: 'Izinkan', onTap: () => kSholat.invokeMethod('bukaIzinAlarm')),
      if (s.adzan && _status['baterai'] == false)
        _Peringatan(ikon: Icons.battery_alert_rounded, teks: 'Disarankan: pilih "Tidak dibatasi / Jangan optimalkan" untuk Safari Maulid di pengaturan baterai, agar adzan tidak terlambat.', tombol: 'Buka', onTap: () => kSholat.invokeMethod('bukaBaterai')),
    ];

    // ---------- pengaturan ----------
    final pengaturan = kartu(Column(children: [
      SwitchListTile(
        value: s.adzan,
        onChanged: (v) async {
          if (v) await Permission.notification.request();
          s.simpan({'adzan': v});
          _cekStatus();
        },
        secondary: Icon(Icons.campaign_rounded, color: t.utama),
        title: const Text('Notifikasi & suara adzan', style: TextStyle(fontWeight: FontWeight.w700)),
        subtitle: const Text('Tetap berbunyi walau aplikasi ditutup'),
      ),
      if (s.adzan) ...[
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
          child: SegmentedButton<String>(
            // memilih di sini = menerapkan ke semua waktu sholat

            segments: const [
              ButtonSegment(value: 'adzan', label: Text('Adzan'), icon: Icon(Icons.volume_up_rounded)),
              ButtonSegment(value: 'notif', label: Text('Nada'), icon: Icon(Icons.notifications_rounded)),
              ButtonSegment(value: 'diam', label: Text('Senyap'), icon: Icon(Icons.vibration_rounded)),
            ],
            selected: {s.suara},
            showSelectedIcon: false,
            onSelectionChanged: (v) => s.simpan({'suara': v.first, 'sw': <String, dynamic>{}}),
          ),
        ),
        const Padding(
          padding: EdgeInsets.fromLTRB(16, 0, 16, 6),
          child: Text('Pilihan di atas berlaku untuk semua waktu. Untuk mengatur per waktu, ketuk ikon di samping jam (Subuh, Dzuhur, Ashar, Maghrib, Isya).',
              style: TextStyle(color: kMuted, fontSize: 11.5)),
        ),
        SwitchListTile(
          dense: true,
          value: s.tembus,
          onChanged: (v) => s.simpan({'tembus': v}),
          secondary: Icon(Icons.notifications_paused_rounded, color: t.utama),
          title: const Text('Adzan tetap berbunyi saat HP senyap', style: TextStyle(fontWeight: FontWeight.w700)),
          subtitle: const Text('Memakai volume alarm HP'),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: OutlinedButton.icon(
            style: OutlinedButton.styleFrom(foregroundColor: t.utama),
            onPressed: _tes,
            icon: const Icon(Icons.play_circle_outline_rounded),
            label: const Text('Tes suara'),
          ),
        ),
        if (_status['adzan'] == false && s.suara == 'adzan')
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Text('Suara adzan memakai nada alarm HP.', style: TextStyle(color: kMuted, fontSize: 12)),
          ),
      ],
      const Divider(height: 1),
      SwitchListTile(
        value: s.auto,
        onChanged: (v) {
          s.simpan({'auto': v});
          if (v) _perbaruiLokasi();
        },
        secondary: Icon(Icons.gps_fixed_rounded, color: t.utama),
        title: const Text('Perbarui lokasi otomatis', style: TextStyle(fontWeight: FontWeight.w700)),
        subtitle: const Text('Setiap aplikasi dibuka, jadwal mengikuti lokasi Anda'),
      ),
      const Divider(height: 1),
      SwitchListTile(
        value: s.istimewa,
        onChanged: (v) async {
          if (v) await Permission.notification.request();
          s.simpan({'istimewa': v});
        },
        secondary: Icon(Icons.star_rounded, color: t.utama),
        title: const Text('Pengingat waktu istimewa', style: TextStyle(fontWeight: FontWeight.w700)),
        subtitle: const Text('Muncul walau aplikasi tidak dibuka'),
      ),
      const Divider(height: 1),
      SwitchListTile(
        value: s.jadwal,
        onChanged: (v) async {
          if (v) await Permission.notification.request();
          s.simpan({'jadwal': v});
        },
        secondary: Icon(Icons.event_available_rounded, color: t.utama),
        title: const Text('Pengingat jadwal Safari Maulid', style: TextStyle(fontWeight: FontWeight.w700)),
        subtitle: const Text('H-1 & hari H, walau aplikasi tidak dibuka'),
      ),
      if (s.istimewa || s.jadwal)
        ListTile(
          leading: const SizedBox(width: 24),
          title: const Text('Jam pengingat'),
          trailing: Text(jamMenit(s.jamIstimewa), style: TextStyle(fontWeight: FontWeight.w800, color: t.utama, fontSize: 16)),
          onTap: _pilihJamIstimewa,
        ),
    ]));

    final koreksi = kartu(Theme(
      data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
      child: ExpansionTile(
        leading: Icon(Icons.tune_rounded, color: t.utama),
        title: const Text('Koreksi waktu (menit)', style: TextStyle(fontWeight: FontWeight.w700)),
        subtitle: const Text('Bila ingin disamakan dengan masjid setempat'),
        children: [
          for (final w in kWaktu)
            ListTile(
              dense: true,
              title: Text(w.$2, style: const TextStyle(fontWeight: FontWeight.w600)),
              trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                IconButton(onPressed: () => s.ubahKoreksi(w.$1, s.koreksi(w.$1) - 1), icon: const Icon(Icons.remove_circle_outline)),
                SizedBox(
                  width: 34,
                  child: Text(s.koreksi(w.$1) > 0 ? '+${s.koreksi(w.$1)}' : '${s.koreksi(w.$1)}',
                      textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
                ),
                IconButton(onPressed: () => s.ubahKoreksi(w.$1, s.koreksi(w.$1) + 1), icon: const Icon(Icons.add_circle_outline)),
              ]),
            ),
        ],
      ),
    ));

    return Scaffold(
      appBar: AppBar(title: const Text('Waktu Sholat')),
      body: ListView(padding: EdgeInsets.only(bottom: 16 + MediaQuery.of(context).padding.bottom), children: [
        kepala,
        ...peringatan,
        kartu(Column(children: [tanggal, daftar, const SizedBox(height: 6)])),
        pengaturan,
        koreksi,
        const Padding(
          padding: EdgeInsets.symmetric(horizontal: 20),
          child: Text(
            'Waktu dihitung di HP dengan standar Kemenag RI (Subuh 20°, Isya 18°, ihtiyath 2 menit). '
            'Usap notifikasi untuk menghentikan suara adzan.',
            textAlign: TextAlign.center,
            style: TextStyle(color: kMuted, fontSize: 11.5),
          ),
        ),
      ]),
    );
  }
}

class _Peringatan extends StatelessWidget {
  final IconData ikon;
  final String teks;
  final String tombol;
  final VoidCallback onTap;
  const _Peringatan({required this.ikon, required this.teks, required this.tombol, required this.onTap});
  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 0, 12, 10),
      padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
      decoration: BoxDecoration(
        color: const Color(0xFFFFF3E0),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFFFB74D)),
      ),
      child: Row(children: [
        Icon(ikon, color: const Color(0xFFE65100)),
        const SizedBox(width: 10),
        Expanded(child: Text(teks, style: const TextStyle(fontSize: 12.5, color: kInk))),
        TextButton(onPressed: onTap, child: Text(tombol, style: const TextStyle(fontWeight: FontWeight.w800))),
      ]),
    );
  }
}

// ---------------------------------------------------------------------
// IKLAN KALENDER (data dari api.php?r=iklan, diatur di Admin › Pengaturan)
// ---------------------------------------------------------------------
bool _iklanSudah = false;

bool _benar(dynamic v) => v == true || v == 1 || v == '1' || v == 'true';

/// Ambil data iklan dari web (maks. 8 detik). Hasilnya disimpan agar iklan tetap
/// bisa tampil saat internet lambat/terputus.
Future<Map<String, dynamic>?> _dataIklan() async {
  final p = await SharedPreferences.getInstance();
  try {
    final hc = HttpClient()..connectionTimeout = const Duration(seconds: 6);
    hc.userAgent = kUaHttp;
    final req = await hc.getUrl(Uri.parse('${kWeb}api.php?r=iklan&t=${DateTime.now().millisecondsSinceEpoch ~/ 60000}'));
    final res = await req.close().timeout(const Duration(seconds: 8));
    final body = await res.transform(utf8.decoder).join().timeout(const Duration(seconds: 8));
    hc.close(force: true);
    final j = jsonDecode(body);
    if (j is Map && j['data'] is Map) {
      final d = Map<String, dynamic>.from(j['data'] as Map);
      await p.setString('cache_iklan', jsonEncode(d));
      return d;
    }
  } catch (_) {}
  // tidak bisa mengambil data terbaru: iklan tidak ditampilkan (data lama bisa saja sudah dimatikan admin)
  return null;
}

/// Gambar iklan: alamat internet biasa, atau data:image/... (hasil ambil lewat WebView).
final Map<String, MemoryImage> _gambarMemori = {};
ImageProvider gambarIklan(String g) {
  if (g.startsWith('data:')) {
    return _gambarMemori.putIfAbsent(g, () => MemoryImage(base64Decode(g.substring(g.indexOf(',') + 1))));
  }
  return NetworkImage(g, headers: kHeaderGambar);
}

/// Cadangan bila permintaan langsung ditolak proteksi hosting: data & gambar iklan diambil
/// lewat WebView tersembunyi (lolos verifikasi seperti browser biasa).
Future<Map<String, dynamic>?> _iklanLewatWeb() async {
  final selesai = Completer<Map<String, dynamic>?>();
  final hw = HeadlessInAppWebView(
    initialUrlRequest: URLRequest(url: WebUri('${kWeb}api.php?r=iklan&w=${DateTime.now().millisecondsSinceEpoch}')),
    initialSettings: InAppWebViewSettings(javaScriptEnabled: true, domStorageEnabled: true, applicationNameForUserAgent: kUa),
    onLoadStop: (c, url) async {
      if (selesai.isCompleted) return;
      try {
        final teks = await c.evaluateJavascript(source: 'document.body ? document.body.innerText : ""');
        final j = jsonDecode('$teks');
        if (j is! Map || j['data'] is! Map) return;
        final d = Map<String, dynamic>.from(j['data'] as Map);
        final urls = [for (final g in (d['gambar'] as List? ?? const [])) '$g'.replaceFirst('http://', 'https://')];
        final r = await c.callAsyncJavaScript(functionBody: '''
          const hasil = [];
          for (const u of urls) {
            try {
              const b = await (await fetch(u, {credentials: 'include'})).blob();
              hasil.push(await new Promise((ok) => { const f = new FileReader(); f.onload = () => ok(f.result); f.onerror = () => ok(''); f.readAsDataURL(b); }));
            } catch (e) { hasil.push(''); }
          }
          return hasil;''', arguments: {'urls': urls});
        final daftar = [for (final x in (r?.value as List? ?? const [])) if ('$x'.startsWith('data:image')) '$x'];
        d['_gambar'] = daftar;
        if (!selesai.isCompleted) selesai.complete(d);
      } catch (_) {
        // masih halaman verifikasi hosting: tunggu pengalihan berikutnya
      }
    },
  );
  try {
    await hw.run();
    return await selesai.future.timeout(const Duration(seconds: 25), onTimeout: () => null);
  } catch (_) {
    return null;
  } finally {
    try {
      await hw.dispose();
    } catch (_) {}
  }
}

Future<bool> _bisaDimuat(BuildContext context, String g) async {
  var gagal = false;
  try {
    await precacheImage(gambarIklan(g), context, onError: (e, st) => gagal = true).timeout(const Duration(seconds: 8));
  } catch (_) {
    gagal = true;
  }
  return !gagal;
}

Future<void> tampilkanIklan(BuildContext context) async {
  if (_iklanSudah) return;
  _iklanSudah = true;
  try {
    var d = await _dataIklan();
    Map<String, dynamic>? lewatWeb;
    if (d == null) {
      lewatWeb = await _iklanLewatWeb();
      d = lewatWeb;
    }
    if (d == null) {
      _iklanSudah = false; // coba lagi saat aplikasi dibuka berikutnya
      return;
    }
    if (!_benar(d['aktif'])) return;
    var gambar = [
      for (final g in (d['gambar'] as List? ?? const []))
        if ('$g'.isNotEmpty) '$g'.startsWith('http://') && !'$g'.contains('localhost') ? '$g'.replaceFirst('http://', 'https://') : '$g'
    ];
    if (lewatWeb != null) gambar = [for (final g in (lewatWeb['_gambar'] as List? ?? const [])) '$g'];
    if (gambar.isEmpty || !context.mounted) return;
    // muat gambar pertama dulu agar iklan tidak tampil kosong
    var ok = await _bisaDimuat(context, gambar.first);
    if (!ok && lewatWeb == null && context.mounted) {
      lewatWeb = await _iklanLewatWeb();
      final g2 = [for (final g in (lewatWeb?['_gambar'] as List? ?? const [])) '$g'];
      if (g2.isNotEmpty && context.mounted) {
        gambar = g2;
        ok = await _bisaDimuat(context, gambar.first);
      }
    }
    if (!ok) {
      _iklanSudah = false;
      return;
    }
    final data = d;
    // tunggu sampai halaman depan benar-benar tampil (mis. selesai dialog izin / animasi)
    for (var i = 0; i < 40; i++) {
      if (!context.mounted) return;
      if (ModalRoute.of(context)?.isCurrent == true) break;
      await Future.delayed(const Duration(milliseconds: 500));
    }
    if (!context.mounted || ModalRoute.of(context)?.isCurrent != true) return;
    showGeneralDialog(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Tutup',
      barrierColor: Colors.black.withValues(alpha: .62),
      transitionDuration: const Duration(milliseconds: 320),
      pageBuilder: (c, a1, a2) => _Iklan(data: data, gambar: gambar),
      transitionBuilder: (c, anim, a2, child) => FadeTransition(
        opacity: anim,
        child: ScaleTransition(scale: Tween(begin: .88, end: 1.0).animate(CurvedAnimation(parent: anim, curve: Curves.easeOutBack)), child: child),
      ),
    );
  } catch (_) {}
}

class _Iklan extends StatefulWidget {
  final Map<String, dynamic> data;
  final List<String> gambar;
  const _Iklan({required this.data, required this.gambar});
  @override
  State<_Iklan> createState() => _IklanState();
}

class _IklanState extends State<_Iklan> with SingleTickerProviderStateMixin {
  Timer? _t;
  int _ke = 0;
  AnimationController? _waktu; // timer bulat: iklan menutup sendiri

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      for (final g in widget.gambar.skip(1)) {
        precacheImage(gambarIklan(g), context);
      }
    });
    if (widget.gambar.length > 1) {
      _t = Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted) setState(() => _ke = (_ke + 1) % widget.gambar.length);
      });
    }
    final detik = (widget.data['detik'] as num?)?.toInt() ?? 5;
    if (detik > 0) {
      _waktu = AnimationController(vsync: this, duration: Duration(seconds: detik))
        ..addStatusListener((st) {
          if (st == AnimationStatus.completed && mounted) Navigator.of(context).maybePop();
        })
        ..forward();
    }
  }

  @override
  void dispose() {
    _t?.cancel();
    _waktu?.dispose();
    super.dispose();
  }

  Widget _tombolTutup() {
    final tombol = Material(
      color: kMaroon,
      shape: const CircleBorder(),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: () => Navigator.of(context).pop(),
        child: const SizedBox(width: 34, height: 34, child: Icon(Icons.close_rounded, color: Colors.white, size: 20)),
      ),
    );
    final w = _waktu;
    return SizedBox(
      width: 42,
      height: 42,
      child: Stack(alignment: Alignment.center, children: [
        if (w != null)
          AnimatedBuilder(
            animation: w,
            builder: (c, _) => SizedBox(
              width: 42,
              height: 42,
              child: CircularProgressIndicator(
                value: 1 - w.value,
                strokeWidth: 3.2,
                color: const Color(0xFFFFC83A),
                backgroundColor: const Color(0x33000000),
              ),
            ),
          ),
        tombol,
      ]),
    );
  }

  Widget _pil(String teks, {required Color bg, required Color fg, double ukuran = 13}) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(20)),
        child: Text(teks, textAlign: TextAlign.center, style: TextStyle(color: fg, fontWeight: FontWeight.w900, fontSize: ukuran, letterSpacing: 1.6)),
      );

  Widget _baris(String ikon, InlineSpan isi, bool lebar) => Container(
        width: double.infinity,
        margin: const EdgeInsets.only(top: 6),
        padding: EdgeInsets.symmetric(horizontal: 12, vertical: lebar ? 9 : 7),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: const Color(0x99C9A24A)),
        ),
        child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          Text(ikon, style: TextStyle(fontSize: lebar ? 20 : 17)),
          const SizedBox(width: 8),
          Flexible(child: Text.rich(isi, textAlign: TextAlign.center, style: TextStyle(fontSize: lebar ? 16 : 14.5, color: kInk))),
        ]),
      );

  @override
  Widget build(BuildContext context) {
    final d = widget.data;
    final mq = MediaQuery.of(context).size;
    final lebar = mq.width >= 700;
    final baris = [for (final x in (d['judul_baris'] as List? ?? const ['Kalender', 'Safari Maulid 2027', 'sudah tersedia'])) '$x'];

    final tinggiGambar = lebar ? math.min(mq.height * .8, 640.0) : math.min(mq.height * .46, 460.0);
    final gambar = SizedBox(
      width: lebar ? tinggiGambar * 2 / 3 : double.infinity,
      height: tinggiGambar,
      child: Stack(fit: StackFit.expand, children: [
        const DecoratedBox(decoration: BoxDecoration(gradient: RadialGradient(colors: [Color(0xFFFFF8E6), Color(0xFFEFE2C4)]))),
        AnimatedSwitcher(
          duration: const Duration(milliseconds: 800),
          switchInCurve: Curves.easeInOut,
          switchOutCurve: Curves.easeInOut,
          transitionBuilder: (child, anim) => FadeTransition(
            opacity: anim,
            child: ScaleTransition(scale: Tween(begin: 1.04, end: 1.0).animate(anim), child: child),
          ),
          child: Padding(
            key: ValueKey(_ke),
            padding: const EdgeInsets.all(8),
            child: Image(image: gambarIklan(widget.gambar[_ke]), fit: BoxFit.contain,
                errorBuilder: (c, e, s) => const Center(child: Icon(Icons.image_not_supported_outlined, color: kMuted))),
          ),
        ),
        Positioned(
          top: 12,
          left: -30,
          child: Transform.rotate(
            angle: -0.6,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 36, vertical: 3),
              color: const Color(0xFFE53935),
              child: const Text('BARU', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w900, fontSize: 11, letterSpacing: 2)),
            ),
          ),
        ),
      ]),
    );

    final judul = <Widget>[];
    for (var n = 0; n < baris.length; n++) {
      final utama = n == 1 || baris.length == 1;
      if (utama) {
        judul.add(Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Text(baris[n], textAlign: TextAlign.center,
              style: TextStyle(fontFamily: 'serif', fontSize: lebar ? 34 : 25, fontWeight: FontWeight.w700, color: kMaroon, height: 1.15)),
        ));
      } else if (n == 0) {
        judul.add(_pil('📅  ${baris[n].toUpperCase()}', bg: kMaroon, fg: kGold2, ukuran: lebar ? 14 : 12.5));
      } else {
        judul.add(_pil('✅  ${baris[n].toUpperCase()}', bg: const Color(0xFFE7F6EC), fg: const Color(0xFF1B7A3D), ukuran: lebar ? 14 : 12.5));
      }
    }

    final teks = Padding(
      padding: EdgeInsets.fromLTRB(16, lebar ? 22 : 10, 16, 16),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        ...judul,
        const SizedBox(height: 4),
        _baris('🏷️', TextSpan(children: [
          const TextSpan(text: 'Harga  '),
          TextSpan(text: '${d['harga'] ?? ''}', style: TextStyle(color: const Color(0xFFC62828), fontWeight: FontWeight.w900, fontSize: lebar ? 28 : 21)),
        ]), lebar),
        _baris('📞', TextSpan(children: [
          const TextSpan(text: 'Hubungi  '),
          TextSpan(text: '${d['kontak'] ?? ''}', style: const TextStyle(color: kMaroon, fontWeight: FontWeight.w900)),
        ]), lebar),
        const SizedBox(height: 12),
        SizedBox(
          width: double.infinity,
          child: FilledButton.icon(
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFF25D366),
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(vertical: 14),
              shape: const StadiumBorder(),
              textStyle: TextStyle(fontWeight: FontWeight.w900, fontSize: lebar ? 18 : 16.5),
            ),
            onPressed: () {
              _waktu?.stop();
              bukaLuar('${d['wa_url'] ?? ''}');
            },
            icon: const Icon(Icons.chat_rounded),
            label: Text('${d['tombol'] ?? 'Pembelian klik disini'}'),
          ),
        ),
      ]),
    );

    // tombol tutup + timer bulat di jalur atas sendiri (HP) / di kolom teks (tablet), tidak menutupi gambar
    final isi = lebar
        ? Row(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.center, children: [
            gambar,
            Flexible(
              child: SizedBox(
                width: 380,
                child: Stack(children: [
                  teks,
                  Positioned(top: 6, right: 6, child: _tombolTutup()),
                ]),
              ),
            ),
          ])
        : Column(mainAxisSize: MainAxisSize.min, children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 4, 2),
              child: Row(children: [
                const Expanded(
                  child: Text('INFO KALENDER 2027', style: TextStyle(color: kMaroon, fontWeight: FontWeight.w900, fontSize: 12.5, letterSpacing: 1.4)),
                ),
                _tombolTutup(),
              ]),
            ),
            gambar,
            teks,
          ]);

    return SafeArea(
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Material(
            color: const Color(0xFFFFFDF7),
            borderRadius: BorderRadius.circular(22),
            clipBehavior: Clip.antiAlias,
            child: Container(
              constraints: BoxConstraints(maxWidth: lebar ? 820 : 380),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(22),
                border: Border.all(color: kGold2, width: 2),
              ),
              child: SingleChildScrollView(child: isi),
            ),
          ),
        ),
      ),
    );
  }
}
