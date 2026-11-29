/// 官方遥控会话（端口 6467，TLS，与配对同一客户端证书）。
///
/// 建连即发 ConfigureRequest（声明设备信息），随后可发按键/长按/音量帧；
/// 电视的 ping_request 自动应答 ping_response（保活，AD-5：心跳不合并按键）。
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'certificate.dart';
import 'framing.dart';
import 'remote.dart';

class RemoteSessionException implements Exception {
  final String message;
  const RemoteSessionException(this.message);
  @override
  String toString() => 'RemoteSessionException: $message';
}

class RemoteSession {
  final String host;
  final int port;
  final ClientCertificate cert;
  SecureSocket? _socket;
  final FrameDecoder _frames = FrameDecoder();
  final StreamController<RemoteMessage> _incoming =
      StreamController.broadcast();
  int _pingSeq = 0;
  Timer? _keepalive;
  bool _closed = false;

  /// 电视 → 手机 的消息流（configure 应答、错误、音量等；ping 已内部消化）。
  Stream<RemoteMessage> get incoming => _incoming.stream;

  RemoteSession({required this.host, required this.cert, this.port = 6467});

  /// 建连并完成 configure 握手。配对过的证书直接复用。
  static Future<RemoteSession> connect(
    String host, {
    required ClientCertificate cert,
    int port = 6467,
    Duration timeout = const Duration(seconds: 10),
  }) async {
    final ctx = SecurityContext(withTrustedRoots: false)
      ..useCertificateChainBytes(utf8.encode(cert.certPem))
      ..usePrivateKeyBytes(utf8.encode(cert.keyPem));
    final session = RemoteSession(host: host, cert: cert, port: port);
    session._socket = await SecureSocket.connect(
      host,
      port,
      context: ctx,
      onBadCertificate: (_) => true, // TOFU：配对阶段已人机验证
      timeout: timeout,
    );
    session._socket!.listen(session._onData, onDone: session._onClosed);
    // 声明设备信息（参考实现惯例：建连第一帧）
    session._send(RemoteMessage(configure: const ConfigureRequest()));
    return session;
  }

  /// 发送按键（默认单击 = SHORT）。
  void sendKey(
    int keyCode, [
    RemoteDirection direction = RemoteDirection.short,
  ]) => _send(RemoteMessage.key(keyCode, direction));

  /// 手动 ping（保活另有内部定时器，见 [_startKeepalive]）。
  void sendPing() => _send(RemoteMessage.ping(++_pingSeq, 0));

  void close() {
    _closed = true;
    _keepalive?.cancel();
    _socket?.destroy();
    _socket = null;
  }

  // ── 内部 ──

  void _send(RemoteMessage msg) {
    if (_closed) return;
    _socket?.add(frameMessage(msg.encode()));
  }

  void _onData(List<int> data) {
    _frames.add(data);
    while (true) {
      final frame = _frames.next();
      if (frame == null) return;
      final msg = RemoteMessage.decode(Uint8List.fromList(frame));
      // ping 自动应答（val1 原样返回，对齐参考实现）
      final req = msg.pingRequest;
      if (req != null) {
        _send(RemoteMessage(pingResponse: PingResponse(req.val1)));
        continue;
      }
      _incoming.add(msg);
      if (msg.error?.value == true) {
        // 电视报错（如 POWER 拒注）：上层经 incoming 获知并置灰
      }
    }
  }

  void _onClosed() {
    if (_closed) return;
    _closed = true;
    _keepalive?.cancel();
  }
}
