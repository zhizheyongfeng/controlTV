/// polo 配对码 → Secret 的计算与校验（《03 通信协议设计》路径 A 配对阶段）。
library;

import 'dart:typed_data';

import 'package:crypto/crypto.dart' as c;

/// 正整数 → 最短大端字节串（对齐参考实现的 `to_bytes` 最小长度语义）。
Uint8List bigIntToBytes(BigInt v) {
  if (v == BigInt.zero) return Uint8List(1);
  var hex = v.toRadixString(16);
  if (hex.length.isOdd) hex = '0$hex';
  return Uint8List.fromList([
    for (var i = 0; i < hex.length; i += 2)
      int.parse(hex.substring(i, i + 2), radix: 16),
  ]);
}

/// 计算配对 Secret。
///
/// [clientModulus]/[clientExponent]：本地自签证书公钥；
/// [serverModulus]/[serverExponent]：TLS 握手拿到的电视证书公钥；
/// [pinTail]：6 字符 hex 配对码的后 4 字节（`bytes.fromhex(pin[2:])`）。
Uint8List computePoloSecret({
  required BigInt clientModulus,
  required BigInt clientExponent,
  required BigInt serverModulus,
  required BigInt serverExponent,
  required Uint8List pinTail,
}) {
  final d = c.sha256.convert([
    ...bigIntToBytes(clientModulus),
    ...bigIntToBytes(clientExponent),
    ...bigIntToBytes(serverModulus),
    ...bigIntToBytes(serverExponent),
    ...pinTail,
  ]);
  return Uint8List.fromList(d.bytes);
}

/// 校验电视显示的配对码：hash 首字节应等于前 2 个 hex 字符。
/// [pin] 为 6 个 hex 字符；不合法返回 false 而非抛错（留给上层报 E13）。
bool verifyPairingCode(String pin, Uint8List secret) {
  if (pin.length != 6) return false;
  final expect = int.tryParse(pin.substring(0, 2), radix: 16);
  return expect != null && secret.isNotEmpty && secret[0] == expect;
}
