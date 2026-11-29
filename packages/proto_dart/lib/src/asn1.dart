/// 最小 ASN.1 DER 编码（仅 X.509 自签证书 + PKCS#8 私钥所需原语）。
///
/// 不引入 asn1lib 等依赖：编码子集固定（证书结构由本包内 certificate.dart
/// 独占），解码侧由 dart:io BoringSSL / openssl 外部验证。
library;

import 'dart:convert';
import 'dart:typed_data';

/// 长度编码（DER definite form）。
Uint8List _len(int n) {
  if (n < 0x80) return Uint8List.fromList([n]);
  final bytes = <int>[];
  var v = n;
  while (v > 0) {
    bytes.insert(0, v & 0xff);
    v >>= 8;
  }
  return Uint8List.fromList([0x80 | bytes.length, ...bytes]);
}

/// TLV 组装：tag + 长度 + body。
Uint8List _tlv(int tag, List<int> body) =>
    Uint8List.fromList([tag, ..._len(body.length), ...body]);

/// SEQUENCE (0x30)。
Uint8List derSeq(List<int> body) => _tlv(0x30, body);

/// SET OF (0x31)。
Uint8List derSet(List<int> body) => _tlv(0x31, body);

/// INTEGER (0x02)：正整数，最高位置 1 时补 0x00 符号字节。
Uint8List derInt(BigInt v) {
  if (v < BigInt.zero) {
    throw ArgumentError('仅支持非负整数（证书字段都是非负的）');
  }
  if (v == BigInt.zero) return _tlv(0x02, [0]);
  var hex = v.toRadixString(16);
  if (hex.length.isOdd) hex = '0$hex';
  final body = <int>[
    for (var i = 0; i < hex.length; i += 2)
      int.parse(hex.substring(i, i + 2), radix: 16),
  ];
  if (body[0] & 0x80 != 0) body.insert(0, 0);
  return _tlv(0x02, body);
}

/// BOOLEAN (0x01)。
Uint8List derBool(bool v) => _tlv(0x01, [v ? 0xff : 0x00]);

/// NULL (0x05 0x00)。
Uint8List derNull() => _tlv(0x05, const []);

/// OBJECT IDENTIFIER (0x06)。
Uint8List derOid(String dotted) {
  final arcs = dotted.split('.').map(int.parse).toList();
  final out = <int>[40 * arcs[0] + arcs[1]];
  for (final arc in arcs.skip(2)) {
    // base-128，除末段外最高位置 1
    var v = arc;
    final group = <int>[v & 0x7f];
    v >>= 7;
    while (v > 0) {
      group.insert(0, (v & 0x7f) | 0x80);
      v >>= 7;
    }
    out.addAll(group);
  }
  return _tlv(0x06, out);
}

/// OCTET STRING (0x04)。
Uint8List derOctet(List<int> body) => _tlv(0x04, body);

/// BIT STRING (0x03)：无未用位（首字节 0x00）。
Uint8List derBit(List<int> body) => _tlv(0x03, [0x00, ...body]);

/// UTF8String (0x0C)。
Uint8List derUtf8(String s) => _tlv(0x0c, utf8.encode(s));

/// UTCTime (0x17)：YYMMDDHHMMSSZ（证书有效期 < 2050 年适用）。
Uint8List derUtc(DateTime utc) {
  assert(utc.year >= 1950 && utc.year < 2050, 'UTCTime 适用范围');
  String two(int v) => v.toString().padLeft(2, '0');
  final s =
      '${two(utc.year % 100)}${two(utc.month)}${two(utc.day)}'
      '${two(utc.hour)}${two(utc.minute)}${two(utc.second)}Z';
  return _tlv(0x17, s.codeUnits);
}

/// context tag：EXPLICIT 构造型 [n]（0xA0 + n）。
Uint8List derExplicit(int n, List<int> body) => _tlv(0xa0 + n, body);

/// context tag：IMPLICIT 原子型 [n]（仅 SAN dNSName [2] 用到）。
Uint8List derImplicit(int n, List<int> body) => _tlv(0x80 + n, body);

/// 常用 OID。
const oidRsaEncryption = '1.2.840.113549.1.1.1';
const oidSha256Rsa = '1.2.840.113549.1.1.11';
const oidCommonName = '2.5.4.3';
const oidBasicConstraints = '2.5.29.19';
const oidSubjectAltName = '2.5.29.17';
