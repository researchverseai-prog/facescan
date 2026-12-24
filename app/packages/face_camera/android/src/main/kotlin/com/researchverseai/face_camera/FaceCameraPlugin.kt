package com.researchverseai.face_camera

import android.Manifest
import android.app.Activity
import android.content.Context
import android.content.pm.PackageManager
import android.os.Handler
import android.os.Looper
import android.view.View
import android.view.ViewGroup
import androidx.camera.view.PreviewView
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import androidx.lifecycle.LifecycleOwner
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.PluginRegistry
import io.flutter.plugin.common.StandardMessageCodec
import io.flutter.plugin.platform.PlatformView
import io.flutter.plugin.platform.PlatformViewFactory

class FaceCameraPlugin :
    FlutterPlugin,
    ActivityAware,
    MethodChannel.MethodCallHandler,
    EventChannel.StreamHandler,
    PluginRegistry.RequestPermissionsResultListener {
    private val main = Handler(Looper.getMainLooper())
    private lateinit var methods: MethodChannel
    private lateinit var events: EventChannel
    private var sink: EventChannel.EventSink? = null
    private var binding: ActivityPluginBinding? = null
    private var pendingStart: MethodChannel.Result? = null
    private var camera: FaceCamera? = null
    private var preview: PreviewView? = null

    override fun onAttachedToEngine(b: FlutterPlugin.FlutterPluginBinding) {
        methods = MethodChannel(b.binaryMessenger, "face_camera").also { it.setMethodCallHandler(this) }
        events = EventChannel(b.binaryMessenger, "face_camera/frames").also { it.setStreamHandler(this) }
        b.platformViewRegistry.registerViewFactory(
            "face_camera/preview",
            object : PlatformViewFactory(StandardMessageCodec.INSTANCE) {
                override fun create(context: Context, id: Int, args: Any?): PlatformView {
                    // Flutter may ask for the view before or after the camera starts, so both share one.
                    val view = previewView(context)
                    (view.parent as? ViewGroup)?.removeView(view)
                    return object : PlatformView {
                        override fun getView(): View = view

                        override fun dispose() = Unit
                    }
                }
            },
        )
    }

    private fun previewView(context: Context) =
        preview ?: PreviewView(context).also {
            // Flutter composites platform views, which needs a TextureView.
            it.implementationMode = PreviewView.ImplementationMode.COMPATIBLE
            it.scaleType = PreviewView.ScaleType.FILL_CENTER
            preview = it
        }

    override fun onDetachedFromEngine(b: FlutterPlugin.FlutterPluginBinding) {
        stop()
        methods.setMethodCallHandler(null)
        events.setStreamHandler(null)
        preview = null
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "start" -> start(result)
            "stop" -> {
                stop()
                result.success(null)
            }
            "setLocked" -> {
                camera?.setLocked(call.arguments as Boolean)
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    private fun start(result: MethodChannel.Result) {
        val activity = binding?.activity ?: return result.error("activity", "The app is not in the foreground", null)
        if (pendingStart != null) return result.error("busy", "The camera is already starting", null)
        pendingStart = result
        if (ContextCompat.checkSelfPermission(activity, Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED) {
            open(activity)
        } else {
            ActivityCompat.requestPermissions(activity, arrayOf(Manifest.permission.CAMERA), PERMISSION_REQUEST)
        }
    }

    override fun onRequestPermissionsResult(code: Int, permissions: Array<out String>, results: IntArray): Boolean {
        if (code != PERMISSION_REQUEST) return false
        val activity = binding?.activity
        if (results.firstOrNull() == PackageManager.PERMISSION_GRANTED && activity != null) {
            open(activity)
        } else {
            answerStart { it.error("permission", "Camera permission was refused", null) }
        }
        return true
    }

    private fun answerStart(answer: (MethodChannel.Result) -> Unit) {
        pendingStart?.let(answer)
        pendingStart = null
    }

    private fun open(activity: Activity) {
        stop()
        camera = FaceCamera(
            activity,
            activity as LifecycleOwner,
            previewView(activity),
            onFrame = { frame -> main.post { sink?.success(frame) } },
            onError = { e -> main.post { sink?.error("camera", e.message, null) } },
        ).also { c ->
            c.start { error ->
                answerStart { if (error == null) it.success(null) else it.error("camera", error.message, null) }
            }
        }
    }

    private fun stop() {
        camera?.close()
        camera = null
    }

    override fun onListen(arguments: Any?, s: EventChannel.EventSink) {
        sink = s
    }

    override fun onCancel(arguments: Any?) {
        sink = null
    }

    override fun onAttachedToActivity(b: ActivityPluginBinding) {
        binding = b
        b.addRequestPermissionsResultListener(this)
    }

    override fun onReattachedToActivityForConfigChanges(b: ActivityPluginBinding) = onAttachedToActivity(b)

    override fun onDetachedFromActivity() {
        stop()
        answerStart { it.error("activity", "The app was closed", null) }
        binding?.removeRequestPermissionsResultListener(this)
        binding = null
        preview = null // holds the old activity
    }

    override fun onDetachedFromActivityForConfigChanges() = onDetachedFromActivity()

    private companion object {
        const val PERMISSION_REQUEST = 7341
    }
}
