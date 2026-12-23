// =====================================================================
// SIMPAN DATA UNTUK OFFLINE (aplikasi 2.4)
// Memuat halaman web tanpa tampilan; service worker website (sw.js) lalu
// menyimpan semua halaman, kitab, doa, jadwal, kalender, dll. ke HP
// (kecuali foto galeri) dan melaporkan kemajuannya ke aplikasi.
// =====================================================================
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'main.dart';
import 'sholat.dart';

class SinkronOffline extends ChangeNotifier {
  SinkronOffline._();
  static final SinkronOffline i = SinkronOffline._();

  HeadlessInAppWebView? _web;
  Timer? _batas;
  bool jalan = false;
  bool tampil = false; // banner kemajuan terlihat (pertama kali / diminta dari Pengaturan)
  int n = 0, total = 0;
  bool gagal = false;
  bool baruSelesai = false;
  DateTime? terakhir;

  double get persen => total == 0 ? 0 : (n / total).clamp(0.0, 1.0);

  Future<void> _muatWaktu() async {
    final p = await SharedPreferences.getInstance();
    final ms = p.getInt('offline_terakhir') ?? 0;
    terakhir = ms > 0 ? DateTime.fromMillisecondsSinceEpoch(ms) : null;
  }

  /// Saat aplikasi dibuka: simpan data hanya bila belum pernah, atau sudah lebih dari 12 jam
  /// (agar tidak terlalu banyak permintaan ke hosting yang memicu verifikasi keamanan).
  Future<void> otomatis() async {
    await _muatWaktu();
    final t = terakhir;
    if (t != null && DateTime.now().difference(t) < const Duration(hours: 12)) return;
    // jeda acak 5–60 detik agar HP yang dibuka bersamaan tidak menyerbu hosting di detik yang sama
    await Future.delayed(Duration(seconds: 5 + DateTime.now().microsecond % 56));
    await mulai();
  }

  /// [tampilkan]: tunjukkan banner kemajuan. Otomatis tampil bila data belum pernah tersimpan.
  Future<void> mulai({bool tampilkan = false}) async {
    if (jalan) {
      if (tampilkan && !tampil) {
        tampil = true;
        notifyListeners();
      }
      return;
    }
    await _muatWaktu();
    final pertama = terakhir == null;
    jalan = true;
    gagal = false;
    baruSelesai = false;
    n = 0;
    total = 0;
    tampil = tampilkan || pertama;
    notifyListeners();
    try {
      _web = HeadlessInAppWebView(
        initialUrlRequest: URLRequest(url: WebUri('${kWeb}index.php?sinkron=1')),
        initialSettings: InAppWebViewSettings(
          javaScriptEnabled: true,
          domStorageEnabled: true,
          databaseEnabled: true,
          cacheEnabled: true,
          applicationNameForUserAgent: kUa,
        ),
        onWebViewCreated: (c) {
          c.addJavaScriptHandler(handlerName: 'hariIstimewa', callback: tanganiHariIstimewa);
          c.addJavaScriptHandler(handlerName: 'hariPita', callback: tanganiHariPita);
          c.addJavaScriptHandler(handlerName: 'hariJadwal', callback: tanganiHariJadwal);
          c.addJavaScriptHandler(
            handlerName: 'sinkronProgres',
            callback: (a) {
              if (a.length >= 2) {
                n = (a[0] as num?)?.toInt() ?? n;
                total = (a[1] as num?)?.toInt() ?? total;
                notifyListeners();
                // semua sudah terunduh: anggap selesai walau pesan "selesai" dari web tidak sampai
                if (total > 0 && n >= total) {
                  Future.delayed(const Duration(seconds: 2), () => _selesai(true));
                }
              }
            },
          );
          c.addJavaScriptHandler(handlerName: 'sinkronSelesai', callback: (_) => _selesai(true));
          c.addJavaScriptHandler(handlerName: 'sinkronGagal', callback: (_) => _selesai(false));
        },
        onReceivedError: (c, req, err) {
          if (req.isForMainFrame ?? true) _selesai(false);
        },
      );
      await _web!.run();
      // pengaman: paling lama 10 menit
      _batas = Timer(const Duration(minutes: 10), () => _selesai(n > 0 && n >= total));
    } catch (_) {
      _selesai(false);
    }
  }

