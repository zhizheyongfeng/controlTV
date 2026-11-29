/// polo 配对用客户端自签证书（RSA-2048，SHA256withRSA）。
///
/// 与参考实现（androidtvremote2/certificate_generator.py）对齐的关键点：
/// - CN = hostname，SAN dNSName = hostname；
/// - BasicConstraints cA=true, pathLen=0（critical）；
/// - serial = 1000，有效期 10 年，v3。
/// 证书在首次连接前生成一次并持久化（配对成功后电视端记住它，M1 接入存储）。
library;

import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:pointycastle/export.dart';

import 'asn1.dart';
import 'asn1_read.dart';

/// 生成的客户端身份：证书 DER + 私钥（PKCS#8 DER）+ 公钥组件。
class ClientCertificate {
  final Uint8List certDer;
  final Uint8List keyPkcs8Der;
  final RSAPublicKey publicKey;
  final RSAPrivateKey privateKey;

  const ClientCertificate({
    required this.certDer,
    required this.keyPkcs8Der,
    required this.publicKey,
    required this.privateKey,
  });

  /// 配对 Secret 计算所需的模数/指数（《03》§2.1 配对阶段）。
  BigInt get modulus => publicKey.modulus!;
  BigInt get exponent => publicKey.exponent!;

  String get certPem => toPem('CERTIFICATE', certDer);
  String get keyPem => toPem('PRIVATE KEY', keyPkcs8Der);
}

/// 生成自签证书。[hostname] 仅作为 CN/SAN 内容，不参与任何网络验证
///（电视端按 TOFU 记住证书本身）。
ClientCertificate generateClientCertificate({
  String hostname = 'yaozhi-client',
}) {
  final rng = FortunaRandom();
  final seed = Random.secure();
  rng.seed(
    KeyParameter(
      Uint8List.fromList(List.generate(32, (_) => seed.nextInt(256))),
    ),
  );

  final keyParams = RSAKeyGeneratorParameters(BigInt.from(65537), 2048, 64);
  final keyGen = RSAKeyGenerator()..init(ParametersWithRandom(keyParams, rng));
  final pair = keyGen.generateKeyPair();
  final pub = pair.publicKey as RSAPublicKey;
  final priv = pair.privateKey as RSAPrivateKey;

  final certDer = _buildCert(pub: pub, priv: priv, hostname: hostname);
  final keyDer = _buildPkcs8(priv: priv);

  return ClientCertificate(
    certDer: certDer,
    keyPkcs8Der: keyDer,
    publicKey: pub,
    privateKey: priv,
  );
}

// ── X.509 v3 自签证书 ──

Uint8List _buildCert({
  required RSAPublicKey pub,
  required RSAPrivateKey priv,
  required String hostname,
}) {
  final sigAlg = derSeq([...derOid(oidSha256Rsa), ...derNull()]);

  final name = derSeq([
    // RDNSequence: SET { SEQUENCE { OID CN, UTF8String hostname } }
    ...derSet([
      ...derSeq([...derOid(oidCommonName), ...derUtf8(hostname)]),
    ]),
  ]);

  final now = DateTime.now().toUtc();
  final validity = derSeq([
    ...derUtc(now.subtract(const Duration(days: 1))),
    ...derUtc(now.add(const Duration(days: 10 * 365))),
  ]);

  final spki = derSeq([
    ...derSeq([...derOid(oidRsaEncryption), ...derNull()]),
    ...derBit(derSeq([...derInt(pub.modulus!), ...derInt(pub.exponent!)])),
  ]);

  final basicConstraints = derSeq([
    ...derOid(oidBasicConstraints),
    ...derBool(true), // critical
    ...derOctet(derSeq([...derBool(true), ...derInt(BigInt.zero)])),
  ]);
  final san = derSeq([
    ...derOid(oidSubjectAltName),
    ...derOctet(
      derSeq([...derImplicit(2, hostname.codeUnits)]),
    ), // dNSName [2] = IA5
  ]);
  final extensions = derExplicit(3, derSeq([...basicConstraints, ...san]));

  final tbs = derSeq([
    ...derExplicit(0, derInt(BigInt.two)), // v3
    ...derInt(BigInt.from(1000)), // serial
    ...sigAlg,
    ...name, // issuer == subject（自签）
    ...validity,
    ...name,
    ...spki,
    ...extensions,
  ]);

  final signer = Signer('SHA-256/RSA')
    ..init(true, PrivateKeyParameter<RSAPrivateKey>(priv));
  final signature = (signer.generateSignature(tbs) as RSASignature).bytes;

  return derSeq([...tbs, ...sigAlg, ...derBit(signature)]);
}

// ── PKCS#8 私钥（内嵌 PKCS#1 CRT 全参数）──

Uint8List _buildPkcs8({required RSAPrivateKey priv}) {
  final n = priv.modulus!;
  final e = BigInt.from(65537);
  final d = priv.privateExponent!;
  final p = priv.p!;
  final q = priv.q!;
  final dp = d % (p - BigInt.one);
  final dq = d % (q - BigInt.one);
  final qInv = q.modInverse(p);

  final pkcs1 = derSeq([
    ...derInt(BigInt.zero),
    ...derInt(n),
    ...derInt(e),
    ...derInt(d),
    ...derInt(p),
    ...derInt(q),
    ...derInt(dp),
    ...derInt(dq),
    ...derInt(qInv),
  ]);

  return derSeq([
    ...derInt(BigInt.zero), // PrivateKeyInfo version
    ...derSeq([...derOid(oidRsaEncryption), ...derNull()]),
    ...derOctet(pkcs1),
  ]);
}

// ── PEM ──

String toPem(String label, Uint8List der) {
  final b64 = base64Encode(der);
  final lines = <String>[];
  for (var i = 0; i < b64.length; i += 64) {
    lines.add(b64.substring(i, i + 64 > b64.length ? b64.length : i + 64));
  }
  return '-----BEGIN $label-----\n${lines.join('\n')}\n-----END $label-----\n';
}

// ── 持久化恢复 ──

/// 从已保存的 PEM 恢复身份。证书只生成一次：配对成功后电视按证书
/// 记住本机，重启/重装必须复用同一证书，否则电视端视为新设备需重新配对。
ClientCertificate restoreFromPems(String certPem, String keyPem) {
  final certDer = pemToDer(certPem, label: 'CERTIFICATE');
  final keyDer = pemToDer(keyPem, label: 'PRIVATE KEY');

  final pub = parseRsaPublicKeyFromCertDer(certDer);
  // PKCS#8: SEQ{ INT 0, AlgorithmIdentifier, OCTET(PKCS#1 全参数) }
  final pkcs1 = parseDer(keyDer).children[2];
  final k = parseDer(pkcs1.body).children;
  if (k.length < 6) throw const FormatException('PKCS#8 私钥结构不完整');
  final n = k[1].asInteger;
  final e = k[2].asInteger;
  final d = k[3].asInteger;
  final p = k[4].asInteger;
  final q = k[5].asInteger;
  if (n != pub.modulus || e != pub.exponent) {
    throw const FormatException('证书与私钥不匹配');
  }
  return ClientCertificate(
    certDer: certDer,
    keyPkcs8Der: keyDer,
    publicKey: RSAPublicKey(n, e),
    privateKey: RSAPrivateKey(n, d, p, q),
  );
}
