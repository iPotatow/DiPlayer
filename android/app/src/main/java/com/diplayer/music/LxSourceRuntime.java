package com.diplayer.music;

import android.app.Activity;
import android.content.Context;
import android.content.SharedPreferences;
import android.os.Handler;
import android.os.Looper;
import android.util.Base64;
import android.webkit.JavascriptInterface;
import android.webkit.WebResourceRequest;
import android.webkit.WebResourceResponse;
import android.webkit.WebView;
import android.webkit.WebViewClient;

import io.flutter.plugin.common.BinaryMessenger;
import io.flutter.plugin.common.MethodChannel;

import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;

import java.io.ByteArrayInputStream;
import java.io.IOException;
import java.io.InputStream;
import java.net.URI;
import java.nio.ByteBuffer;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

final class LxSourceRuntime {
    private static final int MAX_SCRIPT = 1024 * 1024;
    private static final int MAX_REQUESTS = 8;
    private static final String USER_SCRIPT = "script";
    private static final String USER_URL = "url";
    private static final String PRIMARY_URL = "https://gh-proxy.org/raw.githubusercontent.com/pdone/lx-music-source/2792bff97ef92fbc8239e1a46d782f71a646ed2e/xinglan/latest.js";
    private static final String BACKUP_URL = "https://gh-proxy.org/raw.githubusercontent.com/pdone/lx-music-source/2792bff97ef92fbc8239e1a46d782f71a646ed2e/xinghai/latest.js";
    private final String defaultUrl, defaultDigest, defaultScript, defaultName;
    private static final String ORIGIN = "https://lx-source.invalid/";
    private static final List<String> QUALITIES = Arrays.asList("128k", "320k", "flac");
    private static final String DOCUMENT = "<!doctype html><meta charset=utf-8>"
            + "<meta http-equiv=Content-Security-Policy content=\"default-src 'none'; script-src 'unsafe-eval'\">";

    private final Activity activity;
    private final SharedPreferences prefs;
    private final MethodChannel channel;
    private final Handler main = new Handler(Looper.getMainLooper());
    private final ExecutorService worker = Executors.newFixedThreadPool(4);
    private final Map<Integer, LxSourceHttp> requests = new HashMap<>();
    private WebView view;
    private MethodChannel.Result pending;
    private Runnable timeout;
    private String script;
    private String bootstrap;
    private JSONObject scriptInfo;
    private List<String> qualities;
    private final Map<String, List<String>> platforms = new HashMap<>();
    private String saveKey;
    private String sourceUrl;
    private boolean builtIn;
    private int nextResolveId;
    private int resolveId;
    private boolean closed;

    private final LxSourceRuntime backup;

    LxSourceRuntime(Activity activity, BinaryMessenger messenger) {
        this(activity, messenger, false);
    }

