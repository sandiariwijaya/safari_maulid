import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import 'catatan.dart';
import 'kiblat.dart';
import 'hijriah.dart';
import 'offline.dart';
import 'sholat.dart';

/// Alamat website. Semua isi diambil dari website ini (online),
/// dan tersimpan otomatis di HP untuk dibuka saat offline.
const String kWeb = 'https://safarimaulid.web.id/';
const String kUa = 'SafariMaulidApp/2.3';

/// User-Agent untuk permintaan langsung dari aplikasi (data & gambar). Dibuat mirip browser HP
/// agar tidak dianggap bot oleh proteksi hosting (Imunify360), tetap memuat penanda aplikasi.
const String kUaHttp = 'Mozilla/5.0 (Linux; Android 13; Mobile) AppleWebKit/537.36 (KHTML, like Gecko) '
    'Chrome/124.0.0.0 Mobile Safari/537.36 $kUa';
const Map<String, String> kHeaderGambar = {'User-Agent': kUaHttp};
const String kVersi = '2.6.0';

/// Versi Play Store: tombol login admin disembunyikan (admin cukup lewat browser).
/// Untuk APK khusus pengurus, build dengan: --dart-define=ADMIN=true
const bool kAdminDiApp = bool.fromEnvironment('ADMIN', defaultValue: false);

/// Saluran ke Android untuk menahan layar tetap menyala (lihat tool/patch_android.py).
const MethodChannel kLayar = MethodChannel('safarimaulid/layar');
const MethodChannel kNotif = MethodChannel('safarimaulid/notif');
const MethodChannel kUnduh = MethodChannel('safarimaulid/unduh');

/// Pengingat waktu istimewa (H-2 s/d hari H) dari web -> notifikasi di HP, sekali per hari.
/// Daftar waktu istimewa terdekat (dikirim halaman web) untuk pita di halaman depan.
final ValueNotifier<List<Map<String, dynamic>>> kHariPita = ValueNotifier(const []);

String _kunciHariIni() {
  final now = DateTime.now().toUtc().add(const Duration(hours: 7));
  return '${now.year}-${now.month}-${now.day}';
}

List<Map<String, dynamic>> _rapikanPita(dynamic data) => [
      if (data is List)
        for (final e in data)
          if (e is Map && (e['nama'] ?? '').toString().isNotEmpty) Map<String, dynamic>.from(e),
    ];

Future<void> tanganiHariPita(List<dynamic> args) async {
  try {
    final daftar = _rapikanPita((args.isNotEmpty && args.first is List) ? args.first : args);
    kHariPita.value = daftar;
    final p = await SharedPreferences.getInstance();
    await p.setString('hari_pita', jsonEncode({'tgl': _kunciHariIni(), 'data': daftar}));
  } catch (_) {}
}

Future<void> muatHariPita() async {
  try {
    final p = await SharedPreferences.getInstance();
    final j = jsonDecode(p.getString('hari_pita') ?? '{}');
    if (j is Map && j['tgl'] == _kunciHariIni()) kHariPita.value = _rapikanPita(j['data']);
  } catch (_) {}
}

Future<void> tanganiHariIstimewa(List<dynamic> args) async {
  try {
    final daftar = (args.isNotEmpty && args.first is List) ? args.first as List : args;
    if (daftar.isEmpty) return;
    final p = await SharedPreferences.getInstance();
    final now = DateTime.now().toUtc().add(const Duration(hours: 7));
    final hariIni = '${now.year}-${now.month}-${now.day}';
    final sudah = p.getStringList('notif_hari') ?? <String>[];
    final baru = <String>[for (final x in sudah) if (x.startsWith('$hariIni|')) x];
    var izinDiminta = false;
    for (final e in daftar) {
      if (e is! Map) continue;
      final nama = (e['nama'] ?? '').toString();
      final label = (e['label'] ?? '').toString();
      final tgl = (e['tanggal'] ?? '').toString();
      final kunci = '$hariIni|$nama';
      if (nama.isEmpty || baru.contains(kunci)) continue;
      if (!izinDiminta) {
        izinDiminta = true;
        final st = await Permission.notification.request();
        if (!st.isGranted) return;
      }
      await kNotif.invokeMethod('tampil', {
        'id': nama.hashCode & 0x7fffffff,
        'judul': '⭐ $label: $nama',
        'isi': '$tgl — buka Safari Maulid untuk melihat amalannya.',
        'kunci': nama,
      });
      baru.add(kunci);
    }
    await p.setStringList('notif_hari', baru);
  } catch (_) {}
}
const List<String> kHostSendiri = ['safarimaulid.web.id', 'www.safarimaulid.web.id'];
const String kYoutube = 'https://www.youtube.com/@AlHidayahMedia-85';
const String kInstagram = 'https://www.instagram.com/safari_maulid/';

const Color kMaroon = Color(0xFF6B1010);
const Color kMaroon2 = Color(0xFF8B2323);
const Color kMaroonDeep = Color(0xFF3A0707);
const Color kGold = Color(0xFFE3C77D);
const Color kGold2 = Color(0xFFC9A24A);
const Color kCream = Color(0xFFFBF7EF);
const Color kInk = Color(0xFF2B2118);
const Color kMuted = Color(0xFF85745F);

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Atur.i.muat();
  await muatHariPita();
  SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    statusBarIconBrightness: Brightness.light,
    systemNavigationBarColor: kMaroonDeep,
    systemNavigationBarIconBrightness: Brightness.light,
  ));
  runApp(const SafariMaulidApp());
}

class SafariMaulidApp extends StatelessWidget {
  const SafariMaulidApp({super.key});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Atur.i,
      builder: (context, _) {
        final t = Atur.i.tema;
        return MaterialApp(
          title: 'Safari Maulid',
          debugShowCheckedModeBanner: false,
          theme: ThemeData(
            useMaterial3: true,
            colorScheme: ColorScheme.fromSeed(seedColor: t.utama, primary: t.utama),
            scaffoldBackgroundColor: kCream,
            appBarTheme: AppBarTheme(
              backgroundColor: t.utama,
              foregroundColor: Colors.white,
              titleTextStyle: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: Colors.white),
            ),
          ),
          home: const HalamanUtama(),
        );
      },
    );
  }
}

// =====================================================================
// PENGATURAN (tersimpan di HP masing-masing)
// =====================================================================
class Tema {
  final String nama;
  final Color utama, terang, gelap, aksen;
  const Tema(this.nama, this.utama, this.terang, this.gelap, this.aksen);
}

const List<Tema> kTema = [
  Tema('Merah marun', kMaroon, kMaroon2, kMaroonDeep, kGold),
  Tema('Hijau', Color(0xFF0F5C3A), Color(0xFF1B7A50), Color(0xFF07331F), kGold),
  Tema('Biru', Color(0xFF123F75), Color(0xFF1E5CA3), Color(0xFF0A2445), kGold),
  Tema('Coklat', Color(0xFF5B3A1E), Color(0xFF7A5230), Color(0xFF33200F), kGold),
  Tema('Hitam', Color(0xFF222222), Color(0xFF3A3A3A), Color(0xFF0E0E0E), kGold),
];

/// Bagian-bagian halaman depan (kode, nama).
const List<(String, String)> kBagian = [
  ('jam', 'Jam & tanggal'),
  ('jalan', 'Tulisan berjalan jadwal hari ini'),
  ('istimewa', 'Pengingat waktu istimewa'),
  ('sholat', 'Waktu sholat berikutnya'),
  ('menu', 'Menu utama'),
  ('kitab', 'Pilihan kitab'),
  ('ikuti', 'Ikuti kami (YouTube, Instagram, Website)'),
];

class Atur extends ChangeNotifier {
  Atur._();
  static final Atur i = Atur._();
  SharedPreferences? _p;

  // halaman depan
  List<String> urutanBagian = [for (final b in kBagian) b.$1];
  Set<String> bagianSembunyi = {};
  List<String> urutanMenu = [for (final m in kMenu) m.judul];
  Set<String> menuSembunyi = {};
  Map<String, int> menuWarna = {}; // warna kotak menu pilihan pengguna
  Map<String, String> menuNama = {}; // nama tampilan menu pilihan pengguna
  int kolom = 3;
  // warna & ukuran
  int temaKe = 0;
  double skalaHuruf = 1.0;
  double skalaIkon = 1.0;
  double kecepatanJalan = 1.0;
  bool jalanKosong = true; // (tidak dipakai lagi: tulisan berjalan otomatis hilang bila tak ada jadwal)
  bool iklan = true; // iklan kalender saat aplikasi dibuka
  // halaman web
  int webZoom = 100;
  bool webTerjemah = true;
  int webHurufArab = 30;
  int webGulir = 50;
  bool webTasbih = true;
  int cap = 0; // berubah setiap pengaturan web disimpan

  Tema get tema => kTema[temaKe.clamp(0, kTema.length - 1)];

  List<String> _rapikan(List<String>? simpan, List<String> semua) {
    final hasil = <String>[for (final x in simpan ?? const <String>[]) if (semua.contains(x)) x];
    for (final x in semua) {
      if (!hasil.contains(x)) hasil.add(x);
    }
    return hasil;
  }

