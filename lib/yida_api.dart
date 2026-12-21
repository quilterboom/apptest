import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'config.dart';
import 'secure_cookie_store.dart';

/// 巡检计划配置表的一条记录：某个承包商名下的「巡检单 + 周期」。
class PlanConfig {
  final String formName; // selectField_mswuggd8 巡检单名称
  final String cycle; // radioField_msps6l9e 巡检周期

  const PlanConfig({required this.formName, required this.cycle});

  Map<String, dynamic> toJson() => {'formName': formName, 'cycle': cycle};

  factory PlanConfig.fromJson(Map<String, dynamic> m) => PlanConfig(
        formName: (m['formName'] ?? '').toString(),
        cycle: (m['cycle'] ?? '').toString(),
      );

  @override
  String toString() => '$formName|$cycle';
}

/// 宜搭字段值归一化：
/// radio / select 字段可能返回 String、List、或 JSON 数组字符串（如 `["周"]`），
/// 统一取出第一个非空元素的文本，避免 `["创世纪"]` 参与字符串比对。
String yidaText(dynamic v) {
  if (v == null) return '';
  if (v is List) {
    for (final e in v) {
      final s = yidaText(e);
      if (s.isNotEmpty) return s;
    }
    return '';
  }
  var s = v.toString().trim();
  if (s.startsWith('[') && s.endsWith(']')) {
    try {
      final decoded = jsonDecode(s);
      if (decoded is List) return yidaText(decoded);
    } catch (_) {
      // 不是合法 JSON，按原字符串处理
    }
  }
  if (s == 'null' || s == '[]') return '';
  return s;
}

/// 对齐 main.js generateYidaStyleUuid()（184~218 行）：
/// 32 位大写 UUID v4（无横线）+ YYYYMMDD，共 40 位。
String generateYidaStyleUuid() {
  final rnd = Random.secure();
  final hex = List<String>.generate(
    16,
    (_) => rnd.nextInt(256).toRadixString(16).padLeft(2, '0'),
  );
  // UUID v4：第 7 个字节高位固定为 4，第 9 个字节变体位为 8/9/a/b。
  hex[6] = '${hex[6][0]}4';
  hex[8] =
      '${((int.parse(hex[8][0], radix: 16) & 0x3) | 0x8).toRadixString(16)}${hex[8][1]}';
  final now = DateTime.now();
  final ymd = '${now.year}'
      '${now.month.toString().padLeft(2, '0')}'
      '${now.day.toString().padLeft(2, '0')}';
  return '${hex.join().toUpperCase()}$ymd';
}

/// 状态表建行去重用（进程内）：同一行（承包商+单名+周期+起+止）只建一次。
/// - value 是「确保该行存在并返回编号」的 Future，后台同步与录入页共用；
/// - 避免打开计划页的后台批量同步与用户点进录入页并发重复建行。
/// key 与 OfflineStore.kStatusNum 同构，便于与本地编号缓存对齐。
final Map<String, Future<String>> _statusRowEnsureFutures =
    <String, Future<String>>{};

/// 状态表建行的稳定 key（与 OfflineStore.kStatusNum 同构）。
String statusRowKey(String contractor, String formName, String cycle,
        DateTime start, DateTime end) =>
    '$contractor|$formName|$cycle|'
    '${DateTime(start.year, start.month, start.day).millisecondsSinceEpoch}|'
    '${DateTime(end.year, end.month, end.day).millisecondsSinceEpoch}';

/// 状态表一条记录（未完成巡检单列表的一行）。
class XjStatus {
  final String formInstId;
  final String xjNum; // textField_mt3xua9w 巡检编号
  final String formName; // selectField_mswuggd8 完整表单名（带【电站】【周期】）
  final String contractor; // radioField_msps6l9c
  final String cycle; // radioField_msps6l9e
  final String status; // textField_mt3s3un7
  final int startTs; // textField_mt3uc6wy
  final int endTs; // textField_mt3uc6wz

  XjStatus({
    required this.formInstId,
    required this.xjNum,
    required this.formName,
    required this.contractor,
    required this.cycle,
    required this.status,
    required this.startTs,
    required this.endTs,
  });

  Map<String, dynamic> toJson() => {
        'formInstId': formInstId,
        'xjNum': xjNum,
        'formName': formName,
        'contractor': contractor,
        'cycle': cycle,
        'status': status,
        'startTs': startTs,
        'endTs': endTs,
      };

  factory XjStatus.fromJson(Map<String, dynamic> m) => XjStatus(
        formInstId: (m['formInstId'] ?? '').toString(),
        xjNum: (m['xjNum'] ?? '').toString(),
        formName: (m['formName'] ?? '').toString(),
        contractor: (m['contractor'] ?? '').toString(),
        cycle: (m['cycle'] ?? '').toString(),
        status: (m['status'] ?? '').toString(),
        startTs: (m['startTs'] as num?)?.toInt() ?? 0,
        endTs: (m['endTs'] as num?)?.toInt() ?? 0,
      );

  factory XjStatus.fromFormData(String formInstId, Map<String, dynamic> fd) {
    return XjStatus(
      formInstId: formInstId,
      xjNum: yidaText(fd['textField_mt3xua9w']),
      formName: yidaText(fd[AppConfig.statusFormNameField]),
      contractor: yidaText(fd[AppConfig.statusContractorField]),
      cycle: yidaText(fd[AppConfig.statusCycleField]),
      status: yidaText(fd[AppConfig.statusValueField]),
      startTs: _parseTs(fd[AppConfig.statusStartField]),
      endTs: _parseTs(fd[AppConfig.statusEndField]),
    );
  }

  /// 状态表起止字段可能是毫秒时间戳字符串，也可能是
  /// "YYYY-MM-DD HH:mm:ss" / "YYYY-MM-DD"，这里统一成毫秒。
  static int _parseTs(dynamic v) {
    if (v == null) return 0;
    if (v is int) return v;
    final s = yidaText(v);
    if (s.isEmpty) return 0;
    final n = int.tryParse(s);
    if (n != null) return n < 100000000000 ? n * 1000 : n;
    final d = DateTime.tryParse(s.replaceFirst(' ', 'T'));
    return d?.millisecondsSinceEpoch ?? 0;
  }

  /// 拆分完整表单名：KDC核心机房周巡检表【三电站通用】【周】
  String get baseName => formName.split('【').first;
  String get powerStation => _bracketAt(formName, 0);
  String get cycleSuffix => _bracketAt(formName, 1);
  static String _bracketAt(String s, int index) {
    final parts = s.split('【');
    if (parts.length <= index + 1) return '';
    return parts[index + 1].split('】').first;
  }
}

/// 点检表一行（合并原始表 + 临时表后的结果）。
class XjItem {
  final Map<String, dynamic> data;
  /// 临时表记录 ID；原始表行为空。录入成功写入临时表后可就地回写，
  /// 以便当前页面立即拿到删除所需的 ID（无需退出重进）。
  String formInstId;
  final String seqText; // 多行拼接的序号/位置/标准描述
  /// 是否来自临时表（已录入的巡检条目）。原始表是点检标准定义，
  /// 即使有 formInstId 也绝不能删除；只有临时表记录允许执行删除。
  bool fromTemp;

  XjItem({
    required this.data,
    required this.formInstId,
    required this.seqText,
    this.fromTemp = false,
  });

  /// 录入成功写入临时表后，就地标记为临时表记录。
  /// 这样当前页面就能立即显示重置按钮并携带真实 formInstId，
  /// 不必等退出重进重新拉取。原始表标准定义绝不会调用此方法。
  void markSyncedToTemp(String id) {
    if (id.isEmpty) return;
    formInstId = id;
    fromTemp = true;
  }

  Map<String, dynamic> toJson() => {
        'data': data,
        'formInstId': formInstId,
        'seqText': seqText,
        'fromTemp': fromTemp,
      };

  factory XjItem.fromJson(Map<String, dynamic> m) => XjItem(
        data: (m['data'] is Map)
            ? Map<String, dynamic>.from(m['data'] as Map)
            : <String, dynamic>{},
        formInstId: (m['formInstId'] ?? '').toString(),
        seqText: (m['seqText'] ?? '').toString(),
        fromTemp: m['fromTemp'] == true,
      );

  String get location => (data['textField_2p3w11z'] ?? '').toString();
  String get system => (data['textField_zaan3gp'] ?? '').toString();
  String get standard =>
      (data['textField_83qomil'] ?? '').toString(); // 标准参考值
  String get method => (data['textField_u9y4z3n'] ?? '').toString(); // 点检方式
  String get description =>
      (data['axcvbhn'] ?? data['textField_axcvbhn'] ?? '').toString();

  /// 点检结果：正常/异常/不存在/其他（临时表字段 radioField_msvihlap）
  String get result => (data['radioField_msvihlap'] ?? '').toString();
  String get value => (data['textField_msvihlaq'] ?? '').toString();
  String get remark => (data['textField_msvihlar'] ?? '').toString();
  String get person => (data['textField_mtjf0rx4'] ?? '').toString();
  String get personNo => (data['textField_mwkhh7p2'] ?? '').toString();
  String get inspectTime => (data['textField_mtjgbumb'] ?? '').toString();

  /// 是否已点检：临时表里存在有效结果。
  bool get isInspected =>
      result.isNotEmpty ||
      person.isNotEmpty ||
      inspectTime.isNotEmpty;

  /// 是否携带临时表「录入痕迹」（结果/人/工号/时间/测量值/备注/完成标记）。
  /// 原始表是点检标准定义，绝不会有这些字段，故可据此区分临时表录入记录。
  /// 用途：即便 completed 判定因字段差异失效，只要录过数据，仍应保留
  /// 临时表记录（含 fromTemp 与其 formInstId），否则重置按钮会消失。
  bool get hasInputTrace =>
      isInspected ||
      personNo.isNotEmpty ||
      value.isNotEmpty ||
      remark.isNotEmpty ||
      yidaText(data['radioField_mspsk6g5']).isNotEmpty;

  /// 是否允许对该条目执行「重置」（删临时表记录）。
  /// 必须同时有 formInstId（删除接口需要）且确属临时表录入记录；
  /// 原始表标准定义即使带 formInstId 也绝不允许。
  bool get canReset => formInstId.isNotEmpty && (fromTemp || hasInputTrace);

  /// 完成判定（对齐宜搭 DoAndNodo：radioField_mspsk6g5 有值 = 已完成）。
  /// ⚠️ 实测临时表历史数据的 radioField_mspsk6g5 全为 null，但记录里有
  /// 点检结果/点检人/点检时间（确属已点检）。若严格只看该字段会得到已完成 0，
  /// 与宜搭不符。故采用「字段优先 + 结果/人/时间兜底」：
  /// mspsk6g5 有值 OR 结果/点检人/点检时间任一非空 = 已完成。
  bool get completed =>
      yidaText(data['radioField_mspsk6g5']).isNotEmpty || isInspected;
}

/// 当前登录用户（来自宜搭页面内嵌的 window.loginUser）。
class YidaUser {
  final String name; // userName / loginUserName
  final String workNo; // businessWorkNo / userId（工号）
  final String dept; // deptName

  const YidaUser({
    required this.name,
    required this.workNo,
    required this.dept,
  });

  Map<String, dynamic> toJson() => {
        'name': name,
        'workNo': workNo,
        'dept': dept,
      };

  factory YidaUser.fromJson(Map<String, dynamic> m) => YidaUser(
        name: (m['name'] ?? '').toString(),
        workNo: (m['workNo'] ?? '').toString(),
        dept: (m['dept'] ?? '').toString(),
      );

  bool get isValid => name.isNotEmpty || workNo.isNotEmpty;
}

/// 宜搭接口异常。
class YidaException implements Exception {
  final String message;
  YidaException(this.message);
  @override
  String toString() => message;
}

/// 登录态失效专用异常：由 [YidaApi.onAuthExpired] 统一跳回登录界面。
/// 各页面原有的 catch 仍会拿到友好文案，不会显示一长串 HTML/接口错误。
class YidaAuthExpiredException extends YidaException {
  YidaAuthExpiredException([String message = '登录状态已失效，请重新登录'])
      : super(message);
}

