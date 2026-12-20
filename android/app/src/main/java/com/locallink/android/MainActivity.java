package com.locallink.android;

import android.content.ClipData;
import android.content.ClipboardManager;
import android.content.Context;
import android.content.Intent;
import android.content.res.ColorStateList;
import android.content.res.Configuration;
import android.graphics.Color;
import android.graphics.Typeface;
import android.graphics.drawable.GradientDrawable;
import android.graphics.drawable.RippleDrawable;
import android.net.Uri;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.provider.Settings;
import android.view.Gravity;
import android.view.View;
import android.view.WindowManager;
import android.widget.Button;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;

import androidx.activity.result.ActivityResultLauncher;
import androidx.activity.result.contract.ActivityResultContracts;
import androidx.appcompat.app.AlertDialog;
import androidx.appcompat.app.AppCompatActivity;
import androidx.core.view.ViewCompat;
import androidx.core.view.WindowCompat;
import androidx.core.view.WindowInsetsControllerCompat;

import com.journeyapps.barcodescanner.ScanContract;
import com.journeyapps.barcodescanner.ScanOptions;

import java.util.ArrayList;
import java.util.Collections;
import java.util.List;

/**
 * Local-only Android companion for NearDoc:
 * QR pairing, two-way Wi-Fi file transfer, and clipboard sync.
 */
public final class MainActivity extends AppCompatActivity {
    private TextView pairedBanner;
    private TextView status;
    private Button sendFilesButton;
    private Button pauseTransferButton;
    private Button stopTransferButton;
    private Button receiveNowButton;
    private Button sendClipButton;
    private Button getClipButton;
    private Button checkConnectionButton;
    private Button unpairButton;

    private ActivityResultLauncher<ScanOptions> qrScanner;
    private ActivityResultLauncher<String[]> filePicker;

    private final Handler pollHandler = new Handler(Looper.getMainLooper());
    private boolean pollingActive = false;
    private boolean pollInFlight = false;
    private boolean uploadInFlight = false;
    private boolean uploadCancelled = false;

    private final Runnable pollTask = new Runnable() {
        @Override
        public void run() {
            if (!pollingActive) return;
            PairingClient.PairedMac mac = PairingClient.loadPaired(MainActivity.this);
            if (mac != null && !pollInFlight && !uploadInFlight) {
                pollInFlight = true;
                PairingClient.pollPending(MainActivity.this, mac, new PairingClient.PendingCallback() {
                    @Override public void onClipboardReceived(String text) {
                        runOnUiThread(() -> {
                            pollInFlight = false;
                            copyToClipboard(text);
                            String msg = "Synced Mac clipboard (" + text.length() + " chars).";
                            showStatus(msg);
                            LocalLog.add(MainActivity.this, msg);
                        });
                    }
                    @Override public void onFileReceived(String fileName) {
                        runOnUiThread(() -> {
                            pollInFlight = false;
                            String msg = "Received " + fileName + " → Downloads/NearDoc.";
                            showStatus(msg);
                            LocalLog.add(MainActivity.this, msg);
                        });
                    }
                    @Override public void onNone() {
                        runOnUiThread(() -> pollInFlight = false);
                    }
                    @Override public void onError(String message) {
                        runOnUiThread(() -> pollInFlight = false);
                    }
                });
            }
            pollHandler.postDelayed(this, 3_000);
        }
    };

