import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'config.dart';

/// 巡检计划配置表的一条记录：某个承包商名下的「巡检单 + 周期」。
class PlanConfig {
  final String formName; // selectField_mswuggd8 巡检单名称
  final String cycle; // radioField_msps6l9e 巡检周期

  const PlanConfig({required this.formName, required this.cycle});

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
  final String formInstId; // 临时表记录 ID；原始表行为空
  final String seqText; // 多行拼接的序号/位置/标准描述

  XjItem({
    required this.data,
    required this.formInstId,
    required this.seqText,
  });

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

  bool get isValid => name.isNotEmpty || workNo.isNotEmpty;
}

/// 宜搭接口异常。
class YidaException implements Exception {
  final String message;
  YidaException(this.message);
  @override
  String toString() => message;
}

/// 宜搭 API 客户端：用 WebView 提取并保存的 Cookie 直接请求后端接口。
class YidaApi {
  YidaApi(this._prefs);

  final SharedPreferences _prefs;
  late final String _cookieHeader;
  late final String _csrfToken;

  /// 从本地 Cookie 初始化。缺少关键 Cookie 时抛异常（需重新登录）。
  void init() {
    final jar = <String, String>{};
    // 全量读取：登录时从 WebView 存下什么就发什么，不再按白名单挑。
    for (final key in _prefs.getKeys()) {
      if (!key.startsWith(AppConfig.cookieKeyPrefix)) continue;
      final name = key.substring(AppConfig.cookieKeyPrefix.length);
      final value = _prefs.getString(key);
      if (name.isNotEmpty && value != null && value.isNotEmpty) {
        jar[name] = value;
      }
    }
    final csrf = jar['c_csrf'] ?? jar['tianshu_csrf_token'];
    if (csrf == null || csrf.isEmpty) {
      throw YidaException('未找到 CSRF Token，请重新登录');
    }
    if (!jar.containsKey('yida_user_cookie') ||
        !jar.containsKey('JSESSIONID')) {
      throw YidaException('登录态不完整（缺少 yida_user_cookie / JSESSIONID），请重新登录');
    }
    _csrfToken = csrf;
    _cookieHeader = jar.entries
        .map((e) => '${e.key}=${e.value}')
        .join('; ');

    // 诊断日志：只打印字段名，绝不打印票据值。
    print('[YidaApi] 实际发送 ${jar.length} 个 Cookie：${jar.keys.toList()}');
    final missing = AppConfig.wantedCookies.difference(jar.keys.toSet());
    if (missing.isNotEmpty) print('[YidaApi] 参考清单缺项：$missing');
    final risk = const {'due', 'tfstk', 'tianshu_corp_user', 'tianshu_app_type'}
        .difference(jar.keys.toSet());
    if (risk.isNotEmpty) {
      print('[YidaApi] 警告：缺少 $risk，若接口仍 LOGIN FAILED 请退出后重新登录');
    }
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

    debugPrint('[YidaApi] 当前用户: name=$name workNo=$workNo dept=$dept');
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
    return _parse(resp.body, path);
  }

  Map<String, dynamic> _parse(String body, String path) {
    late final Map<String, dynamic> json;
    try {
      json = jsonDecode(body) as Map<String, dynamic>;
    } catch (_) {
      throw YidaException('$path 返回非 JSON（可能登录态失效）：${body.substring(0, body.length.clamp(0, 120))}');
    }
    if (json['success'] == false) {
      throw YidaException('$path 失败：${json['errorMsg'] ?? '未知错误'}');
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
      debugPrint('[YidaApi] 临时表请求 searchFieldJson=${jsonEncode(searchFields)}');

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
  /// 2. 临时表中「已完成」的条目：
  ///    - 匹配到原始表条目 → 用临时表条目替换（带点检结果/人/工号/时间）；
  ///    - 原始表没有对应条目 → 也追加进结果，避免已完成记录丢失；
  /// 3. 临时表中「未完成」的条目不覆盖原始表。
  List<XjItem> mergeItems(List<XjItem> raw, List<XjItem> temp) {
    const keys = [
      'textField_14hpgba',
      'textField_2p3w11z',
      'textField_zaan3gp',
      'textField_83qomil',
      'textField_u9y4z3n',
      'textField_tasvv4i',
    ];
    String keyOf(XjItem it) => jsonEncode(
          keys.map((k) => (it.data[k] ?? '').toString().trim()).toList(),
        );

    // 临时表里已完成的条目按匹配键分组；同一个键保留信息最全的一条。
    final doneTemp = <String, XjItem>{};
    for (final it in temp) {
      if (!it.completed) continue;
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
    return content.toString();
  }

  /// 更新一条临时表记录（对应 updatedatatozctable / updateFormData）。
  Future<void> updateTempItem(
    String formInstId,
    Map<String, dynamic> formData,
  ) async {
    await _post('updateFormData.json', {
      'formUuid': AppConfig.tempFormUuid,
      'appType': AppConfig.appType,
      'formInstId': formInstId,
      'formDataJson': jsonEncode(formData),
    });
  }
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
