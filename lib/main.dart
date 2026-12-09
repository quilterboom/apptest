import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';

import 'config.dart';
import 'yida_api.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const MyApp());
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: '数字化巡检单',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF1677FF)),
        useMaterial3: true,
        fontFamily: 'Roboto',
      ),
      home: const AuthGate(),
    );
  }
}

/// 登录态门禁：有有效 Cookie 直接进表单页；否则先显示首页，点「登录」再进 WebView。
class AuthGate extends StatefulWidget {
  const AuthGate({super.key});

  @override
  State<AuthGate> createState() => _AuthGateState();
}

class _AuthGateState extends State<AuthGate> {
  bool? _loggedIn;
  bool _showLogin = false;

  @override
  void initState() {
    super.initState();
    _check();
  }

  Future<void> _check() async {
    final prefs = await SharedPreferences.getInstance();
    final csrf = prefs.getString('${AppConfig.cookieKeyPrefix}c_csrf') ??
        prefs.getString('${AppConfig.cookieKeyPrefix}tianshu_csrf_token');
    final main = prefs.getString('${AppConfig.cookieKeyPrefix}yida_user_cookie');
    if (!mounted) return;
    setState(() => _loggedIn = csrf != null && csrf.isNotEmpty && main != null && main.isNotEmpty);
  }

  void _onLoggedIn() => setState(() => _loggedIn = true);

  @override
  Widget build(BuildContext context) {
    if (_loggedIn == null) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    if (_loggedIn!) return const InspectionPage();
    return _showLogin
        ? LoginPage(
            onLoggedIn: _onLoggedIn,
            onBack: () => setState(() => _showLogin = false),
          )
        : LandingPage(onLogin: () => setState(() => _showLogin = true));
  }
}

/// 首页：未登录时显示，点「登录」才打开 WebView 登录页。
class LandingPage extends StatelessWidget {
  const LandingPage({super.key, required this.onLogin});

  final VoidCallback onLogin;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('数字化巡检单')),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.assignment, size: 72, color: Color(0xFF1677FF)),
              const SizedBox(height: 24),
              const Text(
                '2026新版承包商数字化巡检单',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 12),
              const Text(
                '请先登录宜搭，登录后即可查询未完成巡检任务、录入点检数据并提交审批。',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 14, color: Colors.grey),
              ),
              const SizedBox(height: 36),
              SizedBox(
                width: double.infinity,
                height: 48,
                child: FilledButton.icon(
                  onPressed: onLogin,
                  icon: const Icon(Icons.login),
                  label: const Text('登录', style: TextStyle(fontSize: 16)),
                ),
              ),
              const SizedBox(height: 16),
              const Text(
                '支持扫码登录 / 账号密码登录 / 钉钉 App 授权快速登录',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 12, color: Colors.grey),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 登录页：WebView 加载宜搭巡检链接，登录后提取 Cookie 存本地。
class LoginPage extends StatefulWidget {
  const LoginPage({
    super.key,
    required this.onLoggedIn,
    required this.onBack,
  });

  final VoidCallback onLoggedIn;
  final VoidCallback onBack;

  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> with WidgetsBindingObserver {
  WebViewController? _controller;
  String _hint = '请用页面内的扫码登录或账号密码登录，登录成功后自动进入巡检单';
  bool _saving = false;
  bool _loadFailed = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (WebViewPlatform.instance == null) {
      _hint = 'WebView 平台未注册，请在 Android 设备或模拟器上运行。';
      return;
    }
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setNavigationDelegate(NavigationDelegate(
        onNavigationRequest: _onNavigationRequest,
        onPageStarted: (_) {
          if (mounted && _loadFailed) setState(() => _loadFailed = false);
        },
        onPageFinished: (url) {
          debugPrint('登录页加载完成: $url');
          unawaited(_trySaveCookies());
        },
        onWebResourceError: (error) {
          // 子资源失败（例如钉钉 PC 客户端 127.0.0.1:8440 的 JSONP 探测）可忽略。
          if (error.isForMainFrame == false) return;
          debugPrint('WebView 主框架加载失败: ${error.errorCode} ${error.description}');
          if (mounted) {
            setState(() {
              _loadFailed = true;
              _hint = '页面加载失败：${error.description}（${error.errorCode}）。'
                  '请重新加载，并改用页面内的扫码登录或账号密码登录。';
            });
          }
        },
      ))
      ..loadRequest(Uri.parse(AppConfig.loginUrl));
  }

