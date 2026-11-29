import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:pointycastle/export.dart';
import 'package:proto_dart/proto_dart.dart';
import 'package:test/test.dart';

void main() {
  late ClientCertificate cc;

  setUpAll(() {
    cc = generateClientCertificate(hostname: 'yaozhi-test');
  });

  test('自签验签（pointycastle SHA-256/RSA）', () {
    final verifier = Signer('SHA-256/RSA')
      ..init(false, PublicKeyParameter<RSAPublicKey>(cc.publicKey));
    // 证书结构本身由 BoringSSL/openssl 外部验证；这里验证签名器输出可复核
    final signer = Signer('SHA-256/RSA')
      ..init(true, PrivateKeyParameter<RSAPrivateKey>(cc.privateKey));
    final msg = Uint8List.fromList(utf8.encode('spike-s3'));
    final sig = signer.generateSignature(msg) as RSASignature;
    expect(verifier.verifySignature(msg, sig), isTrue);
  });

  test('公钥组件齐全（配对 Secret 计算输入）', () {
    expect(cc.modulus.bitLength, 2048);
    expect(cc.exponent, BigInt.from(65537));
  });

  test('PEM 往返：base64 解码 == DER', () {
    final pem = cc.certPem;
    expect(pem.startsWith('-----BEGIN CERTIFICATE-----'), isTrue);
    final b64 = pem
        .replaceAll('-----BEGIN CERTIFICATE-----', '')
        .replaceAll('-----END CERTIFICATE-----', '')
        .replaceAll('\n', '');
    expect(Uint8List.fromList(base64Decode(b64)), cc.certDer);
    expect(cc.keyPem.startsWith('-----BEGIN PRIVATE KEY-----'), isTrue);
  });

  test('SecurityContext 接受手写证书/私钥（BoringSSL 校验）', () {
    final ctx = SecurityContext(withTrustedRoots: false)
      ..useCertificateChainBytes(utf8.encode(cc.certPem))
      ..usePrivateKeyBytes(utf8.encode(cc.keyPem));
    expect(ctx, isNotNull);
  });

  test('mTLS 回环握手：自签证书可完成双向认证', () async {
    // 服务端用另一份自签证书当服务端证书；客户端用 cc 做客户端认证
    final serverCert = generateClientCertificate(hostname: 'yaozhi-server');

    final serverCtx = SecurityContext(withTrustedRoots: false)
      ..useCertificateChainBytes(utf8.encode(serverCert.certPem))
      ..usePrivateKeyBytes(utf8.encode(serverCert.keyPem))
      // 服务端信任客户端自签证书（TOFU 同款信任模型）
      ..setTrustedCertificatesBytes(utf8.encode(cc.certPem))
      ..setClientAuthoritiesBytes(utf8.encode(cc.certPem));

    final clientCtx = SecurityContext(withTrustedRoots: false)
      ..useCertificateChainBytes(utf8.encode(cc.certPem))
      ..usePrivateKeyBytes(utf8.encode(cc.keyPem));

    final server = await SecureServerSocket.bind(
      '127.0.0.1',
      0,
      serverCtx,
      requireClientCertificate: true,
    );
    addTearDown(() => server.close());

    final received = Completer<Uint8List>();
    server.listen((socket) {
      socket.listen((data) {
        if (!received.isCompleted) {
          received.complete(Uint8List.fromList(data));
          socket.destroy(); // 收到即收线：验证点只在握手 + 客户端→服务端
        }
      });
    });

    final client = await SecureSocket.connect(
      '127.0.0.1',
      server.port,
      context: clientCtx,
      onBadCertificate: (_) => true, // 自签 TOFU（电视场景同款信任模型）
    );
    client.write('spike-s3-mtls');
    await client.flush();

    expect(
      await received.future.timeout(const Duration(seconds: 10)),
      utf8.encode('spike-s3-mtls'),
    );
    client.destroy();
  }, timeout: const Timeout(Duration(minutes: 2)));
}
