package cn.yantu.music;

import android.content.ContentResolver;
import android.content.Context;
import android.content.UriPermission;
import android.database.Cursor;
import android.media.MediaMetadataRetriever;
import android.net.Uri;
import android.provider.DocumentsContract;
import android.provider.DocumentsContract.Document;

import java.io.File;
import java.io.FileInputStream;
import java.io.IOException;
import java.io.OutputStream;
import java.util.Locale;
import java.util.UUID;
import java.util.regex.Pattern;

final class KugouUsbStorage {
    static final String FOLDER = "酷狗下载";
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

        String suffix(String hash) {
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

    static Uri findTrack(ContentResolver resolver, Uri tree, String hash, Quality quality) throws IOException {
        if (!hash.matches("[a-f0-9]{32}")) throw new IOException("Invalid track hash");
        Uri folder = findFolder(resolver, tree);
        if (folder == null) return null;
        String suffix = quality.suffix(hash);
        try (Cursor cursor = resolver.query(children(tree, folder), new String[]{
                Document.COLUMN_DOCUMENT_ID, Document.COLUMN_DISPLAY_NAME, Document.COLUMN_SIZE},
                null, null, null)) {
            if (cursor == null) throw new IOException("Cannot read USB music folder");
            while (cursor.moveToNext()) {
                String name = cursor.getString(1);
                if (name != null && name.toLowerCase(Locale.ROOT).endsWith(suffix)
                        && cursor.getLong(2) > 0) {
                    return DocumentsContract.buildDocumentUriUsingTree(tree, cursor.getString(0));
                }
            }
        }
        return null;
    }

    static void save(Context context, Uri tree, String hash, Quality quality, String name, String path)
            throws IOException {
        ContentResolver resolver = context.getContentResolver();
        if (!isWritable(resolver, tree)) throw new IOException("USB write access is unavailable");
        File source = stagedAudio(context, path, quality);
        if (findTrack(resolver, tree, hash, quality) != null) return;
        Uri folder = findFolder(resolver, tree);
        if (folder == null) {
            folder = DocumentsContract.createDocument(resolver, root(tree), Document.MIME_TYPE_DIR, FOLDER);
        }
        if (folder == null) throw new IOException("Cannot create USB music folder");

        Uri temporary = DocumentsContract.createDocument(resolver, folder, "application/octet-stream",
                ".diplayer-" + UUID.randomUUID() + ".part");
        if (temporary == null) throw new IOException("Cannot create temporary USB file");
        boolean published = false;
        try {
            try (FileInputStream input = new FileInputStream(source);
                 OutputStream output = resolver.openOutputStream(temporary, "w")) {
                if (output == null) throw new IOException("Cannot open temporary USB file");
                byte[] buffer = new byte[64 * 1024];
                int count;
                while ((count = input.read(buffer)) != -1) {
                    if (Thread.currentThread().isInterrupted()) throw new IOException("USB write interrupted");
                    output.write(buffer, 0, count);
                }
            }
            try (Cursor cursor = resolver.query(temporary, new String[]{Document.COLUMN_SIZE},
                    null, null, null)) {
                if (cursor == null || !cursor.moveToFirst() || cursor.isNull(0)
                        || cursor.getLong(0) != source.length()) {
                    throw new IOException("USB write could not be verified");
                }
            }
            Uri document = DocumentsContract.renameDocument(resolver, temporary, fileName(name, quality.suffix(hash)));
            if (document == null) throw new IOException("Cannot name USB music file");
            published = true;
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

    private static Uri findFolder(ContentResolver resolver, Uri tree) throws IOException {
        try (Cursor cursor = resolver.query(children(tree, root(tree)), new String[]{
                Document.COLUMN_DOCUMENT_ID, Document.COLUMN_DISPLAY_NAME, Document.COLUMN_MIME_TYPE},
                null, null, null)) {
            if (cursor == null) throw new IOException("Cannot read selected USB folder");
            while (cursor.moveToNext()) {
                if (FOLDER.equals(cursor.getString(1)) && Document.MIME_TYPE_DIR.equals(cursor.getString(2))) {
                    return DocumentsContract.buildDocumentUriUsingTree(tree, cursor.getString(0));
                }
            }
        }
        return null;
    }

    private static Uri root(Uri tree) {
        return DocumentsContract.buildDocumentUriUsingTree(tree, DocumentsContract.getTreeDocumentId(tree));
    }

    private static Uri children(Uri tree, Uri parent) {
        return DocumentsContract.buildChildDocumentsUriUsingTree(tree, DocumentsContract.getDocumentId(parent));
    }
}
