package eu.arche.arche

import android.app.Activity
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.pdf.PdfDocument
import android.os.Bundle
import android.view.View
import androidx.appcompat.app.AppCompatActivity
import biz.cunning.cunning_document_scanner.R as ScannerResources
import biz.cunning.cunning_document_scanner.fallback.extensions.screenHeight
import biz.cunning.cunning_document_scanner.fallback.extensions.screenWidth
import biz.cunning.cunning_document_scanner.fallback.models.Document
import biz.cunning.cunning_document_scanner.fallback.ui.ImageCropView
import biz.cunning.cunning_document_scanner.fallback.utils.CameraUtil
import biz.cunning.cunning_document_scanner.fallback.utils.FileUtil
import biz.cunning.cunning_document_scanner.fallback.utils.ImageUtil
import java.io.File
import java.io.IOException
import java.util.concurrent.Executors

/** Uses the scanner's camera and crop controls with an on-device initial crop. */
class DocumentScanActivity : AppCompatActivity() {
    companion object {
        const val PDF_PATH = "pdfPath"
        const val ERROR = "error"
        private const val MAX_PAGES = 100
    }

    private val worker = Executors.newSingleThreadExecutor()
    private val pages = mutableListOf<Document>()
    private val originals = mutableSetOf<String>()
    private var current: Document? = null
    private var addingPage = false
    private lateinit var cropView: ImageCropView
    private lateinit var busy: View
    private lateinit var retake: View
    private lateinit var done: View
    private lateinit var add: View

    private val camera = CameraUtil(
        this,
        onPhotoCaptureSuccess = ::prepareCrop,
        onCancelPhoto = { if (current == null) finish() else setWorking(false) },
    )

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        setContentView(ScannerResources.layout.cunning_activity_image_crop)
        cropView = findViewById(ScannerResources.id.cunning_image_view)
        busy = findViewById(ScannerResources.id.cunning_loading_indicator)
        retake = findViewById(ScannerResources.id.cunning_retake_photo_button)
        done = findViewById(ScannerResources.id.cunning_complete_document_scan_button)
        add = findViewById(ScannerResources.id.cunning_new_photo_button)
        retake.contentDescription = getString(R.string.scan_retake_page)
        done.contentDescription = getString(R.string.scan_finish)
        add.contentDescription = getString(R.string.scan_add_page)
        retake.setOnClickListener { takePhoto() }
        add.setOnClickListener { takePhoto(addPage = true) }
        done.setOnClickListener { savePdf() }
        setWorking(false)
        takePhoto()
    }

    private fun takePhoto(addPage: Boolean = false) {
        addingPage = addPage
        setWorking(true)
        try {
            camera.openCamera(pages.size + if (addPage) 1 else 0)
        } catch (error: Exception) {
            fail(error)
        }
    }

    private fun prepareCrop(path: String) {
        originals.add(path)
        setWorking(true)
        worker.execute {
            var photo: Bitmap? = null
            try {
                val decoded = ImageUtil().getImageFromFilePath(path)
                    ?: throw IOException("Could not read the captured page")
                photo = decoded
                val corners = DocumentEdges.initialCrop(decoded)
                runOnUiThread {
                    if (isFinishing || isDestroyed) {
                        decoded.recycle()
                        return@runOnUiThread
                    }
                    try {
                        current?.let { previous ->
                            if (addingPage) {
                                pages.add(selectedCrop(previous))
                            } else {
                                File(previous.originalPhotoFilePath).delete()
                                originals.remove(previous.originalPhotoFilePath)
                            }
                        }
                        current = Document(path, decoded.width, decoded.height, corners)
                        cropView.setImagePreviewBounds(decoded, screenWidth, screenHeight)
                        cropView.setImage(decoded)
                        val bounds = cropView.imagePreviewBounds
                        cropView.setCropper(
                            corners.mapOriginalToPreviewImageCoordinates(bounds, bounds.height() / decoded.height)
                        )
                        cropView.invalidate()
                        setWorking(false)
                    } catch (error: Exception) {
                        fail(error)
                    }
                }
            } catch (error: Exception) {
                photo?.recycle()
                runOnUiThread { fail(error) }
            }
        }
    }

    private fun selectedCrop(document: Document): Document {
        val bounds = cropView.imagePreviewBounds
        document.corners = cropView.corners.mapPreviewToOriginalImageCoordinates(
            bounds, bounds.height() / document.originalPhotoHeight
        )
        return document
    }

    private fun savePdf() {
        val page = current ?: return
        val scan = pages + selectedCrop(page)
        setWorking(true)
        worker.execute {
            var output: File? = null
            try {
                val file = FileUtil().createPdfFile(this)
                output = file
                val pdf = PdfDocument()
                try {
                    scan.forEachIndexed { index, document ->
                        val bitmap = ImageUtil().crop(document.originalPhotoFilePath, document.corners)
                            ?: throw IOException("Could not crop page ${index + 1}")
                        try {
                            val info = PdfDocument.PageInfo.Builder(bitmap.width, bitmap.height, index + 1).create()
                            val pdfPage = pdf.startPage(info)
                            pdfPage.canvas.drawBitmap(bitmap, 0f, 0f, null)
                            pdf.finishPage(pdfPage)
                        } finally {
                            bitmap.recycle()
                        }
                    }
                    file.outputStream().use(pdf::writeTo)
                } finally {
                    pdf.close()
                }
                runOnUiThread {
                    if (isFinishing || isDestroyed) {
                        file.delete()
                    } else {
                        setResult(Activity.RESULT_OK, Intent().putExtra(PDF_PATH, file.absolutePath))
                        finish()
                    }
                }
            } catch (error: Exception) {
                output?.delete()
                runOnUiThread { fail(error) }
            }
        }
    }

    private fun setWorking(value: Boolean) {
        busy.visibility = if (value) View.VISIBLE else View.GONE
        val canEdit = current != null && !value
        retake.isEnabled = canEdit
        done.isEnabled = canEdit
        add.isEnabled = canEdit && pages.size + 1 < MAX_PAGES
    }

    private fun fail(error: Exception) {
        if (isFinishing || isDestroyed) return
        setResult(Activity.RESULT_OK, Intent().putExtra(ERROR, error.localizedMessage ?: "Scan failed"))
        finish()
    }

    override fun onDestroy() {
        val sources = originals.toList()
        worker.execute { sources.forEach { File(it).delete() } }
        worker.shutdown()
        super.onDestroy()
    }
}
