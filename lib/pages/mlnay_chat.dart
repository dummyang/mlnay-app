import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import 'home.dart';

/// 「没来呢」对话向导骨架（第一阶段）。
///
/// 假 AI 对话形态：状态机驱动的一问一答，真实 Cloudflare API 接入
/// 在下一阶段替换各 [_Step] 的处理函数，界面与状态结构保持不变。
enum _Step {
  welcome,
  checking,
  ignitionAsk,
  ignitionWait,
  email,
  register,
  token,
  deploying,
  done,
}

class _Msg {
  const _Msg(this.text, {this.fromUser = false});
  final String text;
  final bool fromUser;
}

class MlnayChatPage extends StatefulWidget {
  const MlnayChatPage({super.key});

  @override
  State<MlnayChatPage> createState() => _MlnayChatPageState();
}

class _MlnayChatPageState extends State<MlnayChatPage> {
  static const _brand = Color(0xFF365343);
  final _messages = <_Msg>[];
  final _input = TextEditingController();
  final _scroll = ScrollController();
  _Step _step = _Step.welcome;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _say('你好，我是没来呢。');
    _say(
      '本 App 仅用于学习和研究，专治鸡生蛋、蛋生鸡：'
      '没通道就注册不了，注册不了就没有通道——这事交给我，'
      '我陪你一步步联通海外。成果用的是你自己的邮箱、'
      '你自己的 Cloudflare 账号，谁也拿不走。',
    );
    _say('准备好了就回复「开始」，我先看看你的网络能不能连上 Cloudflare。');
  }

  @override
  void dispose() {
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _say(String text) {
    setState(() => _messages.add(_Msg(text)));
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

  Future<bool> _canReachCloudflare() async {
    try {
      final client = HttpClient()
        ..connectionTimeout = const Duration(seconds: 8);
      final req = await client
          .getUrl(Uri.parse('https://api.cloudflare.com/client/v4/'))
          .timeout(const Duration(seconds: 8));
      final res = await req.close().timeout(const Duration(seconds: 8));
      await res.drain<void>();
      client.close(force: true);
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> _handle(String raw) async {
    final text = raw.trim();
    if (text.isEmpty || _busy) return;
    setState(() => _messages.add(_Msg(text, fromUser: true)));
    _input.clear();
    switch (_step) {
      case _Step.welcome:
        _step = _Step.checking;
        _busy = true;
        _say('正在检测你的网络能不能连上 Cloudflare，稍等几秒……');
        final ok = await _canReachCloudflare();
        _busy = false;
        if (ok) {
          _step = _Step.email;
          _say('能连上，运气不错，不用点火。');
          _say('请输入你现在能用的邮箱地址，我陪你注册 Cloudflare 账号。');
        } else {
          _step = _Step.ignitionAsk;
          _say('你的网络现在连不上 Cloudflare，没法注册和部署——这就是鸡生蛋。');
          _say(
            '别急：可以先借一个临时通道「点火」，把你自己的建好之后就删掉，'
            '全程十几分钟。会有一位正在使用的人匿名帮你批准，你不用知道他是谁。',
          );
          _say('愿意的话，回复「点火」。');
        }
      case _Step.ignitionAsk:
        if (text.contains('点火')) {
          _step = _Step.ignitionWait;
          _busy = true;
          _say('好，正在帮你找一位愿意搭把手的人……');
          // TODO(下一阶段): 向点火服务端发起请求，等待真实用户批准，
          // 下发约 2 小时 / 500MB 的临时通道后切回本状态机。
          await Future<void>.delayed(const Duration(seconds: 2));
          _busy = false;
          _step = _Step.email;
          _say('有人帮你点火了，临时通道已接通。建好你自己的之后记得删掉它。');
          _say('请输入你现在能用的邮箱地址，我陪你注册 Cloudflare 账号。');
        } else {
          _say('没关系。想继续的时候回复「点火」就行，我在这儿等你。');
        }
      case _Step.email:
        if (!text.contains('@')) {
          _say('这个邮箱看起来不太对，再检查一下，重新发给我。');
          return;
        }
        _step = _Step.register;
        _say('好。接下来我会打开浏览器带你去 Cloudflare 注册，邮箱就填刚才这个。');
        _say(
          '注册时 Cloudflare 会往你邮箱发验证链接，点一下就好；'
          '注册完切回这里，回复「注册好了」。',
        );
      // TODO(下一阶段): url_launcher 打开注册页并陪跑切回检测。
      case _Step.register:
        _step = _Step.token;
        _say('账号有了。下一步是授权：我会打开一个权限已经填好的页面，');
        _say('你只需点「继续」→「创建令牌」，把生成的令牌复制回来粘贴给我。');
        _say('令牌只存在你手机里，我不会把它发给任何人。粘贴好发给我就行。');
      // TODO(下一阶段): 打开令牌模板链接，校验粘贴的令牌与账号。
      case _Step.token:
        _step = _Step.deploying;
        _busy = true;
        _say('收到，正在把节点部署到你自己的 Cloudflare 账号里……');
        // TODO(下一阶段): Cloudflare API 无域名部署 + 优选 + 回填。
        await Future<void>.delayed(const Duration(seconds: 2));
        _busy = false;
        _step = _Step.done;
        _say('部署完成。以后打开 App，只剩一个按钮。');
      case _Step.checking:
      case _Step.ignitionWait:
      case _Step.deploying:
      case _Step.done:
        break;
    }
  }

  @override
  Widget build(BuildContext context) {
    final done = _step == _Step.done;
    return Scaffold(
      appBar: AppBar(
        title: const Text('没来呢'),
        backgroundColor: _brand,
        foregroundColor: Colors.white,
        actions: [
          TextButton(
            onPressed: () => Navigator.of(
              context,
            ).push(MaterialPageRoute<void>(builder: (_) => const HomePage())),
            child: const Text('高级模式', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: ListView.builder(
              controller: _scroll,
              padding: const EdgeInsets.all(16),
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
                      maxWidth: MediaQuery.of(context).size.width * 0.8,
                    ),
                    decoration: BoxDecoration(
                      color: m.fromUser ? _brand : Colors.grey.shade200,
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Text(
                      m.text,
                      style: TextStyle(
                        color: m.fromUser ? Colors.white : Colors.black87,
                        height: 1.45,
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
          if (done)
            Padding(
              padding: const EdgeInsets.all(24),
              child: SizedBox(
                width: double.infinity,
                height: 72,
                child: FilledButton(
                  style: FilledButton.styleFrom(backgroundColor: _brand),
                  onPressed: () {
                    // TODO(下一阶段): 写入部署产出的订阅配置并启动内核。
                    _say('（骨架阶段：真实启动在下一阶段接入内核。）');
                  },
                  child: const Text('启动', style: TextStyle(fontSize: 24)),
                ),
              ),
            )
          else
            SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
                child: Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _input,
                        enabled: !_busy,
                        decoration: InputDecoration(
                          hintText: _busy ? '稍等一下…' : '输入回复',
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(24),
                          ),
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 10,
                          ),
                        ),
                        onSubmitted: _handle,
                      ),
                    ),
                    const SizedBox(width: 8),
                    IconButton.filled(
                      style: IconButton.styleFrom(backgroundColor: _brand),
                      onPressed: _busy ? null : () => _handle(_input.text),
                      icon: const Icon(Icons.send),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}
