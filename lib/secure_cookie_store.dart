import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'config.dart';

/// 登录票据安全存储。
///
/// 之前 Cookie 明文写在 SharedPreferences（XML）里，root / 备份 / 取证工具
/// 可直接拿到完整会话凭证。现在：
///   - 持久化：每个 Cookie 值经 Android Keystore（AES-256-GCM）加密后落盘；
///   - 明文：只保留在内存 [_jar]，供 [YidaApi.init] 同步读取；
///   - 兼容：启动时发现旧明文会自动加密回写（迁移一次）。
///
/// 必须在 [main] 里 `await SecureCookieStore.instance.load()` 之后再 runApp。
class SecureCookieStore {
  SecureCookieStore._();

  static final SecureCookieStore instance = SecureCookieStore._();

  static const MethodChannel _channel =
      MethodChannel('com.example.hello_login_app/secure_cookie');
  static const String _cipherPrefix = 'enc:v1:';

  /// 明文票据，只在内存里。
  final Map<String, String> _jar = <String, String>{};
  bool _loaded = false;

  Future<void> load() async {
    if (_loaded) return;
    final prefs = await SharedPreferences.getInstance();
    for (final key in prefs.getKeys()) {
      if (!key.startsWith(AppConfig.cookieKeyPrefix)) continue;
      final name = key.substring(AppConfig.cookieKeyPrefix.length);
      final stored = prefs.getString(key);
      if (name.isEmpty || stored == null || stored.isEmpty) continue;

      String plain;
      if (stored.startsWith(_cipherPrefix)) {
        try {
          plain = await _decrypt(stored.substring(_cipherPrefix.length));
        } catch (_) {
          // 密钥丢失 / 密文损坏（例如卸载重装后残留）：跳过，等重新登录。
          debugPrint('[SecureCookie] 解密 $name 失败，已忽略该项');
          continue;
        }
      } else {
        // 旧版本遗留的明文：读取后立刻加密回写，完成一次性迁移。
        plain = stored;
        await _writeEncrypted(prefs, name, plain);
      }
      if (plain.isNotEmpty) _jar[name] = plain;
    }
    _loaded = true;
  }

  /// 同步读取（仅在 load() 完成后调用）。
  String? get(String name) => _jar[name];

  bool containsKey(String name) => _jar.containsKey(name);

  int get length => _jar.length;

  /// 给 YidaApi 用的只读快照，避免外部修改。
  Map<String, String> get snapshot => Map<String, String>.unmodifiable(_jar);

  /// 登录成功后整批替换：先清旧键，再逐项加密写入。
  Future<void> saveAll(Map<String, String> values) async {
    final prefs = await SharedPreferences.getInstance();
    await clearPersisted(prefs);
    _jar.clear();
    for (final entry in values.entries) {
      if (entry.key.isEmpty || entry.value.isEmpty) continue;
      _jar[entry.key] = entry.value;
      await _writeEncrypted(prefs, entry.key, entry.value);
    }
  }

  /// 退出登录 / 登录态失效：同时清内存与持久化票据。
  Future<void> clear() async {
    _jar.clear();
    await clearPersisted();
  }

  Future<void> clearPersisted([SharedPreferences? prefs]) async {
    final p = prefs ?? await SharedPreferences.getInstance();
    final keys = p
        .getKeys()
        .where((k) => k.startsWith(AppConfig.cookieKeyPrefix))
        .toList();
    for (final k in keys) {
      await p.remove(k);
    }
  }

  Future<void> _writeEncrypted(
      SharedPreferences prefs, String name, String plain) async {
    final cipher = await _encrypt(plain);
    await prefs.setString(
      '${AppConfig.cookieKeyPrefix}$name',
      '$_cipherPrefix$cipher',
    );
  }

  Future<String> _encrypt(String plain) async {
    final v = await _channel.invokeMethod<String>('encrypt', plain);
    if (v == null || v.isEmpty) throw StateError('Keystore 加密返回空值');
    return v;
  }

  Future<String> _decrypt(String cipher) async {
    final v = await _channel.invokeMethod<String>('decrypt', cipher);
    if (v == null) throw StateError('Keystore 解密返回空值');
    return v;
  }
}
