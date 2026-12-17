@file:Suppress("DEPRECATION")

import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Release 必须使用自有 keystore。未配置 key.properties 时禁止任何 Release 任务，
// 避免 Flutter 默认的 debug key 被当成正式签名对外分发（任何人可重签同名包）。
val keystorePropertiesFile = rootProject.file("key.properties")
val keystoreProperties = Properties().apply {
    if (keystorePropertiesFile.exists()) {
        keystorePropertiesFile.inputStream().use { load(it) }
    }
}

android {
    namespace = "com.example.hello_login_app"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // 独立 applicationId：不再使用 com.example.* 示例包名，防止冒名升级。
        // ⚠️ 与旧安装不同包名，升级后需在手机上卸载旧 App 并重新登录一次。
        applicationId = "com.ykjb.xunjian"
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        if (keystorePropertiesFile.exists()) {
            create("release") {
                storeFile = rootProject.file(
                    keystoreProperties.getProperty("storeFile") ?: ""
                )
                storePassword = keystoreProperties.getProperty("storePassword") ?: ""
                keyAlias = keystoreProperties.getProperty("keyAlias") ?: ""
                keyPassword = keystoreProperties.getProperty("keyPassword") ?: ""
            }
        }
    }

    buildTypes {
        release {
            if (keystorePropertiesFile.exists()) {
                signingConfig = signingConfigs.getByName("release")
            }
            // 混淆 + 资源压缩，提高反编译成本。
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro",
            )
        }
    }
}

// 只在真正跑 Release 任务时校验，flutter run（assembleDebug）不受影响。
// 用 startParameter.taskNames（List<String>）而非 taskGraph.whenReady：
// 后者在 KTS 下 whenReady 有 Closure/Action 两个重载，lambda 参数写法极易触发
// "Argument type mismatch ... Closure expected" 的编译错误。
if (gradle.startParameter.taskNames.any { it.contains("Release") } &&
    !keystorePropertiesFile.exists()
) {
    throw GradleException(
        "Release 构建必须配置 android/key.properties（自有 keystore），" +
            "禁止使用 debug key 签名。需写入 storeFile/storePassword/keyAlias/keyPassword。"
    )
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}
