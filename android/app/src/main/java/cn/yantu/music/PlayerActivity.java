package cn.yantu.music;

import android.content.*;
import android.content.res.AssetFileDescriptor;
import android.database.Cursor;
import android.graphics.*;
import android.media.*;
import android.media.session.MediaSession;
import android.media.session.PlaybackState;
import android.net.Uri;
import android.os.*;
import android.provider.DocumentsContract;
import android.webkit.*;
import org.json.*;
import java.io.*;
import java.nio.ByteBuffer;
import java.nio.charset.CharacterCodingException;
import java.nio.charset.Charset;
import java.nio.charset.StandardCharsets;
import java.util.*;
import java.util.concurrent.*;

import android.view.View;
import android.view.KeyEvent;
import android.view.WindowInsets;
import android.view.WindowManager;
import io.flutter.embedding.android.FlutterActivity;
import io.flutter.embedding.engine.FlutterEngine;
import io.flutter.plugin.common.MethodChannel;

public class PlayerActivity extends FlutterActivity {
    private MethodChannel channel;
    private static final int PICK_LIBRARY = 1, PICK_DOWNLOAD_USB = 2;
    private MethodChannel.Result pendingUsbPicker;
    private String libraryTree = "";
    private WebView resumeWebView;
    private Runnable resumeTimeout;
    private final ExecutorService scanner = Executors.newSingleThreadExecutor();
    private final ExecutorService artwork = Executors.newFixedThreadPool(2);
    private final Handler clock = new Handler(Looper.getMainLooper());
    private final Map<String,Uri> sources = new ConcurrentHashMap<>();
    // Replaced on the UI thread when a complete library scan succeeds.
    private volatile Map<String,Uri> downloadSources = Collections.emptyMap();
    private Map<String,Uri> lyricSources = Collections.emptyMap();
    private static final int MAX_LRC_BYTES = 256 * 1024;
    private android.content.SharedPreferences prefs;
    private AudioManager audio;
    private MediaPlayer player;
    private String current = "";
    private MediaSession mediaSession;
    private boolean mediaSessionUnavailable;
    private String trackTitle, trackArtist;
    private long trackDuration;
    private boolean prepared, wantsPlay;
    private int pendingPosition;
    private volatile int generation;
    private static final String[] FORMATS = {"mp3","m4a","aac","flac","wav","ogg","opus","amr","mp4","wma","aiff"};
    private static final String[] TITLES = {"落日匝道","海岸慢行","晚风来信"};
    private final AudioManager.OnAudioFocusChangeListener focus = change -> {
        if (change < 0) pauseAudio();
    };

    @Override public void onCreate(Bundle state) {
        super.onCreate(state);
        showSystemBars();
        applyRemainingStatusBarInset();
        clock.post(tick);
    }

    @Override public void onWindowFocusChanged(boolean hasFocus) {
        super.onWindowFocusChanged(hasFocus);
        if (hasFocus) showSystemBars();
    }

    private void showSystemBars() {
        getWindow().clearFlags(WindowManager.LayoutParams.FLAG_FULLSCREEN);
        getWindow().getDecorView().setSystemUiVisibility(View.SYSTEM_UI_FLAG_VISIBLE);
    }

