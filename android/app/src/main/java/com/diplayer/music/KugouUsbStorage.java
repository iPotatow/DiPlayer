package com.diplayer.music;

import android.content.ContentResolver;
import android.content.Context;
import android.content.UriPermission;
import android.database.Cursor;
import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.media.MediaMetadataRetriever;
import android.net.Uri;
import android.provider.DocumentsContract;
import android.provider.DocumentsContract.Document;

import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.FileInputStream;
import java.io.IOException;
import java.io.OutputStream;
import java.nio.charset.StandardCharsets;
import java.util.Locale;
import java.util.UUID;
import java.util.regex.Pattern;

final class KugouUsbStorage {
    private static final int MAX_LRC_BYTES = 256 * 1024;
    private static final int MAX_COVER_BYTES = 4 * 1024 * 1024;
    private static final Pattern TRACK_SUFFIX = Pattern.compile(" \\[[a-fA-F0-9]{32}(?:-320)?\\]$");

    enum Quality {
        STANDARD("128", "mp3"),
        HIGH("320", "mp3"),
        LOSSLESS("flac", "flac");

        final String id;
        final String extension;

        Quality(String id, String extension) {
            this.id = id;
            this.extension = extension;
        }

        static Quality fromId(String id) throws IOException {
            for (Quality quality : values()) {
                if (quality.id.equals(id)) return quality;
            }
            throw new IOException("Unsupported audio quality");
        }

        String suffix(String hash) throws IOException {
            if (hash == null || !hash.matches("[a-f0-9]{32}")) throw new IOException("Invalid track hash");
            // Keep the original 128 kbps filename compatible with existing downloads.
            return " [" + hash + (this == HIGH ? "-320" : "") + "]." + extension;
        }

        boolean matchesFormat(String mime) {
            return this == LOSSLESS
                    ? "audio/flac".equals(mime) || "audio/x-flac".equals(mime)
                    : "audio/mpeg".equals(mime);
        }
    }

    static String displayName(String stem) {
        return TRACK_SUFFIX.matcher(stem).replaceFirst("");
    }

    static File staging(Context context) throws IOException {
        File directory = new File(context.getCacheDir(), "kugou-transfer");
        if (!directory.isDirectory() && !directory.mkdirs() && !directory.isDirectory()) {
            throw new IOException("Cannot open download staging directory");
        }
        return directory;
    }

    static boolean isWritable(ContentResolver resolver, Uri tree) {
        if (tree == null || !"content".equals(tree.getScheme())) return false;
        try {
            boolean persisted = false;
            for (UriPermission permission : resolver.getPersistedUriPermissions()) {
                if (tree.equals(permission.getUri()) && permission.isReadPermission()
                        && permission.isWritePermission()) {
                    persisted = true;
                    break;
                }
            }
            if (!persisted) return false;
            try (Cursor cursor = resolver.query(root(tree), new String[]{Document.COLUMN_FLAGS},
                    null, null, null)) {
                return cursor != null && cursor.moveToFirst()
                        && (cursor.getInt(0) & Document.FLAG_DIR_SUPPORTS_CREATE) != 0;
            }
        } catch (RuntimeException error) {
            return false;
        }
    }

    static boolean containsTrack(ContentResolver resolver, Uri tree, String playlistName,
                                 String hash, Quality quality) throws IOException {
        String suffix = quality.suffix(hash);
        Uri folder = findFolder(resolver, tree, playlistFolderName(playlistName));
        return folder != null && containsTrackInFolder(resolver, tree, folder, suffix);
    }

    private static boolean containsTrackInFolder(ContentResolver resolver, Uri tree, Uri folder,
                                                 String suffix) throws IOException {
        try (Cursor cursor = resolver.query(children(tree, folder), new String[]{
                Document.COLUMN_DISPLAY_NAME, Document.COLUMN_SIZE, Document.COLUMN_MIME_TYPE},
                null, null, null)) {
            if (cursor == null) throw new IOException("Cannot read USB music folder");
            while (cursor.moveToNext()) {
                String name = cursor.getString(0);
                if (name != null && name.toLowerCase(Locale.ROOT).endsWith(suffix)
                        && cursor.getLong(1) > 0 && !Document.MIME_TYPE_DIR.equals(cursor.getString(2))) {
                    return true;
                }
            }
        }
        return false;
    }

