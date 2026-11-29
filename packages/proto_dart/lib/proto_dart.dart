/// 遥指官方协议纯 Dart 实现（Phase 0 Spike S3 产物）。
///
/// - [wire]：最小 protobuf wire 编解码
/// - [polo]：6466 配对协议（OuterMessage 五阶段）
/// - [remote]：6467 遥控协议（RemoteMessage / KeyInject / KeyCodes）
/// - [pairing_secret]：配对码 → Secret 的 SHA256 计算与校验
/// - [certificate]：配对用 RSA-2048 自签证书（X.509 v3 + PKCS#8）
library;

export 'src/asn1.dart';
export 'src/certificate.dart';
export 'src/pairing_secret.dart';
export 'src/polo.dart';
export 'src/remote.dart';
export 'src/wire.dart';