    private void applyRemainingStatusBarInset() {
        View content = findViewById(FLUTTER_VIEW_ID);
        if (content == null) return;
        content.setOnApplyWindowInsetsListener((view, insets) -> {
            if (!view.isLaidOut()) return view.onApplyWindowInsets(insets);
            Rect visible = new Rect();
            int[] location = new int[2];
            view.getWindowVisibleDisplayFrame(visible);
            view.getLocationOnScreen(location);
            if (visible.isEmpty()) return view.onApplyWindowInsets(insets);

            // A fitted car window may already begin below the status bar.
            int overlap = Math.max(0, visible.top - location[1]);
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                int type = WindowInsets.Type.statusBars();
                Insets status = insets.getInsets(type);
                if (overlap < status.top) {
                    insets = new WindowInsets.Builder(insets)
                            .setInsets(type, Insets.of(status.left, overlap, status.right, status.bottom))
                            .build();
                }
            } else if (overlap < insets.getSystemWindowInsetTop()) {
                insets = insets.replaceSystemWindowInsets(insets.getSystemWindowInsetLeft(),
                        overlap, insets.getSystemWindowInsetRight(), insets.getSystemWindowInsetBottom());
            }
            return view.onApplyWindowInsets(insets);
        });
        content.addOnLayoutChangeListener((view, left, top, right, bottom,
                oldLeft, oldTop, oldRight, oldBottom) -> {
            if (top != oldTop || bottom != oldBottom) view.requestApplyInsets();
        });
        content.requestApplyInsets();
    }

    @Override public void configureFlutterEngine(FlutterEngine engine) {
        super.configureFlutterEngine(engine);
        prefs = getSharedPreferences("player", MODE_PRIVATE);
        KugouSessionStore.register(this, engine.getDartExecutor().getBinaryMessenger());
        installDownloadChannel(engine);
        audio = (AudioManager) getSystemService(AUDIO_SERVICE);
        setVolumeControlStream(AudioManager.STREAM_MUSIC);
        channel = new MethodChannel(engine.getDartExecutor().getBinaryMessenger(), "diplayer/player");
        channel.setMethodCallHandler((call, result) -> {
            switch (call.method) {
                case "ready": restoreResume(result); return;
                case "scan": scan(prefs.getString("tree", "")); break;
                case "demo": scan(""); break;
                case "pick": pickDirectory(); break;
                case "load":
                    trackTitle = call.argument("title");
                    trackArtist = call.argument("artist");
                    Number duration = call.argument("duration");
                    trackDuration = duration == null ? 0 : duration.longValue();
                    open(call.argument("id"), call.argument("position"),
                            Boolean.TRUE.equals(call.argument("play")));
                    updateMediaMetadata();
                    break;
                case "lyrics": requestLyrics(call.argument("id"), call.argument("request")); break;
                case "toggle":
                    if (wantsPlay) pauseAudio();
                    else resumeAudio();
                    break;
                case "seek":
                    pendingPosition = Math.max(0, (Integer) call.arguments);
                    if (prepared) player.seekTo(Math.min(player.getDuration(), pendingPosition));
                    else updateMediaState();
                    break;
                case "cover":
                    String id = call.arguments();
                    artwork.execute(() -> {
                        byte[] bytes = cover(id);
                        runOnUiThread(() -> { if (!isDestroyed()) result.success(bytes); });
                    });
                    return;
                case "save": prefs.edit().putString("resume", call.arguments()).apply(); break;
                default: result.notImplemented(); return;
            }
            result.success(null);
        });
    }

    private void installDownloadChannel(FlutterEngine engine) {
        new MethodChannel(engine.getDartExecutor().getBinaryMessenger(), "diplayer/kugou-download")
                .setMethodCallHandler((call, result) -> {
                    if ("destination".equals(call.method)) {
                        resolveUsbDestination(result);
                        return;
                    }
                    scanner.execute(() -> {
                        try {
                            Object response;
                            switch (call.method) {
                                case "directory":
                                    response = KugouUsbStorage.staging(this).getAbsolutePath();
                                    break;
                                case "registration":
                                    response = KugouRegistration.prepare(this, call.argument("userid"), call.argument("token"));
                                    break;
                                case "decodeRegistration":
                                    response = KugouRegistration.decode(call.argument("key"), call.argument("response"));
                                    break;
                                case "audioDuration":
                                    response = KugouDownloads.audioDuration(this, call.arguments());
                                    break;
                                case "existsOnUsb":
                                    response = KugouUsbStorage.findTrack(getContentResolver(),
                                            Uri.parse(call.argument("destination")), call.argument("hash")) != null;
                                    break;
                                case "writeToUsb":
                                    String tree = call.argument("destination");
                                    String title = call.argument("title");
                                    String artist = call.argument("artist");
                                    String name = artist == null || artist.isEmpty() ? title : artist + " - " + title;
                                    Number duration = call.argument("duration");
                                    Uri document = KugouUsbStorage.save(this, Uri.parse(tree), call.argument("hash"),
                                            name, call.argument("path"));
                                    JSONObject track = KugouUsbStorage.track(document, title, artist, duration.longValue());
                                    runOnUiThread(() -> {
                                        if (isDestroyed()) return;
                                        if (tree.equals(libraryTree)) {
                                            sources.put(track.optString("id"), document);
                                            event("usbTrack", track);
                                        }
                                        result.success(null);
                                    });
                                    return;
                                default:
                                    runOnUiThread(result::notImplemented);
                                    return;
                            }
                            runOnUiThread(() -> { if (!isDestroyed()) result.success(response); });
                        } catch (Exception error) {
                            runOnUiThread(() -> {
                                if (!isDestroyed()) {
                                    boolean usb = "writeToUsb".equals(call.method) || "existsOnUsb".equals(call.method);
                                    result.error(usb ? "usb_write" : "kugou_download",
                                            usb ? "无法写入 U 盘，请检查连接、可用空间和目录权限。" : "无法完成酷狗下载操作。", null);
                                }
                            });
                        }
                    });
                });
    }

    private void resolveUsbDestination(MethodChannel.Result result) {
        String tree = prefs.getString("tree", "");
        String approvedTree = prefs.getString("kugouUsbTree", "");
        scanner.execute(() -> {
            boolean writable = !tree.isEmpty() && tree.equals(approvedTree)
                    && KugouUsbStorage.isWritable(getContentResolver(), Uri.parse(tree));
            runOnUiThread(() -> {
                if (isDestroyed()) return;
                if (writable && tree.equals(prefs.getString("tree", ""))) {
                    result.success(tree);
                } else if (pendingUsbPicker != null) {
                    result.error("usb_picker", "请完成当前的 U 盘目录选择。", null);
                } else {
                    pendingUsbPicker = result;
                    try {
                        Intent picker = directoryIntent(true);
                        if (!tree.isEmpty() && Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                            picker.putExtra(DocumentsContract.EXTRA_INITIAL_URI, Uri.parse(tree));
                        }
                        startActivityForResult(picker, PICK_DOWNLOAD_USB);
                    } catch (ActivityNotFoundException error) {
                        pendingUsbPicker = null;
                        result.error("usb_picker", "车机缺少系统文件选择器。", null);
                    }
                }
            });
        });
    }

    private Intent directoryIntent(boolean writable) {
        Intent picker = new Intent(Intent.ACTION_OPEN_DOCUMENT_TREE)
                .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION | Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION);
        if (writable) picker.putExtra(Intent.EXTRA_LOCAL_ONLY, true).addFlags(Intent.FLAG_GRANT_WRITE_URI_PERMISSION);
        return picker;
    }

    private void restoreResume(MethodChannel.Result result) {
        String saved = prefs.getString("resume", null);
        if (saved != null || prefs.getBoolean("resumeMigrated", false)) {
            result.success(saved);
            return;
        }
        // Version 1.6 stored the resume record under this WebView origin.
        try {
            resumeWebView = new WebView(this);
            resumeWebView.getSettings().setJavaScriptEnabled(true);
            resumeWebView.getSettings().setDomStorageEnabled(true);
            resumeWebView.getSettings().setBlockNetworkLoads(true);
            resumeWebView.setWebViewClient(new WebViewClient() {
                @Override public void onPageFinished(WebView view, String url) {
                    if (view != resumeWebView) return;
                    view.evaluateJavascript("localStorage.getItem('resume')", raw -> {
                        if (view != resumeWebView) return;
                        String migrated = null;
                        try {
                            Object value = new JSONTokener(raw).nextValue();
                            if (value instanceof String) {
                                migrated = new JSONObject((String) value).toString();
                            }
                        } catch (JSONException | NullPointerException ignored) {}
                        prefs.edit().putString("resume", migrated)
                                .putBoolean("resumeMigrated", true).apply();
                        finishResumeMigration();
                        result.success(migrated);
                    });
                }
            });
            resumeTimeout = () -> {
                finishResumeMigration();
                result.success(null);
            };
            clock.postDelayed(resumeTimeout, 3500);
            resumeWebView.loadDataWithBaseURL("https://yantu.local/index.html",
                    "<!doctype html><title>DiPlayer</title>", "text/html", "UTF-8", null);
        } catch (RuntimeException error) {
            finishResumeMigration();
            result.success(null);
        }
    }

    private void finishResumeMigration() {
        if (resumeTimeout != null) clock.removeCallbacks(resumeTimeout);
        if (resumeWebView != null) {
            WebView view = resumeWebView;
            resumeWebView = null;
            view.destroy();
        }
    }

    private byte[] cover(String id) {
        try {
            if (id.matches("demo[0-2]")) {
                String[] assets = {"sunset.jpg", "coast.jpg", "wind.jpg"};
                try (InputStream input = getAssets().open(assets[id.charAt(4) - '0']);
                     ByteArrayOutputStream output = new ByteArrayOutputStream()) {
                    byte[] buffer = new byte[8192];
                    int count;
                    while ((count = input.read(buffer)) != -1) output.write(buffer, 0, count);
                    return output.toByteArray();
                }
            }
        } catch (IOException error) {
            return null;
        }
        Uri uri = sources.get(id);
        if (uri == null) uri = downloadSources.get(id);
        if (uri == null) return null;
        MediaMetadataRetriever metadata = new MediaMetadataRetriever();
        try {
            metadata.setDataSource(this, uri);
            byte[] bytes = metadata.getEmbeddedPicture();
            if (bytes != null) {
                BitmapFactory.Options options = new BitmapFactory.Options();
                options.inJustDecodeBounds = true;
                BitmapFactory.decodeByteArray(bytes, 0, bytes.length, options);
                options.inSampleSize = 1;
                while (Math.max(options.outWidth, options.outHeight) / options.inSampleSize > 1000) {
                    options.inSampleSize *= 2;
                }
                options.inJustDecodeBounds = false;
                Bitmap bitmap = BitmapFactory.decodeByteArray(bytes, 0, bytes.length, options);
                if (bitmap != null) {
                    ByteArrayOutputStream output = new ByteArrayOutputStream();
                    bitmap.compress(Bitmap.CompressFormat.JPEG, 85, output);
                    bitmap.recycle();
                    return output.toByteArray();
                }
            }
        } catch (Exception ignored) {
        } finally {
            try { metadata.release(); } catch (Exception ignored) {}
        }
        return null;
    }

    private void event(String type, Object value) {
        runOnUiThread(() -> {
            if (!isDestroyed() && channel != null) {
                channel.invokeMethod("event", Arrays.asList(type,
                        value instanceof JSONObject || value instanceof JSONArray ? value.toString() : value));
            }
        });
    }
    private String value(String s,String fallback) { return s == null || s.trim().isEmpty() ? fallback : s; }
    private void scan(String source) {
        int ticket = ++generation;
        event("loading",true);
        scanner.execute(() -> {
            JSONArray list = new JSONArray();
            Map<String,Uri> found = new HashMap<>();
            Map<String,Uri> foundLyrics = new HashMap<>();
            Map<String,Uri> foundDownloads = new HashMap<>();
            JSONArray downloads = KugouDownloads.read(this, foundDownloads);
            try {
                String label = "示例唱片";
                if (source.isEmpty()) {
                    for (int i = 0; i < TITLES.length; i++) {
                        list.put(new JSONObject().put("id", "demo" + i).put("title", TITLES[i])
                                .put("artist", "DiPlayer 录音室").put("folder", "公路来信")
                                .put("ms", 24000));
                    }
                } else {
                    Uri tree = Uri.parse(source);
                    String root = DocumentsContract.getTreeDocumentId(tree);
                    Uri doc = DocumentsContract.buildDocumentUriUsingTree(tree,root);
                    try (Cursor c=getContentResolver().query(doc,new String[]{"_display_name"},null,null,null)) {
                        label = c!=null && c.moveToFirst() ? value(c.getString(0),"U 盘") : "U 盘";
                    }
                    ArrayDeque<String[]> dirs = new ArrayDeque<>();
                    dirs.add(new String[]{root,""});
                    Set<String> visited = new HashSet<>();
                    while (!dirs.isEmpty() && generation == ticket) {
                        String[] dir = dirs.removeFirst();
                        if (!visited.add(dir[0])) continue;
                        Uri children = DocumentsContract.buildChildDocumentsUriUsingTree(tree,dir[0]);
                        Map<String,Uri> lyricsInDirectory = new HashMap<>();
                        Map<String,String> stemsByTrack = new HashMap<>();
                        JSONArray directoryTracks = new JSONArray();
                        try (Cursor c=getContentResolver().query(children,new String[]{"document_id","_display_name","mime_type"},null,null,null)) {
                            if (c == null) throw new IOException();
                            while (c.moveToNext() && generation == ticket) {
                                String key=c.getString(0), name=value(c.getString(1),"未命名"), mime=value(c.getString(2),"");
                                // AppleDouble sidecars copy the audio suffix but contain only metadata.
                                if (name.startsWith("._")) continue;
                                if (DocumentsContract.Document.MIME_TYPE_DIR.equals(mime)) {
                                    dirs.add(new String[]{key,dir[1].isEmpty()?name:dir[1]+"/"+name});
                                    continue;
                                }
                                int dot=name.lastIndexOf('.');
                                String extension = dot < 0 ? "" : name.substring(dot + 1).toLowerCase(Locale.ROOT);
                                String stem = (dot > 0 ? name.substring(0, dot) : name).toLowerCase(Locale.ROOT);
                                Uri uri = DocumentsContract.buildDocumentUriUsingTree(tree, key);
                                if ("lrc".equals(extension)) {
                                    if (!lyricsInDirectory.containsKey(stem)) lyricsInDirectory.put(stem, uri);
                                    continue;
                                }
                                if (!mime.startsWith("audio/") && !Arrays.asList(FORMATS).contains(extension)) continue;
                                String id=UUID.nameUUIDFromBytes(uri.toString().getBytes("UTF-8")).toString();
                                String title=dot>0?name.substring(0,dot):name, artist="未知歌手";
                                if (KugouUsbStorage.FOLDER.equals(dir[1])) {
                                    title = title.replaceFirst(" \\[[a-f0-9]{32}\\]$", "");
                                    int separator = title.indexOf(" - ");
                                    if (separator > 0) {
                                        artist = title.substring(0, separator);
                                        title = title.substring(separator + 3);
                                    }
                                }
                                long duration=0;
                                MediaMetadataRetriever m=new MediaMetadataRetriever();
                                try {
                                    m.setDataSource(this,uri);
                                    title=value(m.extractMetadata(7),title);
                                    artist=value(m.extractMetadata(2),artist);
                                    duration=Long.parseLong(value(m.extractMetadata(9),"0"));
                                } catch(Exception ignored) {} finally { try {m.release();} catch(Exception ignored) {} }
                                found.put(id,uri);
                                stemsByTrack.put(id, stem);
                                directoryTracks.put(new JSONObject().put("id", id).put("title", title)
                                        .put("artist", artist).put("folder", value(dir[1], label))
                                        .put("ms", duration));
                            }
                        }
                        for (int i = 0; i < directoryTracks.length(); i++) {
                            JSONObject track = directoryTracks.getJSONObject(i);
                            String id = track.getString("id");
                            Uri lyric = lyricsInDirectory.get(stemsByTrack.get(id));
                            if (lyric != null) {
                                foundLyrics.put(id, lyric);
                                track.put("lyrics", true);
                            }
                            list.put(track);
                        }
                    }
                }
                JSONObject data=new JSONObject().put("label",label).put("tracks",list).put("downloads",downloads).put("demo",source.isEmpty());
                runOnUiThread(() -> {
                    if (ticket!=generation || isDestroyed()) return;
                    releasePlayer();
                    current = "";
                    if (mediaSession != null) mediaSession.setActive(false);
                    updateMediaMetadata();
                    updateMediaState();
                    sources.clear(); sources.putAll(found);
                    lyricSources = foundLyrics;
                    downloadSources = foundDownloads;
                    libraryTree = source;
                    prefs.edit().putString("tree",source).apply();
                    event("library",data);
                });
            } catch (Exception error) {
                runOnUiThread(() -> {
                    if (ticket != generation || isDestroyed()) return;
                    downloadSources = foundDownloads;
                    event("downloads", downloads);
                    event("scanError", "请检查 U 盘连接，然后重新选择音乐目录。");
                });
            }
        });
    }
    private String readLyrics(Uri uri) throws IOException {
        try (InputStream input = getContentResolver().openInputStream(uri);
             ByteArrayOutputStream output = new ByteArrayOutputStream()) {
            if (input == null) return "";
            byte[] buffer = new byte[4096];
            int count;
            while ((count = input.read(buffer)) != -1) {
                if (output.size() + count > MAX_LRC_BYTES) return "";
                output.write(buffer, 0, count);
            }
            byte[] bytes = output.toByteArray();
            if (bytes.length >= 2 &&
                    ((bytes[0] == (byte) 0xff && bytes[1] == (byte) 0xfe) ||
                     (bytes[0] == (byte) 0xfe && bytes[1] == (byte) 0xff))) {
                return new String(bytes, StandardCharsets.UTF_16);
            }
            try {
                return StandardCharsets.UTF_8.newDecoder().decode(ByteBuffer.wrap(bytes)).toString();
            } catch (CharacterCodingException error) {
                return new String(bytes, Charset.forName("GB18030"));
            }
        }
    }

    private void pickDirectory() {
        try {
            startActivityForResult(directoryIntent(false), PICK_LIBRARY);
        } catch (ActivityNotFoundException error) {
            event("failure", "车机缺少系统文件选择器。");
        }
    }

    private void requestLyrics(String id, int request) {
        Uri uri = lyricSources.get(id);
        if (uri == null) return;
        int ticket = generation;
        scanner.execute(() -> {
            if (ticket != generation) return;
            try {
                String text = readLyrics(uri);
                if (ticket == generation) event("lyrics", new JSONObject()
                        .put("id", id).put("request", request).put("text", text));
            } catch (IOException | SecurityException | JSONException ignored) {}
        });
    }
    @Override protected void onActivityResult(int request, int result, Intent data) {
        super.onActivityResult(request, result, data);
        if (request != PICK_LIBRARY && request != PICK_DOWNLOAD_USB) return;
        Uri tree = result == RESULT_OK && data != null ? data.getData() : null;
        if (tree != null) {
            int flags = data.getFlags() & (Intent.FLAG_GRANT_READ_URI_PERMISSION | Intent.FLAG_GRANT_WRITE_URI_PERMISSION);
            try {
                getContentResolver().takePersistableUriPermission(tree, flags);
            } catch (SecurityException ignored) {}
        }
        if (request == PICK_LIBRARY) {
            if (tree != null) scan(tree.toString());
            return;
        }
        MethodChannel.Result picker = pendingUsbPicker;
        pendingUsbPicker = null;
        if (picker == null) return;
        if (tree == null) {
            picker.success(null);
            return;
        }
        scanner.execute(() -> {
            boolean writable = KugouUsbStorage.isWritable(getContentResolver(), tree);
            runOnUiThread(() -> {
                if (isDestroyed()) return;
                if (!writable) {
                    picker.error("usb_write", "所选目录无法写入，请选择 U 盘上的可写文件夹。", null);
                    return;
                }
                String destination = tree.toString();
                prefs.edit().putString("kugouUsbTree", destination).apply();
                if (!destination.equals(libraryTree)) scan(destination);
                picker.success(destination);
            });
        });
    }
    private void open(String id,int position,boolean play) {
        releasePlayer(); current=id; wantsPlay=play; pendingPosition=position;
        updateMediaState();
        // Restoring a paused track needs no decoder or output device yet.
        if (!play) return;
        try {
            MediaPlayer p=new MediaPlayer(); player=p;
            if(id.matches("demo[0-2]")) {
                try(AssetFileDescriptor fd=getAssets().openFd(id+".wav")) {p.setDataSource(fd.getFileDescriptor(),fd.getStartOffset(),fd.getLength());}
            } else {
                Uri uri = sources.get(id);
                if (uri == null) uri = downloadSources.get(id);
                if (uri == null) throw new IOException();
                p.setDataSource(this, uri);
            }
            p.setOnPreparedListener(mp -> {
                if (mp != player) return;
                prepared = true;
                if (pendingPosition > 0) mp.seekTo(Math.min(pendingPosition, mp.getDuration()));
                updateMediaMetadata();
                if (wantsPlay) startAudio();
                else updateMediaState();
            });
            p.setOnSeekCompleteListener(mp -> {
                if (mp == player && prepared) {
                    updateMediaState();
                    reportTime();
                }
            });
            p.setOnCompletionListener(mp -> {
                if (mp != player) return;
                wantsPlay = false;
                updateMediaState();
                event("ended", current);
            });
            p.setOnErrorListener((mp,w,e)->{if(mp==player)playError();return true;});
            p.prepareAsync();
        } catch(Exception e){playError();}
    }
    private void playError() {
        releasePlayer();
        updateMediaState();
        event("failure","无法播放此文件，请检查 U 盘连接或选择其他曲目。");
    }

    private void resumeAudio() {
        if (current.isEmpty() || wantsPlay) return;
        if (player == null) {
            open(current, pendingPosition, true);
            return;
        }
        wantsPlay = true;
        if (prepared) startAudio();
        else updateMediaState();
    }

    private void startAudio() {
        if (audio.requestAudioFocus(focus, AudioManager.STREAM_MUSIC,
                AudioManager.AUDIOFOCUS_GAIN) == AudioManager.AUDIOFOCUS_REQUEST_GRANTED) {
            player.start();
            activateMediaSession();
            updateMediaState();
            reportTime();
        } else {
            wantsPlay = false;
            updateMediaState();
            event("failure", "暂时无法取得音频焦点。");
        }
    }

    private void pauseAudio() {
        wantsPlay = false;
        if (prepared && player != null && player.isPlaying()) {
            player.pause();
            reportTime();
        }
        updateMediaState();
    }

    @Override public boolean dispatchKeyEvent(KeyEvent key) {
        return handleMediaKey(key) || super.dispatchKeyEvent(key);
    }

    private boolean handleMediaKey(KeyEvent key) {
        if (key == null || current.isEmpty()) return false;
        Runnable action;
        switch (key.getKeyCode()) {
            case KeyEvent.KEYCODE_MEDIA_PREVIOUS: action = () -> event("mediaStep", -1); break;
            case KeyEvent.KEYCODE_MEDIA_NEXT: action = () -> event("mediaStep", 1); break;
            case KeyEvent.KEYCODE_MEDIA_PLAY: action = this::resumeAudio; break;
            case KeyEvent.KEYCODE_MEDIA_PAUSE: action = this::pauseAudio; break;
            case KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE:
            case KeyEvent.KEYCODE_HEADSETHOOK: action = () -> {
                if (wantsPlay) pauseAudio();
                else resumeAudio();
            }; break;
            case KeyEvent.KEYCODE_MEDIA_FAST_FORWARD: action = () -> event("mediaSeekBy", 10000); break;
            case KeyEvent.KEYCODE_MEDIA_REWIND: action = () -> event("mediaSeekBy", -10000); break;
            default: return false;
        }
        if (key.getAction() == KeyEvent.ACTION_DOWN && key.getRepeatCount() == 0) action.run();
        return true;
    }

    private void activateMediaSession() {
        if (mediaSessionUnavailable) return;
        if (mediaSession == null) {
            MediaSession session = null;
            try {
                session = new MediaSession(this, "DiPlayer");
                if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
                    session.setFlags(MediaSession.FLAG_HANDLES_MEDIA_BUTTONS
                            | MediaSession.FLAG_HANDLES_TRANSPORT_CONTROLS);
                }
                session.setCallback(new MediaSession.Callback() {
                    @Override public boolean onMediaButtonEvent(Intent intent) {
                        return handleMediaKey(intent.getParcelableExtra(Intent.EXTRA_KEY_EVENT))
                                || super.onMediaButtonEvent(intent);
                    }
                    @Override public void onPlay() { resumeAudio(); }
                    @Override public void onPause() { pauseAudio(); }
                    @Override public void onSkipToPrevious() { event("mediaStep", -1); }
                    @Override public void onSkipToNext() { event("mediaStep", 1); }
                    @Override public void onFastForward() { event("mediaSeekBy", 10000); }
                    @Override public void onRewind() { event("mediaSeekBy", -10000); }
                    @Override public void onSeekTo(long position) {
                        event("mediaSeekTo", (int) Math.max(0, Math.min(position, Integer.MAX_VALUE)));
                    }
                }, clock);
                mediaSession = session;
                updateMediaMetadata();
                updateMediaState();
                mediaSession.setActive(true);
            } catch (RuntimeException | LinkageError error) {
                mediaSession = null;
                mediaSessionUnavailable = true;
                if (session != null) {
                    try { session.release(); } catch (RuntimeException | LinkageError ignored) {}
                }
                android.util.Log.w("DiPlayer", "System media session unavailable", error);
            }
        } else if (!mediaSession.isActive()) {
            mediaSession.setActive(true);
        }
    }

    private void updateMediaMetadata() {
        if (mediaSession == null) return;
        if (current.isEmpty()) {
            mediaSession.setMetadata(null);
            return;
        }
        mediaSession.setMetadata(new MediaMetadata.Builder()
                .putString(MediaMetadata.METADATA_KEY_MEDIA_ID, current)
                .putString(MediaMetadata.METADATA_KEY_TITLE, trackTitle)
                .putString(MediaMetadata.METADATA_KEY_ARTIST, trackArtist)
                .putLong(MediaMetadata.METADATA_KEY_DURATION,
                        prepared ? player.getDuration() : trackDuration)
                .build());
    }

    private void updateMediaState() {
        if (mediaSession == null) return;
        boolean playing = prepared && player != null && player.isPlaying();
        int state = current.isEmpty() ? PlaybackState.STATE_NONE
                : playing ? PlaybackState.STATE_PLAYING
                : wantsPlay ? PlaybackState.STATE_BUFFERING : PlaybackState.STATE_PAUSED;
        long position = prepared && player != null ? player.getCurrentPosition() : pendingPosition;
        long actions = current.isEmpty() ? 0
                : PlaybackState.ACTION_PLAY | PlaybackState.ACTION_PAUSE
                | PlaybackState.ACTION_PLAY_PAUSE | PlaybackState.ACTION_SKIP_TO_PREVIOUS
                | PlaybackState.ACTION_SKIP_TO_NEXT | PlaybackState.ACTION_SEEK_TO
                | PlaybackState.ACTION_FAST_FORWARD | PlaybackState.ACTION_REWIND;
        mediaSession.setPlaybackState(new PlaybackState.Builder()
                .setActions(actions)
                .setState(state, position, playing ? 1f : 0f)
                .build());
    }

    private void releasePlayer() {
        prepared = false;
        wantsPlay = false;
        if (player != null) {
            player.release();
            player = null;
        }
        if (audio != null) audio.abandonAudioFocus(focus);
    }

    private void reportTime() {
        if (!prepared || player == null) return;
        try {
            event("time", new JSONObject().put("id", current)
                    .put("ms", player.getCurrentPosition()).put("duration", player.getDuration())
                    .put("playing", player.isPlaying()));
        } catch (IllegalStateException | JSONException ignored) {}
    }

    private final Runnable tick = new Runnable() {
        @Override public void run() {
            reportTime();
            clock.postDelayed(this, 450);
        }
    };

    @Override protected void onDestroy() {
        generation++;
        clock.removeCallbacksAndMessages(null);
        finishResumeMigration();
        scanner.shutdownNow();
        artwork.shutdownNow();
        releasePlayer();
        if (mediaSession != null) mediaSession.release();
        if (channel != null) channel.setMethodCallHandler(null);
        super.onDestroy();
    }
}
