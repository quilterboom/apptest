import 'dart:async';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:material_ui/material_ui.dart';

import 'config.dart';
import 'yida_api.dart';

/// 主题色（与 home_pages.dart 保持一致）。
const Color _kPrimary = Color(0xFF1677FF);
const Color _kDone = Color(0xFF16A34A);
const Color _kTodo = Color(0xFFF59E0B);
const Color _kPageBg = Color(0xFFF5F7FA);
const Color _kLine = Color(0xFFE9EDF2);
const Color _kTextSub = Color(0xFF8A94A6);

/// 选择审批人界面：校验通过后由「提交巡检」打开。
///
/// 交互（对齐宜搭流程表单 radioField_mwy8bs81 联动）：
/// - 「是否需要选择班长」选「否」→ 不带审核人，直接可发起审批；
/// - 选「是」→ 展示「班长选择」「主管选择」两个选择框；
/// - 点选择框进入人员搜索页，选中并确认后回填；
/// - 「发起审批」调用 startInstance.json 发起流程。
class ApprovalPage extends StatefulWidget {
  const ApprovalPage({
    super.key,
    required this.api,
    required this.request,
  });

  final YidaApi api;
  final ApprovalRequest request;

  @override
  State<ApprovalPage> createState() => _ApprovalPageState();
}

class _ApprovalPageState extends State<ApprovalPage> {
  /// 是否需要选择班长，默认「否」（不带审核人提交）。
  bool _needMonitor = false;
  YidaEmployee? _monitor;
  YidaEmployee? _supervisor;
  bool _submitting = false;

