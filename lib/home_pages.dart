import 'dart:async';
import 'dart:io';

import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:webview_flutter/webview_flutter.dart';

import 'approval_page.dart';
import 'config.dart';
import 'main.dart' show AuthGate; // 退出登录后回到登录门禁
import 'offline_store.dart';
import 'secure_cookie_store.dart';
import 'yida_api.dart';

/// 主题色（与 main.dart 的 ColorScheme seed 一致）。
const Color _kPrimary = Color(0xFF1677FF);
const Color _kDone = Color(0xFF16A34A);
const Color _kTodo = Color(0xFFF59E0B);
const Color _kPageBg = Color(0xFFF5F7FA);
const Color _kLine = Color(0xFFE9EDF2);
const Color _kTextSub = Color(0xFF8A94A6);

const List<Color> _kAvatarColors = [
  Color(0xFF1677FF),
  Color(0xFF00B42A),
  Color(0xFFFF7D00),
  Color(0xFF722ED1),
  Color(0xFF0FC6C2),
  Color(0xFFF53F3F),
  Color(0xFF4080FF),
  Color(0xFFEB0AA4),
];

/// 退出登录：清掉本地 Cookie，回到登录门禁。
Future<void> _logout(BuildContext context) async {
  // 票据统一由 SecureCookieStore 清（内存 + Keystore 密文持久化）。
  await SecureCookieStore.instance.clear();
  final prefs = await SharedPreferences.getInstance();
  // 退出登录时清空离线缓存与待同步队列，避免换账号后串数据。
  await OfflineStore(prefs).clearAll();
  // 同步清 WebView 内的旧票据，否则下次点「登录」会直接读到旧 Cookie 自动通过。
  try {
    await WebViewCookieManager().clearCookies();
  } catch (e) {
    debugPrint('[Logout] 清理 WebView Cookie 失败: $e');
  }
  if (!context.mounted) return;
  Navigator.of(context).pushAndRemoveUntil(
    MaterialPageRoute(builder: (_) => const AuthGate()),
    (_) => false,
  );
}

/// 登录后首页：从 FORM-482AC395… 全量拉取承包商名称，卡片网格展示。
class ContractorHomePage extends StatefulWidget {
  const ContractorHomePage({super.key});

  @override
  State<ContractorHomePage> createState() => _ContractorHomePageState();
}

class _ContractorHomePageState extends State<ContractorHomePage> {
  bool _loading = true;
  String? _error;
  bool _fallback = false;
  List<String> _contractors = [];

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    if (mounted) setState(() => _loading = true);
    final prefs = await SharedPreferences.getInstance();
    final store = OfflineStore(prefs);
    try {
      final api = YidaApi(prefs)..init();
      var names = await api.fetchContractors();
      var fallback = false;
      if (names.isEmpty) {
        // 接口返回空也先试本地缓存，再退回静态清单。
        names = store.loadContractors();
        if (names.isEmpty) {
          names = List<String>.from(AppConfig.contractors);
          fallback = true;
        }
      } else {
        await store.saveContractors(names); // 联网成功 → 写本地缓存
      }
      if (!mounted) return;
      setState(() {
        _contractors = names;
        _fallback = fallback;
        _error = null;
        _loading = false;
      });
    } catch (e) {
      debugPrint('加载承包商清单失败（尝试离线缓存）：$e');
      // 断网 / 登录态问题 → 读本地缓存，没有再退回静态清单。
      var names = store.loadContractors();
      var fallback = false;
      if (names.isEmpty) {
        names = List<String>.from(AppConfig.contractors);
        fallback = true;
      }
      if (!mounted) return;
      setState(() {
        _contractors = names;
        _fallback = fallback;
        _error = fallback
            ? '承包商清单加载失败，已显示内置清单。\n$e'
            : '当前离线，已显示上次缓存的承包商清单。';
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _kPageBg,
      appBar: AppBar(
        title: const Text('数字化巡检单', style: TextStyle(fontSize: 17)),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: '刷新承包商',
            onPressed: _loading ? null : () => unawaited(_load()),
          ),
          IconButton(
            icon: const Icon(Icons.logout),
            tooltip: '退出登录',
            onPressed: () => unawaited(_logout(context)),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
          children: [
            _buildHero(),
            const SizedBox(height: 18),
            Row(
              children: [
                Container(
                  width: 3,
                  height: 16,
                  decoration: BoxDecoration(
                    color: _kPrimary,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                const SizedBox(width: 8),
                const Text('选择承包商',
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
                const Spacer(),
                Text('${_contractors.length} 家',
                    style: const TextStyle(fontSize: 12, color: _kTextSub)),
              ],
            ),
            const SizedBox(height: 12),
            if (_error != null) _buildErrorBanner(),
            if (_loading)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 56),
                child: Center(child: CircularProgressIndicator()),
              )
            else
              _buildGrid(),
          ],
        ),
      ),
    );
  }

  Widget _buildHero() {
    final year = DateTime.now().year;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF1677FF), Color(0xFF4C9DFF)],
        ),
        borderRadius: BorderRadius.circular(18),
        boxShadow: [
          BoxShadow(
            color: _kPrimary.withValues(alpha: 0.22),
            blurRadius: 16,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('年度巡检计划',
              style: TextStyle(
                  color: Colors.white,
                  fontSize: 21,
                  fontWeight: FontWeight.bold)),
          const SizedBox(height: 6),
          Text('$year 年 · 请选择承包商，查看本年度全部巡检安排与完成状态',
              style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.88), fontSize: 12.5)),
          const SizedBox(height: 18),
          Row(
            children: [
              _heroStat('承包商', '${_contractors.length} 家'),
              const SizedBox(width: 28),
              _heroStat('数据年份', '$year'),
            ],
          ),
        ],
      ),
    );
  }

  Widget _heroStat(String label, String value) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label,
              style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.75), fontSize: 11)),
          const SizedBox(height: 3),
          Text(value,
              style: const TextStyle(
                  color: Colors.white,
                  fontSize: 16,
                  fontWeight: FontWeight.w600)),
        ],
      );

  Widget _buildErrorBanner() => Container(
        width: double.infinity,
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: const Color(0xFFFFF7E8),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: const Color(0xFFFFD591)),
        ),
        child: Text(_error!,
            style: const TextStyle(fontSize: 12, color: Color(0xFF874D00))),
      );

  Widget _buildGrid() {
    if (_contractors.isEmpty) {
      return Container(
        padding: const EdgeInsets.all(28),
        alignment: Alignment.center,
        child: const Text('未查询到承包商数据',
            style: TextStyle(color: _kTextSub, fontSize: 13)),
      );
    }
    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      itemCount: _contractors.length,
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 2,
        crossAxisSpacing: 12,
        mainAxisSpacing: 12,
        mainAxisExtent: 134,
      ),
      itemBuilder: (context, i) => _buildCard(_contractors[i], i),
    );
  }

  Widget _buildCard(String name, int i) {
    final color = _kAvatarColors[i % _kAvatarColors.length];
    final initial = name.isEmpty ? '?' : name.substring(0, 1);
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.04),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => PlanPage(contractor: name),
              // 打上路由名，审批成功后可直接 popUntil 回到巡检计划页。
              settings: const RouteSettings(name: '/plan'),
            ),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    CircleAvatar(
                      radius: 20,
                      backgroundColor: color.withValues(alpha: 0.12),
                      child: Text(initial,
                          style: TextStyle(
                              color: color,
                              fontSize: 17,
                              fontWeight: FontWeight.bold)),
                    ),
                    const Spacer(),
                    Icon(Icons.arrow_forward_ios,
                        size: 14, color: _kTextSub.withValues(alpha: 0.6)),
                  ],
                ),
                const SizedBox(height: 14),
                Text(name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        height: 1.2)),
                const SizedBox(height: 4),
                Text(_fallback ? '离线清单 · 查看计划' : '查看年度巡检计划',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 11, color: _kTextSub, height: 1.2)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 某个承包商的当年巡检计划列表。
class PlanPage extends StatefulWidget {
  const PlanPage({super.key, required this.contractor});

  final String contractor;

  @override
  State<PlanPage> createState() => _PlanPageState();
}

class _PlanPageState extends State<PlanPage> with WidgetsBindingObserver {
  bool _loading = true;
  String? _error;
  List<PlanRow> _plans = [];
  List<PlanConfig> _configs = [];
  /// 正在查/建状态表记录并打开录入页，防重复点击。
  bool _opening = false;
  /// 进入计划页默认只看「本期」，避免全年计划一次性铺满；
  /// 需要看全年时用筛选栏切到「全部」。
  String _filter = '本期';
  final int _year = DateTime.now().year;

