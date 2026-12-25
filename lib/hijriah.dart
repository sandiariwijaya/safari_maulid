// =====================================================================
// TANGGAL HIJRIAH (aplikasi 2.6)
// Kalender Hijriah tabular + koreksi hari. Koreksi otomatis disamakan
// dengan tanggal Hijriah jadwal di website; bisa diubah manual dengan
// menekan lama tanggal Hijriah di beranda.
// =====================================================================
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

const kBulanHijriah = [
  'Muharram', 'Shafar', 'Rabiul Awal', 'Rabiul Akhir', 'Jumadil Awal', 'Jumadil Akhir',
  'Rajab', "Sya'ban", 'Ramadhan', 'Syawal', "Dzulqa'dah", 'Dzulhijjah',
];

class TanggalHijriah {
  final int hari, bulan, tahun;
  const TanggalHijriah(this.hari, this.bulan, this.tahun);
  @override
  String toString() => '$hari ${kBulanHijriah[bulan - 1]} $tahun H';
}

/// Hijriah tabular (aritmetika) untuk tanggal Masehi [t].
TanggalHijriah hijriahTabular(DateTime t) {
  final y = t.year, m = t.month, d = t.day;
  final a = (14 - m) ~/ 12;
  final yy = y + 4800 - a, mm = m + 12 * a - 3;
  final jd = d + (153 * mm + 2) ~/ 5 + 365 * yy + yy ~/ 4 - yy ~/ 100 + yy ~/ 400 - 32045;
  var l = jd - 1948440 + 10632;
  final n = (l - 1) ~/ 10631;
  l = l - 10631 * n + 354;
  final j = ((10985 - l) ~/ 5316) * ((50 * l) ~/ 17719) + (l ~/ 5670) * ((43 * l) ~/ 15238);
  l = l - ((30 - j) ~/ 15) * ((17719 * j) ~/ 50) - (j ~/ 16) * ((15238 * j) ~/ 43) + 29;
  final bln = (24 * l) ~/ 709;
  final hr = l - (709 * bln) ~/ 24;
  final thn = 30 * n + j - 30;
  return TanggalHijriah(hr, bln, thn);
}

class Hijriah extends ChangeNotifier {
  Hijriah._();
  static final i = Hijriah._();

  int _otomatis = 0; // dari jadwal website
  int? _manual; // diatur pengguna
  bool _dimuat = false;

  int get koreksi => _manual ?? _otomatis;
  bool get manual => _manual != null;

  Future<void> muat() async {
    if (_dimuat) return;
    _dimuat = true;
    final p = await SharedPreferences.getInstance();
    _otomatis = p.getInt('hijri_otomatis') ?? 0;
    _manual = p.getInt('hijri_manual');
    notifyListeners();
  }

  TanggalHijriah untuk(DateTime t) => hijriahTabular(DateTime(t.year, t.month, t.day).add(Duration(days: koreksi)));

  /// Samakan dengan tanggal Hijriah dari jadwal website (entri terbaru yang berisi "hijriah").
  Future<void> pelajariDariJadwal(List<Map<String, dynamic>> semua, String hariIni) async {
    Map<String, dynamic>? pilih;
    for (final e in semua) {
      final tg = '${e['tanggal'] ?? ''}';
      if (tg.length < 10 || '${e['hijriah'] ?? ''}'.trim().isEmpty) continue;
      if (tg.compareTo(hariIni) > 0) continue; // pakai tanggal yang sudah lewat/hari ini
      if (pilih == null || tg.compareTo('${pilih['tanggal']}') > 0) pilih = e;
    }
    if (pilih == null) return;
    final cocok = RegExp(r'(\d{1,2})').firstMatch('${pilih['hijriah']}');
    final tgl = DateTime.tryParse('${pilih['tanggal']}'.substring(0, 10));
    if (cocok == null || tgl == null) return;
    final hariWeb = int.parse(cocok.group(1)!);
    for (final k in const [0, 1, -1, 2, -2]) {
      if (hijriahTabular(tgl.add(Duration(days: k))).hari == hariWeb) {
        if (k != _otomatis) {
          _otomatis = k;
          final p = await SharedPreferences.getInstance();
          await p.setInt('hijri_otomatis', k);
          notifyListeners();
        }
        return;
      }
    }
  }

  Future<void> aturManual(int? k) async {
    _manual = k;
    final p = await SharedPreferences.getInstance();
    if (k == null) {
      await p.remove('hijri_manual');
    } else {
      await p.setInt('hijri_manual', k);
    }
    notifyListeners();
  }
}
