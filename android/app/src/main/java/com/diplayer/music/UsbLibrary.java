package com.diplayer.music;

import android.content.ContentResolver;
import android.content.Context;
import android.database.Cursor;
import android.media.MediaMetadataRetriever;
import android.net.Uri;
import android.provider.DocumentsContract;
import android.util.AtomicFile;
import android.util.Log;

import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;

import java.io.BufferedReader;
import java.io.BufferedWriter;
import java.io.InputStreamReader;
import java.io.OutputStreamWriter;
import java.io.File;
import java.io.FileOutputStream;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.util.ArrayDeque;
import java.util.Arrays;
import java.util.HashMap;
import java.util.HashSet;
import java.util.Locale;
import java.util.Map;
import java.util.Set;
import java.util.UUID;
import java.util.concurrent.CancellationException;
import java.util.concurrent.atomic.AtomicBoolean;

final class UsbLibrary {
    private static final int INDEX_VERSION = 2;
    private static final Set<String> FORMATS = new HashSet<>(Arrays.asList(
            "mp3", "m4a", "aac", "flac", "wav", "ogg", "opus", "amr", "mp4", "wma", "aiff"));
    private static final String[] CHILD_COLUMNS = {
            DocumentsContract.Document.COLUMN_DOCUMENT_ID,
            DocumentsContract.Document.COLUMN_DISPLAY_NAME,
            DocumentsContract.Document.COLUMN_MIME_TYPE,
            DocumentsContract.Document.COLUMN_LAST_MODIFIED,
            DocumentsContract.Document.COLUMN_SIZE
    };
    private static final String[] TAG_FIELDS = {
            "title", "artist", "album", "albumArtist", "ms", "tagsRead"
    };

    interface Progress {
        void update(String label, int count);
    }

    static final class Snapshot {
        final String source;
        final String label;
        final JSONArray rows;
        final Map<String, Uri> files = new HashMap<>();
        final Map<String, Uri> lyrics = new HashMap<>();

        Snapshot(String source, String label, JSONArray rows) {
            this.source = source;
            this.label = label;
            this.rows = rows;
            for (int i = 0; i < rows.length(); i++) {
                JSONObject row = rows.optJSONObject(i);
                if (row == null || !row.has("id")) continue;
                if (row.has("uri")) files.put(row.optString("id"), Uri.parse(row.optString("uri")));
                if (row.has("lrc")) lyrics.put(row.optString("id"), Uri.parse(row.optString("lrc")));
            }
        }

        JSONArray page(int start, int limit)
                throws JSONException {
            JSONArray tracks = new JSONArray();
            for (int i = start; i < Math.min(start + limit, rows.length()); i++) {
                JSONObject row = rows.optJSONObject(i);
                if (row == null) continue;
                tracks.put(new JSONObject()
                        .put("id", row.getString("id"))
                        .put("title", row.getString("title"))
                        .put("artist", row.getString("artist"))
                        .put("album", row.optString("album"))
                        .put("albumArtist", row.optString("albumArtist"))
                        .put("folder", row.optString("folder"))
                        .put("folderPath", row.opt("folderPath"))
                        .put("file", row.optString("file"))
                        .put("ms", row.optLong("ms"))
                        .put("lyrics", row.has("lrc")));
            }
            return tracks;
        }
    }

    private final Context context;
    private final ContentResolver resolver;
    private final AtomicFile index;

    UsbLibrary(Context context) {
        this.context = context;
        resolver = context.getContentResolver();
        index = new AtomicFile(new File(context.getFilesDir(), "usb-library-v2.jsonl"));
    }

    Snapshot cached(String source) {
        try (BufferedReader reader = new BufferedReader(
                new InputStreamReader(index.openRead(), StandardCharsets.UTF_8))) {
            String header = reader.readLine();
            if (header == null) return null;
            JSONObject data = new JSONObject(header);
            if (data.optInt("version") != INDEX_VERSION || !source.equals(data.optString("source"))) return null;
            JSONArray rows = new JSONArray();
            String line;
            while ((line = reader.readLine()) != null) {
                JSONObject row = new JSONObject(line);
                if (!row.has("id") || !row.has("uri") || !row.has("title") || !row.has("artist")) return null;
                rows.put(row);
            }
            if (rows.length() != data.getInt("count")) return null;
            return new Snapshot(source, data.getString("label"), rows);
        } catch (IOException | JSONException | RuntimeException ignored) {
            return null;
        }
    }