  /// 「本期」放首位，默认选中项一眼可见。
  static const List<String> _filters = ['本期', '未完成', '已完成', '全部'];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // 提交巡检 / 发起审批成功后会通知，这里监听并强制刷新计划数据。
    // popUntil 直接跳回 /plan 不会触发生命周期，也不会走 _openPlan 的
    // await push 返回，必须靠这个显式信号刷新。
    planDataVersion.addListener(_onPlanDataChanged);
    unawaited(_load());
  }

  @override
  void dispose() {
    planDataVersion.removeListener(_onPlanDataChanged);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// 收到数据变更通知（提交/审批成功）时重新拉取计划状态。
  void _onPlanDataChanged() {
    if (mounted) unawaited(_load());
  }

  /// 从后台 / 其它页面切回本页时强制重新拉数据，保证状态实时。
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted) {
      unawaited(_load());
    }
  }

  Future<void> _load() async {
    if (mounted) setState(() => _loading = true);
    final prefs = await SharedPreferences.getInstance();
    final store = OfflineStore(prefs);
    try {
      final api = YidaApi(prefs)..init();
      // ① 巡检单名 + 周期（FORM-F81A0314… 按承包商过滤）
      final configs = await api.fetchPlansByContractor(widget.contractor);
      // ② 状态表全量（按承包商一次拉回，本地 5 字段精确匹配）
      final statusList = await api.fetchStatusByContractor(widget.contractor);
      // 联网成功 → 写本地缓存（供离线进入）
      await store.savePlans(widget.contractor, configs, statusList);
      // ③ 参考 generateTimeRange 枚举当年全部周期
      final rows = PlanCalendar.buildYearPlan(
        contractor: widget.contractor,
        configs: configs,
        statusList: statusList,
        year: _year,
      );
      if (!mounted) return;
      setState(() {
        _configs = configs;
        _plans = rows;
        _error = null;
        _loading = false;
      });
      // 后台同步：把全年计划里「状态表无记录」的行补建并确定巡检编号。
      // unawaited 不阻塞 UI；逐行回调增量更新编号，用户可立即录入。
      // 传入 statusList：是否已存在按「名称+周期+起止」四字段判断，不用编号。
      unawaited(_syncStatusInBackground(store, rows, statusList));
    } catch (e) {
      debugPrint('加载${widget.contractor}巡检计划失败（尝试离线缓存）：$e');
      // 断网 → 用缓存的「配置 + 状态表」本地重建计划。
      final cached = store.loadPlans(widget.contractor);
      if (cached != null && cached.configs.isNotEmpty) {
        final rows = PlanCalendar.buildYearPlan(
          contractor: widget.contractor,
          configs: cached.configs,
          statusList: cached.statuses,
          year: _year,
        );
        if (!mounted) return;
        setState(() {
          _configs = cached.configs;
          _plans = rows;
          _error = '当前离线，显示上次缓存的巡检计划（数据可能不是最新）。';
          _loading = false;
        });
      } else if (mounted) {
        setState(() {
          _error = '加载巡检计划失败：$e';
          _loading = false;
        });
      }
    }
  }

  /// 后台批量同步全年计划到状态表：只补建「无状态表记录」的行并确定编号。
  /// 完全不阻塞 UI——计划页此时已渲染；编号逐行回调写回 _plans。
  Future<void> _syncStatusInBackground(
    OfflineStore store,
    List<PlanRow> rows,
    List<XjStatus> statusList,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    final api = YidaApi(prefs)..init();
    await api.syncYearPlanStatus(
      contractor: widget.contractor,
      rows: rows,
      statusList: statusList,
      onRowReady: (updated) async {
        // 编号也写本地缓存，录入页 / 离线补建可复用同一编号。
        final s = DateTime(updated.range.start.year, updated.range.start.month,
            updated.range.start.day).millisecondsSinceEpoch;
        final e = DateTime(updated.range.end.year, updated.range.end.month,
            updated.range.end.day).millisecondsSinceEpoch;
        await store.saveStatusNum(widget.contractor, updated.formName,
            updated.cycle, s, e, updated.xjNum);
        if (!mounted) return;
        // 按内容匹配而非纯 index：后台同步期间若 _load 重建了 _plans，
        // index 可能错位；formName+cycle+起止 唯一标识一行。
        final matchIdx = _plans.indexWhere((p) =>
            p.formName == updated.formName &&
            p.cycle == updated.cycle &&
            p.range.start == updated.range.start &&
            p.range.end == updated.range.end);
        if (matchIdx < 0) return;
        setState(() => _plans[matchIdx] = updated);
      },
      onStat: (total, skipped, created) {
        debugPrint('[PlanPage] 后台同步状态表完成：共 $total 行，'
            '已存在跳过 $skipped，新建 $created');
      },
    );
  }

  List<PlanRow> get _visible {
    switch (_filter) {
      case '未完成':
        return _plans.where((p) => !p.isDone).toList();
      case '已完成':
        return _plans.where((p) => p.isDone).toList();
      case '本期':
        return _plans.where((p) => p.isCurrent).toList();
      default:
        return _plans;
    }
  }

  int get _doneCount => _plans.where((p) => p.isDone).length;

  @override
  Widget build(BuildContext context) {
    final visible = _visible;
    return Scaffold(
      backgroundColor: _kPageBg,
      appBar: AppBar(
        title: Text('${widget.contractor} · 巡检计划',
            style: const TextStyle(fontSize: 17)),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: '刷新计划',
            onPressed: _loading ? null : () => unawaited(_load()),
          ),
        ],
      ),
      body: Column(
        children: [
          _buildSummary(),
          _buildFilterBar(),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : _error != null
                    ? _buildError()
                    : visible.isEmpty
                        ? _buildEmpty()
                        : RefreshIndicator(
                            onRefresh: _load,
                            child: ListView.builder(
                              physics: const AlwaysScrollableScrollPhysics(),
                              padding: const EdgeInsets.fromLTRB(16, 4, 16, 28),
                              itemCount: visible.length,
                              itemBuilder: (context, i) =>
                                  _buildPlanCard(visible[i]),
                            ),
                          ),
          ),
        ],
      ),
    );
  }

  Widget _buildSummary() {
    final total = _plans.length;
    final done = _doneCount;
    final rate = total == 0 ? 0.0 : done / total;
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 14, 16, 10),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: _kLine),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text('$_year 年度计划',
                  style: const TextStyle(
                      fontSize: 14, fontWeight: FontWeight.w600)),
              const Spacer(),
              Text('巡检单 ${_configs.length} 张 · 计划 $total 项',
                  style: const TextStyle(fontSize: 11, color: _kTextSub)),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              _statTile('已完成', done, _kDone),
              const SizedBox(width: 12),
              _statTile('未完成', total - done, _kTodo),
            ],
          ),
          const SizedBox(height: 14),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: Container(
              height: 6,
              color: const Color(0xFFEFF2F6),
              alignment: Alignment.centerLeft,
              child: FractionallySizedBox(
                widthFactor: rate,
                child: Container(
                  decoration: BoxDecoration(
                    color: _kDone,
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 6),
          Text('完成率 ${(rate * 100).toStringAsFixed(1)}%',
              style: const TextStyle(fontSize: 11, color: _kTextSub)),
          if (_filter == '本期') ...[
            const SizedBox(height: 4),
            const Text('统计为全年数据；下方列表仅显示本期，切「全部」可查看全年',
                style: TextStyle(fontSize: 10.5, color: _kTextSub)),
          ],
        ],
      ),
    );
  }

  Widget _statTile(String label, int count, Color color) => Expanded(
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 12),
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.07),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Row(
            children: [
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(color: color, shape: BoxShape.circle),
              ),
              const SizedBox(width: 8),
              Text(label,
                  style: const TextStyle(fontSize: 12, color: _kTextSub)),
              const Spacer(),
              Text('$count',
                  style: TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.bold,
                      color: color)),
            ],
          ),
        ),
      );

  Widget _buildFilterBar() => SizedBox(
        height: 44,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          itemCount: _filters.length,
          separatorBuilder: (_, __) => const SizedBox(width: 8),
          itemBuilder: (context, i) {
            final f = _filters[i];
            final count = f == '全部'
                ? _plans.length
                : f == '未完成'
                    ? _plans.length - _doneCount
                    : f == '已完成'
                        ? _doneCount
                        : _plans.where((p) => p.isCurrent).length;
            return ChoiceChip(
              label: Text('$f $count', style: const TextStyle(fontSize: 12)),
              selected: _filter == f,
              showCheckmark: false,
              onSelected: (_) => setState(() => _filter = f),
            );
          },
        ),
      );

  /// 非本期巡检：弹窗提示已过期，不进入录入页。
  /// 巡检单尚未开始：单独提示，不复用「已过期」标题。
  void _showNotStarted(PlanRow row) {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        title: Row(
          children: [
            Icon(Icons.schedule, color: _kTodo, size: 22),
            const SizedBox(width: 8),
            const Text('巡检单还未开始', style: TextStyle(fontSize: 17)),
          ],
        ),
        content: Text(
          '此巡检单巡检周期为 ${row.range.display}，还未开始，暂不可查看。',
          style: const TextStyle(fontSize: 13, color: _kTextSub, height: 1.5),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('知道了'),
          ),
        ],
      ),
    );
  }

  void _showExpired(PlanRow row) {
    final now = DateTime.now();
    final isFuture = now.isBefore(row.range.start);
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        title: Row(
          children: [
            Icon(Icons.event_busy, color: _kTodo, size: 22),
            const SizedBox(width: 8),
            const Text('巡检已过期', style: TextStyle(fontSize: 17)),
          ],
        ),
        content: Text(
          isFuture
              ? '该巡检周期为 ${row.range.display}，尚未开始，暂不可查看。'
              : '该巡检周期 ${row.range.display} 已结束，巡检已过期，不可查看。',
          style: const TextStyle(fontSize: 13, color: _kTextSub, height: 1.5),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('知道了'),
          ),
        ],
      ),
    );
  }

  /// 本期已完成的巡检：提示不可查看/重复录入。
  void _showCompleted(PlanRow row) {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        title: Row(
          children: [
            Icon(Icons.check_circle_outline, color: _kDone, size: 22),
            const SizedBox(width: 8),
            const Text('本期巡检已完成', style: TextStyle(fontSize: 17)),
          ],
        ),
        content: Text(
          '该巡检周期 ${row.range.display} 的巡检已完成，不可查看或重复录入。',
          style: const TextStyle(fontSize: 13, color: _kTextSub, height: 1.5),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('知道了'),
          ),
        ],
      ),
    );
  }

  /// 本期未完成：先按 5 字段查状态表，有记录就取巡检编号，
  /// 没有就新建一条「未完成」状态表记录并生成编号，再进入录入页。
  /// 返回后强制重拉保证状态实时。
  Future<void> _openInspection(PlanRow row) async {
    if (_opening || !mounted) return;
    setState(() => _opening = true);
    final prefs = await SharedPreferences.getInstance();
    final store = OfflineStore(prefs);
    final startTs = DateTime(row.range.start.year, row.range.start.month,
        row.range.start.day).millisecondsSinceEpoch;
    final endTs = DateTime(row.range.end.year, row.range.end.month,
        row.range.end.day).millisecondsSinceEpoch;
    try {
      final api = YidaApi(prefs)..init();
      // 是否已存在记录用 statusInstId（名称+周期+起止四字段匹配状态表的结果）判断，
      // 不用巡检编号。已有记录直接用其编号（可能为空，但绝不重复建行）；
      // 无记录才走 ensureStatusRowOnce 建行（带去重，避免与后台同步并发重复）。
      final xjNum = row.statusInstId.isNotEmpty
          ? row.xjNum
          : await api.ensureStatusRowOnce(
              contractor: widget.contractor,
              formName: row.formName,
              cycle: row.cycle,
              start: row.range.start,
              end: row.range.end,
            );
      await store.saveStatusNum(widget.contractor, row.formName, row.cycle,
          startTs, endTs, xjNum);
      final plan = row.copyWith(xjNum: xjNum);
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => InspectionPage(
            contractor: widget.contractor,
            plan: plan,
          ),
        ),
      );
    } catch (e) {
      // 断网 / 状态表不可达：本地生成编号并记入补建队列，照常进入录入页。
      debugPrint('[PlanPage] 状态表不可达，转离线模式：$e');
      var xjNum = store.loadStatusNum(
          widget.contractor, row.formName, row.cycle, startTs, endTs);
      if (xjNum == null || xjNum.isEmpty) {
        xjNum = generateYidaStyleUuid();
        await store.saveStatusNum(widget.contractor, row.formName, row.cycle,
            startTs, endTs, xjNum);
      }
      await store.enqueueStatus({
        'id': OfflineStore.kStatusNum(widget.contractor, row.formName,
            row.cycle, startTs, endTs),
        'contractor': widget.contractor,
        'formName': row.formName,
        'cycle': row.cycle,
        'startTs': startTs,
        'endTs': endTs,
        'num': xjNum,
      });
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('当前离线，已进入离线录入；联网后会自动同步。')),
        );
      }
      final plan = row.copyWith(xjNum: xjNum);
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => InspectionPage(
            contractor: widget.contractor,
            plan: plan,
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _opening = false);
    }
    if (mounted) unawaited(_load());
  }

  Widget _buildPlanCard(PlanRow row) {
    final color = row.isDone ? _kDone : _kTodo;
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: _kLine),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.03),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: () {
            if (_opening) return;
            // 未来：此巡检单还未开始（独立提示，不叫「已过期」）。
            if (row.isFuture) {
              _showNotStarted(row);
              return;
            }
            // 已结束：巡检已过期。
            if (row.isPast) {
              _showExpired(row);
              return;
            }
            // 本期已完成也不允许查看/重复录入。
            if (row.isDone) {
              _showCompleted(row);
              return;
            }
            unawaited(_openInspection(row));
          },
          child: Padding(
            padding: const EdgeInsets.fromLTRB(0, 14, 14, 14),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 4,
                  height: 72,
                  margin: const EdgeInsets.only(right: 12),
                  decoration: BoxDecoration(
                    color: color,
                    borderRadius: const BorderRadius.only(
                      topRight: Radius.circular(4),
                      bottomRight: Radius.circular(4),
                    ),
                  ),
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(row.formName,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              fontSize: 13.5,
                              height: 1.35,
                              fontWeight: FontWeight.w600)),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          _tag(row.cycle, _kPrimary),
                          const SizedBox(width: 8),
                          if (row.isCurrent) ...[
                            _tag('本期', const Color(0xFF722ED1)),
                            const SizedBox(width: 8),
                          ],
                          Expanded(
                            child: Text(row.range.display,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                    fontSize: 11.5, color: _kTextSub)),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Row(
                        children: [
                          const Text('例行编号 ',
                              style: TextStyle(
                                  fontSize: 10, color: _kTextSub)),
                          Expanded(
                            child: Text(
                              row.xjNum.isNotEmpty
                                  ? row.xjNum
                                  : '后台生成中…',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                  fontSize: 10,
                                  color: row.xjNum.isNotEmpty
                                      ? _kPrimary
                                      : _kTodo),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                _statusBadge(row.status),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _tag(String text, Color color) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.09),
          borderRadius: BorderRadius.circular(4),
        ),
        child: Text(text,
            style: TextStyle(
                fontSize: 10.5, color: color, fontWeight: FontWeight.w500)),
      );

  Widget _statusBadge(String status) {
    final done = status == '已完成';
    final color = done ? _kDone : _kTodo;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(done ? Icons.check_circle : Icons.schedule,
              size: 12, color: color),
          const SizedBox(width: 4),
          Text(status,
              style: TextStyle(
                  fontSize: 11, color: color, fontWeight: FontWeight.w600)),
        ],
      ),
    );
  }

  Widget _buildEmpty() {
    final isCurrentEmpty = _filter == '本期';
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.inbox_outlined, size: 48, color: Colors.grey.shade300),
            const SizedBox(height: 12),
            Text(
              isCurrentEmpty ? '当前周期内暂无巡检计划' : '暂无符合条件的巡检计划',
              style: const TextStyle(color: _kTextSub, fontSize: 13),
            ),
            const SizedBox(height: 6),
            Text('巡检单配置 ${_configs.length} 张 · 全年计划 ${_plans.length} 项',
                style: const TextStyle(color: _kTextSub, fontSize: 11)),
            if (isCurrentEmpty) ...[
              const SizedBox(height: 6),
              const Text('列表默认只显示本期，可切换查看全年',
                  style: TextStyle(color: _kTextSub, fontSize: 11)),
              const SizedBox(height: 14),
              FilledButton(
                onPressed: () => setState(() => _filter = '全部'),
                child: const Text('查看全部计划'),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildError() => Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.error_outline, size: 44, color: Colors.orange),
              const SizedBox(height: 12),
              Text(_error!,
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 13)),
              const SizedBox(height: 16),
              FilledButton(
                  onPressed: () => unawaited(_load()),
                  child: const Text('重新加载')),
            ],
          ),
        ),
      );
}

