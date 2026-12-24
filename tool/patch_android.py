"""Dijalankan otomatis oleh GitHub Actions setelah `flutter create`.
Mengatur nama aplikasi, izin internet, target SDK Play Store,
dan tanda tangan (keystore) untuk rilis Play Store."""
import os
import re
import sys

NAMA_APP = "Safari Maulid"
TARGET_SDK = "36"  # wajib Google Play sejak 31 Agustus 2026 (Android 16)

man_path = "android/app/src/main/AndroidManifest.xml"
man = open(man_path, encoding="utf-8").read()
man = re.sub(r'android:label="[^"]*"', f'android:label="{NAMA_APP}"', man, count=1)
IZIN = """
    <uses-permission android:name="android.permission.INTERNET"/>
    <uses-permission android:name="android.permission.ACCESS_NETWORK_STATE"/>
    <uses-permission android:name="android.permission.POST_NOTIFICATIONS"/>"""
# izin kamera tidak lagi diminta: panel admin (upload foto) tidak dibuka di aplikasi versi Play Store
if "android.permission.INTERNET" not in man:
    man = re.sub(r"(<manifest[^>]*>)", lambda m: m.group(1) + IZIN, man, count=1)
if "WRITE_EXTERNAL_STORAGE" not in man:
    man = re.sub(r"(<manifest[^>]*>)", lambda m: m.group(1) + '\n    <uses-permission android:name="android.permission.WRITE_EXTERNAL_STORAGE" android:maxSdkVersion="28"/>', man, count=1)
IZIN_SHOLAT = [
    "android.permission.ACCESS_COARSE_LOCATION",
    "android.permission.ACCESS_FINE_LOCATION",
    "android.permission.RECEIVE_BOOT_COMPLETED",
    "android.permission.SCHEDULE_EXACT_ALARM",
    "android.permission.VIBRATE",
    "android.permission.WAKE_LOCK",
    "android.permission.FOREGROUND_SERVICE",
    "android.permission.FOREGROUND_SERVICE_MEDIA_PLAYBACK",
    "android.permission.RECORD_AUDIO",
]
for izin in IZIN_SHOLAT:
    if izin not in man:
        man = re.sub(r"(<manifest[^>]*>)", lambda m, z=izin: m.group(1) + f'\n    <uses-permission android:name="{z}"/>', man, count=1)
PENERIMA = """
        <receiver android:name=".SholatReceiver" android:exported="false"/>
        <service android:name=".AdzanService" android:exported="false" android:foregroundServiceType="mediaPlayback"/>
        <receiver android:name=".SholatBootReceiver" android:exported="true">
            <intent-filter>
                <action android:name="android.intent.action.BOOT_COMPLETED"/>
                <action android:name="android.intent.action.MY_PACKAGE_REPLACED"/>
                <action android:name="android.intent.action.TIME_SET"/>
                <action android:name="android.intent.action.TIMEZONE_CHANGED"/>
            </intent-filter>
        </receiver>
    </application>"""
# izin lokasi otomatis mewajibkan GPS -> tablet/HP tanpa GPS jadi tidak didukung Play Store.
# Dijadikan opsional supaya semua perangkat tetap bisa memasang aplikasi.
for fitur in ("android.hardware.location", "android.hardware.location.gps", "android.hardware.location.network",
              "android.hardware.microphone"):  # izin rekam suara -> mikrofon dijadikan opsional
    if fitur + '"' not in man:
        man = re.sub(r"(<manifest[^>]*>)", lambda m, f=fitur: m.group(1) + f'\n    <uses-feature android:name="{f}" android:required="false"/>', man, count=1)
if "SholatReceiver" in man and "AdzanService" not in man:
    man = man.replace('<receiver android:name=".SholatReceiver" android:exported="false"/>', '<receiver android:name=".SholatReceiver" android:exported="false"/>\n        <service android:name=".AdzanService" android:exported="false" android:foregroundServiceType="mediaPlayback"/>', 1)
if "SholatReceiver" not in man:
    man = man.replace("</application>", PENERIMA.lstrip("\n"), 1)
