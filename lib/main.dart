import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';

import 'config.dart';
import 'home_pages.dart';
import 'offline_store.dart';
import 'secure_cookie_store.dart';
import 'yida_api.dart';

/// 全局导航句柄：API 层检测到登录态失效时，无 context 也能跳回登录门禁。
final GlobalKey<NavigatorState> appNavigatorKey = GlobalKey<NavigatorState>();

/// 登录态失效统一处理：清票据（含 WebView Cookie）→ 回到登录界面。
/// 不清离线缓存与待同步队列，重新登录后仍会补传本地录入的数据。
Future<void> handleAuthExpired() async {
  final store = SecureCookieStore.instance;
  final csrf = store.get('c_csrf') ?? store.get('tianshu_csrf_token');
  // Cookie 已清空说明已处理过（多个并发请求会同时报失效），避免重复跳转。
  if (csrf == null || csrf.isEmpty) return;
  // 同时清内存与 Keystore 加密后的持久化票据。
  await store.clear();
  // WebView 里还留着旧票据时必须一起清，否则重新登录会立刻「再次登录成功」。
  try {
    await WebViewCookieManager().clearCookies();
  } catch (e) {
    debugPrint('[Auth] 清理 WebView Cookie 失败: $e');
  }
  final nav = appNavigatorKey.currentState;
  if (nav == null) return;
  final ctx = appNavigatorKey.currentContext;
  final messenger = ctx == null ? null : ScaffoldMessenger.maybeOf(ctx);
  messenger?.clearSnackBars();
  nav.pushAndRemoveUntil(
    MaterialPageRoute(builder: (_) => const AuthGate()),
    (_) => false,
  );
  messenger?.showSnackBar(
    const SnackBar(content: Text('登录状态已失效，请重新登录')),
  );
}

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // 必须先解密旧票据/完成明文迁移，YidaApi.init 才能同步读到 Cookie。
  await SecureCookieStore.instance.load();
  YidaApi.onAuthExpired = handleAuthExpired;
  _startOfflineAutoSync();
  runApp(const MyApp());
}

/// 离线自动补传：App 回到前台 / 每 30 秒尝试把本地队列同步到宜搭。
/// [OfflineSync.flush] 内部会判断登录态与待同步队列，无任务时直接返回，开销极小。
Timer? _offlineSyncTimer;
AppLifecycleListener? _lifecycleListener;

