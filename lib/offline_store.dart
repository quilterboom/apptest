import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'config.dart';
import 'yida_api.dart';

/// 离线数据仓库：用 SharedPreferences 做本地持久化，不引入任何新依赖。
///
/// 分两类数据：
///  1) 读缓存（联网拉到后写本地，断网时读本地兜底）：
///     - 承包商清单、某承包商的计划配置 + 状态表、当前用户、点检项。
///  2) 待同步队列（断网时的录入先落本地，联网后由 [OfflineSync] 补传）：
///     - 临时表录入队列 sync_queue；
///     - 状态表补建队列 status_queue（离线进入录入页时本地生成编号，联网后补建）。
///
/// 所有键都带 [prefix]，便于退出登录时按前缀清理。
class OfflineStore {
  OfflineStore(this._prefs);

  final SharedPreferences _prefs;

  static const prefix = 'offline_';

  static const _kContractors = '${prefix}contractors';
  static const _kUser = '${prefix}user';
  static const _kSyncQueue = '${prefix}sync_queue';
  static const _kStatusQueue = '${prefix}status_queue';

  static String kPlans(String contractor) => '${prefix}plans_${contractor}';
  static String kItems(String contractor, String formName, String cycle) =>
      '${prefix}items_${contractor}|$formName|$cycle';
  static String kStatusNum(String contractor, String formName, String cycle,
          int startTs, int endTs) =>
      '${prefix}statusnum_$contractor|$formName|$cycle|$startTs|$endTs';

  /// 清空全部离线数据（退出登录时调用）。
  Future<void> clearAll() async {
    for (final k in _prefs.getKeys().where((k) => k.startsWith(prefix)).toList()) {
      await _prefs.remove(k);
    }
  }

  // ===== 承包商清单 =====
  Future<void> saveContractors(List<String> names) =>
      _prefs.setString(_kContractors, jsonEncode(names));

  List<String> loadContractors() {
    final s = _prefs.getString(_kContractors);
    if (s == null || s.isEmpty) return const [];
    try {
      final v = jsonDecode(s);
      if (v is List) return v.map((e) => e.toString()).toList();
    } catch (_) {}
    return const [];
  }

  // ===== 当前用户 =====
  Future<void> saveUser(YidaUser u) async {
    // 🔒 换账号登录时清空上一账号的离线缓存与待同步队列，避免读到他人点检数据、
    // 或以新身份补传旧账号的 job。同账号重新登录（登录态失效重登）workNo 不变，
    // 数据保留以便续传未完成的录入。
    final old = loadUser();
    if (old != null && old.workNo.isNotEmpty && old.workNo != u.workNo) {
      await clearAll();
    }
    await _prefs.setString(
      _kUser,
      jsonEncode({'name': u.name, 'workNo': u.workNo, 'dept': u.dept}),
    );
  }

  YidaUser? loadUser() {
    final s = _prefs.getString(_kUser);
    if (s == null || s.isEmpty) return null;
    try {
      final m = jsonDecode(s) as Map<String, dynamic>;
      return YidaUser(
        name: (m['name'] ?? '').toString(),
        workNo: (m['workNo'] ?? '').toString(),
        dept: (m['dept'] ?? '').toString(),
      );
    } catch (_) {
      return null;
    }
  }

  // ===== 计划配置 + 状态表（按承包商）=====
  Future<void> savePlans(
    String contractor,
    List<PlanConfig> configs,
    List<XjStatus> statuses,
  ) =>
      _prefs.setString(
        kPlans(contractor),
        jsonEncode({
          'configs': configs.map((c) => c.toJson()).toList(),
          'statuses': statuses.map((s) => s.toJson()).toList(),
        }),
      );

  ({List<PlanConfig> configs, List<XjStatus> statuses})? loadPlans(
      String contractor) {
    final s = _prefs.getString(kPlans(contractor));
    if (s == null || s.isEmpty) return null;
    try {
      final m = jsonDecode(s) as Map<String, dynamic>;
      final configs = ((m['configs'] as List?) ?? const [])
          .whereType<Map>()
          .map((e) => PlanConfig.fromJson(Map<String, dynamic>.from(e)))
          .toList();
      final statuses = ((m['statuses'] as List?) ?? const [])
          .whereType<Map>()
          .map((e) => XjStatus.fromJson(Map<String, dynamic>.from(e)))
          .toList();
      return (configs: configs, statuses: statuses);
    } catch (_) {
      return null;
    }
  }

  // ===== 点检项（按 承包商|表单名|周期）=====
  Future<void> saveItems(
    String contractor,
    String formName,
    String cycle,
    List<XjItem> items,
  ) =>
      _prefs.setString(
        kItems(contractor, formName, cycle),
        jsonEncode(items.map((e) => e.toJson()).toList()),
      );

  List<XjItem>? loadItems(String contractor, String formName, String cycle) {
    final s = _prefs.getString(kItems(contractor, formName, cycle));
    if (s == null || s.isEmpty) return null;
    try {
      final v = jsonDecode(s) as List;
      return v
          .whereType<Map>()
          .map((e) => XjItem.fromJson(Map<String, dynamic>.from(e)))
          .toList(growable: true);
    } catch (_) {
      return null;
    }
  }