  Future<void> _selesai(bool ok) async {
    if (!jalan) return;
    jalan = false;
    _batas?.cancel();
    if (ok) {
      final p = await SharedPreferences.getInstance();
      final now = DateTime.now();
      await p.setInt('offline_terakhir', now.millisecondsSinceEpoch);
      terakhir = now;
      baruSelesai = true;
      if (total > 0) n = total;
    } else {
      gagal = true;
    }
    notifyListeners();
    // tutup WebView tak terlihat sedikit kemudian (biar pesan terakhir terkirim)
    Future.delayed(const Duration(seconds: 3), () {
      _web?.dispose();
      _web = null;
    });
    if (tampil) {
      Future.delayed(Duration(seconds: ok ? 3 : 6), () {
        if (!jalan) {
          tampil = false;
          notifyListeners();
        }
      });
    }
  }

  void tutup() {
    tampil = false;
    notifyListeners();
  }

  String get teksTerakhir {
    final t = terakhir;
    if (t == null) return 'Belum pernah disimpan';
    const b = ['Jan', 'Feb', 'Mar', 'Apr', 'Mei', 'Jun', 'Jul', 'Agu', 'Sep', 'Okt', 'Nov', 'Des'];
    return 'Terakhir disimpan ${t.day} ${b[t.month - 1]} ${t.year}, ${dua(t.hour)}:${dua(t.minute)}';
  }
}

/// Banner kecil di bawah halaman depan: kemajuan menyimpan data offline.
class BannerSinkron extends StatelessWidget {
  const BannerSinkron({super.key});
  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: SinkronOffline.i,
      builder: (context, _) {
        final s = SinkronOffline.i;
        final t = Atur.i.tema;
        final Widget isi;
        if (!s.tampil) {
          isi = const SizedBox(key: ValueKey('kosong'), width: double.infinity);
        } else {
          final selesai = !s.jalan && s.baruSelesai;
          final gagal = !s.jalan && s.gagal;
          isi = Container(
            key: const ValueKey('banner'),
            width: double.infinity,
            padding: EdgeInsets.fromLTRB(14, 10, 14, 10 + MediaQuery.of(context).padding.bottom),
            decoration: BoxDecoration(
              color: gagal ? const Color(0xFF8D4B00) : (selesai ? const Color(0xFF1B7A3D) : t.gelap),
              boxShadow: const [BoxShadow(color: Color(0x33000000), blurRadius: 10, offset: Offset(0, -2))],
            ),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Row(children: [
                Icon(
                  gagal ? Icons.cloud_off_rounded : (selesai ? Icons.offline_pin_rounded : Icons.download_for_offline_rounded),
                  color: Colors.white,
                  size: 22,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    gagal
                        ? 'Belum semua data tersimpan (internet terputus). Akan dicoba lagi saat aplikasi dibuka.'
                        : selesai
                            ? 'Data tersimpan ✓ Kitab, doa, jadwal & halaman lain bisa dibuka tanpa internet.'
                            : 'Menyimpan data agar bisa dibuka offline… ${s.total > 0 ? '${(s.persen * 100).round()}%' : ''}',
                    style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 13),
                  ),
                ),
                if (!s.jalan)
                  InkWell(
                    onTap: s.tutup,
                    child: const Padding(padding: EdgeInsets.all(4), child: Icon(Icons.close_rounded, color: Colors.white70, size: 20)),
                  ),
              ]),
              if (s.jalan) ...[
                const SizedBox(height: 8),
                ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: LinearProgressIndicator(
                    value: s.total > 0 ? s.persen : null,
                    minHeight: 6,
                    backgroundColor: Colors.white24,
                    color: t.aksen,
                  ),
                ),
              ],
            ]),
          );
        }
        return AnimatedSwitcher(duration: const Duration(milliseconds: 300), child: isi);
      },
    );
  }
}

/// Kartu di Pengaturan: simpan ulang data offline.
class KartuOffline extends StatelessWidget {
  const KartuOffline({super.key});
  @override
  Widget build(BuildContext context) {
    final t = Atur.i.tema;
    return ListenableBuilder(
      listenable: SinkronOffline.i,
      builder: (context, _) {
        final s = SinkronOffline.i;
        return ListTile(
          leading: Icon(Icons.download_for_offline_rounded, color: t.utama),
          title: const Text('Simpan data untuk offline', style: TextStyle(fontWeight: FontWeight.w600)),
          subtitle: Text(s.jalan ? 'Menyimpan… ${s.total > 0 ? '${(s.persen * 100).round()}%' : ''}' : s.teksTerakhir),
          trailing: s.jalan
              ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5))
              : FilledButton.tonal(onPressed: () => s.mulai(tampilkan: true), child: const Text('Simpan')),
        );
      },
    );
  }
}