  Future<void> muat() async {
    try {
      final p = _p = await SharedPreferences.getInstance();
      final simpanBagian = p.getStringList('urutanBagian');
      urutanBagian = _rapikan(simpanBagian, [for (final b in kBagian) b.$1]);
      // bagian baru diletakkan tepat di bawah tulisan berjalan
      if (simpanBagian != null && !simpanBagian.contains('istimewa')) {
        urutanBagian.remove('istimewa');
        final j = urutanBagian.indexOf('jalan');
        urutanBagian.insert(j < 0 ? 0 : j + 1, 'istimewa');
      }
      if (simpanBagian != null && !simpanBagian.contains('sholat')) {
        urutanBagian.remove('sholat');
        final j = urutanBagian.indexOf('istimewa');
        urutanBagian.insert(j < 0 ? 0 : j + 1, 'sholat');
      }
      bagianSembunyi = (p.getStringList('bagianSembunyi') ?? const <String>[]).toSet();
      final simpanMenu = p.getStringList('urutanMenu');
      urutanMenu = _rapikan(simpanMenu, [for (final m in kMenu) m.judul]);
      // menu baru "Kalender" diletakkan tepat sesudah Waktu Istimewa
      if (simpanMenu != null && !simpanMenu.contains('Kalender')) {
        urutanMenu.remove('Kalender');
        final j = urutanMenu.indexOf('Waktu Istimewa');
        urutanMenu.insert(j < 0 ? urutanMenu.length : j + 1, 'Kalender');
      }
      // menu baru "UMKM Jamaah" diletakkan sesudah Galeri
      if (simpanMenu != null && !simpanMenu.contains('UMKM Jamaah')) {
        urutanMenu.remove('UMKM Jamaah');
        final j = urutanMenu.indexOf('Galeri');
        urutanMenu.insert(j < 0 ? urutanMenu.length : j + 1, 'UMKM Jamaah');
      }
      // menu baru "Doa Harian" diletakkan sesudah Kitab
      if (simpanMenu != null && !simpanMenu.contains('Doa Harian')) {
        urutanMenu.remove('Doa Harian');
        final j = urutanMenu.indexOf('Kitab');
        urutanMenu.insert(j < 0 ? urutanMenu.length : j + 1, 'Doa Harian');
      }
      // menu baru "Catatan" diletakkan sesudah Waktu Sholat
      if (simpanMenu != null && !simpanMenu.contains('Catatan')) {
        urutanMenu.remove('Catatan');
        final j = urutanMenu.indexOf('Waktu Sholat');
        urutanMenu.insert(j < 0 ? 0 : j + 1, 'Catatan');
      }
      // menu baru "Waktu Sholat" diletakkan paling depan
      if (simpanMenu != null && !simpanMenu.contains('Waktu Sholat')) {
        urutanMenu.remove('Waktu Sholat');
        urutanMenu.insert(0, 'Waktu Sholat');
      }
      menuSembunyi = (p.getStringList('menuSembunyi') ?? const <String>[]).toSet();
      try {
        final w = jsonDecode(p.getString('menuWarna') ?? '{}');
        if (w is Map) menuWarna = {for (final e in w.entries) '${e.key}': (e.value as num).toInt()};
        final n = jsonDecode(p.getString('menuNama') ?? '{}');
        if (n is Map) menuNama = {for (final e in n.entries) '${e.key}': '${e.value}'};
      } catch (_) {}
      kolom = p.getInt('kolom') ?? 3;
      temaKe = p.getInt('tema') ?? 0;
      skalaHuruf = p.getDouble('skalaHuruf') ?? 1.0;
      skalaIkon = p.getDouble('skalaIkon') ?? 1.0;
      kecepatanJalan = p.getDouble('kecepatanJalan') ?? 1.0;
      jalanKosong = p.getBool('jalanKosong') ?? true;
      iklan = p.getBool('iklan') ?? true;
      webZoom = p.getInt('webZoom') ?? 100;
      webTerjemah = p.getBool('webTerjemah') ?? true;
      webHurufArab = p.getInt('webHurufArab') ?? 30;
      webGulir = p.getInt('webGulir') ?? 50;
      webTasbih = p.getBool('webTasbih') ?? true;
      cap = p.getInt('cap') ?? 0;
    } catch (_) {}
  }

  /// Ubah pengaturan, simpan ke HP, lalu tampilan diperbarui.
  void ubah(void Function(Atur a) f, {bool web = false}) {
    f(this);
    if (web) cap = DateTime.now().millisecondsSinceEpoch;
    notifyListeners();
    _simpan();
  }

  Future<void> _simpan() async {
    final p = _p;
    if (p == null) return;
    await p.setStringList('urutanBagian', urutanBagian);
    await p.setStringList('bagianSembunyi', bagianSembunyi.toList());
    await p.setStringList('urutanMenu', urutanMenu);
    await p.setStringList('menuSembunyi', menuSembunyi.toList());
    await p.setString('menuWarna', jsonEncode(menuWarna));
    await p.setString('menuNama', jsonEncode(menuNama));
    await p.setInt('kolom', kolom);
    await p.setInt('tema', temaKe);
    await p.setDouble('skalaHuruf', skalaHuruf);
    await p.setDouble('skalaIkon', skalaIkon);
    await p.setDouble('kecepatanJalan', kecepatanJalan);
    await p.setBool('jalanKosong', jalanKosong);
    await p.setBool('iklan', iklan);
    await p.setInt('webZoom', webZoom);
    await p.setBool('webTerjemah', webTerjemah);
    await p.setInt('webHurufArab', webHurufArab);
    await p.setInt('webGulir', webGulir);
    await p.setBool('webTasbih', webTasbih);
    await p.setInt('cap', cap);
  }

  void kembalikanAwal() {
    urutanBagian = [for (final b in kBagian) b.$1];
    bagianSembunyi = {};
    urutanMenu = [for (final m in kMenu) m.judul];
    menuSembunyi = {};
    menuWarna = {};
    menuNama = {};
    kolom = 3;
    temaKe = 0;
    skalaHuruf = 1.0;
    skalaIkon = 1.0;
    kecepatanJalan = 1.0;
    jalanKosong = true;
    iklan = true;
    webZoom = 100;
    webTerjemah = true;
    webHurufArab = 30;
    webGulir = 50;
    webTasbih = true;
    cap = DateTime.now().millisecondsSinceEpoch;
    notifyListeners();
    _simpan();
  }

  List<Menu> get menuTampil => [
        for (final j in urutanMenu)
          if (!menuSembunyi.contains(j)) ...kMenu.where((m) => m.judul == j),
      ];

  /// Skrip yang dipasang di halaman web: menerapkan pilihan kitab (terjemah, ukuran huruf Arab,
  /// kecepatan gulir) sekali setiap pengaturan diubah, dan menyembunyikan penghitung tasbih.
  String get skripWeb => """
(function () {
  try {
    if (localStorage.getItem('sm_app_set') !== '$cap') {
      localStorage.setItem('sm_tr', '${webTerjemah ? 1 : 0}');
      localStorage.setItem('sm_fs', '$webHurufArab');
      localStorage.setItem('sm_gulir', '$webGulir');
      localStorage.setItem('sm_app_set', '$cap');
    }
  } catch (e) {}
  ${webTasbih ? '' : "document.addEventListener('DOMContentLoaded', function () { var s = document.createElement('style'); s.textContent = '.tasbih{display:none!important}'; document.head.appendChild(s); });"}
})();
""";
}

// =====================================================================
// HALAMAN UTAMA (menu-menu utama di depan)
// =====================================================================
class Menu {
  final IconData ikon;
  final String judul;
  final String alamat;
  const Menu(this.ikon, this.judul, this.alamat);
}

const List<Menu> kMenu = [
  Menu(Icons.access_time_filled_rounded, 'Waktu Sholat', '#sholat'),
  Menu(Icons.edit_calendar_rounded, 'Catatan', '#catatan'),
  Menu(Icons.menu_book_rounded, 'Kitab', 'kitab.php'),
  Menu(Icons.volunteer_activism_rounded, 'Doa Harian', 'doa.php'),
  Menu(Icons.star_rounded, 'Waktu Istimewa', 'hari.php'),
  Menu(Icons.calendar_month_rounded, 'Kalender', 'kalender.php'),
  Menu(Icons.event_note_rounded, 'Jadwal', 'jadwal.php'),
  Menu(Icons.photo_library_rounded, 'Galeri', 'gallery.php'),
  Menu(Icons.storefront_rounded, 'UMKM Jamaah', 'umkm.php'),
  Menu(Icons.history_edu_rounded, 'Sejarah', 'sejarah.php'),
  Menu(Icons.groups_rounded, 'Pengurus', 'struktur.php'),
  Menu(Icons.verified_rounded, 'Legalitas', 'legalitas.php'),
  Menu(Icons.auto_stories_rounded, 'Panduan', 'panduan.php'),
];

const List<(String, String, String)> kKitab = [
  ('ratib', 'Rotib Al-Haddad', 'الرَّاتِبُ الْحَدَّادْ'),
  ('simtud', 'Maulid Simtudduror', 'سِمْطُ الدُّرَرْ'),
  ('burdah', 'Qosidah Burdah', 'قَصِيْدَةُ الْبُرْدَةْ'),
  ('ummy', 'Sholawat Ummy', 'صَلَوَاتُ الْأُمِّيْ'),
  ('yasin', 'Surat Yaasin + Tahlil', 'سُوْرَةُ يٰسۤ'),
  ('kahfi', 'Surat Al-Kahfi', 'سُوْرَةُ الْكَهْفِ'),
  ('waqiah', "Surat Al-Waqi'ah", 'سُوْرَةُ الْوَاقِعَةِ'),
  ('mulk', 'Surat Al-Mulk', 'سُوْرَةُ الْمُلْكِ'),
  ('wirdul', 'Wirdul Shoghir', 'الْوِرْدُ الصَّغِيْرْ'),
  ('tambahan', 'Tambahan', 'تَتِمَّةٌ'),
];

/// Halaman yang hanya bisa dibuka dengan internet (tidak disimpan untuk offline).
bool perluInternet(String alamat) =>
    alamat.startsWith('#') ? false : RegExp(r'^(gallery|umkm|admin/|kebijakan-privasi)').hasMatch(alamat);

/// Cek singkat apakah HP tersambung internet.
Future<bool> adaInternet() async {
  try {
    final r = await InternetAddress.lookup('safarimaulid.web.id').timeout(const Duration(seconds: 3));
    return r.isNotEmpty && r.first.rawAddress.isNotEmpty;
  } catch (_) {
    return false;
  }
}

void bukaHalaman(BuildContext context, String alamat, String judul) {
  final pesan = ScaffoldMessenger.maybeOf(context);
  Navigator.of(context).push(MaterialPageRoute(builder: (_) => HalamanWeb(alamat: kWeb + alamat, judul: judul)));
  // halaman tersimpan sudah memberi tanda "Offline" kecil sendiri; pesan hanya untuk halaman yang wajib internet
  if (!perluInternet(alamat)) return;
  adaInternet().then((ok) {
    if (ok || pesan == null) return;
    pesan
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 4),
        backgroundColor: const Color(0xEE2B2118),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        margin: const EdgeInsets.fromLTRB(40, 0, 40, 14),
        shape: const StadiumBorder(),
        content: const Text('📶 Halaman ini perlu internet',
            textAlign: TextAlign.center, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
      ));
  });
}

Future<void> bukaLuar(String url) async {
  try {
    await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
  } catch (_) {}
}

class HalamanUtama extends StatefulWidget {
  const HalamanUtama({super.key});
  @override
  State<HalamanUtama> createState() => _HalamanUtamaState();
}

class _HalamanUtamaState extends State<HalamanUtama> {
  Timer? _t;
  DateTime _wib = _sekarangWib();
  DateTime? _kembali;

  static DateTime _sekarangWib() => DateTime.now().toUtc().add(const Duration(hours: 7));


