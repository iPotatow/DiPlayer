package cn.yantu.music;

import android.content.*;
import android.content.res.AssetFileDescriptor;
import android.database.Cursor;
import android.graphics.*;
import android.media.*;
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
import android.view.WindowManager;
import io.flutter.embedding.android.FlutterActivity;
import io.flutter.embedding.engine.FlutterEngine;
import io.flutter.plugin.common.MethodChannel;

public class PlayerActivity extends FlutterActivity {
    private MethodChannel channel;
    private WebView resumeWebView;
    private Runnable resumeTimeout;
    private final ExecutorService scanner = Executors.newSingleThreadExecutor();
    private final ExecutorService artwork = Executors.newFixedThreadPool(2);
    private final Handler clock = new Handler(Looper.getMainLooper());
    private final Map<String,Uri> sources = new ConcurrentHashMap<>();
    // Replaced on the UI thread when a complete library scan succeeds.
    private Map<String,Uri> lyricSources = Collections.emptyMap();
    private static final int MAX_LRC_BYTES = 256 * 1024;
    private android.content.SharedPreferences prefs;
    private AudioManager audio;
    private MediaPlayer player;
    private String current = "";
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

    @Override public void configureFlutterEngine(FlutterEngine engine) {
        super.configureFlutterEngine(engine);
        prefs = getSharedPreferences("player", MODE_PRIVATE);
        audio = (AudioManager) getSystemService(AUDIO_SERVICE);
        setVolumeControlStream(AudioManager.STREAM_MUSIC);
        channel = new MethodChannel(engine.getDartExecutor().getBinaryMessenger(), "diplayer/player");
        channel.setMethodCallHandler((call, result) -> {
            switch (call.method) {
                case "ready": restoreResume(result); return;
                case "scan": scan(prefs.getString("tree", "")); break;
                case "demo": scan(""); break;
                case "pick": pickDirectory(); break;
                case "load": open(call.argument("id"), call.argument("position"),
                        Boolean.TRUE.equals(call.argument("play"))); break;
                case "lyrics": requestLyrics(call.argument("id"), call.argument("request")); break;
                case "toggle":
                    if (player != null) {
                        if (wantsPlay) pauseAudio();
                        else { wantsPlay = true; if (prepared) startAudio(); }
                    }
                    break;
                case "seek":
                    pendingPosition = Math.max(0, (Integer) call.arguments);
                    if (prepared) player.seekTo(Math.min(player.getDuration(), pendingPosition));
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
                        value instanceof JSONObject ? value.toString() : value));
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
                JSONObject data=new JSONObject().put("label",label).put("tracks",list).put("demo",source.isEmpty());
                runOnUiThread(() -> {
                    if (ticket!=generation || isDestroyed()) return;
                    releasePlayer();
                    sources.clear(); sources.putAll(found);
                    lyricSources = foundLyrics;
                    prefs.edit().putString("tree",source).apply();
                    event("library",data);
                });
            } catch (Exception error) {
                runOnUiThread(() -> {
                    if (ticket == generation) event("scanError", "请检查 U 盘连接，然后重新选择音乐目录。");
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
            startActivityForResult(new Intent(Intent.ACTION_OPEN_DOCUMENT_TREE)
                    .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION | Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION), 1);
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
    @Override protected void onActivityResult(int req,int result,Intent data) {
        super.onActivityResult(req,result,data);
        if(req==1 && result==RESULT_OK && data!=null && data.getData()!=null) {
            Uri dir=data.getData();
            try {getContentResolver().takePersistableUriPermission(dir,Intent.FLAG_GRANT_READ_URI_PERMISSION);} catch(SecurityException ignored){}
            scan(dir.toString());
        }
    }
    private void open(String id,int position,boolean play) {
        releasePlayer(); current=id; wantsPlay=play; pendingPosition=position;
        MediaPlayer p=new MediaPlayer(); player=p;
        try {
            if(id.matches("demo[0-2]")) {
                try(AssetFileDescriptor fd=getAssets().openFd(id+".wav")) {p.setDataSource(fd.getFileDescriptor(),fd.getStartOffset(),fd.getLength());}
            } else {Uri uri=sources.get(id);if(uri==null)throw new IOException();p.setDataSource(this,uri);}
            p.setOnPreparedListener(mp->{if(mp!=player)return;prepared=true;if(pendingPosition>0)mp.seekTo(Math.min(pendingPosition,mp.getDuration()));if(wantsPlay)startAudio();});
            p.setOnCompletionListener(mp->{if(mp==player)event("ended",current);});
            p.setOnErrorListener((mp,w,e)->{if(mp==player)playError();return true;});
            p.prepareAsync();
        } catch(Exception e){playError();}
    }
    private void playError(){releasePlayer();event("failure","无法播放此文件，请检查 U 盘连接或选择其他曲目。");}
    private void startAudio() {
        if (audio.requestAudioFocus(focus, AudioManager.STREAM_MUSIC,
                AudioManager.AUDIOFOCUS_GAIN) == AudioManager.AUDIOFOCUS_REQUEST_GRANTED) {
            player.start();
            reportTime();
        } else {
            wantsPlay = false;
            event("failure", "暂时无法取得音频焦点。");
        }
    }

    private void pauseAudio() {
        wantsPlay = false;
        if (prepared && player != null && player.isPlaying()) {
            player.pause();
            reportTime();
        }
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
        if (channel != null) channel.setMethodCallHandler(null);
        super.onDestroy();
    }
}
