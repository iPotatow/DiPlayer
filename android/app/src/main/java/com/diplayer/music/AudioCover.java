package com.diplayer.music;

import java.io.ByteArrayOutputStream;
import java.io.DataOutputStream;
import java.io.File;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.RandomAccessFile;

final class AudioCover {
    private static final int MAX_ID3_BYTES = 8 * 1024 * 1024;

    private AudioCover() {}

    static void write(File audio, File output, boolean flac, byte[] jpeg, int width, int height)
            throws IOException {
        try (RandomAccessFile input = new RandomAccessFile(audio, "r");
             DataOutputStream target = new DataOutputStream(new FileOutputStream(output))) {
            if (flac) writeFlacPicture(input, target, jpeg, width, height);
            else writeMp3Picture(input, target, jpeg);
            copy(input, target);
        }
    }

    private static void writeMp3Picture(RandomAccessFile source, DataOutputStream target, byte[] jpeg)
            throws IOException {
        byte[] frames = new byte[0];
        int version = 3;
        int frameEnd = 0;
        if (source.readUnsignedByte() == 'I' && source.readUnsignedByte() == 'D'
                && source.readUnsignedByte() == '3') {
            version = source.readUnsignedByte();
            source.readUnsignedByte();
            int flags = source.readUnsignedByte();
            if (version < 2 || version > 4 || flags != 0) {
                throw new IOException("Unsupported ID3 header");
            }
            int size = readSyncSafe(source.readInt());
            if (size > MAX_ID3_BYTES || source.length() <= 10L + size) {
                throw new IOException("Invalid ID3 tag size");
            }
            frames = new byte[size];
            source.readFully(frames);
            // Keep every existing tag frame, including an existing picture, but discard padding.
            int headerLength = version == 2 ? 6 : 10;
            while (frameEnd + headerLength <= size && frames[frameEnd] != 0) {
                int length = 0;
                for (int i = version == 2 ? 3 : 4; i < (version == 2 ? 6 : 8); i++) {
                    length = length << 8 | (frames[frameEnd + i] & 0xff);
                }
                if (version == 4) length = readSyncSafe(length);
                if (length < 0 || length > size - frameEnd - headerLength) {
                    throw new IOException("Invalid ID3 frame size");
                }
                frameEnd += headerLength + length;
            }
        } else {
            source.seek(0);
        }

        ByteArrayOutputStream pictureBytes = new ByteArrayOutputStream();
        try (DataOutputStream picture = new DataOutputStream(pictureBytes)) {
            picture.writeByte(0); // ISO-8859-1, with an empty description.
            if (version == 2) picture.writeBytes("JPG");
            else picture.writeBytes("image/jpeg\0");
            picture.writeByte(3); // Front cover.
            picture.writeByte(0);
            picture.write(jpeg);
        }
        int pictureLength = pictureBytes.size();
        int pictureHeader = version == 2 ? 6 : 10;
        target.writeBytes("ID3");
        target.writeByte(version);
        target.writeByte(0);
        target.writeByte(0);
        target.writeInt(syncSafe(frameEnd + pictureHeader + pictureLength));
        target.write(frames, 0, frameEnd);
        if (version == 2) {
            target.writeBytes("PIC");
            write24(target, pictureLength);
        } else {
            target.writeBytes("APIC");
            target.writeInt(version == 4 ? syncSafe(pictureLength) : pictureLength);
            target.writeShort(0);
        }
        pictureBytes.writeTo(target);
    }

    private static void writeFlacPicture(RandomAccessFile source, DataOutputStream target,
                                         byte[] jpeg, int width, int height) throws IOException {
        if (source.readInt() != 0x664c6143) throw new IOException("Invalid FLAC signature");
        target.writeBytes("fLaC");
        int block;
        do {
            block = source.readUnsignedByte();
            int length = source.readUnsignedByte() << 16 | source.readUnsignedShort();
            if (source.length() - source.getFilePointer() <= length) {
                throw new IOException("Truncated FLAC metadata");
            }
            target.writeByte(block & 0x7f);
            write24(target, length);
            copy(source, target, length);
        } while ((block & 0x80) == 0);
        target.writeByte(0x86); // PICTURE, last metadata block.
        write24(target, 32 + "image/jpeg".length() + jpeg.length);
        target.writeInt(3);
        target.writeInt("image/jpeg".length());
        target.writeBytes("image/jpeg");
        target.writeInt(0); // Description length.
        target.writeInt(width);
        target.writeInt(height);
        target.writeInt(24); // Color depth.
        target.writeInt(0); // Color palette size.
        target.writeInt(jpeg.length);
        target.write(jpeg);
    }

    private static int readSyncSafe(int value) throws IOException {
        if ((value & 0x80808080) != 0) throw new IOException("Invalid ID3 syncsafe integer");
        return (value >>> 24) << 21 | (value >>> 16 & 127) << 14
                | (value >>> 8 & 127) << 7 | (value & 127);
    }

    private static int syncSafe(int value) {
        return (value >>> 21) << 24 | (value >>> 14 & 127) << 16
                | (value >>> 7 & 127) << 8 | (value & 127);
    }

    private static void write24(DataOutputStream target, int value) throws IOException {
        target.writeByte(value >>> 16);
        target.writeShort(value);
    }

    private static void copy(RandomAccessFile source, DataOutputStream target) throws IOException {
        copy(source, target, source.length() - source.getFilePointer());
    }

    private static void copy(RandomAccessFile source, DataOutputStream target, long remaining)
            throws IOException {
        byte[] buffer = new byte[64 * 1024];
        while (remaining > 0) {
            if (Thread.currentThread().isInterrupted()) throw new IOException("Cover write interrupted");
            int count = (int) Math.min(remaining, buffer.length);
            source.readFully(buffer, 0, count);
            target.write(buffer, 0, count);
            remaining -= count;
        }
    }
}
