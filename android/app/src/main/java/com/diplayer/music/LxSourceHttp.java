package com.diplayer.music;

import android.util.Base64;
import org.json.JSONObject;
import org.json.JSONTokener;

import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.HttpURLConnection;
import java.net.URI;
import java.net.URLEncoder;
import java.nio.charset.StandardCharsets;
import java.util.Iterator;
import java.util.List;
import java.util.Map;
import java.util.UUID;

final class LxSourceHttp {
    private static final int MAX_BODY = 4 * 1024 * 1024;
    private volatile HttpURLConnection connection;
    private volatile boolean cancelled;

    JSONObject execute(String address, JSONObject options) throws Exception {
        return execute(address, options, MAX_BODY);
    }

    JSONObject execute(String address, JSONObject options, int maxBody) throws Exception {
        URI uri = URI.create(address);
        if ((!"https".equals(uri.getScheme()) && !"http".equals(uri.getScheme()))
                || uri.getHost() == null || uri.getUserInfo() != null) {
            throw new IOException("Invalid source URL");
        }
        HttpURLConnection request = (HttpURLConnection) uri.toURL().openConnection();
        connection = request;
        try {
            if (cancelled) throw new IOException("Request cancelled");
            int timeout = Math.max(1, Math.min(options.optInt("timeout", 60_000), 60_000));
            request.setConnectTimeout(Math.min(timeout, 15_000));
            request.setReadTimeout(timeout);
            request.setInstanceFollowRedirects(false);
            String method = options.optString("method", "get").toUpperCase(java.util.Locale.ROOT);
            request.setRequestMethod(method);
            JSONObject headers = options.optJSONObject("headers");
            if (headers != null) {
                for (Iterator<String> keys = headers.keys(); keys.hasNext();) {
                    String name = keys.next();
                    request.setRequestProperty(name, headers.getString(name));
                }
            }
            if (!"GET".equals(method) && !"HEAD".equals(method)) {
                byte[] body = body(request, options);
                if (body != null) {
                    request.setDoOutput(true);
                    request.setFixedLengthStreamingMode(body.length);
                    try (OutputStream output = request.getOutputStream()) {
                        output.write(body);
                    }
                }
            }
            int status = request.getResponseCode();
            byte[] bytes;
            try (InputStream input = status >= 400 ? request.getErrorStream() : request.getInputStream()) {
                bytes = input == null ? new byte[0] : readBounded(input, maxBody);
            }
            JSONObject responseHeaders = new JSONObject();
            for (Map.Entry<String, List<String>> header : request.getHeaderFields().entrySet()) {
                if (header.getKey() != null) {
                    responseHeaders.put(header.getKey().toLowerCase(java.util.Locale.ROOT),
                            android.text.TextUtils.join(", ", header.getValue()));
                }
            }
            String text = new String(bytes, StandardCharsets.UTF_8);
            Object parsed = text;
            try { parsed = new JSONTokener(text).nextValue(); }
            catch (org.json.JSONException ignored) {}
            return new JSONObject().put("statusCode", status)
                    .put("statusMessage", request.getResponseMessage())
                    .put("headers", responseHeaders).put("bytes", bytes.length)
                    .put("raw", Base64.encodeToString(bytes, Base64.NO_WRAP)).put("body", parsed);
        } finally {
            request.disconnect();
        }
    }

    void cancel() {
        cancelled = true;
        HttpURLConnection request = connection;
        if (request != null) request.disconnect();
    }

    private static byte[] body(HttpURLConnection request, JSONObject options) throws Exception {
        Object body = options.opt("body");
        JSONObject form = options.optJSONObject("form");
        JSONObject multipart = options.optJSONObject("formData");
        if (body != null && body != JSONObject.NULL) {
            if (!(body instanceof String) && request.getRequestProperty("Content-Type") == null) {
                request.setRequestProperty("Content-Type", "application/json");
            }
            return body.toString().getBytes(StandardCharsets.UTF_8);
        }
        if (form != null) {
            if (request.getRequestProperty("Content-Type") == null) {
                request.setRequestProperty("Content-Type", "application/x-www-form-urlencoded");
            }
            StringBuilder value = new StringBuilder();
            for (Iterator<String> keys = form.keys(); keys.hasNext();) {
                String key = keys.next();
                if (value.length() > 0) value.append('&');
                value.append(URLEncoder.encode(key, "UTF-8")).append('=')
                        .append(URLEncoder.encode(form.getString(key), "UTF-8"));
            }
            return value.toString().getBytes(StandardCharsets.UTF_8);
        }
        if (multipart == null) return null;
        String boundary = UUID.randomUUID().toString();
        request.setRequestProperty("Content-Type", "multipart/form-data; boundary=" + boundary);
        StringBuilder value = new StringBuilder();
        for (Iterator<String> keys = multipart.keys(); keys.hasNext();) {
            String key = keys.next();
            if (key.indexOf(13) >= 0 || key.indexOf(10) >= 0 || key.indexOf(34) >= 0) {
                throw new IOException("Invalid form field");
            }
            value.append("--").append(boundary).append("\r\nContent-Disposition: form-data; name=\"")
                    .append(key).append("\"\r\n\r\n").append(multipart.getString(key)).append("\r\n");
        }
        return value.append("--").append(boundary).append("--\r\n").toString().getBytes(StandardCharsets.UTF_8);
    }

    static byte[] readBounded(InputStream input, int max) throws IOException {
        ByteArrayOutputStream output = new ByteArrayOutputStream();
        byte[] buffer = new byte[8192];
        int count;
        while ((count = input.read(buffer)) != -1) {
            if (output.size() + count > max) throw new IOException("Source response too large");
            output.write(buffer, 0, count);
        }
        return output.toByteArray();
    }
}
