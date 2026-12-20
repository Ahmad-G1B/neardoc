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
    private LinearLayout transferControlsRow;
    private Button pauseTransferButton;
    private Button stopTransferButton;
    private Button receiveNowButton;
    private Button sendClipButton;
    private Button getClipButton;
    private View checkConnectionRow;
    private View unpairRow;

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
        setViewEnabled(sendFilesButton, false);
        pauseTransferButton.setText("Pause");
        transferControlsRow.setVisibility(View.VISIBLE);
        sendNextFile(mac, uris, 0);
    }

    private void sendNextFile(PairingClient.PairedMac mac, List<Uri> uris, int index) {
        if (uploadCancelled || index >= uris.size()) {
            uploadInFlight = false;
            uploadCancelled = false;
            PairingClient.resetTransferControls();
            getWindow().clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
            pauseTransferButton.setText("Pause");
            transferControlsRow.setVisibility(View.GONE);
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
        int bgColor = col("#000000", "#F2F2F7");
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
        root.setPadding(dp(18), dp(18), dp(18), dp(28));
        root.setBackgroundColor(bgColor);
        scroll.addView(root);

        // Compact Hero Header with inline Pair QR pill
        LinearLayout header = new LinearLayout(this);
        header.setOrientation(LinearLayout.HORIZONTAL);
        header.setGravity(Gravity.CENTER_VERTICAL);

        ImageView icon = new ImageView(this);
        icon.setImageResource(R.drawable.ic_neardoc);
        icon.setBackground(solidRounded(col("#17171B", "#FFFFFF"), 14));
        icon.setPadding(dp(8), dp(8), dp(8), dp(8));
        LinearLayout.LayoutParams iconLp = new LinearLayout.LayoutParams(dp(44), dp(44));
        iconLp.rightMargin = dp(12);
        header.addView(icon, iconLp);

        LinearLayout titleCol = new LinearLayout(this);
        titleCol.setOrientation(LinearLayout.VERTICAL);
        TextView title = text("NearDoc", 23, col("#FFFFFF", "#111827"));
        title.setTypeface(Typeface.DEFAULT_BOLD);
        pairedBanner = text("● Not paired", 12.5f, col("#8E8E93", "#6B7280"));
        titleCol.addView(title);
        titleCol.addView(pairedBanner);
        header.addView(titleCol, new LinearLayout.LayoutParams(0, -2, 1f));

        Button scanPill = pillButton("Pair QR", col("#1C2A44", "#E8F0FE"), col("#60A5FA", "#1D4ED8"), 18, v -> {
            ScanOptions options = new ScanOptions();
            options.setDesiredBarcodeFormats(ScanOptions.QR_CODE);
            options.setPrompt("Scan the QR shown in NearDoc on your Mac");
            options.setBeepEnabled(false);
            options.setOrientationLocked(false);
            qrScanner.launch(options);
        });
        scanPill.setMinimumHeight(dp(36));
        scanPill.setPadding(dp(16), dp(6), dp(16), dp(6));
        scanPill.setTextSize(13);
        scanPill.setTypeface(Typeface.DEFAULT_BOLD);
        header.addView(scanPill);
        root.addView(header, fullWidthParams(0));

        // Hero Action Card (borderless One UI surface)
        LinearLayout heroCard = makeSurfaceCard(16);

        sendFilesButton = pillButton("Send File(s) to Mac", col("#2F7CF6", "#007AFF"), Color.WHITE, 15, v ->
            filePicker.launch(new String[]{"*/*"}));
        sendFilesButton.setMinimumHeight(dp(50));
        sendFilesButton.setTextSize(15.5f);
        sendFilesButton.setTypeface(Typeface.DEFAULT_BOLD);
        heroCard.addView(sendFilesButton, fullWidthParams(0));

        // Active transfer controls (only visible while sending)
        pauseTransferButton = tileButton("Pause", v -> {
            if (!uploadInFlight) return;
            boolean nextPaused = !PairingClient.isTransferPaused();
            PairingClient.setTransferPaused(nextPaused);
            pauseTransferButton.setText(nextPaused ? "Resume" : "Pause");
            if (!nextPaused) showStatus("Resuming transfer…");
        });
        stopTransferButton = pillButton("Stop", col("#2E1A1E", "#FEE2E2"), col("#FF6961", "#DC2626"), 13, v -> {
            if (!uploadInFlight) return;
            uploadCancelled = true;
            PairingClient.cancelActiveTransfer();
            showStatus("Stopping transfer…");
        });
        transferControlsRow = twoColumnRow(pauseTransferButton, stopTransferButton);
        transferControlsRow.setVisibility(View.GONE);
        heroCard.addView(transferControlsRow, fullWidthParams(10));

        sendClipButton = tileButton("Send Clipboard", v -> {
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

        getClipButton = tileButton("Get Clipboard", v -> {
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
        heroCard.addView(twoColumnRow(sendClipButton, getClipButton), fullWidthParams(10));

        receiveNowButton = tileButton("Receive Pending from Mac", v -> {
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
        heroCard.addView(receiveNowButton, fullWidthParams(10));
        root.addView(heroCard, fullWidthParams(18));

        // Understated Live Status Line
        status = text("Ready. Tap Pair QR to connect with your Mac.", 12.5f, col("#8E8E93", "#6B7280"));
        status.setPadding(dp(8), dp(10), dp(8), dp(4));
        root.addView(status, fullWidthParams(0));

        // One UI / iOS Grouped Settings Card
        TextView toolsHeader = text("CONNECTION & TOOLS", 11.5f, col("#8E8E93", "#6B7280"));
        toolsHeader.setTypeface(Typeface.DEFAULT_BOLD);
        toolsHeader.setPadding(dp(10), dp(14), dp(10), dp(6));
        root.addView(toolsHeader, fullWidthParams(0));

        LinearLayout settingsCard = makeSurfaceCard(0);
        settingsCard.setPadding(0, dp(4), 0, dp(4));

        checkConnectionRow = settingsRow("Check Mac Connection", col("#F4F4F5", "#111827"), true, v -> {
            PairingClient.PairedMac mac = PairingClient.loadPaired(this);
            if (mac == null) { showStatus("Pair with your Mac first."); return; }
            showStatus("Pinging " + mac.macName + "…");
            PairingClient.ping(mac, (ok, msg) -> runOnUiThread(() -> {
                showStatus(msg);
                LocalLog.add(this, msg);
            }));
        });
        settingsCard.addView(checkConnectionRow);
        settingsCard.addView(hairlineDivider());

        settingsCard.addView(settingsRow("Notification Sync to Mac", col("#F4F4F5", "#111827"), true, v -> {
            try { startActivity(new Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS)); }
            catch (Exception error) { showStatus("Could not open Notification access settings."); }
        }));
        settingsCard.addView(hairlineDivider());

        settingsCard.addView(settingsRow("Keep Wi-Fi Alive (Battery)", col("#F4F4F5", "#111827"), true, v -> {
            try {
                Intent intent = new Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                    Uri.fromParts("package", getPackageName(), null));
                startActivity(intent);
            } catch (Exception error) {
                showStatus("Could not open NearDoc battery settings.");
            }
        }));
        settingsCard.addView(hairlineDivider());

        settingsCard.addView(settingsRow("Developer Options (USB)", col("#F4F4F5", "#111827"), true, v -> {
            try { startActivity(new Intent(Settings.ACTION_APPLICATION_DEVELOPMENT_SETTINGS)); }
            catch (Exception error) { showStatus("Could not open Developer options."); }
        }));
        settingsCard.addView(hairlineDivider());

        settingsCard.addView(settingsRow("Diagnostic Log", col("#F4F4F5", "#111827"), true, v -> new AlertDialog.Builder(this)
            .setTitle("NearDoc Log")
            .setMessage(LocalLog.read(this))
            .setPositiveButton("Close", null)
            .show()));
        settingsCard.addView(hairlineDivider());

        unpairRow = settingsRow("Unpair Mac", col("#FF6961", "#DC2626"), false, v -> {
            PairingClient.clearPaired(this);
            refreshPairedState();
            showStatus("Unpaired. Tap Pair QR to reconnect.");
            LocalLog.add(this, "Unpaired from Mac");
        });
        settingsCard.addView(unpairRow);
        root.addView(settingsCard, fullWidthParams(0));

        return scroll;
    }

    private void refreshPairedState() {
        PairingClient.PairedMac mac = PairingClient.loadPaired(this);
        boolean paired = mac != null;
        setViewEnabled(sendFilesButton, paired && !uploadInFlight);
        setViewEnabled(receiveNowButton, paired);
        setViewEnabled(sendClipButton, paired);
        setViewEnabled(getClipButton, paired);
        setViewEnabled(checkConnectionRow, paired);
        setViewEnabled(unpairRow, paired);

        if (paired) {
            pairedBanner.setText("●  " + mac.macName + "  ·  " + mac.host);
            pairedBanner.setTextColor(col("#34D399", "#059669"));
        } else {
            pairedBanner.setText("●  Not paired over Wi-Fi");
            pairedBanner.setTextColor(col("#8E8E93", "#6B7280"));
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

    private LinearLayout makeSurfaceCard(int padDp) {
        LinearLayout card = new LinearLayout(this);
        card.setOrientation(LinearLayout.VERTICAL);
        if (padDp > 0) card.setPadding(dp(padDp), dp(padDp), dp(padDp), dp(padDp));
        card.setBackground(solidRounded(col("#17171B", "#FFFFFF"), 20));
        return card;
    }

    private View settingsRow(String label, int textColor, boolean showChevron, View.OnClickListener listener) {
        LinearLayout row = new LinearLayout(this);
        row.setOrientation(LinearLayout.HORIZONTAL);
        row.setGravity(Gravity.CENTER_VERTICAL);
        row.setMinimumHeight(dp(50));
        row.setPadding(dp(18), dp(12), dp(18), dp(12));
        row.setClickable(true);
        row.setFocusable(true);
        int ripple = isDarkMode() ? Color.parseColor("#1FFFFFFF") : Color.parseColor("#12000000");
        row.setBackground(new RippleDrawable(ColorStateList.valueOf(ripple), null, solidRounded(Color.WHITE, 12)));

        TextView title = text(label, 15, textColor);
        row.addView(title, new LinearLayout.LayoutParams(0, -2, 1f));

        if (showChevron) {
            TextView chevron = text("›", 20, col("#52525B", "#9CA3AF"));
            row.addView(chevron);
        }
        row.setOnClickListener(listener);
        return row;
    }

    private View hairlineDivider() {
        View line = new View(this);
        line.setBackgroundColor(col("#26262C", "#E5E7EB"));
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(-1, Math.max(1, dp(1) / 2));
        lp.leftMargin = dp(18);
        lp.rightMargin = dp(18);
        line.setLayoutParams(lp);
        return line;
    }

    private LinearLayout twoColumnRow(View left, View right) {
        LinearLayout row = new LinearLayout(this);
        row.setOrientation(LinearLayout.HORIZONTAL);
        LinearLayout.LayoutParams leftLp = new LinearLayout.LayoutParams(0, -2, 1f);
        leftLp.rightMargin = dp(5);
        LinearLayout.LayoutParams rightLp = new LinearLayout.LayoutParams(0, -2, 1f);
        rightLp.leftMargin = dp(5);
        row.addView(left, leftLp);
        row.addView(right, rightLp);
        return row;
    }

    private Button tileButton(String label, View.OnClickListener listener) {
        return pillButton(label, col("#24242A", "#F3F4F6"), col("#F4F4F5", "#111827"), 13, listener);
    }

    private Button pillButton(String label, int fillColor, int textColor, int radiusDp, View.OnClickListener listener) {
        Button button = new Button(this);
        button.setAllCaps(false);
        button.setText(label);
        button.setTextSize(14);
        button.setTextColor(textColor);
        button.setMinimumHeight(dp(44));
        button.setPadding(dp(14), dp(10), dp(14), dp(10));
        button.setStateListAnimator(null);
        button.setBackgroundTintList(null);
        ViewCompat.setBackgroundTintList(button, null);
        GradientDrawable shape = solidRounded(fillColor, radiusDp);
        int ripple = isDarkMode() ? Color.parseColor("#26FFFFFF") : Color.parseColor("#16000000");
        button.setBackground(new RippleDrawable(ColorStateList.valueOf(ripple), shape, null));
        button.setOnClickListener(listener);
        return button;
    }

    private GradientDrawable solidRounded(int fillColor, int radiusDp) {
        GradientDrawable d = new GradientDrawable();
        d.setColor(fillColor);
        d.setCornerRadius(dp(radiusDp));
        return d;
    }

    private void setViewEnabled(View view, boolean enabled) {
        view.setEnabled(enabled);
        view.setAlpha(enabled ? 1.0f : 0.38f);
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