/// 宜搭 API 客户端：用 WebView 提取并保存的 Cookie 直接请求后端接口。
class YidaApi {
  /// 兼容旧调用点：票据改由 [SecureCookieStore] 管理，构造参数仅占位。
  YidaApi([SharedPreferences? unusedPrefs]);

  late final String _cookieHeader;
  late final String _csrfToken;

  /// 登录态失效时的全局回调，由 main.dart 在 runApp 前注入：
  /// 清本地票据 + WebView Cookie，再 pushAndRemoveUntil 回登录门禁。
  static Future<void> Function()? onAuthExpired;
  static bool _authExpiredFiring = false;

  /// 只触发一次跳转：同一次失效往往有多个并发请求同时报错，
  /// 用 microtask + flag 合并，避免连续 push 多个登录页。
  static void _fireAuthExpired() {
    if (_authExpiredFiring) return;
    _authExpiredFiring = true;
    unawaited(Future.microtask(() async {
      try {
        await YidaApi.onAuthExpired?.call();
      } catch (e) {
        debugPrint('[YidaApi] 登录态失效跳转失败: $e');
      } finally {
        _authExpiredFiring = false;
      }
    }));
  }

  /// 宜搭接口正常时永远返回 JSON；出现 401/403、被重定向到钉钉登录页、
  /// 或返回登录页 HTML，都说明 Cookie 已过期/失效。
  void _checkAuthResponse(http.Response resp, String path,
      {bool allowHtml = false}) {
    final code = resp.statusCode;
    final body = resp.body;
    final lower = body.toLowerCase();
    final finalUrl = resp.request?.url.toString().toLowerCase() ?? '';
    final toLoginPage = finalUrl.contains('login.dingtalk.com') ||
        finalUrl.contains('passport') ||
        finalUrl.contains('/login');
    // allowHtml：该接口本来就返回 HTML（userInfoPage），只有「不含
    // window.loginUser 且带钉钉登录页特征」才算失效，避免误杀正常页面。
    final htmlPage = allowHtml
        ? (!lower.contains('loginuser') &&
            (lower.contains('login.dingtalk.com') ||
                lower.contains('passport') ||
                lower.contains('扫码登录') ||
                lower.contains('账号密码登录')))
        : (lower.contains('<html') ||
            lower.contains('<!doctype') ||
            (lower.contains('login') && lower.contains('dingtalk')));
    if (code == 401 ||
        code == 403 ||
        toLoginPage ||
        (htmlPage && !body.trimLeft().startsWith('{'))) {
      YidaApi._fireAuthExpired();
      throw YidaAuthExpiredException();
    }
  }

  /// success=false 里区分「登录失效」与「业务参数错误」，避免误跳登录页。
  static bool _isAuthError(String msg, String code, String body) {
    // 扫描更长的响应体：登录失效提示可能藏在靠后位置（如 JSON errorMsg 深处），
    // 只看前 300 字符会漏判。2000 字符覆盖绝大多数响应且不至于扫超长 HTML。
    final s = '$msg $code ${body.substring(0, body.length.clamp(0, 2000))}'
        .toLowerCase();
    return s.contains('login failed') ||
        s.contains('not login') ||
        s.contains('未登录') ||
        s.contains('登录失效') ||
        s.contains('登录已失效') ||
        s.contains('登录超时') ||
        (s.contains('session') && s.contains('expir')) ||
        s.contains('unauthorized') ||
        (s.contains('csrf') && s.contains('invalid'));
  }

  /// 判定重复数据的组合键字段（与 mergeItems 的临时表匹配键一致）。
  static const List<String> duplicateKeyFields = [
    'textField_14hpgba',
    'textField_2p3w11z',
    'textField_zaan3gp',
    'textField_83qomil',
    'textField_u9y4z3n',
    'textField_tasvv4i',
  ];

  /// 重复项分组键：6 个标准字段 trim 后 JSON 编码。
  static String duplicateKey(XjItem it) => jsonEncode(
        duplicateKeyFields
            .map((k) => (it.data[k] ?? '').toString().trim())
            .toList(),
      );

  /// 从本地 Cookie 初始化。缺少关键 Cookie 时抛异常（需重新登录）。
  void init() {
    // 持久化的是 Keystore 密文；明文只在 SecureCookieStore 内存快照里。
    // main() 里已 await load()，这里同步读取即可。
    final jar = SecureCookieStore.instance.snapshot;
    final csrf = jar['c_csrf'] ?? jar['tianshu_csrf_token'];
    if (csrf == null || csrf.isEmpty) {
      YidaApi._fireAuthExpired();
      throw YidaAuthExpiredException('登录状态已失效（缺少 CSRF Token），请重新登录');
    }
    if (!jar.containsKey('yida_user_cookie') ||
        !jar.containsKey('JSESSIONID')) {
      YidaApi._fireAuthExpired();
      throw YidaAuthExpiredException('登录状态不完整，请重新登录');
    }
    _csrfToken = csrf;
    _cookieHeader = jar.entries
        .map((e) => '${e.key}=${e.value}')
        .join('; ');

    // 只打印数量：票据名清单本身也能用于关联账号，不进 logcat。
    debugPrint('[YidaApi] 已载入票据 ${jar.length} 项');
  }

  /// 从宜搭页面内嵌的 window.loginUser 解析当前登录用户（姓名/工号/部门）。
  /// 带登录 Cookie GET 页面 HTML，正则提取，不依赖任何用户信息接口。
  Future<YidaUser> fetchCurrentUser() async {
    final headers = Map<String, String>.from(_headers)
      ..['Accept'] = 'text/html,application/xhtml+xml';
    final resp = await http.get(
      Uri.parse(AppConfig.userInfoPageUrl),
      headers: headers,
    );
    _checkAuthResponse(resp, 'userInfoPage', allowHtml: true);
    final html = resp.body;

    String pick(String field) {
      // 匹配形如  userName : "刘宇鹏"  或  userName:"刘宇鹏"
      final re = RegExp(
        '''$field\\s*:\\s*["']([^"']*)["']''',
      );
      final m = re.firstMatch(html);
      return m?.group(1)?.trim() ?? '';
    }

    var name = pick('userName');
    if (name.isEmpty) name = pick('loginUserName');
    var workNo = pick('businessWorkNo');
    if (workNo.isEmpty) workNo = pick('userId');
    if (workNo.isEmpty) workNo = pick('loginUserId');
    final dept = pick('deptName');

    // 兜底：cookie 里的 tianshu_corp_user 形如 corpid_P297106。
    if (workNo.isEmpty) {
      final jarWorkNo = _cookieWorkNo();
      if (jarWorkNo.isNotEmpty) workNo = jarWorkNo;
    }

    debugPrint('[YidaApi] 当前用户解析完成: ${name.isNotEmpty || workNo.isNotEmpty}');
    return YidaUser(name: name, workNo: workNo, dept: dept);
  }

  /// 从 Cookie tianshu_corp_user 里取工号（corpid_工号）。
  String _cookieWorkNo() {
    final m = RegExp(r'tianshu_corp_user=([^;]+)').firstMatch(_cookieHeader);
    final v = m?.group(1) ?? '';
    final i = v.lastIndexOf('_');
    return i >= 0 && i < v.length - 1 ? v.substring(i + 1) : '';
  }

  /// 请求头对齐抓包中成功的浏览器请求（bx-v / x-requested-with 等）。
  Map<String, String> get _headers => {
        'Cookie': _cookieHeader,
        'Content-Type': 'application/x-www-form-urlencoded',
        'Accept': 'application/json, text/json',
        'Accept-Language': 'zh-CN,zh;q=0.9',
        'bx-v': '2.5.11',
        'x-requested-with': 'XMLHttpRequest',
        // 巡检数据要求实时：禁用 HTTP / 网关 / 代理层缓存。
        'Cache-Control': 'no-cache, no-store, must-revalidate',
        'Pragma': 'no-cache',
        'Expires': '0',
        // 保留 Android UA：Cookie 本身是 Android WebView 登录拿到的。
        // 若网关仍判 LOGIN FAILED，可改成抓包里的桌面 UA 再试。
        'User-Agent':
            'Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36 Chrome/120 Mobile Safari/537.36',
        'Referer': AppConfig.apiReferer,
      };

  Uri _buildUri(String path, Map<String, String> params) {
    final all = <String, String>{
      '_csrf_token': _csrfToken,
      ...params,
    };
    return Uri.parse('${AppConfig.formApiBase}/$path').replace(
      queryParameters: all,
    );
  }

  Future<Map<String, dynamic>> _get(
    String path,
    Map<String, String> params,
  ) async {
    final uri = _buildUri(path, params);
    final resp = await http.get(uri, headers: _headers);
    _checkAuthResponse(resp, path);
    return _parse(resp.body, path);
  }

  Future<Map<String, dynamic>> _post(
    String path,
    Map<String, String> params,
  ) async {
    final uri = _buildUri(path, {});
    final resp = await http.post(
      uri,
      headers: _headers,
      body: params,
    );
    _checkAuthResponse(resp, path);
    return _parse(resp.body, path);
  }

  Map<String, dynamic> _parse(String body, String path) {
    late final Map<String, dynamic> json;
    try {
      json = jsonDecode(body) as Map<String, dynamic>;
    } catch (_) {
      final head = body.substring(0, body.length.clamp(0, 200));
      final lower = head.toLowerCase();
      if (lower.contains('<html') ||
          lower.contains('<!doctype') ||
          lower.contains('login') ||
          lower.contains('钉钉')) {
        YidaApi._fireAuthExpired();
        throw YidaAuthExpiredException();
      }
      throw YidaException('$path 返回非 JSON：$head');
    }
    if (json['success'] == false) {
      final msg = (json['errorMsg'] ?? '未知错误').toString();
      final code = (json['errorCode'] ?? json['code'] ?? '').toString();
      // 只记错误码与业务文案，完整响应里可能回显票据/业务数据，不进 logcat。
      debugPrint('[YidaApi] $path success=false code=$code '
          'msg=${msg.substring(0, msg.length.clamp(0, 80))}');
      if (YidaApi._isAuthError(msg, code, body)) {
        YidaApi._fireAuthExpired();
        throw YidaAuthExpiredException();
      }
      throw YidaException('$path 失败：$msg');
    }
    return json;
  }

  List<Map<String, dynamic>> _dataList(Map<String, dynamic> json) {
    final content = json['content'];
    if (content is! Map) return [];
    final data = content['data'];
    if (data is! List) return [];
    return data.whereType<Map<String, dynamic>>().toList();
  }

  /// 查询状态表总数（对应 getxjstatusdatacount）。
  Future<int> statusCount({String searchFieldJson = '{}'}) async {
    final json = await _get('searchFormDataIds.json', {
      'formUuid': AppConfig.statusFormUuid,
      'searchFieldJson': searchFieldJson,
    });
    final content = json['content'];
    return (content is Map ? (content['totalCount'] ?? 0) : 0) as int;
  }

  /// 分页拉取状态表全量（对应 getxjstatusdata）。
  Future<List<XjStatus>> fetchAllStatus() async {
    final total = await statusCount();
    final pages = (total / AppConfig.pageSize).ceil();
    final out = <XjStatus>[];
    for (var page = 1; page <= pages; page++) {
      final json = await _get('searchFormDatas.json', {
        'formUuid': AppConfig.statusFormUuid,
        'currentPage': '$page',
        'pageSize': '${AppConfig.pageSize}',
        'searchFieldJson': '{}',
      });
      for (final row in _dataList(json)) {
        final fd = (row['formData'] is Map)
            ? Map<String, dynamic>.from(row['formData'] as Map)
            : <String, dynamic>{};
        out.add(XjStatus.fromFormData(
          (row['formInstId'] ?? '').toString(),
          fd,
        ));
      }
    }
    return out;
  }

