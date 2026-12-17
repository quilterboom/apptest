package com.example.hello_login_app

import android.os.Build
import android.os.Bundle
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import android.util.Log
import android.view.View
import android.view.ViewGroup
import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

class MainActivity : FlutterActivity() {
    companion object {
        private const val COOKIE_CHANNEL = "com.example.hello_login_app/secure_cookie"
        private const val KEY_ALIAS = "yida_cookie_aes_key"
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // 登录票据用 Android Keystore（AES-256-GCM）加密后才允许落盘，
        // 密钥存在系统 keystore，不随 SharedPreferences 一起被备份/导出。
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, COOKIE_CHANNEL)
            .setMethodCallHandler { call, result ->
                try {
                    when (call.method) {
                        "encrypt" -> result.success(encryptCookie(call.arguments as String))
                        "decrypt" -> result.success(decryptCookie(call.arguments as String))
                        else -> result.notImplemented()
                    }
                } catch (e: Exception) {
                    result.error("COOKIE_CRYPTO_ERROR", e.message, null)
                }
            }
    }

    private fun cookieKey(): SecretKey {
        val ks = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        val existing = ks.getKey(KEY_ALIAS, null)
        if (existing is SecretKey) return existing
        val spec = KeyGenParameterSpec.Builder(
            KEY_ALIAS,
            KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT
        )
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
            .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
            .setKeySize(256)
            .build()
        return KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
            .apply { init(spec) }
            .generateKey()
    }

    /** 返回 Base64(12 字节 IV + 密文+TAG)，TAG 长度 128 bit。 */
    private fun encryptCookie(plain: String): String {
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, cookieKey())
        val blob = cipher.iv + cipher.doFinal(plain.toByteArray(Charsets.UTF_8))
        return Base64.encodeToString(blob, Base64.NO_WRAP)
    }

    private fun decryptCookie(data: String): String {
        val blob = Base64.decode(data, Base64.NO_WRAP)
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(
            Cipher.DECRYPT_MODE,
            cookieKey(),
            GCMParameterSpec(128, blob.copyOfRange(0, 12))
        )
        return String(cipher.doFinal(blob.copyOfRange(12, blob.size)), Charsets.UTF_8)
    }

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
