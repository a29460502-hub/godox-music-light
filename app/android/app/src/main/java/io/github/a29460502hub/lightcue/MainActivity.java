package io.github.a29460502hub.lightcue;

import android.content.pm.ActivityInfo;
import android.content.res.Configuration;
import android.os.Bundle;
import com.getcapacitor.BridgeActivity;

public class MainActivity extends BridgeActivity {
    @Override
    public void onCreate(Bundle savedInstanceState) {
        registerPlugin(SharedFilePlugin.class);
        super.onCreate(savedInstanceState);
        applyOrientation(getResources().getConfiguration());
    }

    // 摺疊機打開／合上、分割畫面時都會進來，重新決定方向
    @Override
    public void onConfigurationChanged(Configuration newConfig) {
        super.onConfigurationChanged(newConfig);
        applyOrientation(newConfig);
    }

    // 手機（最短邊 < 600dp，包含摺疊機的外螢幕）只能直向；
    // 平板和摺疊機打開後的大螢幕可以直向、橫向
    private void applyOrientation(Configuration c) {
        int want = c.smallestScreenWidthDp >= 600
                ? ActivityInfo.SCREEN_ORIENTATION_FULL_USER
                : ActivityInfo.SCREEN_ORIENTATION_USER_PORTRAIT;
        if (getRequestedOrientation() != want) setRequestedOrientation(want);
    }
}