  /// 通用：按 searchFieldJson 分页拉取某张表的全部原始行（含 formInstId）。
  Future<List<Map<String, dynamic>>> _fetchAllRows(
    String formUuid,
    Map<String, dynamic> searchFields, {
    bool omitSearch = false,
  }) async {
    final rows = <Map<String, dynamic>>[];
    var page = 1;
    var pages = 1;
    while (page <= pages) {
      final params = <String, String>{
        'formUuid': formUuid,
        'currentPage': '$page',
        'pageSize': '${AppConfig.pageSize}',
      };
      // omitSearch=true 时完全不带 searchFieldJson（承包商清单表的"不传参数"）。
      if (!omitSearch) params['searchFieldJson'] = jsonEncode(searchFields);
      final json = await _get('searchFormDatas.json', params);
      final batch = _dataList(json);
      if (page == 1) {
        final content = json['content'];
        final total =
            int.tryParse((content is Map ? content['totalCount'] : 0).toString()) ??
                0;
        pages = total > 0 ? (total / AppConfig.pageSize).ceil() : 1;
      }
      rows.addAll(batch);
      // 兜底：totalCount 缺失 / 偏小时，只要本页是满页就继续拉下一页。
      if (batch.length >= AppConfig.pageSize) {
        pages = page + 1;
      } else if (pages > page) {
        pages = page; // 提前取空，停止
      }
      page++;
      if (page > 200) break; // 防御：服务端忽略页码时避免死循环
    }
    return rows;
  }

  /// 通用：按 searchFieldJson 分页拉取某张表的全部 formData。
  Future<List<Map<String, dynamic>>> _fetchAllFormData(
    String formUuid,
    Map<String, dynamic> searchFields, {
    bool omitSearch = false,
  }) async {
    final rows = await _fetchAllRows(
      formUuid,
      searchFields,
      omitSearch: omitSearch,
    );
    return rows
        .map((r) => (r['formData'] is Map)
            ? Map<String, dynamic>.from(r['formData'] as Map)
            : <String, dynamic>{})
        .toList();
  }

  /// 登录后：不带任何过滤条件全量查询承包商清单表，
  /// 取 contractorField 的值去重后返回。
  /// 登录后：不带任何过滤条件全量查询承包商清单表（连 searchFieldJson 都不传），
  /// 取 contractorField 的值去重后返回。
  Future<List<String>> fetchContractors() async {
    final rows = await _fetchAllFormData(
      AppConfig.contractorFormUuid,
      const {},
      omitSearch: true,
    );
    final names = <String>[];
    final seen = <String>{};
    for (final fd in rows) {
      final v = yidaText(fd[AppConfig.contractorField]);
      if (v.isNotEmpty && seen.add(v)) names.add(v);
    }
    debugPrint('承包商清单表命中 ${rows.length} 条，去重后 ${names.length} 家');
    if (rows.isNotEmpty) {
      debugPrint('承包商清单表首条字段：${rows.first.keys.toList()}');
    }
    return names;
  }

  /// 按承包商查询巡检计划配置表，返回（巡检单名称, 巡检周期）去重列表。
  Future<List<PlanConfig>> fetchPlansByContractor(String contractor) async {
    final rows = await _fetchAllFormData(AppConfig.planFormUuid, {
      AppConfig.planContractorField: contractor,
    });
    final out = <PlanConfig>[];
    final seen = <String>{};
    for (final fd in rows) {
      final name = _firstString(fd, const [
        AppConfig.planFormNameField,
        'selectField_mswuggd8_id',
      ]);
      if (name == null) continue;
      final cycle = _firstString(fd, const [AppConfig.planCycleField]) ?? '';
      final key = '$name|$cycle';
      if (seen.add(key)) out.add(PlanConfig(formName: name, cycle: cycle));
    }
    debugPrint('计划配置表[$contractor] 命中 ${rows.length} 条，去重后 ${out.length} 项');
    if (rows.isNotEmpty) {
      debugPrint('计划配置表首条字段：${rows.first.keys.toList()}');
    }
    return out;
  }

  /// 按承包商拉取状态表全部记录（一次拉全量，本地匹配，避免逐行发请求）。
  /// 若服务端按 radioField 过滤取不到数据（字段值可能是 id / 数组），
  /// 自动降级为不带条件全量拉取，再由 matchStatus 本地精确比对。
  Future<List<XjStatus>> fetchStatusByContractor(String contractor) async {
    final filter = {AppConfig.statusContractorField: contractor};
    var rows = await _fetchAllRows(AppConfig.statusFormUuid, filter);
    if (rows.isEmpty) {
      debugPrint('状态表按[$contractor]过滤无数据，降级为全量拉取');
      rows = await _fetchAllRows(AppConfig.statusFormUuid, const {});
    }
    debugPrint('状态表[$contractor] 取得 ${rows.length} 条记录');
    return rows
        .map((r) => XjStatus.fromFormData(
              (r['formInstId'] ?? '').toString(),
              (r['formData'] is Map)
                  ? Map<String, dynamic>.from(r['formData'] as Map)
                  : <String, dynamic>{},
            ))
        .toList(growable: false);
  }

  /// 对齐 main.js xjstatus()（487~552 行）：点「本期未完成」时调用。
  /// 按 5 字段（承包商 + 巡检单名 + 周期 + 起 + 止）查状态表：
  /// - 已有记录 → 返回该记录的巡检任务例行编号 textField_mt3xua9w；
  /// - 没有记录 → 新建一条「未完成」状态表记录（含新编号），返回编号。
  ///
  /// ⚠️ 起止统一写日期级时间戳（首日 / 末日 00:00），与抓包里已有的状态表记录一致；
  /// 表单名写配置表原值（三段式 `名称【电站】【周期】`），与 JS 的 str 一致。
  Future<String> ensureStatusRow({
    required String contractor,
    required String formName,
    required String cycle,
    required DateTime start,
    required DateTime end,
    String? fixedNum,
    /// true=调用方已确认状态表无此行，跳过查询直接建行（后台批量同步用，省请求）。
    /// 仅在与 ensureStatusRowOnce 去重配合时安全（同一行只建一次）。
    bool knownMissing = false,
  }) async {
    final s = DateTime(start.year, start.month, start.day).millisecondsSinceEpoch;
    final e = DateTime(end.year, end.month, end.day).millisecondsSinceEpoch;
    // 配置表存两段式（如 KNS数据季度巡检表【三电站通用】），
    // 状态表要三段式（补上【季】），查询和插入都用同一个值。
    final fullName = PlanCalendar.fullFormName(formName, cycle);
    final search = <String, dynamic>{
      AppConfig.statusContractorField: contractor,
      AppConfig.statusFormNameField: fullName,
      AppConfig.statusCycleField: cycle,
      AppConfig.statusStartField: s,
      AppConfig.statusEndField: e,
    };
    debugPrint('[YidaApi] 状态表查询字段数=${search.length}');

    XjStatus? hitOf(List<Map<String, dynamic>> list) => matchStatus(
          list
              .map(
                (r) => XjStatus.fromFormData(
                  (r['formInstId'] ?? '').toString(),
                  (r['formData'] is Map)
                      ? Map<String, dynamic>.from(r['formData'] as Map)
                      : <String, dynamic>{},
                ),
              )
              .toList(),
          contractor: contractor,
          formName: fullName,
          cycle: cycle,
          start: start,
          end: end,
        );

    // 后台批量同步已用内存 statusList 确认无记录，跳过查询直接建行，省请求。
    if (!knownMissing) {
      // 先按 5 字段服务端过滤；radio/select 值格式差异可能查不到，
      // 再降级为全量拉取 + 本地宽松匹配，尽量避免重复新增。
      var hit = hitOf(await _fetchAllRows(AppConfig.statusFormUuid, search));
      if (hit == null) {
        hit = hitOf(await _fetchAllRows(AppConfig.statusFormUuid, const {}));
      }
      if (hit != null) {
        if (hit.xjNum.isNotEmpty) {
          debugPrint('[YidaApi] 状态表已有记录 → 复用巡检编号 ${hit.xjNum}');
          return hit.xjNum;
        }
        // 状态表已有记录但没有编号：绝不重复建行。
        // 离线补建带回本地编号则复用；后台同步返回空串让上层跳过。
        debugPrint('[YidaApi] 状态表已有记录但无编号 → 跳过建行（${hit.formInstId}）');
        return fixedNum ?? '';
      }
    } else {
      debugPrint('[YidaApi] 后台同步：已知缺失，跳过查询直接建行');
    }

    // 离线补建时传入本地已生成的编号，保证与临时表里录入的编号一致；
    // 联网正常进入时 fixedNum 为空，仍现场生成。
    final no = (fixedNum != null && fixedNum.isNotEmpty)
        ? fixedNum
        : generateYidaStyleUuid();
    final data = <String, dynamic>{
      ...search,
      AppConfig.statusNumField: no,
      AppConfig.statusValueField: '未完成',
    };
    await _post('saveFormData.json', {
      'formUuid': AppConfig.statusFormUuid,
      'appType': AppConfig.appType,
      'formDataJson': jsonEncode(data),
    });
    debugPrint('[YidaApi] 状态表新建「未完成」记录，巡检编号=$no');
    return no;
  }

  /// 带去重的「确保状态表行存在」：同一行只发一次建行请求。
  /// 后台批量同步与录入页 _openInspection 共用，避免并发重复建行。
  /// 返回巡检编号；若已有记录则复用其编号。
  Future<String> ensureStatusRowOnce({
    required String contractor,
    required String formName,
    required String cycle,
    required DateTime start,
    required DateTime end,
    bool knownMissing = false,
  }) {
    final key = statusRowKey(contractor, formName, cycle, start, end);
    final ongoing = _statusRowEnsureFutures[key];
    if (ongoing != null) return ongoing;
    final future = ensureStatusRow(
      contractor: contractor,
      formName: formName,
      cycle: cycle,
      start: start,
      end: end,
      knownMissing: knownMissing,
    );
    _statusRowEnsureFutures[key] = future;
    // 失败时移除缓存，允许下次重试；成功时保留（编号已确定，后续直接复用）。
    future.onError((_, __) {
      _statusRowEnsureFutures.remove(key);
      return '';
    });
    return future;
  }

  /// 打开计划页时后台批量同步：把全年计划里「状态表无记录」的行全部建行并分配编号。
  ///
  /// - 「是否已存在」只看 巡检单名称 + 周期 + 开始时间 + 结束时间 四个字段是否一致
  ///   （承包商由查询范围限定），用 [statusList] 全量数据本地匹配；
  ///   **绝不用巡检编号判断**，编号为空但四字段一致也算已存在，直接跳过。
  /// - 命中已有记录时若带编号则回填到 row（仅用于展示/录入，不参与存在性判断）；
  /// - 未命中才建行，走 ensureStatusRowOnce（带去重，避免与录入页并发重复建行）；
  /// - 逐行回调 [onRowReady] 让 UI 增量更新编号（不阻塞）；
  /// - 返回更新后的 rows（带上已确定的 xjNum）。
  Future<List<PlanRow>> syncYearPlanStatus({
    required String contractor,
    required List<PlanRow> rows,
    required List<XjStatus> statusList,
    required Future<void> Function(PlanRow row) onRowReady,
    void Function(int total, int skipped, int created)? onStat,
  }) async {
    final out = List<PlanRow>.from(rows);
    var skipped = 0;
    var created = 0;
    for (var i = 0; i < out.length; i++) {
      final row = out[i];
      // 是否已存在：只用 名称 + 周期 + 起止 四字段匹配状态表。
      // 编号不参与判断——即使编号为空，只要四字段一致就算已存在，跳过建行。
      final hit = matchStatus(
        statusList,
        contractor: contractor,
        formName: row.formName,
        cycle: row.cycle,
        start: row.range.start,
        end: row.range.end,
      );
      if (hit != null) {
        skipped++;
        // 状态表已有记录：跳过建行。若命中记录带编号而 row 尚无，回填供展示/录入。
        if (hit.xjNum.isNotEmpty && row.xjNum.isEmpty) {
          final updated = row.copyWith(
            xjNum: hit.xjNum,
            statusInstId: hit.formInstId,
          );
          out[i] = updated;
          await onRowReady(updated);
        }
        continue;
      }
      // 四字段在状态表里确实没有 → 建行。
      try {
        final num = await ensureStatusRowOnce(
          contractor: contractor,
          formName: row.formName,
          cycle: row.cycle,
          start: row.range.start,
          end: row.range.end,
          knownMissing: false,
        );
        if (num.isEmpty) {
          skipped++; // 兜底命中了已有记录，不写空编号
          continue;
        }
        created++;
        final updated = row.copyWith(xjNum: num);
        out[i] = updated;
        await onRowReady(updated);
      } catch (e) {
        debugPrint('[YidaApi] 后台同步状态表行失败'
            '（${row.formName} ${row.range.display}）：$e');
      }
    }
    onStat?.call(rows.length, skipped, created);
    return out;
  }