    private LxSourceRuntime(Activity activity, BinaryMessenger messenger, boolean secondary) {
        // Separate script, WebView and pending call. Only create a WebView on first use.
        defaultUrl = secondary ? BACKUP_URL : PRIMARY_URL;
        defaultDigest = secondary ? "MjVL2cU54VyWzzw7vv+GLqRGsXCX60BzDtChSz9ADO4=" : "0YY0bOyPgT3ER768xNWimlrUH2LJAQLtsZbWfMhw6vI=";
        defaultName = secondary ? "星海" : "星澜";
        defaultScript = "lx.default." + defaultDigest;
        backup = secondary ? null : new LxSourceRuntime(activity, messenger, true);
        String slot = secondary ? "lx-source-backup" : "lx-source";
        this.activity = activity;
        prefs = activity.getSharedPreferences(slot, Context.MODE_PRIVATE);
        channel = new MethodChannel(messenger, "diplayer/" + slot);
        channel.setMethodCallHandler((call, result) -> {
            if (pending != null) {
                result.error("lx_busy", "洛雪音源正在处理，请稍后重试。", null);
                return;
            }
            switch (call.method) {
                case "setLxPlatform":
                    prefs.edit().putString("platform", call.argument("platform")).apply();
                    result.success(null);
                    return;
                case "checkScript": {
                    final String address = sourceUrl;
                    final String loaded = script;
                    if (qualities == null || loaded == null || !validSourceUrl(address)) {
                        result.success("未加载");
                        return;
                    }
                    worker.execute(() -> {
                        long begin = System.nanoTime();
                        try {
                            byte[] remote = fetchScript(address);
                            boolean same = MessageDigest.isEqual(remote, loaded.getBytes(StandardCharsets.UTF_8));
                            long ms = (System.nanoTime() - begin) / 1_000_000L;
                            main.post(() -> result.success((same ? "内容一致" : "远端已变更") + " · " + ms + " ms"));
                        } catch (Exception error) {
                            main.post(() -> result.success("链接不可用"));
                        }
                    });
                    break;
                }
                case "preferBackup":
                    if (!secondary || prefs.getBoolean("disabled", false)) {
                        result.error("lx_source", "请先保存备用音源。", null);
                        return;
                    }
                    prefs.edit().putBoolean("preferred", Boolean.TRUE.equals(call.argument("enabled"))).apply();
                    result.success(null);
                    break;
                case "clearBackup":
                    if (!secondary) {
                        result.notImplemented();
                        return;
                    }
                    destroyView();
                    prefs.edit().remove(USER_SCRIPT).remove(USER_URL).remove("preferred").putBoolean("disabled", true).apply();
                    script = null;
                    sourceUrl = null;
                    result.success(null);
                    break;
                case "source":
                    if (qualities != null) result.success(sourceInfo());
                    else {
                        String saved = prefs.getString(USER_SCRIPT, null);
                        if (saved == null && secondary && (prefs.getBoolean("disabled", false) || BACKUP_URL.equals(activity.getSharedPreferences("lx-source", Context.MODE_PRIVATE).getString(USER_URL, null)))) result.success(null);
                        else if (saved == null) loadDefault(result);
                        else start(saved, null, prefs.getString(USER_URL, null), false, result);
                    }
                    break;
                case "setSourceUrl":
                    String url = call.argument("url");
                    if (!validSourceUrl(url)) {
                        result.error("lx_source", "请输入有效的 HTTPS 音源链接。", null);
                    } else {
                        SharedPreferences other = activity.getSharedPreferences(
                                secondary ? "lx-source" : "lx-source-backup", Context.MODE_PRIVATE);
                        if (url.equals(other.getString(USER_URL, secondary ? PRIMARY_URL : (other.getBoolean("disabled", false) ? null : BACKUP_URL)))) {
                            result.error("lx_source", "主源与备用源不能相同。", null);
                            return;
                        }
                        loadRemote(url, false, result);
                    }
                    break;
                case "resolve":
                    String quality = call.argument("quality");
                    if (qualities == null || !qualities.contains(quality)) {
                        result.error("lx_source", "请填写支持所选音质的洛雪音源链接。", null);
                        return;
                    }
                    try {
                        Map<String, Object> music = call.argument("musicInfo");
                        JSONObject info = new JSONObject().put("type", quality)
                                .put("musicInfo", new JSONObject(music));
                        resolveId = ++nextResolveId;
                        pending = result;
                        scheduleTimeout("洛雪音源请求超时。", 65_000);
                        evaluate("window.__lxResolve(" + resolveId + "," + info + ")");
                    } catch (RuntimeException | JSONException error) {
                        if (pending != null) fail("无法读取洛雪曲目信息。");
                        else result.error("lx_source", "无法读取洛雪曲目信息。", null);
                    }
                    break;
                default:
                    result.notImplemented();
            }
        });
    }

    private void loadDefault(MethodChannel.Result result) {
        String cached = prefs.getString(defaultScript, null);
        if (cached != null) {
            start(cached, null, defaultUrl, true, result);
            return;
        }
        loadRemote(defaultUrl, true, result);
    }

    private void loadRemote(String url, boolean defaultSource, MethodChannel.Result result) {
        pending = result;
        worker.execute(() -> {
            try {
                byte[] bytes = fetchScript(url);
                if (defaultSource && !MessageDigest.isEqual(
                        MessageDigest.getInstance("SHA-256").digest(bytes),
                        Base64.decode(defaultDigest, Base64.NO_WRAP))) {
                    main.post(() -> {
                        if (!closed) fail(defaultName + "音源版本已变更，请更换音源链接或更新 DiPlayer。");
                    });
                    return;
                }
                String loaded = StandardCharsets.UTF_8.newDecoder().decode(ByteBuffer.wrap(bytes)).toString();
                main.post(() -> {
                    if (!closed) start(loaded, defaultSource ? defaultScript : USER_SCRIPT,
                            url, defaultSource, result);
                });
            } catch (Exception error) {
                main.post(() -> {
                    if (!closed) fail("无法加载洛雪音源，请检查链接和网络后重试。");
                });
            }
        });
    }

    private static byte[] fetchScript(String address) throws Exception {
        JSONObject options = new JSONObject().put("timeout", 15_000);
        for (int redirects = 0; redirects <= 5 && validSourceUrl(address); redirects++) {
            JSONObject response = new LxSourceHttp().execute(address, options, MAX_SCRIPT);
            int status = response.optInt("statusCode");
            if (status == 200 && response.optInt("bytes") > 0) {
                return Base64.decode(response.getString("raw"), Base64.NO_WRAP);
            }
            if (status != 301 && status != 302 && status != 303 && status != 307 && status != 308) break;
            String location = response.getJSONObject("headers").optString("location");
            if (location.isEmpty()) break;
            address = URI.create(address).resolve(location).toString();
        }
        throw new IOException("Source unavailable");
    }

