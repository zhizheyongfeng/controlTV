// 遥指配对证书生成示例（tool 脚本，不入产物包）。
// 用法：dart run tool/gen_cert_example.dart
import 'package:proto_dart/proto_dart.dart';

void main() {
  final cc = generateClientCertificate(hostname: 'openssl-check');
  print(cc.certPem);
  print(cc.keyPem);
}
