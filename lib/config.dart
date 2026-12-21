import 'package:flutter/foundation.dart' show ValueNotifier;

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

  /// 钉钉企业 ID 与免登码。
  /// ⚠️ 客户端无法根治硬编码泄露：这两个值必然随 APK 分发，反编译可得。
  /// 编译时可用 --dart-define=YIDA_CORPID=xxx --dart-define=YIDA_DTCODE=yyy 覆盖，
  /// 使值不进源码仓库（但仍在二进制内）；真正的管控应在服务端做限流与审计。
  static const String corpId = String.fromEnvironment(
    'YIDA_CORPID',
    defaultValue: 'dingfb48100d0e532caa24f2f5cc6abecb85',
  );
  static const String dtCode = String.fromEnvironment(
    'YIDA_DTCODE',
    defaultValue: '5ebd84a2e6ca3e758fd3aa196c259a01',
  );

  /// 登录入口链接（首页「登录」按钮点击后，WebView 加载此巡检应用链接）。
  /// 带 corpid / dtcode 免登参数，未登录时会 302 到钉钉统一身份认证页，
  /// 支持扫码登录与「使用 App 授权快速登录」（拉起钉钉 App）。
  static const String loginUrl =
      'https://$host/$appType/admin/'
      'FORM-CBD57A99BE1244DAA1245361DFAC2F46KDRV'
      '?viewUuid=VIEW-F418B5B4C02149278E2545A53128F462'
      '&corpid=$corpId'
      '&dtcode=$dtCode';

  /// 原生 HTTP 接口使用的 Referer。
  /// 与抓包中成功请求的 referer 一致（浏览器发的是 /preview/...，不是 /admin/...）。
  /// 不带 dtcode 等时效参数。
  static const String apiReferer =
      'https://$host/$appType/preview/'
      'FORM-CBD57A99BE1244DAA1245361DFAC2F46KDRV';

  /// 登录后页面：宜搭在 HTML 内嵌 window.loginUser（含当前用户姓名/工号/部门）。
  /// 带登录 Cookie GET 此页即可解析，无需猜用户信息接口。
  static const String userInfoPageUrl =
      'https://$host/$appType/admin/'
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

  /// 承包商清单表：登录后**不带任何参数全量查询**，
  /// 取 contractorField 的值去重后作为承包商列表展示。
  static const String contractorFormUuid =
      'FORM-482AC3952E234401AD7B3629ACA948671EQR';

  /// 承包商清单表里存「承包商名称」的字段。
  /// ⚠️ 与旧配置表里存巡检单名的 textField_mxfs3vhs 只差最后一个字母，别写错。
  static const String contractorField = 'textField_mxfs3vhr';

  /// 巡检计划配置表：按承包商查「巡检单名 + 巡检周期」。
  static const String planFormUuid =
      'FORM-F81A0314EE954E4CA51C3F9EF7BFE79EMJ8X';

  /// 计划配置表字段。
  static const String planContractorField = 'radioField_msps6l9c'; // 承包商
  static const String planFormNameField = 'selectField_mswuggd8'; // 巡检单名称
  static const String planCycleField = 'radioField_msps6l9e'; // 巡检周期

  /// 状态表字段（查巡检状态用）。
  static const String statusContractorField = 'radioField_msps6l9c';
  static const String statusFormNameField = 'selectField_mswuggd8';
  static const String statusCycleField = 'radioField_msps6l9e';
  static const String statusStartField = 'textField_mt3uc6wy';
  static const String statusEndField = 'textField_mt3uc6wz';
  static const String statusValueField = 'textField_mt3s3un7';
  /// 状态表里存「巡检任务例行编号」的字段（= textField_msps6l9f）。
  /// 新建状态表记录时自己生成一个，后续录入临时表共用这个编号。
  static const String statusNumField = 'textField_mt3xua9w';

  /// 接口查询失败时的承包商兜底清单。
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

  // ===== 审批流程（startInstance）=====
  /// 流程实例接口根路径：与 formApiBase 不同，是 /{appType}/query/instance。
  /// 抓包：POST /APP_BHM.../query/instance/startInstance.json
  static const String instanceApiBase = 'https://$host/$appType/query/instance';

  /// 人员服务接口根路径：**不带 /APP_xxx/ 前缀**，也不带 /dingtalk/web/。
  /// 抓包：/query/userservice/searchUsersOrDepts.json、getUserInfos.json
  static const String userServiceApiBase = 'https://$host/query/userservice';

  /// 审批流程编码（抓包 startInstance 的 processCode）。
  static const String processCode =
      'TPROC--YRD66CC1YXHBQP7DJOTPQ7YR76QW3NXJ8K8XM0';

  /// 审批流程表单字段（来自 getSchemaWithAllNavs.json 的 componentsTree）。
  static const String flowTaskNoField = 'textField_msps6l9f'; // 巡检任务例行编号
  static const String flowContractorField = 'radioField_msps6l9c'; // 承包商
  static const String flowFormNameField = 'selectField_mswuggd8'; // 巡检单名称
  static const String flowCycleField = 'radioField_msps6l9e'; // 巡检周期
  static const String flowDateField = 'cascadeDateField_mspsk6g2'; // 日期区间
  static const String flowStatField = 'textField_mt6neun1'; // 未完成/已完成统计
  static const String flowSummaryField = 'textareaField_mt181q29'; // 异常摘要
  static const String flowOperatorField = 'textField_mwkhaguu'; // 当前操作人工号（隐藏）
  /// 是否需要选择班长（RadioField，**必填**，选项「是」/「否」）。
  /// 宜搭联动公式 `#{radioField_mwy8bs81}=='是'` 时才显示下面两个成员字段。
  static const String flowNeedMonitorField = 'radioField_mwy8bs81';
  /// 班长选择（EmployeeField，multiple=false）。
  static const String flowMonitorField = 'employeeField_mspu8d6d';
  /// 主管选择（EmployeeField，multiple=false）。
  static const String flowSupervisorField = 'employeeField_mspu8d6e';

  /// 点检表（TableField tableField_mspsk6g3）子字段，来自成功提交的 startInstance。
  static const String tableFieldId = 'tableField_mspsk6g3'; // 点检表
  static const String cellContentField = 'textareaField_mspu8d6b'; // 点检内容
  static const String cellResultField = 'radioField_mspsk6g5'; // 点检结果
  static const String cellValueField = 'textField_mspsk6g8'; // 值
  static const String cellRemarkField = 'textField_mspsk6g6'; // 备注
  static const String cellStatusField = 'textareaField_mtjglojl'; // 巡检状态

  /// 人员搜索分页大小。
  static const int employeePageSize = 50;

  // ===== 异常图片上传（抓包实证 2026-12-11）=====
  /// 图片上传字段 ID（ImageField，multiple=true，maxFileSize=50MB，accept=image/*）。
  static const String flowImageField = 'imageField_mspsk6g7';
  /// 上传接口根路径：抓包均为 /query/...（根路径，无 APP_ 前缀、无 dingtalk/web）。
  /// 抓包：/query/fileControl/canUpload.json、/query/attach/uploadCallBack.json
  ///      /ossSign（同样在根路径）
  static const String uploadApiBase = 'https://$host/query';
  static const String ossSignUrl = 'https://$host/ossSign';
}

/// 巡检数据变更信号：提交巡检 / 发起审批成功后 +1，
/// 让所有存活的 PlanPage实例重新拉取数据。
/// 用一个全局 ValueNotifier 而不依赖路由 pop 时序，
/// 避免 popUntil 直接跳回 /plan 时漏刷新。
final ValueNotifier<int> planDataVersion = ValueNotifier<int>(0);

/// 通知所有计划页刷新数据（提交巡检或审批成功后调用）。
void notifyPlanDataChanged() => planDataVersion.value++;
