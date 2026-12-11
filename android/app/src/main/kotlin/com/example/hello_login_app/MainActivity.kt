package com.example.hello_login_app

import android.os.Build
import android.os.Bundle
import android.util.Log
import android.view.View
import android.view.ViewGroup
import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity

class MainActivity : FlutterActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // 系统窗口不再随输入法做 resize 动画，避免厂商 ROM 每帧计算 insets。
        window.setSoftInputMode(WindowManager.LayoutParams.SOFT_INPUT_ADJUST_NOTHING)
        // FlutterView 的 IME 动画回调可能在 onAttachedToWindow 才注册，
        // 放到首帧之后清理，避免被 Flutter 重新覆盖回去。
        window.decorView.post { clearImeAnimation() }
    }

    override fun onResume() {
        super.onResume()
        // 从后台切回 / 键盘状态变化时兜底再清一次。
        window.decorView.post { clearImeAnimation() }
    }

    /** 逐级清空 WindowInsetsAnimation.Callback，确保命中 FlutterView 自身。
     *  清掉后 IME 只在开始/结束各通知一次，不再逐帧下发 viewport metrics。 */
    private fun clearImeAnimation() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) return
        clearImeAnimation(window.decorView)
        Log.d("IME_FIX", "WindowInsetsAnimation callbacks cleared")
    }

    private fun clearImeAnimation(v: View) {
        v.setWindowInsetsAnimationCallback(null)
        if (v is ViewGroup) {
            for (i in 0 until v.childCount) clearImeAnimation(v.getChildAt(i))
        }
    }
}