  /// 离线补建状态表：复用离线时本地生成的编号。
  Future<void> ensureStatusRowWithNum({
    required String contractor,
    required String formName,
    required String cycle,
    required DateTime start,
    required DateTime end,
    required String fixedNum,
  }) async {
    await ensureStatusRow(
      contractor: contractor,
      formName: formName,
      cycle: cycle,
      start: start,
      end: end,
      fixedNum: fixedNum,
    );
  }

  /// 依次取第一个非空字符串值。
  static String? _firstString(Map<String, dynamic> fd, List<String> keys) {
    for (final k in keys) {
      final s = yidaText(fd[k]);
      if (s.isNotEmpty) return s;
    }
    return null;
  }

  /// 在已拉取的状态表记录中匹配一条计划：
  /// 承包商 + 巡检单名称 + 周期 + 开始日期 + 结束日期 全等。
  /// 返回匹配记录本身（可拿 xjNum / formInstId）；没有记录返回 null。
  /// ⚠️ 状态表存的是日期级时间戳（首日 00:00 / 末日 00:00），
  /// 而 generateTimeRange 的 end 是 23:59:59，所以统一按 yyyy-MM-dd 比对。
  static XjStatus? matchStatus(
    List<XjStatus> statusList, {
    required String contractor,
    required String formName,
    required String cycle,
    required DateTime start,
    required DateTime end,
  }) {
    final s = _ymd(start);
    final e = _ymd(end);
    final c = PlanCalendar.normalizeCycle(cycle);
    final cf = PlanCalendar.normalizeFormName(formName);
    // 精确匹配优先；没有精确命中时再用「剥掉末尾周期后缀」的宽松匹配兜底。
    // 状态表里同一个巡检单，有的周被录成「…【三电站通用】」，
    // 有的周被录成「…【三电站通用】【周】」，全等比对会漏掉后者。
    XjStatus? loose;
    for (final st in statusList) {
      if (st.contractor.trim() != contractor.trim()) continue;
      final sf = st.formName.trim();
      final exact = sf == formName.trim();
      if (!exact && PlanCalendar.normalizeFormName(sf) != cf) continue;
      if (PlanCalendar.normalizeCycle(st.cycle) != c) continue;
      if (st.startTs == 0 || st.endTs == 0) continue;
      if (_ymd(DateTime.fromMillisecondsSinceEpoch(st.startTs)) != s) continue;
      if (_ymd(DateTime.fromMillisecondsSinceEpoch(st.endTs)) != e) continue;
      if (exact) return st;
      loose ??= st;
    }
    return loose;
  }

  /// 只要状态值时的快捷方法。
  static String? matchStatusValue(
    List<XjStatus> statusList, {
    required String contractor,
    required String formName,
    required String cycle,
    required DateTime start,
    required DateTime end,
  }) =>
      matchStatus(
        statusList,
        contractor: contractor,
        formName: formName,
        cycle: cycle,
        start: start,
        end: end,
      )?.status;