if "POST_NOTIFICATIONS" not in man:
    man = re.sub(r"(<manifest[^>]*>)", lambda m: m.group(1) + '\n    <uses-permission android:name="android.permission.POST_NOTIFICATIONS"/>', man, count=1)
intents = """
        <intent><action android:name="android.intent.action.VIEW" /><data android:scheme="https" /></intent>
        <intent><action android:name="android.intent.action.VIEW" /><data android:scheme="http" /></intent>
        <intent><action android:name="android.intent.action.DIAL" /><data android:scheme="tel" /></intent>
        <intent><action android:name="android.intent.action.VIEW" /><data android:scheme="tel" /></intent>
    </queries>"""
if "</queries>" in man:
    man = man.replace("</queries>", intents.lstrip("\n"), 1)
else:
    man = man.replace("</manifest>", "    <queries>" + intents + "\n</manifest>", 1)
open(man_path, "w", encoding="utf-8").write(man)
print("Manifest OK")

kts = os.path.exists("android/app/build.gradle.kts")
g_path = "android/app/build.gradle.kts" if kts else "android/app/build.gradle"
g = open(g_path, encoding="utf-8").read()

g = re.sub(r"targetSdk(Version)?\s*=?\s*flutter\.targetSdkVersion", f"targetSdk = {TARGET_SDK}", g)
g = re.sub(r"compileSdk(Version)?\s*=?\s*flutter\.compileSdkVersion", f"compileSdk = {TARGET_SDK}", g)

if os.environ.get("KEYSTORE_BASE64", "").strip():
    if kts:
        blok = """    signingConfigs {
        create("release") {
            storeFile = file(System.getenv("KS_PATH"))
            storePassword = System.getenv("KEYSTORE_PASSWORD")?.trim()
            keyAlias = System.getenv("KEY_ALIAS")?.trim()
            keyPassword = System.getenv("KEY_PASSWORD")?.trim()
        }
    }

    buildTypes {"""
        g = g.replace("    buildTypes {", blok, 1)
        g = g.replace('signingConfigs.getByName("debug")', 'signingConfigs.getByName("release")')
    else:
        blok = """    signingConfigs {
        release {
            storeFile file(System.getenv("KS_PATH"))
            storePassword System.getenv("KEYSTORE_PASSWORD")?.trim()
            keyAlias System.getenv("KEY_ALIAS")?.trim()
            keyPassword System.getenv("KEY_PASSWORD")?.trim()
        }
    }

    buildTypes {"""
        g = g.replace("    buildTypes {", blok, 1)
        g = re.sub(r"signingConfig\s*=?\s*signingConfigs\.debug", "signingConfig = signingConfigs.release", g)
    print("Signing rilis: AKTIF (keystore dari GitHub Secrets)")
else:
    print("Signing rilis: memakai kunci debug (belum ada KEYSTORE_BASE64) - APK bisa dipasang, tapi belum bisa ke Play Store")

open(g_path, "w", encoding="utf-8").write(g)
print(g_path, "OK")


