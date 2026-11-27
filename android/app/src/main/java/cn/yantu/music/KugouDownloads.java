package cn.yantu.music;

import android.content.Context;
import android.media.MediaMetadataRetriever;
import android.net.Uri;
import org.json.JSONArray;
import org.json.JSONObject;

import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.FileInputStream;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.util.Arrays;
import java.util.Map;

final class KugouDownloads {
    static File directory(Context context) throws IOException {
        File directory = new File(context.getFilesDir(), "kugou-offline");
        if (!directory.isDirectory() && !directory.mkdirs() && !directory.isDirectory()) {
            throw new IOException("Cannot create offline music directory");
        }
        return directory;
    }

    static long audioDuration(Context context, String path) throws Exception {
        File audio = KugouUsbStorage.stagedAudio(context, path);
        MediaMetadataRetriever metadata = new MediaMetadataRetriever();
        try {
            metadata.setDataSource(audio.getPath());
            if (!"yes".equals(metadata.extractMetadata(MediaMetadataRetriever.METADATA_KEY_HAS_AUDIO))) {
                throw new IOException("File contains no playable audio");
            }
            String duration = metadata.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION);
            return duration == null ? 0 : Long.parseLong(duration);
        } finally {
            metadata.release();
        }
    }

    static JSONArray read(Context context, Map<String, Uri> sources) {
        JSONArray tracks = new JSONArray();
        File[] entries;
        try {
            entries = directory(context).listFiles();
        } catch (IOException error) {
            return tracks;
        }
        if (entries == null) return tracks;
        Arrays.sort(entries);
        for (File entry : entries) {
            if (!entry.getName().matches("[a-f0-9]{32}")) continue;
            File audio = new File(entry, "audio.mp3");
            File record = new File(entry, "track.json");
            if (!audio.isFile() || audio.length() == 0 || !record.isFile()) continue;
            try (FileInputStream input = new FileInputStream(record);
                 ByteArrayOutputStream metadata = new ByteArrayOutputStream()) {
                byte[] buffer = new byte[1024];
                int count;
                while ((count = input.read(buffer)) != -1) {
                    if (metadata.size() + count > 16384) throw new IOException("Invalid offline metadata");
                    metadata.write(buffer, 0, count);
                }
                JSONObject track = new JSONObject(new String(metadata.toByteArray(), StandardCharsets.UTF_8));
                String id = "kugou-" + entry.getName();
                track.put("id", id).put("folder", "酷狗下载");
                tracks.put(track);
                sources.put(id, Uri.fromFile(audio));
            } catch (Exception ignored) {
                // A damaged track must never prevent the rest of the library from loading.
            }
        }
        return tracks;
    }
}
