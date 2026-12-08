import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:webview_flutter/webview_flutter.dart';

const String _targetUrl =
    'https://lixjap.aliwork.com/APP_BHM500ECPX4W1KOB0P7N/admin/FORM-D31059BC5AAD464AA54E25ED033044872MUI?ddtab=true';

const Set<String> _wantedCookies = {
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

void main() {
  runApp(const MyApp());
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: '巡检宜搭',
      theme: ThemeData(
        colorScheme: .fromSeed(seedColor: Colors.blue),
      ),
      home: const YidaPage(),
    );
  }
}

class YidaPage extends StatefulWidget {
  const YidaPage({super.key});

  @override
  State<YidaPage> createState() => _YidaPageState();
}

class _YidaPageState extends State<YidaPage> {
  WebViewController? _controller;
  String _tokenStatus = '等待登录…';
  bool _saved = false;

  Future<void> _extractAndSaveCookies() async {
    if (_saved) {
      return;
    }
    try {
      final manager = WebViewCookieManager();
      final domains = [
        Uri.parse('https://lixjap.aliwork.com/'),
        Uri.parse('https://aliwork.com/'),
        Uri.parse('https://dingtalk.com/'),
      ];
      final found = <String, WebViewCookie>{};
      for (final domain in domains) {
        final cookies = await manager.getCookies(domain: domain);
        for (final cookie in cookies) {
          if (_wantedCookies.contains(cookie.name) &&
              !found.containsKey(cookie.name)) {
            found[cookie.name] = cookie;
          }
        }
      }

      final main = found['yida_user_cookie'];
      if (main == null || main.value.isEmpty) {
        return;
      }

      final prefs = await SharedPreferences.getInstance();
      for (final entry in found.entries) {
        await prefs.setString('yida_cookie_${entry.key}', entry.value.value);
      }

      if (!mounted) {
        return;
      }
      setState(() {
        _saved = true;
        _tokenStatus =
            '已获取登录态：yida_user_cookie（${main.value.length} 字符，共 ${found.length} 项）';
      });
      debugPrint('已保存登录态 Cookie: ${found.keys.join(', ')}');
    } catch (e) {
      debugPrint('提取登录态失败: $e');
      if (!mounted) {
        return;
      }
      setState(() {
        _tokenStatus = '提取登录态失败，请下拉刷新后重试';
      });
    }
  }

  @override
  void initState() {
    super.initState();
    if (WebViewPlatform.instance == null) {
      return;
    }
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setNavigationDelegate(
        NavigationDelegate(
          onPageFinished: (url) {
            final uri = Uri.tryParse(url);
            debugPrint('页面加载完成: ${uri?.host ?? ''}${uri?.path ?? ''}');
            unawaited(_extractAndSaveCookies());
          },
        ),
      )
      ..loadRequest(Uri.parse(_targetUrl));
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    if (controller == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('巡检宜搭')),
        body: const Center(
          child: Padding(
            padding: EdgeInsets.all(24),
            child: Text(
              'WebView 平台未注册，请在 Android 设备或模拟器上运行（不要用 flutter test）。',
              textAlign: TextAlign.center,
            ),
          ),
        ),
      );
    }
    return Scaffold(
      appBar: AppBar(
        title: const Text('巡检宜搭'),
        backgroundColor: Theme.of(context).colorScheme.inversePrimary,
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: '刷新',
            onPressed: () => controller.reload(),
          ),
        ],
      ),
      body: Column(
        children: [
          Container(
            width: double.infinity,
            color: Theme.of(context).colorScheme.secondaryContainer,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Text(
              _tokenStatus,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
          Expanded(
            child: SafeArea(
              top: false,
              child: WebViewWidget(controller: controller),
            ),
          ),
        ],
      ),
    );
  }
}
