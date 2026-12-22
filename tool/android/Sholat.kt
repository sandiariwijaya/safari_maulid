package __PAKET__

import android.Manifest
import android.annotation.SuppressLint
import android.graphics.drawable.Icon
import android.app.AlarmManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.location.Geocoder
import android.location.Location
import android.location.LocationListener
import android.location.LocationManager
import android.media.AudioAttributes
import android.media.RingtoneManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import org.json.JSONArray
import org.json.JSONObject
import java.util.Calendar
import java.util.Locale
import java.util.TimeZone
import kotlin.math.acos
import kotlin.math.asin
import kotlin.math.atan
import kotlin.math.atan2
import kotlin.math.ceil
import kotlin.math.cos
import kotlin.math.floor
import kotlin.math.sin
import kotlin.math.tan

/**
 * Waktu sholat, adzan & pengingat waktu istimewa yang tetap berjalan walau aplikasi ditutup.
 * Dihitung di HP (tanpa internet) dengan kriteria Kemenag RI: Subuh -20°, Isya -18°, Ashar Syafi'i,
 * ihtiyath 2 menit (Terbit -2 menit), dibulatkan ke atas. Imsak = Subuh - 10 menit.
 */
@Suppress("DEPRECATION")
object Sholat {
    const val PREF = "sholat"
    val URUT = listOf("imsak", "subuh", "terbit", "dhuha", "dzuhur", "ashar", "maghrib", "isya")
    val NAMA = mapOf(
        "imsak" to "Imsak", "subuh" to "Subuh", "terbit" to "Terbit", "dhuha" to "Dhuha",
        "dzuhur" to "Dzuhur", "ashar" to "Ashar", "maghrib" to "Maghrib", "isya" to "Isya"
    )
    private val ADZAN = setOf("subuh", "dzuhur", "ashar", "maghrib", "isya")

    // ihtiyath standar Kemenag RI (menit, sebelum dibulatkan ke atas)
    private val KOREKSI = mapOf(
        "subuh" to 2.0, "terbit" to -2.0, "dhuha" to 2.0, "dzuhur" to 2.0,
        "ashar" to 2.0, "maghrib" to 2.0, "isya" to 2.0
    )

    // ---------------------------------------------------------------- pengaturan
    fun atur(ctx: Context): JSONObject {
        val s = ctx.getSharedPreferences(PREF, Context.MODE_PRIVATE).getString("atur", null)
        val o = try { JSONObject(s ?: "{}") } catch (e: Exception) { JSONObject() }
        if (!o.has("lat")) { o.put("lat", -7.6298); o.put("lng", 111.5239); o.put("nama", "Kota Madiun") }
        if (!o.has("adzan")) o.put("adzan", true)
        if (!o.has("suara")) o.put("suara", "adzan")
        if (!o.has("istimewa")) o.put("istimewa", true)
        if (!o.has("jadwal")) o.put("jadwal", true)
        if (!o.has("jamIstimewa")) o.put("jamIstimewa", 360)
        if (!o.has("auto")) o.put("auto", true)
        val w = o.optJSONObject("w") ?: JSONObject()
        for (k in URUT) if (!w.has(k)) w.put(k, k in ADZAN)
        o.put("w", w)
        if (!o.has("kor")) o.put("kor", JSONObject())
        return o
    }

    fun simpanAtur(ctx: Context, json: String) {
        val baru = try { JSONObject(json) } catch (e: Exception) { return }
        val lama = atur(ctx)
        val it = baru.keys()
        while (it.hasNext()) { val k = it.next(); lama.put(k, baru.get(k)) }
        ctx.getSharedPreferences(PREF, Context.MODE_PRIVATE).edit().putString("atur", lama.toString()).apply()
    }

    // ---------------------------------------------------------------- perhitungan
    private fun rad(d: Double) = Math.toRadians(d)
    private fun deg(r: Double) = Math.toDegrees(r)

    private fun julian(y0: Int, m0: Int, d: Int): Double {
        var y = y0; var m = m0
        if (m <= 2) { y -= 1; m += 12 }
        val a = floor(y / 100.0)
        val b = 2 - a + floor(a / 4)
        return floor(365.25 * (y + 4716)) + floor(30.6001 * (m + 1)) + d + b - 1524.5
    }

    /** deklinasi (radian) & equation of time (jam) */
    private fun matahari(jd: Double): Pair<Double, Double> {
        val dd = jd - 2451545.0
        val g = rad((357.529 + 0.98560028 * dd) % 360)
        val q = (280.459 + 0.98564736 * dd) % 360
        val l = rad((q + 1.915 * sin(g) + 0.020 * sin(2 * g)) % 360)
        val e = rad(23.439 - 0.00000036 * dd)
        val ra = deg(atan2(cos(e) * sin(l), cos(l))) / 15
        val dec = asin(sin(e) * sin(l))
        var eqt = q / 15 - ((ra + 24) % 24)
        eqt = ((eqt + 12) % 24 + 24) % 24 - 12
        return Pair(dec, eqt)
    }

