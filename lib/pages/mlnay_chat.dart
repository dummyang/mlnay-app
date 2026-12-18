import 'dart:async';
import 'dart:convert';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'home.dart';

/// 「没来呢」对话向导：假 AI 形态的状态机一问一答。
///
/// 点火为必选第一步（大陆注册 Cloudflare 会卡在安全验证）；
/// 真实部署 API 与点火服务端在下一阶段替换 [_requestIgnition]
/// 与 [_deploy] 的实现，界面、校验与持久化结构保持不变。
enum _Step { welcome, ignitionWait, email, register, token, deploying, done }

class _Msg {
  const _Msg(this.id, this.text, {this.fromUser = false, this.big = false});
  final int id;
  final String text;
  final bool fromUser;
  final bool big;

  Map<String, Object?> toJson() => {
    'id': id,
    'text': text,
    'fromUser': fromUser,
    'big': big,
  };

  static _Msg fromJson(Map<String, dynamic> json) => _Msg(
    json['id'] as int? ?? 0,
    json['text'] as String? ?? '',
    fromUser: json['fromUser'] as bool? ?? false,
    big: json['big'] as bool? ?? false,
  );
}

class MlnayChatPage extends StatefulWidget {
  const MlnayChatPage({super.key});

  @override
  State<MlnayChatPage> createState() => _MlnayChatPageState();
}

class _MlnayChatPageState extends State<MlnayChatPage> {
  static const _brand = Color(0xFF365343);
  static const _greyButton = Color(0xFF3A3A3C);
  static const _prefsPrefix = 'mlnay.';
  static const _welcomeCopy = <(String, bool)>[
    ('其实，联通海外可以是免费的。', true),
    (
      '方案是 Cloudflare + CFPilot v0.87.1 + FlClash 0.9.5，'
          '由没来呢维护整理。本 App 仅用于学习和研究，'
          '专治鸡生蛋、蛋生鸡。',
      false,
    ),
    (
      '用你自己的邮箱注册你自己的 Cloudflare 账号，节点部署在你账号里；'
          'CFPilot 与 FlClash 都是开源的。账号和数据都在你手里，'
          '谁也拿不走。',
      false,
    ),
    ('提醒一句：Cloudflare 免费服务有自己的规则，轻量自用，别跑大流量。', false),
    (
      '第一步需要有人帮你点火：一位正在使用的人会匿名借你一条临时通道'
          '（约 2 小时 / 500MB），建好你自己的就删掉。\n'
          '同意的话，回复「同意」。',
      false,
    ),
  ];

  final _messages = <_Msg>[];
  final _input = TextEditingController();
  final _scroll = ScrollController();
  _Step _step = _Step.welcome;
  bool _busy = false;
  bool _loaded = false;
  bool _showChat = true;
  bool _running = false;
  bool _starting = false;
  int _nextId = 1;
  String? _email;
  String? _token;

  @override
  void initState() {
    super.initState();
    unawaited(_restore());
  }

