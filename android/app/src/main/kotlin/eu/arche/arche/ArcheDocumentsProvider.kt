package eu.arche.arche

import android.content.res.AssetFileDescriptor
import android.database.Cursor
import android.database.MatrixCursor
import android.graphics.Point
import android.os.Bundle
import android.os.CancellationSignal
import android.os.Handler
import android.os.HandlerThread
import android.os.ParcelFileDescriptor
import android.provider.DocumentsContract
import android.provider.DocumentsContract.Document
import android.provider.DocumentsContract.Root
import android.provider.DocumentsProvider
import java.io.File
import java.io.FileNotFoundException
import java.util.UUID
import java.util.concurrent.atomic.AtomicInteger

/**
 * Exposes each Arche space in the system file picker and the Files app.
 *
 * Document ids are `<account>/<space>[/<path>]`; every operation is executed by
 * the Dart side, which owns the credentials and the offline index.
 */
class ArcheDocumentsProvider : DocumentsProvider() {
    private val host get() = DocumentsHost.get(context!!)
    private val requests = AtomicInteger()
    private val writer by lazy { HandlerThread("arche-documents-writer").apply { start() } }

    private companion object {
        val ROOT_COLUMNS = arrayOf(
            Root.COLUMN_ROOT_ID, Root.COLUMN_FLAGS, Root.COLUMN_ICON, Root.COLUMN_TITLE,
            Root.COLUMN_SUMMARY, Root.COLUMN_DOCUMENT_ID, Root.COLUMN_MIME_TYPES
        )
        val DOCUMENT_COLUMNS = arrayOf(
            Document.COLUMN_DOCUMENT_ID, Document.COLUMN_DISPLAY_NAME, Document.COLUMN_MIME_TYPE,
            Document.COLUMN_SIZE, Document.COLUMN_LAST_MODIFIED, Document.COLUMN_FLAGS
        )
    }

    override fun onCreate(): Boolean = true

    private fun requireEnabled() {
        if (!DocumentsHost.enabled(context!!)) throw SecurityException("Arche files are not shared")
    }

    private fun maps(value: Any?): List<Map<String, Any?>> =
        (value as? List<*>).orEmpty().mapNotNull {
            @Suppress("UNCHECKED_CAST")
            it as? Map<String, Any?>
        }

    private fun number(value: Any?): Long = (value as? Number)?.toLong() ?: 0L

    private fun flags(item: Map<String, Any?>): Int {
        var flags = 0
        if (item["write"] == true) flags = flags or Document.FLAG_SUPPORTS_WRITE
        if (item["create"] == true) flags = flags or Document.FLAG_DIR_SUPPORTS_CREATE
        if (item["delete"] == true) flags = flags or Document.FLAG_SUPPORTS_DELETE
        if (item["rename"] == true) flags = flags or Document.FLAG_SUPPORTS_RENAME
        if (item["move"] == true) flags = flags or Document.FLAG_SUPPORTS_MOVE
        if (item["thumbnail"] == true) flags = flags or Document.FLAG_SUPPORTS_THUMBNAIL
        // Copying is a server-side COPY for files and folders alike.
        return flags or Document.FLAG_SUPPORTS_COPY
    }

    private fun addRow(cursor: MatrixCursor, item: Map<String, Any?>) {
        cursor.newRow()
            .add(Document.COLUMN_DOCUMENT_ID, item["id"])
            .add(Document.COLUMN_DISPLAY_NAME, item["name"])
            .add(Document.COLUMN_MIME_TYPE, item["mime"])
            .add(Document.COLUMN_SIZE, number(item["size"]).takeIf { it >= 0 })
            .add(Document.COLUMN_LAST_MODIFIED, number(item["modified"]).takeIf { it > 0 })
            .add(Document.COLUMN_FLAGS, flags(item))
    }

    override fun queryRoots(projection: Array<out String>?): Cursor {
        val cursor = MatrixCursor(projection ?: ROOT_COLUMNS)
        if (!DocumentsHost.enabled(context!!)) return cursor
        val roots = try { maps(host.call("roots")) } catch (error: Exception) { return cursor }
        for (root in roots) {
            cursor.newRow()
                .add(Root.COLUMN_ROOT_ID, root["id"])
                .add(Root.COLUMN_DOCUMENT_ID, root["id"])
                .add(Root.COLUMN_TITLE, root["title"])
                .add(Root.COLUMN_SUMMARY, root["summary"])
                .add(Root.COLUMN_ICON, R.mipmap.ic_launcher)
                .add(Root.COLUMN_MIME_TYPES, "*/*")
                .add(Root.COLUMN_FLAGS, Root.FLAG_SUPPORTS_CREATE or Root.FLAG_SUPPORTS_IS_CHILD)
        }
        return cursor
    }

    override fun queryDocument(documentId: String, projection: Array<out String>?): Cursor {
        requireEnabled()
        val cursor = MatrixCursor(projection ?: DOCUMENT_COLUMNS)
        @Suppress("UNCHECKED_CAST")
        addRow(cursor, host.call("stat", mapOf("id" to documentId)) as Map<String, Any?>)
        return cursor
    }

