# Flutter 引擎与插件通过反射/生成器注册，必须保留。
-keep class io.flutter.** { *; }
-keep class io.flutter.app.** { *; }
-keep class io.flutter.plugin.** { *; }
-keep class io.flutter.util.** { *; }
-keep class io.flutter.view.** { *; }
-keep class io.flutter.plugins.** { *; }

# Activity 是 Android 入口，不能被混淆改名。
-keep class com.example.hello_login_app.MainActivity { *; }

# 保留注解与签名相关属性，避免 GCM / Keystore 相关类被优化掉。
-keepattributes *Annotation*
-keepattributes Signature
