// =====================================================================
// CATATAN & JADWAL RUTIN (aplikasi 2.4)
// Disimpan di HP. Pengingat dijadwalkan di Android (Sholat.kt) sehingga
// tetap muncul walau aplikasi ditutup.
// =====================================================================
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:audioplayers/audioplayers.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';

import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'main.dart';
import 'sholat.dart';

const List<(String, String)> kUlang = [
  ('sekali', 'Sekali'),
  ('harian', 'Setiap hari'),
  ('mingguan', 'Setiap minggu'),
  ('bulanan', 'Setiap bulan'),
  ('tahunan', 'Setiap tahun'),
];

const List<Color> kWarnaCatatan = [
  Color(0xFF7A1515),
  Color(0xFF1B7A3D),
  Color(0xFF1565C0),
  Color(0xFF6A1B9A),
  Color(0xFFE65100),
  Color(0xFF00838F),
  Color(0xFFC9A24A),
  Color(0xFF455A64),
];

const _hariNama = ['Senin', 'Selasa', 'Rabu', 'Kamis', "Jum'at", 'Sabtu', 'Ahad'];
const _bulanNama = ['Jan', 'Feb', 'Mar', 'Apr', 'Mei', 'Jun', 'Jul', 'Agu', 'Sep', 'Okt', 'Nov', 'Des'];

class Catatan {
  String id;
  String judul;
  String ket;
  DateTime tanggal;
  String jam; // "HH:mm" atau ''
  String ulang;
  bool ingat;
  int h; // H-berapa
  String jamIngat; // "HH:mm"
  bool hariH; // juga ingatkan di hari H
  int warna;
  String jenis; // 'jadwal' (dengan tanggal & pengingat) atau 'catatan' (catatan biasa, tanpa notifikasi)
  int diubah; // waktu terakhir diubah (ms)
  List<Map<String, dynamic>> rekaman; // rekaman suara: {f: nama file, d: detik, t: waktu rekam ms}

  Catatan({
    required this.id,
    required this.judul,
    this.ket = '',
    required this.tanggal,
    this.jam = '',
    this.ulang = 'sekali',
    this.ingat = true,
    this.h = 1,
    this.jamIngat = '07:00',
    this.hariH = true,
    this.warna = 0,
    this.jenis = 'jadwal',
    this.diubah = 0,
    List<Map<String, dynamic>>? rekaman,
  }) : rekaman = rekaman ?? [];

  bool get biasa => jenis == 'catatan';

  String get tgl => '${tanggal.year}-${dua(tanggal.month)}-${dua(tanggal.day)}';

  Map<String, dynamic> keJson() => {
        'id': id,
        'n': judul,
        'k': ket,
        't': tgl,
        'j': jam,
        'u': ulang,
        'on': ingat && !biasa, // catatan biasa tidak pernah memunculkan notifikasi
        'h': h,
        'jn': jamIngat,
        'hh': hariH,
        'w': warna,
        'je': jenis,
        'du': diubah,
        'rk': rekaman,
      };

  static Catatan dariJson(Map m) {
    final t = '${m['t'] ?? ''}'.split('-');
    DateTime tg;
    try {
      tg = DateTime(int.parse(t[0]), int.parse(t[1]), int.parse(t[2]));
    } catch (_) {
      tg = DateTime.now();
    }
    return Catatan(
      id: '${m['id'] ?? DateTime.now().microsecondsSinceEpoch}',
      judul: '${m['n'] ?? ''}',
      ket: '${m['k'] ?? ''}',
      tanggal: tg,
      jam: '${m['j'] ?? ''}',
      ulang: '${m['u'] ?? 'sekali'}',
      ingat: m['on'] != false,
      h: (m['h'] as num?)?.toInt() ?? 1,
      jamIngat: '${m['jn'] ?? '07:00'}',
      hariH: m['hh'] == true,
      warna: (m['w'] as num?)?.toInt() ?? 0,
      jenis: m['je'] == 'catatan' ? 'catatan' : 'jadwal',
      diubah: (m['du'] as num?)?.toInt() ?? 0,
      rekaman: [for (final r in (m['rk'] is List ? m['rk'] as List : const [])) if (r is Map) Map<String, dynamic>.from(r)],
    )..ingat = m['on'] != false || m['je'] == 'catatan';
  }

  /// Kejadian berikutnya mulai hari ini (null = sudah lewat & tidak berulang)
  DateTime? berikutnya([DateTime? dari]) {
    final n = dari ?? DateTime.now();
    final hariIni = DateTime(n.year, n.month, n.day);
    if (!tanggal.isBefore(hariIni)) return tanggal;
    switch (ulang) {
      case 'harian':
        return hariIni;
      case 'mingguan':
        final s = hariIni.difference(tanggal).inDays;
        return tanggal.add(Duration(days: ((s + 6) ~/ 7) * 7));
      case 'bulanan':
        for (var i = 0; i < 15; i++) {
          final akhir = DateTime(hariIni.year, hariIni.month + i + 1, 0).day;
          final d = DateTime(hariIni.year, hariIni.month + i, tanggal.day > akhir ? akhir : tanggal.day);
          if (!d.isBefore(hariIni)) return d;
        }
        return null;
      case 'tahunan':
        for (var i = 0; i < 3; i++) {
          final d = DateTime(hariIni.year + i, tanggal.month, tanggal.day);
          if (!d.isBefore(hariIni)) return d;
        }
        return null;
      default:
        return null;
    }
  }

