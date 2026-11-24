package cn.yantu.music;

import android.app.*;
import android.content.*;
import android.database.Cursor;
import android.graphics.*;
import android.media.*;
import androidx.media3.common.AudioAttributes;
import androidx.media3.common.C;
import androidx.media3.common.MediaItem;
import androidx.media3.common.PlaybackException;
import androidx.media3.common.Player;
import androidx.media3.exoplayer.ExoPlayer;
import android.net.Uri;
import android.os.*;
import android.provider.DocumentsContract;
import android.util.Base64;
import io.flutter.embedding.android.FlutterActivity;
import io.flutter.embedding.engine.FlutterEngine;
import io.flutter.plugin.common.MethodChannel;
import org.json.*;
import java.io.*;
import java.nio.ByteBuffer;
import java.nio.charset.CharacterCodingException;
import java.nio.charset.Charset;
import java.nio.charset.StandardCharsets;
import java.util.*;
import java.util.concurrent.*;

public class PlayerActivity extends FlutterActivity {
    private MethodChannel channel;
    private final Bridge bridge = new Bridge();
    private final ExecutorService scanner = Executors.newSingleThreadExecutor();
    private final Handler clock = new Handler(Looper.getMainLooper());
    private final Map<String,Uri> sources = new ConcurrentHashMap<>();
    // Replaced on the UI thread when a complete library scan succeeds.
    private Map<String,Uri> lyricSources = Collections.emptyMap();
    private static final int MAX_LRC_BYTES = 256 * 1024;
    private android.content.SharedPreferences prefs;
    private ExoPlayer player;
    private String current = "";
    private boolean prepared;
    private volatile int generation;
    private static final String[] FORMATS = {"mp3","m4a","aac","flac","wav","ogg","opus","amr","mp4","wma","aiff"};
    private static final String[] TITLES = {"落日匝道","海岸慢行","晚风来信"};

    @Override public void onCreate(Bundle state) {
        super.onCreate(state);
        getWindow().getDecorView().setSystemUiVisibility(5894);
        prefs = getSharedPreferences("player", MODE_PRIVATE);
        setVolumeControlStream(AudioManager.STREAM_MUSIC);
        clock.post(tick);
    }

    @Override public void configureFlutterEngine(FlutterEngine engine) {
        super.configureFlutterEngine(engine);
        channel = new MethodChannel(engine.getDartExecutor().getBinaryMessenger(), "cn.yantu.music/player");
        channel.setMethodCallHandler((call, result) -> {
            switch (call.method) {
                case "ready": bridge.ready(); break;
                case "pick": bridge.pick(); break;
                case "demo": bridge.demo(); break;
                case "load": bridge.load(call.argument("id"), call.argument("position"), call.argument("play")); break;
                case "lyrics": bridge.lyrics(call.argument("id"), call.argument("request")); break;
                case "toggle": bridge.toggle(); break;
                case "seek": bridge.seek(call.argument("ms")); break;
                case "cover":
                    String id = call.argument("id");
                    scanner.execute(() -> {
                        byte[] bytes = cover(id);
                        runOnUiThread(() -> { if (!isDestroyed()) result.success(bytes); });
                    });
                    return;
                case "resume": readResume(result); return;
                case "save": prefs.edit().putString("flutterResume", (String) call.arguments).apply(); break;
                default: result.notImplemented(); return;
            }
            result.success(null);
        });
    }

    private void readResume(MethodChannel.Result result) {
        if (prefs.contains("flutterResume")) {
            result.success(prefs.getString("flutterResume", "{}"));
            return;
        }
        // Read the 1.6 installation's origin once on upgrade.
        android.webkit.WebView legacy = new android.webkit.WebView(this);
        legacy.getSettings().setDomStorageEnabled(true);
        legacy.getSettings().setJavaScriptEnabled(true);
        legacy.setWebViewClient(new android.webkit.WebViewClient() {
            @Override public void onPageFinished(android.webkit.WebView view, String url) {
                legacy.evaluateJavascript("localStorage.getItem('resume')", encoded -> {
                    String saved = "{}";
                    try {
                        Object decoded = new JSONTokener(encoded).nextValue();
                        if (decoded instanceof String) saved = new JSONObject((String) decoded).toString();
                    } catch (JSONException ignored) {}
                    prefs.edit().putString("flutterResume", saved).apply();
                    result.success(saved);
                    legacy.destroy();
                });
            }
        });
        legacy.loadDataWithBaseURL("https://yantu.local/index.html", "<html></html>", "text/html", "UTF-8", null);
    }

    private byte[] readAsset(String name) throws IOException {
        try (InputStream input = getAssets().open(name);
             ByteArrayOutputStream output = new ByteArrayOutputStream()) {
            byte[] buffer = new byte[8192];
            int count;
            while ((count = input.read(buffer)) != -1) output.write(buffer, 0, count);
            return output.toByteArray();
        }
    }

