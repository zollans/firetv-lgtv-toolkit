package com.firetv.btbutton;

import android.bluetooth.BluetoothAdapter;
import android.bluetooth.BluetoothDevice;
import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;

/** Reconnects the saved headphones: after boot, when Bluetooth turns on, when the headphones
 *  link up on their own (power-on), and when a pairing with them completes. */
public class AutoConnectReceiver extends BroadcastReceiver {
    @Override public void onReceive(Context ctx, Intent intent) {
        String action = intent.getAction();
        if (action == null) return;
        BluetoothDevice target = Bt.headphones(ctx);
        BluetoothDevice dev = intent.getParcelableExtra(BluetoothDevice.EXTRA_DEVICE);

        switch (action) {
            case Intent.ACTION_BOOT_COMPLETED:
                break;
            case BluetoothAdapter.ACTION_STATE_CHANGED:
                if (intent.getIntExtra(BluetoothAdapter.EXTRA_STATE, -1) != BluetoothAdapter.STATE_ON) return;
                break;
            case BluetoothDevice.ACTION_ACL_CONNECTED:
                if (dev == null || target == null || !dev.getAddress().equalsIgnoreCase(target.getAddress())) return;
                break;
            case BluetoothDevice.ACTION_BOND_STATE_CHANGED:
                if (dev == null || intent.getIntExtra(BluetoothDevice.EXTRA_BOND_STATE, -1) != BluetoothDevice.BOND_BONDED) return;
                // A pairing started from this app (or any audio device paired in Fire TV settings)
                // becomes the headphones the button controls.
                if (!dev.getAddress().equalsIgnoreCase(String.valueOf(Bt.savedAddress(ctx))) && !Bt.isAudio(dev)) return;
                Bt.remember(ctx, dev);
                target = dev;
                break;
            default:
                return;
        }
        if (target == null) return;
        final PendingResult pending = goAsync();
        Bt.connect(ctx, target, new Runnable() { @Override public void run() { pending.finish(); } });
    }
}
