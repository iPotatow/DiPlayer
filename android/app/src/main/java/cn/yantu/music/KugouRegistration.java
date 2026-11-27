package cn.yantu.music;

import android.content.Context;
import android.content.SharedPreferences;
import android.os.Build;
import android.util.Base64;

import org.json.JSONObject;

import java.nio.charset.StandardCharsets;
import java.security.KeyFactory;
import java.security.MessageDigest;
import java.security.spec.X509EncodedKeySpec;
import java.util.HashMap;
import java.util.Map;
import java.util.UUID;

import javax.crypto.Cipher;
import javax.crypto.spec.IvParameterSpec;
import javax.crypto.spec.SecretKeySpec;

/** Encodes the device registration exchange used by KuGouMusicApi. */
final class KugouRegistration {
    private static final String PUBLIC_KEY =
            "MIGfMA0GCSqGSIb3DQEBAQUAA4GNADCBiQKBgQDECi0Np2UR87scwrvTr72L6oO01rBbb"
            + "BPriSDFPxr3Z5syug0O24QyQO8bg27+0+4kBzTBTBOZ/WWU0WryL1JSXRTXLgFVxtzIY41"
            + "Pe7lPOgsfTCn5kZcvKhYKJesKnnJDNr5/abvTGf+rHG3YRwsCHcQ08/q6ifSioBszvb3QiwIDAQAB";

    static Map<String, String> prepare(Context context, String userId, String token) throws Exception {
        SharedPreferences prefs = context.getSharedPreferences("kugou", Context.MODE_PRIVATE);
        String installId = prefs.getString("installId", null);
        if (installId == null) {
            installId = UUID.randomUUID().toString().replace("-", "");
            prefs.edit().putString("installId", installId).apply();
        }
        JSONObject device = new JSONObject()
                .put("brand", Build.BRAND)
                .put("device", Build.DEVICE)
                .put("manufacturer", Build.MANUFACTURER)
                .put("uuid", installId);
        String key = UUID.randomUUID().toString().substring(0, 6);
        JSONObject account = new JSONObject().put("aes", key).put("uid", userId).put("token", token);
        Cipher rsa = Cipher.getInstance("RSA/ECB/PKCS1Padding");
        rsa.init(Cipher.ENCRYPT_MODE, KeyFactory.getInstance("RSA").generatePublic(
                new X509EncodedKeySpec(Base64.decode(PUBLIC_KEY, Base64.DEFAULT))));
        Map<String, String> result = new HashMap<>();
        result.put("key", key);
        result.put("p", hex(rsa.doFinal(account.toString().getBytes(StandardCharsets.UTF_8))));
        result.put("body", Base64.encodeToString(
                aes(Cipher.ENCRYPT_MODE, key).doFinal(device.toString().getBytes(StandardCharsets.UTF_8)),
                Base64.NO_WRAP));
        return result;
    }

    static String decode(String key, byte[] response) throws Exception {
        String text = new String(response, StandardCharsets.UTF_8);
        if (text.trim().startsWith("{")) {
            JSONObject object = new JSONObject(text);
            Object data = object.opt("data");
            if (!(data instanceof String)) return text;
            return new String(aes(Cipher.DECRYPT_MODE, key).doFinal(
                    Base64.decode((String) data, Base64.DEFAULT)), StandardCharsets.UTF_8);
        }
        try {
            return new String(aes(Cipher.DECRYPT_MODE, key).doFinal(response), StandardCharsets.UTF_8);
        } catch (javax.crypto.BadPaddingException | javax.crypto.IllegalBlockSizeException error) {
            return new String(aes(Cipher.DECRYPT_MODE, key).doFinal(
                    Base64.decode(text, Base64.DEFAULT)), StandardCharsets.UTF_8);
        }
    }

    private static Cipher aes(int mode, String key) throws Exception {
        String digest = hex(MessageDigest.getInstance("MD5").digest(key.getBytes(StandardCharsets.UTF_8)));
        Cipher cipher = Cipher.getInstance("AES/CBC/PKCS5Padding");
        cipher.init(mode, new SecretKeySpec(digest.substring(0, 16).getBytes(StandardCharsets.UTF_8), "AES"),
                new IvParameterSpec(digest.substring(16).getBytes(StandardCharsets.UTF_8)));
        return cipher;
    }

    private static String hex(byte[] bytes) {
        StringBuilder result = new StringBuilder(bytes.length * 2);
        for (byte value : bytes) {
            result.append(Character.forDigit((value & 0xff) >>> 4, 16));
            result.append(Character.forDigit(value & 0xf, 16));
        }
        return result.toString();
    }
}
