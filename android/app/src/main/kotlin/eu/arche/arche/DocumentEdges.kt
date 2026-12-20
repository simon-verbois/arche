package eu.arche.arche

import android.graphics.Bitmap
import android.graphics.PointF
import android.util.Log
import biz.cunning.cunning_document_scanner.fallback.models.Quad
import org.opencv.android.OpenCVLoader
import org.opencv.android.Utils
import org.opencv.core.Mat
import org.opencv.core.MatOfPoint
import org.opencv.core.MatOfPoint2f
import org.opencv.core.Point
import org.opencv.core.Size
import org.opencv.imgproc.Imgproc
import kotlin.math.abs
import kotlin.math.atan2
import kotlin.math.hypot
import kotlin.math.roundToInt

internal object DocumentEdges {
    private const val DETECTION_SIZE = 640
    private val openCvReady by lazy {
        try {
            OpenCVLoader.initLocal()
        } catch (_: LinkageError) {
            false
        }
    }

    fun initialCrop(photo: Bitmap): Quad {
        val corners = if (openCvReady) {
            try {
                detect(photo)
            } catch (error: RuntimeException) {
                Log.w("DocumentEdges", "Could not detect the page", error)
                null
            }
        } else {
            null
        }
        if (corners != null) return Quad(corners[0], corners[1], corners[2], corners[3])

        val left = photo.width * .05f
        val top = photo.height * .05f
        val right = photo.width - left
        val bottom = photo.height - top
        return Quad(PointF(left, top), PointF(right, top), PointF(right, bottom), PointF(left, bottom))
    }

    private fun detect(photo: Bitmap): List<PointF>? {
        val scale = minOf(1.0, DETECTION_SIZE.toDouble() / maxOf(photo.width, photo.height))
        val width = (photo.width * scale).roundToInt().coerceAtLeast(1)
        val height = (photo.height * scale).roundToInt().coerceAtLeast(1)
        if (minOf(width, height) < 16) return null
        val sample = Bitmap.createScaledBitmap(photo, width, height, true)
        val rgba = Mat()
        val gray = Mat()
        val mask = Mat()
        val kernel = Imgproc.getStructuringElement(Imgproc.MORPH_RECT, Size(5.0, 5.0))
        try {
            Utils.bitmapToMat(sample, rgba)
            Imgproc.cvtColor(rgba, gray, Imgproc.COLOR_RGBA2GRAY)
            Imgproc.GaussianBlur(gray, gray, Size(5.0, 5.0), 0.0)

            // Closed edges handle shadows; the brightness mask catches clean, low-contrast outlines.
            Imgproc.Canny(gray, mask, 35.0, 105.0)
            Imgproc.morphologyEx(mask, mask, Imgproc.MORPH_CLOSE, kernel)
            val fromEdges = largestPage(mask)
            Imgproc.threshold(gray, mask, 0.0, 255.0, Imgproc.THRESH_BINARY or Imgproc.THRESH_OTSU)
            val page = listOfNotNull(fromEdges, largestPage(mask)).maxByOrNull { it.area } ?: return null

            val centerX = page.corners.map { it.x }.average()
            val centerY = page.corners.map { it.y }.average()
            val clockwise = page.corners.sortedBy { atan2(it.y - centerY, it.x - centerX) }
            val first = clockwise.indices.minBy { clockwise[it].x / width + clockwise[it].y / height }
            return List(4) { index ->
                val point = clockwise[(first + index) % 4]
                PointF(
                    (point.x * photo.width / width).toFloat(),
                    (point.y * photo.height / height).toFloat(),
                )
            }
        } finally {
            if (sample !== photo) sample.recycle()
            listOf(rgba, gray, mask, kernel).forEach(Mat::release)
        }
    }

    private data class Page(val corners: List<Point>, val area: Double)

    private fun largestPage(mask: Mat): Page? {
        val width = mask.cols()
        val height = mask.rows()
        val imageArea = width.toDouble() * height
        val contours = ArrayList<MatOfPoint>()
        val hierarchy = Mat()
        var best: Page? = null
        try {
            Imgproc.findContours(mask, contours, hierarchy, Imgproc.RETR_LIST, Imgproc.CHAIN_APPROX_SIMPLE)
            for (contour in contours) {
                val area = Imgproc.contourArea(contour)
                if (area < imageArea * .12 || area > imageArea * .95) continue
                val curve = MatOfPoint2f(*contour.toArray())
                val polygon = MatOfPoint2f()
                try {
                    val perimeter = Imgproc.arcLength(curve, true)
                    for (tolerance in listOf(.018, .03, .045)) {
                        Imgproc.approxPolyDP(curve, polygon, tolerance * perimeter, true)
                        val corners = polygon.toList()
                        if (corners.size != 4 || !looksLikePage(corners, width, height)) continue
                        val pageArea = Imgproc.contourArea(polygon)
                        if (pageArea > (best?.area ?: 0.0)) best = Page(corners, pageArea)
                        break
                    }
                } finally {
                    curve.release()
                    polygon.release()
                }
            }
            return best
        } finally {
            contours.forEach(Mat::release)
            hierarchy.release()
        }
    }

    private fun looksLikePage(corners: List<Point>, width: Int, height: Int): Boolean {
        val contour = MatOfPoint(*corners.toTypedArray())
        try {
            if (!Imgproc.isContourConvex(contour)) return false
        } finally {
            contour.release()
        }
        val minimumEdge = minOf(width, height) * .10
        return corners.indices.all { i ->
            val corner = corners[i]
            val previous = corners[(i + 3) % 4]
            val next = corners[(i + 1) % 4]
            val ax = previous.x - corner.x
            val ay = previous.y - corner.y
            val bx = next.x - corner.x
            val by = next.y - corner.y
            val firstLength = hypot(ax, ay)
            val secondLength = hypot(bx, by)
            firstLength >= minimumEdge && secondLength >= minimumEdge &&
                abs(ax * bx + ay * by) <= .8 * firstLength * secondLength
        }
    }
}
