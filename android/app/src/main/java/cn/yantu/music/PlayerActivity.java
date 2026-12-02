package cn.yantu.music;

import android.content.*;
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
import java.util.concurrent.atomic.AtomicBoolean;

import android.util.DisplayMetrics;
import android.view.View;
import android.view.KeyEvent;
import android.view.WindowInsets;
import android.view.WindowManager;
import io.flutter.embedding.android.FlutterActivity;
import io.flutter.embedding.engine.FlutterEngine;
import io.flutter.plugin.common.MethodChannel;

public class PlayerActivity extends FlutterActivity {
    private MethodChannel channel;
    private static final int PICK_LIBRARY = 1;
    private static final int PICK_DOWNLOAD_USB = 2;
    private static final String DOWNLOAD_TREE = "kugouUsbTree";
    private static final int CAR_DISPLAY_WIDTH = 1920;
    private static final int CAR_DISPLAY_HEIGHT = 1080;
    private static final int CAR_STATUS_BAR = 84;
    private static final int CAR_NAVIGATION_BAR = 96;
    private MethodChannel downloadChannel;
    private LxSourceRuntime lxSource;
    private MethodChannel.Result pendingDownloadPicker;
    private final ExecutorService downloads = Executors.newSingleThreadExecutor();
    private WebView resumeWebView;
    private Runnable resumeTimeout;
    private final ExecutorService scanner = Executors.newSingleThreadExecutor();
    private final ExecutorService storageProbe = Executors.newSingleThreadExecutor();
    private final ExecutorService artwork = Executors.newFixedThreadPool(2);
    private final Handler clock = new Handler(Looper.getMainLooper());
    private volatile Map<String,Uri> sources = Collections.emptyMap();
    // Replaced on the UI thread when a complete library scan succeeds.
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
    private boolean resumeAfterFocus, ducked;
    private int pendingPosition;
    private UsbLibrary library;
    private UsbLibrary.Snapshot snapshot;
    private AtomicBoolean scanCancellation;
    private String scanningSource;
    private boolean storageAvailable = true, probingStorage, receiverRegistered, reconnectAllowed;
    private boolean foreground;
    private final BroadcastReceiver mediaChanges = new BroadcastReceiver() {
        @Override public void onReceive(Context context, Intent intent) {
            reconnectAllowed = true;
            checkStorage(Intent.ACTION_MEDIA_MOUNTED.equals(intent.getAction()));
        }
    };
    private final AudioManager.OnAudioFocusChangeListener focus = this::audioFocusChanged;

    @Override public void onCreate(Bundle state) {
        super.onCreate(state);
        showSystemBars();
        applyRemainingSystemBarInsets();
        clock.post(tick);
        IntentFilter media = new IntentFilter();
        media.addAction(Intent.ACTION_MEDIA_MOUNTED);
        media.addAction(Intent.ACTION_MEDIA_EJECT);
        media.addAction(Intent.ACTION_MEDIA_UNMOUNTED);
        media.addAction(Intent.ACTION_MEDIA_REMOVED);
        media.addAction(Intent.ACTION_MEDIA_BAD_REMOVAL);
        media.addDataScheme("file");
        registerReceiver(mediaChanges, media);
        receiverRegistered = true;
        clock.postDelayed(reconnect, 2500);
    }

    @Override protected void onResume() {
        super.onResume();
        foreground = true;
        reconnectAllowed = true;
        checkStorage(false);
    }

    @Override protected void onPause() {
        foreground = false;
        super.onPause();
    }

    @Override public void onWindowFocusChanged(boolean hasFocus) {
        super.onWindowFocusChanged(hasFocus);
        if (hasFocus) showSystemBars();
    }

    private void showSystemBars() {
        getWindow().clearFlags(WindowManager.LayoutParams.FLAG_FULLSCREEN);
        getWindow().getDecorView().setSystemUiVisibility(View.SYSTEM_UI_FLAG_VISIBLE);
    }

