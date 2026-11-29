/// Spike S3：官方协议遥控真 Android TV 演示。
///
/// 流程：扫描（mDNS `_androidtvremote2`）或手输 IP →
/// 配对（电视屏显 6 位码，本机输入）→ 遥控键面（单击 SHORT、
/// 音量/方向长按 START_LONG/END_LONG）。
///
/// 验收口径（《06》§2）：配对、方向键、音量三项在真 Android TV 全通。
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:proto_dart/proto_dart.dart';

import 'cert_store.dart';

void main() => runApp(const SpikeS3App());

class SpikeS3App extends StatelessWidget {
  const SpikeS3App({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Spike S3 · 官方协议',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(brightness: Brightness.dark, useMaterial3: true),
      home: const S3DemoPage(),
    );
  }
}

class S3DemoPage extends StatefulWidget {
  const S3DemoPage({super.key});

  @override
  State<S3DemoPage> createState() => _S3DemoPageState();
}

class _S3DemoPageState extends State<S3DemoPage> {
  ClientCertificate? _cert;
  RemoteSession? _session;
  StreamSubscription<RemoteMessage>? _sub;
  final _ipCtrl = TextEditingController();
  final List<DiscoveredTv> _found = [];
  bool _scanning = false;
  String _status = '未连接：扫描或输入电视 IP';

  @override
  void dispose() {
    _sub?.cancel();
    _session?.close();
    _ipCtrl.dispose();
    super.dispose();
  }

  // ── 连接流程 ──

  Future<void> _scan() async {
    if (_scanning) return;
    setState(() {
      _scanning = true;
      _status = '扫描局域网内 Android TV…（约 3 秒）';
    });
    try {
      final tvs = await discoverTvs(
        timeout: const Duration(seconds: 3),
        onFound: (tv) => setState(() {
          _found.add(tv);
          _status = '发现 ${tv.instanceName} @ ${tv.connectHost}';
        }),
      );
      setState(() => _status = tvs.isEmpty ? '未发现电视，试试手输 IP' : '扫描完成：${tvs.length} 台');
    } catch (e) {
      setState(() => _status = '扫描失败：$e');
    } finally {
      setState(() => _scanning = false);
    }
  }

  Future<void> _pairAndConnect(String host) async {
    _setBusy('连接 $host:6466 配对端口…');
    try {
      final cert = _cert ??= await CertStore.loadOrCreate();
      final pairing = await PairingSession.connect(host, cert: cert);
      try {
        await pairing.startPairing('遥指手机');
        final code = await _askPairingCode();
        if (code == null) {
          setState(() => _status = '已取消配对');
          return;
        }
        await pairing.finishPairing(code);
      } finally {
        pairing.close();
      }
      setState(() => _status = '配对成功，连接遥控端口…');
      await _openRemote(host, cert);
    } on PairingException catch (e) {
      setState(() => _status = '配对失败：${e.message}');
    } catch (e) {
      setState(() => _status = '连接失败：$e');
    }
  }

  /// 已配对过的电视直接连 6467（不重新配对）。
  Future<void> _directConnect(String host) async {
    _setBusy('连接 $host:6467…');
    try {
      final cert = _cert ??= await CertStore.loadOrCreate();
      await _openRemote(host, cert);
    } catch (e) {
      setState(() => _status = '直连失败（可能未配对）：$e');
    }
  }

  Future<void> _openRemote(String host, ClientCertificate cert) async {
    final session = await RemoteSession.connect(host, cert: cert);
    _sub = session.incoming.listen((msg) {
      final err = msg.error;
      if (err != null && err.value) {
        setState(() => _status = '电视报错：${err.message}');
      }
    });
    setState(() {
      _session = session;
      _status = '已连接 $host —— 点击按键注入';
    });
  }

  void _disconnect() {
    _sub?.cancel();
    _session?.close();
    setState(() {
      _session = null;
      _status = '已断开';
    });
  }

  void _setBusy(String s) => setState(() => _status = s);

