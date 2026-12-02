package com.firetv.btbutton;

import android.app.Activity;
import android.bluetooth.BluetoothA2dp;
import android.bluetooth.BluetoothAdapter;
import android.bluetooth.BluetoothDevice;
import android.bluetooth.BluetoothProfile;
import android.content.BroadcastReceiver;
import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.content.res.ColorStateList;
import android.graphics.Color;
import android.graphics.Typeface;
import android.graphics.drawable.GradientDrawable;
import android.graphics.drawable.StateListDrawable;
import android.os.Bundle;
import android.util.TypedValue;
import android.view.Gravity;
import android.view.KeyEvent;
import android.view.View;
import android.widget.Button;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;
import android.widget.Toast;

import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;

/** The tile's screen: connect or disconnect the headphones, pair new ones, or open the
 *  Fire TV's Bluetooth or system settings. Built for the remote's D-pad. */
public class MainActivity extends Activity {
    private static final String SETTINGS_PKG = "com.amazon.tv.settings.v2";
    static final String BLUETOOTH_SCREEN = SETTINGS_PKG + ".tv.controllers_bluetooth_devices.ControllersAndBluetoothActivity";
    /** Fire TV settings sections that apps may open. The top-level Settings menu belongs to Amazon's
     *  home screen: with Wolf as home, opening it (android.settings.SETTINGS) makes Wolf and Settings
     *  bounce the screen between them forever, so this app never opens it. Display & Sounds,
     *  Preferences, Accessibility and My Account need a permission only Amazon's own apps have. */
    static final String[][] SETTINGS_SECTIONS = {
            {"Network", SETTINGS_PKG + ".tv.network.NetworkActivity"},
            {"Controllers & Bluetooth devices", BLUETOOTH_SCREEN},
            {"Applications", SETTINGS_PKG + ".tv.applications.ApplicationsActivity"},
            {"My Fire TV (restart, developer options, about)", SETTINGS_PKG + ".tv.device.DeviceActivity"},
            {"Search all settings", SETTINGS_PKG + ".search.SettingsSearchActivity"},
    };

    private TextView status;
    private LinearLayout buttons;
    private BluetoothA2dp a2dp;
    private boolean scanning;
    private boolean settingsMenu;
    private String pairingAddress;
    private final LinkedHashMap<String, BluetoothDevice> found = new LinkedHashMap<>();

    private final BroadcastReceiver changes = new BroadcastReceiver() {
        @Override public void onReceive(Context c, Intent i) {
            String a = i.getAction();
            BluetoothDevice d = i.getParcelableExtra(BluetoothDevice.EXTRA_DEVICE);
            if (BluetoothDevice.ACTION_FOUND.equals(a) && d != null && d.getType() != BluetoothDevice.DEVICE_TYPE_LE
                    && d.getBondState() != BluetoothDevice.BOND_BONDED) {
                found.put(d.getAddress(), d);
            } else if (BluetoothAdapter.ACTION_DISCOVERY_FINISHED.equals(a) && scanning && pairingAddress == null) {
                Bt.adapter().startDiscovery(); // keep looking until the user picks or goes back
            } else if (BluetoothDevice.ACTION_BOND_STATE_CHANGED.equals(a) && d != null
                    && d.getAddress().equalsIgnoreCase(String.valueOf(pairingAddress))) {
                int bond = i.getIntExtra(BluetoothDevice.EXTRA_BOND_STATE, -1);
                if (bond == BluetoothDevice.BOND_BONDED) {
                    pairingAddress = null;
                    stopScan();
                    Bt.remember(MainActivity.this, d);
                    connect(d);
                } else if (bond == BluetoothDevice.BOND_NONE) {
                    pairingAddress = null;
                    toast("Pairing with " + Bt.name(d) + " failed. Put them in pairing mode and try again.");
                }
            }
            refresh();
        }
    };

    @Override protected void onCreate(Bundle state) {
        super.onCreate(state);
        LinearLayout root = new LinearLayout(this);
        root.setOrientation(LinearLayout.VERTICAL);
        root.setGravity(Gravity.CENTER_VERTICAL);
        root.setBackgroundColor(Color.rgb(16, 20, 28));
        root.setPadding(dp(120), dp(48), dp(120), dp(48));

        TextView title = new TextView(this);
        title.setText("Bluetooth");
        title.setTextColor(Color.WHITE);
        title.setTypeface(Typeface.DEFAULT_BOLD);
        title.setTextSize(TypedValue.COMPLEX_UNIT_SP, 40);
        root.addView(title);

        status = new TextView(this);
        status.setTextColor(Color.rgb(190, 198, 210));
        status.setTextSize(TypedValue.COMPLEX_UNIT_SP, 22);
        status.setPadding(0, dp(8), 0, dp(24));
        root.addView(status);

        buttons = new LinearLayout(this);
        buttons.setOrientation(LinearLayout.VERTICAL);
        ScrollView scroll = new ScrollView(this);
        scroll.addView(buttons);
        root.addView(scroll, new LinearLayout.LayoutParams(LinearLayout.LayoutParams.MATCH_PARENT, 0, 1f));
        setContentView(root);
    }

