package com.locallink.android;

import android.content.ContentResolver;
import android.content.ContentValues;
import android.content.Context;
import android.content.SharedPreferences;
import android.database.Cursor;
import android.net.ConnectivityManager;
import android.net.Network;
import android.net.NetworkCapabilities;
import android.net.Uri;
import android.os.Build;
import android.os.Environment;
import android.provider.MediaStore;
import android.provider.OpenableColumns;
import android.security.keystore.KeyGenParameterSpec;
import android.security.keystore.KeyProperties;
import android.util.Base64;

import java.io.BufferedOutputStream;
import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.InetSocketAddress;
import java.net.Socket;
import java.nio.ByteBuffer;
import java.nio.charset.StandardCharsets;
import java.security.KeyStore;
import java.security.MessageDigest;
import java.security.SecureRandom;
import java.util.Locale;

import javax.crypto.Cipher;
import javax.crypto.KeyGenerator;
import javax.crypto.Mac;
import javax.crypto.SecretKey;
import javax.crypto.spec.GCMParameterSpec;
import javax.crypto.spec.SecretKeySpec;

/**
 * Local-network authenticated & AES-256-GCM encrypted client for NearDoc
 * (QR pairing, Android Keystore token storage, file transfer, clipboard sync, notifications).
 */
final class PairingClient {
    private static final String PREFS = "neardoc_pair";
    private static final String KEY_HOST = "host";
    private static final String KEY_PORT = "port";
    private static final String KEY_TOKEN_ENC = "token_enc";
    private static final String KEY_TOKEN_LEGACY = "token";
    private static final String KEY_MAC_NAME = "mac_name";
    private static final String KEYSTORE_ALIAS = "neardoc_master_key";

    private static final int MAX_CLIPBOARD_CIPHER_BYTES = 1_048_576 + 64;
    private static final int CHUNK_PLAIN_BYTES = 262_144; // 256 KB
    private static final int MAX_FRAME_BYTES = CHUNK_PLAIN_BYTES + 28 + 64;

    private static final SecureRandom SECURE_RANDOM = new SecureRandom();
    private static volatile Context appContext = null;
    private static volatile boolean transferPaused = false;
    private static volatile boolean transferCancelled = false;
    private static volatile Socket activeTransferSocket = null;

    static void init(Context context) {
        if (context != null) appContext = context.getApplicationContext();
    }

    static void resetTransferControls() {
        transferPaused = false;
        transferCancelled = false;
    }

    static void setTransferPaused(boolean paused) {
        transferPaused = paused;
    }

    static boolean isTransferPaused() {
        return transferPaused;
    }

    static void cancelActiveTransfer() {
        transferCancelled = true;
        transferPaused = false;
        Socket s = activeTransferSocket;
        if (s != null) {
            try { s.close(); } catch (Exception ignored) { }
        }
    }

    static final class PairedMac {
        final String host;
        final int port;
        final String token;
        final String macName;

        PairedMac(String host, int port, String token, String macName) {
            this.host = host;
            this.port = port;
            this.token = token;
            this.macName = macName;
        }
    }

    interface StatusCallback {
        void onComplete(boolean success, String message);
    }

    interface TextCallback {
        void onComplete(boolean success, String textOrError);
    }

    interface PendingCallback {
        void onClipboardReceived(String text);
        void onFileReceived(String fileName);
        void onNone();
        void onError(String message);
    }