  /// 屏显配对码输入框；返回 null = 用户取消。
  Future<String?> _askPairingCode() {
    final ctrl = TextEditingController();
    return showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        title: const Text('输入电视屏幕上的配对码'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          maxLength: 6,
          inputFormatters: [
            FilteringTextInputFormatter.allow(RegExp('[0-9a-fA-F]')),
          ],
          decoration: const InputDecoration(hintText: '6 位十六进制字符'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(null),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(ctrl.text),
            child: const Text('确认配对'),
          ),
        ],
      ),
    );
  }

  // ── 按键注入 ──

  void _send(int code, [RemoteDirection dir = RemoteDirection.short]) {
    _session?.sendKey(code, dir);
    HapticFeedback.lightImpact();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Spike S3 · 官方协议遥控')),
      body: _session == null ? _connectView() : _keypadView(),
    );
  }

  Widget _connectView() {
    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        Text(_status, style: const TextStyle(color: Colors.white54)),
        const SizedBox(height: 12),
        if (_found.isNotEmpty)
          ...[
            for (final tv in _found)
              Card(
                child: ListTile(
                  title: Text(tv.instanceName),
                  subtitle: Text('${tv.connectHost}:${tv.port}'),
                  trailing: const Icon(Icons.tv),
                  onTap: () => _ipCtrl.text = tv.connectHost,
                ),
              ),
            const SizedBox(height: 8),
          ],
        TextField(
          controller: _ipCtrl,
          keyboardType: TextInputType.url,
          decoration: const InputDecoration(
            labelText: '电视 IP',
            hintText: '如 192.168.1.5',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 12),
        Row(children: [
          Expanded(
            child: OutlinedButton(
              onPressed: _scanning ? null : _scan,
              child: _scanning
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2))
                  : const Text('扫描电视'),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: OutlinedButton(
              onPressed: () => _directConnect(_ipCtrl.text.trim()),
              child: const Text('直连（已配对）'),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: FilledButton(
              onPressed: () => _pairAndConnect(_ipCtrl.text.trim()),
              child: const Text('配对并连接'),
            ),
          ),
        ]),
        const SizedBox(height: 16),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: const [
                Text('说明',
                    style: TextStyle(fontWeight: FontWeight.w600)),
                SizedBox(height: 4),
                Text(
                  '· 「配对并连接」：电视屏会显示 6 位码，在手机输入\n'
                  '· 配对一次即可，之后用「直连」\n'
                  '· 电视需开启「网络遥控」/ Android TV Remote 服务',
                  style: TextStyle(color: Colors.white54, fontSize: 12),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _keypadView() {
    return Column(children: [
      Padding(
        padding: const EdgeInsets.all(8),
        child: Text(_status,
            style: const TextStyle(color: Colors.white54, fontSize: 12)),
      ),
      Expanded(
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // 方向键 + OK
              Row(mainAxisSize: MainAxisSize.min, children: [
                const SizedBox(width: 72, height: 64),
                _KeyBtn(icon: Icons.keyboard_arrow_up,
                    onTap: () => _send(KeyCodes.dpadUp),
                    longCode: KeyCodes.dpadUp),
                const SizedBox(width: 72, height: 64),
              ]),
              Row(mainAxisSize: MainAxisSize.min, children: [
                _KeyBtn(icon: Icons.keyboard_arrow_left,
                    onTap: () => _send(KeyCodes.dpadLeft),
                    longCode: KeyCodes.dpadLeft),
                _KeyBtn(label: 'OK',
                    onTap: () => _send(KeyCodes.dpadCenter)),
                _KeyBtn(icon: Icons.keyboard_arrow_right,
                    onTap: () => _send(KeyCodes.dpadRight),
                    longCode: KeyCodes.dpadRight),
              ]),
              Row(mainAxisSize: MainAxisSize.min, children: [
                const SizedBox(width: 72, height: 64),
                _KeyBtn(icon: Icons.keyboard_arrow_down,
                    onTap: () => _send(KeyCodes.dpadDown),
                    longCode: KeyCodes.dpadDown),
                const SizedBox(width: 72, height: 64),
              ]),
              const SizedBox(height: 24),
              Row(mainAxisSize: MainAxisSize.min, children: [
                _KeyBtn(label: '返回', onTap: () => _send(KeyCodes.back)),
                _KeyBtn(label: '主页', onTap: () => _send(KeyCodes.home)),
                _KeyBtn(label: '菜单', onTap: () => _send(KeyCodes.menu)),
              ]),
              const SizedBox(height: 12),
              Row(mainAxisSize: MainAxisSize.min, children: [
                _KeyBtn(icon: Icons.volume_down, label: '音量−',
                    onTap: () => _send(KeyCodes.volumeDown),
                    longCode: KeyCodes.volumeDown),
                _KeyBtn(icon: Icons.volume_off, label: '静音',
                    onTap: () => _send(KeyCodes.volumeMute)),
                _KeyBtn(icon: Icons.volume_up, label: '音量+',
                    onTap: () => _send(KeyCodes.volumeUp),
                    longCode: KeyCodes.volumeUp),
              ]),
              const SizedBox(height: 12),
              Row(mainAxisSize: MainAxisSize.min, children: [
                _KeyBtn(icon: Icons.skip_previous,
                    onTap: () => _send(KeyCodes.mediaPrevious)),
                _KeyBtn(icon: Icons.play_arrow,
                    onTap: () => _send(KeyCodes.mediaPlayPause)),
                _KeyBtn(icon: Icons.skip_next,
                    onTap: () => _send(KeyCodes.mediaNext)),
              ]),
              const SizedBox(height: 12),
              Row(mainAxisSize: MainAxisSize.min, children: [
                _KeyBtn(icon: Icons.power_settings_new, label: '电源',
                    danger: true,
                    onTap: () => _send(KeyCodes.sleep)), // 待机优先，电源多被拒
              ]),
            ],
          ),
        ),
      ),
      Padding(
        padding: const EdgeInsets.all(16),
        child: OutlinedButton(
          onPressed: _disconnect,
          child: const Text('断开连接'),
        ),
      ),
    ]);
  }
}