  @override
  void initState() {
    super.initState();
    _t = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() => _wib = _sekarangWib());
    });
    _mulaiSinkron();
    _ambilJadwal();
    SholatApp.i.mulai();
    CatatanApp.i.muat();
    Hijriah.i.muat().then((_) {
      if (mounted) setState(() {});
    });
    Future.delayed(const Duration(milliseconds: 1500), () {
      if (mounted && Atur.i.iklan) tampilkanIklan(context);
    });
  }

  List<Map<String, dynamic>>? _jadwal; // jadwal hari ini (null = belum dimuat)
  List<Map<String, dynamic>> _berikut = const []; // jadwal terdekat sesudah hari ini

  Future<void> _ambilJadwal() async {
    try {
      final hc = HttpClient()..connectionTimeout = const Duration(seconds: 10);
      hc.userAgent = kUaHttp;
      String body;
      final p = await SharedPreferences.getInstance();
      try {
        final req = await hc.getUrl(Uri.parse('${kWeb}api.php?r=jadwal'));
        final res = await req.close().timeout(const Duration(seconds: 15));
        body = await res.transform(utf8.decoder).join();
        if (res.statusCode == 200) await p.setString('cache_jadwal', body); // untuk dibuka saat offline
      } catch (_) {
        body = p.getString('cache_jadwal') ?? '';
        if (body.isEmpty) rethrow;
      } finally {
        hc.close();
      }
      final j = jsonDecode(body);
      final data = (j is Map && j['data'] is Map) ? j['data'] : j;
      final list = (data is Map ? data['hari_ini'] : null) as List? ?? [];
      final semua = [
        for (final e in (data is Map ? data['semua'] : null) as List? ?? const [])
          if (e is Map) Map<String, dynamic>.from(e),
      ];
      final w = _sekarangWib();
      final hariIni = '${w.year}-${_dua(w.month)}-${_dua(w.day)}';
      final akan = [
        for (final e in semua)
          if ('${e['tanggal']}'.compareTo(hariIni) >= 0 && e['kosong'] != true && '${e['nama_tempat'] ?? ''}'.trim().isNotEmpty) e,
      ];
      // tanggal Hijriah beranda disamakan dengan tanggal Hijriah jadwal di website
      Hijriah.i.pelajariDariJadwal(semua, hariIni).then((_) {
        if (mounted) setState(() {});
      });
      // jadwal mendatang disimpan di Android -> pengingat tetap muncul walau aplikasi ditutup
      simpanJadwalNotif(akan);
      final lain = [for (final e in akan) if ('${e['tanggal']}' != hariIni) e];
      final berikut = lain.isEmpty ? <Map<String, dynamic>>[] : [for (final e in lain) if (e['tanggal'] == lain.first['tanggal']) e];
      if (mounted) {
        setState(() {
          _jadwal = list.map((e) => Map<String, dynamic>.from(e as Map)).toList();
          _berikut = berikut;
        });
      }
    } catch (_) {
      if (mounted && _jadwal == null) setState(() => _jadwal = const []);
    }
  }

  String _teksJalan() {
    final j = _jadwal;
    if (j == null) return 'Memuat jadwal Safari hari ini …';
    if (j.isEmpty && _berikut.isNotEmpty) {
      final e = _berikut.first;
      return 'JADWAL SAFARI BERIKUTNYA:  ${e['hari'] ?? ''}, ${e['tgl_pendek'] ?? e['tanggal']}  —  ' +
          _berikut.map((x) {
            final alamat = (x['alamat'] ?? '').toString().trim();
            return '${x['nama_tempat']}${alamat.isNotEmpty ? ' — $alamat' : ''}';
          }).join('   ✦   ') +
          '   ·   ketuk untuk melihat jadwal';
    }
    if (j.isEmpty) return '';
    return 'JADWAL SAFARI HARI INI:  ' +
        j.map((e) {
          final alamat = (e['alamat'] ?? '').toString().trim();
          return '${e['nama_tempat']}${alamat.isNotEmpty ? ' — $alamat' : ''}';
        }).join('   ✦   ') +
        '   ·   ketuk untuk detail';
  }

  void _bukaJadwalHariIni() {
    final j = _jadwal ?? const [];
    if (j.isEmpty) {
      bukaHalaman(context, 'jadwal.php', 'Jadwal');
      return;
    }
    showModalBottomSheet(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      backgroundColor: kCream,
      builder: (ctx) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * .75),
          child: ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(16, 0, 16, 16), children: [
            const Text('Jadwal Safari Hari Ini', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: kMaroon)),
            const SizedBox(height: 10),
            for (final e in j) _KartuJadwal(data: e),
            const SizedBox(height: 4),
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(foregroundColor: kMaroon),
              onPressed: () {
                Navigator.of(ctx).pop();
                bukaHalaman(context, 'jadwal.php', 'Jadwal');
              },
              icon: const Icon(Icons.event_note_rounded),
              label: const Text('Lihat semua jadwal'),
            ),
          ]),
        ),
      ),
    );
  }

  /// Saat aplikasi dibuka: menyamakan data tersimpan di HP dengan web (semua halaman, kitab, doa,
  /// jadwal, dll. kecuali foto galeri) sehingga tetap bisa dibuka saat offline.
  void _mulaiSinkron() => SinkronOffline.i.otomatis();

  /// Tekan lama tanggal Hijriah: koreksi ±1 hari (bila berbeda dengan pengumuman setempat).
  Future<void> _aturHijriah() async {
    final h = Hijriah.i;
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, ulang) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 18),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              const Text('Koreksi Tanggal Hijriah', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: kMaroon)),
              const SizedBox(height: 6),
              const Text('Sesuaikan bila berbeda dengan penetapan awal bulan (rukyah/Kemenag).',
                  textAlign: TextAlign.center, style: TextStyle(color: kMuted, fontSize: 12.5)),
              const SizedBox(height: 14),
              Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                IconButton.filledTonal(
                  tooltip: 'Mundur 1 hari',
                  onPressed: h.koreksi <= -2 ? null : () async {
                    await h.aturManual(h.koreksi - 1);
                    ulang(() {});
                  },
                  icon: const Icon(Icons.remove_rounded),
                ),
                const SizedBox(width: 14),
                Text('${h.untuk(_sekarangWib())}', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
                const SizedBox(width: 14),
                IconButton.filledTonal(
                  tooltip: 'Maju 1 hari',
                  onPressed: h.koreksi >= 2 ? null : () async {
                    await h.aturManual(h.koreksi + 1);
                    ulang(() {});
                  },
                  icon: const Icon(Icons.add_rounded),
                ),
              ]),
              const SizedBox(height: 10),
              if (h.manual)
                TextButton.icon(
                  onPressed: () async {
                    await h.aturManual(null);
                    ulang(() {});
                  },
                  icon: const Icon(Icons.sync_rounded),
                  label: const Text('Kembali otomatis (ikut website)'),
                ),
            ]),
          ),
        ),
      ),
    );
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _t?.cancel();
    super.dispose();
  }

  static const _hari = ['Senin', 'Selasa', 'Rabu', 'Kamis', "Jum'at", 'Sabtu', 'Ahad'];
  static const _bulan = ['Januari', 'Februari', 'Maret', 'April', 'Mei', 'Juni', 'Juli', 'Agustus', 'September', 'Oktober', 'November', 'Desember'];
  String _dua(int n) => n.toString().padLeft(2, '0');

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(listenable: Atur.i, builder: (context, _) => _bangun(context));
  }

  Widget _bangun(BuildContext context) {
    final a = Atur.i;
    final t = a.tema;
    final mq = MediaQuery.of(context);
    final top = mq.padding.top;
    final tampil = a.urutanBagian.where((b) => !a.bagianSembunyi.contains(b)).toList();

    // ---------- kepala (logo, nama, tombol pengaturan, jam) ----------
    final kepala = MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.15,
      child: Container(
        padding: EdgeInsets.fromLTRB(14, top + 8, 6, 10),
        decoration: BoxDecoration(
          gradient: LinearGradient(colors: [t.terang, t.utama, t.gelap], begin: Alignment.topLeft, end: Alignment.bottomRight),
        ),
        child: Column(children: [
          Row(children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: Image.asset('assets/logo.png', width: 44, height: 44, fit: BoxFit.cover),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Text('Safari Maulid', maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: Colors.white, fontSize: 19, fontWeight: FontWeight.w800, height: 1.1)),
                const SizedBox(height: 2),
                Text('KARESIDENAN MADIUN', maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: t.aksen, fontSize: 10, letterSpacing: 1.8, fontWeight: FontWeight.w700)),
              ]),
            ),
            if (kAdminDiApp)
              IconButton(
                tooltip: 'Login admin',
                icon: const Icon(Icons.login_rounded, color: Colors.white),
                onPressed: () => bukaHalaman(context, 'admin/login.php', 'Login'),
              ),
            const TombolPengaturan(),
          ]),
          if (tampil.contains('jam')) ...[
            const SizedBox(height: 8),
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.22),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: t.aksen.withValues(alpha: 0.3)),
                ),
                child: Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
                  // jam:menit:detik WIB sebaris, tingginya mengikuti 2 baris tanggal di kanan
                  SizedBox(
                    height: 34,
                    child: FittedBox(
                      fit: BoxFit.fitHeight,
                      child: Row(crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
                        Text('${_dua(_wib.hour)}:${_dua(_wib.minute)}:${_dua(_wib.second)}',
                            style: const TextStyle(color: Colors.white, fontSize: 30, fontWeight: FontWeight.w900, height: 1.1, fontFeatures: [FontFeature.tabularFigures()])),
                        const SizedBox(width: 4),
                        Text('WIB', style: TextStyle(color: t.aksen, fontWeight: FontWeight.w800, fontSize: 11, letterSpacing: 1)),
                      ]),
                    ),
                  ),
                  Container(width: 1, height: 30, margin: const EdgeInsets.symmetric(horizontal: 10), color: t.aksen.withValues(alpha: 0.45)),
                  // baris 1: hari pasaran, tanggal Masehi; baris 2: tanggal Hijriah (kecil)
                  Expanded(
                    child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Text('${_hari[_wib.weekday - 1]} ${pasaranJawa(_wib)}, ${_wib.day} ${_bulan[_wib.month - 1]} ${_wib.year}',
                            style: const TextStyle(color: Color(0xFFF1DCD2), fontWeight: FontWeight.w700, fontSize: 13.5)),
                      ),
                      const SizedBox(height: 2),
                      GestureDetector(
                        onLongPress: _aturHijriah,
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: Row(mainAxisSize: MainAxisSize.min, children: [
                            Icon(Icons.nightlight_round, size: 11, color: t.aksen),
                            const SizedBox(width: 3),
                            Text('${Hijriah.i.untuk(_wib)}',
                                style: TextStyle(color: t.aksen, fontWeight: FontWeight.w800, fontSize: 11, letterSpacing: .3)),
                          ]),
                        ),
                      ),
                    ]),
                  ),
                ]),
              ),
            ),
          ],
        ]),
      ),
    );

    Widget? bagian(String kode) {
      switch (kode) {
        case 'istimewa':
          return _PitaIstimewa(tema: t);
        case 'sholat':
          return PitaSholat(tema: t);
        case 'jalan':
          // otomatis hilang bila tidak ada jadwal Safari hari ini maupun yang akan datang
          if (_jadwal == null || (_jadwal!.isEmpty && _berikut.isEmpty)) return null;
          return Material(
            color: t.aksen,
            child: InkWell(
              onTap: _bukaJadwalHariIni,
              child: SizedBox(
                height: 34,
                child: Row(children: [
                  Container(
                    color: t.gelap,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    alignment: Alignment.center,
                    child: Icon(Icons.campaign_rounded, color: t.aksen, size: 20),
                  ),
                  Expanded(
                    child: _TeksBerjalan(
                      teks: _teksJalan(),
                      kecepatan: a.kecepatanJalan,
                      gaya: TextStyle(color: t.gelap, fontWeight: FontWeight.w800, fontSize: 13),
                    ),
                  ),
                ]),
              ),
            ),
          );
        case 'menu':
          final menu = a.menuTampil;
          if (menu.isEmpty) return null;
          final rasio = (a.kolom == 4 ? 1.0 : 1.35) / ((a.skalaHuruf + a.skalaIkon) / 2);
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              const Expanded(child: _Judul('Menu Utama')),
              const Padding(padding: EdgeInsets.fromLTRB(0, 8, 14, 4), child: TombolKompas()),
            ]),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: GridView.count(
                padding: EdgeInsets.zero,
                crossAxisCount: a.kolom,
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                mainAxisSpacing: 8,
                crossAxisSpacing: 8,
                childAspectRatio: rasio,
                children: [for (final m in menu) _KotakMenu(menu: m)],
              ),
            ),
          ]);
        case 'kitab':
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const _Judul('Kitab'),
            _BarisKitab(tinggi: 44 * a.skalaHuruf),
            const Padding(
              padding: EdgeInsets.only(top: 4),
              child: Center(
                child: Text('‹ geser untuk melihat kitab lainnya ›',
                    style: TextStyle(color: kMuted, fontSize: 11.5, letterSpacing: .5)),
              ),
            ),
          ]);
        case 'ikuti':
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const _Judul('Ikuti Kami'),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Row(children: [
                Expanded(child: _Tautan(ikon: Icons.smart_display_rounded, label: 'YouTube', warna: const [Color(0xFFFF0033), Color(0xFFCC0029)], onTap: () => bukaLuar(kYoutube))),
                const SizedBox(width: 8),
                Expanded(child: _Tautan(ikon: Icons.camera_alt_rounded, label: 'Instagram', warna: const [Color(0xFFFD5949), Color(0xFFD6249F), Color(0xFF285AEB)], onTap: () => bukaLuar(kInstagram))),
                const SizedBox(width: 8),
                Expanded(child: _Tautan(ikon: Icons.language_rounded, label: 'Website', warna: [t.terang, t.gelap], onTap: () => bukaLuar(kWeb))),
              ]),
            ),
          ]);
      }
      return null;
    }

    final isi = <Widget>[kepala];
    for (final kode in tampil) {
      if (kode == 'jam') continue; // jam ada di dalam kepala
      final w = bagian(kode);
      if (w != null) isi.add(w);
    }

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        final now = DateTime.now();
        if (_kembali == null || now.difference(_kembali!) > const Duration(seconds: 2)) {
          _kembali = now;
          ScaffoldMessenger.of(context)
            ..hideCurrentSnackBar()
            ..showSnackBar(const SnackBar(content: Text('Tekan sekali lagi untuk keluar'), behavior: SnackBarBehavior.floating));
          return;
        }
        SystemNavigator.pop();
      },
      child: Scaffold(
        bottomNavigationBar: const BannerSinkron(),
        body: MediaQuery(
          data: mq.copyWith(textScaler: TextScaler.linear(a.skalaHuruf)),
          child: ListView(
            padding: EdgeInsets.zero,
            children: [
              ...isi,
              const SizedBox(height: 14),
              const Center(
                child: Text('Tim Safari Maulid 2026', style: TextStyle(color: kInk, fontSize: 12.5, fontWeight: FontWeight.w700)),
              ),
              Center(
                child: InkWell(
                  borderRadius: BorderRadius.circular(8),
                  onTap: () => bukaLuar(kWeb),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    child: Text('safarimaulid.web.id',
                        style: TextStyle(color: t.utama, fontSize: 12, fontWeight: FontWeight.w700, decoration: TextDecoration.underline, decorationColor: t.utama)),
                  ),
                ),
              ),
              SizedBox(height: 12 + mq.padding.bottom),
            ],
          ),
        ),
      ),
    );
  }
}