/// 巡检录入页：从年度计划的一行进入，保留原点检表 / 提交能力。
class InspectionPage extends StatefulWidget {
  const InspectionPage({
    super.key,
    required this.contractor,
    required this.plan,
  });

  final String contractor;
  final PlanRow plan;

  @override
  State<InspectionPage> createState() => _InspectionPageState();
}

class _InspectionPageState extends State<InspectionPage> {
  YidaApi? _api;
  String? _error;
  final TextEditingController _taskNoController = TextEditingController();
  final TextEditingController _searchController = TextEditingController();
  final TextEditingController _summaryController = TextEditingController();

  YidaUser? _currentUser;
  OfflineStore? _store;
  /// 当前是否处于离线录入模式（接口不可达，数据先落本地队列）。
  bool _offline = false;
  /// 本地待补传条数（供 UI 提示）。
  int _pendingCount = 0;
  /// 本地待补建状态表的条数（供 UI 提示）。
  int _pendingStatusCount = 0;
  List<XjItem> _allItems = [];
  List<XjItem> _visibleItems = [];
  /// 点检表状态过滤：巡检数=全部 / 已完成 / 未完成（点统计卡片切换）。
  String _itemFilter = '全部';
  /// 删除进行中（蒙版防重复点击）。
  bool _deleting = false;
  /// 删除/重置蒙版文案：批量清理显示「删除重复数据」，重置显示「重置该点检项」。
  String _deleteOverlayText = '正在删除重复数据…';
  /// 已上传到宜搭 OSS 的异常图片（随审批一起提交）。
  final List<UploadedImage> _uploadedImages = [];
  bool _uploadingImage = false;

  // ===== 点检表分页 =====
  // 部分巡检单有几百条，一次性构建全部卡片会让 SingleChildScrollView 卡顿。
  // 分页只影响「展示」，_results / 各 controller / 提交 / 统计仍按 _allItems 的全局索引。
  int _page = 1;
  int _pageSize = 20;
  static const List<int> _pageSizes = [10, 20, 50, 100];

  final Map<int, String> _results = {};
  final Map<int, TextEditingController> _valueControllers = {};
  final Map<int, TextEditingController> _remarkControllers = {};

  bool _loadingItems = false;
  bool _submitting = false;
  /// 点击「提交巡检」时的「正在校验数据」蒙版；校验是本地瞬时计算，
  /// 盖蒙版保证用户能看到反馈，并防重复点击。
  bool _submitChecking = false;

  // ===== 单行同步临时表（对齐 main.js onChange_suntable）=====
  // 改动先落本地队列 OfflineStore，防抖后尝试联网补传，成功才移除。
  Timer? _syncDebounce;
  bool _syncing = false;
  /// 只在手动「立即同步」时盖蒙版；自动防抖同步不挡界面。
  bool _showSyncOverlay = false;
  /// 最近一次同步的结果，供提示用。
  int _syncedCount = 0;
  /// 临时表 selectField_msps6l9b 的统一值：巡检单名称【电站】【周期】。
  /// 查询与写入都用它，保证读写一致（配置表原值可能只有两段，不带周期后缀）。
  String _fullFormName = '';

  /// 与状态表一致：日期级时间戳（首日 00:00 / 末日 00:00）。
  int get _startTs => DateTime(
        widget.plan.range.start.year,
        widget.plan.range.start.month,
        widget.plan.range.start.day,
      ).millisecondsSinceEpoch;

  int get _endTs => DateTime(
        widget.plan.range.end.year,
        widget.plan.range.end.month,
        widget.plan.range.end.day,
      ).millisecondsSinceEpoch;

  @override
  void initState() {
    super.initState();
    _taskNoController.text = widget.plan.xjNum.isNotEmpty
        ? widget.plan.xjNum
        : _generateTaskNo();
    unawaited(_init());
  }

  @override
  void dispose() {
    _syncDebounce?.cancel();
    _taskNoController.dispose();
    _searchController.dispose();
    _summaryController.dispose();
    for (final c in _valueControllers.values) {
      c.dispose();
    }
    for (final c in _remarkControllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _init() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _store = OfflineStore(prefs);
      _api = YidaApi(prefs)..init();
      // 当前登录用户（姓名/工号）——失败时读缓存，仍不影响点检项加载。
      try {
        final u = await _api!.fetchCurrentUser();
        if (u.isValid) {
          await _store!.saveUser(u);
          if (mounted) setState(() => _currentUser = u);
        } else {
          throw YidaException('用户信息为空');
        }
      } catch (e) {
        debugPrint('获取当前用户失败，尝试离线缓存: $e');
        final cached = _store!.loadUser();
        if (cached != null && mounted) setState(() => _currentUser = cached);
      }
      _refreshOfflineState();
      await _loadItems();
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    }
  }

  /// 兜底编号：对齐 main.js generateYidaStyleUuid()（32 位大写 UUID v4 + YYYYMMDD）。
  /// 正常流程由 PlanPage 先落状态表并传 plan.xjNum 进来，这里只在异常时用。
  String _generateTaskNo() => generateYidaStyleUuid();

  /// 加载点检项：原始表（点检标准）+ 临时表（已录入结果）合并。
  Future<void> _loadItems() async {
    final api = _api;
    if (api == null) return;
    if (mounted) setState(() => _loadingItems = true);
    try {
      final parts = YidaApi.splitFormName(widget.plan.formName);
      // 原始表：{textField_14hpgba: 巡检单名(不含括号), textField_wvarbz4: 电站}
      final raw = await api.fetchRawItems(
        baseName: parts.baseName,
        station: parts.powerStation,
      );
      // 临时表 selectField_msps6l9b = 巡检单名称【电站】【周期】（用户抓包确认）。
      // 显式用同一套拆分结果构造，保证精确；同时保留不带后缀的名字作兜底，
      // 兼容个别历史行只存了「巡检单名称【电站】」。
      final cycle = PlanCalendar.normalizeCycle(widget.plan.cycle);
      // 临时表 selectField_msps6l9b = 巡检单名称【电站】【周期】（三段式）。
      // 用 baseName 而不是 widget.plan.formName 原值：配置表可能只存两段式。
      final fullFormName =
          '${parts.baseName}【${parts.powerStation}】【$cycle】';
      _fullFormName = fullFormName; // 保存供写入复用，读写严格一致
      final variants = <String>{widget.plan.formName};
      debugPrint('[Inspection] 临时表表单名=$fullFormName，兜底候选=$variants');
      final temp = await api.fetchTempItems(
        fullFormName: fullFormName,
        formNameVariants: variants.toList(),
        contractor: widget.contractor,
        startTs: _startTs,
        endTs: _endTs,
        xjNum: _taskNoController.text,
      );
      final merged = api.mergeItems(raw, temp);
      // 联网成功 → 缓存点检项（含已录入结果），供离线进入时读取。
      await _store?.saveItems(
          widget.contractor, widget.plan.formName, widget.plan.cycle, merged);
      if (mounted && _offline) setState(() => _offline = false);
      for (final c in _valueControllers.values) {
        c.dispose();
      }
      for (final c in _remarkControllers.values) {
        c.dispose();
      }
      _results.clear();
      _valueControllers.clear();
      _remarkControllers.clear();
      for (var i = 0; i < merged.length; i++) {
        final it = merged[i];
        if (it.result.isNotEmpty) _results[i] = it.result;
        _valueControllers[i] = TextEditingController(text: it.value);
        _remarkControllers[i] = TextEditingController(text: it.remark);
      }
      if (mounted) {
        setState(() {
          _allItems = merged;
          _visibleItems = _filteredItems(); // 保留当前状态筛选与搜索关键字
          _page = 1; // 数据整体刷新，回到第 1 页
        });
      }
    } catch (e) {
      debugPrint('[Inspection] 联网加载点检项失败，尝试离线缓存: $e');
      final cached = _store?.loadItems(
          widget.contractor, widget.plan.formName, widget.plan.cycle);
      if (cached != null && cached.isNotEmpty) {
        // 离线：用缓存点检项，并把本地待同步队列里已录入的结果覆盖上去，
        // 保证用户看到自己刚才录入的内容（而不是旧缓存）。
        // 旧缓存可能是排序前保存的，这里统一按功能位置重排，保证与联网一致。
        YidaApi.sortItemsByLocation(cached);
        _applyPendingToItems(cached);
        _fillControllers(cached);
        if (mounted) {
          setState(() {
            _allItems = cached;
            _visibleItems = _filteredItems();
            _page = 1; // 离线缓存重建，同样回到第 1 页
            _offline = true;
            _error = null;
          });
        }
      } else if (mounted) {
        setState(() => _error = '加载点检项失败，且没有本地缓存：$e');
      }
    } finally {
      if (mounted) setState(() => _loadingItems = false);
    }
  }