    @Override protected void onResume() {
        super.onResume();
        IntentFilter f = new IntentFilter();
        f.addAction(BluetoothAdapter.ACTION_STATE_CHANGED);
        f.addAction(BluetoothAdapter.ACTION_DISCOVERY_FINISHED);
        f.addAction(BluetoothA2dp.ACTION_CONNECTION_STATE_CHANGED);
        f.addAction(BluetoothDevice.ACTION_BOND_STATE_CHANGED);
        f.addAction(BluetoothDevice.ACTION_FOUND);
        registerReceiver(changes, f);
        BluetoothAdapter ad = Bt.adapter();
        if (ad != null && ad.isEnabled()) {
            ad.getProfileProxy(getApplicationContext(), new BluetoothProfile.ServiceListener() {
                @Override public void onServiceConnected(int profile, BluetoothProfile proxy) { a2dp = (BluetoothA2dp) proxy; refresh(); }
                @Override public void onServiceDisconnected(int profile) { a2dp = null; refresh(); }
            }, BluetoothProfile.A2DP);
        }
        refresh();
    }

    @Override protected void onPause() {
        super.onPause();
        unregisterReceiver(changes);
        stopScan();
        if (a2dp != null) { Bt.adapter().closeProfileProxy(BluetoothProfile.A2DP, a2dp); a2dp = null; }
    }

    @Override public boolean onKeyDown(int keyCode, KeyEvent event) {
        if (keyCode == KeyEvent.KEYCODE_BACK && (scanning || settingsMenu)) {
            stopScan();
            settingsMenu = false;
            buttons.removeAllViews(); // back on the main menu, focus starts at the top
            refresh();
            return true;
        }
        return super.onKeyDown(keyCode, event);
    }

    private void refresh() {
        int focused = focusedIndex();
        buttons.removeAllViews();
        BluetoothAdapter ad = Bt.adapter();
        if (ad == null) {
            status.setText("This Fire TV has no Bluetooth.");
            addSettingsButtons();
            restoreFocus(focused);
            return;
        }
        if (!ad.isEnabled()) {
            status.setText("Bluetooth is off.");
            addButton("Turn Bluetooth on", new View.OnClickListener() {
                @Override public void onClick(View v) { Bt.adapter().enable(); status.setText("Turning Bluetooth on…"); }
            });
            addSettingsButtons();
            restoreFocus(focused);
            return;
        }
        if (scanning) { showScan(); restoreFocus(focused); return; }
        if (settingsMenu) { showSettingsMenu(); restoreFocus(focused); return; }

        final BluetoothDevice hp = Bt.headphones(this);
        if (hp == null) {
            status.setText("No headphones paired yet. Put your headphones in pairing mode, then choose Pair headphones.");
            addButton("Pair headphones", scanClick());
        } else {
            int s = a2dp == null ? -1 : a2dp.getConnectionState(hp);
            status.setText("Headphones: " + Bt.name(hp) + " — " + (s < 0 ? "checking…" : Bt.stateName(s)));
            if (s == BluetoothProfile.STATE_CONNECTED) {
                addButton("Disconnect " + Bt.name(hp), new View.OnClickListener() {
                    @Override public void onClick(View v) { disconnect(hp); }
                });
            } else if (s == BluetoothProfile.STATE_CONNECTING) {
                addButton("Connecting…  (choose to retry)", new View.OnClickListener() {
                    @Override public void onClick(View v) { connect(hp); }
                });
            } else {
                addButton("Connect " + Bt.name(hp), new View.OnClickListener() {
                    @Override public void onClick(View v) { connect(hp); }
                });
            }
            addButton("Pair different headphones", scanClick());
        }
        addSettingsButtons();
        restoreFocus(focused);
    }

    private void showScan() {
        if (pairingAddress != null) {
            BluetoothDevice d = found.get(pairingAddress);
            status.setText("Pairing with " + (d == null ? pairingAddress : Bt.name(d)) + "…");
        } else {
            status.setText(found.isEmpty()
                    ? "Searching… Put your headphones in pairing mode (usually: hold the power or Bluetooth button until the light flashes)."
                    : "Choose your headphones. Still searching… Press Back to stop.");
        }
        List<BluetoothDevice> audio = new ArrayList<>(), other = new ArrayList<>();
        for (BluetoothDevice d : found.values()) (Bt.isAudio(d) ? audio : other).add(d);
        audio.addAll(other);
        for (final BluetoothDevice d : audio) {
            String label = Bt.name(d) + (Bt.isAudio(d) ? "" : "  (not audio)");
            addButton(label, new View.OnClickListener() {
                @Override public void onClick(View v) {
                    Bt.adapter().cancelDiscovery();
                    pairingAddress = d.getAddress();
                    Bt.remember(MainActivity.this, d);
                    if (!d.createBond()) { pairingAddress = null; toast("Couldn't start pairing with " + Bt.name(d)); }
                    refresh();
                }
            });
        }
        addButton("Stop searching", new View.OnClickListener() {
            @Override public void onClick(View v) { stopScan(); refresh(); }
        });
    }

