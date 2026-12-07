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
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "safarimaulid/notif")
            .setMethodCallHandler {{ call, result ->
                if (call.method == "tampil") {{
                    val id = (call.argument<Int>("id") ?: 1)
                    val judul = call.argument<String>("judul") ?: "Safari Maulid"
                    val isi = call.argument<String>("isi") ?: ""
                    tampilNotif(id, judul, isi)
                    result.success(null)
                }} else {{
                    result.notImplemented()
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
else:
    print("MainActivity tidak ditemukan")

sys.exit(0)