    /**
     * Menit sejak tengah malam (waktu lokal HP) untuk tanggal y-m-d.
     * Hasil: map nama -> menit (bilangan bulat, sudah dibulatkan & dikoreksi).
     */
    fun hitung(lat: Double, lng: Double, y: Int, m: Int, d: Int, kor: JSONObject?): Map<String, Int> {
        val cal = Calendar.getInstance()
        cal.set(y, m - 1, d, 12, 0, 0)
        val tz = TimeZone.getDefault().getOffset(cal.timeInMillis) / 3600000.0
        val jd = julian(y, m, d) - lng / (15 * 24)
        val la = rad(lat)
        fun sudut(alt: Double, t: Double): Double {
            val dec = matahari(jd + t / 24).first
            val c = (sin(rad(alt)) - sin(la) * sin(dec)) / (cos(la) * cos(dec))
            return deg(acos(c.coerceIn(-1.0, 1.0))) / 15
        }
        fun tengah(t: Double) = 12 - matahari(jd + t / 24).second
        fun altAshar(t: Double): Double {
            val dec = matahari(jd + t / 24).first
            return deg(atan(1 / (1 + tan(kotlin.math.abs(la - dec)))))
        }
        val w = mutableMapOf(
            "subuh" to 5.0, "terbit" to 6.0, "dhuha" to 6.5, "dzuhur" to 12.0,
            "ashar" to 15.0, "maghrib" to 18.0, "isya" to 19.0
        )
        repeat(3) {
            val n = w.mapValues { tengah(it.value) }
            val b = mutableMapOf<String, Double>()
            b["subuh"] = n.getValue("subuh") - sudut(-20.0, w.getValue("subuh"))
            b["terbit"] = n.getValue("terbit") - sudut(-0.8333, w.getValue("terbit"))
            b["dhuha"] = n.getValue("dhuha") - sudut(4.5, w.getValue("dhuha"))
            b["dzuhur"] = n.getValue("dzuhur")
            b["ashar"] = n.getValue("ashar") + sudut(altAshar(w.getValue("ashar")), w.getValue("ashar"))
            b["maghrib"] = n.getValue("maghrib") + sudut(-0.8333, w.getValue("maghrib"))
            b["isya"] = n.getValue("isya") + sudut(-18.0, w.getValue("isya"))
            w.putAll(b)
        }
        val geser = tz - lng / 15
        val hasil = mutableMapOf<String, Int>()
        for ((k, v) in w) {
            val menit = (v + geser) * 60 + (KOREKSI[k] ?: 0.0)
            hasil[k] = ceil(menit - 1e-9).toInt() + (kor?.optInt(k, 0) ?: 0)
        }
        hasil["imsak"] = hasil.getValue("subuh") - 10 + (kor?.optInt("imsak", 0) ?: 0)
        return hasil
    }

    fun hitungHari(ctx: Context, cal: Calendar): Map<String, Int> {
        val a = atur(ctx)
        return hitung(
            a.optDouble("lat", -7.6298), a.optDouble("lng", 111.5239),
            cal.get(Calendar.YEAR), cal.get(Calendar.MONTH) + 1, cal.get(Calendar.DAY_OF_MONTH),
            a.optJSONObject("kor")
        )
    }

    // ---------------------------------------------------------------- penjadwalan
    private fun pi(ctx: Context, kode: Int, i: Intent): PendingIntent =
        PendingIntent.getBroadcast(
            ctx, kode, i,
            PendingIntent.FLAG_UPDATE_CURRENT or (if (Build.VERSION.SDK_INT >= 23) PendingIntent.FLAG_IMMUTABLE else 0)
        )

    fun bolehTepat(ctx: Context): Boolean {
        if (Build.VERSION.SDK_INT < 31) return true
        val am = ctx.getSystemService(Context.ALARM_SERVICE) as AlarmManager
        return am.canScheduleExactAlarms()
    }