  String get teksUlang {
    switch (ulang) {
      case 'harian':
        return 'Setiap hari';
      case 'mingguan':
        return 'Setiap ${_hariNama[tanggal.weekday - 1]}';
      case 'bulanan':
        return 'Setiap tanggal ${tanggal.day}';
      case 'tahunan':
        return 'Setiap ${tanggal.day} ${_bulanNama[tanggal.month - 1]}';
      default:
        return 'Sekali';
    }
  }
}

Future<Directory> folderRekaman() async {
  final d = Directory('${(await getApplicationDocumentsDirectory()).path}/rekaman');
  if (!await d.exists()) await d.create(recursive: true);
  return d;
}

Future<void> hapusFileRekaman(String nama) async {
  if (nama.isEmpty || nama.contains('/')) return;
  try {
    final f = File('${(await folderRekaman()).path}/$nama');
    if (await f.exists()) await f.delete();
  } catch (_) {}
}

String durasiTeks(int detik) => '${detik ~/ 60}:${dua(detik % 60)}';

class CatatanApp extends ChangeNotifier {
  CatatanApp._();
  static final CatatanApp i = CatatanApp._();
  List<Catatan> daftar = [];
  bool dimuat = false;

  Future<void> muat() async {
    try {
      final p = await SharedPreferences.getInstance();
      final s = p.getString('catatan') ?? '[]';
      final j = jsonDecode(s);
      daftar = [for (final m in (j is List ? j : const [])) if (m is Map) Catatan.dariJson(m)];
    } catch (_) {}
    dimuat = true;
    notifyListeners();
    await _kirim();
  }

  Future<void> _simpan() async {
    notifyListeners();
    try {
      final p = await SharedPreferences.getInstance();
      await p.setString('catatan', jsonEncode([for (final c in daftar) c.keJson()]));
    } catch (_) {}
    await _kirim();
  }

  Future<void> _kirim() async {
    try {
      await kSholat.invokeMethod('simpanCatatan', jsonEncode([for (final c in daftar) c.keJson()]));
    } catch (_) {}
  }

  Future<void> simpanSatu(Catatan c) async {
    c.diubah = DateTime.now().millisecondsSinceEpoch;
    final i = daftar.indexWhere((x) => x.id == c.id);
    if (i >= 0) {
      daftar[i] = c;
    } else {
      daftar.add(c);
    }
    await _simpan();
  }

  Future<void> hapus(String id) async {
    for (final c in daftar.where((x) => x.id == id)) {
      for (final r in c.rekaman) {
        await hapusFileRekaman('${r['f']}');
      }
    }
    daftar.removeWhere((x) => x.id == id);
    await _simpan();
  }

  /// catatan biasa: terbaru diubah di atas
  List<Catatan> get catatanBiasa => [...daftar.where((c) => c.biasa)]..sort((a, b) => b.diubah.compareTo(a.diubah));

  List<Catatan> get terurut {
    final l = [...daftar.where((c) => !c.biasa)];
    l.sort((a, b) {
      final x = a.berikutnya(), y = b.berikutnya();
      if (x == null && y == null) return b.tanggal.compareTo(a.tanggal);
      if (x == null) return 1;
      if (y == null) return -1;
      final c = x.compareTo(y);
      return c != 0 ? c : a.jam.compareTo(b.jam);
    });
    return l;
  }
}

// ---------------------------------------------------------------------
class HalamanCatatan extends StatefulWidget {
  const HalamanCatatan({super.key});
  @override
  State<HalamanCatatan> createState() => _HalamanCatatanState();
}

class _HalamanCatatanState extends State<HalamanCatatan> with SingleTickerProviderStateMixin {
  late final TabController _tab = TabController(length: 2, vsync: this)..addListener(() => setState(() {}));
  final _cari = TextEditingController();
  String _q = '';

  @override
  void initState() {
    super.initState();
    if (!CatatanApp.i.dimuat) CatatanApp.i.muat();
  }

  @override
  void dispose() {
    _tab.dispose();
    _cari.dispose();
    super.dispose();
  }

  String _labelSisa(DateTime d) {
    final n = DateTime.now();
    final s = d.difference(DateTime(n.year, n.month, n.day)).inDays;
    if (s == 0) return 'Hari ini';
    if (s == 1) return 'Besok';
    if (s == 2) return 'Lusa';
    return '$s hari lagi';
  }