  void _msg(String s) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(s)));
  }

  Future<void> _pickEmployee(bool isMonitor) async {
    final picked = await Navigator.of(context).push<YidaEmployee>(
      MaterialPageRoute(
        builder: (_) => EmployeePickerPage(
          api: widget.api,
          title: isMonitor ? '选择班长' : '选择主管',
        ),
      ),
    );
    if (picked == null || !mounted) return;
    setState(() {
      if (isMonitor) {
        _monitor = picked;
      } else {
        _supervisor = picked;
      }
    });
  }

  Future<void> _startApproval() async {
    if (_submitting) return;
    // 选「是」时班长 / 主管都要选，避免发出没有审批人的流程。
    if (_needMonitor && (_monitor == null || _supervisor == null)) {
      _msg(_monitor == null ? '请先选择班长' : '请先选择主管');
      return;
    }
    setState(() => _submitting = true);
    try {
      final req = widget.request.copyWith(
        needMonitor: _needMonitor,
        monitor: _monitor,
        supervisor: _supervisor,
        clearMonitor: !_needMonitor,
        clearSupervisor: !_needMonitor,
      );
      final instId = await widget.api.startInspectionApproval(req);
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => AlertDialog(
          title: const Text('审批已发起'),
          content: Text(
            instId.isEmpty
                ? '审批流程已提交。'
                : '审批流程已提交。\n流程实例号：$instId',
          ),
          actions: [
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('知道了'),
            ),
          ],
        ),
      );
      if (mounted) {
        // 审批已发起：直接回到「巡检计划」页，不再退到巡检录入页。
        // popUntil 会把录入页一起弹出，不会走 _openPlan 的 await push 返回，
        // 也不会触发计划页的 resumed，故显式通知计划页刷新状态。
        notifyPlanDataChanged();
        Navigator.of(context).popUntil(
          (route) => route.settings.name == '/plan' || route.isFirst,
        );
      }
    } catch (e) {
      debugPrint('[Approval] 发起审批失败: $e');
      _msg('发起审批失败：$e');
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final r = widget.request;
    return Stack(
      children: [
        Scaffold(
          backgroundColor: _kPageBg,
          appBar: AppBar(title: const Text('选择审批人')),
          body: Column(
            children: [
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _buildInfoCard(r),
                      const SizedBox(height: 20),
                      const Text('是否需要选择班长',
                          style: TextStyle(
                              fontSize: 15, fontWeight: FontWeight.w600)),
                      const SizedBox(height: 4),
                      const Text('选择「否」将不带审核人直接发起审批',
                          style: TextStyle(fontSize: 12, color: _kTextSub)),
                      const SizedBox(height: 12),
                      _buildYesNo(),
                      if (_needMonitor) ...[
                        const SizedBox(height: 20),
                        const Text('审批人',
                            style: TextStyle(
                                fontSize: 15, fontWeight: FontWeight.w600)),
                        const SizedBox(height: 12),
                        _buildPickerTile(
                          label: '班长选择',
                          employee: _monitor,
                          onTap: () => _pickEmployee(true),
                        ),
                        const SizedBox(height: 12),
                        _buildPickerTile(
                          label: '主管选择',
                          employee: _supervisor,
                          onTap: () => _pickEmployee(false),
                        ),
                      ],
                      const SizedBox(height: 24),
                    ],
                  ),
                ),
              ),
              _buildBottomButton(),
            ],
          ),
        ),
        if (_submitting) const _ApprovingOverlay(),
      ],
    );
  }

  Widget _buildInfoCard(ApprovalRequest r) => Container(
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
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: _kDone.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: const Text('全部巡检完成',
                      style: TextStyle(
                          fontSize: 11,
                          color: _kDone,
                          fontWeight: FontWeight.w600)),
                ),
                const SizedBox(width: 8),
                Text('${r.doneCount} 项已完成',
                    style: const TextStyle(fontSize: 12, color: _kTextSub)),
              ],
            ),
            const SizedBox(height: 12),
            Text(r.formName,
                style: const TextStyle(
                    fontSize: 15, fontWeight: FontWeight.w600)),
            const SizedBox(height: 10),
            _infoLine('承包商', r.contractor),
            _infoLine('巡检周期', r.cycle),
            _infoLine('巡检编号', r.taskNo),
          ],
        ),
      );

  Widget _infoLine(String label, String value) => Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 68,
              child: Text(label,
                  style: const TextStyle(fontSize: 12, color: _kTextSub)),
            ),
            Expanded(
              child: Text(value,
                  style: const TextStyle(fontSize: 12, color: Color(0xFF1D2129))),
            ),
          ],
        ),
      );

  Widget _buildYesNo() => Row(
        children: [
          Expanded(child: _yesNoButton('否', false, Icons.close)),
          const SizedBox(width: 12),
          Expanded(child: _yesNoButton('是', true, Icons.check)),
        ],
      );

  Widget _yesNoButton(String text, bool value, IconData icon) {
    final selected = _needMonitor == value;
    return GestureDetector(
      onTap: () => setState(() {
        _needMonitor = value;
        if (!value) {
          _monitor = null;
          _supervisor = null;
        }
      }),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        padding: const EdgeInsets.symmetric(vertical: 14),
        decoration: BoxDecoration(
          color: selected ? _kPrimary : Colors.white,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: selected ? _kPrimary : _kLine),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 18, color: selected ? Colors.white : _kTextSub),
            const SizedBox(width: 8),
            Text(text,
                style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: selected ? Colors.white : const Color(0xFF4E5969))),
          ],
        ),
      ),
    );
  }

  Widget _buildPickerTile({
    required String label,
    required YidaEmployee? employee,
    required VoidCallback onTap,
  }) =>
      GestureDetector(
        onTap: onTap,
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
                color: employee == null ? _kLine : _kPrimary.withValues(alpha: 0.5)),
          ),
          child: Row(
            children: [
              CircleAvatar(
                radius: 20,
                backgroundColor: employee == null
                    ? _kLine
                    : _kPrimary.withValues(alpha: 0.12),
                child: employee == null
                    ? const Icon(Icons.person_add_alt,
                        size: 18, color: _kTextSub)
                    : Text(
                        employee!.name.isNotEmpty
                            ? employee!.name.substring(0, 1)
                            : '?',
                        style: const TextStyle(
                            fontSize: 16,
                            color: _kPrimary,
                            fontWeight: FontWeight.w600)),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: employee == null
                    ? Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(label,
                              style: const TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                  color: Color(0xFF1D2129))),
                          const SizedBox(height: 2),
                          const Text('点击搜索姓名或工号',
                              style:
                                  TextStyle(fontSize: 12, color: _kTextSub)),
                        ],
                      )
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Text(label,
                                  style: const TextStyle(
                                      fontSize: 11, color: _kTextSub)),
                            ],
                          ),
                          const SizedBox(height: 2),
                          Text(employee!.display,
                              style: const TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                  color: Color(0xFF1D2129))),
                          if (employee!.dept.isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.only(top: 2),
                              child: Text(employee!.dept,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                      fontSize: 11, color: _kTextSub)),
                            ),
                        ],
                      ),
              ),
              const Icon(Icons.chevron_right, size: 20, color: _kTextSub),
            ],
          ),
        ),
      );

  Widget _buildBottomButton() => Container(
        width: double.infinity,
        padding: EdgeInsets.fromLTRB(
            16, 12, 16, 12 + MediaQuery.of(context).viewPadding.bottom),
        decoration: const BoxDecoration(
          color: Colors.white,
          border: Border(top: BorderSide(color: _kLine)),
        ),
        child: SizedBox(
          width: double.infinity,
          height: 46,
          child: FilledButton.icon(
            onPressed: _submitting ? null : _startApproval,
            icon: const Icon(Icons.send, size: 18),
            label: Text(_submitting ? '发起中…' : '发起审批',
                style: const TextStyle(fontSize: 15)),
          ),
        ),
      );
}

