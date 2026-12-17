package local.tvx.tvx_pro;

import android.content.Context;
import androidx.javascriptengine.IsolateStartupParameters;
import androidx.javascriptengine.JavaScriptIsolate;
import androidx.javascriptengine.JavaScriptSandbox;
import com.google.common.util.concurrent.ListenableFuture;
import io.flutter.FlutterInjector;
import io.flutter.embedding.engine.FlutterEngine;
import io.flutter.plugin.common.MethodChannel;
import java.io.IOException;
import java.io.InputStreamReader;
import java.nio.charset.StandardCharsets;
import java.util.concurrent.ArrayBlockingQueue;
import java.util.concurrent.ExecutionException;
import java.util.concurrent.RejectedExecutionException;
import java.util.concurrent.ThreadPoolExecutor;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.TimeoutException;
import org.json.JSONObject;

public final class PinePlugin {
    private static final String UNSUPPORTED = "Pine requires an updated Android System WebView with JavaScript sandbox support.";
    // AndroidX 1.0 allows a single connected sandbox per application.
    private static final ThreadPoolExecutor WORKER = new ThreadPoolExecutor(
            0, 1, 30, TimeUnit.SECONDS, new ArrayBlockingQueue<>(3));

    public static void register(FlutterEngine engine, Context context) {
        new MethodChannel(engine.getDartExecutor().getBinaryMessenger(), "tvx/pine")
                .setMethodCallHandler((call, result) -> {
                    if (!call.method.equals("run")) {
                        result.notImplemented();
                        return;
                    }
                    if (!(call.arguments instanceof String) || ((String) call.arguments).length() > 32000000) {
                        result.error("input", "Invalid or oversized Pine input.", null);
                        return;
                    }
                    try {
                        WORKER.execute(() -> run(context, (String) call.arguments, result));
                    } catch (RejectedExecutionException busy) {
                        result.error("busy", "Pine is busy. Retry after the current calculations.", null);
                    }
                });
    }

    private static void run(Context context, String input, MethodChannel.Result result) {
        try {
            if (!JavaScriptSandbox.isSupported()) {
                result.error("unsupported", UNSUPPORTED, null);
                return;
            }
            StringBuilder script = new StringBuilder("\"use strict\";\n");
            appendAsset(context, script, "pinets.min.browser.js");
            appendAsset(context, script, "runtime.js");
            script.append("runIndicator(JSON.parse(").append(JSONObject.quote(input)).append("))");
            String output;
            try (JavaScriptSandbox sandbox = connect(context)) {
                if (!sandbox.isFeatureSupported(JavaScriptSandbox.JS_FEATURE_PROMISE_RETURN)
                        || !sandbox.isFeatureSupported(JavaScriptSandbox.JS_FEATURE_ISOLATE_TERMINATION)
                        || !sandbox.isFeatureSupported(JavaScriptSandbox.JS_FEATURE_ISOLATE_MAX_HEAP_SIZE)
                        || !sandbox.isFeatureSupported(JavaScriptSandbox.JS_FEATURE_EVALUATE_WITHOUT_TRANSACTION_LIMIT)) {
                    result.error("unsupported", UNSUPPORTED, null);
                    return;
                }
                IsolateStartupParameters limits = new IsolateStartupParameters();
                limits.setMaxHeapSizeBytes(128L * 1024 * 1024);
                limits.setMaxEvaluationReturnSizeBytes(24 * 1024 * 1024);
                // Closing both resources stops execution even if the script never yields.
                try (JavaScriptIsolate isolate = sandbox.createIsolate(limits)) {
                    output = isolate.evaluateJavaScriptAsync(script.toString()).get(20, TimeUnit.SECONDS);
                }
            }
            result.success(output);
        } catch (TimeoutException timeout) {
            result.error("timeout", "Pine timed out after 20 seconds. Reduce the number of bars or simplify the indicator.", null);
        } catch (IOException missing) {
            result.error("assets", "Missing PineTS assets. Check assets/pine/ in pubspec.yaml.", null);
        } catch (Exception failure) {
            Throwable cause = failure.getCause() == null ? failure : failure.getCause();
            result.error("sandbox", "Pine sandbox failed: " + cause.getClass().getSimpleName(), null);
        }
    }

    private static JavaScriptSandbox connect(Context context)
            throws InterruptedException, ExecutionException, TimeoutException {
        ListenableFuture<JavaScriptSandbox> pending = JavaScriptSandbox.createConnectedInstanceAsync(context);
        try {
            return pending.get(5, TimeUnit.SECONDS);
        } catch (TimeoutException | InterruptedException failure) {
            // A late connection still owns the process-wide sandbox slot.
            pending.addListener(() -> {
                try {
                    pending.get().close();
                } catch (ExecutionException ignored) {
                    // No connection was created.
                } catch (InterruptedException interrupted) {
                    Thread.currentThread().interrupt();
                }
            }, Runnable::run);
            throw failure;
        }
    }

    private static void appendAsset(Context context, StringBuilder script, String name) throws IOException {
        String key = FlutterInjector.instance().flutterLoader().getLookupKeyForAsset("assets/pine/" + name);
        try (InputStreamReader reader = new InputStreamReader(context.getAssets().open(key), StandardCharsets.UTF_8)) {
            char[] buffer = new char[8192];
            int count;
            while ((count = reader.read(buffer)) != -1) script.append(buffer, 0, count);
        }
        script.append('\n');
    }
}