  Future<void> _buka({Catatan? c, String jenis = 'jadwal'}) async {
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => HalamanUbahCatatan(awal: c, jenis: jenis)));
  }

  String _waktuUbah(int ms) {
    if (ms <= 0) return '';
    final d = DateTime.fromMillisecondsSinceEpoch(ms);
    return '${d.day} ${_bulanNama[d.month - 1]} ${d.year} · ${dua(d.hour)}:${dua(d.minute)}';
  }

  Widget _kosong(IconData ikon, String judul, String teks, String tombol, VoidCallback f) {
    final t = Atur.i.tema;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(32),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(ikon, size: 72, color: t.utama.withValues(alpha: .35)),
          const SizedBox(height: 12),
          Text(judul, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: kInk)),
          const SizedBox(height: 6),
          Text(teks, textAlign: TextAlign.center, style: const TextStyle(color: kMuted)),
          const SizedBox(height: 16),
          FilledButton.icon(
            style: FilledButton.styleFrom(backgroundColor: t.utama),
            onPressed: f,
            icon: const Icon(Icons.add_rounded),
            label: Text(tombol),
          ),
        ]),
      ),
    );
  }

  Widget _daftarJadwal() {
    final l = CatatanApp.i.terurut;
    if (l.isEmpty) {
      return _kosong(Icons.edit_calendar_rounded, 'Belum ada jadwal',
          'Catat jadwal rutinan, misalnya Yasinan setiap Kamis malam, pengajian bulanan atau haul. Pengingat tetap muncul walau aplikasi ditutup.',
          'Buat jadwal pertama', () => _buka());
    }
    return ListView.builder(
      padding: EdgeInsets.fromLTRB(12, 12, 12, 96 + MediaQuery.of(context).padding.bottom),
      itemCount: l.length,
      itemBuilder: (context, i) {
        final c = l[i];
        final w = kWarnaCatatan[c.warna.clamp(0, kWarnaCatatan.length - 1)];
        final b = c.berikutnya();
        return Opacity(
          opacity: b == null ? .55 : 1,
          child: _Kartu(
            warna: w,
            onTap: () => _buka(c: c),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Expanded(
                  child: Text(c.judul, maxLines: 2, overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15.5, color: kInk)),
                ),
                if (b != null)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(color: w.withValues(alpha: .12), borderRadius: BorderRadius.circular(20)),
                    child: Text(_labelSisa(b), style: TextStyle(color: w, fontWeight: FontWeight.w800, fontSize: 11.5)),
                  ),
              ]),
              const SizedBox(height: 4),
              Wrap(spacing: 10, runSpacing: 2, children: [
                _Info(Icons.event_rounded,
                    b == null ? 'Sudah lewat' : '${_hariNama[b.weekday - 1]}, ${b.day} ${_bulanNama[b.month - 1]} ${b.year}${c.jam.isNotEmpty ? ' · ${c.jam}' : ''}'),
                _Info(Icons.repeat_rounded, c.teksUlang),
                if (c.rekaman.isNotEmpty) _Info(Icons.mic_rounded, '${c.rekaman.length} rekaman'),
                if (c.ingat)
                  _Info(Icons.notifications_active_rounded, '${c.h == 0 ? 'Hari H' : 'H-${c.h}'}${c.hariH && c.h > 0 ? ' & hari H' : ''} · ${c.jamIngat}')
                else
                  const _Info(Icons.notifications_off_outlined, 'Tanpa pengingat'),
              ]),
              if (c.ket.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(c.ket, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(color: kMuted, fontSize: 13)),
              ],
            ]),
          ),
        );
      },
    );
  }

  Widget _daftarCatatan() {
    final semua = CatatanApp.i.catatanBiasa;
    final q = _q.toLowerCase();
    final l = q.isEmpty ? semua : semua.where((c) => c.judul.toLowerCase().contains(q) || c.ket.toLowerCase().contains(q)).toList();
    if (semua.isEmpty) {
      return _kosong(Icons.sticky_note_2_rounded, 'Belum ada catatan',
          'Tulis rangkuman pengajian, nasihat, kutipan, atau catatan apa saja. Catatan ini tanpa notifikasi.',
          'Tulis catatan pertama', () => _buka(jenis: 'catatan'));
    }
    return Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
        child: TextField(
          controller: _cari,
          onChanged: (v) => setState(() => _q = v.trim()),
          decoration: InputDecoration(
            hintText: 'Cari catatan…',
            prefixIcon: const Icon(Icons.search_rounded),
            suffixIcon: _q.isEmpty ? null : IconButton(onPressed: () => setState(() { _cari.clear(); _q = ''; }), icon: const Icon(Icons.close_rounded)),
            filled: true,
            fillColor: Colors.white,
            isDense: true,
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(30), borderSide: const BorderSide(color: Color(0xFFE8DCC6))),
            enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(30), borderSide: const BorderSide(color: Color(0xFFE8DCC6))),
          ),
        ),
      ),
      Expanded(
        child: l.isEmpty
            ? const Center(child: Text('Catatan tidak ditemukan', style: TextStyle(color: kMuted)))
            : ListView.builder(
                padding: EdgeInsets.fromLTRB(12, 12, 12, 96 + MediaQuery.of(context).padding.bottom),
                itemCount: l.length,
                itemBuilder: (context, i) {
                  final c = l[i];
                  final w = kWarnaCatatan[c.warna.clamp(0, kWarnaCatatan.length - 1)];
                  return _Kartu(
                    warna: w,
                    onTap: () => _buka(c: c, jenis: 'catatan'),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(c.judul, maxLines: 2, overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15.5, color: kInk)),
                      if (c.ket.isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Text(c.ket, maxLines: 4, overflow: TextOverflow.ellipsis, style: const TextStyle(color: kInk, fontSize: 13.5, height: 1.35)),
                      ],
                      const SizedBox(height: 6),
                      Wrap(spacing: 10, children: [
                        _Info(Icons.update_rounded, _waktuUbah(c.diubah)),
                        if (c.rekaman.isNotEmpty) _Info(Icons.mic_rounded, '${c.rekaman.length} rekaman'),
                      ]),
                    ]),
                  );
                },
              ),
      ),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final t = Atur.i.tema;
    final keCatatan = _tab.index == 1;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Catatan'),
        bottom: TabBar(
          controller: _tab,
          indicatorColor: t.aksen,
          labelColor: Colors.white,
          unselectedLabelColor: Colors.white70,
          labelStyle: const TextStyle(fontWeight: FontWeight.w800),
          tabs: const [
            Tab(icon: Icon(Icons.edit_calendar_rounded, size: 20), text: 'Jadwal Rutin', iconMargin: EdgeInsets.only(bottom: 2)),
            Tab(icon: Icon(Icons.sticky_note_2_rounded, size: 20), text: 'Catatan', iconMargin: EdgeInsets.only(bottom: 2)),
          ],
        ),
      ),
      floatingActionButton: FloatingActionButton.extended(
        backgroundColor: t.utama,
        foregroundColor: Colors.white,
        onPressed: () => _buka(jenis: keCatatan ? 'catatan' : 'jadwal'),
        icon: Icon(keCatatan ? Icons.edit_note_rounded : Icons.add_alarm_rounded),
        label: Text(keCatatan ? 'Tulis catatan' : 'Tambah jadwal', style: const TextStyle(fontWeight: FontWeight.w800)),
      ),
      body: ListenableBuilder(
        listenable: CatatanApp.i,
        builder: (context, _) {
          if (!CatatanApp.i.dimuat) return const Center(child: CircularProgressIndicator());
          return TabBarView(controller: _tab, children: [_daftarJadwal(), _daftarCatatan()]);
        },
      ),
    );
  }
}