    static PairedMac loadPaired(Context context) {
        init(context);
        SharedPreferences prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE);
        if (prefs.contains(KEY_TOKEN_LEGACY)) {
            prefs.edit().remove(KEY_TOKEN_LEGACY).apply();
        }
        String host = prefs.getString(KEY_HOST, null);
        int port = prefs.getInt(KEY_PORT, -1);
        String encToken = prefs.getString(KEY_TOKEN_ENC, null);
        String macName = prefs.getString(KEY_MAC_NAME, "Mac");
        if (host == null || port <= 0 || encToken == null || encToken.isEmpty()) return null;
        String token = decryptWithKeystore(encToken);
        if (token == null || token.isEmpty()) return null;
        return new PairedMac(host, port, token, macName);
    }

    static void savePaired(Context context, PairedMac mac) {
        String encToken = encryptWithKeystore(mac.token);
        if (encToken == null) return;
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            .edit()
            .remove(KEY_TOKEN_LEGACY)
            .putString(KEY_HOST, mac.host)
            .putInt(KEY_PORT, mac.port)
            .putString(KEY_TOKEN_ENC, encToken)
            .putString(KEY_MAC_NAME, mac.macName)
            .apply();
    }

    static void clearPaired(Context context) {
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit().clear().apply();
    }

    static void verify(Context context, String host, int port, String secret, StatusCallback callback) {
        init(context);
        new Thread(() -> {
            try (Socket socket = connect(host, port, 8_000)) {
                String nonce = randomNonce();
                String proof = hmac(secret, "client:" + nonce);
                String deviceName = Build.MANUFACTURER + " " + Build.MODEL;
                OutputStream out = socket.getOutputStream();
                out.write(("ND2 " + nonce + " " + proof + " " + b64Encode(deviceName) + "\n").getBytes(StandardCharsets.UTF_8));
                out.flush();

                InputStream in = socket.getInputStream();
                String reply = readLineAscii(in);
                String[] parts = reply == null ? new String[0] : reply.split(" ");
                if (parts.length < 5 || !"OK".equals(parts[0])
                        || !constantTimeEqual(hmac(secret, "server:" + nonce + ":" + parts[1]), parts[2])) {
                    throw new SecurityException("The Mac could not be verified. Generate a fresh QR code and try again.");
                }
                byte[] pairKey = deriveKey(secret + ":pair:" + nonce + ":" + parts[1]);
                byte[] tokenBytes = aesGcmDecrypt(b64DecodeBytes(parts[3]), pairKey, null);
                String token = new String(tokenBytes, StandardCharsets.UTF_8);
                String macName = b64Decode(parts[4]);
                savePaired(context, new PairedMac(host, port, token, macName));
                callback.onComplete(true, "Paired with " + macName + " (" + host + ":" + port + ", encrypted).");
            } catch (Exception error) {
                callback.onComplete(false, "Pairing failed: " + describe(error));
            }
        }, "NearDocPairing").start();
    }

    static void ping(PairedMac mac, StatusCallback callback) {
        new Thread(() -> {
            try (Socket socket = connect(mac.host, mac.port, 4_000)) {
                String ts = nowSec();
                String nonce = randomNonce();
                String proof = hmac(mac.token, "PING:" + ts + ":" + nonce);
                OutputStream out = socket.getOutputStream();
                out.write(("PING " + ts + " " + nonce + " " + proof + "\n").getBytes(StandardCharsets.UTF_8));
                out.flush();
                String reply = readLineAscii(socket.getInputStream());
                if (reply != null && reply.startsWith("PONG ")) {
                    String macName = b64Decode(reply.substring(5).trim());
                    callback.onComplete(true, "Connected to " + macName + " on local Wi-Fi (encrypted).");
                } else {
                    callback.onComplete(false, "Mac rejected the session. Pair again with a new QR code.");
                }
            } catch (Exception error) {
                callback.onComplete(false, "Mac unreachable: " + describe(error));
            }
        }, "NearDocPing").start();
    }

    static void pushClipboard(PairedMac mac, String text, StatusCallback callback) {
        new Thread(() -> {
            try (Socket socket = connect(mac.host, mac.port, 8_000)) {
                byte[] plain = text.getBytes(StandardCharsets.UTF_8);
                byte[] encrypted = aesGcmEncrypt(plain, sessionAesKey(mac.token), null);
                String ts = nowSec();
                String nonce = randomNonce();
                String proof = hmac(mac.token, "CLIP_PUSH:" + ts + ":" + nonce + ":" + encrypted.length);
                OutputStream out = new BufferedOutputStream(socket.getOutputStream());
                out.write(("CLIP_PUSH " + ts + " " + nonce + " " + proof + " " + encrypted.length + "\n").getBytes(StandardCharsets.UTF_8));
                out.write(encrypted);
                out.flush();
                String reply = readLineAscii(socket.getInputStream());
                if ("OK".equals(reply)) {
                    callback.onComplete(true, "Sent encrypted clipboard (" + text.length() + " chars) to " + mac.macName + ".");
                } else {
                    callback.onComplete(false, "Mac declined clipboard update (" + reply + ").");
                }
            } catch (Exception error) {
                callback.onComplete(false, "Clipboard send failed: " + describe(error));
            }
        }, "NearDocClipPush").start();
    }

    static void pullClipboard(PairedMac mac, TextCallback callback) {
        new Thread(() -> {
            try (Socket socket = connect(mac.host, mac.port, 8_000)) {
                String ts = nowSec();
                String nonce = randomNonce();
                String proof = hmac(mac.token, "CLIP_PULL:" + ts + ":" + nonce);
                OutputStream out = socket.getOutputStream();
                out.write(("CLIP_PULL " + ts + " " + nonce + " " + proof + "\n").getBytes(StandardCharsets.UTF_8));
                out.flush();
                InputStream in = socket.getInputStream();
                String header = readLineAscii(in);
                if (header == null || !header.startsWith("OK ")) {
                    callback.onComplete(false, "Could not fetch Mac clipboard (" + header + ").");
                    return;
                }
                int len = Integer.parseInt(header.substring(3).trim());
                if (len < 28 || len > MAX_CLIPBOARD_CIPHER_BYTES) {
                    callback.onComplete(false, "Invalid clipboard payload size.");
                    return;
                }
                byte[] cipher = readExact(in, len);
                byte[] plain = aesGcmDecrypt(cipher, sessionAesKey(mac.token), null);
                callback.onComplete(true, new String(plain, StandardCharsets.UTF_8));
            } catch (Exception error) {
                callback.onComplete(false, "Clipboard fetch failed: " + describe(error));
            }
        }, "NearDocClipPull").start();
    }

    static void pushNotification(PairedMac mac, String appName, String title, String body, String notifKey, boolean isCall) {
        new Thread(() -> {
            try (Socket socket = connect(mac.host, mac.port, 4_000)) {
                String ts = nowSec();
                String nonce = randomNonce();
                String kind = isCall ? "CALL" : "MSG";
                String packed = b64Encode(appName) + "\n"
                    + b64Encode(title) + "\n"
                    + b64Encode(body) + "\n"
                    + b64Encode(notifKey == null ? "" : notifKey) + "\n"
                    + kind;
                byte[] encPayload = aesGcmEncrypt(packed.getBytes(StandardCharsets.UTF_8), sessionAesKey(mac.token), null);
                String encB64 = b64EncodeBytes(encPayload);
                String proof = hmac(mac.token, "NOTIF_PUSH:" + ts + ":" + nonce + ":" + encB64);
                OutputStream out = socket.getOutputStream();
                out.write(("NOTIF_PUSH " + ts + " " + nonce + " " + proof + " " + encB64 + "\n")
                    .getBytes(StandardCharsets.UTF_8));
                out.flush();
                readLineAscii(socket.getInputStream());
            } catch (Exception ignored) {
                // Silent best-effort when Mac is asleep or NearDoc is closed.
            }
        }, "NearDocNotifPush").start();
    }

    interface ProgressCallback {
        void onProgress(String message);
        void onComplete(boolean success, String message);
    }

    static void sendFile(Context context, PairedMac mac, Uri uri, ProgressCallback callback) {
        new Thread(() -> {
            File tempCopy = null;
            try {
                ContentResolver resolver = context.getContentResolver();
                String name = queryDisplayName(resolver, uri);
                long size = querySize(resolver, uri);
                InputStream fileInput;

                if (size < 0) {
                    callback.onProgress("Preparing " + name + "…");
                    tempCopy = File.createTempFile("nd_upload_", ".tmp", context.getCacheDir());
                    try (InputStream src = resolver.openInputStream(uri);
                         OutputStream dst = new FileOutputStream(tempCopy)) {
                        if (src == null) throw new IOException("Cannot open selected file.");
                        copyStream(src, dst);
                    }
                    size = tempCopy.length();
                    fileInput = new FileInputStream(tempCopy);
                } else {
                    fileInput = resolver.openInputStream(uri);
                    if (fileInput == null) throw new IOException("Cannot open selected file.");
                }

                byte[] key = sessionAesKey(mac.token);
                String totalMb = String.format(Locale.ROOT, "%.1f", size / (1024.0 * 1024.0));
                try (InputStream source = fileInput; Socket socket = connect(mac.host, mac.port, 15_000)) {
                    activeTransferSocket = socket;
                    socket.setSoTimeout(300_000);
                    socket.setKeepAlive(true);
                    socket.setTcpNoDelay(true);
                    socket.setSendBufferSize(512 * 1024);

                    String ts = nowSec();
                    String nonce = randomNonce();
                    String encNameB64 = b64EncodeBytes(aesGcmEncrypt(name.getBytes(StandardCharsets.UTF_8), key, null));
                    String proof = hmac(mac.token, "FILE_PUSH:" + ts + ":" + nonce + ":" + encNameB64 + ":" + size);
                    OutputStream out = new BufferedOutputStream(socket.getOutputStream(), 262_144);
                    out.write(("FILE_PUSH " + ts + " " + nonce + " " + proof + " " + encNameB64 + " " + size + "\n").getBytes(StandardCharsets.UTF_8));

                    byte[] buf = new byte[CHUNK_PLAIN_BYTES];
                    long sent = 0;
                    long chunkIndex = 0;
                    long lastReport = 0;
                    boolean reportedPause = false;
                    int n;
                    while ((n = source.read(buf)) != -1) {
                        while (transferPaused && !transferCancelled) {
                            if (!reportedPause) {
                                reportedPause = true;
                                String sentMb = String.format(Locale.ROOT, "%.1f", sent / (1024.0 * 1024.0));
                                callback.onProgress("Paused " + name + " at " + sentMb + " / " + totalMb + " MB. Tap Resume to continue.");
                            }
                            try { Thread.sleep(150); } catch (InterruptedException ignored) { }
                        }
                        if (transferCancelled) {
                            callback.onComplete(false, "Transfer stopped for " + name + ".");
                            return;
                        }
                        reportedPause = false;

                        byte[] plainSlice = (n == buf.length) ? buf : java.util.Arrays.copyOf(buf, n);
                        byte[] aad = ByteBuffer.allocate(8).putLong(chunkIndex).array();
                        byte[] combined = aesGcmEncrypt(plainSlice, key, aad);
                        chunkIndex++;

                        writeIntBE(out, combined.length);
                        out.write(combined);

                        sent += n;
                        long now = System.currentTimeMillis();
                        if (now - lastReport >= 500) {
                            lastReport = now;
                            String sentMb = String.format(Locale.ROOT, "%.1f", sent / (1024.0 * 1024.0));
                            int pct = size > 0 ? (int) ((sent * 100L) / size) : 100;
                            callback.onProgress("Sending " + name + " (encrypted): " + sentMb + " / " + totalMb + " MB (" + pct + "%)…");
                        }
                    }
                    // End-of-stream marker
                    writeIntBE(out, 0);
                    out.flush();
                    callback.onProgress("Finalizing " + name + " on " + mac.macName + "…");

                    String reply = readLineAscii(socket.getInputStream());
                    if ("OK".equals(reply)) {
                        callback.onComplete(true, "Sent " + name + " (" + totalMb + " MB) to " + mac.macName + " (Downloads/NearDoc).");
                    } else {
                        callback.onComplete(false, "Mac rejected " + name + " (" + reply + ").");
                    }
                }
            } catch (Exception error) {
                if (transferCancelled) {
                    callback.onComplete(false, "Transfer stopped.");
                } else {
                    callback.onComplete(false, "File send failed: " + describe(error));
                }
            } finally {
                activeTransferSocket = null;
                if (tempCopy != null) tempCopy.delete();
            }
        }, "NearDocFileSend").start();
    }

    static void pollPending(Context context, PairedMac mac, PendingCallback callback) {
        new Thread(() -> {
            try (Socket socket = connect(mac.host, mac.port, 3_500)) {
                String ts = nowSec();
                String nonce = randomNonce();
                String proof = hmac(mac.token, "PENDING:" + ts + ":" + nonce);
                OutputStream out = socket.getOutputStream();
                out.write(("PENDING " + ts + " " + nonce + " " + proof + "\n").getBytes(StandardCharsets.UTF_8));
                out.flush();
                InputStream in = socket.getInputStream();
                String header = readLineAscii(in);
                if (header == null || "NONE".equals(header)) {
                    callback.onNone();
                    return;
                }
                String[] parts = header.split(" ");
                byte[] key = sessionAesKey(mac.token);
                if (parts.length >= 3 && "CLIP".equals(parts[0])) {
                    int len = Integer.parseInt(parts[2]);
                    if (len < 28 || len > MAX_CLIPBOARD_CIPHER_BYTES) {
                        callback.onError("Invalid clipboard payload size.");
                        return;
                    }
                    byte[] cipher = readExact(in, len);
                    byte[] plain = aesGcmDecrypt(cipher, key, null);
                    callback.onClipboardReceived(new String(plain, StandardCharsets.UTF_8));
                } else if (parts.length >= 4 && "FILE".equals(parts[0])) {
                    String fileId = parts[1];
                    byte[] plainName = aesGcmDecrypt(b64DecodeBytes(parts[2]), key, null);
                    String fileName = sanitizeFileName(new String(plainName, StandardCharsets.UTF_8));
                    downloadFileFromMac(context, mac, fileId, fileName, callback);
                } else {
                    callback.onNone();
                }
            } catch (Exception error) {
                callback.onError(describe(error));
            }
        }, "NearDocPoll").start();
    }

    private static void downloadFileFromMac(Context context, PairedMac mac, String fileId, String fileName, PendingCallback callback) {
        try (Socket socket = connect(mac.host, mac.port, 15_000)) {
            socket.setSoTimeout(60_000);
            String ts = nowSec();
            String nonce = randomNonce();
            String proof = hmac(mac.token, "FILE_PULL:" + ts + ":" + nonce + ":" + fileId);
            OutputStream out = socket.getOutputStream();
            out.write(("FILE_PULL " + ts + " " + nonce + " " + proof + " " + fileId + "\n").getBytes(StandardCharsets.UTF_8));
            out.flush();

            InputStream in = socket.getInputStream();
            String header = readLineAscii(in);
            if (header == null || !header.startsWith("OK ")) {
                callback.onError("Could not download " + fileName + " (" + header + ").");
                return;
            }
            long expectedPlainBytes = Long.parseLong(header.substring(3).trim());
            saveEncryptedToDownloads(context, fileName, in, expectedPlainBytes, sessionAesKey(mac.token));
            callback.onFileReceived(fileName);
        } catch (Exception error) {
            callback.onError("Download failed for " + fileName + ": " + describe(error));
        }
    }

    private static void saveEncryptedToDownloads(Context context, String rawName, InputStream in, long expectedPlainBytes, byte[] key) throws Exception {
        String fileName = sanitizeFileName(rawName);
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            ContentResolver resolver = context.getContentResolver();
            ContentValues values = new ContentValues();
            values.put(MediaStore.MediaColumns.DISPLAY_NAME, fileName);
            values.put(MediaStore.MediaColumns.RELATIVE_PATH, Environment.DIRECTORY_DOWNLOADS + "/NearDoc");
            values.put(MediaStore.MediaColumns.IS_PENDING, 1);

            Uri uri = resolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values);
            if (uri == null) throw new IOException("Could not create Downloads/NearDoc entry.");

            try (OutputStream out = resolver.openOutputStream(uri)) {
                if (out == null) throw new IOException("Could not open Downloads output stream.");
                decryptFramesToStream(in, out, expectedPlainBytes, key);
            } catch (Exception error) {
                resolver.delete(uri, null, null);
                throw error;
            }

            ContentValues done = new ContentValues();
            done.put(MediaStore.MediaColumns.IS_PENDING, 0);
            resolver.update(uri, done, null, null);
            return;
        }

        // Android 8–9 (API 26–28) fallback without requiring legacy storage permissions
        File baseDir = context.getExternalFilesDir(Environment.DIRECTORY_DOWNLOADS);
        if (baseDir == null) baseDir = context.getFilesDir();
        File targetDir = new File(baseDir, "NearDoc");
        if (!targetDir.exists() && !targetDir.mkdirs()) {
            throw new IOException("Could not create NearDoc downloads directory.");
        }
        File targetFile = new File(targetDir, fileName);
        try (OutputStream out = new BufferedOutputStream(new FileOutputStream(targetFile))) {
            decryptFramesToStream(in, out, expectedPlainBytes, key);
        } catch (Exception error) {
            targetFile.delete();
            throw error;
        }
    }

    private static void decryptFramesToStream(InputStream in, OutputStream out, long expectedPlainBytes, byte[] key) throws Exception {
        long receivedPlain = 0;
        long chunkIndex = 0;
        while (true) {
            int frameLen = readIntBE(in);
            if (frameLen == 0) break;
            if (frameLen < 28 || frameLen > MAX_FRAME_BYTES) {
                throw new IOException("Invalid encrypted frame size: " + frameLen);
            }
            byte[] combined = readExact(in, frameLen);
            byte[] aad = ByteBuffer.allocate(8).putLong(chunkIndex).array();
            byte[] plain = aesGcmDecrypt(combined, key, aad);
            chunkIndex++;
            receivedPlain += plain.length;
            if (receivedPlain > expectedPlainBytes) {
                throw new IOException("Received more bytes than declared.");
            }
            out.write(plain);
        }
        if (receivedPlain != expectedPlainBytes) {
            throw new IOException("Incomplete encrypted file transfer.");
        }
        out.flush();
    }

    // MARK: - Android Keystore Helpers

    private static SecretKey getOrCreateKeystoreKey() throws Exception {
        KeyStore ks = KeyStore.getInstance("AndroidKeyStore");
        ks.load(null);
        if (ks.containsAlias(KEYSTORE_ALIAS)) {
            KeyStore.Entry entry = ks.getEntry(KEYSTORE_ALIAS, null);
            if (entry instanceof KeyStore.SecretKeyEntry) {
                return ((KeyStore.SecretKeyEntry) entry).getSecretKey();
            }
        }
        KeyGenerator keyGen = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore");
        keyGen.init(new KeyGenParameterSpec.Builder(
                KEYSTORE_ALIAS,
                KeyProperties.PURPOSE_ENCRYPT | KeyProperties.PURPOSE_DECRYPT
            )
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
            .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
            .setKeySize(256)
            .build());
        return keyGen.generateKey();
    }

    private static String encryptWithKeystore(String plainText) {
        try {
            Cipher cipher = Cipher.getInstance("AES/GCM/NoPadding");
            cipher.init(Cipher.ENCRYPT_MODE, getOrCreateKeystoreKey());
            byte[] iv = cipher.getIV();
            byte[] ct = cipher.doFinal(plainText.getBytes(StandardCharsets.UTF_8));
            byte[] combined = new byte[iv.length + ct.length];
            System.arraycopy(iv, 0, combined, 0, iv.length);
            System.arraycopy(ct, 0, combined, iv.length, ct.length);
            return b64EncodeBytes(combined);
        } catch (Exception ignored) {
            return null;
        }
    }

    private static String decryptWithKeystore(String b64) {
        try {
            byte[] combined = b64DecodeBytes(b64);
            if (combined.length < 28) return null;
            byte[] iv = java.util.Arrays.copyOfRange(combined, 0, 12);
            byte[] ct = java.util.Arrays.copyOfRange(combined, 12, combined.length);
            Cipher cipher = Cipher.getInstance("AES/GCM/NoPadding");
            cipher.init(Cipher.DECRYPT_MODE, getOrCreateKeystoreKey(), new GCMParameterSpec(128, iv));
            return new String(cipher.doFinal(ct), StandardCharsets.UTF_8);
        } catch (Exception ignored) {
            return null;
        }
    }

    // MARK: - Crypto & Protocol Helpers

    private static byte[] sessionAesKey(String token) throws Exception {
        return deriveKey(token + ":aes-gcm-v2");
    }

    private static byte[] deriveKey(String material) throws Exception {
        return MessageDigest.getInstance("SHA-256").digest(material.getBytes(StandardCharsets.UTF_8));
    }

    private static byte[] aesGcmEncrypt(byte[] plain, byte[] keyBytes, byte[] aad) throws Exception {
        byte[] iv = new byte[12];
        SECURE_RANDOM.nextBytes(iv);
        Cipher cipher = Cipher.getInstance("AES/GCM/NoPadding");
        cipher.init(Cipher.ENCRYPT_MODE, new SecretKeySpec(keyBytes, "AES"), new GCMParameterSpec(128, iv));
        if (aad != null) cipher.updateAAD(aad);
        byte[] ct = cipher.doFinal(plain);
        byte[] combined = new byte[12 + ct.length];
        System.arraycopy(iv, 0, combined, 0, 12);
        System.arraycopy(ct, 0, combined, 12, ct.length);
        return combined;
    }

    private static byte[] aesGcmDecrypt(byte[] combined, byte[] keyBytes, byte[] aad) throws Exception {
        if (combined.length < 28) throw new SecurityException("Invalid ciphertext");
        byte[] iv = java.util.Arrays.copyOfRange(combined, 0, 12);
        byte[] ct = java.util.Arrays.copyOfRange(combined, 12, combined.length);
        Cipher cipher = Cipher.getInstance("AES/GCM/NoPadding");
        cipher.init(Cipher.DECRYPT_MODE, new SecretKeySpec(keyBytes, "AES"), new GCMParameterSpec(128, iv));
        if (aad != null) cipher.updateAAD(aad);
        return cipher.doFinal(ct);
    }

    private static boolean constantTimeEqual(String a, String b) {
        if (a == null || b == null) return false;
        return MessageDigest.isEqual(a.getBytes(StandardCharsets.UTF_8), b.getBytes(StandardCharsets.UTF_8));
    }

    private static String nowSec() {
        return String.valueOf(System.currentTimeMillis() / 1000L);
    }

    private static String sanitizeFileName(String raw) {
        if (raw == null) return "received-file";
        String name = raw.replace('/', '_').replace('\\', '_').replace(':', '_').replaceAll("[\\p{Cntrl}]", "").trim();
        while (name.startsWith(".")) name = name.substring(1);
        return name.isEmpty() ? "received-file" : name;
    }

    private static Network findActiveWifiNetwork() {
        Context ctx = appContext;
        if (ctx == null) return null;
        try {
            ConnectivityManager cm = (ConnectivityManager) ctx.getSystemService(Context.CONNECTIVITY_SERVICE);
            if (cm == null) return null;
            Network[] networks = cm.getAllNetworks();
            if (networks == null) return null;
            for (Network net : networks) {
                NetworkCapabilities caps = cm.getNetworkCapabilities(net);
                if (caps != null && caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI)) {
                    return net;
                }
            }
        } catch (Throwable ignored) { }
        return null;
    }

    private static Socket connect(String host, int port, int timeoutMs) throws IOException {
        Socket socket = null;
        Network wifi = findActiveWifiNetwork();
        if (wifi != null) {
            try {
                socket = wifi.getSocketFactory().createSocket();
            } catch (Throwable ignored) {
                socket = null;
            }
        }
        if (socket == null) {
            socket = new Socket();
        }
        socket.connect(new InetSocketAddress(host, port), timeoutMs);
        socket.setSoTimeout(timeoutMs);
        return socket;
    }

    private static void writeIntBE(OutputStream out, int value) throws IOException {
        out.write((value >>> 24) & 0xFF);
        out.write((value >>> 16) & 0xFF);
        out.write((value >>> 8) & 0xFF);
        out.write(value & 0xFF);
    }

    private static int readIntBE(InputStream in) throws IOException {
        byte[] b = readExact(in, 4);
        return ((b[0] & 0xFF) << 24) | ((b[1] & 0xFF) << 16) | ((b[2] & 0xFF) << 8) | (b[3] & 0xFF);
    }

    private static String readLineAscii(InputStream in) throws IOException {
        ByteArrayOutputStream buf = new ByteArrayOutputStream();
        int b;
        while ((b = in.read()) != -1) {
            if (b == '\n') break;
            if (b != '\r') buf.write(b);
            if (buf.size() > 16_384) throw new IOException("Header line too long");
        }
        if (b == -1 && buf.size() == 0) return null;
        return new String(buf.toByteArray(), StandardCharsets.UTF_8);
    }

    private static byte[] readExact(InputStream in, int length) throws IOException {
        byte[] result = new byte[length];
        int offset = 0;
        while (offset < length) {
            int n = in.read(result, offset, length - offset);
            if (n < 0) throw new IOException("Unexpected end of stream");
            offset += n;
        }
        return result;
    }

    private static void copyStream(InputStream in, OutputStream out) throws IOException {
        byte[] buf = new byte[65_536];
        int n;
        while ((n = in.read(buf)) != -1) {
            out.write(buf, 0, n);
        }
    }

    private static String queryDisplayName(ContentResolver resolver, Uri uri) {
        try (Cursor cursor = resolver.query(uri, new String[]{OpenableColumns.DISPLAY_NAME}, null, null, null)) {
            if (cursor != null && cursor.moveToFirst()) {
                int idx = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME);
                if (idx >= 0) {
                    String value = cursor.getString(idx);
                    if (value != null && !value.trim().isEmpty()) return value.trim();
                }
            }
        } catch (Exception ignored) { }
        String last = uri.getLastPathSegment();
        return (last == null || last.trim().isEmpty()) ? "shared-file" : last.trim();
    }

    private static long querySize(ContentResolver resolver, Uri uri) {
        try (Cursor cursor = resolver.query(uri, new String[]{OpenableColumns.SIZE}, null, null, null)) {
            if (cursor != null && cursor.moveToFirst()) {
                int idx = cursor.getColumnIndex(OpenableColumns.SIZE);
                if (idx >= 0 && !cursor.isNull(idx)) {
                    long len = cursor.getLong(idx);
                    if (len >= 0) return len;
                }
            }
        } catch (Exception ignored) { }
        try (android.content.res.AssetFileDescriptor afd = resolver.openAssetFileDescriptor(uri, "r")) {
            if (afd != null && afd.getLength() >= 0) return afd.getLength();
        } catch (Exception ignored) { }
        return -1;
    }

    private static String randomNonce() {
        byte[] bytes = new byte[16];
        SECURE_RANDOM.nextBytes(bytes);
        return hex(bytes);
    }

    private static String hmac(String secret, String value) throws Exception {
        Mac mac = Mac.getInstance("HmacSHA256");
        mac.init(new SecretKeySpec(secret.getBytes(StandardCharsets.UTF_8), "HmacSHA256"));
        return hex(mac.doFinal(value.getBytes(StandardCharsets.UTF_8)));
    }

    private static String hex(byte[] bytes) {
        StringBuilder out = new StringBuilder(bytes.length * 2);
        for (byte value : bytes) out.append(String.format(Locale.ROOT, "%02x", value & 0xff));
        return out.toString();
    }

    private static String b64Encode(String text) {
        return b64EncodeBytes(text.getBytes(StandardCharsets.UTF_8));
    }

    private static String b64EncodeBytes(byte[] bytes) {
        return Base64.encodeToString(bytes, Base64.URL_SAFE | Base64.NO_PADDING | Base64.NO_WRAP);
    }

    private static String b64Decode(String value) {
        return new String(b64DecodeBytes(value), StandardCharsets.UTF_8);
    }

    private static byte[] b64DecodeBytes(String value) {
        return Base64.decode(value, Base64.URL_SAFE | Base64.NO_PADDING | Base64.NO_WRAP);
    }

    private static String describe(Exception error) {
        return error.getMessage() == null ? error.getClass().getSimpleName() : error.getMessage();
    }
}
