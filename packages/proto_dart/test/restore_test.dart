import 'package:proto_dart/proto_dart.dart';
import 'package:test/test.dart';

void main() {
  test('证书 PEM 往返：restoreFromPems 恢复出等价身份', () {
    final cert = generateClientCertificate();

    final restored = restoreFromPems(cert.certPem, cert.keyPem);

    // 证书字节必须完全一致（电视端按证书记住本机）
    expect(restored.certDer, cert.certDer);
    expect(restored.keyPkcs8Der, cert.keyPkcs8Der);
    expect(restored.modulus, cert.modulus);
    expect(restored.exponent, cert.exponent);
    // 私钥组件恢复（RSAPrivateKey 构造内部已校验 p·q=n）
    expect(restored.privateKey.privateExponent, isNotNull);
  });

  test('证书与私钥不匹配时抛 FormatException', () {
    final a = generateClientCertificate();
    final b = generateClientCertificate();
    expect(
      () => restoreFromPems(a.certPem, b.keyPem),
      throwsFormatException,
    );
  });
}