/// Deretan tombol kitab yang bisa digeser, dengan panah kecil di kiri & kanan.
class _BarisKitab extends StatefulWidget {
  final double tinggi;
  const _BarisKitab({required this.tinggi});
  @override
  State<_BarisKitab> createState() => _BarisKitabState();
}

class _BarisKitabState extends State<_BarisKitab> with SingleTickerProviderStateMixin {
  final _gulir = ScrollController();
  bool _kiri = false, _kanan = true;
  // bergulir sendiri tanpa henti; berhenti sejenak saat disentuh
  late final Ticker _tik;
  Duration _akhir = Duration.zero;
  DateTime _henti = DateTime.now().add(const Duration(milliseconds: 1200));

  @override
  void initState() {
    super.initState();
    _gulir.addListener(_cek);
    WidgetsBinding.instance.addPostFrameCallback((_) => _cek());
    _tik = createTicker((now) {
      final dt = (_akhir == Duration.zero ? 16 : (now - _akhir).inMilliseconds).clamp(0, 50);
      _akhir = now;
      if (!_gulir.hasClients || DateTime.now().isBefore(_henti)) return;
      if (_gulir.position.isScrollingNotifier.value) return;
      _gulir.jumpTo(_gulir.offset + dt * 0.03); // ±30 piksel per detik
    })..start();
  }

  void _tahan([int ms = 4000]) => _henti = DateTime.now().add(Duration(milliseconds: ms));

  void _cek() {
    if (!_gulir.hasClients) return;
    final p = _gulir.position;
    final kiri = p.pixels > 2;
    const kanan = true; // deretan berputar tanpa ujung
    if (kiri != _kiri || kanan != _kanan) setState(() {
      _kiri = kiri;
      _kanan = kanan;
    });
  }

  void _geser(int arah) {
    if (!_gulir.hasClients) return;
    _tahan();
    final p = _gulir.position;
    final tujuan = (p.pixels + arah * p.viewportDimension * 0.7).clamp(0.0, p.maxScrollExtent);
    _gulir.animateTo(tujuan, duration: const Duration(milliseconds: 300), curve: Curves.easeOut);
  }

  @override
  void dispose() {
    _tik.dispose();
    _gulir.dispose();
    super.dispose();
  }

  Widget _panah(IconData ikon, VoidCallback onTap, Color warna) {
    return Material(
      color: Colors.white,
      shape: const CircleBorder(side: BorderSide(color: Color(0xFFE8DCC6))),
      elevation: 2,
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: SizedBox(width: 28, height: 28, child: Icon(ikon, size: 20, color: warna)),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final a = Atur.i;
    final t = a.tema;
    return SizedBox(
      height: widget.tinggi,
      child: Stack(alignment: Alignment.center, children: [
        NotificationListener<ScrollNotification>(
          onNotification: (n) {
            if (n is ScrollStartNotification && n.dragDetails != null) _tahan();
            if (n is UserScrollNotification) _tahan();
            _cek();
            return false;
          },
          child: Listener(
            onPointerDown: (_) => _tahan(),
            child: ListView.builder(
            controller: _gulir,
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.only(left: 12),
            // tanpa itemCount: deretan kitab diulang terus (berputar)
            itemBuilder: (context, i) {
              final k = kKitab[i % kKitab.length];
              return Padding(
                padding: const EdgeInsets.only(right: 8),
                child: Material(
                color: Colors.white,
                borderRadius: BorderRadius.circular(22),
                child: InkWell(
                  borderRadius: BorderRadius.circular(22),
                  onTap: () => bukaHalaman(context, 'kitab.php?k=${k.$1}', k.$2),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(22),
                      border: Border.all(color: const Color(0xFFE8DCC6)),
                    ),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      Icon(Icons.menu_book_rounded, color: t.utama, size: 18 * a.skalaIkon),
                      const SizedBox(width: 6),
                      Text(k.$2, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13, color: kInk)),
                    ]),
                  ),
                ),
              ),
              );
            },
          ),
          ),
        ),
        if (_kiri) Positioned(left: 4, child: _panah(Icons.chevron_left_rounded, () => _geser(-1), t.utama)),
        if (_kanan) Positioned(right: 4, child: _panah(Icons.chevron_right_rounded, () => _geser(1), t.utama)),
      ]),
    );
  }
}

class _Judul extends StatelessWidget {
  final String teks;
  const _Judul(this.teks);
  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
      child: Row(children: [
        Container(width: 4, height: 16, decoration: BoxDecoration(color: kGold2, borderRadius: BorderRadius.circular(3))),
        const SizedBox(width: 8),
        Text(teks, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: kInk)),
      ]),
    );
  }
}

/// Membuka menu: halaman bawaan aplikasi (#...) atau halaman web.
void bukaMenu(BuildContext context, Menu menu) {
  if (menu.alamat == '#sholat') {
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => const HalamanSholat()));
  } else if (menu.alamat == '#catatan') {
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => const HalamanCatatan()));
  } else {
    bukaHalaman(context, menu.alamat, Atur.i.menuNama[menu.judul] ?? menu.judul);
  }
}

const List<(String, Color, Color)> kWarnaMenu = [
  ('Merah marun', Color(0xFFB0302C), Color(0xFF6B1010)),
  ('Hijau', Color(0xFF2E9D5B), Color(0xFF14572F)),
  ('Biru', Color(0xFF3E8EDE), Color(0xFF14427A)),
  ('Ungu', Color(0xFF9C5BD1), Color(0xFF4E1C7A)),
  ('Oranye', Color(0xFFF59E3B), Color(0xFFB24A07)),
  ('Toska', Color(0xFF26B5B0), Color(0xFF0B5E5B)),
  ('Emas', Color(0xFFE3C77D), Color(0xFF9A6B12)),
  ('Merah muda', Color(0xFFEC6F9E), Color(0xFF9C1E52)),
  ('Abu-abu', Color(0xFF8A9BA8), Color(0xFF37474F)),
];