  static String _ymd(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  /// 拆分完整表单名：KDC核心机房周巡检表【三电站通用】【周】
  /// → baseName= KDC核心机房周巡检表，powerStation= 三电站通用，cycleSuffix= 周
  static ({String baseName, String powerStation, String cycleSuffix}) splitFormName(
      String full) {
    final parts = full.split('【');
    String bracket(int i) =>
        parts.length > i + 1 ? parts[i + 1].split('】').first : '';
    return (
      baseName: parts.first,
      powerStation: bracket(0),
      cycleSuffix: bracket(1),
    );
  }

  /// 查询原始表（点检标准定义）总数。
  /// 仅作诊断用；分页拉取已改用带满页兜底的 _fetchAllRows。
  Future<int> rawCount({required String baseName, required String station}) async {
    final json = await _get('searchFormDataIds.json', {
      'formUuid': AppConfig.rawFormUuid,
      'searchFieldJson': jsonEncode({
        'textField_14hpgba': baseName,
        'textField_wvarbz4': station,
      }),
    });
    final content = json['content'];
    return (content is Map ? (content['totalCount'] ?? 0) : 0) as int;
  }

  /// 分页拉取原始表点检项（对应 JS 的 getxjdata 全量循环）。
  /// 改用 _fetchAllRows：count 接口返回偏小时，只要本页满页就继续拉下一页。
  Future<List<XjItem>> fetchRawItems({
    required String baseName,
    required String station,
  }) async {
    final rows = await _fetchAllRows(AppConfig.rawFormUuid, {
      'textField_14hpgba': baseName,
      'textField_wvarbz4': station,
    });
    final out = rows.map(_toXjItem).toList(growable: false);
    debugPrint('[YidaApi] 原始表点检项 ${out.length} 条（baseName=$baseName, station=$station）');
    return out;
  }

  /// 查询临时表（已录入巡检条目）总数。
  /// 仅作诊断用；分页拉取已改用带满页兜底的 _fetchAllRows。
  Future<int> tempCount({
    required String fullFormName,
    required String contractor,
    required int startTs,
    required int endTs,
    required String xjNum,
  }) async {
    final json = await _get('searchFormDataIds.json', {
      'formUuid': AppConfig.tempFormUuid,
      'searchFieldJson': jsonEncode({
        'selectField_msps6l9b': fullFormName,
        'radioField_msps6l9c': contractor,
        'textField_mswhs52v': startTs,
        'textField_mswhs52w': endTs,
        'textField_msps6l9f': xjNum,
      }),
    });
    final content = json['content'];
    return (content is Map ? (content['totalCount'] ?? 0) : 0) as int;
  }

  /// 分页拉取临时表条目（对应 JS 的 getzcxjdata 全量循环）。
  ///
  /// 关键点（对齐 JS 注释「查询巡检编号和没有巡检编号的数据」）：
  /// 临时表里已完成的数据不一定都写了巡检编号，只按 xjNum 精确过滤会漏掉这些记录。
  /// 因此这里先按「表单名 + 承包商 + 周期」全量拉取，再在本地按
  /// 「编号为空 或 编号等于当前编号」过滤，保证已点检项不丢失。
  Future<List<XjItem>> fetchTempItems({
    required String fullFormName,
    required String contractor,
    required int startTs,
    required int endTs,
    required String xjNum,
    /// 表单名候选：临时表里可能存「不带周期后缀」或「带【月】/【周】后缀」两种，
    /// 都查一遍再合并，避免只查其中一种导致 0 条。
    List<String> formNameVariants = const [],
  }) async {
    final names = <String>{fullFormName, ...formNameVariants}.toList();
    final seen = <String>{};
    final out = <XjItem>[];
    var skippedByNum = 0;
    var totalRows = 0;

    for (final name in names) {
      // ⚠️ 必须与宜搭浏览器请求完全一致：5 个条件都放进 searchFieldJson，
      // 尤其 textField_msps6l9f（巡检编号）是临时表的主查询条件，
      // 省略它会导致接口返回空/错误数据。
      final searchFields = <String, dynamic>{
        'selectField_msps6l9b': name,
        'radioField_msps6l9c': contractor,
        'textField_mswhs52v': startTs,
        'textField_mswhs52w': endTs,
      };
      if (xjNum.isNotEmpty) {
        searchFields['textField_msps6l9f'] = xjNum;
      }
      debugPrint('[YidaApi] 临时表查询字段数=${searchFields.length}');

      final rows = await _fetchAllRows(AppConfig.tempFormUuid, searchFields);
      totalRows += rows.length;

      for (final row in rows) {
        final item = _toXjItem(row);
        final rowNum = yidaText(item.data['textField_msps6l9f']);
        // 编号为空 → 视为属于当前巡检单；有编号则必须与当前编号一致。
        if (rowNum.isNotEmpty && xjNum.isNotEmpty && rowNum != xjNum) {
          skippedByNum++;
          continue;
        }
        final id = (row['formInstId'] ?? '').toString();
        if (id.isNotEmpty && !seen.add(id)) continue;
        out.add(XjItem(
          data: item.data,
          formInstId: id,
          seqText: item.seqText,
          fromTemp: true,
        ));
      }
    }
    final finishedInTemp = out.where((it) => it.completed).length;
    debugPrint('[YidaApi] 临时表拉取 $totalRows 条（${names.length} 个表单名候选），'
        '去重后 ${out.length} 条'
        '（跳过其他编号 $skippedByNum 条，xjNum=$xjNum）'
        '，radioField_mspsk6g5 有值(已完成) $finishedInTemp 条');

    // 逐条打印临时表巡检单数据（保留原始值，便于看 mspsk6g5 的真实类型/内容）。
    for (var i = 0; i < out.length; i++) {
      final it = out[i];
      final d = it.data;
      debugPrint(
        '[临时表#$i] id=${it.formInstId}'
        ' | 编号=${yidaText(d['textField_msps6l9f'])}'
        ' | 表单名=${yidaText(d['selectField_msps6l9b'])}'
        ' | 位置=${it.location}'
        ' | mspsk6g5=${d['radioField_mspsk6g5']}'
        ' | 结果=${d['radioField_msvihlap']}'
        ' | 人=${it.person}'
        ' | 工号=${it.personNo}'
        ' | 时间=${it.inspectTime}'
        ' | completed=${it.completed}',
      );
    }
    return out;
  }

  /// 合并原始表 + 临时表：对齐宜搭 new_xjdata_logic 的 merge_reallist 语义。
  ///
  /// 规则：
  /// 1. 原始表（点检标准定义）的每一条都保留，不再用 6 字段组合键去重——
  ///    不同巡检点可能功能位置/标准相同，旧去重会把它们错误合并，导致条目变少；
  /// 2. 临时表中「已完成」或「有录入痕迹」的条目：
  ///    - 匹配到原始表条目 → 用临时表条目替换（带点检结果/人/工号/时间）；
  ///    - 原始表没有对应条目 → 也追加进结果，避免记录丢失；
  /// 3. 临时表中既未完成、也无任何录入痕迹的空条目不覆盖原始表。
  ///
  /// ⚠️ 判定用 `completed || hasInputTrace`：completed 依赖 radioField_mspsk6g5
  /// 或结果/人/时间，字段类型差异时可能误判为未完成，导致临时表记录被当成
  /// 原始表定义丢弃、丢失 fromTemp 与 formInstId，进而使重置按钮消失。
  /// 用 hasInputTrace 兜底（测量值/备注/工号等任一非空即录入过），确保
  /// 已录入的记录始终以临时表身份进入合并结果。
  List<XjItem> mergeItems(List<XjItem> raw, List<XjItem> temp) {
    String keyOf(XjItem it) => duplicateKey(it);

    // 临时表里「已完成 or 有录入痕迹」的条目按匹配键分组；同一键保留信息最全的一条。
    final doneTemp = <String, XjItem>{};
    for (final it in temp) {
      if (!it.completed && !it.hasInputTrace) continue;
      final k = keyOf(it);
      final prev = doneTemp[k];
      if (prev == null || _richness(it) > _richness(prev)) {
        doneTemp[k] = it;
      }
    }

    final matched = <String>{};
    final out = <XjItem>[];
    final seenRawIds = <String>{};
    for (final it in raw) {
      // 只按记录 ID 去重（同一行重复拉取），不再按字段组合去重。
      if (it.formInstId.isNotEmpty && !seenRawIds.add(it.formInstId)) continue;
      final k = keyOf(it);
      final hit = doneTemp[k];
      if (hit != null) matched.add(k);
      out.add(hit ?? it);
    }

    // 临时表已完成、但原始表没有对应标准定义的条目，也要展示出来。
    for (final entry in doneTemp.entries) {
      if (!matched.contains(entry.key)) out.add(entry.value);
    }

    // 录入页展示顺序：按「功能位置」排序，不再按原始序号。
    // 必须在调用方填充 controller 之前定好顺序（controller 用全局索引与 item 绑定）。
    YidaApi.sortItemsByLocation(out);

    final doneCount = out.where((it) => it.completed).length;
    debugPrint('[YidaApi] 合并结果 ${out.length} 条（原始 ${raw.length} + '
        '临时 ${temp.length}，已完成 $doneCount，未完成 ${out.length - doneCount}）');

    // 逐条打印合并后的点检项（含完成判定，便于核对统计）。
    // 注意：原始表行也有 formInstId，不能据此判断来源；
    // 用是否存在临时表专属字段（结果/点检人/时间/mspsk6g5）来标记。
    for (var i = 0; i < out.length; i++) {
      final it = out[i];
      final fromTemp = it.isInspected ||
          yidaText(it.data['radioField_mspsk6g5']).isNotEmpty;
      debugPrint(
        '[合并#$i] 位置=${it.location}'
        ' | 来源=${fromTemp ? '临时表' : '原始表'}'
        ' | mspsk6g5=${it.data['radioField_mspsk6g5']}'
        ' | completed=${it.completed}'
        ' | 结果=${it.result}',
      );
    }
    return out;
  }

  /// 录入页展示排序：按「功能位置」(textField_2p3w11z) 升序排列，不再按序号。
  ///
  /// - 主排序键 = it.location（功能位置）；中文按 Unicode 码点升序。
  /// - 功能位置为空的条目排到末尾，不打断有位置的条目。
  /// - 功能位置相同的条目保持合并前的相对顺序（稳定排序，序号仅作次要次序，
  ///   不作为主排序依据），避免同位置条目乱跳。
  static void sortItemsByLocation(List<XjItem> items) {
    final indexed = items.asMap().entries.toList();
    indexed.sort((a, b) {
      final la = a.value.location.trim();
      final lb = b.value.location.trim();
      if (la.isEmpty && lb.isEmpty) return a.key.compareTo(b.key);
      if (la.isEmpty) return 1;
      if (lb.isEmpty) return -1;
      final c = la.compareTo(lb);
      return c != 0 ? c : a.key.compareTo(b.key);
    });
    for (var i = 0; i < indexed.length; i++) {
      items[i] = indexed[i].value;
    }
  }

  /// 完成条目信息丰富度：结果/值/备注/点检人/工号/时间/完成标志非空字符越多越完整。
  static int _richness(XjItem it) => [
        it.result, it.value, it.remark, it.person, it.personNo, it.inspectTime,
        yidaText(it.data['radioField_mspsk6g5']),
      ].fold<int>(0, (sum, s) => sum + s.length);

  XjItem _toXjItem(Map<String, dynamic> row) {
    final fd = (row['formData'] is Map)
        ? Map<String, dynamic>.from(row['formData'] as Map)
        : <String, dynamic>{};
    final line = StringBuffer('序号:');
    void add(String label, String field) {
      final v = (fd[field] ?? '').toString();
      if (v.isNotEmpty) line.writeln('\n$label:$v');
    }

    add('电站', 'textField_wvarbz4');
    add('系统', 'textField_zaan3gp');
    add('机组', 'textField_8rdpgw0');
    add('厂房', 'textField_d4e0mes');
    add('功能位置', 'textField_2p3w11z');
    add('位置描述', 'textField_zeilek8');
    add('标准参考值', 'textField_83qomil');
    add('点检方式', 'textField_u9y4z3n');
    add('防造假旋转门', 'textField_tasvv4i');

    return XjItem(
      data: fd,
      formInstId: (row['formInstId'] ?? '').toString(),
      seqText: line.toString(),
    );
  }

  /// 新增一条巡检条目到临时表（对应 adddatatozctable / saveFormData）。
  Future<String> saveTempItem(Map<String, dynamic> formData) async {
    final json = await _post('saveFormData.json', {
      'formUuid': AppConfig.tempFormUuid,
      'appType': AppConfig.appType,
      'formDataJson': jsonEncode(formData),
    });
    final content = json['content'];
    return yidaText(content); // 归一化：null/[] → ''，正常 formInstId 原样返回
  }

  /// 更新一条临时表记录（对应 updatedatatozctable / updateFormData）。
  /// ⚠️ 参数名是 updateFormDataJson，不是 saveFormData 用的 formDataJson。
  /// 抓包成功请求：_csrf_token + formInstId + updateFormDataJson。
  Future<void> updateTempItem(
    String formInstId,
    Map<String, dynamic> formData,
  ) async {
    await _post('updateFormData.json', {
      'formInstId': formInstId,
      'updateFormDataJson': jsonEncode(formData),
    });
  }

  /// 删除一条表单实例（宜搭跨应用数据源 API `/v1/form/deleteFormData.json`）。
  /// 用于多人同时录入产生重复临时表记录时的手动清理；
  /// 走 _post 通道，自动带 Cookie / _csrf_token 并复用登录失效检测。
  Future<void> deleteFormData(String formInstId) async {
    // 🔴 只删临时表录入记录。原始表是点检标准定义（所有承包商/周期共用），
    // 绝不提供删除入口，故这里固定用 tempFormUuid，不接受外部传入 formUuid。
    await _post('deleteFormData.json', {
      'formInstId': formInstId,
      'formUuid': AppConfig.tempFormUuid,
    });
  }

  /// 对齐 main.js onChange_suntable 的 getzcxjdatacount：
  /// 按 7 字段在临时表匹配，命中返回第一条 formInstId，否则 null。
  /// ⚠️ 巡检编号用的是「巡检任务例行编号」textField_msps6l9f（= 状态表 textField_mt3xua9w）。
  Future<String?> findTempInstId(Map<String, dynamic> matchFields) async {
    final json = await _get('searchFormDataIds.json', {
      'formUuid': AppConfig.tempFormUuid,
      'searchFieldJson': jsonEncode(matchFields),
    });
    final content = json['content'];
    if (content is! Map) return null;
    final data = content['data'];
    if (data is! List || data.isEmpty) return null;
    final first = data.first;
    // 多数返回 FINST-xxx 字符串；个别版本返回 {formInstId: ...} Map。
    final id = first is Map
        ? (first['formInstId'] ?? first['id'] ?? '').toString()
        : (first?.toString() ?? '');
    return id.isEmpty ? null : id;
  }

  /// 对齐 main.js onChange_suntable 的完整写入语义：
  /// 1) 7 字段匹配临时表（单名/电站/功能位置/承包商/起止/巡检编号）；
  /// 2) 命中 → updateFormData，只写结果/值/备注/点检人/工号/时间 6 字段；
  /// 3) 未命中 → saveFormData，写整行（含 14 个点检字段 + 6 字段）。
  ///
  /// 返回 'update' / 'insert'，供 UI 提示。所有写入都走这里，保证幂等：
  /// 反复点同一行只会 update，不会重复新增。
  /// 返回写入的临时表记录 formInstId，供调用方就地回写到本地条目，
  /// 这样录入后当前页面即可显示重置按钮（无需退出重进）。
  Future<String> syncTempItem({
    required Map<String, dynamic> rowData,
    required String contractor,
    required String fullFormName,
    required String cycle,
    required String taskNo,
    required int startTs,
    required int endTs,
    required String station,
    required String result,
    required String value,
    required String remark,
    required String userName,
    required String userNo,
  }) async {
    final match = <String, dynamic>{
      // 巡检单名称（不含【电站】【周期】后缀，取原始表行的值）
      'textField_14hpgba': yidaText(rowData['textField_14hpgba']),
      // 电站
      'textField_wvarbz4': yidaText(rowData['textField_wvarbz4']),
      // 功能位置
      'textField_2p3w11z': yidaText(rowData['textField_2p3w11z']),
      // 承包商
      'radioField_msps6l9c': contractor,
      // 巡检日期周期
      'textField_mswhs52v': startTs,
      'textField_mswhs52w': endTs,
      // 巡检任务例行编号
      'textField_msps6l9f': taskNo,
    };
    debugPrint('[YidaApi] 临时表匹配字段数=${match.length}');
    final instId = await findTempInstId(match);

    // 对齐 JS 1584~1590 / 1638~1640：无论改的是结果/值/备注，都写这 6 字段。
    final nowText = PlanCalendar.format(DateTime.now());
    final writeFields = <String, dynamic>{
      'radioField_msvihlap': result,
      'textField_msvihlaq': value,
      'textField_msvihlar': remark,
      'textField_mtjf0rx4': userName,
      'textField_mwkhh7p2': userNo,
      'textField_mtjgbumb': nowText,
    };

    if (instId != null) {
      await updateTempItem(instId, writeFields);
      debugPrint('[YidaApi] 临时表命中 $instId → 修改（6 字段）');
      return instId;
    }

    // 未命中 → 新增整行，字段清单照抄 JS 1598~1641。
    final full = <String, dynamic>{
      'cascadeDateField_mspsk6g2': [startTs, endTs],
      'textField_mswhs52v': startTs,
      'textField_mswhs52w': endTs,
      'textField_msps6l9f': taskNo,
      'selectField_msps6l9b': fullFormName,
      'radioField_msps6l9c': contractor,
      'radioField_msps6l9e': cycle,
      'textField_wvarbz4': station,
      'textField_14hpgba': yidaText(rowData['textField_14hpgba']),
      'textField_2p3w11z': yidaText(rowData['textField_2p3w11z']),
      ...writeFields,
    };
    // JS 从 rowData 原样带过去的 14 个点检字段。
    const pointFields = [
      'textField_8rdpgw0',
      'textField_83qomil',
      'textField_axcvbhn',
      'textField_c81dnar',
      'textField_d4e0mes',
      'textField_e51tqf1',
      'textField_hj2eqa9',
      'textField_ib6e21i',
      'textField_lmcvygm',
      'textField_mgt7h26',
      'textField_tasvv4i',
      'textField_u9y4z3n',
      'textField_zaan3gp',
      'textField_zeilek8',
    ];
    for (final k in pointFields) {
      full[k] = rowData[k] ?? '';
    }
    final newId = await saveTempItem(full);
    debugPrint('[YidaApi] 临时表未命中 → 新增整行（${full.length} 字段）id=$newId');
    return newId;
  }

  /// 从离线队列 job 还原参数并补传临时表。
  /// job 由 InspectionPage 在录入时写入，字段与 syncTempItem 参数一一对应。
  Future<String> syncTempItemFromJob(Map<String, dynamic> job) async {
    final rowData = (job['rowData'] is Map)
        ? Map<String, dynamic>.from(job['rowData'] as Map)
        : <String, dynamic>{};
    return syncTempItem(
      rowData: rowData,
      contractor: (job['contractor'] ?? '').toString(),
      fullFormName: (job['fullFormName'] ?? '').toString(),
      cycle: (job['cycle'] ?? '').toString(),
      taskNo: (job['taskNo'] ?? '').toString(),
      startTs: (job['startTs'] as num?)?.toInt() ?? 0,
      endTs: (job['endTs'] as num?)?.toInt() ?? 0,
      station: (job['station'] ?? '').toString(),
      result: (job['result'] ?? '').toString(),
      value: (job['value'] ?? '').toString(),
      remark: (job['remark'] ?? '').toString(),
      userName: (job['userName'] ?? '').toString(),
      userNo: (job['userNo'] ?? '').toString(),
    );
  }

  // ===== 人员选择 / 发起审批（2026-12-10 抓包确认）=====

  /// 通用 GET：用于不在 formApiBase 下的接口（query/userservice 等）。
  /// 这些接口在根路径，**不能**复用 _get（它会拼 /dingtalk/web/APP_/v1/form）。
  Future<Map<String, dynamic>> _getAbs(
      String url, Map<String, String> params) async {
    final u = Uri.parse(url);
    final uri = u.replace(queryParameters: {
      '_csrf_token': _csrfToken,
      ...params,
    });
    final resp = await http.get(uri, headers: _headers);
    _checkAuthResponse(resp, u.pathSegments.last);
    return _parse(resp.body, u.pathSegments.last);
  }

  /// 通用 POST：query 带 _api/_mock/_stamp（对齐抓包），body 自动补 _csrf_token。
  Future<Map<String, dynamic>> _postAbs(
      String url, Map<String, String> params) async {
    final u = Uri.parse(url);
    final uri = u.replace(queryParameters: {
      '_api': 'nattyFetch',
      '_mock': 'false',
      '_stamp': '${DateTime.now().millisecondsSinceEpoch}',
    });
    final resp = await http.post(uri, headers: _headers, body: {
      '_csrf_token': _csrfToken,
      ...params,
    });
    _checkAuthResponse(resp, u.pathSegments.last);
    return _parse(resp.body, u.pathSegments.last);
  }

  /// 生成 24 位十六进制 id（对齐抓包 ossRequestId 的 ObjectId 格式：
  /// 前 8 位秒级时间戳 + 16 位随机数，如 6B1B8A69D6C2B53933D77A30）。
  static String _newObjectId() {
    final ts = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    // 安全随机：objectName / ossRequestId 会进附件路径，用可预测的 Random()
    // 会让附件路径可枚举，改用密码学安全的 Random.secure()。
    final rnd = Random.secure();
    final buf = StringBuffer(ts.toRadixString(16).padLeft(8, '0'));
    for (var i = 0; i < 8; i++) {
      buf.write(rnd.nextInt(256).toRadixString(16).padLeft(2, '0'));
    }
    return buf.toString().toUpperCase();
  }

  /// 上传异常图片到宜搭 OSS（抓包实证 2026-12-11 的 4 步链路）：
  ///  1) GET  query/fileControl/canUpload.json         → canUpload == 'y'
  ///  2) GET  /ossSign?fileName&fileSize&contentType&objectName
  ///        → host/accessid/policy/signature/objectName/downloadUrl/previewUrl
  ///  3) POST host（multipart: OSSAccessKeyId/policy/signature/key/
  ///        Content-Disposition/file）→ 204
  ///  4) POST query/attach/uploadCallBack.json（登记附件）
  /// 返回可直接填入 imageField_mspsk6g7 的 UploadedImage。
  Future<UploadedImage> uploadImage(XFile file) async {
    final bytes = await file.readAsBytes();
    if (bytes.isEmpty) throw YidaException('图片文件为空');
    final name = file.name.isNotEmpty ? file.name : 'image.png';
    final size = bytes.length;

    // MIME：优先 XFile.mimeType，缺失时按扩展名兜底。
    var mime = file.mimeType ?? '';
    if (mime.isEmpty || mime == 'application/octet-stream') {
      final ext = name.contains('.') ? name.split('.').last.toLowerCase() : 'png';
      mime = ext == 'jpg' ? 'image/jpeg' : 'image/$ext';
    }

    // ① 是否允许上传（对齐抓包：带 _api/_mock/_stamp）。
    final can = await _getAbs(
      '${AppConfig.uploadApiBase}/fileControl/canUpload.json',
      {
        '_api': 'nattyFetch',
        '_mock': 'false',
        '_stamp': '${DateTime.now().millisecondsSinceEpoch}',
      },
    );
    final canUpload = (can['content'] is Map)
        ? (can['content']['canUpload'] ?? '').toString()
        : '';
    if (canUpload.isNotEmpty && canUpload != 'y') {
      throw YidaException('宜搭不允许上传图片（canUpload=$canUpload）');
    }

    // ② 取 OSS 签名。初始 objectName 用 appType/yyyy/MM-dd/uuid.ext；
    //    服务端会返回真正的 objectName（上传 key 与 fileUuid 都用返回值）。
    final now = DateTime.now();
    final monthDay = '${now.month.toString().padLeft(2, '0')}-'
        '${now.day.toString().padLeft(2, '0')}';
    final ext = name.contains('.') ? name.split('.').last.toLowerCase() : 'png';
    final initObjectName =
        '${AppConfig.appType}/${now.year}/$monthDay/${_newObjectId()}.$ext';
    final signResp = await _getAbs(
      AppConfig.ossSignUrl,
      {
        // 关键：ossSign 在根路径，必须带 appType 指明组织，否则报「未在组织内」。
        'appType': AppConfig.appType,
        '_api': 'nattyFetch',
        '_mock': 'false',
        '_stamp': '${DateTime.now().millisecondsSinceEpoch}',
        'fileName': name,
        'fileSize': '$size',
        'contentType': mime,
        'isOpen': 'n',
        'newContext': 'y',
        'objectName': initObjectName,
        'procInstId': '',
        'businessType': '',
        'accelerate': 'y',
      },
    );
    final sign = signResp['content'];
    if (sign is! Map) throw YidaException('ossSign 未返回签名信息');
    final host = (sign['host'] ?? '').toString();
    final objectName = (sign['objectName'] ?? initObjectName).toString();
    final accessid = (sign['accessid'] ?? '').toString();
    final policy = (sign['policy'] ?? '').toString();
    final signature = (sign['signature'] ?? '').toString();
    final previewUrl = (sign['previewUrl'] ?? '').toString();
    final downloadUrl = (sign['downloadUrl'] ?? '').toString();
    if (host.isEmpty || policy.isEmpty || signature.isEmpty) {
      throw YidaException('ossSign 签名不完整，无法上传');
    }
    // ⚠️ 安全校验：上传地址由服务端 ossSign 返回，若不校验会把 policy/签名/图片
    // 直接发到任意地址（服务端可控上传目标）。这里强制 https + 阿里云 OSS 域名。
    final ossUri = Uri.tryParse(host);
    if (ossUri == null ||
        ossUri.scheme != 'https' ||
        ossUri.host.isEmpty ||
        !ossUri.host.endsWith('.aliyuncs.com')) {
      throw YidaException('ossSign 返回非预期上传地址，已拒绝上传');
    }

    debugPrint('[YidaApi] 上传图片 name=$name size=$size mime=$mime');

    // ③ OSS 直传：手动构造 multipart/form-data 字节，再用 http.post(body: bytes)。
    //    ⚠️ 不能用 http.MultipartRequest：它的 body 是 Stream、无 Content-Length，
    //    Dart 会自动加 Transfer-Encoding: chunked。OSS PostObject 不支持 chunked，
    //    会把 chunk size 行当作 multipart 内容 → MalformedPOSTRequest。
    //    浏览器 FormData 会算好 Content-Length，所以网页端能成功。
    final boundary = '----YidaUploadBoundary'
        '${DateTime.now().millisecondsSinceEpoch}'
        '${_newObjectId().substring(0, 8)}';
    final bodyBuilder = BytesBuilder(copy: false);

    void addField(String fieldName, String value) {
      bodyBuilder.add(utf8.encode(
        '--$boundary\r\n'
        'Content-Disposition: form-data; name="$fieldName"\r\n'
        '\r\n'
        '$value\r\n',
      ));
    }

    // 字段顺序对齐 OSS PostObject；policy 里含 Content-Disposition 的 eq 条件，
    // 值必须与 ossSign 时用 fileName 拼出的完全一致，否则会 AccessDenied。
    addField('key', objectName);
    addField('OSSAccessKeyId', accessid);
    addField('policy', policy);
    addField('signature', signature);
    addField('Content-Disposition', 'attachment; filename=$name');
    // file 必须是最后一个表单域。
    bodyBuilder.add(utf8.encode(
      '--$boundary\r\n'
      'Content-Disposition: form-data; name="file"; filename="$name"\r\n'
      'Content-Type: $mime\r\n'
      '\r\n',
    ));
    bodyBuilder.add(bytes);
    bodyBuilder.add(utf8.encode('\r\n--$boundary--\r\n'));

    final ossBytes = bodyBuilder.takeBytes();
    debugPrint('[YidaApi] OSS multipart body len=${ossBytes.length} '
        'boundary=$boundary');
    final ossResp = await http.post(
      Uri.parse(host),
      headers: <String, String>{
        'Content-Type': 'multipart/form-data; boundary=$boundary',
      },
      body: ossBytes,
    );
    // OSS 成功返回 204 No Content。
    if (ossResp.statusCode != 200 && ossResp.statusCode != 204) {
      throw YidaException(
          '图片上传到 OSS 失败（HTTP ${ossResp.statusCode}）：'
          '${ossResp.body.substring(0, ossResp.body.length.clamp(0, 200))}');
    }

    // ④ 回调登记附件（objectName / ossRequestId 用上面生成的值）。
    await _postAbs(
      '${AppConfig.uploadApiBase}/attach/uploadCallBack.json',
      {
        'appType': AppConfig.appType,
        'fileName': name,
        'fileSize': '$size',
        'objectName': objectName,
        'formUuid': AppConfig.processFormUuid,
        'procInstId': '',
        'ossRequestId': _newObjectId(),
        'businessType': 'inst',
      },
    );

    return UploadedImage(
      name: name,
      previewUrl: previewUrl,
      downloadUrl: downloadUrl,
      size: size,
      url: downloadUrl,
      fileUuid: objectName,
      localPath: file.path,
    );
  }

  /// 工号归一化：P258583 / 258583 → P258583；其它返回 null。
  static String? _normalizeWorkNo(String k) {
    final s = k.trim().toUpperCase();
    if (RegExp(r'^P\d{5,8}$').hasMatch(s)) return s;
    if (RegExp(r'^\d{5,8}$').hasMatch(s)) return 'P$s';
    return null;
  }

  /// 按姓名 / 拼音 / 工号搜索人员。
  /// 抓包：GET /query/userservice/searchUsersOrDepts.json?start=0&size=50&key=...
  /// 人员项 dept=false，部门项 dept=true 必须过滤掉。
  /// 工号额外用 getUserInfos 精确补查（搜索接口实测只覆盖姓名/拼音）。
  Future<List<YidaEmployee>> searchEmployees(String key) async {
    final k = key.trim();
    if (k.isEmpty) return <YidaEmployee>[];
    final merged = <String, YidaEmployee>{};

    final search = await _getAbs(
      '${AppConfig.userServiceApiBase}/searchUsersOrDepts.json',
      {
        'start': '0',
        'size': '${AppConfig.employeePageSize}',
        'key': k,
        'appType': AppConfig.appType,
      },
    );
    final content = search['content'];
    final values = content is Map ? (content['values'] as List? ?? const []) : const [];
    for (final v in values) {
      if (v is! Map) continue;
      if (v['dept'] == true) continue; // 部门不是人
      final e = YidaEmployee.fromSearch(v);
      if (e.id.isNotEmpty) merged[e.id] = e;
    }

    final workNo = _normalizeWorkNo(k);
    if (workNo != null) {
      try {
        for (final e in await getEmployeeInfos([workNo])) {
          merged.putIfAbsent(e.id, () => e);
        }
      } catch (err) {
        debugPrint('[YidaApi] 工号精确查询失败（忽略）: $err');
      }
    }
    return merged.values.toList();
  }

  /// 按工号批量取人员详情：POST /query/userservice/getUserInfos.json
  /// body: ids=["P258583"]、needFullDeptPath=y。
  Future<List<YidaEmployee>> getEmployeeInfos(List<String> ids) async {
    if (ids.isEmpty) return <YidaEmployee>[];
    final json = await _postAbs(
      '${AppConfig.userServiceApiBase}/getUserInfos.json',
      {
        'ids': jsonEncode(ids),
        'needFullDeptPath': 'y',
      },
    );
    final list = json['content'] as List? ?? const [];
    return list
        .whereType<Map>()
        .map((m) => YidaEmployee.fromInfo(m))
        .where((e) => e.id.isNotEmpty)
        .toList();
  }

  /// startInstance 的 formData 单元（抓包格式）。
  /// [text] 用于 SelectField/RadioField 等 value+text 双写组件；
  /// [extra] 用于 CascadeDateField 等需要字段级附加键（如 dateType）的组件。
  static Map<String, dynamic> _field(
          String comp, String fieldId, String label, dynamic value,
          {String? text, Map<String, dynamic>? extra}) =>
      {
        'componentName': comp,
        'fieldId': fieldId,
        'label': label,
        'fieldData': text == null
            ? {'value': value}
            : {'value': value, 'text': text},
        if (extra != null) ...extra,
      };

  /// RadioField 单元：抓包里带 value + text + options。
  static Map<String, dynamic> _radio(
          String fieldId, String label, String v) =>
      {
        'componentName': 'RadioField',
        'fieldId': fieldId,
        'label': label,
        'fieldData': {'value': v, 'text': v},
        'options': [
          {'text': v, 'value': v, 'syncLabelValue': true},
        ],
      };

  /// EmployeeField 提交值格式：抓包实证（选是 + 选人 + 提交成功）：
  /// [{"label":"张怡波","avatar":"//img.alicdn.com/...","key":"P253082"}]
  /// 即对象数组，key 为工号，label 为姓名，avatar 为头像 URL。
  static List<dynamic> employeeFieldValue(YidaEmployee? e) => e == null
      ? <dynamic>[]
      : <dynamic>[
          {'label': e.name, 'avatar': e.avatar, 'key': e.id},
        ];

  /// 把毫秒时间戳格式化为宜搭 CascadeDateField 要求的 'YYYY-MM-DD HH:mm:ss'。
  /// 原 main.js formatDate/generateTimeRange 返回的就是这种字符串对象
  /// （getValue()['start'] / ['end']），不是时间戳数组。
  static String _formatYidaDate(int ms) {
    final d = DateTime.fromMillisecondsSinceEpoch(ms);
    String two(int n) => n.toString().padLeft(2, '0');
    return '${d.year}-${two(d.month)}-${two(d.day)} '
        '${two(d.hour)}:${two(d.minute)}:${two(d.second)}';
  }

  /// 把点检条目转成审批表单点检表（tableField_mspsk6g3）的二维数组。
  /// 抓包实证每行是 5 个子字段的数组：点检内容 / 点检结果 / 值 / 备注 / 巡检状态。
  /// value 结构：[[{子字段},{子字段},...], [{...},...], ...]
  static List<dynamic> buildInspectionTable(
    List<XjItem> items, {
    required String operatorNo,
  }) {
    final rows = <dynamic>[];
    for (var i = 0; i < items.length; i++) {
      final it = items[i];
      // 点检内容：对齐网页 main.js「序号 = 下标 + 1」，seqText 开头是空的「序号:」，
      // 这里补上数字（seqText 本身是 rowKey，不可改动）。
      final content = it.seqText.replaceFirst('序号:', '序号:${i + 1}');
      // 点检人/工号/时间优先取条目自身录入值，工号缺省回退到当前登录人。
      final person = it.person;
      final personNo = it.personNo.isNotEmpty ? it.personNo : operatorNo;
      final time = it.inspectTime;
      final statusBuf = StringBuffer('点检人：$person 点检人工号：$personNo');
      if (time.isNotEmpty) statusBuf.write(' 点检时间：$time');

      // 点检结果：优先用主表 radioField_mspsk6g5 的值，回退到临时表结果字段。
      final rawResult = yidaText(it.data[AppConfig.cellResultField]);
      final result = rawResult.isNotEmpty
          ? rawResult
          : (it.result.isNotEmpty ? it.result : '正常');
      rows.add(<dynamic>[
        _field('TextareaField', AppConfig.cellContentField, '点检内容', content),
        _radio(AppConfig.cellResultField, '点检结果', result),
        _field('TextField', AppConfig.cellValueField, '值', it.value),
        _field('TextField', AppConfig.cellRemarkField, '备注', it.remark),
        _field('TextareaField', AppConfig.cellStatusField, '巡检状态',
            statusBuf.toString()),
      ]);
    }
    return rows;
  }

  /// 发起审批流程：POST /{appType}/query/instance/startInstance.json
  /// 成功返回 formInstId（流程实例 ID）。
  ///
  /// ⚠️ formData 必须对齐 evaluatePlus 返回的流程表单全字段结构（14 项），
  /// 缺字段或字段 value 类型错误（如日期传数组而非对象）都会被宜搭判「参数异常」。
  Future<String> startInspectionApproval(ApprovalRequest req) async {
    // CascadeDateField 实证结构：{'startDate': 毫秒, 'endDate': 毫秒}。
    // 来自成功提交的 startInstance 请求体（cascadeDateField_mspsk6g2）。
    final dateValue = <String, int>{
      'startDate': req.startTs,
      'endDate': req.endTs,
    };
    // 点检表：把录入的每条点检数据转成抓包格式的子表二维数组。
    final tableValue = buildInspectionTable(
      req.items,
      operatorNo: req.operatorNo,
    );
    debugPrint('[YidaApi] 点检表行数=${req.items.length}');
    final fields = <Map<String, dynamic>>[
      _field('TextField', AppConfig.flowTaskNoField, '巡检任务例行编号',
          req.taskNo),
      _radio(AppConfig.flowContractorField, '承包商选择', req.contractor),
      // SelectField 实证：value + text 双写（抓包成功样本）。
      _field('SelectField', AppConfig.flowFormNameField, '巡检单名称',
          req.formName, text: req.formName),
      _radio(AppConfig.flowCycleField, '周期', req.cycle),
      // CascadeDateField 实证：value={startDate,endDate} 毫秒 + 字段级 dateType。
      _field('CascadeDateField', AppConfig.flowDateField, '日期区间',
          dateValue, extra: {'dateType': 'yyyy-MM-dd'}),
      _field('TextField', AppConfig.flowStatField, '巡检完成情况',
          '未完成:${req.todoCount}，已完成:${req.doneCount}'),
      // evaluatePlus 里存在但业务用不到的只读字段，按空结构补齐避免参数校验失败。
      _field('TextField', 'textField_mspu8d6c', 'textField_mspu8d6c', ''),
      // 点检表：填充真实点检数据（每行 5 个子字段）。
      _field('TableField', AppConfig.tableFieldId, '点检表', tableValue),
      // 异常图片：value 是对象数组 [{name,previewUrl,downloadUrl,size,url,fileUuid}]。
      _field('ImageField', AppConfig.flowImageField, '异常图片上传',
          req.images.map((im) => im.toFormValue()).toList()),
      _field('TextareaField', AppConfig.flowSummaryField, '异常摘要',
          req.summary),
      // 必填项（schema validation: required）
      _radio(AppConfig.flowNeedMonitorField, '是否需要选择班长',
          req.needMonitor ? '是' : '否'),
      _field('EmployeeField', AppConfig.flowMonitorField, '班长选择',
          employeeFieldValue(req.monitor)),
      _field('EmployeeField', AppConfig.flowSupervisorField, '主管选择',
          employeeFieldValue(req.supervisor)),
      _field('TextField', AppConfig.flowOperatorField, '当前操作人工号',
          req.operatorNo),
    ];
    final formDataJson = jsonEncode(fields);
    // 绝不打印 formDataJson：里面是工号、点检内容、异常摘要等完整业务数据。
    debugPrint('[YidaApi] startInstance 字段数=${fields.length} '
        '点检行=${req.items.length} 图片=${req.images.length}');
    final json = await _postAbs(
      '${AppConfig.instanceApiBase}/startInstance.json',
      {
        'formUuid': AppConfig.processFormUuid,
        'appType': AppConfig.appType,
        'deptId': '',
        'orderNum': '',
        'processCode': AppConfig.processCode,
        'formData': formDataJson,
      },
    );
    final c = json['content'];
    final id = c is Map ? (c['formInstId'] ?? '').toString() : '';
    debugPrint('[YidaApi] 审批流程已发起: ${id.isNotEmpty} '
        'needMonitor=${req.needMonitor}');
    return id;
  }
}

/// 宜搭人员（选人组件结果）。
/// 搜索接口字段：id/name/dept/deptDesc/deptFullPath/depts/personalPhoto
/// 详情接口字段：businessWorkNo/emplId/workId/name/deptDesc/deptFullPath/deptId/avatar
class YidaEmployee {
  final String id; // 工号 P258583
  final String name;
  final String dept; // 部门简述（技术管理科）
  final String deptFullPath; // 部门全路径（zh_CN）
  final String deptId;
  final String avatar;

