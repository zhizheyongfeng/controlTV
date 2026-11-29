/// polo 配对会话（端口 6466，TLS 客户端证书）。
///
/// 用法：
/// ```dart
/// final cert = generateClientCertificate();       // 首次生成，之后持久化复用
/// final session = await PairingSession.connect(tvIp, cert: cert);
/// await session.startPairing('我的手机');          // 电视屏此刻显示 6 字符配对码
/// await session.finishPairing('a1b2c3');          // 用户读屏输入
/// ```
///
/// 五阶段自动推进：PairingRequest → (Ack) → Options → (Options) →
/// Configuration → (ConfigurationAck)；Secret 校验失败抛 [PairingException]。
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'asn1_read.dart';
import 'certificate.dart';
import 'framing.dart';
import 'pairing_secret.dart';
import 'polo.dart';

class PairingException implements Exception {
  final String message;
  const PairingException(this.message);
  @override
  String toString() => 'PairingException: $message';
}

class PairingSession {
  final ClientCertificate cert;
  final String host;
  final int port;
  SecureSocket? _socket;
  final FrameDecoder _frames = FrameDecoder();

  Completer<void>? _startDone;
  Completer<void>? _finishDone;

  PairingSession({required this.cert, required this.host, this.port = 6466});

  /// 建立到电视 6466 的 TLS 连接（客户端出示自签证书，服务端按 TOFU 接受）。
  static Future<PairingSession> connect(
    String host, {
    required ClientCertificate cert,
    int port = 6466,
    Duration timeout = const Duration(seconds: 10),
  }) async {
    final ctx = SecurityContext(withTrustedRoots: false)
      ..useCertificateChainBytes(utf8.encode(cert.certPem))
      ..usePrivateKeyBytes(utf8.encode(cert.keyPem));
    final session = PairingSession(cert: cert, host: host, port: port);
    session._socket = await SecureSocket.connect(
      host,
      port,
      context: ctx,
      onBadCertificate: (_) => true, // 电视端证书自签，配对码承担人机验证
      timeout: timeout,
    );
    session._socket!.listen(session._onData, onDone: session._onClosed);
    return session;
  }

  /// 发起配对：电视屏上将显示配对码。完成 = ConfigurationAck 到达。
  Future<void> startPairing(String clientName) async {
    final s = _socket;
    if (s == null) throw const PairingException('会话未连接');
    final done = Completer<void>();
    _startDone = done;
    _send(
      OuterMessage(
        payload: PairingRequest(
          serviceName: 'atvremote',
          clientName: clientName,
        ),
      ),
    );
    return done.future.timeout(
      const Duration(seconds: 10),
      onTimeout: () => throw const PairingException('电视无响应（配对阶段超时）'),
    );
  }

  /// 用户读屏输入配对码后调用。完成 = SecretAck 到达（配对成功）。
  Future<void> finishPairing(String pairingCode) async {
    final s = _socket;
    if (s == null) throw const PairingException('会话未连接');
    if (pairingCode.length != 6) {
      throw const PairingException('配对码必须是 6 个 hex 字符');
    }
    final pinTail = _hexToBytes(pairingCode.substring(2));
    if (pinTail == null) {
      throw const PairingException('配对码含非 hex 字符');
    }

    // 电视端证书（TLS 握手已拿到）→ 模数/指数
    final peer = s.peerCertificate;
    if (peer == null) throw const PairingException('未拿到电视端证书');
    final serverPub = parseRsaPublicKeyFromCertDer(
      pemToDer(peer.pem, label: 'CERTIFICATE'),
    );

    final secret = computePoloSecret(
      clientModulus: cert.modulus,
      clientExponent: cert.exponent,
      serverModulus: serverPub.modulus,
      serverExponent: serverPub.exponent,
      pinTail: pinTail,
    );
    if (!verifyPairingCode(pairingCode, secret)) {
      throw const PairingException('配对码校验失败（hash 首字节不符）');
    }

    final done = Completer<void>();
    _finishDone = done;
    _send(OuterMessage(payload: Secret(secret: secret)));
    return done.future.timeout(
      const Duration(seconds: 10),
      onTimeout: () => throw const PairingException('电视无响应（Secret 阶段超时）'),
    );
  }

  void close() {
    _socket?.destroy();
    _socket = null;
  }

  // ── 内部 ──

  void _send(OuterMessage msg) {
    _socket?.add(frameMessage(msg.encode()));
  }

  void _onData(List<int> data) {
    _frames.add(data);
    while (true) {
      final frame = _frames.next();
      if (frame == null) return;
      _handle(OuterMessage.decode(Uint8List.fromList(frame)));
    }
  }

  void _handle(OuterMessage msg) {
    if (msg.status != PoloStatus.ok) {
      _fail('电视返回错误状态 ${msg.status.name}');
      return;
    }
    switch (msg.payload) {
      case PairingRequestAck():
        // → 告知我方期望的输入编码
        _send(
          OuterMessage(
            payload: Options(
              inputEncodings: const [
                Encoding(type: EncodingType.hexadecimal, symbolLength: 6),
              ],
              preferredRole: RoleType.input,
            ),
          ),
        );
      case Options():
        // → 锁定配置：我方为输入端、hex/6 编码
        _send(
          OuterMessage(
            payload: Configuration(
              encoding: const Encoding(
                type: EncodingType.hexadecimal,
                symbolLength: 6,
              ),
              clientRole: RoleType.input,
            ),
          ),
        );
      case ConfigurationAck():
        _startDone?.complete();
      case SecretAck():
        _finishDone?.complete();
      default:
        _fail('意外的配对消息 ${msg.payload.runtimeType}');
    }
  }

  void _fail(String reason) {
    final e = PairingException(reason);
    if (!(_startDone?.isCompleted ?? true)) _startDone!.completeError(e);
    if (!(_finishDone?.isCompleted ?? true)) _finishDone!.completeError(e);
    close();
  }

  void _onClosed() {
    _fail('连接被电视关闭');
  }
}

Uint8List? _hexToBytes(String hex) {
  if (hex.length.isOdd) return null;
  try {
    return Uint8List.fromList([
      for (var i = 0; i < hex.length; i += 2)
        int.parse(hex.substring(i, i + 2), radix: 16),
    ]);
  } on FormatException {
    return null;
  }
}