  @override
  void dispose() {
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _restore() async {
    final prefs = await SharedPreferences.getInstance();
    final stepName = prefs.getString('${_prefsPrefix}step');
    final rawMessages = prefs.getString('${_prefsPrefix}messages');
    if (!mounted) return;
    setState(() {
      _email = prefs.getString('${_prefsPrefix}email');
      _token = prefs.getString('${_prefsPrefix}token');
      _step = _Step.values.firstWhere(
        (s) => s.name == stepName,
        orElse: () => _Step.welcome,
      );
      if (rawMessages != null) {
        final list = jsonDecode(rawMessages) as List<dynamic>;
        _messages.addAll(
          list.map((e) => _Msg.fromJson(e as Map<String, dynamic>)),
        );
        if (_messages.isNotEmpty) {
          _nextId =
              _messages.map((m) => m.id).reduce((a, b) => a > b ? a : b) + 1;
        }
      }
      if (_messages.isEmpty) {
        for (final (text, big) in _welcomeCopy) {
          _messages.add(_Msg(_nextId++, text, big: big));
        }
      }
      _showChat = _step != _Step.done;
      _loaded = true;
    });
    _scrollToBottom();
  }

  Future<void> _persist() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('${_prefsPrefix}step', _step.name);
    await prefs.setString(
      '${_prefsPrefix}messages',
      jsonEncode(_messages.map((m) => m.toJson()).toList()),
    );
    if (_email != null) {
      await prefs.setString('${_prefsPrefix}email', _email!);
    }
    if (_token != null) {
      await prefs.setString('${_prefsPrefix}token', _token!);
    }
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) {
        _scroll.animateTo(
          _scroll.position.maxScrollExtent,
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeOut,
        );
      }
    });
  }

  void _say(String text, {bool big = false}) {
    setState(() => _messages.add(_Msg(_nextId++, text, big: big)));
    unawaited(_persist());
    _scrollToBottom();
  }

  /// 输错不推进：幽默回一句，5 秒后错误消息与回复一起消失。
  void _reject(String userText, String reply) {
    final userMsg = _Msg(_nextId++, userText, fromUser: true);
    final replyMsg = _Msg(_nextId++, reply);
    setState(() => _messages.addAll([userMsg, replyMsg]));
    _scrollToBottom();
    Timer(const Duration(seconds: 5), () {
      if (!mounted) return;
      setState(() {
        _messages.removeWhere((m) => m.id == userMsg.id || m.id == replyMsg.id);
      });
    });
  }

  void _accept(String userText) {
    setState(() => _messages.add(_Msg(_nextId++, userText, fromUser: true)));
    unawaited(_persist());
    _scrollToBottom();
  }

  /// 点火接口预留：请求 → 等待批准 → 2h/500MB 临时通道下发。
  Future<void> _requestIgnition() async {
    // TODO(下一阶段): 向点火服务端发起请求，等待真实用户批准后
    // 把临时通道写入内核配置并启动，额度 2 小时 / 500MB 到期自动失效。
    await Future<void>.delayed(const Duration(seconds: 2));
  }

  Future<void> _deploy() async {
    // TODO(下一阶段): Cloudflare API 无域名部署 + 优选 + KV 回填，
    // 订阅写入内核配置。
    await Future<void>.delayed(const Duration(seconds: 2));
  }

  Future<void> _handle(String raw) async {
    final text = raw.trim();
    if (text.isEmpty || _busy || !_loaded) return;
    _input.clear();
    switch (_step) {
      case _Step.welcome:
        if (text != '同意') {
          _reject(text, '看来你还没准备好。想好了就回复「同意」，我在这儿等你。');
          return;
        }
        _accept(text);
        _step = _Step.ignitionWait;
        _busy = true;
        _say('好，正在帮你找一位愿意搭把手的人……');
        await _requestIgnition();
        if (!mounted) return;
        _busy = false;
        _step = _Step.email;
        _say('有人帮你点火了，临时通道已接通。建好你自己的之后记得删掉它。');
        _say('请输入你现在能用的邮箱地址，我陪你注册 Cloudflare 账号。');
        unawaited(_persist());
      case _Step.email:
        final emailOk = RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(text);
        if (!emailOk) {
          _reject(text, '这个邮箱看起来不太对，检查一下再发给我。');
          return;
        }
        _email = text;
        _accept(text);
        _step = _Step.register;
        _say('好。接下来我会打开浏览器带你去 Cloudflare 注册，邮箱就填刚才这个。');
        _say('Cloudflare 会往你邮箱发验证链接，点一下就好；注册完切回这里，回复「注册好了」。');
        unawaited(_persist());
      case _Step.register:
        if (text != '注册好了') {
          _reject(text, '还没注册好吗？慢慢来，好了就回复「注册好了」。');
          return;
        }
        _accept(text);
        _step = _Step.token;
        _say('账号有了。下一步是授权：我会打开一个权限已经填好的页面，');
        _say('你只需点「继续」→「创建令牌」，把生成的令牌复制回来粘贴给我。');
        _say('令牌只存在你手机里，我不会把它发给任何人。');
        unawaited(_persist());
      case _Step.token:
        final tokenOk =
            text.length >= 30 && RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(text);
        if (!tokenOk) {
          _reject(text, '这个令牌长度不太对，应该是长长的一串，复制完整再发给我。');
          return;
        }
        _token = text;
        _accept('（令牌已收到，已存好）');
        _step = _Step.deploying;
        _busy = true;
        _say('收到，正在把节点部署到你自己的 Cloudflare 账号里……');
        await _deploy();
        if (!mounted) return;
        _busy = false;
        _step = _Step.done;
        _say('部署完成。以后打开 App，只剩一个按钮。');
        unawaited(_persist());
        setState(() => _showChat = false);
      case _Step.ignitionWait:
      case _Step.deploying:
      case _Step.done:
        break;
    }
  }

  Future<void> _toggleRun() async {
    if (_starting) return;
    if (_running) {
      setState(() => _running = false);
      return;
    }
    setState(() => _starting = true);
    // TODO(下一阶段): 写入部署产出的订阅配置并启动内核。
    await Future<void>.delayed(const Duration(seconds: 1));
    if (!mounted) return;
    setState(() {
      _starting = false;
      _running = true;
    });
  }

  Widget _greyButton(String label, VoidCallback onPressed) {
    return GestureDetector(
      onTap: onPressed,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
        decoration: BoxDecoration(
          color: _greyButton,
          borderRadius: BorderRadius.circular(999),
        ),
        child: Text(
          label,
          style: const TextStyle(color: Color(0xFFFFFFFF), fontSize: 14),
        ),
      ),
    );
  }

  Widget _buildChat(BuildContext context) {
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    return Column(
      children: [
        Expanded(
          child: ListView.builder(
            controller: _scroll,
            padding: EdgeInsets.fromLTRB(
              16,
              context.contentTopPadding + 8,
              16,
              16,
            ),
            itemCount: _messages.length,
            itemBuilder: (_, i) {
              final m = _messages[i];
              return Align(
                alignment: m.fromUser
                    ? Alignment.centerRight
                    : Alignment.centerLeft,
                child: Container(
                  margin: const EdgeInsets.symmetric(vertical: 4),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 10,
                  ),
                  constraints: BoxConstraints(
                    maxWidth: MediaQuery.of(context).size.width * 0.82,
                  ),
                  decoration: BoxDecoration(
                    color: m.fromUser ? _brand : const Color(0xFFEEEEEE),
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Text(
                    m.text,
                    style: TextStyle(
                      color: m.fromUser
                          ? const Color(0xFFFFFFFF)
                          : const Color(0xDD000000),
                      fontSize: m.big ? 24 : 16,
                      fontWeight: m.big ? FontWeight.w700 : FontWeight.w400,
                      height: 1.45,
                    ),
                  ),
                ),
              );
            },
          ),
        ),
        Padding(
          padding: EdgeInsets.fromLTRB(12, 4, 12, 12 + bottomInset),
          child: SafeArea(
            top: false,
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _input,
                    enabled: !_busy,
                    decoration: InputDecoration(
                      hintText: _busy ? '稍等一下…' : '输入回复',
                    ),
                    onSubmitted: _handle,
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  onPressed: _busy ? null : () => _handle(_input.text),
                  child: const Text('发送'),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildHome(BuildContext context) {
    final label = _starting
        ? '启动中…'
        : _running
        ? '已启动，点一下停止'
        : '启动';
    return Padding(
      padding: EdgeInsets.only(top: context.contentTopPadding),
      child: Column(
        children: [
          const Spacer(),
          GestureDetector(
            onTap: _toggleRun,
            child: Container(
              width: 180,
              height: 180,
              decoration: BoxDecoration(
                color: _running ? _brand : _greyButton,
                shape: BoxShape.circle,
              ),
              child: Center(
                child: Text(
                  _running ? '➤' : '启动',
                  style: const TextStyle(
                    color: Color(0xFFFFFFFF),
                    fontSize: 44,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 20),
          Text(label, style: const TextStyle(fontSize: 16)),
          const Spacer(),
          Padding(
            padding: const EdgeInsets.only(bottom: 28),
            child: _greyButton(
              '查看引导记录',
              () => setState(() => _showChat = true),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      title: '没来呢',
      actions: [
        _greyButton(
          '高级模式',
          () => BaseNavigator.push(context, const HomePage()),
        ),
      ],
      body: !_loaded
          ? const SizedBox.shrink()
          : _showChat
          ? _buildChat(context)
          : _buildHome(context),
    );
  }
}