class _Kartu extends StatelessWidget {
  final Color warna;
  final VoidCallback onTap;
  final Widget child;
  const _Kartu({required this.warna, required this.onTap, required this.child});
  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.only(bottom: 10),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: const Color(0xFFE8DCC6)),
          boxShadow: const [BoxShadow(color: Color(0x11000000), blurRadius: 8, offset: Offset(0, 3))],
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: onTap,
          child: IntrinsicHeight(
            child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Container(width: 6, decoration: BoxDecoration(color: warna, borderRadius: const BorderRadius.horizontal(left: Radius.circular(16)))),
              Expanded(child: Padding(padding: const EdgeInsets.fromLTRB(12, 10, 10, 10), child: child)),
            ]),
          ),
        ),
      );
}

class _Info extends StatelessWidget {
  final IconData ikon;
  final String teks;
  const _Info(this.ikon, this.teks);
  @override
  Widget build(BuildContext context) => Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(ikon, size: 14, color: kMuted),
        const SizedBox(width: 3),
        Text(teks, style: const TextStyle(fontSize: 12.5, color: kInk)),
      ]);
}

// ---------------------------------------------------------------------
class HalamanUbahCatatan extends StatefulWidget {
  final Catatan? awal;
  final String jenis;
  const HalamanUbahCatatan({super.key, this.awal, this.jenis = 'jadwal'});
  @override
  State<HalamanUbahCatatan> createState() => _HalamanUbahCatatanState();
}

class _HalamanUbahCatatanState extends State<HalamanUbahCatatan> {
  late final TextEditingController _judul;
  late final TextEditingController _ket;
  late Catatan c;
  final List<String> _rekamBaru = []; // dibuat di sesi ini (dihapus bila tidak disimpan)
  final List<String> _rekamDibuang = []; // dihapus pengguna (file dihapus saat disimpan)
  bool _tersimpan = false;

  @override
  void initState() {
    super.initState();
    final a = widget.awal;
    final n = DateTime.now();
    c = a != null
        ? Catatan.dariJson(a.keJson())
        : Catatan(id: '${n.microsecondsSinceEpoch}', judul: '', tanggal: DateTime(n.year, n.month, n.day), jenis: widget.jenis);
    _judul = TextEditingController(text: c.judul);
    _ket = TextEditingController(text: c.ket);
  }

  @override
  void dispose() {
    if (!_tersimpan) {
      for (final f in _rekamBaru) {
        hapusFileRekaman(f);
      }
    }
    _judul.dispose();
    _ket.dispose();
    super.dispose();
  }

