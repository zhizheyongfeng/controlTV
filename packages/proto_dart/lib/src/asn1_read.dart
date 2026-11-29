/// 最小 ASN.1 DER 读取——仅用于从电视端证书 DER 提取 RSA 公钥。
///
/// 背景：dart:io 的 `X509Certificate` 只暴露 subject/issuer/pem 等展示信息，
/// 而 polo 配对的 Secret 计算需要电视证书的**模数与指数**，必须自己解析
/// SubjectPublicKeyInfo。
library;

import 'dart:convert';
import 'dart:typed_data';

/// 解析出的 TLV 节点。
class DerNode {
  final int tag; // 原始 tag 字节（含构造型比特）
  final Uint8List body;
  const DerNode(this.tag, this.body);

  bool get isConstructed => tag & 0x20 != 0;

  /// 若为 INTEGER 返回值（含符号位处理，证书字段均为正数）。
  BigInt get asInteger {
    if (tag != 0x02) throw const FormatException('非 INTEGER 节点');
    return _bytesToBigInt(body);
  }

  /// 构造节点的直接子节点。
  List<DerNode> get children {
    if (!isConstructed) throw const FormatException('非构造型节点无子节点');
    final out = <DerNode>[];
    var pos = 0;
    while (pos < body.length) {
      final tag = body[pos++];
      final lenByte = body[pos++];
      int len;
      if (lenByte & 0x80 == 0) {
        len = lenByte;
      } else {
        final n = lenByte & 0x7f;
        len = 0;
        for (var i = 0; i < n; i++) {
          len = (len << 8) | body[pos++];
        }
      }
      out.add(DerNode(tag, Uint8List.sublistView(body, pos, pos + len)));
      pos += len;
    }
    return out;
  }
}

BigInt _bytesToBigInt(Uint8List b) {
  var v = BigInt.zero;
  for (final byte in b) {
    v = (v << 8) | BigInt.from(byte);
  }
  return v;
}

/// 从 X.509 证书 DER 提取 RSA 公钥（modulus, exponent）。
///
/// 证书结构固定：Certificate{ tbsCertificate, sigAlg, sig }；
/// tbsCertificate 子序：[0]version, serial, sigAlg, issuer, validity, subject,
/// **subjectPublicKeyInfo**（第 7 个，0 基下标 6；无 version 时整体前移）。
({BigInt modulus, BigInt exponent}) parseRsaPublicKeyFromCertDer(
  Uint8List der,
) {
  final cert = DerNode(
    der[0],
    Uint8List.sublistView(der, _tlvContentStart(der, 0)),
  );
  final tbsChildren = cert.children[0].children;
  // 找 SPKI：最后一个「tag 0x30 且子节点第一个也是 0x30」的稳定法不可靠，
  // 直接按位置：A0(version) 可能缺省 → SPKI 是 serial 之后的第 5 个元素。
  final spki = tbsChildren.firstWhere(
    _looksLikeSpki,
    orElse: () => throw const FormatException('证书中未找到 SubjectPublicKeyInfo'),
  );
  final spkiChildren = spki.children; // [AlgorithmIdentifier, BIT STRING]
  final bitString = spkiChildren[1]; // 0x03
  // BIT STRING body 首字节为未用位数（0），其后是完整 DER 的 RSAPublicKey
  final rsaStart = _tlvContentStart(bitString.body, 1);
  final rsa = DerNode(
    bitString.body[1],
    Uint8List.sublistView(bitString.body, rsaStart),
  ).children; // [INTEGER n, INTEGER e]
  return (modulus: rsa[0].asInteger, exponent: rsa[1].asInteger);
}

bool _looksLikeSpki(DerNode n) {
  if (n.tag != 0x30) return false;
  try {
    final c = n.children;
    if (c.length != 2 || c[0].tag != 0x30 || c[1].tag != 0x03) return false;
    final alg = c[0].children; // SEQUENCE{ OID, NULL/参数 }
    return alg.isNotEmpty && alg[0].tag == 0x06;
  } on FormatException {
    return false;
  }
}

/// TLV 内容区起点：[pos] 指向 tag 字节，跳过 tag(1) + 长度域（短式 1 / 长式 n）。
int _tlvContentStart(Uint8List buf, int pos) {
  final lenByte = buf[pos + 1];
  if (lenByte & 0x80 == 0) return pos + 2;
  return pos + 2 + (lenByte & 0x7f);
}

/// 从 PEM 文本提取首个证书的 DER。
Uint8List pemToDer(String pem, {required String label}) {
  final b64 = pem
      .replaceAll('-----BEGIN $label-----', '')
      .replaceAll('-----END $label-----', '')
      .replaceAll(RegExp(r'\s'), '');
  return Uint8List.fromList(base64Decode(b64));
}

/// 把一段完整 DER 的根 TLV 包成 [DerNode]（PKCS#8 等非证书结构用）。
DerNode parseDer(List<int> der) {
  if (der.length < 2) throw const FormatException('DER 过短');
  final bytes = Uint8List.fromList(der);
  return DerNode(der[0], Uint8List.sublistView(bytes, _tlvContentStart(bytes, 0)));
}