    @Override
    public void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);

        qrScanner = registerForActivityResult(new ScanContract(), result -> {
            String contents = result.getContents();
            if (contents == null) {
                showStatus("QR scan cancelled.");
                return;
            }
            String[] fields = contents.trim().split("\\|", -1);
            if (fields.length != 4 || !"ND2".equals(fields[0]) || fields[1].isEmpty() || fields[3].length() < 32) {
                showStatus("That QR code is not a valid NearDoc pairing code. Generate a fresh QR on your Mac.");
                LocalLog.add(this, "Rejected unrecognized QR code");
                return;
            }
            final int port;
            try { port = Integer.parseInt(fields[2]); }
            catch (NumberFormatException error) { showStatus("The QR code has an invalid port."); return; }
            if (port < 1 || port > 65535) {
                showStatus("The QR code has an out-of-range port.");
                return;
            }

            showStatus("Pairing with Mac on your local network…");
            LocalLog.add(this, "QR pairing started for " + fields[1] + ":" + port);
            PairingClient.verify(this, fields[1], port, fields[3], (success, message) -> runOnUiThread(() -> {
                showStatus(message);
                LocalLog.add(this, message);
                refreshPairedState();
            }));
        });

        filePicker = registerForActivityResult(new ActivityResultContracts.OpenMultipleDocuments(), uris -> {
            if (uris == null || uris.isEmpty()) return;
            PairingClient.PairedMac mac = PairingClient.loadPaired(this);
            if (mac == null) {
                showStatus("Pair with your Mac first.");
                return;
            }
            sendSelectedFiles(mac, uris);
        });

        setContentView(createView());
        refreshPairedState();
        LocalLog.add(this, "NearDoc opened");
        handleShareIntent(getIntent());
    }

    @Override
    protected void onNewIntent(Intent intent) {
        super.onNewIntent(intent);
        setIntent(intent);
        handleShareIntent(intent);
    }

    private void handleShareIntent(Intent intent) {
        if (intent == null) return;
        String action = intent.getAction();
        if (!Intent.ACTION_SEND.equals(action) && !Intent.ACTION_SEND_MULTIPLE.equals(action)) return;

        PairingClient.PairedMac mac = PairingClient.loadPaired(this);
        if (mac == null) {
            showStatus("Pair with your Mac first to send shared items.");
            return;
        }

        if (Intent.ACTION_SEND.equals(action)) {
            Uri stream = intent.getParcelableExtra(Intent.EXTRA_STREAM);
            if (stream != null) {
                LocalLog.add(this, "Share Sheet: sending 1 file to " + mac.macName);
                sendSelectedFiles(mac, Collections.singletonList(stream));
                intent.setAction(null);
                return;
            }
            String sharedText = intent.getStringExtra(Intent.EXTRA_TEXT);
            if (sharedText != null && !sharedText.trim().isEmpty()) {
                String payload = sharedText.length() > 500_000 ? sharedText.substring(0, 500_000) : sharedText;
                showStatus("Sending shared text/link to " + mac.macName + "…");
                PairingClient.pushClipboard(mac, payload, (ok, msg) -> runOnUiThread(() -> {
                    showStatus(msg);
                    LocalLog.add(this, msg);
                }));
                intent.setAction(null);
            }
        } else if (Intent.ACTION_SEND_MULTIPLE.equals(action)) {
            ArrayList<Uri> streams = intent.getParcelableArrayListExtra(Intent.EXTRA_STREAM);
            if (streams != null && !streams.isEmpty()) {
                LocalLog.add(this, "Share Sheet: sending " + streams.size() + " file(s) to " + mac.macName);
                sendSelectedFiles(mac, streams);
                intent.setAction(null);
            }
        }
    }

    @Override
    protected void onResume() {
        super.onResume();
        refreshPairedState();
        pollingActive = true;
        pollHandler.removeCallbacks(pollTask);
        pollHandler.postDelayed(pollTask, 1_000);
    }

    @Override
    protected void onPause() {
        super.onPause();
        pollingActive = false;
        pollHandler.removeCallbacks(pollTask);
    }

    private void sendSelectedFiles(PairingClient.PairedMac mac, List<Uri> uris) {
        uploadInFlight = true;
        uploadCancelled = false;
        PairingClient.resetTransferControls();
        getWindow().addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
        setButtonEnabled(sendFilesButton, false);
        pauseTransferButton.setText("Pause");
        setButtonEnabled(pauseTransferButton, true);
        setButtonEnabled(stopTransferButton, true);
        sendNextFile(mac, uris, 0);
    }

    private void sendNextFile(PairingClient.PairedMac mac, List<Uri> uris, int index) {
        if (uploadCancelled || index >= uris.size()) {
            uploadInFlight = false;
            uploadCancelled = false;
            PairingClient.resetTransferControls();
            getWindow().clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
            pauseTransferButton.setText("Pause");
            setButtonEnabled(pauseTransferButton, false);
            setButtonEnabled(stopTransferButton, false);
            refreshPairedState();
            return;
        }
        showStatus("Preparing file " + (index + 1) + " of " + uris.size() + "…");
        PairingClient.sendFile(this, mac, uris.get(index), new PairingClient.ProgressCallback() {
            @Override public void onProgress(String message) {
                runOnUiThread(() -> showStatus(message));
            }
            @Override public void onComplete(boolean success, String message) {
                runOnUiThread(() -> {
                    showStatus(message);
                    LocalLog.add(MainActivity.this, message);
                    sendNextFile(mac, uris, index + 1);
                });
            }
        });
    }

    private boolean isDarkMode() {
        int mode = getResources().getConfiguration().uiMode & Configuration.UI_MODE_NIGHT_MASK;
        return mode == Configuration.UI_MODE_NIGHT_YES;
    }

    private int col(String darkHex, String lightHex) {
        return Color.parseColor(isDarkMode() ? darkHex : lightHex);
    }

    private View createView() {
        boolean dark = isDarkMode();
        int bgColor = col("#0E0E10", "#F2F2F7");
        getWindow().setStatusBarColor(bgColor);
        getWindow().setNavigationBarColor(bgColor);
        WindowInsetsControllerCompat insetsCtrl = WindowCompat.getInsetsController(getWindow(), getWindow().getDecorView());
        if (insetsCtrl != null) {
            insetsCtrl.setAppearanceLightStatusBars(!dark);
            insetsCtrl.setAppearanceLightNavigationBars(!dark);
        }

        ScrollView scroll = new ScrollView(this);
        scroll.setFillViewport(true);
        scroll.setFitsSystemWindows(true);
        scroll.setBackgroundColor(bgColor);

        LinearLayout root = new LinearLayout(this);
        root.setOrientation(LinearLayout.VERTICAL);
        root.setPadding(dp(18), dp(20), dp(18), dp(28));
        root.setBackgroundColor(bgColor);
        scroll.addView(root);

        // Hero Header
        LinearLayout header = new LinearLayout(this);
        header.setOrientation(LinearLayout.HORIZONTAL);
        header.setGravity(Gravity.CENTER_VERTICAL);

        ImageView icon = new ImageView(this);
        icon.setImageResource(R.drawable.ic_neardoc);
        icon.setBackground(roundedRect(col("#1C1C1E", "#FFFFFF"), col("#2C2C2E", "#E5E5EA"), 14));
        icon.setPadding(dp(9), dp(9), dp(9), dp(9));
        LinearLayout.LayoutParams iconLp = new LinearLayout.LayoutParams(dp(46), dp(46));
        iconLp.rightMargin = dp(12);
        header.addView(icon, iconLp);

        LinearLayout titleCol = new LinearLayout(this);
        titleCol.setOrientation(LinearLayout.VERTICAL);
        TextView title = text("NearDoc", 25, col("#FAFAFA", "#111827"));
        title.setTypeface(Typeface.DEFAULT_BOLD);
        TextView subtitle = text("Private Mac ↔ Android companion", 13, col("#9CA3AF", "#6B7280"));
        titleCol.addView(title);
        titleCol.addView(subtitle);
        header.addView(titleCol);
        root.addView(header, fullWidthParams(0));

        // Live Pairing Status Pill Card
        pairedBanner = text("Not paired with a Mac yet", 13.5f, col("#E4E4E7", "#1F2937"));
        pairedBanner.setPadding(dp(16), dp(13), dp(16), dp(13));
        pairedBanner.setLineSpacing(dp(2), 1.0f);
        root.addView(pairedBanner, fullWidthParams(16));

        // Primary CTA
        int accentBlue = col("#0A84FF", "#007AFF");
        Button scan = styledButton("Scan NearDoc QR on Mac", accentBlue, accentBlue, Color.WHITE, v -> {
            ScanOptions options = new ScanOptions();
            options.setDesiredBarcodeFormats(ScanOptions.QR_CODE);
            options.setPrompt("Scan the QR shown in NearDoc on your Mac");
            options.setBeepEnabled(false);
            options.setOrientationLocked(false);
            qrScanner.launch(options);
        });
        scan.setTypeface(Typeface.DEFAULT_BOLD);
        root.addView(scan, fullWidthParams(12));

        // Recessed Status Strip
        status = text("Ready. Pair with QR to enable Wi-Fi file transfer and clipboard sync.", 13, col("#D4D4D8", "#374151"));
        status.setPadding(dp(14), dp(11), dp(14), dp(11));
        status.setBackground(roundedRect(col("#151518", "#FFFFFF"), col("#26262C", "#E5E7EB"), 12));
        root.addView(status, fullWidthParams(10));

        // Card 1: Wi-Fi File Transfer
        int sectionHeaderColor = col("#9CA3AF", "#6B7280");
        LinearLayout transferCard = makeCard("Wi-Fi File Transfer", sectionHeaderColor);
        sendFilesButton = styledButton("Send File(s) to Mac", col("#2C2C2E", "#111827"), col("#3A3A3C", "#111827"), Color.WHITE,
            v -> filePicker.launch(new String[]{"*/*"}));
        sendFilesButton.setTypeface(Typeface.DEFAULT_BOLD);
        transferCard.addView(sendFilesButton, fullWidthParams(4));

        pauseTransferButton = secondaryButton("Pause", v -> {
            if (!uploadInFlight) return;
            boolean nextPaused = !PairingClient.isTransferPaused();
            PairingClient.setTransferPaused(nextPaused);
            pauseTransferButton.setText(nextPaused ? "Resume" : "Pause");
            if (!nextPaused) showStatus("Resuming transfer…");
        });
        setButtonEnabled(pauseTransferButton, false);

        stopTransferButton = dangerButton("Stop", v -> {
            if (!uploadInFlight) return;
            uploadCancelled = true;
            PairingClient.cancelActiveTransfer();
            showStatus("Stopping transfer…");
        });
        setButtonEnabled(stopTransferButton, false);
        transferCard.addView(twoColumnRow(pauseTransferButton, stopTransferButton), fullWidthParams(8));

        receiveNowButton = secondaryButton("Receive Pending Files & Clipboard", v -> {
            PairingClient.PairedMac mac = PairingClient.loadPaired(this);
            if (mac == null) { showStatus("Pair with your Mac first."); return; }
            showStatus("Checking " + mac.macName + " for queued items…");
            PairingClient.pollPending(this, mac, new PairingClient.PendingCallback() {
                @Override public void onClipboardReceived(String text) {
                    runOnUiThread(() -> {
                        copyToClipboard(text);
                        String msg = "Synced Mac clipboard (" + text.length() + " chars).";
                        showStatus(msg);
                        LocalLog.add(MainActivity.this, msg);
                    });
                }
                @Override public void onFileReceived(String fileName) {
                    runOnUiThread(() -> {
                        String msg = "Saved " + fileName + " to Downloads/NearDoc.";
                        showStatus(msg);
                        LocalLog.add(MainActivity.this, msg);
                    });
                }
                @Override public void onNone() {
                    runOnUiThread(() -> showStatus("Nothing queued on " + mac.macName + " right now."));
                }
                @Override public void onError(String message) {
                    runOnUiThread(() -> {
                        showStatus("Check failed: " + message);
                        LocalLog.add(MainActivity.this, "Poll failed: " + message);
                    });
                }
            });
        });
        transferCard.addView(receiveNowButton, fullWidthParams(8));
        root.addView(transferCard, fullWidthParams(14));

        // Card 2: Clipboard Sync
        LinearLayout clipCard = makeCard("Clipboard Sync", sectionHeaderColor);
        sendClipButton = secondaryButton("Send to Mac", v -> {
            PairingClient.PairedMac mac = PairingClient.loadPaired(this);
            if (mac == null) { showStatus("Pair with your Mac first."); return; }
            String clip = readFromClipboard();
            if (clip != null && !clip.isEmpty()) {
                showStatus("Sending clipboard to " + mac.macName + "…");
                PairingClient.pushClipboard(mac, clip, (ok, msg) -> runOnUiThread(() -> {
                    showStatus(msg);
                    LocalLog.add(this, msg);
                }));
                return;
            }
            Uri clipUri = readUriFromClipboard();
            if (clipUri != null) {
                showStatus("Clipboard has an image/file — sending it to " + mac.macName + "…");
                sendSelectedFiles(mac, java.util.Collections.singletonList(clipUri));
                return;
            }
            showStatus("Phone clipboard has no text or image to send.");
        });

        getClipButton = secondaryButton("Get from Mac", v -> {
            PairingClient.PairedMac mac = PairingClient.loadPaired(this);
            if (mac == null) { showStatus("Pair with your Mac first."); return; }
            showStatus("Fetching clipboard from " + mac.macName + "…");
            PairingClient.pullClipboard(mac, (ok, textOrErr) -> runOnUiThread(() -> {
                if (ok) {
                    copyToClipboard(textOrErr);
                    String msg = "Copied Mac clipboard (" + textOrErr.length() + " chars).";
                    showStatus(msg);
                    LocalLog.add(this, msg);
                } else {
                    showStatus(textOrErr);
                    LocalLog.add(this, textOrErr);
                }
            }));
        });
        clipCard.addView(twoColumnRow(sendClipButton, getClipButton), fullWidthParams(4));
        root.addView(clipCard, fullWidthParams(12));

        // Card 3: Connection & Device Tools
        LinearLayout toolsCard = makeCard("Connection & Device Tools", sectionHeaderColor);
        checkConnectionButton = secondaryButton("Check Connection", v -> {
            PairingClient.PairedMac mac = PairingClient.loadPaired(this);
            if (mac == null) { showStatus("Pair with your Mac first."); return; }
            showStatus("Pinging " + mac.macName + "…");
            PairingClient.ping(mac, (ok, msg) -> runOnUiThread(() -> {
                showStatus(msg);
                LocalLog.add(this, msg);
            }));
        });

        unpairButton = dangerButton("Unpair Mac", v -> {
            PairingClient.clearPaired(this);
            refreshPairedState();
            showStatus("Unpaired. Scan a new QR code on your Mac to reconnect.");
            LocalLog.add(this, "Unpaired from Mac");
        });
        toolsCard.addView(twoColumnRow(checkConnectionButton, unpairButton), fullWidthParams(4));

        Button notifAccess = secondaryButton("Enable Notification Sync to Mac", v -> {
            try { startActivity(new Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS)); }
            catch (Exception error) { showStatus("Could not open Notification access settings."); }
        });
        toolsCard.addView(notifAccess, fullWidthParams(8));

        Button batterySettings = secondaryButton("Keep Wi-Fi Alive (Battery Settings)", v -> {
            try {
                Intent intent = new Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                    Uri.fromParts("package", getPackageName(), null));
                startActivity(intent);
            } catch (Exception error) {
                showStatus("Could not open NearDoc battery settings.");
            }
        });
        toolsCard.addView(batterySettings, fullWidthParams(8));

        Button developer = secondaryButton("Developer Options", v -> {
            try { startActivity(new Intent(Settings.ACTION_APPLICATION_DEVELOPMENT_SETTINGS)); }
            catch (Exception error) { showStatus("Could not open Developer options."); }
        });

        Button logs = secondaryButton("Diagnostic Log", v -> new AlertDialog.Builder(this)
            .setTitle("NearDoc Log")
            .setMessage(LocalLog.read(this))
            .setPositiveButton("Close", null)
            .show());
        toolsCard.addView(twoColumnRow(developer, logs), fullWidthParams(8));
        root.addView(toolsCard, fullWidthParams(12));

        return scroll;
    }

    private void refreshPairedState() {
        PairingClient.PairedMac mac = PairingClient.loadPaired(this);
        boolean paired = mac != null;
        setButtonEnabled(sendFilesButton, paired);
        setButtonEnabled(receiveNowButton, paired);
        setButtonEnabled(sendClipButton, paired);
        setButtonEnabled(getClipButton, paired);
        setButtonEnabled(checkConnectionButton, paired);
        setButtonEnabled(unpairButton, paired);

        if (paired) {
            pairedBanner.setText("●  Paired with " + mac.macName + "\n" + mac.host + ":" + mac.port + "  ·  Auto-receiving while open");
            pairedBanner.setTextColor(col("#6EE7B7", "#065F46"));
            pairedBanner.setBackground(roundedRect(col("#12261E", "#ECFDF5"), col("#1F4736", "#A7F3D0"), 14));
        } else {
            pairedBanner.setText("●  Not paired over Wi-Fi\nKeep both devices on the same Wi-Fi, click Pair with QR on your Mac, and scan here.");
            pairedBanner.setTextColor(col("#D4D4D8", "#374151"));
            pairedBanner.setBackground(roundedRect(col("#1C1C1E", "#FFFFFF"), col("#2C2C2E", "#E5E7EB"), 14));
        }
    }

    private void copyToClipboard(String text) {
        ClipboardManager manager = (ClipboardManager) getSystemService(Context.CLIPBOARD_SERVICE);
        if (manager != null) {
            manager.setPrimaryClip(ClipData.newPlainText("NearDoc", text));
        }
    }

    private String readFromClipboard() {
        try {
            ClipboardManager manager = (ClipboardManager) getSystemService(Context.CLIPBOARD_SERVICE);
            if (manager == null || !manager.hasPrimaryClip()) return null;
            ClipData clip = manager.getPrimaryClip();
            if (clip == null || clip.getItemCount() == 0) return null;
            ClipData.Item item = clip.getItemAt(0);
            // Never call coerceToText() on image/file URIs — Android reads the whole binary into RAM and OOM-crashes.
            CharSequence seq = item.getText();
            if (seq == null) seq = item.getHtmlText();
            if (seq == null) return null;
            String text = seq.toString();
            return text.length() > 500_000 ? text.substring(0, 500_000) : text;
        } catch (Throwable error) {
            LocalLog.add(this, "Clipboard read failed: " + error.getClass().getSimpleName());
            return null;
        }
    }

    private Uri readUriFromClipboard() {
        try {
            ClipboardManager manager = (ClipboardManager) getSystemService(Context.CLIPBOARD_SERVICE);
            if (manager == null || !manager.hasPrimaryClip()) return null;
            ClipData clip = manager.getPrimaryClip();
            if (clip == null || clip.getItemCount() == 0) return null;
            return clip.getItemAt(0).getUri();
        } catch (Throwable ignored) {
            return null;
        }
    }

    private LinearLayout makeCard(String titleText, int accentColor) {
        LinearLayout card = new LinearLayout(this);
        card.setOrientation(LinearLayout.VERTICAL);
        card.setPadding(dp(15), dp(14), dp(15), dp(15));
        card.setBackground(roundedRect(col("#1C1C1E", "#FFFFFF"), col("#2C2C2E", "#E5E7EB"), 16));

        TextView header = text(titleText, 12.5f, accentColor);
        header.setTypeface(Typeface.DEFAULT_BOLD);
        header.setPadding(dp(2), 0, 0, dp(8));
        card.addView(header);
        return card;
    }

    private LinearLayout twoColumnRow(View left, View right) {
        LinearLayout row = new LinearLayout(this);
        row.setOrientation(LinearLayout.HORIZONTAL);
        LinearLayout.LayoutParams leftLp = new LinearLayout.LayoutParams(0, -2, 1f);
        leftLp.rightMargin = dp(4);
        LinearLayout.LayoutParams rightLp = new LinearLayout.LayoutParams(0, -2, 1f);
        rightLp.leftMargin = dp(4);
        row.addView(left, leftLp);
        row.addView(right, rightLp);
        return row;
    }

    private Button secondaryButton(String label, View.OnClickListener listener) {
        return styledButton(label, col("#2C2C2E", "#F3F4F6"), col("#3A3A3C", "#E5E7EB"), col("#F4F4F5", "#111827"), listener);
    }

    private Button dangerButton(String label, View.OnClickListener listener) {
        return styledButton(label, col("#2C2C2E", "#FEF2F2"), col("#4A2525", "#FECACA"), col("#FF6961", "#DC2626"), listener);
    }

    private Button styledButton(String label, int fillColor, int borderColor, int textColor, View.OnClickListener listener) {
        Button button = new Button(this);
        button.setAllCaps(false);
        button.setText(label);
        button.setTextSize(14);
        button.setTextColor(textColor);
        button.setMinimumHeight(dp(44));
        button.setPadding(dp(14), dp(10), dp(14), dp(10));
        button.setStateListAnimator(null);
        // Clear AppCompat's default Material/theme backgroundTint so our exact colors render cleanly.
        button.setBackgroundTintList(null);
        ViewCompat.setBackgroundTintList(button, null);
        GradientDrawable shape = roundedRect(fillColor, borderColor, 12);
        int ripple = isDarkMode() ? Color.parseColor("#28FFFFFF") : Color.parseColor("#18000000");
        button.setBackground(new RippleDrawable(ColorStateList.valueOf(ripple), shape, null));
        button.setOnClickListener(listener);
        return button;
    }

    private GradientDrawable roundedRect(int fillColor, int borderColor, int radiusDp) {
        GradientDrawable d = new GradientDrawable();
        d.setColor(fillColor);
        d.setCornerRadius(dp(radiusDp));
        d.setStroke(dp(1), borderColor);
        return d;
    }

    private void setButtonEnabled(Button button, boolean enabled) {
        button.setEnabled(enabled);
        button.setAlpha(enabled ? 1.0f : 0.42f);
    }

    private LinearLayout.LayoutParams fullWidthParams(int topDp) {
        LinearLayout.LayoutParams params = new LinearLayout.LayoutParams(-1, -2);
        params.topMargin = dp(topDp);
        return params;
    }

    private void showStatus(String value) { if (status != null) status.setText(value); }

    private TextView text(String value, float size, int color) {
        TextView view = new TextView(this);
        view.setText(value);
        view.setTextSize(size);
        view.setTextColor(color);
        return view;
    }

    private int dp(int value) { return Math.round(value * getResources().getDisplayMetrics().density); }
}