  Future<String?> _pilihJam(String awal) async {
    final p = awal.split(':');
    final t = await showTimePicker(
      context: context,
      initialTime: p.length == 2 ? TimeOfDay(hour: int.tryParse(p[0]) ?? 7, minute: int.tryParse(p[1]) ?? 0) : const TimeOfDay(hour: 19, minute: 30),
      builder: (c, w) => MediaQuery(data: MediaQuery.of(c).copyWith(alwaysUse24HourFormat: true), child: w!),
    );
    return t == null ? null : '${dua(t.hour)}:${dua(t.minute)}';
  }

  Future<void> _simpan() async {
    c.judul = _judul.text.trim();
    c.ket = _ket.text.trim();
    if (c.judul.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(behavior: SnackBarBehavior.floating, content: Text('Judul catatan belum diisi')));
      return;
    }
    if (c.ingat && !c.biasa) await Permission.notification.request();
    await CatatanApp.i.simpanSatu(c);
    _tersimpan = true;
    for (final f in _rekamDibuang) {
      await hapusFileRekaman(f);
    }
    if (mounted) Navigator.of(context).pop();
  }

  Future<void> _hapus() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Hapus catatan?'),
        content: Text('"${c.judul}" akan dihapus beserta pengingatnya.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Batal')),
          FilledButton(style: FilledButton.styleFrom(backgroundColor: Colors.red.shade700), onPressed: () => Navigator.pop(d, true), child: const Text('Hapus')),
        ],
      ),
    );
    if (ok == true) {
      await CatatanApp.i.hapus(c.id);
      for (final f in [..._rekamBaru, ..._rekamDibuang]) {
        await hapusFileRekaman(f);
      }
      _tersimpan = true;
      if (mounted) Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Atur.i.tema;
    final baru = widget.awal == null;
    InputDecoration dek(String l, IconData i) => InputDecoration(
          labelText: l,
          prefixIcon: Icon(i),
          filled: true,
          fillColor: Colors.white,
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
        );
    Widget kotak(List<Widget> isi) => Container(
          margin: const EdgeInsets.only(bottom: 12),
          decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16), border: Border.all(color: const Color(0xFFE8DCC6))),
          child: Column(children: isi),
        );
    return Scaffold(
      appBar: AppBar(
        title: Text(c.biasa ? (baru ? 'Catatan baru' : 'Ubah catatan') : (baru ? 'Jadwal baru' : 'Ubah jadwal')),
        actions: [
          if (!baru) IconButton(tooltip: 'Hapus', onPressed: _hapus, icon: const Icon(Icons.delete_outline_rounded)),
        ],
      ),
      body: ListView(padding: EdgeInsets.fromLTRB(12, 12, 12, 24 + MediaQuery.of(context).padding.bottom), children: [
        SegmentedButton<String>(
          segments: const [
            ButtonSegment(value: 'jadwal', label: Text('Jadwal + pengingat'), icon: Icon(Icons.add_alarm_rounded)),
            ButtonSegment(value: 'catatan', label: Text('Catatan biasa'), icon: Icon(Icons.sticky_note_2_rounded)),
          ],
          selected: {c.jenis},
          showSelectedIcon: false,
          onSelectionChanged: (v) => setState(() => c.jenis = v.first),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _judul,
          textCapitalization: TextCapitalization.sentences,
          decoration: dek(c.biasa ? 'Judul (mis. Rangkuman pengajian Ahad)' : 'Judul (mis. Yasinan rutin)', Icons.title_rounded),
        ),
        const SizedBox(height: 10),
        TextField(
          controller: _ket,
          minLines: c.biasa ? 10 : 2,
          maxLines: c.biasa ? null : 5,
          keyboardType: TextInputType.multiline,
          textCapitalization: TextCapitalization.sentences,
          decoration: dek(c.biasa ? 'Isi catatan' : 'Keterangan / tempat (opsional)', Icons.notes_rounded).copyWith(alignLabelWithHint: true),
        ),
        const SizedBox(height: 12),
        kotak([
          BagianRekaman(
            rekaman: c.rekaman,
            onTambah: (r) => setState(() {
              c.rekaman.add(r);
              _rekamBaru.add('${r['f']}');
            }),
            onHapus: (r) => setState(() {
              c.rekaman.remove(r);
              final f = '${r['f']}';
              if (_rekamBaru.remove(f)) {
                hapusFileRekaman(f);
              } else {
                _rekamDibuang.add(f);
              }
            }),
          ),
        ]),
        if (!c.biasa) kotak([
          ListTile(
            leading: Icon(Icons.event_rounded, color: t.utama),
            title: const Text('Tanggal', style: TextStyle(fontWeight: FontWeight.w700)),
            trailing: Text('${_hariNama[c.tanggal.weekday - 1]}, ${c.tanggal.day} ${_bulanNama[c.tanggal.month - 1]} ${c.tanggal.year}',
                style: TextStyle(color: t.utama, fontWeight: FontWeight.w800)),
            onTap: () async {
              final d = await showDatePicker(
                context: context,
                initialDate: c.tanggal,
                firstDate: DateTime(2020),
                lastDate: DateTime(2100),
              );
              if (d != null) setState(() => c.tanggal = d);
            },
          ),
          const Divider(height: 1),
          ListTile(
            leading: Icon(Icons.schedule_rounded, color: t.utama),
            title: const Text('Jam acara', style: TextStyle(fontWeight: FontWeight.w700)),
            trailing: Row(mainAxisSize: MainAxisSize.min, children: [
              Text(c.jam.isEmpty ? 'Tidak diisi' : c.jam, style: TextStyle(color: t.utama, fontWeight: FontWeight.w800)),
              if (c.jam.isNotEmpty) IconButton(onPressed: () => setState(() => c.jam = ''), icon: const Icon(Icons.close_rounded, size: 18)),
            ]),
            onTap: () async {
              final j = await _pilihJam(c.jam);
              if (j != null) setState(() => c.jam = j);
            },
          ),
          const Divider(height: 1),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('Diulang', style: TextStyle(fontWeight: FontWeight.w700)),
              const SizedBox(height: 8),
              Wrap(spacing: 6, runSpacing: 6, children: [
                for (final u in kUlang)
                  ChoiceChip(
                    label: Text(u.$2),
                    selected: c.ulang == u.$1,
                    selectedColor: t.utama,
                    labelStyle: TextStyle(color: c.ulang == u.$1 ? Colors.white : kInk, fontWeight: FontWeight.w700),
                    showCheckmark: false,
                    onSelected: (_) => setState(() => c.ulang = u.$1),
                  ),
              ]),
              if (c.ulang != 'sekali') ...[
                const SizedBox(height: 6),
                Text('→ ${c.teksUlang}', style: TextStyle(color: t.utama, fontWeight: FontWeight.w700, fontSize: 12.5)),
              ],
            ]),
          ),
        ]),
        if (!c.biasa) kotak([
          SwitchListTile(
            value: c.ingat,
            onChanged: (v) => setState(() => c.ingat = v),
            secondary: Icon(Icons.notifications_active_rounded, color: t.utama),
            title: const Text('Pengingat', style: TextStyle(fontWeight: FontWeight.w700)),
            subtitle: const Text('Muncul walau aplikasi ditutup'),
          ),
          if (c.ingat) ...[
            const Divider(height: 1),
            ListTile(
              leading: const SizedBox(width: 24),
              title: const Text('Ingatkan', style: TextStyle(fontWeight: FontWeight.w600)),
              trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                IconButton(onPressed: c.h > 0 ? () => setState(() => c.h--) : null, icon: const Icon(Icons.remove_circle_outline)),
                SizedBox(
                  width: 74,
                  child: Text(c.h == 0 ? 'Hari H' : 'H-${c.h}', textAlign: TextAlign.center, style: TextStyle(fontWeight: FontWeight.w900, fontSize: 16, color: t.utama)),
                ),
                IconButton(onPressed: c.h < 60 ? () => setState(() => c.h++) : null, icon: const Icon(Icons.add_circle_outline)),
              ]),
            ),
            ListTile(
              leading: const SizedBox(width: 24),
              title: const Text('Jam pengingat', style: TextStyle(fontWeight: FontWeight.w600)),
              trailing: Text(c.jamIngat, style: TextStyle(color: t.utama, fontWeight: FontWeight.w800, fontSize: 16)),
              onTap: () async {
                final j = await _pilihJam(c.jamIngat);
                if (j != null) setState(() => c.jamIngat = j);
              },
            ),
            if (c.h > 0)
              CheckboxListTile(
                value: c.hariH,
                onChanged: (v) => setState(() => c.hariH = v ?? false),
                controlAffinity: ListTileControlAffinity.leading,
                title: const Text('Ingatkan lagi di hari H'),
              ),
          ],
        ]),
        kotak([
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
            child: Row(children: [
              const Text('Warna', style: TextStyle(fontWeight: FontWeight.w700)),
              const SizedBox(width: 12),
              Expanded(
                child: Wrap(spacing: 8, runSpacing: 8, children: [
                  for (var i = 0; i < kWarnaCatatan.length; i++)
                    GestureDetector(
                      onTap: () => setState(() => c.warna = i),
                      child: Container(
                        width: 30,
                        height: 30,
                        decoration: BoxDecoration(
                          color: kWarnaCatatan[i],
                          shape: BoxShape.circle,
                          border: Border.all(color: c.warna == i ? kInk : Colors.white, width: 3),
                        ),
                        child: c.warna == i ? const Icon(Icons.check_rounded, color: Colors.white, size: 16) : null,
                      ),
                    ),
                ]),
              ),
            ]),
          ),
        ]),
        const SizedBox(height: 6),
        FilledButton.icon(
          style: FilledButton.styleFrom(backgroundColor: t.utama, padding: const EdgeInsets.symmetric(vertical: 14), shape: const StadiumBorder()),
          onPressed: _simpan,
          icon: const Icon(Icons.check_rounded),
          label: const Text('Simpan', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
        ),
      ]),
    );
  }
}

