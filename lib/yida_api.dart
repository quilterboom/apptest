import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'config.dart';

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
      xjNum: (fd['textField_mt3xua9w'] ?? '').toString(),
      formName: (fd['selectField_mswuggd8'] ?? '').toString(),
      contractor: (fd['radioField_msps6l9c'] ?? '').toString(),
      cycle: (fd['radioField_msps6l9e'] ?? '').toString(),
      status: (fd['textField_mt3s3un7'] ?? '').toString(),
      startTs: int.tryParse(fd['textField_mt3uc6wy']?.toString() ?? '') ?? 0,
      endTs: int.tryParse(fd['textField_mt3uc6wz']?.toString() ?? '') ?? 0,
    );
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

  /// 请求头对齐抓包中成功的浏览器请求（bx-v / x-requested-with 等）。
  Map<String, String> get _headers => {
        'Cookie': _cookieHeader,
        'Content-Type': 'application/x-www-form-urlencoded',
        'Accept': 'application/json, text/json',
        'Accept-Language': 'zh-CN,zh;q=0.9',
        'bx-v': '2.5.11',
        'x-requested-with': 'XMLHttpRequest',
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

  /// 按承包商查询「承包商 → 巡检表单」配置表的明细记录。
  /// 走 searchFormDatas.json，searchFieldJson 里用 contractorField 精确过滤。
  Future<List<Map<String, dynamic>>> fetchFormConfigByContractor(
      String contractor) async {
    final search = jsonEncode({AppConfig.contractorField: contractor});
    final rows = <Map<String, dynamic>>[];
    var page = 1;
    var pages = 1;
    while (page <= pages) {
      final json = await _get('searchFormDatas.json', {
        'formUuid': AppConfig.formConfigFormUuid,
        'currentPage': '$page',
        'pageSize': '${AppConfig.pageSize}',
        'searchFieldJson': search,
      });
      if (page == 1) {
        final content = json['content'];
        final total = int.tryParse(
                (content is Map ? content['totalCount'] : 0).toString()) ??
            0;
        pages = (total / AppConfig.pageSize).ceil();
        if (pages < 1) pages = 1;
      }
      rows.addAll(_dataList(json));
      page++;
    }
    return rows
        .map((r) => (r['formData'] is Map)
            ? Map<String, dynamic>.from(r['formData'] as Map)
            : <String, dynamic>{})
        .toList();
  }

  /// 从配置表一条记录里取出要写入下拉框的巡检表单名。
  static String? formNameOf(Map<String, dynamic> fd) {
    String? pick(String key) {
      final v = fd[key];
      if (v == null) return null;
      final s = v.toString().trim();
      return s.isEmpty ? null : s;
    }

    // 已确认字段名：textField_mxfs3vhs 直接取值；该条为空时才走下面的兜底。
    if (AppConfig.formNameField.isNotEmpty) {
      final configured = pick(AppConfig.formNameField);
      if (configured != null) return configured;
    }
    final known = pick('selectField_mswuggd8');
    if (known != null) return known;
    for (final e in fd.entries) {
      if (e.key == AppConfig.contractorField) continue;
      if (e.value is! String) continue;
      final s = e.value.toString().trim();
      if (s.isNotEmpty && s.contains('【')) return s;
    }
    return null;
  }

  /// 查询原始表（点检标准定义）总数。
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

  /// 分页拉取原始表点检项。
  Future<List<XjItem>> fetchRawItems({
    required String baseName,
    required String station,
  }) async {
    final total = await rawCount(baseName: baseName, station: station);
    final pages = (total / AppConfig.pageSize).ceil();
    final out = <XjItem>[];
    for (var page = 1; page <= pages; page++) {
      final json = await _get('searchFormDatas.json', {
        'formUuid': AppConfig.rawFormUuid,
        'currentPage': '$page',
        'pageSize': '${AppConfig.pageSize}',
        'searchFieldJson': jsonEncode({
          'textField_14hpgba': baseName,
          'textField_wvarbz4': station,
        }),
      });
      out.addAll(_dataList(json).map(_toXjItem));
    }
    return out;
  }

  /// 查询临时表（已录入巡检条目）总数。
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

  /// 分页拉取临时表条目。
  Future<List<XjItem>> fetchTempItems({
    required String fullFormName,
    required String contractor,
    required int startTs,
    required int endTs,
    required String xjNum,
  }) async {
    final total = await tempCount(
      fullFormName: fullFormName,
      contractor: contractor,
      startTs: startTs,
      endTs: endTs,
      xjNum: xjNum,
    );
    final pages = (total / AppConfig.pageSize).ceil();
    final search = jsonEncode({
      'selectField_msps6l9b': fullFormName,
      'radioField_msps6l9c': contractor,
      'textField_mswhs52v': startTs,
      'textField_mswhs52w': endTs,
      'textField_msps6l9f': xjNum,
    });
    final out = <XjItem>[];
    for (var page = 1; page <= pages; page++) {
      final json = await _get('searchFormDatas.json', {
        'formUuid': AppConfig.tempFormUuid,
        'currentPage': '$page',
        'pageSize': '${AppConfig.pageSize}',
        'searchFieldJson': search,
      });
      for (final row in _dataList(json)) {
        final item = _toXjItem(row);
        out.add(XjItem(
          data: item.data,
          formInstId: (row['formInstId'] ?? '').toString(),
          seqText: item.seqText,
        ));
      }
    }
    return out;
  }

  /// 合并原始表 + 临时表：以原始表为基准，临时表命中则用临时表结果。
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

    final tempMap = <String, XjItem>{};
    for (final it in temp) {
      tempMap.putIfAbsent(keyOf(it), () => it);
    }
    final seen = <String>{};
    final out = <XjItem>[];
    for (final it in raw) {
      final k = keyOf(it);
      if (!seen.add(k)) continue;
      out.add(tempMap[k] ?? it);
    }
    return out;
  }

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
