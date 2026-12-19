package com.diplayer.music;

import android.content.ContentResolver;
import android.database.Cursor;
import android.net.Uri;
import android.provider.DocumentsContract;
import android.provider.DocumentsContract.Document;
import java.io.*;
import java.util.*;

final class AppleDoubleCleanup {
    private static final String[] COLUMNS = {Document.COLUMN_DOCUMENT_ID, Document.COLUMN_DISPLAY_NAME,
            Document.COLUMN_MIME_TYPE, Document.COLUMN_SIZE, Document.COLUMN_LAST_MODIFIED};
    private final ContentResolver resolver;
    private final Uri tree;
    private final Map<String, List<String>> plan = new LinkedHashMap<>();
    private final List<String> examples = new ArrayList<>();
    final String token = UUID.randomUUID().toString();
    private int unreadable;

    AppleDoubleCleanup(ContentResolver resolver, Uri tree) {
        this.resolver = resolver;
        this.tree = tree;
    }

    static boolean header(InputStream stream) throws IOException {
        DataInputStream input = new DataInputStream(stream);
        if (input.readInt() != 0x00051607) return false;
        int version = input.readInt();
        if (version != 0x00020000 && version != 0x00010000) return false;
        input.readFully(new byte[16]);
        return input.readUnsignedShort() > 0;
    }

    private static List<String> candidate(Cursor c) {
        String name = c.getString(1);
        if (name == null || !name.startsWith("._") || name.length() <= 2 ||
                c.isNull(0) || c.isNull(2) || Document.MIME_TYPE_DIR.equals(c.getString(2))) return null;
        return Arrays.asList(c.getString(0), name, c.getString(2), c.getString(3), c.getString(4));
    }

    private Uri file(String id) {
        return DocumentsContract.buildDocumentUriUsingTree(tree, id);
    }

    private boolean valid(Uri uri) throws IOException {
        try (InputStream in = resolver.openInputStream(uri)) {
            return in != null && header(in);
        } catch (EOFException shortFile) { return false; }
    }

    Map<String, Object> preview() throws IOException {
        String root = DocumentsContract.getTreeDocumentId(tree);
        ArrayDeque<String> dirs = new ArrayDeque<>();
        Set<String> visited = new HashSet<>();
        dirs.add(root);
        while (!dirs.isEmpty()) {
            String dir = dirs.removeFirst();
            if (!visited.add(dir)) continue;
            Uri children = DocumentsContract.buildChildDocumentsUriUsingTree(tree, dir);
            try (Cursor c = resolver.query(children, COLUMNS, null, null, null)) {
                if (c == null) throw new IOException();
                while (c.moveToNext()) {
                    if (Thread.currentThread().isInterrupted()) throw new InterruptedIOException();
                    String id = c.getString(0);
                    if (id == null) continue;
                    if (Document.MIME_TYPE_DIR.equals(c.getString(2))) {
                        dirs.add(id);
                        continue;
                    }
                    List<String> info = candidate(c);
                    if (info == null || plan.containsKey(id)) continue;
                    try {
                        if (!valid(file(id))) continue;
                        plan.put(id, info);
                        if (examples.size() < 3) examples.add(info.get(1));
                    } catch (IOException | RuntimeException ignored) { unreadable++; }
                }
            } catch (IOException | RuntimeException error) {
                if (dir.equals(root) || Thread.currentThread().isInterrupted()) throw error;
                unreadable++;
            }
        }
        Map<String, Object> result = new HashMap<>();
        result.put("token", token);
        result.put("folder", root);
        result.put("count", plan.size());
        result.put("examples", examples);
        result.put("unreadable", unreadable);
        return result;
    }

    int delete() {
        int removed = 0;
        for (Map.Entry<String, List<String>> entry : plan.entrySet()) {
            if (Thread.currentThread().isInterrupted()) break;
            Uri uri = file(entry.getKey());
            try {
                try (Cursor c = resolver.query(uri, COLUMNS, null, null, null)) {
                    if (c == null || !c.moveToFirst() || !entry.getValue().equals(candidate(c))) continue;
                }
                if (valid(uri) && DocumentsContract.deleteDocument(resolver, uri)) removed++;
            } catch (IOException | RuntimeException ignored) {
                // Disconnected, changed or read-only entries are reported as not removed.
            }
        }
        return removed;
    }
}