  /// 离线读缓存后，把本地待同步队列里同一张巡检单的录入值回写到缓存项，
  /// 让用户看到断网期间自己录入的最新内容。
  void _applyPendingToItems(List<XjItem> items) {
    final store = _store;
    if (store == null) return;
    final bySeq = <String, XjItem>{};
    for (final it in items) {
      bySeq[it.seqText] = it;
    }
    for (final job in store.loadSyncQueue()) {
      if ((job['taskNo'] ?? '').toString() != _taskNoController.text) continue;
      final it = bySeq[(job['rowKey'] ?? '').toString()];
      if (it == null) continue;
      _applyJobToItem(job, items);
    }
  }

  /// 从 items 填充结果 / 值 / 备注控制器（离线加载复用）。
  void _fillControllers(List<XjItem> items) {
    for (final c in _valueControllers.values) {
      c.dispose();
    }
    for (final c in _remarkControllers.values) {
      c.dispose();
    }
    _results.clear();
    _valueControllers.clear();
    _remarkControllers.clear();
    for (var i = 0; i < items.length; i++) {
      final it = items[i];
      if (it.result.isNotEmpty) _results[i] = it.result;
      _valueControllers[i] = TextEditingController(text: it.value);
      _remarkControllers[i] = TextEditingController(text: it.remark);
    }
  }

  /// 统计口径：本行选了点检结果，或历史数据已完成（与统计卡片一致）。
  bool _isDone(XjItem it) {
    final idx = _allItems.indexOf(it);
    return (_results[idx] ?? '').isNotEmpty || it.completed;
  }

  /// 综合「状态过滤 + 搜索关键字」生成展示列表（纯函数，不 setState）。
  List<XjItem> _filteredItems() {
    // 大小写不敏感 + 多字段模糊匹配（位置/描述/标准/系统/方式/结果/值/备注）。
    final key = _searchController.text.trim().toLowerCase();
    return _allItems.where((it) {
      if (_itemFilter == '已完成' && !_isDone(it)) return false;
      if (_itemFilter == '未完成' && _isDone(it)) return false;
      if (key.isEmpty) return true;
      final fields = [
        it.seqText,
        it.location,
        it.description,
        it.standard,
        it.system,
        it.method,
        it.result,
        it.value,
        it.remark,
        it.person,
        it.personNo,
        it.inspectTime,
      ];
      return fields.any((f) => f.toLowerCase().contains(key));
    }).toList();
  }

  void _applyItemFilter() {
    setState(() {
      _visibleItems = _filteredItems();
      // 过滤结果变了，回到第 1 页，避免停留在不存在的页码上。
      _page = 1;
    });
  }

  void _onSearch(String _) => _applyItemFilter();

  /// 点统计卡片切换状态：「巡检数」= 全部，「已完成」/「未完成」= 对应子集。
  void _setItemFilter(String f) {
    _itemFilter = f;
    _applyItemFilter();
  }

  // ===== 点检表分页：计算 / 翻页 / 控件 =====

  /// 总页数（纯整数运算，避免 clamp 返回 num 的类型问题）。
  int get _pageCount => _visibleItems.isEmpty
      ? 1
      : (_visibleItems.length + _pageSize - 1) ~/ _pageSize;

  /// 修正后的当前页：数据变少时自动收敛到最后一页。
  int get _currentPage {
    if (_page < 1) return 1;
    if (_page > _pageCount) return _pageCount;
    return _page;
  }

  /// 当前页要渲染的点检项（保持 _allItems 里的原对象引用，
  /// 这样 _allItems.indexOf(it) 仍能拿到正确的全局索引）。
  List<XjItem> get _pageItems {
    final s = (_currentPage - 1) * _pageSize;
    if (s >= _visibleItems.length) return const <XjItem>[];
    var e = s + _pageSize;
    if (e > _visibleItems.length) e = _visibleItems.length;
    return _visibleItems.sublist(s, e);
  }

  void _gotoPage(int p) {
    final target = p < 1 ? 1 : (p > _pageCount ? _pageCount : p);
    if (target == _currentPage) return;
    setState(() => _page = target);
  }

  /// 切换每页条数时，尽量保持在「当前第一条」附近。
  void _changePageSize(int size) {
    if (size == _pageSize) return;
    final firstIndex = (_currentPage - 1) * _pageSize;
    setState(() {
      _pageSize = size;
      _page = firstIndex ~/ size + 1;
    });
  }

  Widget _pagerIcon(IconData icon, bool enabled, VoidCallback onTap) =>
      IconButton(
        onPressed: enabled ? onTap : null,
        icon: Icon(icon, size: 20),
        visualDensity: VisualDensity.compact,
        constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
        padding: EdgeInsets.zero,
      );