    static void save(Context context, Uri tree, String playlistName, String hash, Quality quality,
                     String name, String path, byte[] cover, String lyrics) throws IOException {
        ContentResolver resolver = context.getContentResolver();
        if (!isWritable(resolver, tree)) throw new IOException("USB write access is unavailable");
        File source = stagedAudio(context, path, quality);
        String folderName = playlistFolderName(playlistName);
        String suffix = quality.suffix(hash);
        Uri folder = findFolder(resolver, tree, folderName);
        if (folder == null) {
            folder = DocumentsContract.createDocument(
                    resolver, root(tree), Document.MIME_TYPE_DIR, folderName);
        } else if (containsTrackInFolder(resolver, tree, folder, suffix)) {
            return;
        }
        if (folder == null) throw new IOException("Cannot create USB music folder");

        File tagged = addCover(source, quality, cover);
        File audio = tagged == null ? source : tagged;
        String audioName = fileName(name, suffix);
        Uri document;
        try {
            document = publish(resolver, folder, audioName, audio.length(), output -> {
                try (FileInputStream input = new FileInputStream(audio)) {
                    byte[] buffer = new byte[64 * 1024];
                    int count;
                    while ((count = input.read(buffer)) != -1) {
                        if (Thread.currentThread().isInterrupted()) {
                            throw new IOException("USB write interrupted");
                        }
                        output.write(buffer, 0, count);
                    }
                }
            });
        } finally {
            if (tagged != null) tagged.delete();
        }
        saveLyrics(resolver, tree, folder, document, lyrics);
    }

    private static File addCover(File audio, Quality quality, byte[] cover) {
        if (cover == null || cover.length == 0 || cover.length > MAX_COVER_BYTES) return null;
        File tagged = new File(audio.getParentFile(), "tagged." + quality.extension);
        boolean complete = false;
        try {
            MediaMetadataRetriever metadata = new MediaMetadataRetriever();
            try {
                metadata.setDataSource(audio.getPath());
                if (metadata.getEmbeddedPicture() != null) return null;
            } finally {
                metadata.release();
            }
            BitmapFactory.Options options = new BitmapFactory.Options();
            options.inJustDecodeBounds = true;
            BitmapFactory.decodeByteArray(cover, 0, cover.length, options);
            if (options.outWidth <= 0 || options.outHeight <= 0
                    || options.outWidth > 16000 || options.outHeight > 16000) return null;
            options.inSampleSize = 1;
            while (Math.max(options.outWidth, options.outHeight) / options.inSampleSize > 1024) {
                options.inSampleSize *= 2;
            }
            options.inJustDecodeBounds = false;
            Bitmap bitmap = BitmapFactory.decodeByteArray(cover, 0, cover.length, options);
            if (bitmap == null) return null;
            try {
                ByteArrayOutputStream jpeg = new ByteArrayOutputStream();
                if (!bitmap.compress(Bitmap.CompressFormat.JPEG, 90, jpeg)) return null;
                AudioCover.write(audio, tagged, quality == Quality.LOSSLESS,
                        jpeg.toByteArray(), bitmap.getWidth(), bitmap.getHeight());
                complete = true;
                return tagged;
            } finally {
                bitmap.recycle();
            }
        } catch (IOException | RuntimeException error) {
            return null;
        } finally {
            if (!complete) tagged.delete();
        }
    }

    private static void saveLyrics(ContentResolver resolver, Uri tree, Uri folder, Uri audio,
                                   String lyrics) {
        if (lyrics == null || lyrics.isEmpty() || lyrics.length() > MAX_LRC_BYTES) return;
        byte[] bytes = lyrics.getBytes(StandardCharsets.UTF_8);
        if (bytes.length > MAX_LRC_BYTES) return;
        try {
            String audioName;
            try (Cursor cursor = resolver.query(audio, new String[]{Document.COLUMN_DISPLAY_NAME},
                    null, null, null)) {
                if (cursor == null || !cursor.moveToFirst()) return;
                audioName = cursor.getString(0);
            }
            if (audioName == null || audioName.lastIndexOf('.') < 1) return;
            String name = audioName.substring(0, audioName.lastIndexOf('.')) + ".lrc";
            try (Cursor cursor = resolver.query(children(tree, folder),
                    new String[]{Document.COLUMN_DISPLAY_NAME}, null, null, null)) {
                if (cursor == null) return;
                while (cursor.moveToNext()) {
                    if (name.equalsIgnoreCase(cursor.getString(0))) return;
                }
            }
            publish(resolver, folder, name, bytes.length, output -> output.write(bytes));
        } catch (IOException | RuntimeException ignored) {
            // The completed audio remains playable if the optional sidecar cannot be written.
        }
    }

    private interface DocumentWriter {
        void write(OutputStream output) throws IOException;
    }

    private static Uri publish(ContentResolver resolver, Uri folder, String name, long size,
                               DocumentWriter writer) throws IOException {
        Uri temporary = DocumentsContract.createDocument(resolver, folder, "application/octet-stream",
                ".diplayer-" + UUID.randomUUID() + ".part");
        if (temporary == null) throw new IOException("Cannot create temporary USB file");
        boolean published = false;
        try {
            try (OutputStream output = resolver.openOutputStream(temporary, "w")) {
                if (output == null) throw new IOException("Cannot open temporary USB file");
                writer.write(output);
            }
            try (Cursor cursor = resolver.query(temporary, new String[]{Document.COLUMN_SIZE},
                    null, null, null)) {
                if (cursor == null || !cursor.moveToFirst() || cursor.isNull(0)
                        || cursor.getLong(0) != size) {
                    throw new IOException("USB write could not be verified");
                }
            }
            Uri document = DocumentsContract.renameDocument(resolver, temporary, name);
            if (document == null) throw new IOException("Cannot name USB music file");
            published = true;
            return document;
        } finally {
            if (!published) {
                try { DocumentsContract.deleteDocument(resolver, temporary); }
                catch (RuntimeException | IOException ignored) {}
            }
        }
    }

