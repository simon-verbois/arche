package eu.arche.arche

import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.ComponentName
import android.content.Context
import android.os.Handler
import android.os.Looper
import android.os.PersistableBundle
import android.util.Log
import io.flutter.FlutterInjector
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodChannel

class TransferRecoveryJob : JobService() {
    companion object {
        private const val TRANSFERS = 6101
        private const val OFFLINE = 6102
        private const val CHANNEL = "eu.arche/recovery"
        private var foregroundEngine: FlutterEngine? = null
        private var foregroundOpening = false
        private var active: TransferRecoveryJob? = null
        private val waiting = mutableListOf<MethodChannel.Result>()

        fun schedule(context: Context, pending: Boolean, offline: Boolean, wifi: Boolean) {
            val scheduler = context.getSystemService(JobScheduler::class.java)
            val component = ComponentName(context, TransferRecoveryJob::class.java)
            fun scheduleJob(id: Int, needed: Boolean) {
                val current = scheduler.getPendingJob(id)
                if (!needed) {
                    if (current != null) scheduler.cancel(id)
                    return
                }
                if (current?.extras?.getBoolean("wifi") == wifi) return
                val builder = JobInfo.Builder(id, component)
                    .setPersisted(true)
                    .setRequiredNetworkType(if (wifi) JobInfo.NETWORK_TYPE_UNMETERED else JobInfo.NETWORK_TYPE_ANY)
                    .setExtras(PersistableBundle().apply { putBoolean("wifi", wifi) })
                if (id == OFFLINE) builder.setPeriodic(15 * 60 * 1000L)
                else builder.setMinimumLatency(30_000L).setBackoffCriteria(30_000L, JobInfo.BACKOFF_POLICY_LINEAR)
                check(scheduler.schedule(builder.build()) == JobScheduler.RESULT_SUCCESS)
            }
            scheduleJob(TRANSFERS, pending)
            scheduleJob(OFFLINE, offline)
        }

        fun foregroundStarting() {
            foregroundOpening = true
            active?.requestStop()
        }

        fun foregroundAttached(engine: FlutterEngine) {
            foregroundOpening = false
            if (foregroundEngine === engine) return
            foregroundEngine = engine
            engine.addEngineLifecycleListener(object : FlutterEngine.EngineLifecycleListener {
                override fun onPreEngineRestart() {}
                override fun onEngineWillDestroy() {
                    if (foregroundEngine === engine) foregroundEngine = null
                }
            })
        }

        fun awaitForeground(result: MethodChannel.Result) {
            if (active == null) result.success(null) else waiting.add(result)
        }
    }

    private val handler = Handler(Looper.getMainLooper())
    private var engine: FlutterEngine? = null
    private var channel: MethodChannel? = null
    private var job: JobParameters? = null
    private var ready = false
    private var stopping = false
    private var stoppedBySystem = false

    override fun onStartJob(params: JobParameters): Boolean {
        if (foregroundOpening || foregroundEngine != null || active != null) {
            if (params.jobId != TRANSFERS) return false
            handler.post { jobFinished(params, true) }
            return true
        }
        active = this
        job = params
        stoppedBySystem = false
        ready = false
        stopping = false
        handler.post { startEngine() }
        return true
    }

    private fun startEngine() {
        if (stopping) {
            finish(false)
            return
        }
        try {
            val loader = FlutterInjector.instance().flutterLoader()
            loader.startInitialization(applicationContext)
            loader.ensureInitializationComplete(applicationContext, null)
            val flutter = FlutterEngine(applicationContext)
            flutter.plugins.add(SessionLock())
            engine = flutter
            channel = MethodChannel(flutter.dartExecutor.binaryMessenger, CHANNEL).apply {
                setMethodCallHandler { call, result ->
                    when (call.method) {
                        "ready" -> {
                            ready = true
                            result.success(!stopping)
                        }
                        "notify" -> {
                            notifyTransfer(this@TransferRecoveryJob, call.argument<Int>("id") ?: 0,
                                call.argument<String>("name").orEmpty(), call.argument<String>("status").orEmpty(),
                                call.argument<Int>("progress"), call.argument<Boolean>("completed") == true)
                            result.success(null)
                        }
                        "finished" -> {
                            val retry = call.argument<Boolean>("retry") == true
                            result.success(null)
                            handler.post { finish(retry) }
                        }
                        else -> result.notImplemented()
                    }
                }
            }
            flutter.dartExecutor.executeDartEntrypoint(
                DartExecutor.DartEntrypoint(
                    loader.findAppBundlePath(), "package:arche/main.dart", "transferRecoveryMain"
                )
            )
        } catch (error: Exception) {
            Log.w("ArcheRecovery", "Could not start transfer recovery", error)
            finish(true)
        }
    }

    private fun requestStop() {
        if (stopping) return
        stopping = true
        if (ready) channel?.invokeMethod("stop", null)
    }

    override fun onStopJob(params: JobParameters): Boolean {
        if (job?.jobId != params.jobId) return params.jobId == TRANSFERS
        stoppedBySystem = true
        requestStop()
        return true
    }

    private fun finish(retry: Boolean) {
        val params = job ?: return
        job = null
        channel?.setMethodCallHandler(null)
        channel = null
        engine?.destroy()
        engine = null
        if (active === this) active = null
        waiting.toList().also { waiting.clear() }.forEach { it.success(null) }
        if (!stoppedBySystem) jobFinished(params, params.jobId == TRANSFERS && (retry || stopping))
    }
}