  // ===== 状态表巡检编号（离线进入时本地生成，联网后补建要复用同一编号）=====
  Future<void> saveStatusNum(String contractor, String formName, String cycle,
          int startTs, int endTs, String num) =>
      _prefs.setString(
        kStatusNum(contractor, formName, cycle, startTs, endTs),
        num,
      );

  String? loadStatusNum(String contractor, String formName, String cycle,
      int startTs, int endTs) {
    final s = _prefs.getString(
        kStatusNum(contractor, formName, cycle, startTs, endTs));
    return (s == null || s.isEmpty) ? null : s;
  }

  // ===== 临时表录入队列 =====
  List<Map<String, dynamic>> loadSyncQueue() => _loadQueue(_kSyncQueue);

  Future<void> enqueueSync(Map<String, dynamic> job) =>
      _enqueue(_kSyncQueue, job);

  Future<void> removeSync(String id) => _remove(_kSyncQueue, id);

  // ===== 状态表补建队列 =====
  List<Map<String, dynamic>> loadStatusQueue() => _loadQueue(_kStatusQueue);

  Future<void> enqueueStatus(Map<String, dynamic> job) =>
      _enqueue(_kStatusQueue, job);

  Future<void> removeStatus(String id) => _remove(_kStatusQueue, id);

  int get pendingSyncCount => loadSyncQueue().length;
  int get pendingStatusCount => loadStatusQueue().length;
  bool get hasPending => pendingSyncCount > 0 || pendingStatusCount > 0;

  // ===== 队列通用实现 =====
  // 注意：这里必须返回「可增长」列表。返回 const [] 会让 _enqueue 的 add 抛
  // Unsupported operation: Cannot add to an unmodifiable list。
  List<Map<String, dynamic>> _loadQueue(String key) {
    final s = _prefs.getString(key);
    if (s == null || s.isEmpty) return <Map<String, dynamic>>[];
    try {
      final v = jsonDecode(s) as List;
      return v
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList(growable: true);
    } catch (_) {
      return <Map<String, dynamic>>[];
    }
  }

  /// 同一条 job 用 [id] 去重：同一行反复录入只保留最新一次，
  /// 避免断网期间改了 10 次就连发 10 条重复更新。
  Future<void> _enqueue(String key, Map<String, dynamic> job) async {
    final id = (job['id'] ?? '').toString();
    if (id.isEmpty) return;
    final list = _loadQueue(key);
    final idx = list.indexWhere((e) => (e['id'] ?? '').toString() == id);
    if (idx >= 0) {
      list[idx] = job;
    } else {
      list.add(job);
    }
    await _prefs.setString(key, jsonEncode(list));
  }

  Future<void> _remove(String key, String id) async {
    final list = _loadQueue(key)
        .where((e) => (e['id'] ?? '').toString() != id)
        .toList();
    await _prefs.setString(key, jsonEncode(list));
  }
}

/// 全局离线同步协调器：在 App 前台且已有登录态时，把本地队列补传到宜搭。
///
/// 只在 [flush] 被调用时工作（App 启动 / 回到前台 / 手动触发），
/// 不主动轮询接口，避免无谓耗电；网络差时请求会抛异常，队列保持不变，
/// 下次触发再试。
class OfflineSync {
  OfflineSync._();

  static final OfflineSync instance = OfflineSync._();

  bool _running = false;

  /// 把本地队列补传到宜搭，返回成功补传的条数。
  /// 无登录态 / 无待同步数据 / 正在同步时会直接返回 0，不会抛异常。
  Future<int> flush() async {
    if (_running) return 0;
    _running = true;
    var done = 0;
    try {
      final prefs = await SharedPreferences.getInstance();
      final store = OfflineStore(prefs);
      if (!store.hasPending) return 0;

      YidaApi api;
      try {
        api = YidaApi(prefs)..init();
      } catch (_) {
        // 未登录 / Cookie 失效：等登录后 AuthGate 再触发。
        return 0;
      }

      // ① 先补建状态表：离线进入录入页时本地生成了编号，联网后要按该编号补建，
      //    这样临时表里已录入的行和状态表编号才一致。
      for (final job in store.loadStatusQueue()) {
        try {
          await api.ensureStatusRowWithNum(
            contractor: (job['contractor'] ?? '').toString(),
            formName: (job['formName'] ?? '').toString(),
            cycle: (job['cycle'] ?? '').toString(),
            start: DateTime.fromMillisecondsSinceEpoch(
                (job['startTs'] as num?)?.toInt() ?? 0),
            end: DateTime.fromMillisecondsSinceEpoch(
                (job['endTs'] as num?)?.toInt() ?? 0),
            fixedNum: (job['num'] ?? '').toString(),
          );
          await store.removeStatus((job['id'] ?? '').toString());
          done++;
        } catch (e) {
          debugPrint('[OfflineSync] 补建状态表失败（稍后重试）: $e');
          break; // 网络不通，停止后续请求，避免每条都超时
        }
      }

      // ② 再补传临时表录入（有则改、无则增，幂等）。
      for (final job in store.loadSyncQueue()) {
        try {
          await api.syncTempItemFromJob(job);
          await store.removeSync((job['id'] ?? '').toString());
          done++;
        } catch (e) {
          debugPrint('[OfflineSync] 补传录入失败（稍后重试）: $e');
          break;
        }
      }
      if (done > 0) {
        debugPrint('[OfflineSync] 已补传 $done 条离线数据');
      }
      return done;
    } finally {
      _running = false;
    }
  }
}