    private void start(String source, String preferenceKey, String url, boolean defaultSource,
                       MethodChannel.Result result) {
        destroyView();
        pending = result;
        saveKey = preferenceKey;
        sourceUrl = url;
        builtIn = defaultSource;
        script = source;
        try {
            scriptInfo = new JSONObject();
            for (String field : Arrays.asList("name", "description", "version", "author", "homepage")) {
                Matcher matcher = Pattern.compile("(?m)^\\s*\\*?\\s*@" + field + "[ \\t]+([^\\r\\n]*)").matcher(source);
                scriptInfo.put(field, matcher.find() ? matcher.group(1).trim() : "");
            }
            if (scriptInfo.optString("name").isEmpty()) scriptInfo.put("name", "洛雪自定义音源");
            if (bootstrap == null) {
                try (InputStream input = activity.getAssets().open("lx_source_runtime.js")) {
                    bootstrap = new String(LxSourceHttp.readBounded(input, MAX_SCRIPT), StandardCharsets.UTF_8);
                }
            }
            WebView isolated = new WebView(activity);
            view = isolated;
            isolated.getSettings().setJavaScriptEnabled(true);
            isolated.getSettings().setAllowFileAccess(false);
            isolated.getSettings().setAllowContentAccess(false);
            isolated.getSettings().setBlockNetworkLoads(true);
            isolated.getSettings().setDomStorageEnabled(false);
            isolated.addJavascriptInterface(new SourceBridge(isolated), "LxSourceHost");
            isolated.setWebViewClient(new WebViewClient() {
                private boolean started;

                @Override public boolean shouldOverrideUrlLoading(WebView web, WebResourceRequest request) {
                    return shouldOverrideUrlLoading(web, request.getUrl().toString());
                }

                @Override public boolean shouldOverrideUrlLoading(WebView web, String url) {
                    return started || !(ORIGIN.equals(url) || "about:blank".equals(url));
                }

                @Override public WebResourceResponse shouldInterceptRequest(WebView web, WebResourceRequest request) {
                    return new WebResourceResponse("text/plain", "UTF-8", new ByteArrayInputStream(new byte[0]));
                }

                @Override public void onPageFinished(WebView web, String url) {
                    if (view != isolated || started) return;
                    started = true;
                    evaluate(bootstrap + "\nwindow.__lxStart(" + JSONObject.quote(script) + "," + scriptInfo + ")");
                }
            });
            scheduleTimeout("洛雪音源初始化超时，请检查音源链接和网络。", 65_000);
            isolated.loadDataWithBaseURL(ORIGIN, DOCUMENT, "text/html", "UTF-8", null);
        } catch (Exception error) {
            destroyView();
            fail("无法启动洛雪音源。");
        }
    }

    public final class SourceBridge {
        private final WebView owner;

        SourceBridge(WebView owner) {
            this.owner = owner;
        }

        @JavascriptInterface public void post(String json) {
            if (json == null || json.length() > MAX_SCRIPT) return;
            main.post(() -> {
                if (view != owner || pending == null) return;
                try { receive(new JSONObject(json)); }
                catch (JSONException ignored) {}
            });
        }

        @JavascriptInterface public String utility(String name, String json) {
            if (json == null || json.length() > MAX_SCRIPT) return "{\"error\":\"Input too large\"}";
            try {
                return new JSONObject().put("value", LxSourceCrypto.run(name, new JSONArray(json))).toString();
            } catch (Exception error) {
                return "{\"error\":\"Unsupported or invalid source utility input\"}";
            }
        }
    }

