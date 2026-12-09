package io.github.a29460502hub.lightcue;

import android.content.Intent;
import android.net.Uri;
import android.util.Base64;
import com.getcapacitor.JSObject;
import com.getcapacitor.Plugin;
import com.getcapacitor.PluginCall;
import com.getcapacitor.PluginMethod;
import com.getcapacitor.annotation.CapacitorPlugin;
import java.io.ByteArrayOutputStream;
import java.io.InputStream;

/** 接收從其他 App「分享」或「開啟方式」傳進來的 GodoxLight.db，交給網頁讀取。 */
@CapacitorPlugin(name = "SharedFile")
public class SharedFilePlugin extends Plugin {
    private Uri pending;

    @Override
    public void load() { pending = uriOf(getActivity().getIntent()); }

    @Override
    protected void handleOnNewIntent(Intent intent) {
        super.handleOnNewIntent(intent);
        Uri u = uriOf(intent);
        if (u != null) { pending = u; notifyListeners("file", new JSObject()); }
    }

    private static Uri uriOf(Intent i) {
        if (i == null) return null;
        if (Intent.ACTION_SEND.equals(i.getAction())) {
            Object o = i.getParcelableExtra(Intent.EXTRA_STREAM);
            return o instanceof Uri ? (Uri) o : null;
        }
        if (Intent.ACTION_VIEW.equals(i.getAction())) return i.getData();
        return null;
    }

    @PluginMethod
    public void take(PluginCall call) {
        Uri u = pending; pending = null;
        JSObject r = new JSObject();
        if (u == null) { call.resolve(r); return; }
        try (InputStream in = getContext().getContentResolver().openInputStream(u)) {
            ByteArrayOutputStream out = new ByteArrayOutputStream();
            byte[] buf = new byte[65536]; int n; long total = 0;
            while ((n = in.read(buf)) > 0) { out.write(buf, 0, n); total += n; if (total > 64L * 1024 * 1024) throw new Exception("檔案太大"); }
            r.put("data", Base64.encodeToString(out.toByteArray(), Base64.NO_WRAP));
            call.resolve(r);
        } catch (Exception e) { call.reject("讀不到分享的檔案：" + e.getMessage()); }
    }
}