/// Menu yang muncul saat kotak menu ditekan lama.
Future<void> pilihanMenu(BuildContext context, Menu menu) async {
  HapticFeedback.mediumImpact();
  final a = Atur.i;
  final t = a.tema;
  final nama = a.menuNama[menu.judul] ?? menu.judul;
  await showModalBottomSheet(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    backgroundColor: kCream,
    builder: (c) => SafeArea(
      child: StatefulBuilder(builder: (c, setS) {
        final idx = a.urutanMenu.indexOf(menu.judul);
        void geser(int ke) {
          a.ubah((x) {
            final i = x.urutanMenu.indexOf(menu.judul);
            if (i < 0) return;
            final m = x.urutanMenu.removeAt(i);
            x.urutanMenu.insert(ke.clamp(0, x.urutanMenu.length), m);
          });
          setS(() {});
        }
        Widget tombol(IconData i, String l, VoidCallback? f) => Expanded(
              child: InkWell(
                borderRadius: BorderRadius.circular(14),
                onTap: f,
                child: Opacity(
                  opacity: f == null ? .35 : 1,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    child: Column(children: [
                      Container(
                        width: 44,
                        height: 44,
                        decoration: BoxDecoration(color: Colors.white, shape: BoxShape.circle, border: Border.all(color: const Color(0xFFE8DCC6))),
                        child: Icon(i, color: t.utama),
                      ),
                      const SizedBox(height: 4),
                      Text(l, style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: kInk)),
                    ]),
                  ),
                ),
              ),
            );
        return Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Icon(menu.ikon, color: t.utama),
              const SizedBox(width: 8),
              Expanded(child: Text(a.menuNama[menu.judul] ?? menu.judul, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: kInk))),
              FilledButton.icon(
                style: FilledButton.styleFrom(backgroundColor: t.utama, visualDensity: VisualDensity.compact),
                onPressed: () {
                  Navigator.pop(c);
                  if (context.mounted) bukaMenu(context, menu);
                },
                icon: const Icon(Icons.open_in_new_rounded, size: 18),
                label: const Text('Buka'),
              ),
            ]),
            const SizedBox(height: 10),
            const Text('Pindahkan', style: TextStyle(fontWeight: FontWeight.w800, color: kMuted, fontSize: 12.5)),
            Row(children: [
              tombol(Icons.first_page_rounded, 'Paling depan', idx > 0 ? () => geser(0) : null),
              tombol(Icons.chevron_left_rounded, 'Ke kiri', idx > 0 ? () => geser(idx - 1) : null),
              tombol(Icons.chevron_right_rounded, 'Ke kanan', idx < a.urutanMenu.length - 1 ? () => geser(idx + 1) : null),
              tombol(Icons.last_page_rounded, 'Paling akhir', idx < a.urutanMenu.length - 1 ? () => geser(a.urutanMenu.length) : null),
            ]),
            const SizedBox(height: 6),
            const Text('Warna', style: TextStyle(fontWeight: FontWeight.w800, color: kMuted, fontSize: 12.5)),
            const SizedBox(height: 6),
            Wrap(spacing: 8, runSpacing: 8, children: [
              GestureDetector(
                onTap: () {
                  a.ubah((x) => x.menuWarna.remove(menu.judul));
                  setS(() {});
                },
                child: Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    gradient: LinearGradient(colors: [t.terang, t.utama]),
                    shape: BoxShape.circle,
                    border: Border.all(color: a.menuWarna[menu.judul] == null ? kInk : Colors.white, width: 3),
                  ),
                  child: const Icon(Icons.auto_awesome_rounded, color: Colors.white, size: 15),
                ),
              ),
              for (var i = 0; i < kWarnaMenu.length; i++)
                GestureDetector(
                  onTap: () {
                    a.ubah((x) => x.menuWarna[menu.judul] = i);
                    setS(() {});
                  },
                  child: Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      gradient: LinearGradient(colors: [kWarnaMenu[i].$2, kWarnaMenu[i].$3]),
                      shape: BoxShape.circle,
                      border: Border.all(color: a.menuWarna[menu.judul] == i ? kInk : Colors.white, width: 3),
                    ),
                  ),
                ),
            ]),
            const SizedBox(height: 8),
            const Divider(height: 16),
            ListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              leading: Icon(Icons.drive_file_rename_outline_rounded, color: t.utama),
              title: const Text('Ganti nama tampilan', style: TextStyle(fontWeight: FontWeight.w700)),
              subtitle: Text(nama),
              onTap: () async {
                final ctl = TextEditingController(text: a.menuNama[menu.judul] ?? menu.judul);
                final baru = await showDialog<String>(
                  context: c,
                  builder: (d) => AlertDialog(
                    title: const Text('Nama menu'),
                    content: TextField(controller: ctl, autofocus: true, maxLength: 20, decoration: InputDecoration(hintText: menu.judul)),
                    actions: [
                      TextButton(onPressed: () => Navigator.pop(d, ''), child: const Text('Nama asli')),
                      FilledButton(onPressed: () => Navigator.pop(d, ctl.text.trim()), child: const Text('Simpan')),
                    ],
                  ),
                );
                if (baru == null) return;
                a.ubah((x) {
                  if (baru.isEmpty || baru == menu.judul) {
                    x.menuNama.remove(menu.judul);
                  } else {
                    x.menuNama[menu.judul] = baru;
                  }
                });
                setS(() {});
              },
            ),
            if (!menu.alamat.startsWith('#'))
              ListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                leading: Icon(Icons.share_rounded, color: t.utama),
                title: const Text('Bagikan lewat WhatsApp', style: TextStyle(fontWeight: FontWeight.w700)),
                onTap: () {
                  Navigator.pop(c);
                  bukaLuar('https://wa.me/?text=${Uri.encodeComponent('$nama — Safari Maulid\n$kWeb${menu.alamat}')}');
                },
              ),
            if (!menu.alamat.startsWith('#'))
              ListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                leading: Icon(Icons.public_rounded, color: t.utama),
                title: const Text('Buka di browser', style: TextStyle(fontWeight: FontWeight.w700)),
                onTap: () {
                  Navigator.pop(c);
                  bukaLuar('$kWeb${menu.alamat}');
                },
              ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              leading: const Icon(Icons.visibility_off_rounded, color: Color(0xFFC62828)),
              title: const Text('Sembunyikan menu ini', style: TextStyle(fontWeight: FontWeight.w700, color: Color(0xFFC62828))),
              subtitle: const Text('Bisa ditampilkan lagi di Pengaturan › Menu utama'),
              onTap: () {
                Navigator.pop(c);
                a.ubah((x) => x.menuSembunyi.add(menu.judul));
              },
            ),
            if (a.menuWarna.containsKey(menu.judul) || a.menuNama.containsKey(menu.judul))
              ListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                leading: Icon(Icons.restart_alt_rounded, color: t.utama),
                title: const Text('Kembalikan warna & nama asli', style: TextStyle(fontWeight: FontWeight.w700)),
                onTap: () {
                  a.ubah((x) {
                    x.menuWarna.remove(menu.judul);
                    x.menuNama.remove(menu.judul);
                  });
                  setS(() {});
                },
              ),
          ]),
        );
      }),
    ),
  );
}

class _KotakMenu extends StatelessWidget {
  final Menu menu;
  const _KotakMenu({required this.menu});
  @override
  Widget build(BuildContext context) {
    final t = Atur.i.tema;
    final k = Atur.i.skalaIkon;
    final login = menu.judul == 'Login';
    final wi = Atur.i.menuWarna[menu.judul];
    final warna = (wi != null && wi >= 0 && wi < kWarnaMenu.length) ? kWarnaMenu[wi] : null;
    final judul = Atur.i.menuNama[menu.judul] ?? menu.judul;
    return Material(
      color: login ? t.utama : Colors.white,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () => bukaMenu(context, menu),
        onLongPress: () => pilihanMenu(context, menu),
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: login ? t.utama : const Color(0xFFE8DCC6)),
          ),
          child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
            Container(
              width: 40 * k,
              height: 40 * k,
              decoration: BoxDecoration(
                gradient: login
                    ? const LinearGradient(colors: [kGold, kGold2])
                    : warna != null
                        ? LinearGradient(colors: [warna.$2, warna.$3], begin: Alignment.topLeft, end: Alignment.bottomRight)
                        : LinearGradient(colors: [t.terang, t.utama], begin: Alignment.topLeft, end: Alignment.bottomRight),
                borderRadius: BorderRadius.circular(12 * k),
              ),
              child: Icon(menu.ikon, color: login ? t.gelap : (warna != null ? Colors.white : t.aksen), size: 22 * k),
            ),
            const SizedBox(height: 5),
            Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              if (perluInternet(menu.alamat)) ...[
                Icon(Icons.wifi_rounded, size: 11, color: login ? Colors.white70 : kMuted),
                const SizedBox(width: 2),
              ],
              Flexible(
                child: Text(judul, maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5, color: login ? Colors.white : kInk)),
              ),
            ]),
          ]),
        ),
      ),
    );
  }
}

class _Tautan extends StatelessWidget {
  final IconData ikon;
  final String label;
  final List<Color> warna;
  final VoidCallback onTap;
  const _Tautan({required this.ikon, required this.label, required this.warna, required this.onTap});
  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(16),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 9),
        decoration: BoxDecoration(gradient: LinearGradient(colors: warna), borderRadius: BorderRadius.circular(14)),
        child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          Icon(ikon, color: Colors.white, size: 20),
          const SizedBox(width: 6),
          Text(label, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 12.5)),
        ]),
      ),
    );
  }
}

/// Teks berjalan (marquee) sederhana yang berulang tanpa putus.
class _TeksBerjalan extends StatefulWidget {
  final String teks;
  final TextStyle gaya;
  final double kecepatan;
  const _TeksBerjalan({required this.teks, required this.gaya, this.kecepatan = 1.0});
  @override
  State<_TeksBerjalan> createState() => _TeksBerjalanState();
}

class _TeksBerjalanState extends State<_TeksBerjalan> {
  final _gulir = ScrollController();
  Timer? _t;
  double _pos = 0;

  double get _lebar {
    final tp = TextPainter(text: TextSpan(text: '${widget.teks}          ', style: widget.gaya), textDirection: TextDirection.ltr, maxLines: 1)
      ..layout();
    return tp.width;
  }

  @override
  void initState() {
    super.initState();
    _t = Timer.periodic(const Duration(milliseconds: 30), (_) {
      if (!_gulir.hasClients) return;
      final w = _lebar;
      _pos += 1.1 * widget.kecepatan;
      if (_pos >= w) _pos -= w;
      _gulir.jumpTo(_pos.clamp(0.0, _gulir.position.maxScrollExtent));
    });
  }

  @override
  void didUpdateWidget(covariant _TeksBerjalan old) {
    super.didUpdateWidget(old);
    if (old.teks != widget.teks) _pos = 0;
  }

  @override
  void dispose() {
    _t?.cancel();
    _gulir.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final satu = '${widget.teks}          ';
    return IgnorePointer(
      child: SingleChildScrollView(
        controller: _gulir,
        scrollDirection: Axis.horizontal,
        physics: const NeverScrollableScrollPhysics(),
        child: Padding(
          padding: const EdgeInsets.only(left: 10),
          child: Center(child: Text(satu * 4, maxLines: 1, softWrap: false, style: widget.gaya)),
        ),
      ),
    );
  }
}

class _KartuJadwal extends StatelessWidget {
  final Map<String, dynamic> data;
  const _KartuJadwal({required this.data});

  String _v(String k) => (data[k] ?? '').toString().trim();

  String? _wa() {
    final m = RegExp(r'(\+?62|0)8[\d\s\-.]{7,14}').firstMatch(_v('khodim'));
    if (m == null) return null;
    var hp = m.group(0)!.replaceAll(RegExp(r'\D'), '');
    if (hp.startsWith('0')) hp = '62${hp.substring(1)}';
    return hp;
  }

  @override
  Widget build(BuildContext context) {
    final peta = _v('peta_url');
    final wa = _wa();
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE8DCC6)),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (_v('hijriah').isNotEmpty)
          Text('${_v('hari')} · ${_v('hijriah')}', style: const TextStyle(color: kMuted, fontSize: 12, fontWeight: FontWeight.w600)),
        const SizedBox(height: 2),
        Text(_v('nama_tempat'), style: const TextStyle(color: kInk, fontSize: 16, fontWeight: FontWeight.w800)),
        if (_v('tag').isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(_v('tag'), style: const TextStyle(color: kGold2, fontSize: 12, fontWeight: FontWeight.w700)),
          ),
        if (_v('alamat').isNotEmpty) ...[
          const SizedBox(height: 6),
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Icon(Icons.place_rounded, size: 16, color: kMaroon),
            const SizedBox(width: 4),
            Expanded(child: Text(_v('alamat'), style: const TextStyle(fontSize: 13, height: 1.3))),
          ]),
        ],
        if (_v('khodim').isNotEmpty) ...[
          const SizedBox(height: 4),
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Icon(Icons.person_rounded, size: 16, color: kMaroon),
            const SizedBox(width: 4),
            Expanded(child: Text(_v('khodim'), style: const TextStyle(fontSize: 13, height: 1.3))),
          ]),
        ],
        if (peta.isNotEmpty || wa != null) ...[
          const SizedBox(height: 8),
          Wrap(spacing: 8, children: [
            if (peta.isNotEmpty)
              FilledButton.icon(
                style: FilledButton.styleFrom(backgroundColor: kMaroon, visualDensity: VisualDensity.compact),
                onPressed: () => bukaLuar(peta),
                icon: const Icon(Icons.map_rounded, size: 18),
                label: const Text('Peta'),
              ),
            if (wa != null)
              FilledButton.icon(
                style: FilledButton.styleFrom(backgroundColor: const Color(0xFF1FA855), visualDensity: VisualDensity.compact),
                onPressed: () => bukaLuar('https://wa.me/$wa'),
                icon: const Icon(Icons.chat_rounded, size: 18),
                label: const Text('WhatsApp'),
              ),
          ]),
        ],
      ]),
    );
  }
}