    private void receive(JSONObject event) throws JSONException {
        int id = event.optInt("id");
        switch (event.optString("kind")) {
            case "inited":
                if (qualities != null) return;
                JSONArray offered = event.optJSONArray("qualities");
                List<String> available = new ArrayList<>();
                if (offered != null) {
                    for (int index = 0; index < offered.length(); index++) {
                        String quality = offered.optString(index);
                        if (QUALITIES.contains(quality) && !available.contains(quality)) available.add(quality);
                    }
                }
                if (available.isEmpty()) {
                    destroyView();
                    fail("该洛雪音源未提供可用的下载音质。");
                    return;
                }
                platforms.clear();
                JSONObject sources = event.optJSONObject("platforms");
                for (String code : Arrays.asList("kg", "kw", "tx", "wy")) {
                    JSONArray types = sources == null ? null : sources.optJSONArray(code);
                    if (types == null) continue;
                    List<String> supported = new ArrayList<>();
                    for (int i = 0; i < types.length(); i++) {
                        String type = types.optString(i);
                        if (available.contains(type)) supported.add(type);
                    }
                    if (!supported.isEmpty()) platforms.put(code, supported);
                }
                if (platforms.isEmpty()) {
                    destroyView();
                    fail("音源没有受支持的平台。");
                    return;
                }
                qualities = available;
                if (saveKey != null) {
                    SharedPreferences.Editor editor = prefs.edit().putString(saveKey, script);
                    if (USER_SCRIPT.equals(saveKey)) editor.putString(USER_URL, sourceUrl).remove("disabled");
                    editor.apply();
                    saveKey = null;
                }
                complete(sourceInfo());
                break;
            case "initError":
                if (qualities == null) {
                    destroyView();
                    fail("该洛雪音源脚本初始化失败。");
                }
                break;
            case "resolved":
                if (resolveId == 0 || id != resolveId) return;
                String url = event.optString("url");
                if (validUrl(url)) complete(url);
                else fail("洛雪音源未返回所选音质的下载地址。");
                break;
            case "http":
                request(id, event.optString("url"), event.optJSONObject("options"));
                break;
            case "abort":
                LxSourceHttp request = requests.remove(id);
                if (request != null) request.cancel();
                break;
            default:
                break;
        }
    }

    private void request(int id, String url, JSONObject options) throws JSONException {
        if (!validUrl(url) || requests.size() >= MAX_REQUESTS) {
            evaluate("window.__lxHttpResult(" + new JSONObject().put("id", id).put("error", "Invalid URL or too many requests") + ")");
            return;
        }
        if (requests.containsKey(id)) return;
        LxSourceHttp exchange = new LxSourceHttp();
        requests.put(id, exchange);
        worker.execute(() -> {
            JSONObject reply = new JSONObject();
            try {
                reply.put("id", id).put("response", exchange.execute(url, options == null ? new JSONObject() : options));
            } catch (Exception error) {
                try { reply.put("id", id).put("error", "Source network request failed"); }
                catch (JSONException ignored) {}
            }
            main.post(() -> {
                if (requests.get(id) != exchange) return;
                requests.remove(id);
                evaluate("window.__lxHttpResult(" + reply + ")");
            });
        });
    }

    private static boolean validUrl(String url) {
        if (url.length() > 2048) return false;
        try {
            URI uri = URI.create(url);
            return ("https".equals(uri.getScheme()) || "http".equals(uri.getScheme()))
                    && uri.getHost() != null && uri.getUserInfo() == null;
        } catch (IllegalArgumentException ignored) {
            return false;
        }
    }

    private static boolean validSourceUrl(String url) {
        return url != null && url.startsWith("https://") && validUrl(url);
    }

    private Map<String, Object> sourceInfo() {
        Map<String, Object> info = new HashMap<>();
        info.put("name", builtIn ? defaultName : scriptInfo.optString("name"));
        info.put("qualities", qualities);
        info.put("platforms", new HashMap<>(platforms));
        info.put("lxPlatform", activity.getSharedPreferences("lx-source", Context.MODE_PRIVATE)
                .getString("platform", "kg"));
        SharedPreferences fallback = backup == null ? prefs : backup.prefs;
        info.put("preferBackup", fallback.getBoolean("preferred", false));
        if (sourceUrl != null) info.put("url", sourceUrl);
        return info;
    }

    private void evaluate(String js) {
        if (view != null) view.evaluateJavascript(js, null);
    }

    private void scheduleTimeout(String message, int delay) {
        timeout = () -> {
            if (qualities == null) destroyView();
            fail(message);
        };
        main.postDelayed(timeout, delay);
    }

    private MethodChannel.Result operationFinished() {
        if (timeout != null) main.removeCallbacks(timeout);
        timeout = null;
        for (LxSourceHttp request : requests.values()) request.cancel();
        requests.clear();
        resolveId = 0;
        MethodChannel.Result result = pending;
        pending = null;
        return result;
    }

    private void complete(Object value) {
        MethodChannel.Result result = operationFinished();
        if (result != null) result.success(value);
    }

    private void fail(String message) {
        MethodChannel.Result result = operationFinished();
        if (result != null) result.error("lx_source", message, null);
    }

    private void destroyView() {
        WebView old = view;
        view = null;
        qualities = null;
        if (old != null) {
            old.removeJavascriptInterface("LxSourceHost");
            old.destroy();
        }
    }

    void close() {
        if (backup != null) backup.close();
        closed = true;
        channel.setMethodCallHandler(null);
        fail("洛雪音源已关闭。");
        destroyView();
        worker.shutdownNow();
    }
}