# ---------- MainActivity: saluran "safarimaulid/layar" agar layar tetap menyala di halaman kitab
import glob
akt = [f for f in glob.glob("android/app/src/main/**/MainActivity.*", recursive=True) if f.endswith((".kt", ".java"))]
if akt:
    path = akt[0]
    src = open(path, encoding="utf-8").read()
    paket = re.search(r"^package\s+([\w.]+)", src, re.M).group(1)
    kt_path = os.path.splitext(path)[0] + ".kt"
    if path != kt_path:
        os.remove(path)
    open(kt_path, "w", encoding="utf-8").write(f"""package {paket}

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.DownloadManager
import android.app.PendingIntent
import android.content.Intent
import android.net.Uri
import android.os.Environment
import android.webkit.CookieManager
import android.webkit.URLUtil
import android.content.Context
import android.os.Build
import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {{
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {{
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "safarimaulid/layar")
            .setMethodCallHandler {{ call, result ->
                if (call.method == "nyala") {{
                    val nyala = call.arguments as? Boolean ?: false
                    runOnUiThread {{
                        if (nyala) window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                        else window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                    }}
                    result.success(null)
                }} else {{
                    result.notImplemented()
                }}
            }}
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "safarimaulid/unduh")
            .setMethodCallHandler {{ call, result ->
                if (call.method == "unduh") {{
                    try {{
                        result.success(unduh(call.argument<String>("url") ?: "", call.argument<String>("nama") ?: "", call.argument<String>("ua") ?: ""))
                    }} catch (e: Exception) {{
                        result.error("GAGAL", e.message, null)
                    }}
                }} else {{
                    result.notImplemented()
                }}
            }}
        saluranSholat(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "safarimaulid/notif")
            .setMethodCallHandler {{ call, result ->
                if (call.method == "tampil") {{
                    val id = (call.argument<Int>("id") ?: 1)
                    val judul = call.argument<String>("judul") ?: "Safari Maulid"
                    val isi = call.argument<String>("isi") ?: ""
                    val kunci = call.argument<String>("kunci")
                    if (kunci == null) tampilNotif(id, judul, isi)
                    else if (Sholat.atur(this).optBoolean("istimewa", true) && Sholat.tandai(this, kunci)) tampilNotif(id, judul, isi)
                    result.success(null)
                }} else {{
                    result.notImplemented()
                }}
            }}
    }}

    private fun saluranSholat(flutterEngine: FlutterEngine) {{
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "safarimaulid/sholat")
            .setMethodCallHandler {{ call, result ->
                try {{
                    when (call.method) {{
                        "atur" -> result.success(Sholat.atur(this).toString())
                        "simpanAtur" -> {{
                            Sholat.simpanAtur(this, call.arguments as? String ?: "{{}}")
                            Sholat.jadwalkan(this)
                            result.success(null)
                        }}
                        "hitung" -> {{
                            val c = java.util.Calendar.getInstance()
                            c.set(call.argument<Int>("y") ?: c.get(java.util.Calendar.YEAR),
                                (call.argument<Int>("m") ?: (c.get(java.util.Calendar.MONTH) + 1)) - 1,
                                call.argument<Int>("d") ?: c.get(java.util.Calendar.DAY_OF_MONTH), 12, 0, 0)
                            result.success(HashMap(Sholat.hitungHari(this, c)))
                        }}
                        "jadwalkan" -> {{ Sholat.jadwalkan(this); result.success(null) }}
                        "status" -> result.success(hashMapOf(
                            "notif" to Sholat.bolehNotif(this),
                            "tepat" to Sholat.bolehTepat(this),
                            "lokasi" to Sholat.izinLokasi(this),
                            "adzan" to (resources.getIdentifier("adzan", "raw", packageName) != 0),
                            "baterai" to (Build.VERSION.SDK_INT < 23 ||
                                (getSystemService(Context.POWER_SERVICE) as android.os.PowerManager).isIgnoringBatteryOptimizations(packageName))
                        ))
                        "lokasi" -> Sholat.ambilLokasi(this) {{ l ->
                            if (l == null) {{
                                result.success(null)
                            }} else {{
                                Thread {{
                                    var nama = Sholat.namaTempat(this, l.latitude, l.longitude)
                                    if (nama.isEmpty()) nama = String.format(java.util.Locale.US, "%.4f, %.4f", l.latitude, l.longitude)
                                    val o = org.json.JSONObject()
                                    o.put("lat", l.latitude); o.put("lng", l.longitude); o.put("nama", nama)
                                    Sholat.simpanAtur(this, o.toString())
                                    try {{ Sholat.jadwalkan(this) }} catch (e: Exception) {{ }}
                                    runOnUiThread {{ result.success(hashMapOf("lat" to l.latitude, "lng" to l.longitude, "nama" to nama)) }}
                                }}.start()
                            }}
                        }}
                        "tes" -> {{ Sholat.notifSholat(this, call.arguments as? String ?: "dzuhur", null); result.success(null) }}
                        "simpanCatatan" -> {{
                            Sholat.simpanCatatan(this, call.arguments as? String ?: "[]")
                            Sholat.jadwalkan(this)
                            result.success(null)
                        }}
                        "hentikanAdzan" -> {{
                            startService(Intent(this, AdzanService::class.java).setAction("STOP"))
                            result.success(null)
                        }}
                        "simpanJadwal" -> {{
                            Sholat.simpanJadwal(this, call.arguments as? String ?: "[]")
                            Sholat.jadwalkan(this)
                            result.success(null)
                        }}
                        "simpanIstimewa" -> {{
                            Sholat.simpanIstimewa(this, call.arguments as? String ?: "[]")
                            Sholat.jadwalkan(this)
                            result.success(null)
                        }}
                        "lokasiAktif" -> {{
                            val lm = getSystemService(Context.LOCATION_SERVICE) as android.location.LocationManager
                            val aktif = if (Build.VERSION.SDK_INT >= 28) lm.isLocationEnabled
                                else (lm.isProviderEnabled(android.location.LocationManager.GPS_PROVIDER) || lm.isProviderEnabled(android.location.LocationManager.NETWORK_PROVIDER))
                            result.success(aktif)
                        }}
                        "bukaLokasi" -> {{
                            startActivity(Intent(android.provider.Settings.ACTION_LOCATION_SOURCE_SETTINGS))
                            result.success(null)
                        }}
                        "bukaIzinAlarm" -> {{
                            if (Build.VERSION.SDK_INT >= 31) {{
                                startActivity(Intent(android.provider.Settings.ACTION_REQUEST_SCHEDULE_EXACT_ALARM, Uri.parse("package:" + packageName)))
                            }}
                            result.success(null)
                        }}
                        "bukaBaterai" -> {{
                            if (Build.VERSION.SDK_INT >= 23) {{
                                startActivity(Intent(android.provider.Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS))
                            }}
                            result.success(null)
                        }}
                        "bukaNotif" -> {{
                            val i = if (Build.VERSION.SDK_INT >= 26) Intent(android.provider.Settings.ACTION_APP_NOTIFICATION_SETTINGS)
                                .putExtra(android.provider.Settings.EXTRA_APP_PACKAGE, packageName)
                            else Intent(android.provider.Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:" + packageName))
                            startActivity(i)
                            result.success(null)
                        }}
                        else -> result.notImplemented()
                    }}
                }} catch (e: Exception) {{
                    result.error("GAGAL", e.message, null)
                }}
            }}
    }}

    private fun unduh(url: String, namaMinta: String, ua: String): String {{
        val uri = Uri.parse(url)
        var nama = namaMinta.map {{ if (it.isLetterOrDigit() || it == '.' || it == '-' || it == '_') it else '_' }}.joinToString("").trim('_')
        if (nama.isEmpty()) nama = URLUtil.guessFileName(url, null, null)
        val mime = android.webkit.MimeTypeMap.getSingleton()
            .getMimeTypeFromExtension(nama.substringAfterLast('.', "").lowercase()) ?: "application/octet-stream"
        val folder = if (mime.startsWith("image/") || mime.startsWith("video/")) Environment.DIRECTORY_PICTURES else Environment.DIRECTORY_DOWNLOADS
        val req = DownloadManager.Request(uri)
            .setTitle(nama)
            .setDescription("Safari Maulid")
            .setMimeType(mime)
            .setNotificationVisibility(DownloadManager.Request.VISIBILITY_VISIBLE_NOTIFY_COMPLETED)
            .setDestinationInExternalPublicDir(folder, "SafariMaulid/" + nama)
        if (ua.isNotEmpty()) req.addRequestHeader("User-Agent", ua)
        CookieManager.getInstance().getCookie(url)?.let {{ req.addRequestHeader("Cookie", it) }}
        if (Build.VERSION.SDK_INT < 29) req.allowScanningByMediaScanner()
        (getSystemService(Context.DOWNLOAD_SERVICE) as DownloadManager).enqueue(req)
        return nama
    }}

    private fun tampilNotif(id: Int, judul: String, isi: String) {{
        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        val kanal = "hari_istimewa"
        if (Build.VERSION.SDK_INT >= 26) {{
            nm.createNotificationChannel(
                NotificationChannel(kanal, "Hari Istimewa", NotificationManager.IMPORTANCE_HIGH)
            )
        }}
        val buka = packageManager.getLaunchIntentForPackage(packageName)
        val pi = PendingIntent.getActivity(
            this, id, buka,
            PendingIntent.FLAG_UPDATE_CURRENT or (if (Build.VERSION.SDK_INT >= 23) PendingIntent.FLAG_IMMUTABLE else 0)
        )
        val b = if (Build.VERSION.SDK_INT >= 26) Notification.Builder(this, kanal) else Notification.Builder(this)
        b.setSmallIcon(android.R.drawable.star_on)
            .setContentTitle(judul)
            .setContentText(isi)
            .setStyle(Notification.BigTextStyle().bigText(isi))
            .setAutoCancel(true)
            .setContentIntent(pi)
        nm.notify(id, b.build())
    }}
}}
""")
    print("MainActivity OK:", kt_path)
    sholat = open("tool/android/Sholat.kt", encoding="utf-8").read().replace("__PAKET__", paket)
    open(os.path.join(os.path.dirname(kt_path), "Sholat.kt"), "w", encoding="utf-8").write(sholat)
    print("Sholat.kt OK")
