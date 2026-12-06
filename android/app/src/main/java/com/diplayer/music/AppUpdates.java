package com.diplayer.music;

import android.app.Activity;
import android.content.Intent;
import android.content.SharedPreferences;
import android.content.pm.PackageInfo;
import android.content.pm.PackageManager;
import android.content.pm.Signature;
import android.net.Uri;
import android.os.Build;
import android.provider.Settings;

import androidx.core.content.FileProvider;

import java.io.File;
import java.io.IOException;
import java.util.Arrays;
import java.util.HashMap;
import java.util.Map;

import io.flutter.plugin.common.BinaryMessenger;
import io.flutter.plugin.common.MethodChannel;

final class AppUpdates {
    private static final String CHANNEL = "diplayer/updates";
    private static final long STALE_AGE_MS = 24 * 60 * 60 * 1000L;

    static void register(Activity activity, BinaryMessenger messenger) {
        PackageManager packages = activity.getPackageManager();
        String packageName = activity.getPackageName();
        SharedPreferences settings = activity.getSharedPreferences("app-updates", Activity.MODE_PRIVATE);
        File cache = new File(activity.getCacheDir(), "app-updates");
        new MethodChannel(messenger, CHANNEL).setMethodCallHandler((call, reply) -> {
            try {
                switch (call.method) {
                    case "current": {
                        PackageInfo installed = packages.getPackageInfo(packageName, 0);
                        Map<String, Object> info = new HashMap<>();
                        info.put("versionName", installed.versionName);
                        info.put("versionCode", versionCode(installed));
                        info.put("readToken", settings.getString("readToken", null));
                        reply.success(info);
                        return;
                    }
                    case "saveReadToken": {
                        String token = call.arguments();
                        if (token == null || !token.matches("[a-f0-9]{48}")) {
                            throw new IOException("Invalid update read token");
                        }
                        settings.edit().putString("readToken", token).apply();
                        reply.success(null);
                        return;
                    }
                    case "cacheDirectory":
                        if (!cache.isDirectory() && !cache.mkdirs()) {
                            throw new IOException("Cannot create update cache");
                        }
                        cleanStaleDownloads(cache);
                        reply.success(cache.getAbsolutePath());
                        return;
                    case "install": {
                        String path = call.argument("path");
                        Number expectedCode = call.argument("versionCode");
                        if (path == null || expectedCode == null) {
                            throw new IOException("Missing update installation arguments");
                        }
                        File apk = new File(path).getCanonicalFile();
                        if (!apk.getPath().startsWith(cache.getCanonicalPath() + File.separator)
                                || !apk.isFile() || !apk.getName().equals("update.apk")) {
                            throw new IOException("Update file is missing");
                        }
                        int signatureFlag = Build.VERSION.SDK_INT >= 28
                                ? PackageManager.GET_SIGNING_CERTIFICATES : PackageManager.GET_SIGNATURES;
                        PackageInfo installed = packages.getPackageInfo(packageName, signatureFlag);
                        PackageInfo update = packages.getPackageArchiveInfo(apk.getPath(), signatureFlag);
                        Signature[] trusted = signers(installed);
                        if (update == null || !packageName.equals(update.packageName)
                                || versionCode(update) != expectedCode.longValue()
                                || versionCode(update) <= versionCode(installed)
                                || trusted == null || trusted.length == 0
                                || !Arrays.equals(trusted, signers(update))) {
                            reply.error("invalidApk", "APK identity, version or signing certificate differs", null);
                            return;
                        }
                        if (Build.VERSION.SDK_INT >= 26 && !packages.canRequestPackageInstalls()) {
                            activity.startActivity(new Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                                    Uri.fromParts("package", packageName, null)));
                            reply.success(false);
                            return;
                        }
                        Uri uri = FileProvider.getUriForFile(activity, packageName + ".updates", apk);
                        Intent install = new Intent(Intent.ACTION_INSTALL_PACKAGE, uri);
                        install.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION);
                        activity.startActivity(install);
                        reply.success(true);
                        return;
                    }
                    default:
                        reply.notImplemented();
                }
            } catch (Exception error) {
                reply.error("updateFailed", error.getMessage(), null);
            }
        });
    }

    private static void cleanStaleDownloads(File cache) {
        File[] downloads = cache.listFiles();
        if (downloads == null) return;
        long cutoff = System.currentTimeMillis() - STALE_AGE_MS;
        for (File download : downloads) {
            if (!download.isDirectory() || download.lastModified() >= cutoff) continue;
            new File(download, "update.apk").delete();
            download.delete();
        }
    }

    private static long versionCode(PackageInfo info) {
        return Build.VERSION.SDK_INT >= 28 ? info.getLongVersionCode() : info.versionCode;
    }

    private static Signature[] signers(PackageInfo info) {
        if (Build.VERSION.SDK_INT < 28) return info.signatures;
        return info.signingInfo == null ? null : info.signingInfo.getApkContentsSigners();
    }

    private AppUpdates() {}
}