  /// 钉钉「使用 App 授权快速登录」会跳 dingtalk:// 拉起钉钉 App；
  /// Android WebView 默认自己吞掉自定义 scheme → ERR_UNKNOWN_URL_SCHEME。
  /// 正确做法：交给系统（url_launcher），WebView 侧阻止加载。
  static const List<String> _externalAppSchemes = [
    'dingtalk://',
    'alipays://',
    'alipay://',
    'intent://',
    'weixin://',
    'mqq://',
    'taobao://',
    'tbopen://',
  ];

  static bool _isExternalAppUrl(String lower) =>
      _externalAppSchemes.any(lower.startsWith);

  /// 钉钉 PC 客户端会在本机 8440~8443 端口起本地服务（check_state / open_link）。
  /// 手机上无该服务，但 open_link 的 targetUrl 是真正要打开的授权确认页。
  static bool _isLocalDingtalkPort(String lower) =>
      lower.contains('127.0.0.1:844') || lower.contains('localhost:844');

  Future<NavigationDecision> _onNavigationRequest(
      NavigationRequest request) async {
    final url = request.url;
    final lower = url.toLowerCase();

    if (_isExternalAppUrl(lower)) {
      debugPrint('拉起外部 App: $url');
      final ok = await _launchExternal(url);
      if (mounted) {
        setState(() {
          _hint = ok
              ? '已打开钉钉，请在钉钉里确认登录，然后切回本 App；'
                  '页面会自动完成授权并进入巡检单。'
              : '未检测到钉钉 App，请改用页面内的扫码登录或账号密码登录。';
        });
      }
      // WebView 不自己加载该 scheme，但页面保持存活，继续轮询授权结果。
      return NavigationDecision.prevent;
    }

    if (_isLocalDingtalkPort(lower)) {
      final target = _extractTargetUrl(url);
      if (target != null) await _launchExternal(target);
      return NavigationDecision.prevent;
    }

    // 其它未知自定义协议（blob:/data:/javascript: 等）WebView 无法处理，静默阻止。
    if (!lower.startsWith('http://') && !lower.startsWith('https://')) {
      return NavigationDecision.prevent;
    }
    return NavigationDecision.navigate;
  }

  Future<bool> _launchExternal(String url) async {
    try {
      return await launchUrl(
        Uri.parse(url),
        mode: LaunchMode.externalApplication,
      );
    } catch (e) {
      debugPrint('拉起外部 App 失败: $e');
      return false;
    }
  }