    void save(Snapshot snapshot) {
        if (snapshot.source.isEmpty()) return;
        FileOutputStream stream = null;
        try {
            stream = index.startWrite();
            BufferedWriter writer = new BufferedWriter(new OutputStreamWriter(stream, StandardCharsets.UTF_8));
            writer.write(new JSONObject().put("version", INDEX_VERSION)
                    .put("source", snapshot.source).put("label", snapshot.label)
                    .put("count", snapshot.rows.length()).toString());
            writer.newLine();
            for (int i = 0; i < snapshot.rows.length(); i++) {
                writer.write(snapshot.rows.getJSONObject(i).toString());
                writer.newLine();
            }
            writer.flush();
            index.finishWrite(stream);
        } catch (IOException | JSONException failure) {
            if (stream != null) index.failWrite(stream);
            Log.w("DiPlayer", "Unable to persist music index", failure);
        }
    }

    boolean isReachable(String source) {
        try {
            label(Uri.parse(source));
            return true;
        } catch (IOException | RuntimeException ignored) {
            return false;
        }
    }

    private String label(Uri tree) throws IOException {
        Uri root = DocumentsContract.buildDocumentUriUsingTree(tree,
                DocumentsContract.getTreeDocumentId(tree));
        try (Cursor cursor = resolver.query(root,
                new String[]{DocumentsContract.Document.COLUMN_DISPLAY_NAME}, null, null, null)) {
            if (cursor == null || !cursor.moveToFirst()) throw new IOException("Missing directory");
            return value(cursor.getString(0), "U 盘");
        }
    }

    Snapshot scan(String source, Snapshot previous, AtomicBoolean cancelled, Progress progress)
            throws IOException, JSONException {
        if (source.isEmpty()) return new Snapshot(source, "", new JSONArray());

        Uri tree = Uri.parse(source);
        String label = label(tree);
        checkCancelled(cancelled);
        progress.update(label, 0);
        Map<String, JSONObject> old = new HashMap<>();
        if (previous != null) {
            for (int i = 0; i < previous.rows.length(); i++) {
                JSONObject row = previous.rows.getJSONObject(i);
                old.put(row.getString("id"), row);
            }
        }

        JSONArray tracks = new JSONArray();
        ArrayDeque<String[]> directories = new ArrayDeque<>();
        Set<String> visited = new HashSet<>();
        directories.add(new String[]{DocumentsContract.getTreeDocumentId(tree), ""});
        int count = 0;
        long lastProgress = 0;
        while (!directories.isEmpty()) {
            checkCancelled(cancelled);
            String[] directory = directories.removeFirst();
            if (!visited.add(directory[0])) continue;
            Uri children = DocumentsContract.buildChildDocumentsUriUsingTree(tree, directory[0]);
            Map<String, Uri> sidecars = new HashMap<>();
            Map<String, String> stems = new HashMap<>();
            JSONArray inDirectory = new JSONArray();
            try (Cursor cursor = resolver.query(children, CHILD_COLUMNS, null, null, null)) {
                if (cursor == null) throw new IOException("Cannot enumerate directory");
                while (cursor.moveToNext()) {
                    checkCancelled(cancelled);
                    String key = cursor.getString(0);
                    String name = value(cursor.getString(1), "未命名");
                    String mime = value(cursor.getString(2), "");
                    if (name.startsWith("._")) continue;
                    if (DocumentsContract.Document.MIME_TYPE_DIR.equals(mime)) {
                        directories.add(new String[]{key, directory[1].isEmpty()
                                ? name : directory[1] + "/" + name});
                        continue;
                    }
                    int dot = name.lastIndexOf('.');
                    String extension = dot < 0 ? "" : name.substring(dot + 1).toLowerCase(Locale.ROOT);
                    String title = dot > 0 ? name.substring(0, dot) : name;
                    String stem = title.toLowerCase(Locale.ROOT);
                    Uri uri = DocumentsContract.buildDocumentUriUsingTree(tree, key);
                    if ("lrc".equals(extension)) {
                        if (!sidecars.containsKey(stem)) sidecars.put(stem, uri);
                        continue;
                    }
                    if (!mime.startsWith("audio/") && !FORMATS.contains(extension)) continue;
                    String id = UUID.nameUUIDFromBytes(uri.toString()
                            .getBytes(StandardCharsets.UTF_8)).toString();
                    long modified = cursor.getColumnCount() <= 3 || cursor.isNull(3)
                            ? 0 : cursor.getLong(3);
                    long size = cursor.getColumnCount() <= 4 || cursor.isNull(4)
                            ? -1 : cursor.getLong(4);
                    JSONObject previousRow = old.get(id);
                    boolean unchanged = previousRow != null && modified > 0 && size >= 0
                            && modified == previousRow.optLong("modified")
                            && size == previousRow.optLong("size")
                            && name.equals(previousRow.optString("file"))
                            && previousRow.has("albumArtist")
                            && previousRow.optBoolean("tagsRead");
                    String fallbackArtist = "未知歌手";
                    String fallbackTitle = title;
                    String downloadName = KugouUsbStorage.displayName(title);
                    if (!downloadName.equals(title)) {
                        int separator = downloadName.indexOf(" - ");
                        fallbackTitle = separator < 0 ? downloadName : downloadName.substring(separator + 3);
                        if (separator >= 0) fallbackArtist = downloadName.substring(0, separator);
                    }
                    JSONObject row = unchanged ? new JSONObject(previousRow, TAG_FIELDS)
                            : metadata(uri, fallbackTitle, fallbackArtist);
                    row.put("id", id).put("uri", uri.toString()).put("file", name)
                            .put("folder", value(directory[1], label)).put("folderPath", directory[1])
                            .put("modified", modified).put("size", size);
                    inDirectory.put(row);
                    stems.put(id, stem);
                    count++;
                    long now = android.os.SystemClock.elapsedRealtime();
                    if (now - lastProgress >= 250) {
                        lastProgress = now;
                        progress.update(label, count);
                    }
                }
            }
            for (int i = 0; i < inDirectory.length(); i++) {
                JSONObject row = inDirectory.getJSONObject(i);
                Uri sidecar = sidecars.get(stems.get(row.getString("id")));
                if (sidecar != null) row.put("lrc", sidecar.toString());
                tracks.put(row);
            }
        }
        checkCancelled(cancelled);
        progress.update(label, count);
        return new Snapshot(source, label, tracks);
    }