// =====================================================================
// HALAMAN PENGATURAN
// =====================================================================
class HalamanPengaturan extends StatelessWidget {
  const HalamanPengaturan({super.key});

  static const _namaKecepatan = {25: 'Lambat', 50: 'Sedang', 80: 'Cepat'};

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Atur.i,
      builder: (context, _) {
        final a = Atur.i;
        final t = a.tema;
        return Scaffold(
          appBar: AppBar(title: const Text('Pengaturan')),
          body: ListView(padding: const EdgeInsets.only(bottom: 24), children: [
            // ---------------- bagian halaman depan
            const _JudulAtur('Bagian halaman depan', 'Geser ☰ untuk mengubah urutan, matikan untuk menyembunyikan.'),
            _Kartu(
              child: ReorderableListView(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                buildDefaultDragHandles: false,
                onReorder: (lama, baru) => a.ubah((x) {
                  if (baru > lama) baru--;
                  final b = x.urutanBagian.removeAt(lama);
                  x.urutanBagian.insert(baru, b);
                }),
                children: [
                  for (var i = 0; i < a.urutanBagian.length; i++)
                    _BarisUrut(
                      key: ValueKey('b_${a.urutanBagian[i]}'),
                      index: i,
                      judul: kBagian.firstWhere((b) => b.$1 == a.urutanBagian[i]).$2,
                      aktif: !a.bagianSembunyi.contains(a.urutanBagian[i]),
                      warna: t.utama,
                      onUbah: (v) => a.ubah((x) {
                        if (v) {
                          x.bagianSembunyi.remove(x.urutanBagian[i]);
                        } else {
                          x.bagianSembunyi.add(x.urutanBagian[i]);
                        }
                      }),
                    ),
                ],
              ),
            ),
            // ---------------- menu utama
            const _JudulAtur('Menu utama', 'Atur menu yang tampil, urutan, dan jumlah kolom.'),
            _Kartu(
              child: Column(children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 12, 14, 4),
                  child: Row(children: [
                    const Expanded(child: Text('Jumlah kolom', style: TextStyle(fontWeight: FontWeight.w600))),
                    SegmentedButton<int>(
                      segments: const [ButtonSegment(value: 3, label: Text('3')), ButtonSegment(value: 4, label: Text('4'))],
                      selected: {a.kolom},
                      showSelectedIcon: false,
                      onSelectionChanged: (v) => a.ubah((x) => x.kolom = v.first),
                    ),
                  ]),
                ),
                ReorderableListView(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  buildDefaultDragHandles: false,
                  onReorder: (lama, baru) => a.ubah((x) {
                    if (baru > lama) baru--;
                    final m = x.urutanMenu.removeAt(lama);
                    x.urutanMenu.insert(baru, m);
                  }),
                  children: [
                    for (var i = 0; i < a.urutanMenu.length; i++)
                      _BarisUrut(
                        key: ValueKey('m_${a.urutanMenu[i]}'),
                        index: i,
                        judul: a.urutanMenu[i],
                        ikon: kMenu.firstWhere((m) => m.judul == a.urutanMenu[i]).ikon,
                        aktif: !a.menuSembunyi.contains(a.urutanMenu[i]),
                        warna: t.utama,
                        onUbah: (v) => a.ubah((x) {
                          if (v) {
                            x.menuSembunyi.remove(x.urutanMenu[i]);
                          } else {
                            x.menuSembunyi.add(x.urutanMenu[i]);
                          }
                        }),
                      ),
                  ],
                ),
              ]),
            ),

            // ---------------- warna & ukuran
            const _JudulAtur('Warna & ukuran', 'Berlaku untuk halaman depan dan bilah judul aplikasi.'),
            _Kartu(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 12, 14, 6),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const Text('Warna utama', style: TextStyle(fontWeight: FontWeight.w600)),
                  const SizedBox(height: 8),
                  Wrap(spacing: 10, runSpacing: 10, children: [
                    for (var i = 0; i < kTema.length; i++)
                      InkWell(
                        borderRadius: BorderRadius.circular(30),
                        onTap: () => a.ubah((x) => x.temaKe = i),
                        child: Column(children: [
                          Container(
                            width: 40,
                            height: 40,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              gradient: LinearGradient(colors: [kTema[i].terang, kTema[i].gelap]),
                              border: Border.all(color: a.temaKe == i ? kGold2 : Colors.transparent, width: 3),
                            ),
                            child: a.temaKe == i ? const Icon(Icons.check_rounded, color: Colors.white, size: 20) : null,
                          ),
                          const SizedBox(height: 3),
                          Text(kTema[i].nama, style: const TextStyle(fontSize: 11)),
                        ]),
                      ),
                  ]),
                  const SizedBox(height: 10),
                  _Geser(
                    judul: 'Ukuran tulisan',
                    nilai: a.skalaHuruf,
                    min: 0.85,
                    max: 1.3,
                    bagi: 9,
                    label: '${(a.skalaHuruf * 100).round()}%',
                    warna: t.utama,
                    onUbah: (v) => a.ubah((x) => x.skalaHuruf = v),
                  ),
                  _Geser(
                    judul: 'Ukuran ikon menu',
                    nilai: a.skalaIkon,
                    min: 0.8,
                    max: 1.4,
                    bagi: 12,
                    label: '${(a.skalaIkon * 100).round()}%',
                    warna: t.utama,
                    onUbah: (v) => a.ubah((x) => x.skalaIkon = v),
                  ),
                  _Geser(
                    judul: 'Kecepatan tulisan berjalan',
                    nilai: a.kecepatanJalan,
                    min: 0.5,
                    max: 3.0,
                    bagi: 10,
                    label: '${a.kecepatanJalan.toStringAsFixed(2)}x',
                    warna: t.utama,
                    onUbah: (v) => a.ubah((x) => x.kecepatanJalan = v),
                  ),
                ]),
              ),
            ),

            // ---------------- tampilan web
            const _JudulAtur('Tampilan halaman (jadwal, kitab, galeri, dll.)',
                'Berlaku saat halaman dibuka berikutnya.'),
            _Kartu(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 12, 14, 6),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  _Geser(
                    judul: 'Ukuran teks halaman',
                    nilai: a.webZoom.toDouble(),
                    min: 80,
                    max: 150,
                    bagi: 14,
                    label: '${a.webZoom}%',
                    warna: t.utama,
                    onUbah: (v) => a.ubah((x) => x.webZoom = v.round(), web: true),
                  ),
                  _Geser(
                    judul: 'Ukuran huruf Arab kitab',
                    nilai: a.webHurufArab.toDouble(),
                    min: 20,
                    max: 48,
                    bagi: 14,
                    label: '${a.webHurufArab}',
                    warna: t.utama,
                    onUbah: (v) => a.ubah((x) => x.webHurufArab = v.round(), web: true),
                  ),
                  Row(children: [
                    const Expanded(child: Text('Kecepatan gulir otomatis kitab', style: TextStyle(fontWeight: FontWeight.w600))),
                    SegmentedButton<int>(
                      segments: [
                        for (final e in _namaKecepatan.entries) ButtonSegment(value: e.key, label: Text(e.value)),
                      ],
                      selected: {a.webGulir},
                      showSelectedIcon: false,
                      style: const ButtonStyle(visualDensity: VisualDensity.compact),
                      onSelectionChanged: (v) => a.ubah((x) => x.webGulir = v.first, web: true),
                    ),
                  ]),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Tampilkan terjemah kitab', style: TextStyle(fontWeight: FontWeight.w600)),
                    value: a.webTerjemah,
                    activeTrackColor: t.utama,
                    onChanged: (v) => a.ubah((x) => x.webTerjemah = v, web: true),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Tampilkan penghitung tasbih', style: TextStyle(fontWeight: FontWeight.w600)),
                    subtitle: const Text('Butir tasbih & tombol Hitung di bacaan berulang'),
                    value: a.webTasbih,
                    activeTrackColor: t.utama,
                    onChanged: (v) => a.ubah((x) => x.webTasbih = v, web: true),
                  ),
                ]),
              ),
            ),

            // ---------------- notifikasi & iklan
            const _JudulAtur('Notifikasi & iklan', 'Nyalakan atau matikan pengingat dan iklan.'),
            _Kartu(
              child: ListenableBuilder(
                listenable: SholatApp.i,
                builder: (context, _) {
                  final s = SholatApp.i;
                  return Column(children: [
                    SwitchListTile(
                      secondary: Icon(Icons.campaign_rounded, color: t.utama),
                      title: const Text('Notifikasi waktu sholat & adzan', style: TextStyle(fontWeight: FontWeight.w600)),
                      subtitle: const Text('Matikan bila tidak ingin ada adzan / pengingat sholat'),
                      value: s.adzan,
                      activeTrackColor: t.utama,
                      onChanged: (v) async {
                        if (v) await Permission.notification.request();
                        s.simpan({'adzan': v});
                      },
                    ),
                    SwitchListTile(
                      secondary: Icon(Icons.star_rounded, color: t.utama),
                      title: const Text('Pengingat waktu istimewa', style: TextStyle(fontWeight: FontWeight.w600)),
                      value: s.istimewa,
                      activeTrackColor: t.utama,
                      onChanged: (v) => s.simpan({'istimewa': v}),
                    ),
                    SwitchListTile(
                      secondary: Icon(Icons.event_available_rounded, color: t.utama),
                      title: const Text('Pengingat jadwal Safari Maulid', style: TextStyle(fontWeight: FontWeight.w600)),
                      subtitle: const Text('H-1 & hari H, walau aplikasi tidak dibuka'),
                      value: s.jadwal,
                      activeTrackColor: t.utama,
                      onChanged: (v) async {
                        if (v) await Permission.notification.request();
                        s.simpan({'jadwal': v});
                      },
                    ),
                    SwitchListTile(
                      secondary: Icon(Icons.campaign_outlined, color: t.utama),
                      title: const Text('Iklan saat aplikasi dibuka', style: TextStyle(fontWeight: FontWeight.w600)),
                      subtitle: const Text('Info Kalender Safari Maulid'),
                      value: a.iklan,
                      activeTrackColor: t.utama,
                      onChanged: (v) => a.ubah((x) => x.iklan = v),
                    ),
                    const KartuOffline(),
                    ListTile(
                      leading: Icon(Icons.access_time_filled_rounded, color: t.utama),
                      title: const Text('Pengaturan waktu sholat lainnya', style: TextStyle(fontWeight: FontWeight.w600)),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const HalamanSholat())),
                    ),
                  ]);
                },
              ),
            ),

            const _JudulAtur('Tentang aplikasi', 'Safari Maulid Karesidenan Madiun — versi $kVersi'),
            _Kartu(
              child: Column(children: [
                ListTile(
                  leading: Icon(Icons.privacy_tip_rounded, color: t.utama),
                  title: const Text('Kebijakan Privasi'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => bukaHalaman(context, 'kebijakan-privasi.php', 'Kebijakan Privasi'),
                ),
                ListTile(
                  leading: Icon(Icons.language_rounded, color: t.utama),
                  title: const Text('Website safarimaulid.web.id'),
                  trailing: const Icon(Icons.open_in_new_rounded, size: 20),
                  onTap: () => bukaLuar(kWeb),
                ),
              ]),
            ),

            const SizedBox(height: 14),
            Center(
              child: TextButton.icon(
                style: TextButton.styleFrom(foregroundColor: t.utama),
                icon: const Icon(Icons.restart_alt_rounded),
                label: const Text('Kembalikan ke pengaturan awal'),
                onPressed: () async {
                  final ok = await showDialog<bool>(
                    context: context,
                    builder: (c) => AlertDialog(
                      title: const Text('Kembalikan pengaturan?'),
                      content: const Text('Semua tampilan akan kembali seperti awal.'),
                      actions: [
                        TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Batal')),
                        FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Kembalikan')),
                      ],
                    ),
                  );
                  if (ok == true) a.kembalikanAwal();
                },
              ),
            ),
          ]),
        );
      },
    );
  }
}

