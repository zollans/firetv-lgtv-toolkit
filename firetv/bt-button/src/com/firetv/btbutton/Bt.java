package com.firetv.btbutton;

import android.bluetooth.BluetoothA2dp;
import android.bluetooth.BluetoothAdapter;
import android.bluetooth.BluetoothClass;
import android.bluetooth.BluetoothDevice;
import android.bluetooth.BluetoothProfile;
import android.content.Context;
import android.content.SharedPreferences;
import android.util.Log;

import java.lang.reflect.Method;
import java.util.Set;

/** Headphone helpers. A2DP connect, disconnect and setPriority are hidden APIs on Android 7
 *  (Fire OS 6); they need only BLUETOOTH_ADMIN, so they are called by reflection. */
final class Bt {
    static final String TAG = "BtButton";
    private static final String PREFS = "bt";
    private static final String KEY_ADDRESS = "headphones";
    /** BluetoothProfile.PRIORITY_AUTO_CONNECT: the system reconnects this device by itself. */
    private static final int PRIORITY_AUTO_CONNECT = 1000;

    interface A2dpUser { void use(BluetoothA2dp a2dp); }

    private Bt() {}

    static BluetoothAdapter adapter() { return BluetoothAdapter.getDefaultAdapter(); }

    /** Runs {@code user} with an A2DP proxy (null if Bluetooth is off or unavailable). */
    static void withA2dp(Context ctx, final A2dpUser user) {
        final BluetoothAdapter ad = adapter();
        if (ad == null || !ad.isEnabled()) { user.use(null); return; }
        boolean asked = ad.getProfileProxy(ctx.getApplicationContext(), new BluetoothProfile.ServiceListener() {
            @Override public void onServiceConnected(int profile, BluetoothProfile proxy) {
                BluetoothA2dp a2dp = (BluetoothA2dp) proxy;
                try { user.use(a2dp); } finally { ad.closeProfileProxy(BluetoothProfile.A2DP, a2dp); }
            }
            @Override public void onServiceDisconnected(int profile) {}
        }, BluetoothProfile.A2DP);
        if (!asked) user.use(null);
    }

    /** True for classic audio devices (headphones, headsets, speakers), not the LE remote. */
    static boolean isAudio(BluetoothDevice d) {
        BluetoothClass c = d.getBluetoothClass();
        return c != null && c.getMajorDeviceClass() == BluetoothClass.Device.Major.AUDIO_VIDEO
                && d.getType() != BluetoothDevice.DEVICE_TYPE_LE;
    }

    /** The saved headphones if still paired, else the first paired audio device, else null. */
    static BluetoothDevice headphones(Context ctx) {
        BluetoothAdapter ad = adapter();
        if (ad == null) return null;
        Set<BluetoothDevice> bonded = ad.getBondedDevices();
        if (bonded == null) return null;
        String saved = prefs(ctx).getString(KEY_ADDRESS, null);
        if (saved != null) {
            for (BluetoothDevice d : bonded) if (saved.equalsIgnoreCase(d.getAddress())) return d;
        }
        for (BluetoothDevice d : bonded) if (isAudio(d)) return d;
        return null;
    }

    static String savedAddress(Context ctx) { return prefs(ctx).getString(KEY_ADDRESS, null); }

    static void remember(Context ctx, BluetoothDevice d) {
        prefs(ctx).edit().putString(KEY_ADDRESS, d.getAddress()).apply();
    }

    static String name(BluetoothDevice d) {
        String n = d.getName();
        return n != null && !n.isEmpty() ? n : d.getAddress();
    }

    static boolean call(BluetoothA2dp a2dp, String method, BluetoothDevice d) {
        try {
            Method m = BluetoothA2dp.class.getMethod(method, BluetoothDevice.class);
            Object r = m.invoke(a2dp, d);
            return r instanceof Boolean && (Boolean) r;
        } catch (Throwable t) {
            Log.w(TAG, method + " failed", t);
            return false;
        }
    }

    static boolean setAutoConnect(BluetoothA2dp a2dp, BluetoothDevice d) {
        try {
            Method m = BluetoothA2dp.class.getMethod("setPriority", BluetoothDevice.class, int.class);
            Object r = m.invoke(a2dp, d, PRIORITY_AUTO_CONNECT);
            return r instanceof Boolean && (Boolean) r;
        } catch (Throwable t) {
            Log.w(TAG, "setPriority failed", t);
            return false;
        }
    }

    /** Marks the headphones auto-connect and connects them if they are not connected. */
    static void connect(Context ctx, final BluetoothDevice d, final Runnable done) {
        withA2dp(ctx, new A2dpUser() {
            @Override public void use(BluetoothA2dp a2dp) {
                if (a2dp == null) {
                    Log.i(TAG, "connect " + d.getAddress() + ": Bluetooth is off");
                } else {
                    boolean auto = setAutoConnect(a2dp, d);
                    int state = a2dp.getConnectionState(d);
                    boolean asked = false;
                    if (state == BluetoothProfile.STATE_DISCONNECTED) asked = call(a2dp, "connect", d);
                    Log.i(TAG, "connect " + name(d) + " " + d.getAddress() + ": state=" + state
                            + " autoConnect=" + auto + " connectRequested=" + asked);
                }
                if (done != null) done.run();
            }
        });
    }

    static void disconnect(Context ctx, final BluetoothDevice d, final Runnable done) {
        withA2dp(ctx, new A2dpUser() {
            @Override public void use(BluetoothA2dp a2dp) {
                boolean asked = a2dp != null && call(a2dp, "disconnect", d);
                Log.i(TAG, "disconnect " + name(d) + " " + d.getAddress() + ": requested=" + asked);
                if (done != null) done.run();
            }
        });
    }

    /** Connects the saved headphones if any; used after boot and by the auto-connect receiver. */
    static void autoConnect(Context ctx, Runnable done) {
        BluetoothDevice d = headphones(ctx);
        if (d == null) { Log.i(TAG, "autoConnect: no paired headphones"); if (done != null) done.run(); return; }
        connect(ctx, d, done);
    }

    static String stateName(int s) {
        switch (s) {
            case BluetoothProfile.STATE_CONNECTED: return "connected";
            case BluetoothProfile.STATE_CONNECTING: return "connecting";
            case BluetoothProfile.STATE_DISCONNECTING: return "disconnecting";
            default: return "not connected";
        }
    }

    private static SharedPreferences prefs(Context ctx) {
        return ctx.getApplicationContext().getSharedPreferences(PREFS, Context.MODE_PRIVATE);
    }
}
