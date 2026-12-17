package local.tvx.tvx_pro;

import android.content.Context;
import android.os.SystemClock;
import android.util.Log;
import io.flutter.FlutterInjector;
import io.flutter.embedding.engine.FlutterEngine;
import io.flutter.plugin.common.MethodChannel;
import java.io.File;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.nio.charset.StandardCharsets;
import java.security.SecureRandom;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.TimeUnit;
import java.util.zip.ZipEntry;
import java.util.zip.ZipInputStream;
import org.json.JSONObject;

public final class DukaNodePlugin {
    private static final String CHANNEL = "tvx/dukascopy_node";
    private static final ExecutorService WORKER = Executors.newSingleThreadExecutor();
    private static volatile boolean started;
    private static volatile boolean nativeStarted;
    private static volatile String token;
    private static volatile int port;

    private static native void startNode(String script, String runtimeDir, String token);
    private static volatile boolean nativeLoaded;

    public static void register(FlutterEngine engine, Context context) {
        new MethodChannel(engine.getDartExecutor().getBinaryMessenger(), CHANNEL)
                .setMethodCallHandler((call, result) -> {
                    if (!"start".equals(call.method)) { result.notImplemented(); return; }
                    WORKER.execute(() -> start(context, result));
                });
    }

    private static void start(Context context, MethodChannel.Result result) {
        try {
            synchronized (DukaNodePlugin.class) {
                if (!started) {
                    if (!nativeLoaded) { System.loadLibrary("nodebridge"); nativeLoaded = true; }
                    File root = new File(context.getFilesDir(), "dukascopy-node");
                    File ready = new File(root, "dukascopy-ready.json");
                    if (!nativeStarted) {
                        prepare(context, root);
                        if (ready.exists() && !ready.delete()) throw new IOException("Cannot clear stale runtime state");
                        token = randomToken();
                        startNode(new File(root, "server.cjs").getAbsolutePath(), root.getAbsolutePath(), token);
                        nativeStarted = true;
                    }
                    long deadline = SystemClock.elapsedRealtime() + TimeUnit.SECONDS.toMillis(30);
                    while (SystemClock.elapsedRealtime() < deadline) {
                        if (ready.isFile()) {
                            try {
                                JSONObject value = new JSONObject(read(ready));
                                int candidate = value.getInt("port");
                                if (candidate > 0 && health(candidate)) { port = candidate; started = true; break; }
                            } catch (Exception ignored) { }
                        }
                        Thread.sleep(100);
                    }
                    if (!started) throw new IOException("Node runtime did not become ready");
                }
            }
            result.success(new java.util.HashMap<String, Object>() {{ put("port", port); put("token", token); }});
        } catch (Exception | LinkageError error) {
            Log.e("DukaNodePlugin", "Embedded Dukascopy Node startup failed", error);
            result.error("node_start", "Embedded Dukascopy Node failed: " + error.getMessage(), null);
        }
    }

    private static void prepare(Context context, File root) throws IOException {
        if (!root.exists() && !root.mkdirs()) throw new IOException("Cannot create runtime directory");
        copyAsset(context, "assets/dukascopy/server.cjs", new File(root, "server.cjs"));
        String key = FlutterInjector.instance().flutterLoader().getLookupKeyForAsset("assets/dukascopy/node_modules.zip");
        try (InputStream raw = context.getAssets().open(key); ZipInputStream zip = new ZipInputStream(raw)) {
            ZipEntry entry;
            while ((entry = zip.getNextEntry()) != null) {
                File output = new File(root, entry.getName());
                if (!output.toPath().normalize().startsWith(root.toPath().normalize())) throw new IOException("Invalid Node asset path");
                if (entry.isDirectory()) { if (!output.mkdirs() && !output.isDirectory()) throw new IOException("Cannot create Node asset directory"); }
                else {
                    File parent = output.getParentFile();
                    if (!parent.mkdirs() && !parent.isDirectory()) throw new IOException("Cannot create Node asset directory");
                    try (FileOutputStream stream = new FileOutputStream(output)) { byte[] buffer = new byte[16384]; int count; while ((count = zip.read(buffer)) != -1) stream.write(buffer, 0, count); }
                }
                zip.closeEntry();
            }
        }
    }

    private static void copyAsset(Context context, String name, File target) throws IOException {
        String key = FlutterInjector.instance().flutterLoader().getLookupKeyForAsset(name);
        try (InputStream input = context.getAssets().open(key); FileOutputStream output = new FileOutputStream(target)) {
            byte[] buffer = new byte[16384]; int count; while ((count = input.read(buffer)) != -1) output.write(buffer, 0, count);
        }
    }

    private static String read(File file) throws IOException { return new String(java.nio.file.Files.readAllBytes(file.toPath()), StandardCharsets.UTF_8); }
    private static String randomToken() { byte[] bytes = new byte[32]; new SecureRandom().nextBytes(bytes); StringBuilder value = new StringBuilder(); for (byte b : bytes) value.append(String.format("%02x", b)); return value.toString(); }

    private static boolean health(int candidate) {
        try (java.net.Socket socket = new java.net.Socket()) {
            socket.connect(new java.net.InetSocketAddress("127.0.0.1", candidate), 500);
            socket.setSoTimeout(500);
            socket.getOutputStream().write(("GET /health HTTP/1.1\r\nHost: 127.0.0.1\r\nConnection: close\r\n\r\n").getBytes(StandardCharsets.US_ASCII));
            byte[] response = new byte[64];
            int count = socket.getInputStream().read(response);
            return count > 0 && new String(response, 0, count, StandardCharsets.US_ASCII).startsWith("HTTP/1.1 200");
        } catch (Exception ignored) { return false; }
    }
}