class _JudulAtur extends StatelessWidget {
  final String judul;
  final String ket;
  const _JudulAtur(this.judul, this.ket);
  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 18, 18, 8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(judul, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: kInk)),
        const SizedBox(height: 2),
        Text(ket, style: const TextStyle(fontSize: 12, color: kMuted)),
      ]),
    );
  }
}

class _Kartu extends StatelessWidget {
  final Widget child;
  const _Kartu({required this.child});
  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFE8DCC6)),
      ),
      clipBehavior: Clip.antiAlias,
      child: child,
    );
  }
}

class _BarisUrut extends StatelessWidget {
  final int index;
  final String judul;
  final IconData? ikon;
  final bool aktif;
  final Color warna;
  final ValueChanged<bool> onUbah;
  const _BarisUrut({
    super.key,
    required this.index,
    required this.judul,
    this.ikon,
    required this.aktif,
    required this.warna,
    required this.onUbah,
  });
  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white,
      child: ListTile(
        dense: true,
        leading: ReorderableDragStartListener(
          index: index,
          child: const Padding(
            padding: EdgeInsets.all(6),
            child: Icon(Icons.drag_handle_rounded, color: kMuted),
          ),
        ),
        title: Row(children: [
          if (ikon != null) ...[Icon(ikon, size: 18, color: aktif ? warna : kMuted), const SizedBox(width: 8)],
          Expanded(
            child: Text(judul,
                style: TextStyle(fontWeight: FontWeight.w600, color: aktif ? kInk : kMuted)),
          ),
        ]),
        trailing: Switch(value: aktif, activeTrackColor: warna, onChanged: onUbah),
      ),
    );
  }
}

class _Geser extends StatelessWidget {
  final String judul;
  final double nilai;
  final double min;
  final double max;
  final int bagi;
  final String label;
  final Color warna;
  final ValueChanged<double> onUbah;
  const _Geser({
    required this.judul,
    required this.nilai,
    required this.min,
    required this.max,
    required this.bagi,
    required this.label,
    required this.warna,
    required this.onUbah,
  });
  @override
  Widget build(BuildContext context) {
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        Expanded(child: Text(judul, style: const TextStyle(fontWeight: FontWeight.w600))),
        Text(label, style: TextStyle(color: warna, fontWeight: FontWeight.w800)),
      ]),
      Slider(
        value: nilai.clamp(min, max),
        min: min,
        max: max,
        divisions: bagi,
        activeColor: warna,
        onChanged: onUbah,
      ),
    ]);
  }
}

// =====================================================================
// HALAMAN WEB (isi dari safarimaulid.web.id)
// =====================================================================
class HalamanWeb extends StatefulWidget {
  final String alamat;
  final String judul;
  const HalamanWeb({super.key, required this.alamat, required this.judul});
  @override
  State<HalamanWeb> createState() => _HalamanWebState();
}

class _HalamanWebState extends State<HalamanWeb> {
  InAppWebViewController? _web;
  bool _layarMenyala = false;

  /// Halaman kitab: layar HP dibuat tetap menyala (tidak mati otomatis).
  void _aturLayar(WebUri? url) {
    final kitab = (url?.path ?? '').contains('kitab.php');
    if (kitab == _layarMenyala) return;
    _layarMenyala = kitab;
    kLayar.invokeMethod('nyala', kitab).catchError((_) {});
  }

  @override
  void dispose() {
    if (_layarMenyala) kLayar.invokeMethod('nyala', false).catchError((_) {});
    super.dispose();
  }
  late final PullToRefreshController _tarik;
  late String _judul = widget.judul;
  double _progres = 0;
  bool _pertamaSelesai = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _tarik = PullToRefreshController(
      settings: PullToRefreshSettings(color: kMaroon),
      onRefresh: () async {
        await _segarkan();
      },
    );
  }

  bool _hostSendiri(Uri? u) => u != null && kHostSendiri.contains(u.host.toLowerCase());

  void _pesan(String t) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(t), behavior: SnackBarBehavior.floating, backgroundColor: kMaroonDeep));
  }

  /// Unduh berkas (foto galeri, dll.) lewat DownloadManager Android -> folder Pictures/Download "SafariMaulid".
  Future<bool> _unduh(String url, String nama) async {
    if (url.isEmpty || !(url.startsWith('http://') || url.startsWith('https://'))) return false;
    try {
      // Android 9 ke bawah perlu izin penyimpanan
      if (Platform.isAndroid) {
        final st = await Permission.storage.status;
        if (!st.isGranted) await Permission.storage.request();
      }
      final berkas = await kUnduh.invokeMethod<String>('unduh', {'url': url, 'nama': nama, 'ua': kUaHttp});
      _pesan('Mengunduh ${berkas ?? 'berkas'}… lihat di notifikasi / Galeri');
      return true;
    } catch (_) {
      _pesan('Gagal mengunduh, membuka di browser…');
      return false;
    }
  }

  Future<void> _bukaLuar(Uri u) async {
    try {
      final ok = await launchUrl(u, mode: LaunchMode.externalApplication);
      if (!ok) _pesan('Tidak ada aplikasi untuk membuka tautan ini.');
    } catch (_) {
      _pesan('Tidak dapat membuka tautan.');
    }
  }

  Future<void> _kembali() async {
    if (_error != null) {
      setState(() => _error = null);
    }
    final web = _web;
    if (web != null && await web.canGoBack()) {
      await web.goBack();
      return;
    }
    if (mounted) Navigator.of(context).pop();
  }

  Future<void> _cobaLagi() async {
    setState(() {
      _error = null;
      _progres = 0;
    });
    final url = await _web?.getUrl();
    await _web?.loadUrl(urlRequest: URLRequest(url: url ?? WebUri(widget.alamat)));
  }

  /// Ambil versi terbaru langsung dari web (melewati data tersimpan di HP).
  DateTime? _segarTerakhir;
  Future<void> _segarkan() async {
    final kini = DateTime.now();
    if (_segarTerakhir != null && kini.difference(_segarTerakhir!) < const Duration(seconds: 20)) {
      ScaffoldMessenger.maybeOf(context)
        ?..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(
          behavior: SnackBarBehavior.floating,
          duration: Duration(seconds: 2),
          shape: StadiumBorder(),
          margin: EdgeInsets.fromLTRB(60, 0, 60, 14),
          content: Text('Tunggu sebentar sebelum memuat ulang', textAlign: TextAlign.center, style: TextStyle(fontSize: 12)),
        ));
      return;
    }
    _segarTerakhir = kini;
    final now = await _web?.getUrl();
    if (now == null) return;
    final u = Uri.parse(now.toString());
    final q = Map<String, String>.from(u.queryParameters)..['segar'] = '1';
    await _web?.loadUrl(urlRequest: URLRequest(url: WebUri(u.replace(queryParameters: q).toString())));
  }

  /// Kembali ke menu utama aplikasi (halaman beranda web tidak dipakai di APK).
  void _keMenu() {
    if (mounted) Navigator.of(context).popUntil((r) => r.isFirst);
  }

  bool _halamanBeranda(Uri u) {
    final p = u.path.toLowerCase();
    return p == '/' || p.isEmpty || p == '/index.php' || p == '/index.html';
  }

  String _rapikanJudul(String? t) {
    if (t == null || t.trim().isEmpty) return _judul;
    final i = t.indexOf(' — ');
    var j = i > 0 ? t.substring(0, i) : t;
    if (j.toUpperCase().startsWith('SAFARI MAULID')) j = 'Safari Maulid';
    return j.trim();
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _kembali();
      },
      child: Scaffold(
        appBar: AppBar(
          leading: IconButton(icon: const Icon(Icons.arrow_back), onPressed: _kembali, tooltip: 'Kembali'),
          title: Text(_judul, maxLines: 1, overflow: TextOverflow.ellipsis),
          actions: [
            IconButton(icon: const Icon(Icons.refresh), tooltip: 'Muat ulang', onPressed: _segarkan),
            IconButton(
              icon: const Icon(Icons.grid_view_rounded),
              tooltip: 'Menu utama',
              onPressed: () => Navigator.of(context).popUntil((r) => r.isFirst),
            ),
          ],
          bottom: PreferredSize(
            preferredSize: const Size.fromHeight(3),
            child: (_progres < 1 && _error == null)
                ? LinearProgressIndicator(value: _progres, minHeight: 3, color: kGold, backgroundColor: Colors.transparent)
                : const SizedBox(height: 3),
          ),
        ),
        body: SafeArea(
          top: false,
          child: Stack(children: [
            InAppWebView(
              initialUrlRequest: URLRequest(url: WebUri(widget.alamat)),
              pullToRefreshController: _tarik,
              initialUserScripts: UnmodifiableListView<UserScript>([
                UserScript(source: Atur.i.skripWeb, injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START),
              ]),
              initialSettings: InAppWebViewSettings(
                javaScriptEnabled: true,
                domStorageEnabled: true,
                databaseEnabled: true,
                useShouldOverrideUrlLoading: true,
                useOnDownloadStart: true,
                mediaPlaybackRequiresUserGesture: false,
                allowsInlineMediaPlayback: true,
                supportZoom: true,
                builtInZoomControls: true,
                displayZoomControls: false,
                cacheEnabled: true,
                allowFileAccess: true,
                textZoom: Atur.i.webZoom,
                applicationNameForUserAgent: kUa,
              ),
              onWebViewCreated: (c) {
                _web = c;
                c.addJavaScriptHandler(handlerName: 'hariIstimewa', callback: tanganiHariIstimewa);
                c.addJavaScriptHandler(handlerName: 'hariPita', callback: tanganiHariPita);
          c.addJavaScriptHandler(handlerName: 'hariJadwal', callback: tanganiHariJadwal);
                c.addJavaScriptHandler(
                  handlerName: 'unduh',
                  callback: (a) async => _unduh(a.isNotEmpty ? '${a[0]}' : '', a.length > 1 ? '${a[1]}' : ''),
                );
                c.addJavaScriptHandler(
                  handlerName: 'cetak',
                  callback: (a) async {
                    try {
                      await c.printCurrentPage();
                      return true;
                    } catch (_) {
                      return false;
                    }
                  },
                );
              },
              onTitleChanged: (c, t) {
                final j = _rapikanJudul(t);
                if (j != _judul) setState(() => _judul = j);
              },
              onProgressChanged: (c, p) {
                setState(() => _progres = p / 100);
                if (p >= 100) _tarik.endRefreshing();
              },
              onUpdateVisitedHistory: (c, url, isReload) => _aturLayar(url),
              onLoadStop: (c, url) {
                _aturLayar(url);
                _tarik.endRefreshing();
                if (!_pertamaSelesai) setState(() => _pertamaSelesai = true);
              },
              onReceivedHttpError: (c, request, res) {
                // halaman utama ditolak hosting (proteksi bot / batas akses) -> tampilkan pesan yang jelas
                if (request.isForMainFrame == false) return;
                final kode = res.statusCode ?? 0;
                if (kode == 403 || kode == 404 || kode == 406 || kode == 409 || kode == 429 || kode == 503 || kode == 508) {
                  _tarik.endRefreshing();
                  setState(() {
                    _pertamaSelesai = true;
                    _error = 'blokir:$kode';
                  });
                }
              },
              onReceivedError: (c, request, error) {
                _tarik.endRefreshing();
                if (request.isForMainFrame == false) return;
                if (error.type == WebResourceErrorType.CANCELLED) return;
                setState(() {
                  _pertamaSelesai = true;
                  _error = error.description;
                });
              },
              shouldOverrideUrlLoading: (c, aksi) async {
                final u = aksi.request.url;
                if (u == null) return NavigationActionPolicy.ALLOW;
                final skema = u.scheme.toLowerCase();
                if (skema == 'about' || skema == 'data' || skema == 'javascript' || skema == 'blob') {
                  return NavigationActionPolicy.ALLOW;
                }
                if ((skema == 'http' || skema == 'https') && _hostSendiri(u)) {
                  // panel admin tidak dibuka di dalam aplikasi versi Play Store -> buka di browser
                  if (!kAdminDiApp && aksi.isForMainFrame && u.path.startsWith('/admin')) {
                    await _bukaLuar(u);
                    return NavigationActionPolicy.CANCEL;
                  }
                  // tautan ke beranda web (logo, keluar admin, dsb.) -> kembali ke menu utama aplikasi
                  // hanya bila diketuk pengguna; pengalihan otomatis (mis. verifikasi keamanan hosting) dibiarkan
                  if (aksi.isForMainFrame && aksi.hasGesture == true && _halamanBeranda(u)) {
                    _keMenu();
                    return NavigationActionPolicy.CANCEL;
                  }
                  return NavigationActionPolicy.ALLOW;
                }
                await _bukaLuar(u);
                return NavigationActionPolicy.CANCEL;
              },
              onDownloadStartRequest: (c, req) async {
                final u = req.url;
                final skema = u.scheme.toLowerCase();
                if (skema == 'http' || skema == 'https') {
                  final ok = await _unduh(u.toString(), req.suggestedFilename ?? '');
                  if (ok) return;
                }
                await _bukaLuar(u);
              },
              onPermissionRequest: (c, req) async {
                if (req.resources.contains(PermissionResourceType.CAMERA)) {
                  final st = await Permission.camera.request();
                  if (!st.isGranted) {
                    return PermissionResponse(resources: req.resources, action: PermissionResponseAction.DENY);
                  }
                }
                return PermissionResponse(resources: req.resources, action: PermissionResponseAction.GRANT);
              },
            ),
            if (!_pertamaSelesai)
              const ColoredBox(
                color: kCream,
                child: Center(child: CircularProgressIndicator(color: kMaroon)),
              ),
            if (_error != null) _LayarOffline(pesan: _error!, onCobaLagi: _cobaLagi, onBeranda: _keMenu),
          ]),
        ),
      ),
    );
  }
}

