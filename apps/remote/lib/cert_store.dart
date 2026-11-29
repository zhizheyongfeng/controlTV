/// 配对证书持久化：生成一次、落盘复用。
///
/// 电视端按证书识别本机（TOFU）——换证书等于变成新设备要重新配对，
/// 所以重启/重装后必须恢复同一份证书。
library;

import 'dart:io';

import 'package:path_provider/path_provider.dart';
import 'package:proto_dart/proto_dart.dart';

class CertStore {
  static const _certName = 'yaozhi_cert.pem';
  static const _keyName = 'yaozhi_key.pem';

  static Future<File> _file(String name) async => File(
        '${(await getApplicationDocumentsDirectory()).path}/$name',
      );

  /// 已有证书 → 恢复；没有/损坏 → 生成新的并落盘。
  static Future<ClientCertificate> loadOrCreate() async {
    final certFile = await _file(_certName);
    final keyFile = await _file(_keyName);
    if (await certFile.exists() && await keyFile.exists()) {
      try {
        return restoreFromPems(
          await certFile.readAsString(),
          await keyFile.readAsString(),
        );
      } on FormatException {
        // 损坏：重新生成（代价 = 对电视重新配对一次）
      }
    }
    final cert = generateClientCertificate();
    await certFile.writeAsString(cert.certPem);
    await keyFile.writeAsString(cert.keyPem);
    return cert;
  }
}
