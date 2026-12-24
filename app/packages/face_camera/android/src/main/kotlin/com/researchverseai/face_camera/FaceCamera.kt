package com.researchverseai.face_camera

import android.content.Context
import android.graphics.Bitmap
import android.hardware.camera2.CameraCharacteristics
import android.hardware.camera2.CaptureRequest
import android.util.Range
import android.util.Size
import android.view.WindowManager
import androidx.annotation.OptIn
import androidx.camera.camera2.interop.Camera2CameraControl
import androidx.camera.camera2.interop.Camera2CameraInfo
import androidx.camera.camera2.interop.CaptureRequestOptions
import androidx.camera.camera2.interop.ExperimentalCamera2Interop
import androidx.camera.core.Camera
import androidx.camera.core.CameraSelector
import androidx.camera.core.ImageAnalysis
import androidx.camera.core.ImageProxy
import androidx.camera.core.Preview
import androidx.camera.core.resolutionselector.ResolutionSelector
import androidx.camera.core.resolutionselector.ResolutionStrategy
import androidx.camera.lifecycle.ProcessCameraProvider
import androidx.camera.view.PreviewView
import androidx.core.content.ContextCompat
import androidx.lifecycle.LifecycleOwner
import com.google.mediapipe.framework.image.BitmapImageBuilder
import com.google.mediapipe.tasks.components.containers.NormalizedLandmark
import com.google.mediapipe.tasks.core.BaseOptions
import com.google.mediapipe.tasks.vision.core.RunningMode
import com.google.mediapipe.tasks.vision.facelandmarker.FaceLandmarker
import java.util.concurrent.Executors
import kotlin.math.abs

