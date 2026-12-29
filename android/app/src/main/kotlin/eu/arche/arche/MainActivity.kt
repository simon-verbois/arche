package eu.arche.arche

import android.app.Activity
import android.content.ClipData
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.ParcelFileDescriptor
import android.provider.DocumentsContract
import android.provider.OpenableColumns
import android.provider.Settings
import androidx.core.content.FileProvider
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import com.ryanheise.audioservice.AudioServiceFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.IOException
import java.util.concurrent.Executors

class MainActivity : AudioServiceFragmentActivity() {
    private data class PendingDownload(val name: String, val mime: String, val result: MethodChannel.Result)
    private data class DownloadTarget(val descriptor: ParcelFileDescriptor, val uri: Uri) {
        val output = java.io.FileOutputStream(descriptor.fileDescriptor)
    }

    companion object {
        private const val SCAN_DOCUMENT_REQUEST = 73
        private const val MAX_INCOMING_FILES = 50
        private const val MAX_INCOMING_FILE_BYTES = 2L * 1024 * 1024 * 1024
        private const val MAX_INCOMING_TOTAL_BYTES = 2L * 1024 * 1024 * 1024
    }

    private val worker = Executors.newSingleThreadExecutor()
    private var channel: MethodChannel? = null
    private var export: Pair<File, MethodChannel.Result>? = null
    private var pendingShare: Intent? = null
    private var pendingUpdate = false
    private var pendingDownload: PendingDownload? = null
    private var pendingScan: MethodChannel.Result? = null
    private val downloads = mutableMapOf<Int, DownloadTarget>()
    private var nextDownloadId = 1

    private fun scanDocument(result: MethodChannel.Result) {
        check(pendingScan == null)
        // The local scanner works even when Play Services cannot load its scanner.
        val intent = Intent(this, DocumentScanActivity::class.java)
        pendingScan = result
        try {
            startActivityForResult(intent, SCAN_DOCUMENT_REQUEST)
        } catch (error: Exception) {
            pendingScan = null
            throw error
        }
    }

    private fun finishDocumentScan(resultCode: Int, data: Intent?) {
        val result = pendingScan ?: return
        pendingScan = null
        val error = data?.getStringExtra(DocumentScanActivity.ERROR)
        if (error != null) {
            result.error("scan", error, null)
        } else {
            result.success(data?.getStringExtra(DocumentScanActivity.PDF_PATH))
        }
    }

    private fun stageImportDirectory(tree: Uri, result: MethodChannel.Result) {
        worker.execute {
            var staging: File? = null
            try {
                val root = DocumentsContract.getTreeDocumentId(tree)
                val document = DocumentsContract.buildDocumentUriUsingTree(tree, root)
                val rootName = contentResolver.query(
                    document,
                    arrayOf(DocumentsContract.Document.COLUMN_DISPLAY_NAME),
                    null, null, null
                )?.use { cursor ->
                    if (cursor.moveToFirst()) cursor.getString(0) else null
                } ?: throw IOException("Folder name unavailable")
                val temporary = File(cacheDir, "folder-import-${java.util.UUID.randomUUID()}")
                if (!temporary.mkdir()) throw IOException("Could not stage folder")
                staging = temporary
                val directory = importChild(temporary, rootName)
                copyImportTree(tree, root, directory, mutableSetOf())
                runOnUiThread { result.success(directory.path) }
            } catch (error: Exception) {
                staging?.deleteRecursively()
                runOnUiThread { result.error("folderImport", error.localizedMessage, null) }
            }
        }
    }

    private fun importChild(parent: File, name: String): File {
        if (name.isBlank() || name == "." || name == ".." ||
            name.any { it == '/' || it == '\\' || it.code < 32 }) {
            throw IOException("Invalid document name")
        }
        return File(parent, name)
    }

