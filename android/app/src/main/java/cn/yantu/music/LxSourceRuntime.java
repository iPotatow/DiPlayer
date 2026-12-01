package cn.yantu.music;

import android.app.Activity;
import android.content.ActivityNotFoundException;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;
import android.net.Uri;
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
    static final int PICK_SCRIPT = 3;
    private static final int MAX_SCRIPT = 1024 * 1024;
    private static final int MAX_REQUESTS = 8;
    private static final String USER_SCRIPT = "script";
    private static final String DEFAULT_URL =
            "https://raw.githubusercontent.com/pdone/lx-music-source/main/helloworld/latest.js";
    // Hello World 260925. Update the digest after reviewing a new upstream script.
    private static final String DEFAULT_SHA256 = "EteiiWR7T0/4uU1LJ9BqVbfKm5vmrInGAsrCBS7O1yM=";
    private static final String DEFAULT_SCRIPT = "helloworld." + DEFAULT_SHA256;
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
    private String saveKey;
    private boolean builtIn;
    private int nextResolveId;
    private int resolveId;
    private boolean closed;

    LxSourceRuntime(Activity activity, BinaryMessenger messenger) {
        this.activity = activity;
        prefs = activity.getSharedPreferences("lx-source", Context.MODE_PRIVATE);
        channel = new MethodChannel(messenger, "diplayer/lx-source");
        channel.setMethodCallHandler((call, result) -> {
            if (pending != null) {
                result.error("lx_busy", "洛雪音源正在处理，请稍后重试。", null);
                return;
            }
            switch (call.method) {
                case "source":
                    if (qualities != null) result.success(sourceInfo());
                    else {
                        String saved = prefs.getString(USER_SCRIPT, null);
                        if (saved == null) loadDefault(result);
                        else start(saved, null, false, result);
                    }
                    break;
                case "import":
                    pending = result;
                    try {
                        Intent picker = new Intent(Intent.ACTION_OPEN_DOCUMENT)
                                .addCategory(Intent.CATEGORY_OPENABLE).setType("*/*")
                                .putExtra(Intent.EXTRA_LOCAL_ONLY, true);
                        activity.startActivityForResult(picker, PICK_SCRIPT);
                    } catch (ActivityNotFoundException error) {
                        fail("车机缺少系统文件选择器。");
                    }
                    break;
                case "resolve":
                    String quality = call.argument("quality");
                    if (qualities == null || !qualities.contains(quality)) {
                        result.error("lx_source", "请导入支持所选音质的洛雪音源。", null);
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

    void pickerResult(int resultCode, Intent data) {
        if (pending == null) return;
        Uri uri = resultCode == Activity.RESULT_OK && data != null ? data.getData() : null;
        if (uri == null) {
            complete(null);
            return;
        }
        worker.execute(() -> {
            try (InputStream input = activity.getContentResolver().openInputStream(uri)) {
                if (input == null) throw new IOException("No script");
                String loaded = StandardCharsets.UTF_8.newDecoder().decode(java.nio.ByteBuffer.wrap(
                        LxSourceHttp.readBounded(input, MAX_SCRIPT))).toString();
                main.post(() -> {
                    if (!closed && pending != null) start(loaded, USER_SCRIPT, false, pending);
                });
            } catch (Exception error) {
                main.post(() -> fail("无法读取音源。请选择 UTF-8 编码的洛雪音源 JS 文件。"));
            }
        });
    }

    private void loadDefault(MethodChannel.Result result) {
        String cached = prefs.getString(DEFAULT_SCRIPT, null);
        if (cached != null) {
            start(cached, null, true, result);
            return;
        }
        pending = result;
        worker.execute(() -> {
            try {
                JSONObject response = new LxSourceHttp().execute(DEFAULT_URL,
                        new JSONObject().put("timeout", 15_000));
                if (response.optInt("statusCode") != 200) {
                    throw new IOException("Default source unavailable");
                }
                byte[] bytes = Base64.decode(response.getString("raw"), Base64.NO_WRAP);
                if (bytes.length == 0 || bytes.length > MAX_SCRIPT || !MessageDigest.isEqual(
                        MessageDigest.getInstance("SHA-256").digest(bytes),
                        Base64.decode(DEFAULT_SHA256, Base64.NO_WRAP))) {
                    main.post(() -> {
                        if (!closed) fail("Hello World 音源版本已变更，请导入音源或更新 DiPlayer。");
                    });
                    return;
                }
                String loaded = new String(bytes, StandardCharsets.UTF_8);
                main.post(() -> {
                    if (!closed) start(loaded, DEFAULT_SCRIPT, true, result);
                });
            } catch (Exception error) {
                main.post(() -> {
                    if (!closed) fail("无法加载默认 Hello World 音源，请检查网络或手动导入音源。");
                });
            }
        });
    }

    private void start(String source, String preferenceKey, boolean defaultSource, MethodChannel.Result result) {
        destroyView();
        pending = result;
        saveKey = preferenceKey;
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
            scheduleTimeout("洛雪音源初始化超时，请检查音源文件和网络。", 65_000);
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
                    fail("该洛雪音源未提供酷狗（kg）的下载音质。");
                    return;
                }
                qualities = available;
                if (saveKey != null) {
                    prefs.edit().putString(saveKey, script).apply();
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

    private Map<String, Object> sourceInfo() {
        Map<String, Object> info = new HashMap<>();
        info.put("name", builtIn ? "Hello World" : scriptInfo.optString("name"));
        info.put("qualities", qualities);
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
        closed = true;
        channel.setMethodCallHandler(null);
        fail("洛雪音源已关闭。");
        destroyView();
        worker.shutdownNow();
    }
}
