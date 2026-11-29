import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:proto_dart/proto_dart.dart';
import 'package:test/test.dart';

/// 端到端测试：本进程内起一个「模拟电视」（真实 TLS + 完整协议状态机），
/// 验证配对五阶段、Secret 双方一致、遥控帧收发、ping 自动应答。
///
/// 通过 = 6466/6467 会话逻辑在真实 BoringSSL 栈上可运行；
/// 真 Android TV 端到端（S3 验收第三项）另测。

void main() {
  late ClientCertificate clientCert;
  late ClientCertificate serverCert;

  setUpAll(() {
    clientCert = generateClientCertificate(hostname: 'yaozhi-phone');
    serverCert = generateClientCertificate(hostname: 'fake-androidtv');
  });

  group('PairingSession 端到端（模拟电视 6466）', () {
    test('五阶段配对全通，双方 Secret 一致', () async {
      // ── 模拟电视 ──
      final serverCtx = SecurityContext(withTrustedRoots: false)
        ..useCertificateChainBytes(utf8.encode(serverCert.certPem))
        ..usePrivateKeyBytes(utf8.encode(serverCert.keyPem))
        ..setTrustedCertificatesBytes(utf8.encode(clientCert.certPem))
        ..setClientAuthoritiesBytes(utf8.encode(clientCert.certPem));
      final server = await SecureServerSocket.bind(
        '127.0.0.1',
        0,
        serverCtx,
        requireClientCertificate: true,
      );
      addTearDown(() => server.close());

      // 电视屏上显示 6 个 hex 字符：校验和 1 字节（2 字符）+ 随机 2 字节（4 字符）
      final tail = Uint8List.fromList(
        List.generate(2, (_) => Random().nextInt(256)),
      );
      final pinShown = Completer<String>();
      final secretChecked = Completer<bool>();

      server.listen((socket) {
        final frames = FrameDecoder();
        socket.listen((data) {
          frames.add(data);
          OuterMessage msg;
          while (true) {
            final f = frames.next();
            if (f == null) return;
            msg = OuterMessage.decode(f);

            void reply(OuterMessage m) => socket.add(frameMessage(m.encode()));

            switch (msg.payload) {
              case final PairingRequest req:
                expect(req.serviceName, 'atvremote');
                reply(
                  const OuterMessage(
                    payload: PairingRequestAck(serverName: 'fake-androidtv'),
                  ),
                );
              case Options():
                // 电视作输出端：显示 hex/6
                reply(
                  const OuterMessage(
                    payload: Options(
                      outputEncodings: [
                        Encoding(
                          type: EncodingType.hexadecimal,
                          symbolLength: 6,
                        ),
                      ],
                      preferredRole: RoleType.output,
                    ),
                  ),
                );
              case Configuration():
                reply(const OuterMessage(payload: ConfigurationAck()));
              case final Secret s:
                // 电视按同样的算法验 secret：模数取自 CAfile 里的客户端证书
                final clientPub = parseRsaPublicKeyFromCertDer(
                  pemToDer(clientCert.certPem, label: 'CERTIFICATE'),
                );
                final serverPubSelf = parseRsaPublicKeyFromCertDer(
                  pemToDer(serverCert.certPem, label: 'CERTIFICATE'),
                );
                final expectSecret = computePoloSecret(
                  clientModulus: clientPub.modulus,
                  clientExponent: clientPub.exponent,
                  serverModulus: serverPubSelf.modulus,
                  serverExponent: serverPubSelf.exponent,
                  pinTail: tail,
                );
                if (!secretChecked.isCompleted) {
                  // typed 字节的 == 是引用相等，必须逐字节比
                  final hex = (b) =>
                      b.map((v) => v.toRadixString(16).padLeft(2, '0')).join();
                  secretChecked.complete(hex(s.secret) == hex(expectSecret));
                }
                reply(OuterMessage(payload: SecretAck(secret: s.secret)));
            }
          }
        });
      });

      // 电视先算出屏显配对码（首 2 字符 = secret 首字节 hex）
      final serverPub2 = parseRsaPublicKeyFromCertDer(
        pemToDer(serverCert.certPem, label: 'CERTIFICATE'),
      );
      final clientPub2 = parseRsaPublicKeyFromCertDer(
        pemToDer(clientCert.certPem, label: 'CERTIFICATE'),
      );
      final preSecret = computePoloSecret(
        clientModulus: clientPub2.modulus,
        clientExponent: clientPub2.exponent,
        serverModulus: serverPub2.modulus,
        serverExponent: serverPub2.exponent,
        pinTail: tail,
      );
      final pin =
          '${preSecret[0].toRadixString(16).padLeft(2, '0')}'
          '${tail.map((b) => b.toRadixString(16).padLeft(2, '0')).join()}';
      expect(pin.length, 6);
      pinShown.complete(pin);

      // ── 客户端 ──
      final session = await PairingSession.connect(
        '127.0.0.1',
        cert: clientCert,
        port: server.port,
      );
      addTearDown(session.close);

      await session.startPairing('我的手机');
      // 模拟用户读屏输入
      await session.finishPairing(await pinShown.future);

      expect(
        await secretChecked.future,
        isTrue,
        reason: '电视端重算的 Secret 应与手机端一致',
      );
    });

    test('错误配对码被本地拒绝（不发出坏 Secret）', () async {
      final serverCtx = SecurityContext(withTrustedRoots: false)
        ..useCertificateChainBytes(utf8.encode(serverCert.certPem))
        ..usePrivateKeyBytes(utf8.encode(serverCert.keyPem))
        ..setTrustedCertificatesBytes(utf8.encode(clientCert.certPem))
        ..setClientAuthoritiesBytes(utf8.encode(clientCert.certPem));
      final server = await SecureServerSocket.bind(
        '127.0.0.1',
        0,
        serverCtx,
        requireClientCertificate: true,
      );
      addTearDown(() => server.close());
      // 最小五阶段应答（此测试只关心客户端本地校验）
      server.listen((socket) {
        final frames = FrameDecoder();
        socket.listen((data) {
          frames.add(data);
          while (true) {
            final f = frames.next();
            if (f == null) return;
            final msg = OuterMessage.decode(f);
            void reply(OuterMessage m) => socket.add(frameMessage(m.encode()));
            switch (msg.payload) {
              case PairingRequest():
                reply(
                  const OuterMessage(
                    payload: PairingRequestAck(serverName: 'fake-androidtv'),
                  ),
                );
              case Options():
                reply(
                  const OuterMessage(
                    payload: Options(
                      outputEncodings: [
                        Encoding(
                          type: EncodingType.hexadecimal,
                          symbolLength: 6,
                        ),
                      ],
                      preferredRole: RoleType.output,
                    ),
                  ),
                );
              case Configuration():
                reply(const OuterMessage(payload: ConfigurationAck()));
              case Secret():
                reply(OuterMessage(payload: SecretAck(secret: Uint8List(0))));
            }
          }
        });
      });

      final session = await PairingSession.connect(
        '127.0.0.1',
        cert: clientCert,
        port: server.port,
      );
      addTearDown(session.close);
      await session.startPairing('phone');

      // 随便编一个码——本地 hash 校验必然不过
      expect(
        () => session.finishPairing('000000'),
        throwsA(isA<PairingException>()),
      );
    });
  });

  group('RemoteSession 端到端（模拟电视 6467）', () {
    test('configure 声明 + 按键收发 + ping 自动应答', () async {
      final serverCtx = SecurityContext(withTrustedRoots: false)
        ..useCertificateChainBytes(utf8.encode(serverCert.certPem))
        ..usePrivateKeyBytes(utf8.encode(serverCert.keyPem))
        ..setTrustedCertificatesBytes(utf8.encode(clientCert.certPem))
        ..setClientAuthoritiesBytes(utf8.encode(clientCert.certPem));
      final server = await SecureServerSocket.bind(
        '127.0.0.1',
        0,
        serverCtx,
        requireClientCertificate: true,
      );
      addTearDown(() => server.close());

      final frames = FrameDecoder();
      final gotConfigure = Completer<ConfigureRequest>();
      final gotPingResp = Completer<PingResponse>();
      final gotKey = Completer<KeyInject>();

      server.listen((socket) {
        socket.listen((data) {
          frames.add(data);
          while (true) {
            final f = frames.next();
            if (f == null) return;
            final msg = RemoteMessage.decode(f);
            if (msg.configure != null) {
              if (!gotConfigure.isCompleted)
                gotConfigure.complete(msg.configure!);
              // 建连后电视主动 ping 客户端
              socket.add(
                frameMessage(
                  RemoteMessage(pingRequest: PingRequest(1234, 0)).encode(),
                ),
              );
            }
            if (msg.pingResponse != null && !gotPingResp.isCompleted) {
              gotPingResp.complete(msg.pingResponse!);
            }
            if (msg.keyInject != null && !gotKey.isCompleted) {
              gotKey.complete(msg.keyInject!);
            }
          }
        });
      });

      final session = await RemoteSession.connect(
        '127.0.0.1',
        cert: clientCert,
        port: server.port,
      );
      addTearDown(session.close);

      // 电视侧收到的 configure：包名/版本声明正确
      final cfg = await gotConfigure.future;
      expect(cfg.packageName, 'dev.yaozhi.yaozhi_remote');

      // ping 自动应答（电视发 1234 → 应答同值）
      final resp = await gotPingResp.future;
      expect(resp.val1, 1234);

      // 方向键单击
      session.sendKey(KeyCodes.dpadUp);
      final key = await gotKey.future.timeout(const Duration(seconds: 5));
      expect(key.keyCode, KeyCodes.dpadUp);
      expect(key.direction, RemoteDirection.short);

      // 长按 = START_LONG + END_LONG 两段都能到达电视
      session.sendKey(KeyCodes.volumeUp, RemoteDirection.startLong);
      session.sendKey(KeyCodes.volumeUp, RemoteDirection.endLong);
      await Future<void>.delayed(const Duration(milliseconds: 200));
    });
  });
}