/// 单个遥控键：单击 SHORT；带 [longCode] 的键长按发 START_LONG、
/// 松开发 END_LONG（电视端自动重复，直到 END）。
class _KeyBtn extends StatelessWidget {
  final String? label;
  final IconData? icon;
  final VoidCallback onTap;
  final int? longCode;
  final bool danger;

  const _KeyBtn({
    this.label,
    this.icon,
    required this.onTap,
    this.longCode,
    this.danger = false,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(4),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        onLongPressStart: longCode == null
            ? null
            : (_) => onTapLong(context, longCode!),
        onLongPressEnd: longCode == null ? null : (_) => onTapEnd(context, longCode!),
        child: Container(
          width: 64,
          height: 56,
          decoration: BoxDecoration(
            gradient: const LinearGradient(
                colors: [Color(0xFF2E323C), Color(0xFF1A1D23)]),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
                color: danger ? Colors.redAccent : Colors.white12),
          ),
          alignment: Alignment.center,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (icon != null)
                Icon(icon, size: 22,
                    color: danger ? Colors.redAccent : Colors.white70),
              if (label != null)
                Text(label!,
                    style: TextStyle(
                        color: danger ? Colors.redAccent : Colors.white70,
                        fontSize: 11)),
            ],
          ),
        ),
      ),
    );
  }

  // 长按由持有会话的父组件发送（本组件无状态，只回调）——
  // 为简洁此处借 context 沿 widget 树取父 State。
  void onTapLong(BuildContext context, int code) {
    HapticFeedback.mediumImpact();
    _sendOf(context, code, RemoteDirection.startLong);
  }

  void onTapEnd(BuildContext context, int code) {
    HapticFeedback.lightImpact();
    _sendOf(context, code, RemoteDirection.endLong);
  }
}

void _sendOf(BuildContext context, int code, RemoteDirection dir) {
  // 查找祖先 S3DemoPage 状态发帧（Spike 演示的轻量做法）
  final state = context.findAncestorStateOfType<_S3DemoPageState>();
  state?._send(code, dir);
}
