package com.tood;

import android.app.Activity;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.content.res.Configuration;
import android.graphics.Color;
import android.graphics.Insets;
import android.os.Build;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.os.Parcelable;
import android.util.SparseArray;
import android.view.View;
import android.view.WindowInsets;
import android.widget.FrameLayout;
import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.HttpURLConnection;
import java.net.URL;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import org.json.JSONObject;
import org.bloodlang.ui.BloodView;

/** One full-screen Blood view. Blood itself saves the list; it only needs to know where. */
public final class MainActivity extends Activity {
    private static final int VIEW_ID = 1;
    // Same numbers as sync.blood, which decides when to sync and with what.
    private static final int SYNC_ASK = 7001, SYNC_REPLY = 7002, OPEN_TASK = 7003, LOOK = 7004, GO_BACK = 7005, PULL = 7010, HOLD = 7011;
    private final Handler clock = new Handler(Looper.getMainLooper());
    private final ExecutorService network = Executors.newSingleThreadExecutor();
    private BloodView view;
    private File outbox;
    private long remindersAt;
    private String tapped;

    @Override protected void onCreate(Bundle state) {
        super.onCreate(state);
        System.loadLibrary("app");
        view = new BloodView(this);
        view.setId(VIEW_ID);

        // BloodView restores its app from ordinary view state, under "snapshot". Ours is a path.
        String path = new File(getFilesDir(), "todo.json").getPath();
        outbox = new File(path + ".outbox");
        Bundle saved = new Bundle();
        saved.putParcelable("view", View.BaseSavedState.EMPTY_STATE);
        saved.putByteArray("snapshot", path.getBytes(StandardCharsets.UTF_8));
        SparseArray<Parcelable> states = new SparseArray<>();
        states.put(VIEW_ID, saved);
        view.restoreHierarchyState(states);

        // Keep the view clear of the system bars and the keyboard.
        FrameLayout root = new FrameLayout(this);
        root.addView(view);
        root.setOnApplyWindowInsetsListener((v, in) -> {
            if (Build.VERSION.SDK_INT >= 30) {
                Insets i = in.getInsets(WindowInsets.Type.systemBars() | WindowInsets.Type.displayCutout()
                    | WindowInsets.Type.ime());
                v.setPadding(i.left, i.top, i.right, i.bottom);
            } else {
                v.setPadding(in.getSystemWindowInsetLeft(), in.getSystemWindowInsetTop(),
                    in.getSystemWindowInsetRight(), in.getSystemWindowInsetBottom());
            }
            return in;
        });
        setContentView(root);
        new File(getFilesDir(), "todo.json.inside").delete();
        if (Build.VERSION.SDK_INT >= 33) {
            getOnBackInvokedDispatcher().registerOnBackInvokedCallback(
                android.window.OnBackInvokedDispatcher.PRIORITY_DEFAULT, this::back);
        }
        if (state == null) tapped = getIntent().getStringExtra(Reminders.TASK);
    }

    /** Before Android 13. */
    @Override public void onBackPressed() { back(); }

    /** Closes the popup or the open page; on a main page it leaves the app. */
    private void back() {
        boolean inside = false;
        try {
            byte[] said = java.nio.file.Files.readAllBytes(new File(getFilesDir(), "todo.json.inside").toPath());
            inside = said.length > 0 && said[0] == '1';
        } catch (java.io.IOException none) { }
        if (!inside || !view.postEvent(GO_BACK, new byte[0])) moveTaskToBack(true);
    }

    @Override protected void onResume() { super.onResume(); dress(); clock.post(this::sync); }
    @Override protected void onPause() { clock.removeCallbacksAndMessages(null); remind(); super.onPause(); }
    @Override protected void onDestroy() { network.shutdown(); super.onDestroy(); }

    @Override protected void onNewIntent(Intent intent) {
        super.onNewIntent(intent);
        tapped = intent.getStringExtra(Reminders.TASK);
    }

    /** The phone switched between light and dark: only the colors change, the open page stays. */
    @Override public void onConfigurationChanged(Configuration now) {
        super.onConfigurationChanged(now);
        dress();
    }

    private void dress() {
        view.setDarkStatusBarIcons(!worn());
        ((View) view.getParent()).setBackgroundColor(worn() ? Color.rgb(14, 22, 21) : Color.rgb(236, 241, 239));
        clock.removeCallbacks(look);
        look.run();
    }

    private float downX, downY;
    private boolean held;
    private final Runnable hold = () -> { held = true; hold('0', downX, downY); };

    /** Holding a task picks it up. Only Blood knows whether there is one, and then ignores the plain touches. */
    private void follow(android.view.MotionEvent e, int act) {
        if (act == android.view.MotionEvent.ACTION_DOWN) {
            held = false;
            downX = e.getX();
            downY = e.getY();
            clock.postDelayed(hold, android.view.ViewConfiguration.getLongPressTimeout());
        } else if (act == android.view.MotionEvent.ACTION_MOVE) {
            if (held) hold('1', e.getX(), e.getY());
            else if (Math.hypot(e.getX() - downX, e.getY() - downY) > android.view.ViewConfiguration.get(this).getScaledTouchSlop()) clock.removeCallbacks(hold);
        } else {
            clock.removeCallbacks(hold);
            if (held) hold(act == android.view.MotionEvent.ACTION_UP ? '2' : '3', e.getX(), e.getY());
            held = false;
        }
    }

