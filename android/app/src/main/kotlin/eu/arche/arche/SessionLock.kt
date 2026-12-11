package eu.arche.arche

import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodChannel

/** Serializes secure-store transactions across the foreground and headless engines.
 * All channel callbacks and engine detachments run on the Android main thread.
 */
internal class SessionLock : FlutterPlugin {
    companion object {
        private var owner: SessionLock? = null
        private val waiting = ArrayDeque<Pair<SessionLock, MethodChannel.Result>>()

        private fun advance() {
            if (owner != null) return
            val (next, result) = waiting.removeFirstOrNull() ?: return
            owner = next
            result.success(null)
        }
    }

    private lateinit var channel: MethodChannel
    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel = MethodChannel(binding.binaryMessenger, "eu.arche/session-lock")
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "acquire" -> {
                    waiting.addLast(this to result)
                    advance()
                }
                "release" -> {
                    if (owner === this) owner = null
                    result.success(null)
                    advance()
                }
                else -> result.notImplemented()
            }
        }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel.setMethodCallHandler(null)
        waiting.removeAll { it.first === this }
        if (owner === this) owner = null
        advance()
    }
}