// ---------------------------------------------------------------------
// Rekam & putar suara di catatan
// ---------------------------------------------------------------------
class BagianRekaman extends StatefulWidget {
  final List<Map<String, dynamic>> rekaman;
  final void Function(Map<String, dynamic>) onTambah;
  final void Function(Map<String, dynamic>) onHapus;
  const BagianRekaman({super.key, required this.rekaman, required this.onTambah, required this.onHapus});
  @override
  State<BagianRekaman> createState() => _BagianRekamanState();
}

class _BagianRekamanState extends State<BagianRekaman> {
  final AudioRecorder _perekam = AudioRecorder();
  final AudioPlayer _pemutar = AudioPlayer();
  bool _merekam = false;
  bool _jeda = false;
  int _detik = 0;
  Timer? _t;
  String? _fileRekam;
  String? _diputar; // nama file yang sedang diputar
  bool _main = false;
  Duration _posisi = Duration.zero;
  Duration _panjang = Duration.zero;
  final List<StreamSubscription> _langganan = [];

  @override
  void initState() {
    super.initState();
    _langganan.add(_pemutar.onPositionChanged.listen((p) {
      if (mounted) setState(() => _posisi = p);
    }));
    _langganan.add(_pemutar.onDurationChanged.listen((d) {
      if (mounted) setState(() => _panjang = d);
    }));
    _langganan.add(_pemutar.onPlayerComplete.listen((_) {
      if (mounted) setState(() { _main = false; _posisi = Duration.zero; });
    }));
    _langganan.add(_pemutar.onPlayerStateChanged.listen((s) {
      if (mounted) setState(() => _main = s == PlayerState.playing);
    }));
  }

