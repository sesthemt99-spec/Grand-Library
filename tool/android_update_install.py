#!/usr/bin/env python3
"""Grand Library 인앱 업데이트(APK 받아서 설치 화면 열기)에 필요한 Android 설정을 넣어요.

CI가 매번 flutter create 로 만드는 android/ 폴더에 적용 (여러 번 실행해도 한 번만).
- AndroidManifest: REQUEST_INSTALL_PACKAGES 권한 + 받은 APK를 설치 화면에 넘길 FileProvider
- res/xml/update_file_paths.xml: 앱 캐시의 updates/ 폴더만 공유
- AndroidManifest: ACCESS_NETWORK_STATE (소설 번역 'Wi-Fi에서만' 확인)
- MainActivity: 'grandlibrary/update' 채널 (cacheDir · canInstall · openInstallSettings · install · isUnmetered)
- app/build.gradle(.kts): androidx.core (FileProvider)
"""
import pathlib
import re
import sys

MARK = "Grand Library in-app update"

# FileProvider authority = 패키지 이름 + 이 꼬리 (매니페스트 · MainActivity 가 반드시 같게)
AUTHORITY_SUFFIX = ".update_files"

PERM = '    <uses-permission android:name="android.permission.REQUEST_INSTALL_PACKAGES"/>'
NET_PERM = '    <uses-permission android:name="android.permission.ACCESS_NETWORK_STATE"/>'

PROVIDER = """        <!-- {mark}: 받은 APK를 패키지 설치 화면에 넘겨요 (앱 캐시 updates/ 만) -->
        <provider
            android:name="androidx.core.content.FileProvider"
            android:authorities="${{applicationId}}{suffix}"
            android:exported="false"
            android:grantUriPermissions="true">
            <meta-data
                android:name="android.support.FILE_PROVIDER_PATHS"
                android:resource="@xml/update_file_paths"/>
        </provider>
""".format(mark=MARK, suffix=AUTHORITY_SUFFIX)

PATHS = """<?xml version="1.0" encoding="utf-8"?>
<!-- Grand Library in-app update: 앱 캐시의 updates/ 폴더만 설치 화면에 공유 -->
<paths>
    <cache-path name="updates" path="updates/"/>
</paths>
"""

ACTIVITY = """package {pkg}

// {mark}: 'grandlibrary/update' 채널
import android.content.Context
import android.content.Intent
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterActivity() {{
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {{
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "grandlibrary/update")
            .setMethodCallHandler {{ call, result ->
                try {{
                    when (call.method) {{
                        // 받은 APK를 둘 곳 (앱 캐시, 권한 필요 없음)
                        "cacheDir" -> result.success(cacheDir.absolutePath)
                        // '출처를 알 수 없는 앱 설치'가 이 앱에 허용됐는지 (Android 8+)
                        "canInstall" -> result.success(
                            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O)
                                packageManager.canRequestPackageInstalls() else true
                        )
                        "openInstallSettings" -> {{
                            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {{
                                startActivity(
                                    Intent(
                                        Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                                        Uri.parse("package:$packageName")
                                    ).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                                )
                            }}
                            result.success(true)
                        }}
                        // 패키지 설치 화면 (같은 서명이면 덮어쓰기 업데이트)
                        "install" -> {{
                            val path = call.argument<String>("path")
                            if (path == null) {{
                                result.error("ARG", "path 없음", null)
                            }} else {{
                                val uri = FileProvider.getUriForFile(
                                    this, "$packageName{suffix}", File(path)
                                )
                                startActivity(
                                    Intent(Intent.ACTION_VIEW)
                                        .setDataAndType(uri, "application/vnd.android.package-archive")
                                        .addFlags(
                                            Intent.FLAG_GRANT_READ_URI_PERMISSION or
                                                Intent.FLAG_ACTIVITY_NEW_TASK
                                        )
                                )
                                result.success(true)
                            }}
                        }}
                        // 소설 번역 'Wi-Fi에서만': Wi-Fi · 유선 · 무제한 요금 연결인지
                        "isUnmetered" -> {{
                            val cm = getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
                            val n = cm.activeNetwork
                            val caps = if (n == null) null else cm.getNetworkCapabilities(n)
                            result.success(
                                caps != null && (
                                    caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) ||
                                        caps.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET) ||
                                        caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_METERED)
                                    )
                            )
                        }}
                        else -> result.notImplemented()
                    }}
                }} catch (e: Exception) {{
                    result.error("FAIL", e.message, null)
                }}
            }}
    }}
}}
"""

KTS_DEP = """
// {mark}: FileProvider
dependencies {{
    implementation("androidx.core:core-ktx:1.13.1")
}}
""".format(mark=MARK)

GROOVY_DEP = """
// {mark}: FileProvider
dependencies {{
    implementation 'androidx.core:core-ktx:1.13.1'
}}
""".format(mark=MARK)


def patch_manifest(text: str) -> str:
    if MARK in text:
        return text
    if "REQUEST_INSTALL_PACKAGES" not in text:
        text = re.sub(r"(<manifest[^>]*>)", r"\1\n" + PERM, text, count=1)
    if "ACCESS_NETWORK_STATE" not in text:
        text = re.sub(r"(<manifest[^>]*>)", r"\1\n" + NET_PERM, text, count=1)
    i = text.rfind("</application>")
    if i < 0:
        raise SystemExit("</application> 을 찾지 못했어요")
    return text[:i] + PROVIDER + "    " + text[i:].lstrip(" ")


def patch_activity(text: str) -> str:
    if MARK in text:
        return text
    m = re.search(r"^package\s+([\w.]+)", text, re.M)
    if not m:
        raise SystemExit("MainActivity package 를 찾지 못했어요")
    if not re.search(r"class\s+MainActivity\s*:\s*FlutterActivity\(\)\s*$", text, re.M):
        raise SystemExit("MainActivity 가 기본 모양이 아니에요 (직접 확인 필요)")
    return ACTIVITY.format(pkg=m.group(1), mark=MARK, suffix=AUTHORITY_SUFFIX)


def patch_gradle(text: str, kts: bool) -> str:
    if MARK in text:
        return text
    return text.rstrip("\n") + "\n" + (KTS_DEP if kts else GROOVY_DEP)


def main() -> None:
    root = pathlib.Path(sys.argv[1] if len(sys.argv) > 1 else "android")
    main_dir = root / "app" / "src" / "main"
    mf = main_dir / "AndroidManifest.xml"
    mf.write_text(patch_manifest(mf.read_text(encoding="utf-8")), encoding="utf-8")
    acts = list((main_dir / "kotlin").rglob("MainActivity.kt"))
    if len(acts) != 1:
        raise SystemExit(f"MainActivity.kt 를 하나 찾아야 해요: {acts}")
    acts[0].write_text(patch_activity(acts[0].read_text(encoding="utf-8")), encoding="utf-8")
    xml = main_dir / "res" / "xml"
    xml.mkdir(parents=True, exist_ok=True)
    (xml / "update_file_paths.xml").write_text(PATHS, encoding="utf-8")
    for name, kts in (("build.gradle.kts", True), ("build.gradle", False)):
        g = root / "app" / name
        if g.exists():
            g.write_text(patch_gradle(g.read_text(encoding="utf-8"), kts), encoding="utf-8")
            break
    print(f"patched in-app update: {mf}, {acts[0]}")


if __name__ == "__main__":
    main()