else:
    print("MainActivity tidak ditemukan")

# ---------- suara adzan: letakkan file di folder adzan/ (adzan.mp3 & adzan_subuh.mp3, boleh .ogg)
import shutil
raw = "android/app/src/main/res/raw"
for nama in ("adzan", "adzan_subuh"):
    for ext in (".mp3", ".ogg", ".m4a"):
        src = os.path.join("adzan", nama + ext)
        if os.path.exists(src):
            os.makedirs(raw, exist_ok=True)
            shutil.copy(src, os.path.join(raw, nama + ext))
            print("Suara", nama + ext, "OK")
            break
    else:
        print("Suara", nama, "tidak ada - memakai nada alarm bawaan HP")
keep = os.path.join(raw, "keep.xml")
if os.path.isdir(raw):
    open(keep, "w", encoding="utf-8").write('<?xml version="1.0" encoding="utf-8"?>\n<resources xmlns:tools="http://schemas.android.com/tools" tools:keep="@raw/*" />\n')

# ---------- layar pembuka (splash): latar hitam + logo sebesar mungkin
res = "android/app/src/main/res"
for folder, src, nama in (("drawable-nodpi", "assets/splash_icon.png", "splash_icon.png"),
                          ("drawable-xxhdpi", "assets/splash_logo.png", "splash_logo.png")):
    if os.path.exists(src):
        os.makedirs(os.path.join(res, folder), exist_ok=True)
        shutil.copy(src, os.path.join(res, folder, nama))
