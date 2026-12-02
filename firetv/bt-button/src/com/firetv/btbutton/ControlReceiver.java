package com.firetv.btbutton;

import android.bluetooth.BluetoothA2dp;
import android.bluetooth.BluetoothAdapter;
import android.bluetooth.BluetoothDevice;
import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.os.Handler;
import android.os.Looper;
import android.util.Log;

import java.util.Set;

/** adb control for testing, results in logcat (tag BtButton):
 *  am broadcast -n com.firetv.btbutton/.ControlReceiver -a com.firetv.btbutton.STATUS
 *  ... -a com.firetv.btbutton.CONNECT | DISCONNECT | SCAN | PAIR --es address AA:BB:CC:DD:EE:FF */
public class ControlReceiver extends BroadcastReceiver {
    private static final String P = "com.firetv.btbutton.";

    @Override public void onReceive(final Context ctx, Intent intent) {
        final String action = String.valueOf(intent.getAction());
        final BluetoothAdapter ad = Bt.adapter();
        if (ad == null) { Log.i(Bt.TAG, "no Bluetooth adapter"); return; }
        final PendingResult pending = goAsync();
        final Runnable finish = new Runnable() { @Override public void run() { pending.finish(); } };

        if (action.equals(P + "STATUS")) {
            Log.i(Bt.TAG, "STATUS enabled=" + ad.isEnabled() + " saved=" + Bt.savedAddress(ctx));
            final Set<BluetoothDevice> bonded = ad.getBondedDevices();
            Bt.withA2dp(ctx, new Bt.A2dpUser() {
                @Override public void use(BluetoothA2dp a2dp) {
                    if (bonded != null) for (BluetoothDevice d : bonded) {
                        Log.i(Bt.TAG, "  paired " + Bt.name(d) + " " + d.getAddress() + " audio=" + Bt.isAudio(d)
                                + (a2dp != null && Bt.isAudio(d) ? " a2dp=" + Bt.stateName(a2dp.getConnectionState(d)) : ""));
                    }
                    BluetoothDevice hp = Bt.headphones(ctx);
                    Log.i(Bt.TAG, "  headphones=" + (hp == null ? "none" : Bt.name(hp) + " " + hp.getAddress()));
                    finish.run();
                }
            });
        } else if (action.equals(P + "CONNECT") || action.equals(P + "DISCONNECT")) {
            BluetoothDevice hp = Bt.headphones(ctx);
            if (hp == null) { Log.i(Bt.TAG, action + ": no paired headphones"); finish.run(); return; }
            if (action.endsWith("DISCONNECT")) Bt.disconnect(ctx, hp, finish); else Bt.connect(ctx, hp, finish);
        } else if (action.equals(P + "SCAN")) {
            // Discovery outlives this receiver; log what turns up for the next 15 seconds.
            final Context app = ctx.getApplicationContext();
            final BroadcastReceiver found = new BroadcastReceiver() {
                @Override public void onReceive(Context c, Intent i) {
                    BluetoothDevice d = i.getParcelableExtra(BluetoothDevice.EXTRA_DEVICE);
                    if (d != null) Log.i(Bt.TAG, "  found " + Bt.name(d) + " " + d.getAddress() + " audio=" + Bt.isAudio(d)
                            + " bond=" + d.getBondState());
                }
            };
            app.registerReceiver(found, new IntentFilter(BluetoothDevice.ACTION_FOUND));
            if (ad.isDiscovering()) ad.cancelDiscovery();
            Log.i(Bt.TAG, "SCAN started=" + ad.startDiscovery());
            new Handler(Looper.getMainLooper()).postDelayed(new Runnable() {
                @Override public void run() {
                    ad.cancelDiscovery();
                    app.unregisterReceiver(found);
                    Log.i(Bt.TAG, "SCAN done");
                }
            }, 15000);
            finish.run();
        } else if (action.equals(P + "PAIR")) {
            String address = intent.getStringExtra("address");
            if (address == null || !BluetoothAdapter.checkBluetoothAddress(address.toUpperCase())) {
                Log.i(Bt.TAG, "PAIR needs --es address AA:BB:CC:DD:EE:FF"); finish.run(); return;
            }
            BluetoothDevice d = ad.getRemoteDevice(address.toUpperCase());
            Bt.remember(ctx, d);
            ad.cancelDiscovery();
            if (d.getBondState() == BluetoothDevice.BOND_BONDED) {
                Log.i(Bt.TAG, "PAIR " + address + ": already paired, connecting");
                Bt.connect(ctx, d, finish);
            } else {
                Log.i(Bt.TAG, "PAIR " + address + ": createBond=" + d.createBond()
                        + " (the auto-connect receiver connects it once pairing completes)");
                finish.run();
            }
        } else {
            Log.i(Bt.TAG, "unknown action " + action);
            finish.run();
        }
    }
}
