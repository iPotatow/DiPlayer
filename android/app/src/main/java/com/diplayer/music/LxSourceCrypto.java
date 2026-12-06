package com.diplayer.music;

import android.util.Base64;
import org.json.JSONArray;

import java.io.ByteArrayInputStream;
import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.security.KeyFactory;
import java.security.MessageDigest;
import java.security.SecureRandom;
import java.security.interfaces.RSAPublicKey;
import java.security.spec.X509EncodedKeySpec;
import java.util.Locale;
import java.util.zip.DeflaterOutputStream;
import java.util.zip.InflaterInputStream;
import javax.crypto.Cipher;
import javax.crypto.spec.IvParameterSpec;
import javax.crypto.spec.SecretKeySpec;

final class LxSourceCrypto {
    static String run(String operation, JSONArray args) throws Exception {
        byte[] value;
        switch (operation) {
            case "md5":
                value = MessageDigest.getInstance("MD5").digest(decode(args.getString(0)));
                break;
            case "random":
                int length = args.getInt(0);
                if (length < 0 || length > 65_536) throw new IOException("Invalid random byte count");
                value = new byte[length];
                new SecureRandom().nextBytes(value);
                break;
            case "aes":
                String mode = args.getString(0).toLowerCase(Locale.ROOT);
                if (!mode.matches("aes-(128|192|256)-(ecb|cbc|ctr|cfb|ofb)")) {
                    throw new IOException("Unsupported AES mode");
                }
                String type = mode.substring(mode.lastIndexOf('-') + 1).toUpperCase(Locale.ROOT);
                String padding = "ECB".equals(type) || "CBC".equals(type) ? "PKCS5Padding" : "NoPadding";
                Cipher aes = Cipher.getInstance("AES/" + type + "/" + padding);
                SecretKeySpec key = new SecretKeySpec(decode(args.getString(2)), "AES");
                if ("ECB".equals(type)) aes.init(Cipher.ENCRYPT_MODE, key);
                else aes.init(Cipher.ENCRYPT_MODE, key, new IvParameterSpec(decode(args.getString(3))));
                value = aes.doFinal(decode(args.getString(1)));
                break;
            case "rsa":
                byte[] raw = decode(args.getString(0));
                String pem = args.getString(1).replace("-----BEGIN PUBLIC KEY-----", "")
                        .replace("-----END PUBLIC KEY-----", "");
                RSAPublicKey rsaKey = (RSAPublicKey) KeyFactory.getInstance("RSA")
                        .generatePublic(new X509EncodedKeySpec(decode(pem)));
                int size = (rsaKey.getModulus().bitLength() + 7) / 8;
                if (raw.length > size || size > 1024) throw new IOException("Invalid RSA input");
                byte[] padded = new byte[size];
                System.arraycopy(raw, 0, padded, size - raw.length, raw.length);
                Cipher rsa = Cipher.getInstance("RSA/ECB/NoPadding");
                rsa.init(Cipher.ENCRYPT_MODE, rsaKey);
                value = rsa.doFinal(padded);
                break;
            case "inflate":
                try (InflaterInputStream input = new InflaterInputStream(
                        new ByteArrayInputStream(decode(args.getString(0))))) {
                    value = LxSourceHttp.readBounded(input, 4 * 1024 * 1024);
                }
                break;
            case "deflate":
                ByteArrayOutputStream bytes = new ByteArrayOutputStream();
                try (DeflaterOutputStream output = new DeflaterOutputStream(bytes)) {
                    output.write(decode(args.getString(0)));
                }
                value = bytes.toByteArray();
                break;
            default:
                throw new IOException("Unsupported source utility");
        }
        return Base64.encodeToString(value, Base64.NO_WRAP);
    }

    private static byte[] decode(String value) {
        return Base64.decode(value, Base64.DEFAULT);
    }
}