class _LayarOffline extends StatelessWidget {
  final String pesan;
  final VoidCallback onCobaLagi;
  final VoidCallback onBeranda;
  const _LayarOffline({required this.pesan, required this.onCobaLagi, required this.onBeranda});

  bool get blokir => pesan.startsWith('blokir:');

  @override
  Widget build(BuildContext context) {
    return Container(
      color: kCream,
      padding: const EdgeInsets.all(28),
      child: Center(
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(blokir ? Icons.hourglass_top_rounded : Icons.wifi_off_rounded, size: 50, color: kMaroon),
            const SizedBox(height: 10),
            Text(blokir ? 'Server sedang sibuk' : 'Tidak ada koneksi internet',
                textAlign: TextAlign.center, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800, color: kMaroon)),
            const SizedBox(height: 6),
            Text(
                blokir
                    ? 'Akses ke website dibatasi sementara oleh hosting. Tunggu 1–2 menit, lalu ketuk "Coba lagi".'
                    : 'Halaman ini belum tersimpan di HP. Jadwal, kitab, sejarah, pengurus, legalitas & panduan '
                        'tetap bisa dibuka dari data yang tersimpan saat terakhir online.',
                textAlign: TextAlign.center, style: const TextStyle(color: kMuted, height: 1.4)),
            const SizedBox(height: 20),
            FilledButton.icon(
              style: FilledButton.styleFrom(backgroundColor: kMaroon, padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14)),
              onPressed: onCobaLagi,
              icon: const Icon(Icons.refresh),
              label: const Text('Coba lagi'),
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(foregroundColor: kMaroon, padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12)),
              onPressed: onBeranda,
              icon: const Icon(Icons.grid_view_rounded),
              label: const Text('Kembali ke menu'),
            ),
            const SizedBox(height: 10),
            Text(blokir ? 'Kode ${pesan.substring(7)}' : pesan, textAlign: TextAlign.center, style: const TextStyle(fontSize: 11, color: Color(0xFFB0A391))),
          ]),
        ),
      ),
    );
  }
}


/// Pita pengingat waktu istimewa; bila lebih dari satu, berganti otomatis bergulir ke atas.
class _PitaIstimewa extends StatefulWidget {
  final Tema tema;
  const _PitaIstimewa({required this.tema});
  @override
  State<_PitaIstimewa> createState() => _PitaIstimewaState();
}

class _PitaIstimewaState extends State<_PitaIstimewa> {
  Timer? _t;
  int _ke = 0;

  @override
  void initState() {
    super.initState();
    _t = Timer.periodic(const Duration(milliseconds: 3800), (_) {
      final n = kHariPita.value.length;
      if (mounted && n > 1) setState(() => _ke = (_ke + 1) % n);
    });
  }

  @override
  void dispose() {
    _t?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<List<Map<String, dynamic>>>(
      valueListenable: kHariPita,
      builder: (context, daftar, _) {
        if (daftar.isEmpty) return const SizedBox.shrink();
        final ke = _ke % daftar.length;
        final d = daftar[ke];
        final hariIni = (d['sisa'] ?? 1) == 0;
        final t = widget.tema;
        void buka() => bukaHalaman(context, 'hari.php#h-${d['id']}', 'Waktu Istimewa');
        final isi = Row(
          key: ValueKey('p_$ke${d['nama']}'),
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
              decoration: BoxDecoration(
                color: hariIni ? t.utama : const Color(0xFFF3E6C4),
                borderRadius: BorderRadius.circular(20),
              ),
              child: Text(
                '${d['label']}${daftar.length > 1 ? '  ${ke + 1}/${daftar.length}' : ''}',
                style: TextStyle(color: hariIni ? Colors.white : t.gelap, fontSize: 10.5, fontWeight: FontWeight.w800),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                '${d['nama']}${hariIni ? '' : ' · ${d['tanggal'] ?? ''}'}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 13),
              ),
            ),
          ],
        );
        return Material(
          color: const Color(0xFF14633F),
          child: InkWell(
            onTap: buka,
            child: SizedBox(
              height: 36,
              child: Row(children: [
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 10),
                  child: Text('⭐', style: TextStyle(fontSize: 16)),
                ),
                Expanded(
                  child: ClipRect(
                    child: AnimatedSwitcher(
                      duration: const Duration(milliseconds: 550),
                      transitionBuilder: (child, anim) {
                        final masuk = child.key == isi.key;
                        final geser = Tween<Offset>(begin: masuk ? const Offset(0, 1) : const Offset(0, -1), end: Offset.zero).animate(anim);
                        return SlideTransition(position: geser, child: FadeTransition(opacity: anim, child: child));
                      },
                      layoutBuilder: (cur, prev) => Stack(alignment: Alignment.centerLeft, children: [...prev, if (cur != null) cur]),
                      child: isi,
                    ),
                  ),
                ),
                Container(
                  margin: const EdgeInsets.fromLTRB(8, 0, 8, 0),
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(color: t.aksen, borderRadius: BorderRadius.circular(20)),
                  child: Text('Lihat →', style: TextStyle(color: t.gelap, fontWeight: FontWeight.w800, fontSize: 11.5)),
                ),
              ]),
            ),
          ),
        );
      },
    );
  }
}

/// Tombol pengaturan di kepala halaman depan: bulat emas, roda gigi berputar pelan & berdenyut.
class TombolPengaturan extends StatefulWidget {
  const TombolPengaturan({super.key});
  @override
  State<TombolPengaturan> createState() => _TombolPengaturanState();
}

class _TombolPengaturanState extends State<TombolPengaturan> with SingleTickerProviderStateMixin {
  late final AnimationController _a = AnimationController(vsync: this, duration: const Duration(seconds: 6))..repeat();

  @override
  void dispose() {
    _a.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = Atur.i.tema;
    return Padding(
      padding: const EdgeInsets.only(left: 4, right: 6),
      child: Tooltip(
        message: 'Pengaturan',
        child: AnimatedBuilder(
          animation: _a,
          builder: (context, child) {
            final v = _a.value;
            final denyut = (math.sin(v * math.pi * 6) + 1) / 2; // 3x berdenyut per putaran
            return Container(
              width: 37,
              height: 37,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: const LinearGradient(colors: [kGold2, kGold], begin: Alignment.topLeft, end: Alignment.bottomRight),
                border: Border.all(color: Colors.white.withValues(alpha: .85), width: 2),
                boxShadow: [
                  BoxShadow(color: kGold2.withValues(alpha: .35 + .35 * denyut), blurRadius: 5 + 8.5 * denyut, spreadRadius: .8 + 1.7 * denyut),
                ],
              ),
              child: Material(
                type: MaterialType.transparency,
                shape: const CircleBorder(),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const HalamanPengaturan())),
                  child: Center(
                    child: Transform.rotate(
                      angle: v * 2 * math.pi,
                      child: Icon(Icons.settings_rounded, color: t.gelap, size: 22),
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}