  /// open_link 的 targetUrl 可能被 URL 编码 1~2 次。
  static String? _extractTargetUrl(String url) {
    try {
      String t = Uri.parse(url).queryParameters['targetUrl'] ?? '';
      for (var i = 0; i < 2 && !t.startsWith('http'); i++) {
        t = Uri.decodeComponent(t);
      }
      return t.startsWith('http') ? t : null;
    } catch (_) {
      return null;
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// 从钉钉 App 授权完切回前台时，主动复查一次 Cookie：
  /// 避免 WebView 在后台被冻结、页面轮询没来得及触发 SSO 回填。
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_trySaveCookies());
    }
  }

  Future<void> _trySaveCookies() async {
    if (_saving) return;
    _saving = true;
    try {
      final manager = WebViewCookieManager();
      final found = <String, WebViewCookie>{};
      for (final domain in [
        Uri.parse('https://lixjap.aliwork.com/'),
        Uri.parse('https://aliwork.com/'),
        Uri.parse('https://dingtalk.com/'),
      ]) {
        final cookies = await manager.getCookies(domain: domain);
        for (final c in cookies) {
          if (AppConfig.wantedCookies.contains(c.name)) {
            found.putIfAbsent(c.name, () => c);
          }
        }
      }
      final csrf = found['c_csrf'] ?? found['tianshu_csrf_token'];
      final main = found['yida_user_cookie'];
      if (csrf == null || main == null || main.value.isEmpty) {
        if (mounted) setState(() => _hint = '等待登录完成（尚未获取到登录态）…');
        return;
      }
      final prefs = await SharedPreferences.getInstance();
      for (final e in found.entries) {
        await prefs.setString('${AppConfig.cookieKeyPrefix}${e.key}', e.value.value);
      }
      if (!mounted) return;
      setState(() => _hint = '登录成功，正在进入巡检单…');
      await Future.delayed(const Duration(milliseconds: 400));
      widget.onLoggedIn();
    } catch (e) {
      debugPrint('提取 Cookie 失败: $e');
      if (mounted) setState(() => _hint = '提取登录态失败，请下拉刷新重试');
    } finally {
      _saving = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          onPressed: widget.onBack,
        ),
        title: const Text('登录宜搭'),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            onPressed: () => controller?.reload(),
          ),
        ],
      ),
      body: Column(
        children: [
          Container(
            width: double.infinity,
            color: _loadFailed ? const Color(0xFFFFF1F0) : const Color(0xFFE6F4FF),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            child: Row(
              children: [
                Expanded(child: Text(_hint, style: const TextStyle(fontSize: 13))),
                if (_loadFailed)
                  TextButton(
                    onPressed: () =>
                        _controller?.loadRequest(Uri.parse(AppConfig.loginUrl)),
                    child: const Text('重新加载'),
                  ),
              ],
            ),
          ),
          Expanded(
            child: controller == null
                ? Center(child: Padding(padding: const EdgeInsets.all(24), child: Text(_hint, textAlign: TextAlign.center)))
                : SafeArea(top: false, child: WebViewWidget(controller: controller)),
          ),
        ],
      ),
    );
  }
}

/// 主巡检单页面。
class InspectionPage extends StatefulWidget {
  const InspectionPage({super.key});

  @override
  State<InspectionPage> createState() => _InspectionPageState();
}

class _InspectionPageState extends State<InspectionPage> {
  late final YidaApi _api;
  String? _error;

  // 顶部字段
  final TextEditingController _taskNoController = TextEditingController();
  String _contractor = '创世纪';
  String? _selectedForm;
  String _cycle = '--';
  String _dateRange = '--';

  // 未完成巡检单列表
  List<XjStatus> _unfinished = [];
  String? _selectedStatusId;

  // 点检表
  final TextEditingController _searchController = TextEditingController();
  List<XjItem> _allItems = [];
  List<XjItem> _visibleItems = [];
  final Map<int, String> _results = {}; // index -> 点检结果
  final Map<int, TextEditingController> _valueControllers = {};
  final Map<int, TextEditingController> _remarkControllers = {};
  final TextEditingController _summaryController = TextEditingController();

  bool _loadingStatus = false;
  bool _loadingItems = false;
  bool _submitting = false;

  @override
  void initState() {
    super.initState();
    _initApi();
  }