    private byte[] cover(String id) {
        MediaMetadataRetriever metadata = new MediaMetadataRetriever();
        try {
            Uri uri = sources.get(id);
            if (uri != null) {
                metadata.setDataSource(this,uri);
                byte[] bytes = metadata.getEmbeddedPicture();
                if (bytes != null) {
                    BitmapFactory.Options opts = new BitmapFactory.Options();
                    opts.inJustDecodeBounds = true;
                    BitmapFactory.decodeByteArray(bytes,0,bytes.length,opts);
                    opts.inSampleSize = 1;
                    while (Math.max(opts.outWidth,opts.outHeight) / opts.inSampleSize > 1400) opts.inSampleSize *= 2;
                    opts.inJustDecodeBounds = false;
                    Bitmap b = BitmapFactory.decodeByteArray(bytes,0,bytes.length,opts);
                    if (b != null) {
                        ByteArrayOutputStream out = new ByteArrayOutputStream();
                        b.compress(Bitmap.CompressFormat.JPEG,85,out);
                        b.recycle();
                        return out.toByteArray();
                    }
                }
            }
        } catch(Exception ignored) {} finally { try { metadata.release(); } catch(Exception ignored) {} }
        return null;
    }
    private void event(String type,Object value) {
        runOnUiThread(() -> {
            if (!isDestroyed()) channel.invokeMethod(type, value instanceof JSONObject ? value.toString() : value);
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
                    String[] arts = {"sunset.jpg","coast.jpg","wind.jpg"};
                    for (int i = 0; i < TITLES.length; i++) {
                        String art = "data:image/jpeg;base64," + Base64.encodeToString(readAsset(arts[i]), Base64.NO_WRAP);
                        list.put(new JSONObject().put("id", "demo" + i).put("title", TITLES[i])
                                .put("artist", "DiPlayer 录音室").put("folder", "公路来信")
                                .put("ms", 24000).put("art", art));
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
                                        .put("ms", duration).put("art", "art/" + id));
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
            } catch(Exception e) { if(ticket==generation) event("scanError","请检查 U 盘连接，然后重新选择音乐目录。"); }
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

    public class Bridge {
        public void ready() { scan(prefs.getString("tree","")); }
        public void demo() { scan(""); }
        public void pick() { runOnUiThread(() -> {
            try {startActivityForResult(new Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION|Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION),1);}
            catch(ActivityNotFoundException e){event("failure","车机缺少系统文件选择器。");}
        }); }
        public void load(String id,int position,boolean play) {runOnUiThread(() -> open(id,position,play));}
        public void lyrics(String id, int request) {
            runOnUiThread(() -> {
                if (isDestroyed()) return;
                Uri uri = lyricSources.get(id);
                if (uri == null) return;
                int ticket = generation;
                scanner.execute(() -> {
                    if (ticket != generation) return;
                    try {
                        String text = readLyrics(uri);
                        if (ticket == generation) event("lyrics", new JSONObject()
                                .put("id", id).put("request", request).put("text", text));
                    } catch (IOException | SecurityException | JSONException ignored) {
                        // The playback page displays the upcoming tracks if lyrics cannot be read.
                    }
                });
            });
        }
        public void toggle() {runOnUiThread(() -> {if(player==null)return; if(player.getPlayWhenReady()) player.pause(); else player.play();});}
        public void seek(int ms) {runOnUiThread(() -> {if(player!=null)player.seekTo(Math.max(0,ms));});}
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
        releasePlayer();
        current = id;
        Uri uri = id.matches("demo[0-2]") ? Uri.parse("asset:///" + id + ".wav") : sources.get(id);
        if (uri == null) {
            playError();
            return;
        }
        try {
            ExoPlayer next = new ExoPlayer.Builder(this).build();
            player = next;
            next.setAudioAttributes(new AudioAttributes.Builder()
                    .setUsage(C.USAGE_MEDIA).setContentType(C.AUDIO_CONTENT_TYPE_MUSIC).build(), true);
            next.setHandleAudioBecomingNoisy(true);
            next.addListener(new Player.Listener() {
                @Override public void onPlaybackStateChanged(int state) {
                    if (player != next) return;
                    if (state == Player.STATE_READY) prepared = true;
                    if (state == Player.STATE_ENDED) event("ended", id);
                }

                @Override public void onPlayerError(PlaybackException error) {
                    if (player == next) playError();
                }
            });
            next.setMediaItem(MediaItem.fromUri(uri), Math.max(0, position));
            next.setPlayWhenReady(play);
            next.prepare();
        } catch (RuntimeException error) {
            playError();
        }
    }

    private void playError() {
        releasePlayer();
        event("failure", "无法播放此文件，请检查 U 盘连接或选择其他曲目。");
    }

    private void releasePlayer() {
        prepared = false;
        ExoPlayer previous = player;
        player = null;
        if (previous != null) previous.release();
    }
    private final Runnable tick=new Runnable(){public void run(){
        if(prepared && player!=null) try {event("time",new JSONObject().put("id",current).put("ms",player.getCurrentPosition()).put("duration",Math.max(0L,player.getDuration())).put("playing",player.isPlaying()));} catch(Exception ignored){}
        clock.postDelayed(this,450);
    }};
    @Override protected void onDestroy(){generation++;clock.removeCallbacksAndMessages(null);scanner.shutdownNow();releasePlayer();super.onDestroy();}
}