void _startOfflineAutoSync() {
  // 回到前台立即补传（含从钉钉/后台切回、网络恢复后的首次前台）。
  _lifecycleListener = AppLifecycleListener(
    onResume: () => unawaited(OfflineSync.instance.flush()),
  );
  _offlineSyncTimer = Timer.periodic(const Duration(seconds: 30), (_) {
    unawaited(OfflineSync.instance.flush());
  });
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      navigatorKey: appNavigatorKey,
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

  void _check() {
    final store = SecureCookieStore.instance;
    final csrf = store.get('c_csrf') ?? store.get('tianshu_csrf_token');
    final main = store.get('yida_user_cookie');
    if (!mounted) return;
    setState(() => _loggedIn =
        csrf != null && csrf.isNotEmpty && main != null && main.isNotEmpty);
  }

  void _onLoggedIn() => setState(() => _loggedIn = true);

  @override
  Widget build(BuildContext context) {
    if (_loggedIn == null) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    if (_loggedIn!) return const ContractorHomePage();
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

  /// 从钉钉返回期间盖上「登录中」蒙版，宜搭页面留在底层但不展示。
  /// 若希望「点登录即全程蒙版」，把初值改为 true（需另配自动触发授权）。
  bool _maskVisible = false;
  bool _timedOut = false;
  Timer? _pollTimer;
  int _pollTicks = 0;
  static const int _pollMaxTicks = 60; // 1s × 60 ≈ 60s 超时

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
          // URL 的 query 里带 corpid / dtcode 免登票据，绝不打印完整 URL。
          final u = Uri.tryParse(url);
          final label = u == null ? 'invalid' : '${u.host}${u.path}';
          debugPrint('登录页加载完成: $label');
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
    // 常驻轮询：无论用哪种登录方式（扫码 / 账号密码 / 钉钉授权），
    // 只要 WebView 里的 Cookie 一齐全，就立刻盖「登录中」蒙版并进入巡检单，
    // 不让宜搭表单的渲染过程露出来。
    _startPolling();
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

  /// 登录 WebView 允许导航的域名白名单（含子域）。
  /// 业务主机 + 钉钉 SSO（login/passport）+ 阿里云/支付宝扫码登录可能的域。
  static const List<String> _allowedHosts = [
    'aliwork.com', // 业务主机 lixjap.aliwork.com 及宜搭其它子域
    'dingtalk.com', // login.dingtalk.com / passport.dingtalk.com 等 SSO
    'dingtalk.net',
    'alibaba.com',
    'alipay.com', // 支付宝扫码登录
    'taobao.com',
    'alicdn.com', // g.alicdn.com / gw.alicdn.com：宜搭 render-engine 组件依赖
    'aliyuncs.com', // OSS 静态资源 / 附件
    'alibaba-inc.com',
    'aliyun.com',
    'aliapp.org', // 登录链路出现的 .ynuf.aliapp.org（cbc Cookie）
  ];

  /// 钉钉 PC 客户端会在本机 8440~8443 端口起本地服务（check_state / open_link）。
  /// 手机上无该服务，但 open_link 的 targetUrl 是真正要打开的授权确认页。
  static bool _isLocalDingtalkPort(String lower) =>
      lower.contains('127.0.0.1:844') || lower.contains('localhost:844');

  Future<NavigationDecision> _onNavigationRequest(
      NavigationRequest request) async {
    final url = request.url;
    final lower = url.toLowerCase();

    if (_isExternalAppUrl(lower)) {
      final u = Uri.tryParse(url);
      debugPrint('拉起外部 App: ${u?.scheme ?? 'invalid'}');
      final ok = await _launchExternal(url);
      if (ok) {
        // 已交给钉钉：立刻盖上「登录中」蒙版，后续 SSO 回填与 Cookie 提取
        // 全部在蒙版后面（后台）完成，不再露出宜搭页面。
        _enterBackgroundLogin();
      } else if (mounted) {
        setState(() => _hint = '未检测到钉钉 App，请改用页面内的扫码登录或账号密码登录。');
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

    final u = Uri.tryParse(url);
    final h = (u?.host ?? '').toLowerCase();
    // 禁止明文 http（本地回环除外），主/子框架都拦。
    if (u == null ||
        (u.scheme == 'http' && h != '127.0.0.1' && h != 'localhost')) {
      debugPrint('已拦截明文 http / 非法 URL 导航: $h');
      return NavigationDecision.prevent;
    }
    // ⚠️ 安全收敛：只对「主框架」导航做域名白名单，防被诱导跳到任意站点。
    // 宜搭登录页用 CDN 子框架/iframe 装载 render-engine 组件依赖
    // （g.alicdn.com 等）；连子框架一起拦会出现「组件依赖中没有找到名为
    // TextField 的组件」并让页面渲染不出来、登录流程卡住。
    if (request.isMainFrame &&
        !_allowedHosts.any((d) => h == d || h.endsWith('.$d'))) {
      debugPrint('已拦截非白名单域名导航: $h');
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
    _pollTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// 从钉钉 App 授权完切回前台时：叫醒被冻结的页面 + 立刻复查 Cookie +
  /// 重启 1s 轮询，全程保持「登录中」蒙版，不展示宜搭页面。
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _maskVisible) {
      unawaited(_wakeUpWebView());
      unawaited(_trySaveCookies());
      _startPolling(); // 重置计时，避免后台期间把 60s 耗光
    }
  }

  void _enterBackgroundLogin() {
    // _launchExternal 是 await 的，期间用户可能按返回键退出登录页。
    if (!mounted) return;
    setState(() {
      _maskVisible = true;
      _timedOut = false;
      _hint = '已打开钉钉，请在钉钉里确认登录…';
    });
    _startPolling();
  }

  void _startPolling() {
    if (!mounted) return;
    _pollTimer?.cancel();
    _pollTicks = 0;
    _pollTimer = Timer.periodic(const Duration(seconds: 1), (timer) async {
      if (!mounted) {
        timer.cancel();
        return;
      }
      _pollTicks++;
      await _trySaveCookies(); // 蒙版下读 Cookie，成功会自动进入巡检单
      if (_pollTicks >= _pollMaxTicks && mounted && _maskVisible) {
        timer.cancel();
        setState(() => _timedOut = true);
      }
    });
  }

  /// 钉钉登录页依赖 visibilitychange 触发 query_user / confirm_auth 轮询；
  /// App 切后台时 Android WebView 会被冻结，回前台需手动派发事件把它叫醒。
  Future<void> _wakeUpWebView() async {
    final c = _controller;
    if (c == null) return;
    try {
      await c.runJavaScript(
        "document.dispatchEvent(new Event('visibilitychange'));"
        "window.dispatchEvent(new Event('focus'));",
      );
    } catch (e) {
      debugPrint('唤醒登录页失败: $e');
    }
  }

  Future<void> _trySaveCookies() async {
    if (_saving) return;
    _saving = true;
    try {
      final manager = WebViewCookieManager();
      final found = <String, WebViewCookie>{};
      // ⚠️ 安全收敛：只查询 aliwork.com 作用域，不再合并 dingtalk.com。
      // 之前把 3 个域按 name putIfAbsent 混在一起，会把 .dingtalk.com 的登录票据
      // 一并 POST 给业务主机（跨站票据外发），同名 Cookie 还会取到错误域的值。
      // Android CookieManager.getCookie(url) 本身就按 url 域匹配，
      // 传 aliwork.com 的 Uri 天然拿不到 .dingtalk.com 的票据，无需二次过滤。
      //
      // 🔴 不能按 WebViewCookie.domain 过滤：webview_flutter_android 4.14.1 的
      // getCookies() 把 domain 填成了传入的 URL 字符串
      // （如 'https://lixjap.aliwork.com/'），并非真实 Cookie 域；
      // 按域名后缀判断会丢光所有 Cookie，导致永远停在「登录中」。
      for (final domain in [
        Uri.parse('https://${AppConfig.host}/'),
        Uri.parse('https://aliwork.com/'),
      ]) {
        final cookies = await manager.getCookies(domain: domain);
        for (final c in cookies) {
          // 按域全量保存而非按 Cookie 名白名单：宜搭网关校验 due / tfstk /
          // tianshu_corp_user / tianshu_app_type 等，按名截取会 LOGIN FAILED。
          found.putIfAbsent(c.name, () => c);
        }
      }
      // 只打印数量，不打印票据值 / 名称 / 完整 URL。
      debugPrint('[Login] aliwork.com 域 Cookie 数量=${found.length}');
      final csrf = found['c_csrf'] ?? found['tianshu_csrf_token'];
      final main = found['yida_user_cookie'];
      if (csrf == null || main == null || main.value.isEmpty) {
        // 未登录阶段不要覆盖登录页顶部的操作提示；只有蒙版已经盖上了才更新等待文案。
        if (mounted && _maskVisible) {
          setState(() => _hint = '等待登录完成（尚未获取到登录态）…');
        }
        return;
      }
      // ★ 登录态就绪：立刻盖上「登录中」蒙版，把正在渲染的宜搭表单挡在底层。
      // 无论扫码 / 账号密码 / 钉钉授权，只要 Cookie 齐全就是这一步，
      // 避免用户看到 TableFieldChildForm / TextField 等宜搭组件渲染出来的页面。
      if (mounted && !_maskVisible) {
        setState(() {
          _maskVisible = true;
          _timedOut = false;
          _hint = '登录成功，正在进入巡检单…';
        });
        _startPolling(); // 盖上蒙版后重置超时计时
      }
      // 整批替换：saveAll 内部先清旧票据，再逐项加密落盘，避免新旧 Cookie 混发。
      await SecureCookieStore.instance.saveAll(
        found.map((k, v) => MapEntry<String, String>(k, v.value)),
      );
      debugPrint('[Login] 已保存 ${found.length} 个 Cookie（Keystore 加密）');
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
      appBar: _maskVisible
          ? null
          : AppBar(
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
          // 只在「可见登录阶段」显示顶部提示条，不遮挡页面内容。
          if (!_maskVisible)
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
            child: Stack(
              children: [
                // ① 底层：WebView 必须真实渲染且尺寸非 0，否则 Android 会冻结页面 JS，
                //    钉钉确认后的 SSO 回调不会发生，Cookie 也就种不下来。
                //    禁止换成 Offstage / Visibility(visible:false) / Opacity(0) / 1×1。
                Positioned.fill(
                  child: Padding(
                    // Android 15+ 强制 edge-to-edge：把 WebView 视口整体上移，
                    // 避免钉钉弹窗底部「打开」按钮被系统三键导航键盖住。
                    padding: EdgeInsets.only(
                      bottom: MediaQuery.of(context).viewPadding.bottom,
                    ),
                    child: controller == null
                        ? Center(
                            child: Padding(
                              padding: const EdgeInsets.all(24),
                              child: Text(_hint, textAlign: TextAlign.center),
                            ),
                          )
                        : WebViewWidget(controller: controller),
                  ),
                ),

                // ② 从钉钉返回后：完全不透明蒙版盖满全屏，并拦截触摸。
                if (_maskVisible)
                  Positioned.fill(
                    child: AbsorbPointer(
                      child: Container(
                        color: Theme.of(context).scaffoldBackgroundColor,
                        alignment: Alignment.center,
                        child: _timedOut ? _buildTimeout() : _buildLoading(),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLoading() => const Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          CircularProgressIndicator(),
          SizedBox(height: 20),
          Text('登录中', style: TextStyle(fontSize: 16, color: Colors.black87)),
        ],
      );

  Widget _buildTimeout() => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.error_outline, size: 40, color: Colors.orange),
          const SizedBox(height: 12),
          const Text('登录超时或未获取到登录态', style: TextStyle(fontSize: 16)),
          const SizedBox(height: 8),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 32),
            child: Text(_hint, textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 12, color: Colors.grey)),
          ),
          const SizedBox(height: 20),
          FilledButton(
            onPressed: () {
              setState(() => _timedOut = false);
              _controller?.reload();
              _startPolling();
            },
            child: const Text('重新加载'),
          ),
          TextButton(
            onPressed: () => setState(() {
              _pollTimer?.cancel();
              _timedOut = false;
              _maskVisible = false;
            }),
            child: const Text('显示登录页（扫码 / 账号密码）'),
          ),
        ],
      );
}