  const YidaEmployee({
    required this.id,
    required this.name,
    required this.dept,
    required this.deptFullPath,
    required this.deptId,
    required this.avatar,
  });

  factory YidaEmployee.fromSearch(Map v) {
    final fp = v['deptFullPath'];
    final full = fp is Map ? (fp['zh_CN'] ?? '').toString() : '';
    final depts = v['depts'];
    var deptId = '';
    if (depts is List && depts.isNotEmpty && depts.first is Map) {
      deptId = (depts.first['id'] ?? '').toString();
    }
    return YidaEmployee(
      id: (v['id'] ?? '').toString(),
      name: (v['name'] ?? '').toString(),
      dept: (v['deptDesc'] ?? '').toString(),
      deptFullPath: full.isEmpty ? (v['deptDesc'] ?? '').toString() : full,
      deptId: deptId,
      avatar: (v['personalPhoto'] ?? '').toString(),
    );
  }

  factory YidaEmployee.fromInfo(Map v) {
    final fp = v['deptFullPath'];
    final full = fp is Map ? (fp['zh_CN'] ?? '').toString() : '';
    return YidaEmployee(
      id: (v['businessWorkNo'] ?? v['emplId'] ?? v['workId'] ?? '')
          .toString(),
      name: (v['name'] ?? '').toString(),
      dept: (v['deptDesc'] ?? '').toString(),
      deptFullPath: full.isEmpty ? (v['deptDesc'] ?? '').toString() : full,
      deptId: (v['deptId'] ?? '').toString(),
      avatar: (v['avatar'] ?? '').toString(),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'dept': dept,
        'deptFullPath': deptFullPath,
        'deptId': deptId,
        'avatar': avatar,
      };

  factory YidaEmployee.fromJson(Map<String, dynamic> m) => YidaEmployee(
        id: (m['id'] ?? '').toString(),
        name: (m['name'] ?? '').toString(),
        dept: (m['dept'] ?? '').toString(),
        deptFullPath: (m['deptFullPath'] ?? '').toString(),
        deptId: (m['deptId'] ?? '').toString(),
        avatar: (m['avatar'] ?? '').toString(),
      );

  String get display => name.isNotEmpty ? '$name（$id）' : id;
}

/// 上传到宜搭 OSS 后的图片，用于填充审批表单 imageField_mspsk6g7。
/// 抓包实证（previewPublishedProcess 的 fieldData.value）：
/// {name, previewUrl, downloadUrl, size, url, fileUuid}
class UploadedImage {
  final String name;
  final String previewUrl;
  final String downloadUrl;
  final int size;
  final String url;
  final String fileUuid;