    override fun queryChildDocuments(parentDocumentId: String, projection: Array<out String>?, sortOrder: String?): Cursor {
        requireEnabled()
        val cursor = MatrixCursor(projection ?: DOCUMENT_COLUMNS)
        val answer = host.call("children", mapOf("id" to parentDocumentId)) as Map<*, *>
        maps(answer["items"]).forEach { addRow(cursor, it) }
        cursor.setNotificationUri(
            context!!.contentResolver,
            DocumentsContract.buildChildDocumentsUri(context!!.packageName + DocumentsHost.AUTHORITY_SUFFIX, parentDocumentId)
        )
        if (answer["stale"] == true) {
            cursor.extras = Bundle().apply {
                putString(DocumentsContract.EXTRA_INFO, context!!.getString(R.string.documents_offline))
            }
        }
        return cursor
    }

    override fun isChildDocument(parentDocumentId: String, documentId: String): Boolean =
        documentId.startsWith("$parentDocumentId/")

    override fun openDocument(documentId: String, mode: String, signal: CancellationSignal?): ParcelFileDescriptor {
        requireEnabled()
        val request = requests.incrementAndGet()
        signal?.setOnCancelListener { host.cancel(request) }
        val writing = mode.contains('w') || mode.contains('a')
        if (!writing) {
            val answer = host.call("read", mapOf("id" to documentId, "request" to request)) as Map<*, *>
            return ParcelFileDescriptor.open(File(answer["path"] as String), ParcelFileDescriptor.MODE_READ_ONLY)
        }
        return openForWriting(documentId, mode, request)
    }

    private fun openForWriting(documentId: String, mode: String, request: Int): ParcelFileDescriptor {
        val begun = host.call("begin", mapOf("id" to documentId)) as Map<*, *>
        val etag = begun["etag"] as String?
        val name = documentId.substringAfterLast('/')
        val directory = File(context!!.filesDir, "provider-uploads/${UUID.randomUUID()}").apply { mkdirs() }
        val staged = File(directory, name.takeUnless { it.isBlank() } ?: "File")
        val pending = File(begun["journal"] as String, "${directory.name}.json")
        val receipt = File(pending.parentFile, "${directory.name}.writing")
        try {
            // A truncating mode starts from nothing; everything else keeps the current content.
            if (!mode.contains('t') && mode != "w") {
                val answer = host.call("read", mapOf("id" to documentId, "request" to request)) as Map<*, *>
                File(answer["path"] as String).copyTo(staged, overwrite = true)
            }
            // Prepare the receipt before the editor gets a descriptor. Publish it only on a clean close.
            val data = org.json.JSONObject()
                .put("id", documentId).put("path", staged.absolutePath)
                .put("etag", etag ?: org.json.JSONObject.NULL)
            receipt.outputStream().use { out ->
                out.write(data.toString().toByteArray(Charsets.UTF_8))
                out.fd.sync()
            }
            val parsed = ParcelFileDescriptor.parseMode(mode) or ParcelFileDescriptor.MODE_CREATE
            return ParcelFileDescriptor.open(staged, parsed, Handler(writer.looper)) { error ->
                if (error == null) {
                    if (receipt.renameTo(pending)) {
                        // The journal now owns the file, even if the engine stops or the network stalls.
                        runCatching { host.call("resume") }
                    } else {
                        android.util.Log.e("ArcheDocuments", "Could not publish pending document edit")
                    }
                } else {
                    receipt.delete()
                    // The writer died mid-way; uploading a partial file would corrupt the original.
                    directory.deleteRecursively()
                }
            }
        } catch (error: Exception) {
            receipt.delete()
            directory.deleteRecursively()
            throw error
        }
    }

    override fun openDocumentThumbnail(documentId: String, sizeHint: Point, signal: CancellationSignal?): AssetFileDescriptor {
        requireEnabled()
        val request = requests.incrementAndGet()
        signal?.setOnCancelListener { host.cancel(request) }
        val path = host.call(
            "thumbnail",
            mapOf("id" to documentId, "width" to sizeHint.x, "height" to sizeHint.y, "request" to request)
        ) as? String ?: throw FileNotFoundException()
        val descriptor = ParcelFileDescriptor.open(File(path), ParcelFileDescriptor.MODE_READ_ONLY)
        return AssetFileDescriptor(descriptor, 0, AssetFileDescriptor.UNKNOWN_LENGTH)
    }

    override fun createDocument(parentDocumentId: String, mimeType: String, displayName: String): String {
        requireEnabled()
        val id = host.call("create", mapOf("parent" to parentDocumentId, "mime" to mimeType, "name" to displayName)) as String
        host.notifyChildren(parentDocumentId)
        return id
    }

    override fun deleteDocument(documentId: String) {
        requireEnabled()
        host.call("delete", mapOf("id" to documentId))
        host.notifyChildren(documentId.substringBeforeLast('/'))
    }

    override fun renameDocument(documentId: String, displayName: String): String? {
        requireEnabled()
        val id = host.call("rename", mapOf("id" to documentId, "name" to displayName)) as String
        host.notifyChildren(documentId.substringBeforeLast('/'))
        return id
    }

    override fun moveDocument(sourceDocumentId: String, sourceParentDocumentId: String, targetParentDocumentId: String): String {
        requireEnabled()
        val id = host.call("move", mapOf("id" to sourceDocumentId, "target" to targetParentDocumentId)) as String
        host.notifyChildren(sourceParentDocumentId)
        host.notifyChildren(targetParentDocumentId)
        return id
    }

    override fun copyDocument(sourceDocumentId: String, targetParentDocumentId: String): String {
        requireEnabled()
        val id = host.call("copy", mapOf("id" to sourceDocumentId, "target" to targetParentDocumentId)) as String
        host.notifyChildren(targetParentDocumentId)
        return id
    }
}