    private View.OnClickListener scanClick() {
        return new View.OnClickListener() {
            @Override public void onClick(View v) {
                found.clear();
                scanning = true;
                buttons.removeAllViews();
                BluetoothAdapter ad = Bt.adapter();
                if (ad.isDiscovering()) ad.cancelDiscovery();
                if (!ad.startDiscovery()) { scanning = false; toast("Couldn't start searching for devices"); }
                refresh();
            }
        };
    }

    private void stopScan() {
        scanning = false;
        BluetoothAdapter ad = Bt.adapter();
        if (ad != null && ad.isDiscovering()) ad.cancelDiscovery();
    }

    private void connect(BluetoothDevice d) {
        if (a2dp == null) { Bt.connect(this, d, null); toast("Connecting " + Bt.name(d) + "…"); return; }
        Bt.setAutoConnect(a2dp, d);
        if (!Bt.call(a2dp, "connect", d)) toast("Couldn't connect " + Bt.name(d) + ". Are they on and nearby?");
        refresh();
    }

    private void disconnect(BluetoothDevice d) {
        if (a2dp == null || !Bt.call(a2dp, "disconnect", d)) toast("Couldn't disconnect " + Bt.name(d));
        refresh();
    }

    private void addSettingsButtons() {
        addButton("Bluetooth settings", new View.OnClickListener() {
            @Override public void onClick(View v) { open(BLUETOOTH_SCREEN); }
        });
        addButton("Fire TV settings", new View.OnClickListener() {
            @Override public void onClick(View v) { settingsMenu = true; buttons.removeAllViews(); refresh(); }
        });
    }

    private void showSettingsMenu() {
        status.setText("Fire TV settings. Display & Sounds, Preferences and Accessibility only open from "
                + "Amazon's home screen; try Search all settings for those.");
        for (final String[] section : SETTINGS_SECTIONS) {
            addButton(section[0], new View.OnClickListener() {
                @Override public void onClick(View v) { open(section[1]); }
            });
        }
    }

    /** Opens one Fire TV settings screen by class name (never the generic settings action). */
    private void open(String cls) {
        // A fresh settings task, so Back returns here instead of to a settings screen left open earlier.
        // No action: some screens (Applications) close straight away when started with ACTION_MAIN.
        Intent i = new Intent().setComponent(new ComponentName(SETTINGS_PKG, cls))
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_CLEAR_TASK);
        try { startActivity(i); } catch (RuntimeException e) { toast("Couldn't open that settings screen"); }
    }

    private void addButton(String text, View.OnClickListener click) {
        Button b = new Button(this);
        b.setText(text);
        b.setAllCaps(false);
        b.setTextSize(TypedValue.COMPLEX_UNIT_SP, 22);
        b.setGravity(Gravity.START | Gravity.CENTER_VERTICAL);
        b.setPadding(dp(28), dp(14), dp(28), dp(14));
        b.setFocusable(true);
        b.setStateListAnimator(null);
        b.setTextColor(new ColorStateList(
                new int[][] {{android.R.attr.state_focused}, {}},
                new int[] {Color.rgb(16, 20, 28), Color.WHITE}));
        StateListDrawable bg = new StateListDrawable();
        bg.addState(new int[] {android.R.attr.state_focused}, rounded(Color.WHITE));
        bg.addState(new int[] {}, rounded(Color.rgb(44, 52, 66)));
        b.setBackground(bg);
        b.setOnClickListener(click);
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT);
        lp.setMargins(0, dp(6), 0, dp(6));
        buttons.addView(b, lp);
    }

    private GradientDrawable rounded(int color) {
        GradientDrawable g = new GradientDrawable();
        g.setColor(color);
        g.setCornerRadius(dp(10));
        return g;
    }

    private int focusedIndex() {
        for (int i = 0; i < buttons.getChildCount(); i++) if (buttons.getChildAt(i).hasFocus()) return i;
        return 0;
    }

    private void restoreFocus(int index) {
        int n = buttons.getChildCount();
        if (n > 0) buttons.getChildAt(Math.min(index, n - 1)).requestFocus();
    }

    private void toast(String s) { Toast.makeText(this, s, Toast.LENGTH_LONG).show(); }

    private int dp(int v) { return Math.round(v * getResources().getDisplayMetrics().density); }
}