    private void hold(char step, float x, float y) {
        int[] at = new int[2];
        view.getLocationInWindow(at);
        float dp = getResources().getDisplayMetrics().density;
        String words = step + " " + Math.round((x - at[0]) / dp) + " " + Math.round((y - at[1]) / dp);
        view.postEvent(HOLD, words.getBytes(StandardCharsets.UTF_8));
    }

    /** A tap may have changed the look in the settings; Blood writes the choice a moment later. */
    @Override public boolean dispatchTouchEvent(android.view.MotionEvent e) {
        int act = e.getActionMasked();
        follow(e, act);
        if (act == android.view.MotionEvent.ACTION_DOWN) view.postEvent(PULL, new byte[] {'1'});
        if (act == android.view.MotionEvent.ACTION_UP || act == android.view.MotionEvent.ACTION_CANCEL) {
            view.postEvent(PULL, new byte[] {'0'});
            // A pull should not wait for the next round; Blood says no if there is nothing to ask.
            clock.postDelayed(() -> view.postEvent(SYNC_ASK, null), 50);
            clock.postDelayed(this::fetch, 250);
        }
        if (act == android.view.MotionEvent.ACTION_UP) {
            boolean before = worn();
            clock.postDelayed(() -> { if (worn() != before) dress(); }, 200);
        }
        return super.dispatchTouchEvent(e);
    }

    /** Whether the app is dark: the choice in the settings (settings.blood), or else the phone's look. */
    private boolean worn() {
        try {
            String look = new String(java.nio.file.Files.readAllBytes(new File(getFilesDir(), "todo.json.look").toPath()), StandardCharsets.UTF_8);
            if (look.equals("1")) return false;
            if (look.equals("2")) return true;
        } catch (java.io.IOException e) {
            // Not written yet, so nothing was chosen.
        }
        return dark();
    }

    private boolean dark() {
        return (getResources().getConfiguration().uiMode & Configuration.UI_MODE_NIGHT_MASK) == Configuration.UI_MODE_NIGHT_YES;
    }

    private final Runnable look = this::look;

    private void look() {
        // Not queued until the view is attached.
        if (!view.postEvent(LOOK, new byte[] { (byte) (dark() ? '1' : '0') })) clock.postDelayed(look, 20);
    }

    /** Sets the alarms again when Blood has written a new list. */
    private void remind() {
        long at = Reminders.file(this).lastModified();
        if (at == remindersAt) return;
        remindersAt = at;
        int set = Reminders.set(getApplicationContext());
        String ask = "android.permission.POST_NOTIFICATIONS";
        if (set > 0 && Build.VERSION.SDK_INT >= 33 && checkSelfPermission(ask) != PackageManager.PERMISSION_GRANTED) {
            requestPermissions(new String[] { ask }, 1);
        }
    }

    private void fetch() {
        network.execute(() -> {
            if (outbox.exists()) view.postEvent(SYNC_REPLY, exchange());
        });
    }

    private void sync() {
        if (tapped != null && view.postEvent(OPEN_TASK, tapped.getBytes(StandardCharsets.UTF_8))) tapped = null;
        remind();
        fetch();
        view.postEvent(SYNC_ASK, null);
        clock.postDelayed(this::sync, 2000);
    }

    /** Sends what Blood left in the outbox. Returns the status in three digits, then the body. */
    private byte[] exchange() {
        ByteArrayOutputStream out = new ByteArrayOutputStream();
        HttpURLConnection http = null;
        try {
            JSONObject box = new JSONObject(new String(Files.readAllBytes(outbox.toPath()), StandardCharsets.UTF_8));
            http = (HttpURLConnection) new URL(box.getString("url")).openConnection();
            http.setConnectTimeout(10000);
            http.setReadTimeout(20000);
            http.setRequestMethod("POST");
            http.setDoOutput(true);
            http.setRequestProperty("Content-Type", "application/json");
            http.setRequestProperty("Authorization", "Bearer " + box.getString("token"));
            try (OutputStream body = http.getOutputStream()) {
                body.write(box.getString("body").getBytes(StandardCharsets.UTF_8));
            }
            int status = http.getResponseCode();
            out.write(String.format("%03d", status).getBytes(StandardCharsets.US_ASCII));
            if (status == 200) {
                try (InputStream in = http.getInputStream()) {
                    byte[] part = new byte[65536];
                    for (int n; (n = in.read(part)) > 0; ) out.write(part, 0, n);
                }
            }
            return out.toByteArray();
        } catch (Exception e) {
            return "000".getBytes(StandardCharsets.US_ASCII);
        } finally {
            if (http != null) http.disconnect();
            outbox.delete();
        }
    }
}