  Future<void> _initApi() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _api = YidaApi(prefs)..init();
      _taskNoController.text = _generateTaskNo();
    } catch (e) {
      setState(() => _error = e.toString());
    }
  }

  /// 生成宜搭风格巡检编号：随机串 + yyyyMMdd。
  String _generateTaskNo() {
    const chars = '0123456789ABCDEF';
    final rnd = DateTime.now().microsecondsSinceEpoch;
    final sb = StringBuffer();
    for (var i = 0; i < 32; i++) {
      sb.write(chars[(rnd >> (i % 16)) & 0xF]);
    }
    final now = DateTime.now();
    final date = '${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}';
    return sb.toString() + date;
  }

  @override
  void dispose() {
    _taskNoController.dispose();
    _searchController.dispose();
    _summaryController.dispose();
    for (final c in _valueControllers.values) { c.dispose(); }
    for (final c in _remarkControllers.values) { c.dispose(); }
    super.dispose();
  }

  /// 刷新：拉取状态表 → 筛选当前承包商/未完成/当日 → 填充列表。
  Future<void> _refreshStatus() async {
    if (_error != null) return;
    setState(() => _loadingStatus = true);
    try {
      final all = await _api.fetchAllStatus();
      final now = DateTime.now();
      final todayStart = DateTime(now.year, now.month, now.day).millisecondsSinceEpoch;
      final list = all.where((s) {
        if (s.contractor != _contractor) return false;
        if (s.status != '未完成') return false;
        if (s.startTs == 0 || s.endTs == 0) return false;
        final endOfDay = DateTime.fromMillisecondsSinceEpoch(s.endTs);
        final endExclusive = DateTime(endOfDay.year, endOfDay.month, endOfDay.day)
            .add(const Duration(days: 1))
            .millisecondsSinceEpoch;
        return todayStart >= s.startTs && todayStart < endExclusive;
      }).toList();
      setState(() => _unfinished = list);
    } catch (e) {
      setState(() => _error = '刷新失败：$e');
    } finally {
      setState(() => _loadingStatus = false);
    }
  }

  /// 点击表格行的「选择」：回填主表字段 + 加载点检项。
  Future<void> _pickStatus(XjStatus s) async {
    setState(() {
      _selectedStatusId = s.formInstId;
      _taskNoController.text = s.xjNum;
      _selectedForm = s.formName;
      _cycle = s.cycle.isEmpty ? '--' : s.cycle;
      _dateRange = '${_fmtYMD(s.startTs)} ~ ${_fmtYMD(s.endTs)}';
    });
    await _loadItems(s);
  }

  String _fmtYMD(int ts) {
    if (ts == 0) return '';
    final d = DateTime.fromMillisecondsSinceEpoch(ts);
    return '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
  }

  /// 加载点检项：原始表 + 临时表合并。
  Future<void> _loadItems(XjStatus s) async {
    setState(() => _loadingItems = true);
    try {
      final raw = await _api.fetchRawItems(
        baseName: s.baseName,
        station: s.powerStation,
      );
      final temp = await _api.fetchTempItems(
        fullFormName: s.formName,
        contractor: s.contractor,
        startTs: s.startTs,
        endTs: s.endTs,
        xjNum: s.xjNum,
      );
      final merged = _api.mergeItems(raw, temp);
      _results.clear();
      _valueControllers.clear();
      _remarkControllers.clear();
      for (var i = 0; i < merged.length; i++) {
        final it = merged[i];
        if (it.result.isNotEmpty) _results[i] = it.result;
        _valueControllers[i] = TextEditingController(text: it.value);
        _remarkControllers[i] = TextEditingController(text: it.remark);
      }
      setState(() {
        _allItems = merged;
        _visibleItems = merged;
      });
    } catch (e) {
      setState(() => _error = '加载点检项失败：$e');
    } finally {
      setState(() => _loadingItems = false);
    }
  }

  /// 搜索巡检点（前端模糊匹配拼接文本）。
  void _onSearch(String keyword) {
    final key = keyword.trim();
    setState(() {
      _visibleItems = key.isEmpty
          ? _allItems
          : _allItems.where((it) => it.seqText.contains(key)).toList();
    });
  }

  /// 提交：逐条保存临时表 + 发起审批流程。
  Future<void> _submit() async {
    if (_selectedStatusId == null) {
      _showMsg('请先选择一条巡检表单');
      return;
    }
    final s = _unfinished.firstWhere((x) => x.formInstId == _selectedStatusId);
    setState(() => _submitting = true);
    try {
      for (var i = 0; i < _allItems.length; i++) {
        final it = _allItems[i];
        final data = Map<String, dynamic>.from(it.data);
        data['radioField_msvihlap'] = _results[i] ?? '';
        data['textField_msvihlaq'] = _valueControllers[i]?.text ?? '';
        data['textField_msvihlar'] = _remarkControllers[i]?.text ?? '';
        data['textField_msps6l9f'] = s.xjNum;
        data['selectField_msps6l9b'] = s.formName;
        data['radioField_msps6l9c'] = s.contractor;
        data['radioField_msps6l9e'] = s.cycle;
        if (it.formInstId.isEmpty) {
          await _api.saveTempItem(data);
        } else {
          await _api.updateTempItem(it.formInstId, data);
        }
      }
      _showMsg('已保存 ${_allItems.length} 条巡检条目。审批流程提交需调用 startInstance（见报告）。');
    } catch (e) {
      _showMsg('提交失败：$e');
    } finally {
      setState(() => _submitting = false);
    }
  }

  void _showMsg(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  @override
  Widget build(BuildContext context) {
    if (_error != null) {
      return Scaffold(
        appBar: AppBar(title: const Text('数字化巡检单')),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Text(_error!, textAlign: TextAlign.center),
              const SizedBox(height: 16),
              FilledButton(onPressed: _initApi, child: const Text('重试')),
            ]),
          ),
        ),
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text('2026新版承包商数字化巡检单'),
        actions: [
          IconButton(
            icon: const Icon(Icons.logout),
            tooltip: '退出登录',
            onPressed: () async {
              final prefs = await SharedPreferences.getInstance();
              final keys = prefs.getKeys()
                  .where((k) => k.startsWith(AppConfig.cookieKeyPrefix))
                  .toList();
              for (final k in keys) {
                await prefs.remove(k);
              }
              if (!context.mounted) return;
              Navigator.of(context).pushReplacement(
                MaterialPageRoute(builder: (_) => const AuthGate()),
              );
            },
          ),
        ],
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _label('巡检任务例行编号'),
            TextField(controller: _taskNoController, decoration: _decoration('')),
            const SizedBox(height: 16),

            _label('承包商选择', required: true),
            Wrap(
              spacing: 8,
              runSpacing: 0,
              children: AppConfig.contractors.map((c) => ChoiceChip(
                label: Text(c),
                selected: _contractor == c,
                onSelected: (_) => setState(() => _contractor = c),
              )).toList(),
            ),
            const SizedBox(height: 16),

            _label('未完成的巡检表单'),
            _buildStatusTable(),
            const SizedBox(height: 8),
            InkWell(
              onTap: _refreshStatus,
              child: Text('点击刷新按钮，刷新巡检完成情况数据',
                  style: TextStyle(color: Theme.of(context).colorScheme.primary, fontSize: 13)),
            ),
            const SizedBox(height: 16),

            _label('巡检表单选择', required: true),
            DropdownButtonFormField<String>(
              initialValue: _selectedForm,
              decoration: _decoration('请选择'),
              items: _unfinished.map((s) => DropdownMenuItem(
                value: s.formName,
                child: Text(s.formName, overflow: TextOverflow.ellipsis),
              )).toList(),
              onChanged: (v) {
                final s = _unfinished.where((x) => x.formName == v).firstOrNull;
                if (s != null) _pickStatus(s);
              },
            ),
            const SizedBox(height: 12),

            _label('周期'),
            Text(_cycle, style: const TextStyle(fontSize: 14, color: Colors.grey)),
            const SizedBox(height: 4),
            const Text('按需默认为当天', style: TextStyle(fontSize: 12, color: Colors.grey)),
            const SizedBox(height: 12),

            _label('日期区间'),
            Text(_dateRange, style: const TextStyle(fontSize: 14, color: Colors.grey)),
            const SizedBox(height: 16),

            Center(
              child: FilledButton(
                onPressed: _loadingStatus ? null : _refreshStatus,
                child: Text(_loadingStatus ? '刷新中…' : '刷新'),
              ),
            ),
            const SizedBox(height: 20),

            _label('搜索巡检点'),
            TextField(
              controller: _searchController,
              decoration: _decoration('请输入'),
              onChanged: _onSearch,
            ),
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.all(8),
              color: const Color(0xFFFFF1CC),
              child: const Text(
                '备注：点检表默认不显示点检列表，请根据巡检表的备注进行搜索，展示点检列表后再进行巡检。',
                style: TextStyle(fontSize: 12, color: Colors.black87),
              ),
            ),
            const SizedBox(height: 16),

            _label('点检表'),
            _buildItemTable(),
            const SizedBox(height: 20),

            _label('异常图片上传'),
            OutlinedButton.icon(
              onPressed: () => _showMsg('图片上传功能待接入'),
              icon: const Icon(Icons.image_outlined),
              label: const Text('图片上传'),
            ),
            const Text('请在提交巡检表单后统一上传',
                style: TextStyle(fontSize: 12, color: Colors.red)),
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
              child: FilledButton(
                onPressed: _submitting ? null : _submit,
                child: Text(_submitting ? '提交中…' : '提交巡检'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _label(String text, {bool required = false}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: RichText(
        text: TextSpan(
          text: text,
          style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500, color: Colors.black87),
          children: [
            if (required)
              const TextSpan(text: ' *', style: TextStyle(color: Colors.red)),
          ],
        ),
      ),
    );
  }

  InputDecoration _decoration(String hint) => InputDecoration(
        hintText: hint,
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(4)),
      );

  Widget _buildStatusTable() {
    if (_unfinished.isEmpty) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(border: Border.all(color: Colors.grey.shade300)),
        child: const Text('暂无未完成的巡检表单，请点击刷新', style: TextStyle(color: Colors.grey)),
      );
    }
    return RadioGroup<String>(
      groupValue: _selectedStatusId,
      onChanged: (id) {
        if (id == null) return;
        final s = _unfinished.where((x) => x.formInstId == id).firstOrNull;
        if (s != null) _pickStatus(s);
      },
      child: Table(
        border: TableBorder.all(color: Colors.grey.shade300),
        columnWidths: const {
          0: FixedColumnWidth(64),
          1: FlexColumnWidth(2),
          2: FlexColumnWidth(3),
          3: FixedColumnWidth(48),
          4: FlexColumnWidth(2),
        },
        children: [
          const TableRow(children: [
            Padding(padding: EdgeInsets.all(6), child: Text('操作', style: TextStyle(fontWeight: FontWeight.bold))),
            Padding(padding: EdgeInsets.all(6), child: Text('巡检编号', style: TextStyle(fontWeight: FontWeight.bold))),
            Padding(padding: EdgeInsets.all(6), child: Text('巡检表单', style: TextStyle(fontWeight: FontWeight.bold))),
            Padding(padding: EdgeInsets.all(6), child: Text('周期', style: TextStyle(fontWeight: FontWeight.bold))),
            Padding(padding: EdgeInsets.all(6), child: Text('日期区间', style: TextStyle(fontWeight: FontWeight.bold))),
          ]),
          ..._unfinished.map((s) => TableRow(children: [
            Padding(
              padding: const EdgeInsets.all(4),
              child: Radio<String>(value: s.formInstId),
            ),
            Padding(padding: const EdgeInsets.all(6), child: Text(s.xjNum, style: const TextStyle(fontSize: 11))),
            Padding(padding: const EdgeInsets.all(6), child: Text(s.formName, style: const TextStyle(fontSize: 12))),
            Padding(padding: const EdgeInsets.all(6), child: Text(s.cycle, style: const TextStyle(fontSize: 12))),
            Padding(
              padding: const EdgeInsets.all(6),
              child: Text('${_fmtYMD(s.startTs)} ~ ${_fmtYMD(s.endTs)}', style: const TextStyle(fontSize: 10)),
            ),
          ])),
        ],
      ),
    );
  }

  Widget _buildItemTable() {
    if (_loadingItems) {
      return const Center(child: Padding(padding: EdgeInsets.all(24), child: CircularProgressIndicator()));
    }
    if (_visibleItems.isEmpty) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(border: Border.all(color: Colors.grey.shade300)),
        child: const Text('请先选择巡检表单，再搜索巡检点', style: TextStyle(color: Colors.grey)),
      );
    }
    return Column(
      children: _visibleItems.asMap().entries.map((entry) {
        final idx = _allItems.indexOf(entry.value);
        final it = entry.value;
        return Card(
          margin: const EdgeInsets.only(bottom: 8),
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('${idx + 1}. ${it.location}  ${it.description}',
                    style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500)),
                const SizedBox(height: 4),
                Text('标准：${it.standard}   系统：${it.system}   方式：${it.method}',
                    style: const TextStyle(fontSize: 12, color: Colors.grey)),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 4,
                  children: ['正常', '异常', '不存在', '其他'].map((r) => ChoiceChip(
                    label: Text(r),
                    selected: _results[idx] == r,
                    onSelected: (_) => setState(() => _results[idx] = r),
                  )).toList(),
                ),
                const SizedBox(height: 8),
                Row(children: [
                  Expanded(child: TextField(
                    controller: _valueControllers[idx] ?? TextEditingController(),
                    decoration: _decoration('值'),
                  )),
                  const SizedBox(width: 8),
                  Expanded(child: TextField(
                    controller: _remarkControllers[idx] ?? TextEditingController(),
                    decoration: _decoration('备注'),
                  )),
                ]),
              ],
            ),
          ),
        );
      }).toList(),
    );
  }
}
