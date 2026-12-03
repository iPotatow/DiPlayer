package com.diplayer.music;

import android.content.Context;
import android.content.SharedPreferences;
import android.security.keystore.KeyGenParameterSpec;
import android.security.keystore.KeyProperties;
import android.util.Base64;

import java.nio.charset.StandardCharsets;
import java.security.KeyStore;
import javax.crypto.Cipher;
import javax.crypto.KeyGenerator;
import javax.crypto.SecretKey;
import javax.crypto.spec.GCMParameterSpec;

import io.flutter.plugin.common.BinaryMessenger;
import io.flutter.plugin.common.MethodChannel;

final class KugouSessionStore {
    private static final String ALIAS = "diplayer.kugou.session";
    private static final String RECORD = "session";

    static void register(Context context, BinaryMessenger messenger) {
        SharedPreferences prefs = context.getSharedPreferences("kugou", Context.MODE_PRIVATE);
        new MethodChannel(messenger, "diplayer/kugou-session").setMethodCallHandler((call, result) -> {
            try {
                switch (call.method) {
                    case "read":
                        String record = prefs.getString(RECORD, null);
                        result.success(record == null ? null : decrypt(record));
                        return;
                    case "write":
                        String session = call.arguments();
                        persist(prefs.edit().putString(RECORD, encrypt(session)));
                        break;
                    case "clear":
                        persist(prefs.edit().remove(RECORD));
                        break;
                    default:
                        result.notImplemented();
                        return;
                }
                result.success(null);
            } catch (Exception e) {
                result.error("kugou_session", "无法访问本机登录凭证", null);
            }
        });
    }

    private static void persist(SharedPreferences.Editor editor) {
        if (!editor.commit()) throw new IllegalStateException("Cannot save Kugou session");
    }

    private static SecretKey key(boolean create) throws Exception {
        KeyStore store = KeyStore.getInstance("AndroidKeyStore");
        store.load(null);
        SecretKey existing = (SecretKey) store.getKey(ALIAS, null);
        if (existing != null || !create) return existing;

        KeyGenerator generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore");
        generator.init(new KeyGenParameterSpec.Builder(ALIAS,
                KeyProperties.PURPOSE_ENCRYPT | KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .build());
        return generator.generateKey();
    }

    private static String encrypt(String session) throws Exception {
        Cipher cipher = Cipher.getInstance("AES/GCM/NoPadding");
        cipher.init(Cipher.ENCRYPT_MODE, key(true));
        byte[] encrypted = cipher.doFinal(session.getBytes(StandardCharsets.UTF_8));
        return Base64.encodeToString(cipher.getIV(), Base64.NO_WRAP) + "."
                + Base64.encodeToString(encrypted, Base64.NO_WRAP);
    }

    private static String decrypt(String record) throws Exception {
        String[] parts = record.split("\\.", 2);
        Cipher cipher = Cipher.getInstance("AES/GCM/NoPadding");
        cipher.init(Cipher.DECRYPT_MODE, key(false),
                new GCMParameterSpec(128, Base64.decode(parts[0], Base64.NO_WRAP)));
        return new String(cipher.doFinal(Base64.decode(parts[1], Base64.NO_WRAP)), StandardCharsets.UTF_8);
    }
}