    private fun pasang(ctx: Context, kapan: Long, p: PendingIntent) {
        val am = ctx.getSystemService(Context.ALARM_SERVICE) as AlarmManager
        try {
            if (Build.VERSION.SDK_INT >= 23) {
                if (bolehTepat(ctx)) am.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, kapan, p)
                else am.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, kapan, p)
            } else {
                am.setExact(AlarmManager.RTC_WAKEUP, kapan, p)
            }
        } catch (e: SecurityException) {
            if (Build.VERSION.SDK_INT >= 23) am.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, kapan, p)
            else am.set(AlarmManager.RTC_WAKEUP, kapan, p)
        }
    }

    /** Waktu sholat berikutnya yang notifikasinya aktif: (nama, epoch ms) */
    fun berikutnya(ctx: Context, semua: Boolean): Pair<String, Long>? {
        val a = atur(ctx)
        val w = a.optJSONObject("w") ?: JSONObject()
        val now = System.currentTimeMillis()
        for (tambah in 0..2) {
            val c = Calendar.getInstance()
            c.add(Calendar.DAY_OF_MONTH, tambah)
            val j = hitungHari(ctx, c)
            for (k in URUT) {
                if (!semua && !w.optBoolean(k, false)) continue
                if (semua && k == "dhuha") continue
                val m = j[k] ?: continue
                val t = Calendar.getInstance()
                t.timeInMillis = c.timeInMillis
                t.set(Calendar.HOUR_OF_DAY, 0); t.set(Calendar.MINUTE, 0)
                t.set(Calendar.SECOND, 0); t.set(Calendar.MILLISECOND, 0)
                t.add(Calendar.MINUTE, m)
                if (t.timeInMillis > now + 1000) return Pair(k, t.timeInMillis)
            }
        }
        return null
    }

    fun jadwalkan(ctx: Context) {
        try { jadwalkanCatatan(ctx) } catch (e: Exception) { }
        val a = atur(ctx)
        val am = ctx.getSystemService(Context.ALARM_SERVICE) as AlarmManager
        val iS = Intent(ctx, SholatReceiver::class.java).setAction(SholatReceiver.AKSI_SHOLAT)
        if (a.optBoolean("adzan", true)) {
            val b = berikutnya(ctx, false)
            if (b != null) {
                iS.putExtra("waktu", b.first).putExtra("kapan", b.second)
                pasang(ctx, b.second, pi(ctx, 7001, iS))
            }
        } else {
            am.cancel(pi(ctx, 7001, iS))
        }
        val iI = Intent(ctx, SholatReceiver::class.java).setAction(SholatReceiver.AKSI_ISTIMEWA)
        if (a.optBoolean("istimewa", true) || a.optBoolean("jadwal", true)) {
            val jam = a.optInt("jamIstimewa", 360)
            val c = Calendar.getInstance()
            c.set(Calendar.HOUR_OF_DAY, jam / 60); c.set(Calendar.MINUTE, jam % 60)
            c.set(Calendar.SECOND, 0); c.set(Calendar.MILLISECOND, 0)
            if (c.timeInMillis <= System.currentTimeMillis() + 1000) c.add(Calendar.DAY_OF_MONTH, 1)
            pasang(ctx, c.timeInMillis, pi(ctx, 7002, iI))
        } else {
            am.cancel(pi(ctx, 7002, iI))
        }
    }

    // ---------------------------------------------------------------- notifikasi
    private fun rawAda(ctx: Context, nama: String) =
        ctx.resources.getIdentifier(nama, "raw", ctx.packageName) != 0

    private fun kanal(ctx: Context, waktu: String, suara: String): String {
        val nm = ctx.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        val adzan = suara == "adzan" && waktu in ADZAN
        val id: String
        if (suara == "diam") id = "sholat_diam_v1"
        else if (!adzan) id = "sholat_notif_v1"
        else if (waktu == "subuh" && rawAda(ctx, "adzan_subuh")) id = "adzan_subuh_v1"
        else id = "adzan_v1"
        if (Build.VERSION.SDK_INT >= 26 && nm.getNotificationChannel(id) == null) {
            val ch: NotificationChannel
            when (id) {
                "sholat_diam_v1" -> {
                    ch = NotificationChannel(id, "Waktu sholat (tanpa suara)", NotificationManager.IMPORTANCE_DEFAULT)
                    ch.setSound(null, null)
                }
                "sholat_notif_v1" -> {
                    ch = NotificationChannel(id, "Waktu sholat (suara notifikasi)", NotificationManager.IMPORTANCE_HIGH)
                }
                else -> {
                    ch = NotificationChannel(id, if (id == "adzan_subuh_v1") "Adzan Subuh" else "Adzan", NotificationManager.IMPORTANCE_HIGH)
                    val attr = AudioAttributes.Builder()
                        .setUsage(AudioAttributes.USAGE_ALARM)
                        .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                        .build()
                    ch.setSound(suaraUri(ctx, if (id == "adzan_subuh_v1") "adzan_subuh" else "adzan"), attr)
                }
            }
            ch.enableVibration(true)
            ch.lockscreenVisibility = Notification.VISIBILITY_PUBLIC
            nm.createNotificationChannel(ch)
        }
        return id
    }

    private fun suaraUri(ctx: Context, nama: String): Uri {
        val id = ctx.resources.getIdentifier(nama, "raw", ctx.packageName)
        if (id != 0) return Uri.parse("android.resource://" + ctx.packageName + "/" + id)
        return RingtoneManager.getDefaultUri(RingtoneManager.TYPE_ALARM)
            ?: RingtoneManager.getDefaultUri(RingtoneManager.TYPE_NOTIFICATION)
    }

    private fun bukaApp(ctx: Context, kode: Int): PendingIntent {
        val buka = ctx.packageManager.getLaunchIntentForPackage(ctx.packageName) ?: Intent()
        return PendingIntent.getActivity(
            ctx, kode, buka,
            PendingIntent.FLAG_UPDATE_CURRENT or (if (Build.VERSION.SDK_INT >= 23) PendingIntent.FLAG_IMMUTABLE else 0)
        )
    }

    fun bolehNotif(ctx: Context): Boolean {
        if (Build.VERSION.SDK_INT >= 33 &&
            ctx.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
        ) return false
        return true
    }

    /** Suara untuk satu waktu: adzan / notif / diam (bisa dipilih per waktu sholat). */
    fun suaraUntuk(a: JSONObject, waktu: String): String {
        val global = a.optString("suara", "adzan")
        if (waktu !in ADZAN) return if (global == "diam") "diam" else "notif"
        val sw = a.optJSONObject("sw") ?: return global
        val s = sw.optString(waktu, "")
        return if (s == "adzan" || s == "notif" || s == "diam") s else global
    }

    fun notifSholat(ctx: Context, waktu: String, menit: Int?, tes: Boolean = false) {
        if (!bolehNotif(ctx)) return
        val a = atur(ctx)
        val suara = suaraUntuk(a, waktu)
        // adzan lewat jalur ALARM agar tetap berbunyi walau HP mode senyap / getar
        if (suara == "adzan" && waktu in ADZAN && a.optBoolean("tembus", true)) {
            try {
                val i = Intent(ctx, AdzanService::class.java)
                    .putExtra("waktu", waktu).putExtra("menit", menit ?: -1)
                if (Build.VERSION.SDK_INT >= 26) ctx.startForegroundService(i) else ctx.startService(i)
                return
            } catch (e: Exception) {
                // tidak diizinkan sistem -> pakai notifikasi biasa
            }
        }
        val id = kanal(ctx, waktu, suara)
        val nama = NAMA[waktu] ?: waktu
        val jam = if (menit != null) String.format(Locale.US, "%02d:%02d", menit / 60, menit % 60) else ""
        val lokasi = a.optString("nama", "")
        val judul = when (waktu) {
            "imsak" -> "Waktu Imsak $jam"
            "terbit" -> "Matahari terbit $jam"
            "dhuha" -> "Waktu Dhuha $jam"
            else -> "Waktunya sholat $nama $jam"
        }
        val isi = (if (waktu in ADZAN) "Allahu Akbar, Allahu Akbar… " else "") +
            (if (lokasi.isNotEmpty()) "Wilayah $lokasi" else "Safari Maulid")
        val nid = 9100 + URUT.indexOf(waktu).coerceAtLeast(0)
        val stop = Intent(ctx, SholatReceiver::class.java).setAction(SholatReceiver.AKSI_HENTIKAN).putExtra("nid", nid)
        val b = if (Build.VERSION.SDK_INT >= 26) Notification.Builder(ctx, id)
        else Notification.Builder(ctx).setPriority(Notification.PRIORITY_HIGH)
        b.setSmallIcon(android.R.drawable.ic_lock_idle_alarm)
            .setContentTitle(judul)
            .setContentText(isi)
            .setStyle(Notification.BigTextStyle().bigText(isi))
            .setAutoCancel(true)
            .setCategory(Notification.CATEGORY_ALARM)
            .setContentIntent(bukaApp(ctx, nid))
        if (Build.VERSION.SDK_INT < 26) {
            if (suara != "diam") b.setSound(if (suara == "adzan" && waktu in ADZAN) suaraUri(ctx, if (waktu == "subuh" && rawAda(ctx, "adzan_subuh")) "adzan_subuh" else "adzan") else RingtoneManager.getDefaultUri(RingtoneManager.TYPE_NOTIFICATION))
        }
        if (suara == "adzan" && waktu in ADZAN) {
            if (Build.VERSION.SDK_INT >= 23) {
                b.addAction(Notification.Action.Builder(null as Icon?, "Hentikan adzan", pi(ctx, nid, stop)).build())
            } else {
                b.addAction(0, "Hentikan adzan", pi(ctx, nid, stop))
            }
        }
        val nm = ctx.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        nm.notify(nid, b.build())
    }

    fun judulSholat(waktu: String, menit: Int?): String {
        val jam = if (menit != null && menit >= 0) String.format(Locale.US, "%02d:%02d", menit / 60, menit % 60) else ""
        return "Waktunya sholat ${NAMA[waktu] ?: waktu} $jam".trim()
    }

    fun uriAdzan(ctx: Context, waktu: String): Uri =
        suaraUri(ctx, if (waktu == "subuh" && rawAda(ctx, "adzan_subuh")) "adzan_subuh" else "adzan")

    fun bukaAppPI(ctx: Context, kode: Int): PendingIntent = bukaApp(ctx, kode)

    // ---------------------------------------------------------------- catatan / jadwal rutin
    fun simpanCatatan(ctx: Context, json: String) {
        try { JSONArray(json) } catch (e: Exception) { return }
        ctx.getSharedPreferences(PREF, Context.MODE_PRIVATE).edit().putString("catatan_list", json).apply()
    }

    private fun tglDari(s: String): Calendar? {
        val t = s.split("-")
        if (t.size != 3) return null
        val c = Calendar.getInstance()
        c.set(t[0].toIntOrNull() ?: return null, (t[1].toIntOrNull() ?: return null) - 1, t[2].toIntOrNull() ?: return null, 0, 0, 0)
        c.set(Calendar.MILLISECOND, 0)
        return c
    }

    /** 0..4 = Legi, Pahing, Pon, Wage, Kliwon (13 Agustus 2026 = Pahing) */
    private fun pasaranKe(c: Calendar): Int {
        val u = java.util.Calendar.getInstance(TimeZone.getTimeZone("UTC"))
        u.clear()
        u.set(c.get(Calendar.YEAR), c.get(Calendar.MONTH), c.get(Calendar.DAY_OF_MONTH))
        val a = java.util.Calendar.getInstance(TimeZone.getTimeZone("UTC"))
        a.clear()
        a.set(2026, Calendar.AUGUST, 13)
        val n = Math.floorDiv(u.timeInMillis - a.timeInMillis, 86400000L).toInt()
        return ((1 + n) % 5 + 5) % 5
    }

    /** hari dalam pekan gaya Dart: 1 = Senin … 7 = Ahad */
    private fun hariKe(c: Calendar): Int = (c.get(Calendar.DAY_OF_WEEK) + 5) % 7 + 1

    private fun daftarInt(o: JSONObject, k: String): List<Int> {
        val a = o.optJSONArray(k) ?: return emptyList()
        val l = ArrayList<Int>()
        for (i in 0 until a.length()) l.add(a.optInt(i))
        return l
    }

    /** Apakah tanggal [d] termasuk jadwal catatan [o] (aturan sama dengan aplikasi). */
    private fun cocok(o: JSONObject, awal: Calendar, d: Calendar): Boolean {
        if (d.before(awal)) return false
        val hr = daftarInt(o, "hr").ifEmpty { listOf(hariKe(awal)) }
        val akhirBulan = d.getActualMaximum(Calendar.DAY_OF_MONTH)
        val tgl = d.get(Calendar.DAY_OF_MONTH)
        return when (o.optString("u", "sekali")) {
            "harian" -> true
            "mingguan" -> hariKe(d) in hr
            "bulanan" -> tgl == minOf(awal.get(Calendar.DAY_OF_MONTH), akhirBulan)
            "nhari" -> {
                val ke = daftarInt(o, "ke").ifEmpty { listOf((awal.get(Calendar.DAY_OF_MONTH) - 1) / 7 + 1) }
                hariKe(d) in hr && (((tgl - 1) / 7 + 1) in ke || (5 in ke && tgl + 7 > akhirBulan))
            }
            "pasaran" -> hariKe(d) == hr[0] && pasaranKe(d) == o.optInt("ps", 0)
            "tahunan" -> d.get(Calendar.MONTH) == awal.get(Calendar.MONTH) && tgl == awal.get(Calendar.DAY_OF_MONTH)
            else -> d.get(Calendar.YEAR) == awal.get(Calendar.YEAR) && d.get(Calendar.DAY_OF_YEAR) == awal.get(Calendar.DAY_OF_YEAR)
        }
    }

    /** Kejadian pertama catatan pada atau sesudah tanggal [dari] (jam 00:00). */
    private fun kejadian(o: JSONObject, dari: Calendar): Calendar? {
        val awal = tglDari(o.optString("t", "")) ?: return null
        val d = (if (dari.before(awal)) awal else dari).clone() as Calendar
        val batas = if (o.optString("u", "sekali") == "sekali") 1 else 400
        for (i in 0 until batas) {
            if (cocok(o, awal, d)) return d.clone() as Calendar
            d.add(Calendar.DAY_OF_MONTH, 1)
        }
        return null
    }

    private fun menitJam(s: String, bawaan: Int): Int {
        val t = s.split(":")
        if (t.size != 2) return bawaan
        return (t[0].toIntOrNull() ?: return bawaan) * 60 + (t[1].toIntOrNull() ?: return bawaan)
    }

    /** Semua waktu pengingat catatan dalam rentang hari ini .. +400 hari: (epoch, catatan, kejadian, sisaHari) */
    private fun pengingatCatatan(ctx: Context, dariMs: Long, batas: Int): List<Triple<Long, JSONObject, Pair<Calendar, Int>>> {
        val hasil = ArrayList<Triple<Long, JSONObject, Pair<Calendar, Int>>>()
        val s = ctx.getSharedPreferences(PREF, Context.MODE_PRIVATE).getString("catatan_list", null) ?: return hasil
        val arr = try { JSONArray(s) } catch (e: Exception) { return hasil }
        val hariIni = Calendar.getInstance()
        hariIni.set(Calendar.HOUR_OF_DAY, 0); hariIni.set(Calendar.MINUTE, 0)
        hariIni.set(Calendar.SECOND, 0); hariIni.set(Calendar.MILLISECOND, 0)
        for (i in 0 until arr.length()) {
            val o = arr.optJSONObject(i) ?: continue
            if (!o.optBoolean("on", true)) continue
            val h = o.optInt("h", 0).coerceIn(0, 60)
            val jn = menitJam(o.optString("jn", ""), 7 * 60)
            val daftarH = if (o.optBoolean("hh", false) && h > 0) listOf(h, 0) else listOf(h)
            var dari = hariIni.clone() as Calendar
            for (putaran in 0 until batas) {
                val k = kejadian(o, dari) ?: break
                for (hh in daftarH) {
                    val n = k.clone() as Calendar
                    n.add(Calendar.DAY_OF_MONTH, -hh)
                    n.add(Calendar.MINUTE, jn)
                    if (n.timeInMillis > dariMs) hasil.add(Triple(n.timeInMillis, o, Pair(k, hh)))
                }
                if (o.optString("u", "sekali") == "sekali") break
                dari = k.clone() as Calendar
                dari.add(Calendar.DAY_OF_MONTH, 1)
            }
        }
        return hasil
    }

    fun jadwalkanCatatan(ctx: Context) {
        val am = ctx.getSystemService(Context.ALARM_SERVICE) as AlarmManager
        val i = Intent(ctx, SholatReceiver::class.java).setAction(SholatReceiver.AKSI_CATATAN)
        val semua = pengingatCatatan(ctx, System.currentTimeMillis() + 1000, 3)
        val min = semua.minByOrNull { it.first }
        if (min == null) { am.cancel(pi(ctx, 7003, i)); return }
        pasang(ctx, min.first, pi(ctx, 7003, i))
    }

    fun cekCatatan(ctx: Context) {
        if (!bolehNotif(ctx)) return
        val now = System.currentTimeMillis()
        val namaHari = arrayOf("Ahad", "Senin", "Selasa", "Rabu", "Kamis", "Jum'at", "Sabtu")
        val bulan = arrayOf("Jan", "Feb", "Mar", "Apr", "Mei", "Jun", "Jul", "Agu", "Sep", "Okt", "Nov", "Des")
        for ((waktuMs, o, kj) in pengingatCatatan(ctx, now - 20 * 60 * 1000L, 3)) {
            if (waktuMs > now + 30 * 1000L) continue
            val (k, sisa) = kj
            val kunci = "cat|" + o.optString("id") + "|" + k.timeInMillis + "|" + sisa
            if (!tandai(ctx, kunci)) continue
            val label = when (sisa) { 0 -> "Hari ini"; 1 -> "Besok"; 2 -> "Lusa"; else -> "$sisa hari lagi" }
            val jam = o.optString("j", "")
            val tgl = "${namaHari[k.get(Calendar.DAY_OF_WEEK) - 1]}, ${k.get(Calendar.DAY_OF_MONTH)} ${bulan[k.get(Calendar.MONTH)]} ${k.get(Calendar.YEAR)}" +
                (if (jam.isNotEmpty()) " pukul $jam" else "")
            val isi = o.optString("k", "")
            tampilIstimewa(ctx, kunci.hashCode() and 0x7fffffff, "📝 $label: ${o.optString("n", "Catatan")}", tgl + (if (isi.isNotEmpty()) "\n$isi" else ""))
        }
    }

    // ---------------------------------------------------------------- waktu istimewa
    private fun kunciHari(c: Calendar) =
        "${c.get(Calendar.YEAR)}-${c.get(Calendar.MONTH) + 1}-${c.get(Calendar.DAY_OF_MONTH)}"

    /** true bila notifikasi dengan kunci ini belum pernah tampil hari ini (lalu ditandai). */
    fun tandai(ctx: Context, nama: String): Boolean {
        val p = ctx.getSharedPreferences(PREF, Context.MODE_PRIVATE)
        val hari = kunciHari(Calendar.getInstance())
        val kunci = "$hari|$nama"
        val lama = p.getStringSet("sudah", emptySet()) ?: emptySet()
        if (lama.contains(kunci)) return false
        val baru = HashSet<String>()
        for (x in lama) if (x.startsWith("$hari|")) baru.add(x)
        baru.add(kunci)
        p.edit().putStringSet("sudah", baru).apply()
        return true
    }

    fun simpanIstimewa(ctx: Context, json: String) {
        try { JSONArray(json) } catch (e: Exception) { return }
        ctx.getSharedPreferences(PREF, Context.MODE_PRIVATE).edit().putString("istimewa_list", json).apply()
    }

    fun tampilIstimewa(ctx: Context, id: Int, judul: String, isi: String) {
        if (!bolehNotif(ctx)) return
        val nm = ctx.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        val kanal = "hari_istimewa"
        if (Build.VERSION.SDK_INT >= 26 && nm.getNotificationChannel(kanal) == null) {
            nm.createNotificationChannel(NotificationChannel(kanal, "Hari Istimewa", NotificationManager.IMPORTANCE_HIGH))
        }
        val b = if (Build.VERSION.SDK_INT >= 26) Notification.Builder(ctx, kanal) else Notification.Builder(ctx)
        b.setSmallIcon(android.R.drawable.star_on)
            .setContentTitle(judul)
            .setContentText(isi)
            .setStyle(Notification.BigTextStyle().bigText(isi))
            .setAutoCancel(true)
            .setContentIntent(bukaApp(ctx, id))
        nm.notify(id, b.build())
    }

    fun simpanJadwal(ctx: Context, json: String) {
        try { JSONArray(json) } catch (e: Exception) { return }
        ctx.getSharedPreferences(PREF, Context.MODE_PRIVATE).edit().putString("jadwal_list", json).apply()
    }

    /** Pengingat jadwal Safari Maulid: H-1 ("Besok") dan hari H ("Hari ini"). */
    fun cekJadwal(ctx: Context) {
        if (!atur(ctx).optBoolean("jadwal", true) || !bolehNotif(ctx)) return
        val s = ctx.getSharedPreferences(PREF, Context.MODE_PRIVATE).getString("jadwal_list", null) ?: return
        val arr = try { JSONArray(s) } catch (e: Exception) { return }
        val hari = Calendar.getInstance()
        hari.set(Calendar.HOUR_OF_DAY, 12); hari.set(Calendar.MINUTE, 0)
        hari.set(Calendar.SECOND, 0); hari.set(Calendar.MILLISECOND, 0)
        val namaHari = arrayOf("Ahad", "Senin", "Selasa", "Rabu", "Kamis", "Jum'at", "Sabtu")
        val bulan = arrayOf("Januari", "Februari", "Maret", "April", "Mei", "Juni", "Juli", "Agustus", "September", "Oktober", "November", "Desember")
        val perHari = java.util.TreeMap<Int, MutableList<JSONObject>>()
        for (i in 0 until arr.length()) {
            val o = arr.optJSONObject(i) ?: continue
            val t = o.optString("t", "").split("-")
            if (t.size != 3 || o.optString("n", "").isEmpty()) continue
            val c = Calendar.getInstance()
            c.set(t[0].toIntOrNull() ?: continue, (t[1].toIntOrNull() ?: continue) - 1, t[2].toIntOrNull() ?: continue, 12, 0, 0)
            c.set(Calendar.MILLISECOND, 0)
            val sisa = Math.round((c.timeInMillis - hari.timeInMillis) / 86400000.0).toInt()
            if (sisa < 0 || sisa > 1) continue
            perHari.getOrPut(sisa) { mutableListOf() }.add(o)
        }
        for ((sisa, daftar) in perHari) {
            val kunci = "jadwal" + daftar[0].optString("t")
            if (!tandai(ctx, kunci)) continue
            val c = hari.clone() as Calendar
            c.add(Calendar.DAY_OF_MONTH, sisa)
            val tgl = "${namaHari[c.get(Calendar.DAY_OF_WEEK) - 1]}, ${c.get(Calendar.DAY_OF_MONTH)} ${bulan[c.get(Calendar.MONTH)]} ${c.get(Calendar.YEAR)}"
            val tempat = daftar.joinToString(" • ") { o ->
                val al = o.optString("a", "")
                o.optString("n") + (if (al.isNotEmpty()) " — $al" else "")
            }
            val judul = (if (sisa == 0) "🕌 Hari ini Safari Maulid: " else "🕌 Besok Safari Maulid: ") + daftar.joinToString(", ") { it.optString("n") }
            tampilIstimewa(ctx, kunci.hashCode() and 0x7fffffff, judul, "$tgl\n$tempat")
        }
    }

    fun cekIstimewa(ctx: Context) {
        try { cekJadwal(ctx) } catch (e: Exception) { }
        if (!atur(ctx).optBoolean("istimewa", true)) return
        val s = ctx.getSharedPreferences(PREF, Context.MODE_PRIVATE).getString("istimewa_list", null) ?: return
        val arr = try { JSONArray(s) } catch (e: Exception) { return }
        val hari = Calendar.getInstance()
        hari.set(Calendar.HOUR_OF_DAY, 12); hari.set(Calendar.MINUTE, 0)
        hari.set(Calendar.SECOND, 0); hari.set(Calendar.MILLISECOND, 0)
        val namaHari = arrayOf("Ahad", "Senin", "Selasa", "Rabu", "Kamis", "Jum'at", "Sabtu")
        val bulan = arrayOf("Januari", "Februari", "Maret", "April", "Mei", "Juni", "Juli", "Agustus", "September", "Oktober", "November", "Desember")
        val terbaik = HashMap<String, Int>()
        for (i in 0 until arr.length()) {
            val o = arr.optJSONObject(i) ?: continue
            val nama = o.optString("n", "")
            val t = o.optString("t", "").split("-")
            if (nama.isEmpty() || t.size != 3) continue
            val c = Calendar.getInstance()
            c.set(t[0].toIntOrNull() ?: continue, (t[1].toIntOrNull() ?: continue) - 1, t[2].toIntOrNull() ?: continue, 12, 0, 0)
            c.set(Calendar.MILLISECOND, 0)
            val sisa = Math.round((c.timeInMillis - hari.timeInMillis) / 86400000.0).toInt()
            if (sisa < 0 || sisa > o.optInt("h", 0)) continue
            val lama = terbaik[nama]
            if (lama == null || sisa < lama) terbaik[nama] = sisa
        }
        for ((nama, sisa) in terbaik) {
            if (!tandai(ctx, nama)) continue
            val c = hari.clone() as Calendar
            c.add(Calendar.DAY_OF_MONTH, sisa)
            val label = when (sisa) { 0 -> "Hari ini"; 1 -> "Besok"; 2 -> "Lusa"; else -> "$sisa hari lagi" }
            val tgl = "${namaHari[c.get(Calendar.DAY_OF_WEEK) - 1]}, ${c.get(Calendar.DAY_OF_MONTH)} ${bulan[c.get(Calendar.MONTH)]} ${c.get(Calendar.YEAR)}"
            tampilIstimewa(ctx, nama.hashCode() and 0x7fffffff, "⭐ $label: $nama", "$tgl — buka Safari Maulid untuk melihat amalannya.")
        }
    }

    // ---------------------------------------------------------------- lokasi
    fun izinLokasi(ctx: Context): Boolean {
        if (Build.VERSION.SDK_INT < 23) return true
        return ctx.checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION) == PackageManager.PERMISSION_GRANTED ||
            ctx.checkSelfPermission(Manifest.permission.ACCESS_COARSE_LOCATION) == PackageManager.PERMISSION_GRANTED
    }

    /** Ambil lokasi HP sekali. hasil(null) bila gagal. */
    @SuppressLint("MissingPermission")
    @Suppress("DEPRECATION")
    fun ambilLokasi(ctx: Context, hasil: (Location?) -> Unit) {
        if (!izinLokasi(ctx)) { hasil(null); return }
        val lm = ctx.getSystemService(Context.LOCATION_SERVICE) as LocationManager
        var terakhir: Location? = null
        for (p in listOf(LocationManager.GPS_PROVIDER, LocationManager.NETWORK_PROVIDER, LocationManager.PASSIVE_PROVIDER)) {
            try {
                val l = lm.getLastKnownLocation(p)
                if (l != null && (terakhir == null || l.time > terakhir!!.time)) terakhir = l
            } catch (e: Exception) { }
        }
        val baru = terakhir != null && System.currentTimeMillis() - terakhir!!.time < 30 * 60 * 1000L
        if (baru) { hasil(terakhir); return }
        val prov = when {
            lm.isProviderEnabled(LocationManager.NETWORK_PROVIDER) -> LocationManager.NETWORK_PROVIDER
            lm.isProviderEnabled(LocationManager.GPS_PROVIDER) -> LocationManager.GPS_PROVIDER
            else -> null
        }
        if (prov == null) { hasil(terakhir); return }
        val h = Handler(Looper.getMainLooper())
        var selesai = false
        val cadangan = terakhir
        val listener = object : LocationListener {
            override fun onLocationChanged(l: Location) {
                if (selesai) return
                selesai = true
                try { lm.removeUpdates(this) } catch (e: Exception) { }
                hasil(l)
            }
            override fun onStatusChanged(provider: String?, status: Int, extras: Bundle?) {}
            override fun onProviderEnabled(provider: String) {}
            override fun onProviderDisabled(provider: String) {}
        }
        try {
            lm.requestLocationUpdates(prov, 0L, 0f, listener, Looper.getMainLooper())
        } catch (e: Exception) {
            selesai = true
            hasil(cadangan)
            return
        }
        h.postDelayed({
            if (!selesai) {
                selesai = true
                try { lm.removeUpdates(listener) } catch (e: Exception) { }
                hasil(cadangan)
            }
        }, 20000L)
    }

    @Suppress("DEPRECATION")
    fun namaTempat(ctx: Context, lat: Double, lng: Double): String {
        return try {
            if (!Geocoder.isPresent()) return ""
            val a = Geocoder(ctx, Locale("id", "ID")).getFromLocation(lat, lng, 1)
            if (a.isNullOrEmpty()) "" else {
                val x = a[0]
                listOfNotNull(x.subLocality ?: x.locality, x.subAdminArea ?: x.adminArea)
                    .filter { it.isNotBlank() }.distinct().joinToString(", ")
            }
        } catch (e: Exception) { "" }
    }
}