  /// 分页条：表格上方和下方各放一个，翻页后视口位置不变也能看到新内容。
  Widget _buildPager() {
    if (_loadingItems) return const SizedBox.shrink();
    final total = _visibleItems.length;
    if (total == 0) return const SizedBox.shrink();
    final page = _currentPage;
    final count = _pageCount;
    final from = (page - 1) * _pageSize + 1;
    var to = page * _pageSize;
    if (to > total) to = total;
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: _kLine),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text('共 $total 条 · 本页 $from-$to 条',
                    style: const TextStyle(fontSize: 12, color: _kTextSub)),
              ),
              const Text('每页',
                  style: TextStyle(fontSize: 11, color: _kTextSub)),
              const SizedBox(width: 4),
              DropdownButtonHideUnderline(
                child: DropdownButton<int>(
                  value: _pageSize,
                  isDense: true,
                  items: _pageSizes
                      .map((s) => DropdownMenuItem<int>(
                            value: s,
                            child: Text('$s',
                                style: const TextStyle(fontSize: 12)),
                          ))
                      .toList(),
                  onChanged: (v) {
                    if (v != null) _changePageSize(v);
                  },
                ),
              ),
            ],
          ),
          Row(
            children: [
              _pagerIcon(Icons.first_page, page > 1, () => _gotoPage(1)),
              _pagerIcon(
                  Icons.chevron_left, page > 1, () => _gotoPage(page - 1)),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Center(
                    // 页码仅作展示，不再可点击跳转；翻页只用左右按钮。
                    child: Text('第 $page / $count 页',
                        style: const TextStyle(
                            fontSize: 12.5, color: _kPrimary)),
                  ),
                ),
              ),
              _pagerIcon(Icons.chevron_right, page < count,
                  () => _gotoPage(page + 1)),
              _pagerIcon(
                  Icons.last_page, page < count, () => _gotoPage(count)),
            ],
          ),
        ],
      ),
    );
  }

  /// 构造一条本地队列 job（离线补传与即时写入共用同一份数据）。
  /// rowKey 用 seqText 作为行的稳定标识，离线回显时据此匹配缓存项。
  Map<String, dynamic>? _buildJob(int idx) {
    if (idx < 0 || idx >= _allItems.length) return null;
    final it = _allItems[idx];
    final parts = YidaApi.splitFormName(widget.plan.formName);
    final station = yidaText(it.data['textField_wvarbz4']).isNotEmpty
        ? yidaText(it.data['textField_wvarbz4'])
        : parts.powerStation;
    final writeFormName = _fullFormName.isNotEmpty
        ? _fullFormName
        : '${parts.baseName}【${parts.powerStation}】'
            '【${PlanCalendar.normalizeCycle(widget.plan.cycle)}】';
    final taskNo = _taskNoController.text;
    return {
      'id': '$taskNo|${it.seqText}',
      'rowKey': it.seqText,
      'rowData': it.data,
      'contractor': widget.contractor,
      'fullFormName': writeFormName,
      'cycle': widget.plan.cycle,
      'taskNo': taskNo,
      'startTs': _startTs,
      'endTs': _endTs,
      'station': station,
      'result': _results[idx] ?? '',
      'value': _valueControllers[idx]?.text ?? '',
      'remark': _remarkControllers[idx]?.text ?? '',
      'userName': _currentUser?.name ?? '',
      'userNo': _currentUser?.workNo ?? '',
      'timeText': PlanCalendar.format(DateTime.now()),
    };
  }

  /// 把 job 的点检结果/值/备注/点检人/工号/时间回写到对应的 item.data，
  /// 让统计卡与卡片信息即时刷新（对齐 main.js 1648~1650 行）。
  void _applyJobToItem(
    Map<String, dynamic> job,
    List<XjItem> items, {
    String? formInstId,
  }) {
    final rowKey = (job['rowKey'] ?? '').toString();
    for (final it in items) {
      if (it.seqText != rowKey) continue;
      final d = it.data;
      d['radioField_msvihlap'] = (job['result'] ?? '').toString();
      d['textField_msvihlaq'] = (job['value'] ?? '').toString();
      d['textField_msvihlar'] = (job['remark'] ?? '').toString();
      d['textField_mtjf0rx4'] = (job['userName'] ?? '').toString();
      d['textField_mwkhh7p2'] = (job['userNo'] ?? '').toString();
      final t = (job['timeText'] ?? '').toString();
      if (t.isNotEmpty) d['textField_mtjgbumb'] = t;
      // 同步成功的临时表 ID 就地写回，标记该条目来自临时表。
      // 原始表标准定义永远不会被传入 formInstId（只有写入临时表才调用）。
      if (formInstId != null && formInstId.isNotEmpty) {
        it.markSyncedToTemp(formInstId);
      }
      break;
    }
  }

  /// 结果/值/备注改动时调用：
  /// ① 立即把这一行写入本地队列（断网也不丢，且离线回显能读到最新值）；
  /// ② 防抖 600ms 后尝试联网补传，成功才从队列移除。
  void _queueSync(int idx) {
    final job = _buildJob(idx);
    if (job != null) {
      unawaited(_store?.enqueueSync(job).then((_) => _refreshOfflineState()));
    }
    _syncDebounce?.cancel();
    _syncDebounce = Timer(const Duration(milliseconds: 600), () {
      unawaited(_flushSync());
    });
  }

  /// 把本地队列逐条补传到临时表（串行；成功移除，失败保留等下次网络恢复）。
  Future<void> _flushSync({bool showToast = false}) async {
    if (_syncing) return;
    final api = _api;
    final store = _store;
    if (api == null || store == null) return;
    final queue = store.loadSyncQueue();
    if (queue.isEmpty) return;
    if (mounted) setState(() => _syncing = true);
    var ok = 0;
    String? lastError;
    try {
      for (final job in queue) {
        try {
          final formInstId = await api.syncTempItemFromJob(job);
          await store.removeSync((job['id'] ?? '').toString());
          // 回写结果 + 临时表 formInstId：让当前页面立即显示重置按钮，
          // 不必退出重进重新拉取。
          _applyJobToItem(job, _allItems, formInstId: formInstId);
          ok++;
        } catch (e) {
          lastError = e.toString();
          debugPrint('[Inspection] 补传本地队列失败: $e');
          // 网络不通，停止后续请求，队列原样保留，等网络恢复再试。
          if (mounted) setState(() => _offline = true);
          break;
        }
      }
      if (mounted) {
        setState(() => _syncedCount += ok);
        // 统一从仓库重读队列，避免用过期计数导致「离线录入中」文案残留。
        _refreshOfflineState(clearOffline: lastError == null);
      }
      if (showToast && mounted) {
        final left = store.pendingSyncCount;
        _showMsg(lastError == null
            ? '已同步 $ok 条到临时表'
            : '已保存本地，剩余 $left 条待联网同步（$lastError）');
      }
    } finally {
      if (mounted) setState(() => _syncing = false);
    }
  }

  /// 统计口径与 _buildItemStats 完全一致：本行选了点检结果，或历史数据
  /// 已有结果/点检人/点检时间（XjItem.completed）即算完成。
  ({int done, int todo}) _completion() {
    final total = _allItems.length;
    final done = List.generate(total, (i) {
      return (_results[i] ?? '').isNotEmpty || _allItems[i].completed;
    }).where((v) => v).length;
    return (done: done, todo: total - done);
  }

  /// 未全部巡检完成时弹出提示（对齐用户要求「提示未完成巡检」）。
  Future<void> _showIncompleteDialog(int todo, int total) async {
    await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Row(
            children: [
              Icon(Icons.warning_amber_rounded, color: _kTodo, size: 22),
              SizedBox(width: 8),
              Text('未完成巡检'),
            ],
          ),
          content: Text(
            '本次共 $total 项点检内容，还有 $todo 项未完成巡检。\n'
            '请完成全部巡检后再提交审批。',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('返回继续巡检'),
            ),
          ],
        ),
    );
  }

  /// 选图并上传到宜搭 OSS（拍照 / 相册），成功后加入待提交列表。
  Future<void> _pickImages(ImageSource source) async {
    final api = _api;
    if (api == null) {
      _showMsg('尚未初始化完成，请稍后重试');
      return;
    }
    if (_uploadingImage) return;
    try {
      final picker = ImagePicker();
      final picked = await picker.pickImage(
        source: source,
        imageQuality: 85, // 压缩到 85%，单张上限 50MB（宜搭配置）
      );
      if (picked == null) return; // 用户取消

      if (mounted) setState(() => _uploadingImage = true);
      final uploaded = await api.uploadImage(picked);
      if (!mounted) return;
      setState(() => _uploadedImages.add(uploaded));
      _showMsg('已上传：${uploaded.name}（共 ${_uploadedImages.length} 张）');
    } catch (e) {
      debugPrint('[Inspection] 图片上传失败: $e');
      _showMsg('图片上传失败：$e');
    } finally {
      if (mounted) setState(() => _uploadingImage = false);
    }
  }

  /// 点「图片上传」按钮：弹出拍照 / 相册选择。
  void _onPickImagesTap() {
    showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.camera_alt_outlined),
              title: const Text('拍照'),
              onTap: () {
                Navigator.of(ctx).pop();
                unawaited(_pickImages(ImageSource.camera));
              },
            ),
            ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title: const Text('从相册选择'),
              onTap: () {
                Navigator.of(ctx).pop();
                unawaited(_pickImages(ImageSource.gallery));
              },
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _submit() async {
    final api = _api;
    if (api == null) {
      _showMsg('尚未初始化完成，请稍后重试');
      return;
    }
    if (_allItems.isEmpty) {
      _showMsg('暂无点检项可提交');
      return;
    }

    // 点击即盖「正在校验数据」蒙版：防重复点击 + 给即时反馈。
    // 按钮 onPressed 已按 _submitting 置空，蒙版再兜一层 AbsorbPointer。
    if (!mounted) return;
    setState(() {
      _submitting = true;
      _submitChecking = true;
    });
    // 校验是本地瞬时计算，给蒙版一个最短展示时间，确保用户看得见。
    await Future<void>.delayed(const Duration(milliseconds: 400));
    if (!mounted) return;

    // ① 提交前校验：必须全部巡检完成。
    final c = _completion();
    if (c.todo > 0) {
      if (mounted) {
        setState(() {
          _submitChecking = false;
          _submitting = false; // 未完成时也恢复按钮，避免卡在「提交中」
        });
      }
      await _showIncompleteDialog(c.todo, _allItems.length);
      return;
    }
    // 校验通过 → 撤掉校验蒙版，直接进入审批人选择。
    // 注意：提交动作只做「校验完成度 + 发起审批」，不在此处改写任何点检数据。
    // 点检数据的落库仍由录入时的 _queueSync（防抖 + 离线队列）负责。
    if (mounted) setState(() => _submitChecking = false);

    try {
      // ② 弹出「选择审批人」界面，通过后由该页调用 startInstance 发起审批。
      final parts = YidaApi.splitFormName(widget.plan.formName);
      final formName = _fullFormName.isNotEmpty
          ? _fullFormName
          : '${parts.baseName}【${parts.powerStation}】'
              '【${PlanCalendar.normalizeCycle(widget.plan.cycle)}】';
      final request = ApprovalRequest(
        taskNo: _taskNoController.text,
        contractor: widget.contractor,
        formName: formName,
        cycle: widget.plan.cycle,
        startTs: _startTs,
        endTs: _endTs,
        summary: _summaryController.text,
        doneCount: c.done,
        todoCount: c.todo,
        operatorNo: _currentUser?.workNo ?? '',
        needMonitor: false,
        items: _allItems,
        images: List<UploadedImage>.from(_uploadedImages),
      );
      final approved = await Navigator.of(context).push<bool>(
        MaterialPageRoute(
          builder: (_) => ApprovalPage(api: api, request: request),
        ),
      );
      if (mounted && approved == true) {
        _showMsg('审批已发起，${c.done} 项巡检数据已提交。');
      }
    } catch (e) {
      _showMsg('提交失败：$e');
    } finally {
      if (mounted) {
        setState(() {
          _submitting = false;
          _submitChecking = false;
        });
      }
    }
  }

  /// 从本地仓库重新读取队列状态并刷新提示条。
  /// 统一走这里，避免各处 setState 用了过期的 _pendingCount 导致文案不消失。
  void _refreshOfflineState({bool clearOffline = false}) {
    final store = _store;
    if (store == null || !mounted) return;
    setState(() {
      _pendingCount = store.pendingSyncCount;
      _pendingStatusCount = store.pendingStatusCount;
      // 队列已清空（或本次明确同步成功）→ 取消「离线录入中」提示。
      if (clearOffline ||
          (store.pendingSyncCount == 0 && store.pendingStatusCount == 0)) {
        _offline = false;
      }
    });
  }

  /// 手动「立即同步」：走全局协调器，状态表补建 + 临时表录入一起补传，
  /// 全程盖「同步中」蒙版，避免重复点击。
  Future<void> _syncNow() async {
    // 不因后台 _syncing 而跳过：否则自动同步在跑时点「立即同步」会毫无反馈。
    // 蒙版由 _showSyncOverlay 独立控制，AbsorbPointer 已吞掉重复点击。
    if (!mounted) return;
    setState(() {
      _syncing = true;
      _showSyncOverlay = true;
    });
    var done = 0;
    String? error;
    try {
      done = await OfflineSync.instance.flush();
    } catch (e) {
      error = e.toString();
      debugPrint('[Inspection] 手动同步失败: $e');
    } finally {
      if (mounted) {
        setState(() {
          _syncing = false;
          _showSyncOverlay = false;
        });
        _refreshOfflineState();
      }
    }
    if (!mounted) return;
    final left = (_store?.pendingSyncCount ?? 0) +
        (_store?.pendingStatusCount ?? 0);
    _showMsg(left == 0
        ? '已同步 $done 条，全部上传完成'
        : '已同步 $done 条，剩余 $left 条待联网同步'
            '${error == null ? '' : '（$error）'}');
  }

  // ===== 重复数据清理（多人同时录入会在临时表产生多条相同记录）=====

  /// 重复判定：按 6 个标准字段分组；只统计临时表记录，
  /// 原始表是点检标准定义（即便 formInstId 非空）也不能删。
  List<List<int>> _duplicateGroups() {
    final groups = <String, List<int>>{};
    for (var i = 0; i < _allItems.length; i++) {
      final it = _allItems[i];
      if (!it.fromTemp || it.formInstId.isEmpty) continue;
      groups.putIfAbsent(YidaApi.duplicateKey(it), () => <int>[]).add(i);
    }
    return groups.values.where((g) => g.length > 1).toList();
  }

  /// 信息完整度：结果/值/备注/点检人/工号/时间的总长度，用于默认保留最全一条。
  int _richness(XjItem it) => [
        it.result,
        it.value,
        it.remark,
        it.person,
        it.personNo,
        it.inspectTime,
      ].fold<int>(0, (n, s) => n + s.length);

  /// 重复项对话框：列出疑似重复组，默认勾选「保留信息最全一条」之外的条目。
  Future<void> _showDuplicateDialog() async {
    final groups = _duplicateGroups();
    if (groups.isEmpty) {
      _showMsg('未发现重复的点检数据');
      return;
    }
    final checked = <int>{};
    for (final g in groups) {
      var keep = g.first;
      for (final i in g) {
        if (_richness(_allItems[i]) > _richness(_allItems[keep])) keep = i;
      }
      for (final i in g) {
        if (i != keep) checked.add(i);
      }
    }
    final total = groups.fold<int>(0, (n, g) => n + g.length);
    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Text('清理重复点检数据'),
          content: SizedBox(
            width: double.maxFinite,
            child: ConstrainedBox(
              constraints: BoxConstraints(
                  maxHeight: MediaQuery.of(ctx).size.height * 0.55),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '发现 ${groups.length} 组重复（共 $total 条）。'
                      '已默认勾选多余项，每组保留信息最完整的一条；可自行调整。'
                      '删除会同步删除宜搭临时表记录，不可恢复。',
                      style: const TextStyle(fontSize: 12, color: _kTextSub),
                    ),
                    for (final g in groups) ...[
                      const Divider(),
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(
                          '${_allItems[g.first].location} · '
                          '${_allItems[g.first].description}',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              fontSize: 12.5, fontWeight: FontWeight.w600),
                        ),
                      ),
                      for (final i in g)
                        CheckboxListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          controlAffinity: ListTileControlAffinity.leading,
                          value: checked.contains(i),
                          onChanged: (v) => setDialogState(() {
                            if (v == true) {
                              checked.add(i);
                            } else {
                              checked.remove(i);
                            }
                          }),
                          title: Text('序号 ${i + 1} · ${_allItems[i].formInstId}',
                              style: const TextStyle(fontSize: 11)),
                          subtitle: Text(
                            _allItems[i].result.isNotEmpty
                                ? '结果:${_allItems[i].result} 值:${_allItems[i].value}'
                                : '未点检',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 10.5),
                          ),
                        ),
                    ],
                  ],
                ),
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: checked.isEmpty
                  ? null
                  : () async {
                      Navigator.of(ctx).pop();
                      final list = checked.toList()..sort();
                      await _deleteItems(list);
                    },
              child: Text('删除选中 ${checked.length} 条'),
            ),
          ],
        ),
      ),
    );
  }

  /// 单条重置确认（卡片右上角重置按钮）：
  /// 删除临时表该条录入记录，让该点检项回到「未巡检」状态。
  Future<void> _confirmResetOne(XjItem it) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('重置该点检项'),
        content: Text(
          '确认将该点检项重置为「未巡检」状态吗？\n'
          '将删除宜搭临时表中这条录入记录（ID：${it.formInstId}），'
          '并清除本机录入值与待同步数据。\n'
          '此操作不可恢复，重置后需重新点检。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('重置'),
          ),
        ],
      ),
    );
    if (ok == true) await _resetItem(it);
  }

  /// 重置单条：删除临时表录入记录 + 清本机待同步 job + 重新拉取。
  /// 重新拉取后 mergeItems 会用原始表标准定义替代已删除的临时表记录，
  /// 该点检项随之显示为「未巡检」（原始表标准定义，绝不会被删除）。
  Future<void> _resetItem(XjItem it) async {
    if (_deleting) return;
    final api = _api;
    if (api == null || _offline) {
      _showMsg('当前离线，请联网后再重置');
      return;
    }
    if (it.formInstId.isEmpty) {
      _showMsg('该点检项没有临时表记录，无需重置');
      return;
    }
    _syncDebounce?.cancel();
    setState(() {
      _deleting = true;
      _deleteOverlayText = '正在重置该点检项…';
    });
    String? fail;
    try {
      try {
        await api.deleteFormData(it.formInstId);
        // 清掉离线队列里该行尚未补传的 job，避免自动同步把已重置的数据写回临时表。
        final store = _store;
        if (store != null) {
          await store.removeSync('${_taskNoController.text}|${it.seqText}');
        }
      } catch (e) {
        fail = '重置失败：$e';
        debugPrint('[Inspection] 重置点检项失败 id=${it.formInstId}: $e');
      }
      if (mounted) {
        _showMsg(fail ?? '已重置为未巡检，正在重新获取数据…');
      }
      if (fail == null) await _loadItems();
    } finally {
      if (mounted) setState(() => _deleting = false);
    }
  }

  /// 批量清理重复项：先删宜搭临时表记录，成功后才移除本地条目，避免本地/服务端不一致。
  Future<void> _deleteItems(List<int> indices) async {
    if (_deleting || indices.isEmpty) return;
    final api = _api;
    if (api == null || _offline) {
      _showMsg('当前离线，请联网后再删除重复数据');
      return;
    }
    // 取消待触发的防抖同步，避免删除后立刻把该行重新写回临时表。
    _syncDebounce?.cancel();
    setState(() {
      _deleting = true;
      _deleteOverlayText = '正在删除重复数据…';
    });
    final okIdx = <int>[];
    String? fail;
    try {
      for (final i in indices) {
        if (i < 0 || i >= _allItems.length) continue;
        final it = _allItems[i];
        // 只允许删除临时表录入记录；原始表是点检标准定义，删了会影响所有周期。
        if (!it.fromTemp || it.formInstId.isEmpty) continue;
        try {
          await api.deleteFormData(it.formInstId);
          okIdx.add(i);
        } catch (e) {
          fail = '删除失败：$e';
          debugPrint('[Inspection] 删除数据失败 id=${it.formInstId}: $e');
          break; // 网络/权限异常时停止，已删成功的条目仍会同步移除
        }
      }
      if (okIdx.isNotEmpty) await _removeLocalItems(okIdx.toSet());
      if (mounted) {
        _showMsg(fail ?? '已删除 ${okIdx.length} 条，正在重新获取数据…');
      }
      // 需求2：删除成功后重新拉取服务端最新数据，避免本地与宜搭状态不一致，
      // 也能同步其它人在这期间的改动。失败时 _loadItems 内部会回退到本地缓存。
      if (okIdx.isNotEmpty && fail == null) await _loadItems();
    } finally {
      if (mounted) setState(() => _deleting = false);
    }
  }

  /// 移除本地条目并重建按全局索引存储的录入状态，避免删一条后索引错位串数据。
  Future<void> _removeLocalItems(Set<int> removed) async {
    final oldLen = _allItems.length;
    final savedResults =
        List<String>.generate(oldLen, (i) => _results[i] ?? '');
    final savedValues = List<String>.generate(
        oldLen, (i) => _valueControllers[i]?.text ?? _allItems[i].value);
    final savedRemarks = List<String>.generate(
        oldLen, (i) => _remarkControllers[i]?.text ?? _allItems[i].remark);
    // 删除前先记下这些行的稳定标识，用来清理离线队列里未补传的 job。
    final removedKeys = <String>[
      for (var i = 0; i < oldLen; i++)
        if (removed.contains(i)) _allItems[i].seqText,
    ];
    for (final c in _valueControllers.values) {
      c.dispose();
    }
    for (final c in _remarkControllers.values) {
      c.dispose();
    }
    _results.clear();
    _valueControllers.clear();
    _remarkControllers.clear();

    final next = <XjItem>[];
    final newIndex = <int, int>{};
    for (var i = 0; i < oldLen; i++) {
      if (removed.contains(i)) continue;
      newIndex[i] = next.length;
      next.add(_allItems[i]);
    }
    _allItems = next;
    for (final e in newIndex.entries) {
      final oi = e.key;
      final ni = e.value;
      if (savedResults[oi].isNotEmpty) _results[ni] = savedResults[oi];
      _valueControllers[ni] = TextEditingController(text: savedValues[oi]);
      _remarkControllers[ni] = TextEditingController(text: savedRemarks[oi]);
    }
    await _store?.saveItems(
        widget.contractor, widget.plan.formName, widget.plan.cycle, next);
    // 离线队列里这些行未补传的录入 job 一并移除，避免自动同步把已删记录写回。
    final store = _store;
    if (store != null) {
      final taskNo = _taskNoController.text;
      for (final key in removedKeys) {
        await store.removeSync('$taskNo|$key');
      }
    }
    if (mounted) {
      _applyItemFilter();
      _refreshOfflineState();
    }
  }

  void _showMsg(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  @override
  Widget build(BuildContext context) {
    final plan = widget.plan;
    return Stack(
      children: [
        Scaffold(
      backgroundColor: _kPageBg,
      appBar: AppBar(
        title: const Text('巡检录入', style: TextStyle(fontSize: 17)),
        actions: [
          IconButton(
            icon: const Icon(Icons.logout),
            tooltip: '退出登录',
            onPressed: () => unawaited(_logout(context)),
          ),
        ],
      ),
      body: SingleChildScrollView(
        padding: EdgeInsets.only(
          left: 16,
          top: 16,
          right: 16,
          // 底部预留系统导航栏（返回/主页/多任务）安全区，
          // 避免滚到底时「提交巡检」按钮被快捷按钮遮住。
          bottom: MediaQuery.of(context).viewPadding.bottom + 16,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _buildInfoCard(plan),
            if (_currentUser != null &&
                (_currentUser!.name.isNotEmpty ||
                    _currentUser!.workNo.isNotEmpty)) ...[
              const SizedBox(height: 10),
              _buildCurrentUserCard(_currentUser!),
            ],
            if (_error != null) ...[
              const SizedBox(height: 12),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: const Color(0xFFFFF1F0),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: const Color(0xFFFFCCC7)),
                ),
                child: Text(_error!,
                    style: const TextStyle(fontSize: 12, color: Colors.red)),
              ),
            ],
            if (_offline || _pendingCount > 0 || _pendingStatusCount > 0) ...[
              const SizedBox(height: 12),
              _buildOfflineBanner(),
            ],
            const SizedBox(height: 18),
            _buildItemStats(),
            const SizedBox(height: 16),
            _label('搜索巡检点'),
            TextField(
              controller: _searchController,
              decoration: _decoration('请输入'),
              onChanged: _onSearch,
            ),
            const SizedBox(height: 8),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: const Color(0xFFFFF7D6),
                borderRadius: BorderRadius.circular(8),
              ),
              child: const Text(
                '备注：点检项较多时，可用上方搜索框按备注筛选，或用下方分页切换查看；每页录入后会自动保存。',
                style: TextStyle(fontSize: 12, color: Colors.black87),
              ),
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(child: _label('点检表')),
                // 只有确实检出重复项时才显示清理入口。
                if (_duplicateGroups().isNotEmpty)
                  TextButton.icon(
                    onPressed: _deleting
                        ? null
                        : () => unawaited(_showDuplicateDialog()),
                    icon: const Icon(Icons.delete_outline, size: 16),
                    label: const Text('清理重复项',
                        style: TextStyle(fontSize: 12)),
                  ),
              ],
            ),
            _buildPager(),
            const SizedBox(height: 8),
            _buildItemTable(),
            const SizedBox(height: 8),
            _buildPager(),
            const SizedBox(height: 20),
            _buildImageSection(),
            const SizedBox(height: 16),
            _label('异常摘要'),
            TextField(
              controller: _summaryController,
              maxLines: 3,
              decoration: _decoration('请输入'),
            ),
            const SizedBox(height: 24),
            SizedBox(
              width: double.infinity,
              height: 46,
              child: FilledButton(
                onPressed: _submitting ? null : _submit,
                child: Text(_submitting ? '提交中…' : '提交巡检'),
              ),
            ),
            const SizedBox(height: 16),
          ],
        ),
      ),
        ),
        // 点击「提交巡检」先盖「正在校验数据」蒙版。
        if (_submitChecking) const _SubmitCheckingOverlay(),
        // 手动「立即同步」期间盖住整页，防止重复点击并给出明确反馈。
        if (_showSyncOverlay) const _SyncingOverlay(),
        // 删除期间盖住整页，防止重复点击；文案随单条/批量删除区分。
        if (_deleting)
          Positioned.fill(
            child: AbsorbPointer(
              absorbing: true,
              child: ColoredBox(
                color: Color(0x33000000),
                child: Center(
                  child: Card(
                    child: Padding(
                      padding: EdgeInsets.symmetric(horizontal: 24, vertical: 20),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          CircularProgressIndicator(),
                          SizedBox(height: 12),
                          Text(_deleteOverlayText,
                              style: TextStyle(fontSize: 13)),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  /// 离线 / 待同步提示条：告知数据已存本地，联网后自动或手动补传。
  /// 全屏预览已上传图片：本地大图优先，支持左右切换 / 点背景或关闭按钮退出。
  void _previewImage(int initialIndex) {
    if (_uploadedImages.isEmpty) return;
    int index = initialIndex;
    showDialog<void>(
      context: context,
      barrierColor: Colors.black,
      builder: (_) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          final img = _uploadedImages[index];
          final Widget bigImage = img.localPath != null
              ? Image.file(File(img.localPath!), fit: BoxFit.contain)
              : Image.network(
                  img.previewUrl.startsWith('http')
                      ? img.previewUrl
                      : 'https://${AppConfig.host}${img.previewUrl}',
                  fit: BoxFit.contain,
                  errorBuilder: (_, __, ___) => const Icon(
                      Icons.broken_image_outlined,
                      color: Colors.white,
                      size: 64),
                );
          return Stack(
            children: [
              // 背景：点击任意空白处关闭（图片用 IgnorePointer 让点击穿透）。
              Positioned.fill(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => Navigator.of(ctx).pop(),
                  child: const SizedBox.expand(),
                ),
              ),
              Positioned.fill(
                child: IgnorePointer(child: Center(child: bigImage)),
              ),
              // 顶部：序号 + 关闭。
              Positioned(
                top: 40,
                left: 0,
                right: 0,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(left: 16),
                      child: Text('${index + 1} / ${_uploadedImages.length}',
                          style: const TextStyle(color: Colors.white, fontSize: 16)),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close, color: Colors.white, size: 28),
                      onPressed: () => Navigator.of(ctx).pop(),
                    ),
                  ],
                ),
              ),
              // 左右切换（多张时）。
              if (_uploadedImages.length > 1) ...[
                Positioned(
                  left: 8,
                  top: 0,
                  bottom: 0,
                  child: Center(
                    child: GestureDetector(
                      onTap: () => setDialogState(() =>
                          index = (index - 1 + _uploadedImages.length) %
                              _uploadedImages.length),
                      child: Container(
                        padding: const EdgeInsets.all(10),
                        decoration: const BoxDecoration(
                            color: Color(0x88000000), shape: BoxShape.circle),
                        child: const Icon(Icons.chevron_left,
                            color: Colors.white, size: 30),
                      ),
                    ),
                  ),
                ),
                Positioned(
                  right: 8,
                  top: 0,
                  bottom: 0,
                  child: Center(
                    child: GestureDetector(
                      onTap: () => setDialogState(() =>
                          index = (index + 1) % _uploadedImages.length),
                      child: Container(
                        padding: const EdgeInsets.all(10),
                        decoration: const BoxDecoration(
                            color: Color(0x88000000), shape: BoxShape.circle),
                        child: const Icon(Icons.chevron_right,
                            color: Colors.white, size: 30),
                      ),
                    ),
                  ),
                ),
              ],
            ],
          );
        },
      ),
    );
  }

  /// 异常图片上传区：按钮 + 已上传缩略图（可点击预览、可删除）。
  Widget _buildImageSection() => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _label('异常图片上传'),
          Row(
            children: [
              OutlinedButton.icon(
                onPressed: _uploadingImage ? null : _onPickImagesTap,
                icon: const Icon(Icons.image_outlined),
                label: Text(_uploadingImage ? '上传中…' : '图片上传'),
              ),
              const SizedBox(width: 12),
              if (_uploadingImage)
                const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              else
                Text('已上传 ${_uploadedImages.length} 张',
                    style: const TextStyle(fontSize: 12, color: _kTextSub)),
            ],
          ),
          if (_uploadedImages.isNotEmpty) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (var i = 0; i < _uploadedImages.length; i++)
                  Stack(
                    children: [
                      GestureDetector(
                        onTap: () => _previewImage(i),
                        child: ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        // 优先显示本地缩略图：previewUrl（/ossFileHandle）需要
                        // 登录态 Cookie，Image.network 不带 Cookie 会被重定向到
                        // 登录页（HTML），Flutter 解码 HTML 才报 DecodeException。
                        child: _uploadedImages[i].localPath != null
                            ? Image.file(
                                File(_uploadedImages[i].localPath!),
                                width: 72,
                                height: 72,
                                fit: BoxFit.cover,
                                errorBuilder: (_, __, ___) => Container(
                                  width: 72,
                                  height: 72,
                                  color: _kLine,
                                  child: const Icon(Icons.broken_image_outlined,
                                      color: _kTextSub),
                                ),
                              )
                            : Image.network(
                                _uploadedImages[i].previewUrl.startsWith('http')
                                    ? _uploadedImages[i].previewUrl
                                    : 'https://${AppConfig.host}${_uploadedImages[i].previewUrl}',
                                width: 72,
                                height: 72,
                                fit: BoxFit.cover,
                                errorBuilder: (_, __, ___) => Container(
                                  width: 72,
                                  height: 72,
                                  color: _kLine,
                                  child: const Icon(Icons.broken_image_outlined,
                                      color: _kTextSub),
                                ),
                              ),
                        ),
                      ),
                      Positioned(
                        top: 2,
                        right: 2,
                        child: GestureDetector(
                          onTap: () =>
                              setState(() => _uploadedImages.removeAt(i)),
                          child: Container(
                            decoration: const BoxDecoration(
                              color: Color(0xCC000000),
                              shape: BoxShape.circle,
                            ),
                            child: const Icon(Icons.close,
                                size: 16, color: Colors.white),
                          ),
                        ),
                      ),
                    ],
                  ),
              ],
            ),
          ],
          const SizedBox(height: 4),
          const Text('异常图片会随审批表单一起提交',
              style: TextStyle(fontSize: 12, color: _kTextSub)),
        ],
      );

  Widget _buildOfflineBanner() => Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: _offline ? const Color(0xFFFFF7E6) : const Color(0xFFE6F4FF),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
              color: _offline ? const Color(0xFFFFE0A6) : const Color(0xFF91CAFF)),
        ),
        child: Row(
          children: [
            Icon(
              _offline ? Icons.cloud_off : Icons.cloud_sync,
              size: 18,
              color: _offline ? _kTodo : _kPrimary,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                _syncing
                    ? '正在同步 $_pendingCount 条数据…'
                    : _offline
                        ? '离线录入中，$_pendingCount 条待联网同步（数据已存本地）'
                        : '$_pendingCount 条待同步，联网后自动上传',
                style: const TextStyle(fontSize: 12, color: Color(0xFF4E5969)),
              ),
            ),
            if (_pendingCount + _pendingStatusCount > 0 && !_syncing)
              TextButton(
                onPressed: _syncNow,
                child: const Text('立即同步'),
              ),
          ],
        ),
      );

  Widget _buildInfoCard(PlanRow plan) => Container(
        width: double.infinity,
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: _kLine),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(plan.formName,
                      maxLines: 2,
                      style: const TextStyle(
                          fontSize: 15, fontWeight: FontWeight.bold)),
                ),
                const SizedBox(width: 8),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                  decoration: BoxDecoration(
                    color: (plan.isDone ? _kDone : _kTodo).withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(plan.status,
                      style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: plan.isDone ? _kDone : _kTodo)),
                ),
              ],
            ),
            const SizedBox(height: 14),
            _infoRow('承包商', widget.contractor),
            _infoRow('巡检周期', plan.cycle),
            _infoRow('巡检时间', plan.range.display),
            _infoRow('巡检任务例行编号', _taskNoController.text),
          ],
        ),
      );

  /// 当前登录人（宜搭 window.loginUser 解析），供点检人/工号自动带入参考。
  Widget _buildCurrentUserCard(YidaUser u) {
    final parts = <String>[];
    if (u.name.isNotEmpty) parts.add(u.name);
    if (u.workNo.isNotEmpty) parts.add('工号 ${u.workNo}');
    if (u.dept.isNotEmpty) parts.add(u.dept);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: const Color(0xFFE6F4FF),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xFF91C5FF)),
      ),
      child: Row(
        children: [
          const Icon(Icons.person_outline,
              size: 18, color: Color(0xFF1677FF)),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              '当前点检人：${parts.join(' · ')}',
              style: const TextStyle(
                  fontSize: 12.5,
                  color: Color(0xFF0958D9),
                  fontWeight: FontWeight.w500),
            ),
          ),
        ],
      ),
    );
  }

  Widget _infoRow(String k, String v) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 118,
              child: Text(k,
                  style: const TextStyle(fontSize: 12, color: _kTextSub)),
            ),
            Expanded(
                child: Text(v,
                    style: const TextStyle(fontSize: 12.5),
                    overflow: TextOverflow.ellipsis,
                    maxLines: 3)),
          ],
        ),
      );

  /// 点检项统计：巡检数 / 已完成数 / 未完成数。
  /// 对齐宜搭 DoAndNodo(datas)：逐行看 radioField_mspsk6g5，
  /// 有值=已完成；undefined/null/''=未完成（XjItem.completed 已按此实现）。
  Widget _buildItemStats() {
    final total = _allItems.length;
    // 对齐 main.js DoAndNodo：本行选了点检结果就算已完成；
    // 历史记录用「结果/点检人/点检时间任一非空」兜底（见 XjItem.completed）。
    // 与 _isDone / _filteredItems 共用同一口径，保证「点统计→列表」完全一致。
    final done = _allItems.where(_isDone).length;
    final todo = total - done;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 6),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: _kLine),
      ),
      child: Column(
        children: [
          Row(
            children: [
              _itemStatTile('巡检数', total, _kPrimary),
              _itemStatDivider(),
              _itemStatTile('已完成', done, _kDone),
              _itemStatDivider(),
              _itemStatTile('未完成', todo, _kTodo),
            ],
          ),
          const SizedBox(height: 6),
          // 与宜搭页面 textField_mt6neun1 的值格式一致；仅 App 内展示，
          // 状态表 textField_mt3s3un7 由宜搭审批流程走完后自行修改。
          Text(
            _itemFilter == '全部'
                ? '未完成:$todo，已完成:$done'
                : '未完成:$todo，已完成:$done（当前仅显示$_itemFilter）',
            style: const TextStyle(fontSize: 11, color: _kTextSub),
          ),
        ],
      ),
    );
  }

  /// 统计卡片可点击：巡检数=显示全部，已完成/未完成=过滤点检表。
  Widget _itemStatTile(String label, int count, Color color) {
    final filter = label == '巡检数' ? '全部' : label;
    final selected = _itemFilter == filter;
    return Expanded(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => _setItemFilter(filter),
        child: Container(
          margin: const EdgeInsets.symmetric(horizontal: 4),
          padding: const EdgeInsets.symmetric(vertical: 5),
          decoration: BoxDecoration(
            color: selected ? color.withValues(alpha: 0.10) : Colors.transparent,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
                color: selected ? color.withValues(alpha: 0.45) : Colors.transparent),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('$count',
                  style: TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.bold,
                      color: color)),
              const SizedBox(height: 2),
              Text(label,
                  style: TextStyle(
                      fontSize: 12,
                      color: selected ? color : _kTextSub,
                      fontWeight: selected ? FontWeight.w600 : FontWeight.normal)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _itemStatDivider() => Container(
        width: 1,
        height: 30,
        color: _kLine,
      );

  Widget _label(String text) => Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Text(text,
            style: const TextStyle(
                fontSize: 14, fontWeight: FontWeight.w600, color: Colors.black87)),
      );

  InputDecoration _decoration(String hint) => InputDecoration(
        hintText: hint,
        filled: true,
        fillColor: Colors.white,
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(8),
            borderSide: const BorderSide(color: _kLine)),
        enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(8),
            borderSide: const BorderSide(color: _kLine)),
      );

  /// 点检结果对应的主题色：正常绿 / 异常红 / 不存在橙 / 其他蓝。
  Color _resultColor(String r) {
    switch (r) {
      case '正常':
        return _kDone;
      case '异常':
        return const Color(0xFFF53F3F);
      case '不存在':
        return _kTodo;
      case '其他':
        return _kPrimary;
      default:
        return _kTextSub;
    }
  }

  Widget _buildItemTable() {
    if (_loadingItems) {
      return const Center(
          child: Padding(
              padding: EdgeInsets.all(24), child: CircularProgressIndicator()));
    }
    if (_visibleItems.isEmpty) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(vertical: 28),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: _kLine),
        ),
        child: Column(
          children: [
            Icon(Icons.search_off, size: 36, color: Colors.grey.shade300),
            const SizedBox(height: 10),
            const Text('未查询到点检项',
                style: TextStyle(fontSize: 13, color: _kTextSub)),
            const SizedBox(height: 4),
            const Text('请检查巡检单名称与电站配置',
                style: TextStyle(fontSize: 11, color: _kTextSub)),
          ],
        ),
      );
    }
    // 只构建当前页的卡片；序号仍用 _allItems 的全局索引，分页不打断录入状态。
    return Column(
      children: _pageItems
          .map((it) => _buildItemCard(it, _allItems.indexOf(it)))
          .toList(),
    );
  }

  /// 单个点检项卡片：序号徽章 + 标题 + 标准/系统/方式 + 点检信息 + 结果 + 值/备注。
  Widget _buildItemCard(XjItem it, int idx) {
    final result = _results[idx] ?? '';
    final done = result.isNotEmpty || it.isInspected;
    final badgeColor = result.isNotEmpty ? _resultColor(result) : _kPrimary;
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: _kLine),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.03),
            blurRadius: 10,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 26,
                  height: 26,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: badgeColor.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text('${idx + 1}',
                      style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                          color: badgeColor)),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // 标题用功能位置（无功能位置时回退电站）。
                      // 「点检标准详细描述」不在标题区重复展示，统一放到信息块里、
                      // 紧跟「点检方式」下面，与宜搭 main.js 逐行字段顺序一致。
                      Text(
                        it.location.isNotEmpty
                            ? it.location
                            : yidaText(it.data['textField_wvarbz4']),
                        style: const TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                            height: 1.35),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 6),
                if (done)
                  Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 7, vertical: 3),
                    decoration: BoxDecoration(
                      color: _kDone.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Text('已点检',
                        style: TextStyle(
                            fontSize: 10,
                            color: _kDone,
                            fontWeight: FontWeight.w600)),
                  ),
                // 重置按钮：已录入的临时表记录可重置回未巡检；
                // 原始表标准定义记录无临时表数据，不显示（绝不能删）。
                // 用 canReset（fromTemp 或带录入痕迹 + 有 formInstId）判定，
                // 兼容 completed 字段差异导致的 fromTemp 丢失。
                if (it.canReset)
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: _deleting
                        ? null
                        : () => unawaited(_confirmResetOne(it)),
                    child: Padding(
                      padding: const EdgeInsets.only(left: 8, top: 2),
                      child: Icon(Icons.restart_alt,
                          size: 18, color: Colors.orange.shade600),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 10),
            _buildItemMeta(it),
            if (it.isInspected) ...[
              const SizedBox(height: 8),
              _buildInspectInfo(it),
            ],
            const SizedBox(height: 12),
            const Text('点检结果',
                style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: Color(0xFF4E5969))),
            const SizedBox(height: 7),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: ['正常', '异常', '不存在', '其他']
                  .map((r) => _resultChip(idx, r))
                  .toList(),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller:
                        _valueControllers[idx] ?? TextEditingController(),
                    decoration: _labeledDecoration('测量值', '请输入'),
                    onChanged: (_) => _queueSync(idx),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: TextField(
                    controller:
                        _remarkControllers[idx] ?? TextEditingController(),
                    decoration: _labeledDecoration('备注', '请输入'),
                    onChanged: (_) => _queueSync(idx),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  /// 单条点检项的标准信息块：对齐宜搭 main.js 每条数据拼接的展示内容。
  /// 字段与顺序（序号即左侧徽章 ${idx + 1}，其余与 JS 逐行一致）：
  /// 电站 / 系统 / 机组 / 厂房 / 功能位置 / 位置描述 / 标准参考值 /
  /// 点检方式 / 点检标准详细描述 / 防造假旋转门。
  Widget _buildItemMeta(XjItem it) {
    final rows = <MapEntry<String, String>>[];
    void add(String label, dynamic raw) {
      final v = yidaText(raw);
      if (v.isNotEmpty) rows.add(MapEntry(label, v));
    }

    add('电站', it.data['textField_wvarbz4']);
    add('系统', it.data['textField_zaan3gp']);
    add('机组', it.data['textField_8rdpgw0']);
    add('厂房', it.data['textField_d4e0mes']);
    add('功能位置', it.data['textField_2p3w11z']);
    add('位置描述', it.data['textField_zeilek8']);
    add('标准参考值', it.data['textField_83qomil']);
    add('点检方式', it.data['textField_u9y4z3n']);
    // 兼容两种键：接口/历史数据里既可能是 textField_axcvbhn，也可能是 axcvbhn。
    add('点检标准详细描述',
        it.data['textField_axcvbhn'] ?? it.data['axcvbhn']);
    add('防造假旋转门', it.data['textField_tasvv4i']);

    if (rows.isEmpty) return const SizedBox.shrink();
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: const Color(0xFFF7F9FC),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final row in rows)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 80,
                    child: Text('${row.key}：',
                        style: const TextStyle(
                            fontSize: 12, color: _kTextSub)),
                  ),
                  Expanded(
                    child: Text(row.value,
                        style: const TextStyle(
                            fontSize: 12,
                            color: Color(0xFF4E5969),
                            height: 1.4)),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  /// 点检人 / 工号 / 时间信息条。
  Widget _buildInspectInfo(XjItem it) {
    final rows = <Widget>[];
    if (it.person.isNotEmpty) {
      rows.add(_inspectLine(Icons.person_outline, '点检人', it.person));
    }
    if (it.personNo.isNotEmpty) {
      rows.add(_inspectLine(Icons.badge_outlined, '工号', it.personNo));
    }
    if (it.inspectTime.isNotEmpty) {
      rows.add(_inspectLine(Icons.access_time, '点检时间', it.inspectTime));
    }
    if (rows.isEmpty) return const SizedBox.shrink();
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
        color: _kDone.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: _kDone.withValues(alpha: 0.15)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: rows,
      ),
    );
  }

  Widget _inspectLine(IconData icon, String k, String v) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(
          children: [
            Icon(icon, size: 13, color: _kDone),
            const SizedBox(width: 6),
            Text('$k：',
                style: const TextStyle(fontSize: 11.5, color: Color(0xFF389E0D))),
            Expanded(
              child: Text(v,
                  style: const TextStyle(
                      fontSize: 11.5, color: Color(0xFF389E0D))),
            ),
          ],
        ),
      );

  /// 点检结果选项：选中用对应语义色实心高亮，未选中灰边框。
  Widget _resultChip(int idx, String r) {
    final selected = _results[idx] == r;
    final c = _resultColor(r);
    return GestureDetector(
      onTap: () {
        setState(() => _results[idx] = r);
        _queueSync(idx); // 点检结果变化 → 同步临时表
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: selected ? c : Colors.white,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: selected ? c : _kLine),
        ),
        child: Text(r,
            style: TextStyle(
                fontSize: 12,
                color: selected ? Colors.white : _kTextSub,
                fontWeight: selected ? FontWeight.w600 : FontWeight.normal)),
      ),
    );
  }

  /// 带标签的输入框装饰（测量值 / 备注）。
  InputDecoration _labeledDecoration(String label, String hint) => InputDecoration(
        labelText: label,
        hintText: hint,
        labelStyle: const TextStyle(fontSize: 12, color: _kTextSub),
        filled: true,
        fillColor: const Color(0xFFF7F9FC),
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(8),
            borderSide: const BorderSide(color: _kLine)),
        enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(8),
            borderSide: const BorderSide(color: _kLine)),
        focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(8),
            borderSide: const BorderSide(color: _kPrimary)),
      );
}