  /// 本地文件路径，仅用于缩略图显示（不提交给宜搭表单）。
  final String? localPath;

  const UploadedImage({
    required this.name,
    required this.previewUrl,
    required this.downloadUrl,
    required this.size,
    required this.url,
    required this.fileUuid,
    this.localPath,
  });

  /// 转成审批表单 ImageField 的 value 元素（键名严格对齐抓包）。
  Map<String, dynamic> toFormValue() => {
        'name': name,
        'previewUrl': previewUrl,
        'downloadUrl': downloadUrl,
        'size': size,
        'url': url,
        'fileUuid': fileUuid,
      };

  Map<String, dynamic> toJson() => toFormValue();

  factory UploadedImage.fromJson(Map<String, dynamic> m) => UploadedImage(
        name: (m['name'] ?? '').toString(),
        previewUrl: (m['previewUrl'] ?? '').toString(),
        downloadUrl: (m['downloadUrl'] ?? '').toString(),
        size: (m['size'] is int)
            ? m['size'] as int
            : int.tryParse((m['size'] ?? '0').toString()) ?? 0,
        url: (m['url'] ?? '').toString(),
        fileUuid: (m['fileUuid'] ?? '').toString(),
      );
}

/// 发起审批所需的巡检上下文。
class ApprovalRequest {
  final String taskNo;
  final String contractor;
  final String formName; // 三段式完整表单名
  final String cycle;
  final int startTs;
  final int endTs;
  final String summary;
  final int doneCount;
  final int todoCount;
  final String operatorNo; // 当前登录人工号（textField_mwkhaguu）
  final bool needMonitor; // 是否需要选择班长
  final YidaEmployee? monitor;
  final YidaEmployee? supervisor;
  /// 点检条目（用于填充审批表单的点检表 tableField_mspsk6g3）。
  final List<XjItem> items;
  /// 已上传的异常图片（填充审批表单 imageField_mspsk6g7）。
  final List<UploadedImage> images;

