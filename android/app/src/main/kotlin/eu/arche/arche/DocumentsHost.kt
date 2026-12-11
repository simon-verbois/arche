package eu.arche.arche

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.provider.DocumentsContract
import io.flutter.FlutterInjector
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.FileNotFoundException
import java.io.IOException
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

/**
 * Runs the Dart side of the document provider in a headless engine.
 *
 * The engine starts on the first request and stops after a quiet period, unless
 * uploads are still being sent.
 */
internal class DocumentsHost private constructor(private val context: Context) {
    companion object {
        private const val IDLE_MILLIS = 120_000L
        private const val START_SECONDS = 25L
        private const val CALL_SECONDS = 180L
        const val AUTHORITY_SUFFIX = ".provider"

        @Volatile private var instance: DocumentsHost? = null

        fun get(context: Context): DocumentsHost =
            instance ?: synchronized(this) {
                instance ?: DocumentsHost(context.applicationContext).also { instance = it }
            }

        /** The provider is hidden while the app lock is active or the user turned it off. */
        fun enabled(context: Context): Boolean {
            val preferences = context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
            return preferences.getBoolean("flutter.documents", true) && !preferences.getBoolean("flutter.lock", false)
        }
    }

    private val main = Handler(Looper.getMainLooper())
    private val lock = Any()
    private var engine: FlutterEngine? = null
    private var channel: MethodChannel? = null
    private var ready: CountDownLatch? = null
    private var inflight = 0
    private var busy = false
    private val authority get() = context.packageName + AUTHORITY_SUFFIX
    private val idle = Runnable { stopIfIdle() }

    fun notifyChildren(documentId: String) {
        context.contentResolver.notifyChange(DocumentsContract.buildChildDocumentsUri(authority, documentId), null)
    }

    fun notifyRoots() {
        context.contentResolver.notifyChange(DocumentsContract.buildRootsUri(authority), null)
    }

    private fun start(): CountDownLatch {
        synchronized(lock) {
            ready?.let { return it }
            val latch = CountDownLatch(1)
            ready = latch
            main.post {
                try {
                    val loader = FlutterInjector.instance().flutterLoader()
                    loader.startInitialization(context)
                    loader.ensureInitializationComplete(context, null)
                    val flutter = FlutterEngine(context)
                    flutter.plugins.add(SessionLock())
                    engine = flutter
                    MethodChannel(flutter.dartExecutor.binaryMessenger, "eu.arche/documents-host").setMethodCallHandler { call, result ->
                        hostCall(call, latch, result)
                    }
                    channel = MethodChannel(flutter.dartExecutor.binaryMessenger, "eu.arche/documents")
                    flutter.dartExecutor.executeDartEntrypoint(
                        DartExecutor.DartEntrypoint(loader.findAppBundlePath(), "package:arche/main.dart", "documentsMain")
                    )
                } catch (error: Exception) {
                    synchronized(lock) { ready = null; engine = null; channel = null }
                    latch.countDown()
                }
            }
            return latch
        }
    }

    private fun hostCall(call: MethodCall, latch: CountDownLatch, result: MethodChannel.Result) {
        when (call.method) {
            "ready" -> latch.countDown()
            "busy" -> setBusy(call.arguments == true)
            "changed" -> notifyChildren(call.argument<String>("id").orEmpty())
            "notify" -> notifyTransfer(
                context, call.argument<Int>("id") ?: 0, call.argument<String>("name").orEmpty(),
                call.argument<String>("status").orEmpty(), null
            )
            else -> {
                result.notImplemented()
                return
            }
        }
        result.success(null)
    }

    private fun setBusy(value: Boolean) {
        busy = value
        val intent = Intent(context, DocumentsUploadService::class.java)
        // Starting a foreground service can be refused while the app is in the background.
        runCatching {
            if (value) androidx.core.content.ContextCompat.startForegroundService(context, intent)
            else context.stopService(intent)
        }
        if (!value) scheduleIdle()
    }

    private fun scheduleIdle() {
        main.removeCallbacks(idle)
        main.postDelayed(idle, IDLE_MILLIS)
    }

    private fun stopIfIdle() {
        synchronized(lock) {
            if (inflight > 0 || busy) {
                scheduleIdle()
                return
            }
            channel?.setMethodCallHandler(null)
            channel = null
            engine?.destroy()
            engine = null
            ready = null
        }
    }

    /** Calls Dart and blocks the binder thread until it answers. */
    fun call(method: String, arguments: Map<String, Any?> = emptyMap(), seconds: Long = CALL_SECONDS): Any? {
        check(Looper.myLooper() != Looper.getMainLooper()) { "Provider calls must not block the main thread" }
        synchronized(lock) { inflight++ }
        main.removeCallbacks(idle)
        try {
            if (!start().await(START_SECONDS, TimeUnit.SECONDS)) throw IOException("Arche could not start")
            val done = CountDownLatch(1)
            var value: Any? = null
            var failure: Exception? = null
            main.post {
                val target = channel
                if (target == null) {
                    failure = IOException("Arche stopped")
                    done.countDown()
                    return@post
                }
                target.invokeMethod(method, arguments, object : MethodChannel.Result {
                    override fun success(result: Any?) { value = result; done.countDown() }
                    override fun error(code: String, message: String?, details: Any?) {
                        failure = failure(code, message); done.countDown()
                    }
                    override fun notImplemented() { failure = IOException("Not implemented"); done.countDown() }
                })
            }
            if (!done.await(seconds, TimeUnit.SECONDS)) throw IOException("Timed out")
            failure?.let { throw it }
            return value
        } finally {
            synchronized(lock) { inflight-- }
            scheduleIdle()
        }
    }

    fun cancel(request: Int) {
        main.post { channel?.invokeMethod("cancel", mapOf("request" to request)) }
    }

    private fun failure(code: String, message: String?): Exception = when (code) {
        "not_found" -> FileNotFoundException(message)
        "denied" -> SecurityException(message)
        "unsupported" -> UnsupportedOperationException(message)
        "exists" -> IllegalStateException(message)
        "cancelled" -> java.io.InterruptedIOException(message)
        "offline" -> IOException(context.getString(R.string.documents_offline))
        "quota" -> IOException(message ?: "Insufficient storage")
        else -> IOException(message)
    }
}
