/// 宜搭巡检应用常量配置。
///
/// 所有后端相关标识集中在这里，方便切换环境。
class AppConfig {
  AppConfig._();

  /// 宜搭应用标识（URL 中的 APP_xxx）。
  static const String appType = 'APP_BHM500ECPX4W1KOB0P7N';

  /// 站点主机。
  static const String host = 'lixjap.aliwork.com';

  /// 接口基础路径：/dingtalk/web/{appType}/v1/form。
  static const String formApiBase =
      'https://$host/dingtalk/web/$appType/v1/form';

  /// 表单 UUID。
  static const String statusFormUuid =
      'FORM-AF54597E66C442F0BBA54D5F28C68B94IVFH'; // 巡检状态表
  static const String rawFormUuid =
      'FORM-A5AABEF0062B439CB3956677AD0EB199A3QJ'; // 原始表（点检标准定义）
  static const String tempFormUuid =
      'FORM-A5E4F18BE21043BC8DA0E2E6145A2D2D1S2J'; // 临时表（巡检条目）
  static const String processFormUuid =
      'FORM-CBD57A99BE1244DAA1245361DFAC2F46KDRV'; // 审批流程表单

  /// 登录入口链接（首页「登录」按钮点击后，WebView 加载此巡检应用链接）。
  /// 带 corpid / dtcode 免登参数，未登录时会 302 到钉钉统一身份认证页，
  /// 支持扫码登录与「使用 App 授权快速登录」（拉起钉钉 App）。
  static const String loginUrl =
      'https://$host/$appType/admin/'
      'FORM-CBD57A99BE1244DAA1245361DFAC2F46KDRV'
      '?viewUuid=VIEW-F418B5B4C02149278E2545A53128F462'
      '&corpid=dingfb48100d0e532caa24f2f5cc6abecb85'
      '&dtcode=5ebd84a2e6ca3e758fd3aa196c259a01';

  /// 原生 HTTP 接口使用的 Referer（稳定页面地址，不带 dtcode 等时效参数）。
  static const String apiReferer =
      'https://$host/$appType/admin/'
      'FORM-CBD57A99BE1244DAA1245361DFAC2F46KDRV';

  /// 需要保存的 Cookie 名称。
  static const Set<String> wantedCookies = {
    'yida_user_cookie',
    'tianshu_user_identity',
    'JSESSIONID',
    'login_type',
    'corp_id',
    'tianshu_corp_id',
    'c_csrf',
    'tianshu_csrf_token',
    'cna',
    'isg',
    'pub_uid',
    'pub_org_id',
    'deviceid',
    'account',
  };

  /// SharedPreferences 里 Cookie 键的前缀。
  static const String cookieKeyPrefix = 'yida_cookie_';

  /// 承包商可选项（来自页面单选组）。
  static const List<String> contractors = [
    '东北',
    '中核',
    '机电',
    '清河',
    '淮南',
    '拓奇',
    '创世纪',
    '凯利',
  ];

  /// 每页条数（宜搭上限 100，代码里原用 50）。
  static const int pageSize = 50;
}