class SholatReceiver : BroadcastReceiver() {
    companion object {
        const val AKSI_SHOLAT = "safarimaulid.SHOLAT"
        const val AKSI_ISTIMEWA = "safarimaulid.ISTIMEWA"
        const val AKSI_HENTIKAN = "safarimaulid.HENTIKAN"
        const val AKSI_CATATAN = "safarimaulid.CATATAN"
    }

    override fun onReceive(ctx: Context, intent: Intent) {
        try {
            when (intent.action) {
                AKSI_SHOLAT -> {
                    val waktu = intent.getStringExtra("waktu") ?: ""
                    val kapan = intent.getLongExtra("kapan", 0L)
                    val telat = System.currentTimeMillis() - kapan
                    if (waktu.isNotEmpty() && telat < 20 * 60 * 1000L && Sholat.atur(ctx).optBoolean("adzan", true)) {
                        val c = Calendar.getInstance()
                        c.timeInMillis = kapan
                        Sholat.notifSholat(ctx, waktu, c.get(Calendar.HOUR_OF_DAY) * 60 + c.get(Calendar.MINUTE))
                    }
                }
                AKSI_ISTIMEWA -> Sholat.cekIstimewa(ctx)
                AKSI_CATATAN -> Sholat.cekCatatan(ctx)
                AKSI_HENTIKAN -> {
                    val nm = ctx.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
                    nm.cancel(intent.getIntExtra("nid", 0))
                    return
                }
            }
        } catch (e: Exception) { }
        try { Sholat.jadwalkan(ctx) } catch (e: Exception) { }
    }
}