/// 发起审批期间的全屏蒙版。
class _ApprovingOverlay extends StatelessWidget {
  const _ApprovingOverlay();

  @override
  Widget build(BuildContext context) => Positioned.fill(
        child: AbsorbPointer(
          absorbing: true,
          child: Container(
            color: Colors.black.withValues(alpha: 0.42),
            child: Center(
              child: Container(
                padding: const EdgeInsets.symmetric(
                    horizontal: 28, vertical: 24),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: const Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    CircularProgressIndicator(strokeWidth: 2.6),
                    SizedBox(height: 16),
                    Text('正在发起审批…',
                        style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                            color: Color(0xFF1D2129))),
                    SizedBox(height: 6),
                    Text('请勿退出页面',
                        style:
                            TextStyle(fontSize: 12, color: Color(0xFF86909C))),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
}

/// 人员搜索页：输入姓名或工号查询，点选后按「确认」回填。
///
/// 抓包结论：中文输入法组合过程会逐字发请求，这里加 400ms 防抖 +
/// 请求序号防旧响应覆盖，避免列表闪烁与请求量爆炸。
class EmployeePickerPage extends StatefulWidget {
  const EmployeePickerPage({
    super.key,
    required this.api,
    required this.title,
  });

  final YidaApi api;
  final String title;

  @override
  State<EmployeePickerPage> createState() => _EmployeePickerPageState();
}

class _EmployeePickerPageState extends State<EmployeePickerPage> {
  final TextEditingController _controller = TextEditingController();
  Timer? _debounce;
  int _reqSeq = 0;
  bool _loading = false;
  String? _error;
  List<YidaEmployee> _results = [];
  YidaEmployee? _selected;
  bool _searched = false;

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    super.dispose();
  }

  void _onChanged(String value) {
    _debounce?.cancel();
    final key = value.trim();
    if (key.isEmpty) {
      // 仅当确有状态需要重置时才 setState：
      // 中文输入法逐字组合会高频触发 onChanged，无条件 setState 会重建整页
      // （TextField + 列表 + 确认栏），这才是输入框卡顿的主因。
      if (_results.isNotEmpty ||
          _selected != null ||
          _searched ||
          _error != null ||
          _loading) {
        setState(() {
          _results = [];
          _loading = false;
          _error = null;
          _searched = false;
          _selected = null;
        });
      }
      return;
    }
    // 只在真有选中项或错误需要清除时 setState，避免每次按键整页重建。
    if (_selected != null || _error != null) {
      setState(() {
        _selected = null;
        _error = null;
      });
    }
    _debounce = Timer(const Duration(milliseconds: 400), () {
      unawaited(_search(key));
    });
  }

  Future<void> _search(String key) async {
    final seq = ++_reqSeq;
    if (mounted) setState(() => _loading = true);
    try {
      final list = await widget.api.searchEmployees(key);
      if (!mounted || seq != _reqSeq) return; // 已过期的结果直接丢弃
      setState(() {
        _results = list;
        _loading = false;
        _searched = true;
        _error = null;
      });
    } catch (e) {
      if (!mounted || seq != _reqSeq) return;
      debugPrint('[EmployeePicker] 搜索失败: $e');
      setState(() {
        _loading = false;
        _searched = true;
        _error = '查询失败：$e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    // 固定 viewInsets 为 0（配合 resizeToAvoidBottomInset:false）。
    // 关键：用 findAncestorWidgetOfExactType 只取祖先 MediaQuery 快照，
    // 不注册依赖；否则 build 自身订阅 MediaQuery，IME 动画每帧改
    // viewInsets 就会通知本 State 整页 rebuild（输入框弹出/收回卡顿）。
    final baseData =
        context.findAncestorWidgetOfExactType<MediaQuery>()!.data;
    return MediaQuery(
      data: baseData.copyWith(viewInsets: EdgeInsets.zero),
      child: Scaffold(
      resizeToAvoidBottomInset: false,
      backgroundColor: _kPageBg,
      appBar: AppBar(title: Text(widget.title)),
      body: Column(
        children: [
          // RepaintBoundary：键盘动画期间隔离输入框重绘，避免连带整页重画。
          RepaintBoundary(
            child: Container(
              color: Colors.white,
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
              child: TextField(
                controller: _controller,
                // 不自动聚焦：避免页面转场动画与 IME 弹起动画叠加，
                // 导致 viewport metrics 每帧更新、整页反复 layout 而卡顿。
                autofocus: false,
                textInputAction: TextInputAction.search,
                onChanged: _onChanged,
                onSubmitted: (v) {
                  _debounce?.cancel();
                  if (v.trim().isNotEmpty) unawaited(_search(v.trim()));
                },
                decoration: InputDecoration(
                  hintText: '输入姓名或工号查询',
                  hintStyle: const TextStyle(fontSize: 14, color: _kTextSub),
                  prefixIcon: const Icon(Icons.search, size: 20),
                  // 用 ValueListenableBuilder 局部刷新清除按钮：
                  // 输入时不再为它 setState 重建整个 TextField。
                  suffixIcon: ValueListenableBuilder<TextEditingValue>(
                    valueListenable: _controller,
                    builder: (_, value, __) => value.text.isEmpty
                        ? const SizedBox.shrink()
                        : IconButton(
                            icon: const Icon(Icons.clear, size: 18),
                            onPressed: () {
                              _controller.clear();
                              _onChanged('');
                            },
                          ),
                  ),
                  filled: true,
                  fillColor: const Color(0xFFF7F9FC),
                  contentPadding: const EdgeInsets.symmetric(
                      horizontal: 12, vertical: 10),
                  border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: const BorderSide(color: _kLine)),
                  enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: const BorderSide(color: _kLine)),
                  focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: const BorderSide(color: _kPrimary)),
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
          Expanded(child: _buildList()),
          _buildConfirm(),
        ],
      ),
      ),
    );
  }

  Widget _buildList() {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(_error!,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 13, color: Colors.red)),
        ),
      );
    }
    if (_results.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(_searched ? Icons.person_search : Icons.search,
                size: 44, color: _kLine),
            const SizedBox(height: 12),
            Text(
              _searched ? '未查询到相关人员，换个姓名或工号试试' : '输入姓名或工号查询人员',
              style: const TextStyle(fontSize: 13, color: _kTextSub),
            ),
          ],
        ),
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      itemCount: _results.length,
      separatorBuilder: (_, __) => const SizedBox(height: 8),
      itemBuilder: (_, i) {
        final e = _results[i];
        final selected = _selected?.id == e.id;
        return GestureDetector(
          onTap: () {
            // 选中人员后收起键盘：配合 resizeToAvoidBottomInset=false，
            // 让底部「确认」按钮露出来，避免被键盘遮挡。
            FocusScope.of(context).unfocus();
            setState(() => _selected = e);
          },
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                  color: selected ? _kPrimary : _kLine,
                  width: selected ? 1.6 : 1),
            ),
            child: Row(
              children: [
                CircleAvatar(
                  radius: 22,
                  backgroundColor: _kPrimary.withValues(alpha: 0.12),
                  child: Text(
                    e.name.isNotEmpty ? e.name.substring(0, 1) : '?',
                    style: const TextStyle(
                        fontSize: 17,
                        color: _kPrimary,
                        fontWeight: FontWeight.w600),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(e.name,
                          style: const TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                              color: Color(0xFF1D2129))),
                      const SizedBox(height: 2),
                      Text('工号：${e.id}',
                          style: const TextStyle(
                              fontSize: 11.5, color: _kTextSub)),
                      if (e.dept.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: Text(e.dept,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                  fontSize: 11.5, color: _kTextSub)),
                        ),
                    ],
                  ),
                ),
                Icon(
                  selected ? Icons.check_circle : Icons.radio_button_unchecked,
                  size: 20,
                  color: selected ? _kPrimary : _kLine,
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildConfirm() {
    // 同样不订阅 MediaQuery：这里用的是 State.context，位于上面那层
    // MediaQuery 之外，若用 MediaQuery.of 会每帧把整个 State 拉起来重建。
    final bottom = context
            .findAncestorWidgetOfExactType<MediaQuery>()
            ?.data
            .viewPadding
            .bottom ??
        0.0;
    return Container(
        width: double.infinity,
        padding: EdgeInsets.fromLTRB(16, 12, 16, 12 + bottom),
        decoration: const BoxDecoration(
          color: Colors.white,
          border: Border(top: BorderSide(color: _kLine)),
        ),
        child: SizedBox(
          width: double.infinity,
          height: 46,
          child: FilledButton(
            onPressed: _selected == null
                ? null
                : () => Navigator.of(context).pop(_selected),
            child: Text(
              _selected == null ? '请先选择人员' : '确认（${_selected!.name}）',
              style: const TextStyle(fontSize: 15),
            ),
          ),
        ),
      );
  }
}