    private void applyRemainingSystemBarInsets() {
        View content = findViewById(FLUTTER_VIEW_ID);
        if (content == null) return;
        content.setOnApplyWindowInsetsListener((view, insets) -> {
            if (!view.isLaidOut()) return view.onApplyWindowInsets(insets);
            int[] location = new int[2];
            view.getLocationOnScreen(location);
            Rect visible = new Rect();
            view.getWindowVisibleDisplayFrame(visible);
            if (visible.isEmpty()) return view.onApplyWindowInsets(insets);

            DisplayMetrics display = new DisplayMetrics();
            getWindowManager().getDefaultDisplay().getRealMetrics(display);
            boolean measuredCarDisplay = display.widthPixels == CAR_DISPLAY_WIDTH
                    && display.heightPixels == CAR_DISPLAY_HEIGHT;
            // DiLink can position the Flutter window inside a bar and still report the full inset.
            // Its measured app area is [84, 984) in physical display coordinates.
            int contentTop = measuredCarDisplay ? CAR_STATUS_BAR : visible.top;
            int contentBottom = CAR_DISPLAY_HEIGHT - CAR_NAVIGATION_BAR;
            int remainingTop = Math.max(0, contentTop - location[1]);
            int remainingBottom = Math.max(0, location[1] + view.getHeight() - contentBottom);
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                int statusType = WindowInsets.Type.statusBars();
                Insets status = insets.getInsets(statusType);
                WindowInsets.Builder builder = new WindowInsets.Builder(insets).setInsets(
                        statusType, Insets.of(status.left,
                                measuredCarDisplay ? remainingTop : Math.min(remainingTop, status.top),
                                status.right, status.bottom));
                if (measuredCarDisplay) {
                    int navigationType = WindowInsets.Type.navigationBars();
                    Insets navigation = insets.getInsets(navigationType);
                    builder.setInsets(navigationType, Insets.of(navigation.left, navigation.top,
                            navigation.right, remainingBottom));
                }
                insets = builder.build();
            } else {
                int reportedTop = insets.getSystemWindowInsetTop();
                int reportedBottom = insets.getSystemWindowInsetBottom();
                // Legacy Flutter receives the keyboard via the same bottom inset as the system bars.
                int bottom = measuredCarDisplay && reportedBottom <= CAR_NAVIGATION_BAR
                        ? remainingBottom : reportedBottom;
                insets = insets.replaceSystemWindowInsets(insets.getSystemWindowInsetLeft(),
                        measuredCarDisplay ? remainingTop : Math.min(remainingTop, reportedTop),
                        insets.getSystemWindowInsetRight(), bottom);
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
        audio = (AudioManager) getSystemService(AUDIO_SERVICE);
        library = new UsbLibrary(this);
        setVolumeControlStream(AudioManager.STREAM_MUSIC);
        KugouSessionStore.register(this, engine.getDartExecutor().getBinaryMessenger());
        installDownloadChannel(engine);
        lxSource = new LxSourceRuntime(this, engine.getDartExecutor().getBinaryMessenger());
        channel = new MethodChannel(engine.getDartExecutor().getBinaryMessenger(), "diplayer/player");
        channel.setMethodCallHandler((call, result) -> {
            switch (call.method) {
                case "ready": restoreResume(result); return;
                case "scan": scan(prefs.getString("tree", "")); break;
                case "cancelScan": cancelScan(true); break;
                case "catalog": result.success(prefs.getString("catalog", null)); return;
                case "saveCatalog": prefs.edit().putString("catalog", call.arguments()).apply(); break;
                case "pick": pickDirectory(); break;
                case "background": moveTaskToBack(true); break;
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
    private void scan(String source) {
        cancelScan(false);
        reconnectAllowed = true;
        AtomicBoolean cancellation = new AtomicBoolean();
        scanCancellation = cancellation;
        scanningSource = source;
        UsbLibrary.Snapshot currentSnapshot = snapshot;
        boolean restoreCached = currentSnapshot == null && !source.isEmpty();
        event("loading", true);
        scanner.execute(() -> {
            UsbLibrary.Snapshot previous = currentSnapshot != null
                    && source.equals(currentSnapshot.source) ? currentSnapshot : library.cached(source);
            try {
                if (restoreCached && previous != null && !cancellation.get()) {
                    boolean reachable = library.isReachable(source);
                    publishLibrary(previous, true, false, reachable, cancellation);
                    if (!reachable) throw new IOException("Music directory is offline");
                }
                UsbLibrary.Snapshot indexed = library.scan(source, previous, cancellation, (label, count) ->
                        runOnUiThread(() -> {
                            if (scanCancellation == cancellation) {
                                event("scanProgress", Arrays.asList(label, count));
                            }
                        }));
                if (!cancellation.get()) {
                    library.save(indexed);
                    boolean sameSource = currentSnapshot != null
                            ? source.equals(currentSnapshot.source) : restoreCached && previous != null;
                    publishLibrary(indexed, false, sameSource, !source.isEmpty(), cancellation);
                }
            } catch (CancellationException ignored) {
                // Cancellation keeps the last complete snapshot.
            } catch (IOException | JSONException | RuntimeException failure) {
                boolean sameSelection = !source.isEmpty() && (currentSnapshot == null
                        ? source.equals(prefs.getString("tree", ""))
                        : source.equals(currentSnapshot.source));
                boolean disconnected = sameSelection && !library.isReachable(source);
                runOnUiThread(() -> {
                    if (scanCancellation != cancellation || isDestroyed()) return;
                    scanCancellation = null;
                    scanningSource = null;
                    if (disconnected) disconnectStorage();
                    else event("scanError", "无法完成扫描，请检查 U 盘后重试。");
                });
            }
        });
    }

    private void publishLibrary(UsbLibrary.Snapshot indexed, boolean cached, boolean sameSource,
                                boolean reachable, AtomicBoolean cancellation) throws JSONException {
        String data = indexed.event(cached, sameSource, reachable).toString();
        runOnUiThread(() -> {
            if (scanCancellation != cancellation || isDestroyed()) return;
            if (!sameSource) {
                releasePlayer();
                current = "";
                if (mediaSession != null) mediaSession.setActive(false);
                updateMediaMetadata();
                updateMediaState();
            }
            snapshot = indexed;
            storageAvailable = reachable;
            sources = indexed.files;
            lyricSources = indexed.lyrics;
            if (!cached) {
                scanCancellation = null;
                scanningSource = null;
                if (!indexed.source.isEmpty()) {
                    prefs.edit().putString("tree", indexed.source).apply();
                }
            }
            event("library", data);
        });
    }

    private void cancelScan(boolean notify) {
        if (scanCancellation == null) return;
        scanCancellation.set(true);
        scanCancellation = null;
        scanningSource = null;
        if (notify) {
            reconnectAllowed = false;
            event("scanCancelled", true);
        }
    }

    private void disconnectStorage() {
        storageAvailable = false;
        reportTime();
        if (prepared && player != null) {
            try { pendingPosition = player.getCurrentPosition(); }
            catch (IllegalStateException ignored) {}
        }
        releasePlayer();
        if (mediaSession != null) mediaSession.setActive(false);
        updateMediaState();
        event("disconnected", "U 盘未连接。重新插入后可以继续播放。");
    }

    private void checkStorage(boolean mounted) {
        if (library == null || probingStorage || isDestroyed()) return;
        String source = snapshot == null ? prefs.getString("tree", "") : snapshot.source;
        if (source.isEmpty()) return;
        probingStorage = true;
        storageProbe.execute(() -> {
            boolean reachable = library.isReachable(source);
            runOnUiThread(() -> {
                probingStorage = false;
                if (isDestroyed()) return;
                String selected = snapshot == null ? prefs.getString("tree", "") : snapshot.source;
                if (!source.equals(selected)) return;
                if (!reachable && storageAvailable && snapshot != null && !mounted) {
                    if (source.equals(scanningSource)) cancelScan(false);
                    disconnectStorage();
                    if (scanCancellation != null) event("loading", true);
                } else if (reachable && !storageAvailable && reconnectAllowed
                        && scanCancellation == null) {
                    scan(source);
                }
            });
        });
    }

    private final Runnable reconnect = new Runnable() {
        @Override public void run() {
            if (foreground && !storageAvailable && reconnectAllowed && scanCancellation == null) {
                checkStorage(false);
            }
            clock.postDelayed(this, 2500);
        }
    };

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

    private void installDownloadChannel(FlutterEngine engine) {
        downloadChannel = new MethodChannel(engine.getDartExecutor().getBinaryMessenger(),
                "diplayer/kugou-download");
        downloadChannel.setMethodCallHandler((call, result) -> {
            if ("refresh".equals(call.method)) {
                String destination = call.arguments();
                String selected = scanningSource != null ? scanningSource : prefs.getString("tree", "");
                if (prefs.getString(DOWNLOAD_TREE, "").equals(destination)
                        && (destination.equals(selected) || selected.isEmpty())) {
                    scan(destination);
                }
                result.success(null);
                return;
            }
            downloads.execute(() -> {
                try {
                    Object response;
                    switch (call.method) {
                        case "destination":
                            resolveDownloadDestination(result);
                            return;
                        case "directory":
                            response = KugouUsbStorage.staging(this).getAbsolutePath();
                            break;
                        case "audioDuration":
                            response = KugouUsbStorage.audioDuration(this, call.argument("path"),
                                    KugouUsbStorage.Quality.fromId(call.argument("quality")));
                            break;
                        case "existsOnUsb":
                            Uri tree = downloadTree(call.argument("destination"));
                            if (!KugouUsbStorage.isWritable(getContentResolver(), tree)) {
                                throw new IOException("Download directory is unavailable");
                            }
                            response = KugouUsbStorage.findTrack(getContentResolver(), tree,
                                    call.argument("hash"), KugouUsbStorage.Quality.fromId(call.argument("quality"))) != null;
                            break;
                        case "writeToUsb":
                            String title = call.argument("title");
                            String artist = call.argument("artist");
                            String name = artist == null || artist.isEmpty() ? title : artist + " - " + title;
                            KugouUsbStorage.save(this, downloadTree(call.argument("destination")),
                                    call.argument("hash"), KugouUsbStorage.Quality.fromId(call.argument("quality")),
                                    name, call.argument("path"), call.argument("cover"),
                                    call.argument("lyrics"));
                            response = null;
                            break;
                        default:
                            runOnUiThread(result::notImplemented);
                            return;
                    }
                    runOnUiThread(() -> result.success(response));
                } catch (Exception error) {
                    boolean usb = "writeToUsb".equals(call.method) || "existsOnUsb".equals(call.method);
                    boolean audio = "audioDuration".equals(call.method);
                    String message = usb ? "无法写入 U 盘，请检查连接、可用空间和目录权限。"
                            : audio ? "音频不完整，或格式、码率与所选音质不符。"
                            : "无法准备酷狗下载，请重试。";
                    String code = usb ? "usb_write" : audio ? "invalid_audio" : "kugou_download";
                    runOnUiThread(() -> result.error(code, message, null));
                }
            });
        });
    }

    private Uri downloadTree(String destination) throws IOException {
        if (destination == null || !destination.equals(prefs.getString(DOWNLOAD_TREE, ""))) {
            throw new IOException("Download directory has not been approved");
        }
        return Uri.parse(destination);
    }

    private void resolveDownloadDestination(MethodChannel.Result result) {
        String destination = prefs.getString(DOWNLOAD_TREE, "");
        boolean writable = !destination.isEmpty()
                && KugouUsbStorage.isWritable(getContentResolver(), Uri.parse(destination));
        runOnUiThread(() -> {
            if (isDestroyed()) return;
            if (writable) {
                result.success(destination);
                return;
            }
            if (pendingDownloadPicker != null) {
                result.error("usb_picker", "请完成当前的 U 盘目录选择。", null);
                return;
            }
            pendingDownloadPicker = result;
            try {
                Intent picker = new Intent(Intent.ACTION_OPEN_DOCUMENT_TREE)
                        .putExtra(Intent.EXTRA_LOCAL_ONLY, true)
                        .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION | Intent.FLAG_GRANT_WRITE_URI_PERMISSION
                                | Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION);
                String libraryTree = prefs.getString("tree", "");
                if (!libraryTree.isEmpty() && Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    picker.putExtra(DocumentsContract.EXTRA_INITIAL_URI, Uri.parse(libraryTree));
                }
                startActivityForResult(picker, PICK_DOWNLOAD_USB);
            } catch (ActivityNotFoundException error) {
                pendingDownloadPicker = null;
                result.error("usb_picker", "车机缺少系统文件选择器。", null);
            }
        });
    }

    private void pickDirectory() {
        try {
            Intent picker = new Intent(Intent.ACTION_OPEN_DOCUMENT_TREE)
                    .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION | Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION);
            startActivityForResult(picker, PICK_LIBRARY);
        } catch (ActivityNotFoundException error) {
            event("failure", "车机缺少系统文件选择器。");
        }
    }

    private void requestLyrics(String id, int request) {
        Uri uri = lyricSources.get(id);
        if (uri == null) return;
        artwork.execute(() -> {
            try {
                String text = readLyrics(uri);
                event("lyrics", new JSONObject()
                        .put("id", id).put("request", request).put("text", text));
            } catch (IOException | SecurityException | JSONException ignored) {}
        });
    }
    @Override protected void onActivityResult(int request, int result, Intent data) {
        super.onActivityResult(request, result, data);
        if (request == LxSourceRuntime.PICK_SCRIPT && lxSource != null) {
            lxSource.pickerResult(result, data);
            return;
        }
        if (request != PICK_LIBRARY && request != PICK_DOWNLOAD_USB) return;
        Uri tree = result == RESULT_OK && data != null ? data.getData() : null;
        if (tree != null) {
            int requested = Intent.FLAG_GRANT_READ_URI_PERMISSION;
            if (request == PICK_DOWNLOAD_USB) requested |= Intent.FLAG_GRANT_WRITE_URI_PERMISSION;
            int flags = data.getFlags() & requested;
            try {
                getContentResolver().takePersistableUriPermission(tree, flags);
            } catch (SecurityException ignored) {}
        }
        if (request == PICK_LIBRARY) {
            if (tree != null) scan(tree.toString());
            return;
        }
        MethodChannel.Result picker = pendingDownloadPicker;
        pendingDownloadPicker = null;
        if (picker == null) return;
        if (tree == null) {
            picker.success(null);
            return;
        }
        downloads.execute(() -> {
            boolean writable = KugouUsbStorage.isWritable(getContentResolver(), tree);
            runOnUiThread(() -> {
                if (isDestroyed()) return;
                if (writable) {
                    prefs.edit().putString(DOWNLOAD_TREE, tree.toString()).apply();
                    picker.success(tree.toString());
                } else {
                    picker.error("usb_write", "所选目录无法写入，请选择 U 盘上的可写文件夹。", null);
                }
            });
        });
    }
    private void open(String id,int position,boolean play) {
        releasePlayer(); current=id; wantsPlay=play; pendingPosition=position;
        updateMediaState();
        // Restoring a paused track needs no decoder or output device yet.
        if (!play) return;
        if (!storageAvailable) {
            wantsPlay = false;
            updateMediaState();
            event("failure", "请重新连接 U 盘后播放。");
            return;
        }
        try {
            MediaPlayer p=new MediaPlayer(); player=p;
            p.setAudioAttributes(new AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_MEDIA)
                    .setContentType(AudioAttributes.CONTENT_TYPE_MUSIC)
                    .build());
            Uri uri = sources.get(id);
            if (uri == null) throw new IOException();
            p.setDataSource(this, uri);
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
        checkStorage(false);
    }

    private void resumeAudio() {
        if (current.isEmpty() || wantsPlay || !storageAvailable) return;
        resumeAfterFocus = false;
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
        resumeAfterFocus = false;
        pauseForFocus();
    }

    private void pauseForFocus() {
        wantsPlay = false;
        if (prepared && player != null && player.isPlaying()) {
            player.pause();
            reportTime();
        }
        updateMediaState();
    }

    private void audioFocusChanged(int change) {
        if (player == null || !prepared) return;
        switch (change) {
            case AudioManager.AUDIOFOCUS_LOSS:
                pauseAudio();
                setDucked(false);
                audio.abandonAudioFocus(focus);
                break;
            case AudioManager.AUDIOFOCUS_LOSS_TRANSIENT:
                if (wantsPlay || player.isPlaying()) resumeAfterFocus = true;
                pauseForFocus();
                break;
            case AudioManager.AUDIOFOCUS_LOSS_TRANSIENT_CAN_DUCK:
                if (player.isPlaying()) setDucked(true);
                break;
            case AudioManager.AUDIOFOCUS_GAIN:
                setDucked(false);
                if (resumeAfterFocus && storageAvailable) {
                    resumeAfterFocus = false;
                    wantsPlay = true;
                    player.start();
                    updateMediaState();
                    reportTime();
                }
                break;
            default:
                break;
        }
    }

    private void setDucked(boolean enabled) {
        if (ducked == enabled) return;
        ducked = enabled;
        float volume = enabled ? 0.25f : 1f;
        if (player != null) player.setVolume(volume, volume);
    }

    @Override public boolean dispatchKeyEvent(KeyEvent key) {
        return handleMediaKey(key) || super.dispatchKeyEvent(key);
    }

    private boolean handleMediaKey(KeyEvent key) {
        if (key == null || current.isEmpty() || !storageAvailable) return false;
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
                    @Override public void onPlayFromSearch(String query, Bundle extras) {
                        if (query == null || query.trim().isEmpty()) resumeAudio();
                        else event("mediaPlaySearch", query);
                    }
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
                | PlaybackState.ACTION_PLAY_FROM_SEARCH
                | PlaybackState.ACTION_FAST_FORWARD | PlaybackState.ACTION_REWIND;
        mediaSession.setPlaybackState(new PlaybackState.Builder()
                .setActions(actions)
                .setState(state, position, playing ? 1f : 0f)
                .build());
    }

    private void releasePlayer() {
        prepared = false;
        wantsPlay = false;
        resumeAfterFocus = false;
        ducked = false;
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
        cancelScan(false);
        if (receiverRegistered) unregisterReceiver(mediaChanges);
        clock.removeCallbacksAndMessages(null);
        finishResumeMigration();
        if (lxSource != null) lxSource.close();
        if (downloadChannel != null) downloadChannel.setMethodCallHandler(null);
        downloads.shutdownNow();
        scanner.shutdownNow();
        storageProbe.shutdownNow();
        artwork.shutdownNow();
        releasePlayer();
        if (mediaSession != null) mediaSession.release();
        if (channel != null) channel.setMethodCallHandler(null);
        super.onDestroy();
    }
}