  @override
  void dispose() {
    _t?.cancel();
    for (final l in _langganan) {
      l.cancel();
    }
    if (_merekam) {
      _perekam.stop().then((p) {
        if (p != null) {
          try { File(p).deleteSync(); } catch (_) {}
        }
      });
    }
    _perekam.dispose();
    _pemutar.dispose();
    super.dispose();
  }

  Future<void> _mulai() async {
    final izin = await Permission.microphone.request();
    if (!izin.isGranted) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          behavior: SnackBarBehavior.floating,
          content: Text('Izin mikrofon diperlukan untuk merekam suara'),
        ));
      }
      return;
    }
    await _pemutar.stop();
    final dir = await folderRekaman();
    final nama = 'rek_${DateTime.now().millisecondsSinceEpoch}.m4a';
    final path = '${dir.path}/$nama';
    try {
      await _perekam.start(
        const RecordConfig(encoder: AudioEncoder.aacLc, bitRate: 64000, sampleRate: 22050, numChannels: 1),
        path: path,
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(behavior: SnackBarBehavior.floating, content: Text('Gagal merekam: $e')));
      }
      return;
    }
    _fileRekam = nama;
    _detik = 0;
    _t?.cancel();
    _t = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!_jeda && mounted) setState(() => _detik++);
    });
    setState(() { _merekam = true; _jeda = false; _main = false; _diputar = null; });
  }

  Future<void> _jedaLanjut() async {
    if (_jeda) {
      await _perekam.resume();
    } else {
      await _perekam.pause();
    }
    setState(() => _jeda = !_jeda);
  }

  Future<void> _berhenti({bool batal = false}) async {
    _t?.cancel();
    final p = await _perekam.stop();
    final nama = _fileRekam;
    setState(() { _merekam = false; _jeda = false; });
    if (p == null || nama == null) return;
    if (batal || _detik < 1) {
      try { await File(p).delete(); } catch (_) {}
      return;
    }
    widget.onTambah({'f': nama, 'd': _detik, 't': DateTime.now().millisecondsSinceEpoch});
  }

  Future<void> _putar(Map<String, dynamic> r) async {
    final nama = '${r['f']}';
    if (_diputar == nama && _main) {
      await _pemutar.pause();
      return;
    }
    if (_diputar == nama && !_main && _posisi > Duration.zero) {
      await _pemutar.resume();
      return;
    }
    final dir = await folderRekaman();
    final f = File('${dir.path}/$nama');
    if (!await f.exists()) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(behavior: SnackBarBehavior.floating, content: Text('File rekaman tidak ditemukan')));
      }
      return;
    }
    setState(() { _diputar = nama; _posisi = Duration.zero; _panjang = Duration(seconds: (r['d'] as num?)?.toInt() ?? 0); });
    await _pemutar.stop();
    await _pemutar.play(DeviceFileSource(f.path));
  }

  Future<void> _hapus(Map<String, dynamic> r) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Hapus rekaman?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Batal')),
          FilledButton(style: FilledButton.styleFrom(backgroundColor: Colors.red.shade700), onPressed: () => Navigator.pop(d, true), child: const Text('Hapus')),
        ],
      ),
    );
    if (ok != true) return;
    if (_diputar == '${r['f']}') {
      await _pemutar.stop();
      _diputar = null;
    }
    widget.onHapus(r);
  }

  @override
  Widget build(BuildContext context) {
    final t = Atur.i.tema;
    final l = widget.rekaman;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(Icons.mic_rounded, color: t.utama),
          const SizedBox(width: 8),
          const Expanded(child: Text('Rekaman suara', style: TextStyle(fontWeight: FontWeight.w700))),
          if (!_merekam)
            FilledButton.icon(
              style: FilledButton.styleFrom(backgroundColor: const Color(0xFFD32F2F), visualDensity: VisualDensity.compact),
              onPressed: _mulai,
              icon: const Icon(Icons.fiber_manual_record_rounded, size: 18),
              label: const Text('Rekam'),
            ),
        ]),
        if (_merekam)
          Container(
            margin: const EdgeInsets.only(top: 10),
            padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
            decoration: BoxDecoration(color: const Color(0xFFFFEBEE), borderRadius: BorderRadius.circular(14)),
            child: Row(children: [
              _TitikRekam(aktif: !_jeda),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  '${_jeda ? 'Dijeda' : 'Merekam…'}  ${durasiTeks(_detik)}',
                  style: const TextStyle(fontWeight: FontWeight.w800, color: Color(0xFFC62828), fontSize: 15, fontFeatures: [FontFeature.tabularFigures()]),
                ),
              ),
              IconButton(tooltip: 'Batal', onPressed: () => _berhenti(batal: true), icon: const Icon(Icons.delete_outline_rounded, color: Color(0xFFC62828))),
              IconButton(tooltip: _jeda ? 'Lanjut' : 'Jeda', onPressed: _jedaLanjut, icon: Icon(_jeda ? Icons.mic_rounded : Icons.pause_rounded, color: const Color(0xFFC62828))),
              FilledButton(
                style: FilledButton.styleFrom(backgroundColor: const Color(0xFFC62828), visualDensity: VisualDensity.compact),
                onPressed: () => _berhenti(),
                child: const Text('Selesai'),
              ),
            ]),
          ),
        if (l.isEmpty && !_merekam)
          const Padding(
            padding: EdgeInsets.only(top: 6),
            child: Text('Rekam ceramah, nasihat atau catatan suara. Tersimpan di HP.', style: TextStyle(color: kMuted, fontSize: 12.5)),
          ),
        for (var i = 0; i < l.length; i++)
          Builder(builder: (context) {
            final r = l[i];
            final nama = '${r['f']}';
            final ini = _diputar == nama;
            final total = ini && _panjang > Duration.zero ? _panjang : Duration(seconds: (r['d'] as num?)?.toInt() ?? 0);
            final pos = ini ? _posisi : Duration.zero;
            final tgl = DateTime.fromMillisecondsSinceEpoch((r['t'] as num?)?.toInt() ?? 0);
            return Container(
              margin: const EdgeInsets.only(top: 8),
              padding: const EdgeInsets.fromLTRB(4, 2, 4, 2),
              decoration: BoxDecoration(color: kCream, borderRadius: BorderRadius.circular(14), border: Border.all(color: const Color(0xFFE8DCC6))),
              child: Row(children: [
                IconButton(
                  onPressed: _merekam ? null : () => _putar(r),
                  icon: Icon(ini && _main ? Icons.pause_circle_filled_rounded : Icons.play_circle_fill_rounded, color: t.utama, size: 36),
                ),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('Rekaman ${i + 1} · ${tgl.day} ${_bulanNama[tgl.month - 1]} ${dua(tgl.hour)}:${dua(tgl.minute)}',
                        style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
                    SliderTheme(
                      data: SliderTheme.of(context).copyWith(trackHeight: 3, thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6), overlayShape: SliderComponentShape.noOverlay),
                      child: Slider(
                        value: total.inMilliseconds == 0 ? 0 : (pos.inMilliseconds / total.inMilliseconds).clamp(0.0, 1.0),
                        activeColor: t.utama,
                        onChanged: ini && total.inMilliseconds > 0
                            ? (v) => _pemutar.seek(Duration(milliseconds: (v * total.inMilliseconds).round()))
                            : null,
                      ),
                    ),
                    Text('${durasiTeks(pos.inSeconds)} / ${durasiTeks(total.inSeconds)}', style: const TextStyle(color: kMuted, fontSize: 11.5)),
                  ]),
                ),
                IconButton(tooltip: 'Hapus rekaman', onPressed: _merekam ? null : () => _hapus(r), icon: const Icon(Icons.delete_outline_rounded, color: kMuted)),
              ]),
            );
          }),
      ]),
    );
  }
}

class _TitikRekam extends StatefulWidget {
  final bool aktif;
  const _TitikRekam({required this.aktif});
  @override
  State<_TitikRekam> createState() => _TitikRekamState();
}

class _TitikRekamState extends State<_TitikRekam> with SingleTickerProviderStateMixin {
  late final AnimationController _a = AnimationController(vsync: this, duration: const Duration(milliseconds: 900))..repeat(reverse: true);
  @override
  void dispose() {
    _a.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FadeTransition(
        opacity: widget.aktif ? Tween(begin: .3, end: 1.0).animate(_a) : const AlwaysStoppedAnimation(1.0),
        child: const Icon(Icons.fiber_manual_record_rounded, color: Color(0xFFD32F2F), size: 18),
      );
}