/** Front camera and face tracking. Create, [start], [setLocked] and [close] on the main thread. */
@OptIn(ExperimentalCamera2Interop::class)
internal class FaceCamera(
    private val context: Context,
    private val owner: LifecycleOwner,
    private val previewView: PreviewView,
    private val onFrame: (Map<String, Any?>) -> Unit,
    private val onError: (Exception) -> Unit,
) {
    private val worker = Executors.newSingleThreadExecutor()
    private var provider: ProcessCameraProvider? = null
    private var camera: Camera? = null
    private var fixedFps: Range<Int>? = null
    private var closed = false

    // Used on the worker thread only.
    private var landmarker: FaceLandmarker? = null
    private var landmarks: List<NormalizedLandmark>? = null
    private var frame = 0
    private var failed = false

    fun start(done: (Exception?) -> Unit) {
        val future = ProcessCameraProvider.getInstance(context)
        future.addListener({
            // A scan cancelled while the camera was opening must not turn it on.
            if (closed) return@addListener done(IllegalStateException("The scan was cancelled"))
            try {
                bind(future.get())
                previewView.keepScreenOn = true
                done(null)
            } catch (e: Exception) {
                done(e)
            }
        }, ContextCompat.getMainExecutor(context))
    }

    private fun bind(p: ProcessCameraProvider) {
        provider = p
        val preview = Preview.Builder().build().also { it.surfaceProvider = previewView.surfaceProvider }
        val analysis = ImageAnalysis.Builder()
            .setResolutionSelector(
                ResolutionSelector.Builder()
                    .setResolutionStrategy(
                        ResolutionStrategy(Size(640, 480), ResolutionStrategy.FALLBACK_RULE_CLOSEST_HIGHER_THEN_LOWER),
                    ).build(),
            )
            .setOutputImageFormat(ImageAnalysis.OUTPUT_IMAGE_FORMAT_RGBA_8888)
            .setOutputImageRotationEnabled(true)
            .setBackpressureStrategy(ImageAnalysis.STRATEGY_KEEP_ONLY_LATEST)
            .build()
            .also { it.setAnalyzer(worker, ::analyse) }
        p.unbindAll()
        val c = p.bindToLifecycle(owner, CameraSelector.DEFAULT_FRONT_CAMERA, preview, analysis)
        camera = c
        // Left alone, many phones drop to 15 frames/s or lower in dim light.
        fixedFps = Camera2CameraInfo.from(c.cameraInfo)
            .getCameraCharacteristic(CameraCharacteristics.CONTROL_AE_AVAILABLE_TARGET_FPS_RANGES)
            ?.firstOrNull { it.lower == 30 && it.upper == 30 }
        setLocked(false)
    }

    /** Freezes exposure and white balance, so the phone's own corrections do not hide the pulse. */
    fun setLocked(locked: Boolean) {
        val control = camera?.cameraControl ?: return
        val options = CaptureRequestOptions.Builder()
            .setCaptureRequestOption(CaptureRequest.CONTROL_AE_LOCK, locked)
            .setCaptureRequestOption(CaptureRequest.CONTROL_AWB_LOCK, locked)
        fixedFps?.let { options.setCaptureRequestOption(CaptureRequest.CONTROL_AE_TARGET_FPS_RANGE, it) }
        Camera2CameraControl.from(control).setCaptureRequestOptions(options.build())
    }

    fun close() {
        if (closed) return
        closed = true
        previewView.keepScreenOn = false
        provider?.unbindAll()
        camera = null
        worker.execute {
            landmarker?.close()
            landmarker = null
        }
        worker.shutdown()
    }

    private fun analyse(image: ImageProxy) {
        image.use {
            if (failed) return
            try {
                val nanos = it.imageInfo.timestamp
                onFrame(measure(it.toBitmap(), nanos))
            } catch (e: Exception) {
                failed = true
                onError(e)
            }
        }
    }

    private fun measure(bitmap: Bitmap, nanos: Long): Map<String, Any?> {
        // Locate the face every third frame; colour is still read on every frame.
        if (frame++ % TRACK_EVERY == 0) {
            landmarks = tracker()
                .detectForVideo(BitmapImageBuilder(bitmap).build(), nanos / 1_000_000)
                .faceLandmarks().firstOrNull()
        }
        val t = nanos / 1e9
        val pts = landmarks ?: return mapOf("t" to t)
        val forehead = patch(bitmap, FOREHEAD, pts) ?: return mapOf("t" to t)
        val cheeks = patch(bitmap, CHEEKS, pts) ?: return mapOf("t" to t)
        return mapOf(
            "t" to t,
            "rgb" to forehead.rgb + cheeks.rgb,
            "x" to pts[NOSE].x().toDouble(),
            "y" to pts[NOSE].y().toDouble(),
            "width" to abs(pts[LEFT_EDGE].x() - pts[RIGHT_EDGE].x()).toDouble(),
            "clipped" to maxOf(forehead.clipped, cheeks.clipped),
        )
    }

    private fun tracker() = landmarker ?: FaceLandmarker.createFromOptions(
        context,
        FaceLandmarker.FaceLandmarkerOptions.builder()
            .setBaseOptions(BaseOptions.builder().setModelAssetPath("face_landmarker.task").build())
            .setRunningMode(RunningMode.VIDEO)
            .setNumFaces(1)
            .build(),
    ).also { landmarker = it }

    private class Patch(val rgb: List<Double>, val clipped: Double)

    private fun patch(bitmap: Bitmap, polygons: List<IntArray>, pts: List<NormalizedLandmark>): Patch? {
        val sum = LongArray(3)
        var n = 0
        var clipped = 0
        for (polygon in polygons) {
            val xs = FloatArray(polygon.size) { pts[polygon[it]].x() * bitmap.width }
            val ys = FloatArray(polygon.size) { pts[polygon[it]].y() * bitmap.height }
            val left = xs.min().toInt().coerceAtLeast(0)
            val top = ys.min().toInt().coerceAtLeast(0)
            val width = xs.max().toInt().coerceAtMost(bitmap.width - 1) - left + 1
            val height = ys.max().toInt().coerceAtMost(bitmap.height - 1) - top + 1
            if (width <= 0 || height <= 0) continue
            val pixels = IntArray(width * height)
            bitmap.getPixels(pixels, 0, width, left, top, width, height)
            for (row in 0 until height) {
                for (col in 0 until width) {
                    if (!inside(xs, ys, (left + col).toFloat(), (top + row).toFloat())) continue
                    val p = pixels[row * width + col]
                    val r = p shr 16 and 0xff
                    sum[0] += r.toLong()
                    sum[1] += (p shr 8 and 0xff).toLong()
                    sum[2] += (p and 0xff).toLong()
                    if (r > 250) clipped++
                    n++
                }
            }
        }
        return if (n < MIN_PIXELS) null else Patch(sum.map { it.toDouble() / n }, clipped.toDouble() / n)
    }

    private fun inside(xs: FloatArray, ys: FloatArray, x: Float, y: Float): Boolean {
        var result = false
        var j = xs.size - 1
        for (i in xs.indices) {
            if ((ys[i] > y) != (ys[j] > y) && x < (xs[j] - xs[i]) * (y - ys[i]) / (ys[j] - ys[i]) + xs[i]) result = !result
            j = i
        }
        return result
    }

    private companion object {
        const val TRACK_EVERY = 3
        const val MIN_PIXELS = 100

        // MediaPipe face-mesh points, the same as in js/app.js.
        const val NOSE = 1
        const val LEFT_EDGE = 234
        const val RIGHT_EDGE = 454
        val FOREHEAD = listOf(intArrayOf(109, 10, 338, 337, 151, 108))
        val CHEEKS = listOf(intArrayOf(117, 118, 101, 205, 187, 123), intArrayOf(346, 347, 330, 425, 411, 352))
    }
}