  const ApprovalRequest({
    required this.taskNo,
    required this.contractor,
    required this.formName,
    required this.cycle,
    required this.startTs,
    required this.endTs,
    required this.summary,
    required this.doneCount,
    required this.todoCount,
    required this.operatorNo,
    required this.needMonitor,
    this.monitor,
    this.supervisor,
    this.items = const <XjItem>[],
    this.images = const <UploadedImage>[],
  });

  ApprovalRequest copyWith({
    bool? needMonitor,
    YidaEmployee? monitor,
    YidaEmployee? supervisor,
    bool clearMonitor = false,
    bool clearSupervisor = false,
  }) =>
      ApprovalRequest(
        taskNo: taskNo,
        contractor: contractor,
        formName: formName,
        cycle: cycle,
        startTs: startTs,
        endTs: endTs,
        summary: summary,
        doneCount: doneCount,
        todoCount: todoCount,
        operatorNo: operatorNo,
        needMonitor: needMonitor ?? this.needMonitor,
        monitor: clearMonitor ? null : (monitor ?? this.monitor),
        supervisor: clearSupervisor ? null : (supervisor ?? this.supervisor),
        items: items,
        images: images,
      );
}

/// 一个巡检周期的时间区间（起止都按本地时间）。
class DateRange {
  final DateTime start;
  final DateTime end;

  const DateRange(this.start, this.end);

  /// main.js 的 formatDate：YYYY-MM-DD HH:mm:ss
  String get startText => PlanCalendar.format(start);
  String get endText => PlanCalendar.format(end);

  /// 列表里展示用的短日期：YYYY-MM-DD
  String get shortStart => PlanCalendar.ymd(start);
  String get shortEnd => PlanCalendar.ymd(end);

  String get display => '$shortStart ~ $shortEnd';
}

/// 年度巡检计划的一行：
/// 巡检单名称 + 巡检周期 + 巡检时间（开始-结束）+ 巡检状态。
class PlanRow {
  final String formName;
  final String cycle;
  final DateRange range;
  final String status; // 已完成 / 未完成（或状态表里的原值）
  final String xjNum; // 匹配到的状态表巡检编号；无记录为空
  final String statusInstId; // 匹配到的状态表记录 ID；无记录为空

  const PlanRow({
    required this.formName,
    required this.cycle,
    required this.range,
    required this.status,
    this.xjNum = '',
    this.statusInstId = '',
  });

  bool get isDone => status == '已完成';

  /// 是否落在当前周期内（用于高亮「本期」）。
  bool get isCurrent {
    final now = DateTime.now();
    return !now.isBefore(range.start) && !now.isAfter(range.end);
  }

  /// 巡检周期尚未开始（点在计划卡片上要提示「此巡检单还未开始」）。
  bool get isFuture => DateTime.now().isBefore(range.start);

  /// 巡检周期已结束。
  bool get isPast => DateTime.now().isAfter(range.end);

  /// 带上状态表返回的巡检编号，供录入页写入临时表。
  PlanRow copyWith({String? xjNum, String? statusInstId}) => PlanRow(
        formName: formName,
        cycle: cycle,
        range: range,
        status: status,
        xjNum: xjNum ?? this.xjNum,
        statusInstId: statusInstId ?? this.statusInstId,
      );
}

/// 巡检周期计算：把 main.js 的 generateTimeRange(type) 移植到 Dart，
/// 并扩展为「枚举某一整年的全部周期区间」。
///
/// main.js 原始语义（255~338 行）：
/// - 按需(当天)：当天 00:00:00 ~ 23:59:59
/// - 周：周一 00:00:00 ~ 周日 23:59:59
/// - 月：当月 1 号 00:00:00 ~ 当月最后一天 23:59:59
/// - 二个月：当月 1 号 00:00:00 ~ 下个月最后一天 23:59:59
/// - 季度：季度首月 1 号 ~ 季度末月最后一天
/// - 半年：1/1~6/30 或 7/1~12/31
/// - 年度：1/1 ~ 12/31
class PlanCalendar {
  PlanCalendar._();

  /// 把配置表 / 表单名里可能出现的别名归一到 generateTimeRange 的 case 值。
  static String normalizeCycle(String raw) {
    final s = raw.trim();
    if (s.isEmpty) return '';
    const aliases = {
      '按需': '按需(当天)',
      '当天': '按需(当天)',
      '日': '按需(当天)',
      '双月': '二个月',
      '两月': '二个月',
      '2个月': '二个月',
      '两月一次': '二个月',
      '季': '季度',
      '半年度': '半年',
      '年': '年度',
    };
    return aliases[s] ?? s;
  }

  /// 拼成状态表要求的三段式 `巡检单名称【电站】【周期】`。
  /// ⚠️ 周期用配置表原值（如「季」），不做 normalizeCycle（那会得到「季度」，
  /// 与用户确认的 `KNS数据季度巡检表【三电站通用】【季】` 不一致）。
  /// 已经带周期后缀的原样返回，避免重复追加。
  static String fullFormName(String formName, String cycle) {
    final s = formName.trim();
    final c = cycle.trim();
    if (s.isEmpty || c.isEmpty) return s;
    final open = s.lastIndexOf('【');
    if (open >= 0 && s.indexOf('】', open) == s.length - 1) {
      final inner = s.substring(open + 1, s.length - 1).trim();
      const cycleSet = {
        '周', '月', '季度', '季', '二个月', '半年', '年度', '年',
        '按需(当天)', '按需', '当天', '日',
      };
      if (cycleSet.contains(inner)) return s;
    }
    return '$s【$c】';
  }

  /// 归一化巡检单名称：剥掉末尾多出来的周期后缀【周】【月】等。
  /// 计划配置表存的是「KDC核心机房周巡检表【三电站通用】」（两段），
  /// 状态表有的周却存成「KDC核心机房周巡检表【三电站通用】【周】」（三段），
  /// 直接全等比对会漏配。这里只剥「末尾且内容是已知周期」的方括号，
  /// 电站名【三电站通用】不在周期别名里，不会被误删。
  static String normalizeFormName(String s) {
    var out = s.trim();
    const cycleSet = {
      '周', '月', '季度', '季', '二个月', '半年', '年度', '年', '按需(当天)', '按需', '当天', '日',
    };
    while (true) {
      final open = out.lastIndexOf('【');
      if (open < 0) break;
      final close = out.indexOf('】', open);
      if (close < 0 || close != out.length - 1) break;
      final inner = out.substring(open + 1, close).trim();
      if (!cycleSet.contains(inner)) break;
      out = out.substring(0, open).trim();
    }
    return out;
  }

  static String ymd(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  /// main.js 的 formatDate。
  static String format(DateTime d) =>
      '${ymd(d)} ${d.hour.toString().padLeft(2, '0')}:'
      '${d.minute.toString().padLeft(2, '0')}:'
      '${d.second.toString().padLeft(2, '0')}';

  /// 单个周期：给定 anchor 所在日期，算出它所属的周期区间（原样照抄 JS）。
  static DateRange rangeOf(String cycle, DateTime anchor) {
    final y = anchor.year;
    switch (normalizeCycle(cycle)) {
      case '按需(当天)':
        return DateRange(
          DateTime(y, anchor.month, anchor.day, 0, 0, 0),
          DateTime(y, anchor.month, anchor.day, 23, 59, 59),
        );

      case '周':
        // JS: getDay() 0=周日；Dart weekday 7=周日。
        final dayOfWeek = anchor.weekday == 7 ? 0 : anchor.weekday;
        final diffToMonday = dayOfWeek == 0 ? -6 : 1 - dayOfWeek;
        final monday = DateTime(y, anchor.month, anchor.day + diffToMonday);
        return DateRange(
          monday,
          DateTime(monday.year, monday.month, monday.day + 6, 23, 59, 59),
        );

      case '月':
        return _monthRange(y, anchor.month, 1);

      case '二个月':
        // JS: new Date(y, month+2, 0, 23,59,59) = 下个月最后一天
        return DateRange(
          DateTime(y, anchor.month, 1),
          DateTime(y, anchor.month + 2, 0, 23, 59, 59),
        );

      case '季度':
        final q = (anchor.month - 1) ~/ 3; // 0~3
        return _monthRange(y, q * 3 + 1, 3);

      case '半年':
        final h = anchor.month < 7 ? 0 : 1;
        return _monthRange(y, h * 6 + 1, 6);

      case '年度':
        return DateRange(
          DateTime(y, 1, 1),
          DateTime(y, 12, 31, 23, 59, 59),
        );

      default:
        // 未知周期：与 JS 的 throw 不同，这里退回「当天」一条，
        // 避免整张计划因为一条脏数据全空。
        debugPrint('未知巡检周期「$cycle」，按按需(当天)处理');
        return rangeOf('按需(当天)', anchor);
    }
  }

  /// 从 firstMonth 起连续 count 个月的区间，末日 23:59:59。
  static DateRange _monthRange(int year, int firstMonth, int count) =>
      DateRange(
        DateTime(year, firstMonth, 1),
        DateTime(year, firstMonth + count, 0, 23, 59, 59),
      );

  /// 枚举 year 这一整年里，该周期对应的全部区间。
  /// 按开始时间升序；按需只生成「今天」所在的一条。
  static List<DateRange> yearRanges(String cycle, int year) {
    final c = normalizeCycle(cycle);
    final now = DateTime.now();
    final out = <DateRange>[];

    switch (c) {
      case '年度':
        out.add(rangeOf('年度', DateTime(year, 1, 1)));
        break;

      case '半年':
        out.add(rangeOf('半年', DateTime(year, 1, 1)));
        out.add(rangeOf('半年', DateTime(year, 7, 1)));
        break;

      case '季度':
        for (var q = 0; q < 4; q++) {
          out.add(rangeOf('季度', DateTime(year, q * 3 + 1, 1)));
        }
        break;

      case '二个月':
        // 每两个月一段：1-2 月、3-4 月 … 11-12 月，共 6 段。
        for (var m = 1; m <= 12; m += 2) {
          out.add(rangeOf('二个月', DateTime(year, m, 1)));
        }
        break;

      case '月':
        for (var m = 1; m <= 12; m++) {
          out.add(rangeOf('月', DateTime(year, m, 1)));
        }
        break;

      case '周':
        // 从包含 1/1 的那一周开始，逐周推进，直到跨过 12/31。
        final firstWeek = rangeOf('周', DateTime(year, 1, 1));
        var cursor = firstWeek.start;
        final yearEnd = DateTime(year, 12, 31, 23, 59, 59);
        while (!cursor.isAfter(yearEnd)) {
          final r = rangeOf('周', cursor);
          out.add(r);
          cursor = r.end.add(const Duration(days: 1));
          if (out.length > 60) break; // 防御：最多 53 周
        }
        break;

      case '按需(当天)':
        if (now.year == year) out.add(rangeOf('按需(当天)', now));
        break;

      default:
        debugPrint('未知巡检周期「$cycle」，未生成计划');
    }
    out.sort((a, b) => a.start.compareTo(b.start));
    return out;
  }

  /// 生成当年巡检计划：配置表每条记录 × 该周期在当年的全部区间，
  /// 每条去状态表匹配状态；没有匹配记录 = 未完成。
  /// 状态表由调用方一次性按承包商拉全量后传入，避免逐行发请求。
  static List<PlanRow> buildYearPlan({
    required String contractor,
    required List<PlanConfig> configs,
    required List<XjStatus> statusList,
    int? year,
  }) {
    final y = year ?? DateTime.now().year;
    final rows = <PlanRow>[];
    for (final c in configs) {
      for (final r in yearRanges(c.cycle, y)) {
        final hit = YidaApi.matchStatus(
          statusList,
          contractor: contractor,
          formName: c.formName,
          cycle: c.cycle,
          start: r.start,
          end: r.end,
        );
        final v = hit?.status.trim() ?? '';
        rows.add(PlanRow(
          formName: c.formName,
          cycle: c.cycle,
          range: r,
          // 有数据看 textField_mt3s3un7，没数据就是未完成。
          status: v.isEmpty ? '未完成' : v,
          xjNum: hit?.xjNum ?? '',
          statusInstId: hit?.formInstId ?? '',
        ));
      }
    }
    rows.sort((a, b) {
      final byTime = a.range.start.compareTo(b.range.start);
      return byTime != 0 ? byTime : a.formName.compareTo(b.formName);
    });
    return rows;
  }
}
