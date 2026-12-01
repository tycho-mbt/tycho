package io.tycho.game;

import android.graphics.PixelFormat;
import com.google.androidgamesdk.GameActivity;

// Minimal GameActivity host. GameActivity loads the native library named by the
// android.app.lib_name meta-data (tycho_app); libtycho_app.so statically links
// the game-activity bridge, whose JNI onCreate spawns the thread calling
// android_main (window/window_android.c, TYCHO_GAMEACTIVITY build).
public class TychoGameActivity extends GameActivity {
    @Override
    protected void onSetUpWindow() {
        super.onSetUpWindow();
        // GameActivity renders into a SurfaceView behind the window; make the
        // window translucent and lift the surface so the Vulkan present shows.
        getWindow().setFormat(PixelFormat.TRANSLUCENT);
        getWindow().setBackgroundDrawableResource(android.R.color.transparent);
        mSurfaceView.setZOrderOnTop(true);
    }
}