LATAR = """<?xml version="1.0" encoding="utf-8"?>
<layer-list xmlns:android="http://schemas.android.com/apk/res/android">
    <item><color android:color="#000000"/></item>
    <item><bitmap android:gravity="center" android:src="@drawable/splash_logo"/></item>
</layer-list>
"""
for folder in ("drawable", "drawable-v21"):
    d = os.path.join(res, folder)
    os.makedirs(d, exist_ok=True)
    open(os.path.join(d, "launch_background.xml"), "w", encoding="utf-8").write(LATAR)
GAYA31 = """<?xml version="1.0" encoding="utf-8"?>
<resources>
    <style name="LaunchTheme" parent="@android:style/Theme.Light.NoTitleBar">
        <item name="android:windowSplashScreenBackground">#000000</item>
        <item name="android:windowSplashScreenAnimatedIcon">@drawable/splash_icon</item>
        <item name="android:windowBackground">@drawable/launch_background</item>
    </style>
    <style name="NormalTheme" parent="@android:style/Theme.Light.NoTitleBar">
        <item name="android:windowBackground">?android:colorBackground</item>
    </style>
</resources>
"""
for folder in ("values-v31", "values-night-v31"):
    d = os.path.join(res, folder)
    os.makedirs(d, exist_ok=True)
    open(os.path.join(d, "styles.xml"), "w", encoding="utf-8").write(GAYA31)
print("Splash OK")

sys.exit(0)
