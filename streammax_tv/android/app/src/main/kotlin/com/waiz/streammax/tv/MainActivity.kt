package com.waiz.streammax.tv

import android.os.SystemClock
import android.view.MotionEvent
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "streammax_tv/tap")
            .setMethodCallHandler { call, result ->
                if (call.method == "tapCenter") {
                    val decor = window.decorView
                    val x = decor.width * 0.045f
                    val y = decor.height * 0.92f
                    val down = SystemClock.uptimeMillis()
                    decor.dispatchTouchEvent(MotionEvent.obtain(down, down, MotionEvent.ACTION_DOWN, x, y, 0))
                    decor.dispatchTouchEvent(MotionEvent.obtain(down, down + 80, MotionEvent.ACTION_UP, x, y, 0))
                    result.success(true)
                } else {
                    result.notImplemented()
                }
            }
    }
}