    private fun copyImportTree(tree: Uri, id: String, directory: File, ancestors: MutableSet<String>) {
        if (!ancestors.add(id) || !directory.mkdir()) throw IOException("Could not stage folder")
        val children = DocumentsContract.buildChildDocumentsUriUsingTree(tree, id)
        val columns = arrayOf(
            DocumentsContract.Document.COLUMN_DOCUMENT_ID,
            DocumentsContract.Document.COLUMN_DISPLAY_NAME,
            DocumentsContract.Document.COLUMN_MIME_TYPE
        )
        val entries = contentResolver.query(children, columns, null, null, null)?.use { cursor ->
            buildList<Triple<String, String, String>> {
                while (cursor.moveToNext()) {
                    add(Triple(cursor.getString(0), cursor.getString(1), cursor.getString(2)))
                }
            }
        } ?: throw IOException("Could not read folder")
        for ((childId, name, mime) in entries) {
            val child = importChild(directory, name)
            if (mime == DocumentsContract.Document.MIME_TYPE_DIR) {
                copyImportTree(tree, childId, child, ancestors)
            } else {
                if (!child.createNewFile()) throw IOException("Duplicate document name")
                val uri = DocumentsContract.buildDocumentUriUsingTree(tree, childId)
                val source = contentResolver.openInputStream(uri) ?: throw IOException("Could not read document")
                source.use { input -> child.outputStream().use { input.copyTo(it) } }
            }
        }
        ancestors.remove(id)
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        configureNotifications(this)
        pendingShare = intent.takeIf { isShare(it) }
        pendingUpdate = intent.getBooleanExtra(EXTRA_OPEN_UPDATE, false)
        TransferRecoveryJob.foregroundStarting()
        val engine = com.ryanheise.audioservice.AudioServicePlugin.getFlutterEngine(this)
        if (!engine.plugins.has(SessionLock::class.java)) engine.plugins.add(SessionLock())
        TransferRecoveryJob.foregroundAttached(engine)
        MethodChannel(engine.dartExecutor.binaryMessenger, "eu.arche/startup").setMethodCallHandler { call, result ->
            if (call.method == "awaitTransferRecovery") TransferRecoveryJob.awaitForeground(result)
            else result.notImplemented()
        }
        super.onCreate(savedInstanceState)
        WindowCompat.setDecorFitsSystemWindows(window, false)
        preferHighRefreshRate()
    }