class SholatBootReceiver : BroadcastReceiver() {
    override fun onReceive(ctx: Context, intent: Intent) {
        try { Sholat.jadwalkan(ctx) } catch (e: Exception) { }
    }
}

/** Memutar adzan di jalur ALARM (tetap berbunyi walau HP senyap), dengan notifikasi & tombol Hentikan. */
class AdzanService : android.app.Service() {
    private var pemutar: android.media.MediaPlayer? = null
    private val h = Handler(Looper.getMainLooper())

    override fun onBind(intent: Intent?): android.os.IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == "STOP") { berhenti(); return START_NOT_STICKY }
        val waktu = intent?.getStringExtra("waktu") ?: "dzuhur"
        val menit = intent?.getIntExtra("menit", -1) ?: -1
        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        val kanal = "adzan_putar_v1"
        if (Build.VERSION.SDK_INT >= 26 && nm.getNotificationChannel(kanal) == null) {
            val ch = NotificationChannel(kanal, "Adzan (tetap bunyi saat senyap)", NotificationManager.IMPORTANCE_HIGH)
            ch.setSound(null, null)
            ch.lockscreenVisibility = Notification.VISIBILITY_PUBLIC
            nm.createNotificationChannel(ch)
        }
        val stopI = Intent(this, AdzanService::class.java).setAction("STOP")
        val fl = PendingIntent.FLAG_UPDATE_CURRENT or (if (Build.VERSION.SDK_INT >= 23) PendingIntent.FLAG_IMMUTABLE else 0)
        val stopPI = PendingIntent.getService(this, 9200, stopI, fl)
        val lokasi = Sholat.atur(this).optString("nama", "")
        val isi = "Allahu Akbar, Allahu Akbar… " + (if (lokasi.isNotEmpty()) "Wilayah $lokasi" else "Safari Maulid")
        val b = if (Build.VERSION.SDK_INT >= 26) Notification.Builder(this, kanal)
        else Notification.Builder(this).setPriority(Notification.PRIORITY_HIGH)
        b.setSmallIcon(android.R.drawable.ic_lock_idle_alarm)
            .setContentTitle(Sholat.judulSholat(waktu, if (menit >= 0) menit else null))
            .setContentText(isi)
            .setStyle(Notification.BigTextStyle().bigText(isi))
            .setCategory(Notification.CATEGORY_ALARM)
            .setOngoing(true)
            .setContentIntent(Sholat.bukaAppPI(this, 9201))
            .setDeleteIntent(stopPI)
        if (Build.VERSION.SDK_INT >= 23) {
            b.addAction(Notification.Action.Builder(null as Icon?, "Hentikan adzan", stopPI).build())
        } else {
            b.addAction(0, "Hentikan adzan", stopPI)
        }
        val notif = b.build()
        if (Build.VERSION.SDK_INT >= 29) {
            startForeground(9202, notif, android.content.pm.ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK)
        } else {
            startForeground(9202, notif)
        }
        try {
            pemutar?.release()
            val mp = android.media.MediaPlayer()
            mp.setAudioAttributes(
                AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_ALARM)
                    .setContentType(AudioAttributes.CONTENT_TYPE_MUSIC)
                    .build()
            )
            mp.setDataSource(this, Sholat.uriAdzan(this, waktu))
            mp.setOnCompletionListener { berhenti() }
            mp.setOnErrorListener { _, _, _ -> berhenti(); true }
            mp.prepare()
            mp.start()
            pemutar = mp
        } catch (e: Exception) {
            berhenti()
            return START_NOT_STICKY
        }
        h.removeCallbacksAndMessages(null)
        h.postDelayed({ berhenti() }, 7 * 60 * 1000L) // pengaman
        return START_NOT_STICKY
    }

    private fun berhenti() {
        h.removeCallbacksAndMessages(null)
        try { pemutar?.stop() } catch (e: Exception) { }
        try { pemutar?.release() } catch (e: Exception) { }
        pemutar = null
        if (Build.VERSION.SDK_INT >= 24) stopForeground(android.app.Service.STOP_FOREGROUND_REMOVE)
        else stopForeground(true)
        stopSelf()
    }

    override fun onDestroy() {
        h.removeCallbacksAndMessages(null)
        try { pemutar?.release() } catch (e: Exception) { }
        pemutar = null
        super.onDestroy()
    }
}