    private JSONObject metadata(Uri uri, String fallbackTitle, String fallbackArtist) throws JSONException {
        JSONObject row = new JSONObject().put("title", fallbackTitle)
                .put("artist", fallbackArtist).put("ms", 0);
        MediaMetadataRetriever reader = null;
        try {
            reader = new MediaMetadataRetriever();
            reader.setDataSource(context, uri);
            row.put("title", value(reader.extractMetadata(MediaMetadataRetriever.METADATA_KEY_TITLE), fallbackTitle))
                    .put("artist", value(reader.extractMetadata(MediaMetadataRetriever.METADATA_KEY_ARTIST), fallbackArtist))
                    .put("album", value(reader.extractMetadata(MediaMetadataRetriever.METADATA_KEY_ALBUM), ""))
                    .put("albumArtist", value(reader.extractMetadata(MediaMetadataRetriever.METADATA_KEY_ALBUMARTIST), ""))
                    .put("ms", Math.max(0, tagNumber(reader.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION))))
                    .put("tagsRead", true);
        } catch (RuntimeException ignored) {
            // Broken tags still leave a playable file with its filename as the title.
        } finally {
            try { if (reader != null) reader.release(); } catch (Exception ignored) {}
        }
        for (String field : TAG_FIELDS) {
            Object tag = row.opt(field);
            if (tag instanceof String && ((String) tag).length() > 1024) row.put(field, ((String) tag).substring(0, 1024));
        }
        return row;
    }

    private static int tagNumber(String text) {
        if (text == null) return 0;
        int slash = text.indexOf('/');
        try {
            return Math.max(0, Integer.parseInt((slash < 0 ? text : text.substring(0, slash)).trim()));
        } catch (NumberFormatException ignored) {
            return 0;
        }
    }

    private static String value(String text, String fallback) {
        return text == null || text.trim().isEmpty() ? fallback : text.trim();
    }

    private static void checkCancelled(AtomicBoolean cancelled) {
        if (cancelled.get()) throw new CancellationException();
    }
}