    // Android may leave a Flutter app at 60 Hz on a faster screen unless it
    // asks. The system setting still wins when the user limits the screen.
    @Suppress("DEPRECATION")
    private fun preferHighRefreshRate() {
        val screen = windowManager.defaultDisplay
        val current = screen.mode
        val fastest = screen.supportedModes
            .filter { it.physicalWidth == current.physicalWidth && it.physicalHeight == current.physicalHeight }
            .maxByOrNull { it.refreshRate } ?: return
        window.attributes = window.attributes.apply { preferredDisplayModeId = fastest.modeId }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        TransferRecoveryJob.foregroundAttached(flutterEngine)
        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "eu.arche/files")
        channel?.setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "readerFullscreen" -> {
                        val controller = WindowCompat.getInsetsController(window, window.decorView)
                        val bars = WindowInsetsCompat.Type.systemBars()
                        if (call.argument<Boolean>("enabled") == true) {
                            controller.systemBarsBehavior = WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
                            controller.hide(bars)
                        } else {
                            controller.show(bars)
                        }
                        result.success(null)
                    }
                    "documentsChanged" -> {
                        DocumentsHost.get(this).notifyRoots()
                        result.success(null)
                    }
                    "takeUpdateTap" -> {
                        result.success(pendingUpdate)
                        pendingUpdate = false
                    }
                    "hasIncoming" -> result.success(pendingShare != null)
                    "incoming" -> readShare(result)
                    "scanDocument" -> scanDocument(result)
                    "stageImportDirectory" -> stageImportDirectory(
                        Uri.parse(requireNotNull(call.argument<String>("uri"))),
                        result
                    )
                    "scheduleTransferRecovery" -> {
                        TransferRecoveryJob.schedule(
                            this,
                            call.argument<Boolean>("pending") == true,
                            call.argument<Boolean>("offline") == true,
                            call.argument<Boolean>("wifi") == true
                        )
                        result.success(null)
                    }
                    "downloadDocument" -> {
                        createDownloadDocument(
                            call.argument<String>("name")!!,
                            call.argument<String>("mime") ?: "application/octet-stream",
                            result
                        )
                    }
                    "writeDownload" -> {
                        val target = requireNotNull(downloads[call.argument<Int>("id")!!])
                        val data = requireNotNull(call.argument<ByteArray>("data"))
                        // One worker keeps blocks in order and off the UI thread.
                        worker.execute {
                            try {
                                target.output.write(data)
                                runOnUiThread { result.success(null) }
                            } catch (error: Exception) {
                                runOnUiThread { result.error("download", error.localizedMessage, null) }
                            }
                        }
                    }
                    "syncDownload" -> {
                        val target = requireNotNull(downloads[call.argument<Int>("id")!!])
                        worker.execute {
                            try {
                                target.output.flush()
                                target.descriptor.fileDescriptor.sync()
                                runOnUiThread { result.success(null) }
                            } catch (error: Exception) {
                                runOnUiThread { result.error("download", error.localizedMessage, null) }
                            }
                        }
                    }
                    "closeDownload" -> {
                        val id = call.argument<Int>("id")!!
                        val target = downloads.remove(id)
                        if (target != null) {
                            runCatching { target.descriptor.close() }
                            if (call.argument<Boolean>("keep") != true) {
                                // A document URI is removed through DocumentsContract; a raw delete is unsupported.
                                runCatching { DocumentsContract.deleteDocument(contentResolver, target.uri) }
                            }
                        }
                        result.success(null)
                    }
                    "installApk" -> {
                        val file = privateFile(call.argument<String>("path")!!)
                        require(file.name.endsWith(".apk") && file.parentFile?.name == "updates")
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && !packageManager.canRequestPackageInstalls()) {
                            // The user must first allow Arche to install apps; the screen comes back here.
                            startActivity(Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:$packageName")))
                            result.success("permission")
                        } else {
                            val uri = fileUri(file)
                            startActivity(Intent(Intent.ACTION_VIEW).apply {
                                setDataAndType(uri, "application/vnd.android.package-archive")
                                clipData = ClipData.newRawUri(file.name, uri)
                                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                            })
                            result.success("started")
                        }
                    }
                    "document" -> {
                        val file = privateFile(call.argument<String>("path")!!)
                        val mime = call.argument<String>("mime") ?: "application/octet-stream"
                        when (call.argument<String>("mode")) {
                            "export" -> createDocument(file, mime, result)
                            "share" -> {
                                val uri = fileUri(file)
                                startActivity(Intent.createChooser(Intent(Intent.ACTION_SEND).apply {
                                    type = mime
                                    putExtra(Intent.EXTRA_STREAM, uri)
                                    clipData = ClipData.newRawUri(file.name, uri)
                                    addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                                }, null))
                                result.success(true)
                            }
                            else -> {
                                val uri = fileUri(file)
                                val edit = call.argument<String>("mode") == "edit"
                                val view = Intent(if (edit) Intent.ACTION_EDIT else Intent.ACTION_VIEW).apply {
                                    setDataAndType(uri, mime)
                                    clipData = ClipData.newRawUri(file.name, uri)
                                    addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                                    if (edit) addFlags(Intent.FLAG_GRANT_WRITE_URI_PERMISSION)
                                    call.argument<String>("app")?.let { setPackage(it) }
                                }
                                startActivity(if (edit || call.argument<String>("mode") == "choose") {
                                    Intent.createChooser(view, null)
                                } else view)
                                result.success(true)
                            }
                        }
                    }
                    "apps" -> {
                        val mime = call.argument<String>("mime") ?: "*/*"
                        val query = Intent(Intent.ACTION_VIEW).setDataAndType(Uri.parse("content://eu.arche.arche.documents/sample"), mime)
                        val apps = packageManager.queryIntentActivities(query, PackageManager.MATCH_DEFAULT_ONLY)
                            .map { mapOf("id" to it.activityInfo.packageName, "name" to it.loadLabel(packageManager).toString()) }
                            .distinctBy { it["id"] }
                            .sortedBy { it["name"] }
                        result.success(apps)
                    }
                    "privacy" -> {
                        val secure = android.view.WindowManager.LayoutParams.FLAG_SECURE
                        if (call.argument<Boolean>("enabled") == true) window.addFlags(secure) else window.clearFlags(secure)
                        result.success(null)
                    }
                    "transferService" -> {
                        val service = Intent(this, TransferService::class.java)
                        val label = call.argument<String>("label")
                        if (label == null) stopService(service) else {
                            service.putExtra("label", label)
                            call.argument<String>("title")?.let { service.putExtra("title", it) }
                            service.putExtra("progress", call.argument<Int>("progress") ?: -1)
                            service.putExtra("update", call.argument<Boolean>("update") == true)
                            androidx.core.content.ContextCompat.startForegroundService(this, service)
                        }
                        result.success(null)
                    }
                    "requestNotifications" -> {
                        if (Build.VERSION.SDK_INT >= 33) requestPermissions(arrayOf(android.Manifest.permission.POST_NOTIFICATIONS), 71)
                        result.success(null)
                    }
                    "notificationSettings" -> {
                        startActivity(Intent(android.provider.Settings.ACTION_APP_NOTIFICATION_SETTINGS).apply {
                            putExtra(android.provider.Settings.EXTRA_APP_PACKAGE, packageName)
                        })
                        result.success(null)
                    }
                    "notifyDownload" -> {
                        notifyDownload(
                            this,
                            call.argument<Int>("id") ?: 0,
                            call.argument<String>("name").orEmpty(),
                            call.argument<String>("status").orEmpty(),
                            call.argument<Int>("progress"),
                            call.argument<Boolean>("terminal") == true,
                            if (call.argument<String>("channel") == "updates") UPDATES_CHANNEL else DOWNLOADS_CHANNEL
                        )
                        result.success(null)
                    }
                    "cancelNotification" -> {
                        cancelNotification(this, call.argument<Int>("id") ?: 0)
                        result.success(null)
                    }
                    "notify" -> {
                        notifyTransfer(this, call.argument<Int>("id") ?: 0, call.argument<String>("name").orEmpty(),
                            call.argument<String>("status").orEmpty(), call.argument<Int>("progress"),
                            call.argument<Boolean>("completed") == true)
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            } catch (error: Exception) {
                result.error("android", error.localizedMessage, null)
            }
        }
    }

    private fun isShare(intent: Intent?): Boolean =
        intent?.action == Intent.ACTION_SEND || intent?.action == Intent.ACTION_SEND_MULTIPLE

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        if (isShare(intent)) {
            pendingShare = intent
            channel?.invokeMethod("shareReady", null)
        }
        if (intent.getBooleanExtra(EXTRA_OPEN_UPDATE, false)) {
            pendingUpdate = true
            channel?.invokeMethod("updateTapped", null)
        }
    }

    private fun readShare(result: MethodChannel.Result) {
        val intent = pendingShare
        if (intent == null) {
            result.success(emptyList<Map<String, String>>())
            return
        }
        pendingShare = null
        @Suppress("DEPRECATION")
        val uris = linkedSetOf<Uri>().apply {
            if (intent.action == Intent.ACTION_SEND_MULTIPLE) {
                addAll(intent.getParcelableArrayListExtra<Uri>(Intent.EXTRA_STREAM).orEmpty())
            } else {
                intent.getParcelableExtra<Uri>(Intent.EXTRA_STREAM)?.let(::add)
            }
            intent.clipData?.let { clips ->
                for (index in 0 until clips.itemCount) clips.getItemAt(index).uri?.let(::add)
            }
        }.filter { it.scheme == "content" }
        worker.execute {
            val directories = mutableListOf<File>()
            try {
                require(uris.isNotEmpty()) { "No readable shared content" }
                require(uris.size <= MAX_INCOMING_FILES) { "Too many shared files" }
                var totalBytes = 0L
                val files = uris.map { uri ->
                    val name = contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)
                        ?.use { cursor -> if (cursor.moveToFirst()) cursor.getString(0) else null } ?: "Import"
                    val dir = File(cacheDir, "incoming/${java.util.UUID.randomUUID()}").apply { mkdirs() }
                    directories.add(dir)
                    val file = File(dir, name.substringAfterLast('/').substringAfterLast('\\')
                        .takeUnless { it.isBlank() || it == "." || it == ".." } ?: "Import")
                    val source = contentResolver.openInputStream(uri)
                        ?: throw IOException("Cannot open shared file")
                    val bytes = source.use { input ->
                        file.outputStream().use { output -> copyIncoming(input, output) }
                    }
                    totalBytes += bytes
                    if (totalBytes > MAX_INCOMING_TOTAL_BYTES) {
                        throw IOException("Shared files exceed the import size limit")
                    }
                    mapOf("name" to file.name, "path" to file.absolutePath)
                }
                runOnUiThread { result.success(files) }
            } catch (error: Exception) {
                directories.forEach { it.deleteRecursively() }
                runOnUiThread { result.error("import", error.localizedMessage, null) }
            }
        }
    }

    private fun copyIncoming(source: java.io.InputStream, target: java.io.OutputStream): Long {
        val buffer = ByteArray(128 * 1024)
        var total = 0L
        while (true) {
            val count = source.read(buffer)
            if (count < 0) break
            total += count
            if (total > MAX_INCOMING_FILE_BYTES) {
                throw IOException("Shared file exceeds the import size limit")
            }
            target.write(buffer, 0, count)
        }
        return total
    }

    private fun privateFile(path: String): File {
        val file = File(path).canonicalFile
        require(file.isFile && (file.toPath().startsWith(filesDir.canonicalFile.toPath()) ||
            file.toPath().startsWith(cacheDir.canonicalFile.toPath())))
        return file
    }

    private fun fileUri(file: File): Uri = FileProvider.getUriForFile(this, "${packageName}.documents", file)

    private fun createDownloadDocument(name: String, mime: String, result: MethodChannel.Result) {
        check(pendingDownload == null)
        pendingDownload = PendingDownload(name, mime, result)
        try {
            startActivityForResult(Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                addCategory(Intent.CATEGORY_OPENABLE)
                type = mime
                putExtra(Intent.EXTRA_TITLE, name)
            }, 72)
        } catch (error: Exception) {
            pendingDownload = null
            throw error
        }
    }

    private fun createDocument(file: File, mime: String, result: MethodChannel.Result) {
        check(export == null)
        export = file to result
        try {
            startActivityForResult(Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                addCategory(Intent.CATEGORY_OPENABLE)
                type = mime
                putExtra(Intent.EXTRA_TITLE, file.name)
            }, 70)
        } catch (error: Exception) {
            export = null
            throw error
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == SCAN_DOCUMENT_REQUEST) {
            finishDocumentScan(resultCode, data)
            return
        }
        if (requestCode == 72) {
            val pending = pendingDownload ?: return
            pendingDownload = null
            val uri = data?.data
            if (resultCode != Activity.RESULT_OK || uri == null) {
                pending.result.success(null)
                return
            }
            try {
                val descriptor = requireNotNull(contentResolver.openFileDescriptor(uri, "w"))
                val id = nextDownloadId++
                downloads[id] = DownloadTarget(descriptor, uri)
                pending.result.success(mapOf("id" to id, "uri" to uri.toString()))
            } catch (error: Exception) {
                pending.result.error("download", error.localizedMessage, null)
            }
            return
        }
        if (requestCode != 70) return
        val (file, result) = export ?: return
        export = null
        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null) {
            result.success(false)
            return
        }
        worker.execute {
            try {
                val output = requireNotNull(contentResolver.openOutputStream(uri))
                output.use { target -> file.inputStream().use { it.copyTo(target) } }
                runOnUiThread { result.success(true) }
            } catch (error: Exception) {
                runOnUiThread { result.error("export", error.localizedMessage, null) }
            }
        }
    }

    override fun onDestroy() {
        downloads.values.forEach { target -> runCatching { target.descriptor.close() } }
        downloads.clear()
        super.onDestroy()
    }

}