    private static File stagedAudio(Context context, String path, Quality quality) throws IOException {
        File audio = new File(path).getCanonicalFile();
        File temporary = audio.getParentFile();
        if (temporary == null || !staging(context).getCanonicalFile().equals(temporary.getParentFile())
                || !temporary.getName().startsWith(".download-")
                || !audio.getName().equals("audio." + quality.extension) || !audio.isFile()) {
            throw new IOException("Invalid staged audio file");
        }
        return audio;
    }

    static long audioDuration(Context context, String path, Quality quality) throws IOException {
        File audio = stagedAudio(context, path, quality);
        MediaMetadataRetriever metadata = new MediaMetadataRetriever();
        try {
            metadata.setDataSource(audio.getPath());
            String mime = metadata.extractMetadata(MediaMetadataRetriever.METADATA_KEY_MIMETYPE);
            String duration = metadata.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION);
            if (!quality.matchesFormat(mime) || duration == null
                    || !"yes".equals(metadata.extractMetadata(MediaMetadataRetriever.METADATA_KEY_HAS_AUDIO))) {
                throw new IOException("Audio format or duration is invalid");
            }
            if (quality == Quality.HIGH) {
                String bitrate = metadata.extractMetadata(MediaMetadataRetriever.METADATA_KEY_BITRATE);
                if (bitrate == null || Integer.parseInt(bitrate) < 300_000) {
                    throw new IOException("MP3 bitrate does not match requested quality");
                }
            }
            return Long.parseLong(duration);
        } finally {
            metadata.release();
        }
    }

    private static String fileName(String name, String suffix) {
        String clean = name.replaceAll("[\\p{Cntrl}<>:\"/\\\\|?*]", " ").trim();
        if (clean.isEmpty() || clean.equals(".") || clean.equals("..")) clean = "未命名";
        // Leave room for the suffix even when the title contains multibyte characters.
        int end = clean.offsetByCodePoints(0, Math.min(45, clean.codePointCount(0, clean.length())));
        return clean.substring(0, end).trim() + suffix;
    }

    private static String playlistFolderName(String name) throws IOException {
        if (name == null || name.trim().isEmpty()) throw new IOException("Missing playlist name");
        String clean = name.replaceAll("[\\p{Cntrl}<>:\"/\\\\|?*]", " ").trim()
                .replaceAll("^\\.+|[. ]+$", "");
        if (clean.equals(name) && clean.getBytes(StandardCharsets.UTF_8).length <= 240) return clean;
        if (clean.isEmpty()) clean = "未命名歌单";
        int end = clean.offsetByCodePoints(0, Math.min(55, clean.codePointCount(0, clean.length())));
        // Keep names distinct when USB filename rules require normalization.
        String suffix = UUID.nameUUIDFromBytes(name.getBytes(StandardCharsets.UTF_8)).toString().substring(0, 8);
        return clean.substring(0, end).trim() + " [" + suffix + "]";
    }

    private static Uri findFolder(ContentResolver resolver, Uri tree, String name) throws IOException {
        Uri caseInsensitiveMatch = null;
        boolean nameTakenByFile = false;
        try (Cursor cursor = resolver.query(children(tree, root(tree)), new String[]{
                Document.COLUMN_DOCUMENT_ID, Document.COLUMN_DISPLAY_NAME, Document.COLUMN_MIME_TYPE},
                null, null, null)) {
            if (cursor == null) throw new IOException("Cannot read selected USB folder");
            while (cursor.moveToNext()) {
                String displayName = cursor.getString(1);
                if (!name.equalsIgnoreCase(displayName)) continue;
                if (!Document.MIME_TYPE_DIR.equals(cursor.getString(2))) {
                    nameTakenByFile = true;
                    continue;
                }
                if (name.equals(displayName)) {
                    return DocumentsContract.buildDocumentUriUsingTree(tree, cursor.getString(0));
                }
                if (caseInsensitiveMatch == null) {
                    caseInsensitiveMatch = DocumentsContract.buildDocumentUriUsingTree(tree, cursor.getString(0));
                }
            }
        }
        if (caseInsensitiveMatch == null && nameTakenByFile) {
            throw new IOException("Playlist folder name is already used by a file");
        }
        return caseInsensitiveMatch;
    }

    private static Uri root(Uri tree) {
        return DocumentsContract.buildDocumentUriUsingTree(tree, DocumentsContract.getTreeDocumentId(tree));
    }

    private static Uri children(Uri tree, Uri parent) {
        return DocumentsContract.buildChildDocumentsUriUsingTree(tree, DocumentsContract.getDocumentId(parent));
    }
}
