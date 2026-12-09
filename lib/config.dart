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

  /// 原生 HTTP 接口使用的 Referer。
  /// 与抓包中成功请求的 referer 一致（浏览器发的是 /preview/...，不是 /admin/...）。
  /// 不带 dtcode 等时效参数。
  static const String apiReferer =
      'https://$host/$appType/preview/'
      'FORM-CBD57A99BE1244DAA1245361DFAC2F46KDRV';

  /// 参考用的 Cookie 清单：**仅用于诊断打印缺项**。
  /// 实际保存和发送的是 WebView 里的全量 Cookie，不再按此白名单截取，
  /// 否则 due / tfstk / tianshu_corp_user / tianshu_app_type 会被丢掉 → LOGIN FAILED。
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

  /// 承包商 → 巡检表单 配置表：点击承包商后按 contractorField 动态查询。
  static const String formConfigFormUuid =
      'FORM-482AC3952E234401AD7B3629ACA948671EQR';

  /// 配置表里存「承包商」的字段（查询条件）。
  static const String contractorField = 'textField_mxfs3vhr';

  /// 配置表里存「巡检表单名 / 巡检单名」的字段（用户确认）。
  /// ⚠️ 与承包商字段 textField_mxfs3vhr 只差最后一个字母，别写错。
  /// 下拉框显示的就是这个字段的值。
  /// 若留空则自动识别：优先 selectField_mswuggd8，
  /// 否则取该条记录里第一个含「【」的非空文本值。
  static const String formNameField = 'textField_mxfs3vhs';

  /// 离线兜底清单：动态查询失败或查不到数据时使用。
  /// 逐条照抄宜搭 main.js 的 GetXunJianTableName(cbs)（19~182 行）里每条的 value。
  static const Map<String, List<String>> formNamesByContractor = {
    '凯利': [
      '一核试验室日常周巡检表【大亚湾】【周】',
      '三核试验室日常周巡检表【岭澳二期】【周】',
      '二核试验室日常周巡检表【岭澳一期】【周】',
    ],
    '创世纪': [
      'KDC机房月度巡检表【三电站通用】【月】',
      'KNS服务器月度巡检表【三电站通用】【月】',
      'KDC核心机房周巡检表【三电站通用】【周】',
      'KNS数据季度巡检表【三电站通用】【季度】',
      '厂区门禁信息管理系统KKK记录巡检表【三电站通用】【月】',
    ],
    '拓奇': [
      'DMS摄像头巡检表【大亚湾】【季度】',
      'DMS摄像头巡检表【岭澳二期】【季度】',
      'DMS摄像头巡检表【岭澳一期】【季度】',
      '三废系统巡检表【岭澳二期】【月】',
      'SDA系统巡检表【岭澳】【月】',
      'TQ试验室日常周巡检表【岭澳二期】【周】',
    ],
    '清河': [
      '保护科IL3常规岛组点检表【岭澳机组L2】【月】',
      '保护科IL3常规岛组点检表【岭澳机组L1】【月】',
      '常规岛区域季度点检表【大亚湾D1】【季度】',
      '常规岛区域季度点检表【大亚湾D2】【季度】',
      '常规岛区域季度点检表【岭澳L3】【季度】',
      'IA3 TXP常规岛组点检表【岭澳机组L4】【月】',
      'IL3常规岛组点检表【岭澳机组L3】【月】',
      '控制科IA2常规岛组点检表【大亚湾D1】【月】',
      '控制科IA2常规岛组点检表【大亚湾D2】【月】',
      'IL3常规岛组点检表【岭澳机组L4】【月】',
      '保护科IL3巡检表【大亚湾D1】【月】',
      '保护科IL3巡检表【大亚湾D2】【月】',
      'QH试验室日常周巡检表【岭澳】【周】',
      'IA3 TXP常规岛组点检表【岭澳机组L3】【月】',
    ],
    '淮南': [
      'IL2合作伙伴CS设备点检表【大亚湾】【季度】',
      '常规岛L1区域点检表【岭澳一号机】【季度】',
      '常规岛L2区域点检表【岭澳二号机】【季度】',
      '常规岛L4区域点检表【岭澳四号机】【季度】',
      '控制科IA2常规岛组点检表【岭澳L1】【月】',
      '控制科IA2常规岛组点检表【岭澳L2】【月】',
      '控制科IA2/IA3常规岛组点检表【岭澳二期L3】【月】',
      '保护科IL3HN巡检表【岭澳二期L3/L4】【月】',
      '保护科IL3HN巡检表【大亚湾D1】【月】',
      '保护科IL3HN巡检表【大亚湾D2】【月】',
      '控制科IA2/IA3常规岛组点检表【岭澳二期L4】【月】',
      '常规岛YA/YB区域点检表【岭澳（二核）YA/YB】【季度】',
      'HN试验室日常周巡检表【大亚湾/岭澳二期】【周】',
      '保护科IL3HN巡检表【岭澳L1/L2】【月】',
    ],
    '机电': [
      'IA3 TXP组点检表（L3机组）【岭澳二期】【二个月】',
      'IA3 TXP组点检表（L4机组）【岭澳二期】【二个月】',
      'RPR组双月设备巡检【岭澳一期】【二个月】',
      'IA1核岛组变送器巡检表【岭澳一期】【季度】',
      '管护厂房区域半年度点检表【大亚湾】【半年】',
      '管护厂房区域半年度点检表【岭澳二期】【半年】',
      '管护厂房区域半年度点检表【岭澳一期】【半年】',
      'IA1核岛组阀门巡检表【岭澳一期】【季度】',
      'IA3 TXP区域季度点检表（电站通用）【岭澳二期】【季度】',
      'IA3 TXP区域季度点检表（电站通用）【岭澳一期】【季度】',
      'JD试验室日常周巡检表【岭澳】【周】',
      'RPR组季度设备巡检表【岭澳一期】【季度】',
      'IK1_RGL&通风小组JD季度点检表【大亚湾】【季度】',
      'IK1_RGL&通风小组JD季度点检表【岭澳二期】【季度】',
      'IA3TXP区域季度点检表（电站通用）【岭澳二期】【季度】',
      'IA3TXP区域季度点检表（电站通用）【岭澳一期】【季度】',
    ],
    '东北': [
      '保卫系统区域巡检表【大亚湾】【季度】',
      '保卫系统区域巡检表【岭澳二期】【季度】',
      '保卫系统区域巡检表【岭澳一期】【季度】',
      'IL2/IL3/IA2设备DB月度点检表【岭澳二期】【月】',
      'DB-PX及各厂房区域巡检表【大亚湾】【月】',
      'DB-PX及各厂房区域巡检表【岭澳二期】【月】',
      'DB-PX及各厂房区域巡检表【岭澳一期】【月】',
      '控制科IA2常规岛组DB点检表【岭澳一期】【月】',
      'IL2/IL3/IA2设备DB月度点检表【岭澳一期】【月】',
      'IL2/IL3/IA2设备DB月度点检表【大亚湾】【月】',
      '控制科IA2常规岛组DB点检表【大亚湾】【月】',
      '大亚湾CFI巡检单【大亚湾】【按需】',
      '岭澳二期CFI巡检单【岭澳二期】【按需】',
      '岭澳一期CFI巡检单【岭澳一期】【按需】',
      'IL3点检表（L3/4机组）【岭澳二期】【月】',
      '常规岛区域季度点检表【大亚湾D YA】【季度】',
      'DB试验室日常周巡检表【大亚湾】【周】',
      'IL2合作伙伴大亚湾CFI机柜设备点检表【大亚湾】【月】',
      'IL3点检表（L1/2机组）【岭澳一期】【月】',
      '大亚湾SSM声呐系统巡检表【大亚湾D0】【按需】',
      '岭澳SSM声呐系统巡检表【岭澳L0】【按需】',
      'IL3点检表（D1/2机组）【大亚湾】【月】',
      'STR系统巡检表【大亚湾】【月】',
      'STR系统巡检表【岭澳一期】【月】',
      'SDA系统巡检表【岭澳一期】【月】',
      'APD系统巡检表【岭澳一期】【月】',
      'APD系统巡检表【岭澳二期】【月】',
    ],
    '中核': [
      'IK3系统科柴油机点检表【大亚湾】【二个月】',
      'IK3系统科柴油机点检表【岭澳一期】【二个月】',
      'IK3系统科柴油机点检表【岭澳二期】【二个月】',
      'IK1RGL/通风系统组点检表【岭澳二期】【季度】',
      'IK1RGL/通风系统组点检表【岭澳一期】【季度】',
      'IA3 TXP组点检表【岭澳二期L4/L8】【季度】',
      'IA3 TXP组点检表【岭澳二期L3】【季度】',
      'IK1RGL/通风系统组点检表【大亚湾】【季度】',
      'IL1 RPR组设备巡检【岭澳一期】【季度】',
      'IL1 RPR组设备巡检【大亚湾】【季度】',
      'RPR组设备巡检【大亚湾】【季度】',
      '管护厂房区域巡检表【大亚湾】【半年】',
      '管护厂房区域巡检表【岭澳二期】【半年】',
      '管护厂房区域巡检表【岭澳一期】【半年】',
      'IK1_RGL&通风小组巡检表【岭澳二期】【二个月】',
      'IK1_RGL&通风小组巡检表【岭澳一期】【二个月】',
      'IK1_RGL&通风小组巡检表【大亚湾】【二个月】',
      'ZH试验室日常周巡检表【大亚湾】【周】',
      'IA3 TXP区域点检表【岭澳二期】【季度】',
      'RPR组设备巡检【岭澳一期】【季度】',
      'IA1核岛组阀门巡检表【岭澳一期】【季度】',
      'IA1核岛组阀门巡检表【大亚湾】【季度】',
      'IA1核岛组变送器巡检表【岭澳二期】【季度】',
      'IA1核岛组变送器巡检表【大亚湾】【季度】',
      'IA1核岛组变送器巡检表【岭澳一期】【季度】',
    ],
  };

  /// 每页条数（宜搭上限 100，代码里原用 50）。
  static const int pageSize = 50;
}
