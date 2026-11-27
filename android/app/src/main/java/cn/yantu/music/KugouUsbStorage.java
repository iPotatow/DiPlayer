package cn.yantu.music;

import android.content.ContentResolver;
import android.content.Context;
import android.content.UriPermission;
import android.database.Cursor;
import android.net.Uri;
import android.provider.DocumentsContract;
import android.provider.DocumentsContract.Document;

import org.json.JSONObject;

import java.io.File;
import java.io.FileInputStream;
import java.io.IOException;
import java.io.OutputStream;
import java.nio.charset.StandardCharsets;
import java.util.Locale;
import java.util.UUID;

final class KugouUsbStorage {
    static final String FOLDER = "酷狗下载";

    static File staging(Context context) throws IOException {
        File directory = new File(context.getCacheDir(), "kugou-transfer");
        if (!directory.isDirectory() && !directory.mkdirs() && !directory.isDirectory()) {
            throw new IOException("Cannot open download staging directory");
        }
        return directory;
    }

    static boolean isWritable(ContentResolver resolver, Uri tree) {
        if (tree == null) return false;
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

    static Uri findTrack(ContentResolver resolver, Uri tree, String hash) throws IOException {
        Uri folder = findFolder(resolver, tree);
        if (folder == null) return null;
        String suffix = " [" + hash + "].mp3";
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

    static Uri save(Context context, Uri tree, String hash, String name, String path) throws IOException {
        ContentResolver resolver = context.getContentResolver();
        if (!isWritable(resolver, tree)) throw new IOException("USB write access is unavailable");
        File source = stagedAudio(context, path);
        Uri existing = findTrack(resolver, tree, hash);
        if (existing != null) return existing;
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
                while ((count = input.read(buffer)) != -1) output.write(buffer, 0, count);
            }
            try (Cursor cursor = resolver.query(temporary, new String[]{Document.COLUMN_SIZE},
                    null, null, null)) {
                if (cursor == null || !cursor.moveToFirst() || cursor.isNull(0)
                        || cursor.getLong(0) != source.length()) {
                    throw new IOException("USB write could not be verified");
                }
            }
            Uri document = DocumentsContract.renameDocument(resolver, temporary, fileName(name, hash));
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

    static File stagedAudio(Context context, String path) throws IOException {
        File audio = new File(path).getCanonicalFile();
        File temporary = audio.getParentFile();
        if (temporary == null || !staging(context).getCanonicalFile().equals(temporary.getParentFile())
                || !temporary.getName().startsWith(".download-")
                || !audio.getName().equals("audio.mp3") || !audio.isFile()) {
            throw new IOException("Invalid staged audio file");
        }
        return audio;
    }

    static JSONObject track(Uri document, String title, String artist, long duration) throws Exception {
        return new JSONObject()
                .put("id", UUID.nameUUIDFromBytes(document.toString().getBytes(StandardCharsets.UTF_8)).toString())
                .put("title", title).put("artist", artist).put("ms", duration).put("folder", FOLDER);
    }

    private static String fileName(String name, String hash) {
        String clean = name.replaceAll("[\\p{Cntrl}<>:\"/\\\\|?*]", " ").trim();
        if (clean.isEmpty() || clean.equals(".") || clean.equals("..")) clean = "未命名";
        // Leave room for the suffix even when the title contains multibyte characters.
        int end = clean.offsetByCodePoints(0, Math.min(45, clean.codePointCount(0, clean.length())));
        return clean.substring(0, end).trim() + " [" + hash + "].mp3";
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