/// 手动同步期间的「同步中」蒙版：不透明遮罩 + 转圈 + 文案，
/// 用 AbsorbPointer 吞掉点击，防止同步过程中重复点击「立即同步」。
/// 点击「提交巡检」时的全屏校验蒙版：校验数据完整性期间盖住整页，
/// AbsorbPointer 吞掉点击防重复提交。文案与「同步中」区分。
class _SubmitCheckingOverlay extends StatelessWidget {
  const _SubmitCheckingOverlay();

  @override
  Widget build(BuildContext context) {
    return Positioned.fill(
      child: AbsorbPointer(
        absorbing: true,
        child: Container(
          color: Colors.black.withValues(alpha: 0.42),
          child: Center(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 24),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(16),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.12),
                    blurRadius: 24,
                    offset: const Offset(0, 8),
                  ),
                ],
              ),
              child: const Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  CircularProgressIndicator(strokeWidth: 2.6),
                  SizedBox(height: 16),
                  Text(
                    '正在校验数据…',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: Color(0xFF1D2129),
                    ),
                  ),
                  SizedBox(height: 6),
                  Text(
                    '正在校验巡检完成情况，请稍候',
                    style: TextStyle(fontSize: 12, color: Color(0xFF86909C)),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SyncingOverlay extends StatelessWidget {
  const _SyncingOverlay();

  @override
  Widget build(BuildContext context) {
    return Positioned.fill(
      child: AbsorbPointer(
        absorbing: true,
        child: Container(
          color: Colors.black.withValues(alpha: 0.42),
          child: Center(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 24),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(16),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.12),
                    blurRadius: 24,
                    offset: const Offset(0, 8),
                  ),
                ],
              ),
              child: const Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  CircularProgressIndicator(strokeWidth: 2.6),
                  SizedBox(height: 16),
                  Text(
                    '同步中…',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: Color(0xFF1D2129),
                    ),
                  ),
                  SizedBox(height: 6),
                  Text(
                    '正在把本地数据上传到宜搭，请稍候',
                    style: TextStyle(fontSize: 12, color: Color(0xFF86909C)),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
