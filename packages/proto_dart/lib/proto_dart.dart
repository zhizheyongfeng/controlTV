/// 遥指官方协议纯 Dart 实现（Phase 0 Spike S3 产物）。
///
/// - [wire]：最小 protobuf wire 编解码
/// - [framing]：TLS 流上的 varint 长度前缀分帧
/// - [polo]：6466 配对协议（OuterMessage 五阶段）
/// - [pairing_client]：配对会话状态机（PairingSession）
/// - [remote]：6467 遥控协议（RemoteMessage / KeyInject / KeyCodes）
/// - [remote_client]：遥控会话（RemoteSession，ping 自动应答）
/// - [pairing_secret]：配对码 → Secret 的 SHA256 计算与校验
/// - [certificate]：配对用 RSA-2048 自签证书（X.509 v3 + PKCS#8）
/// - [asn1_read]：电视证书公钥提取（Secret 计算输入）
/// - [mdns]：_androidtvremote2 服务发现（QU 单播应答）
library;

export 'src/asn1.dart';
export 'src/asn1_read.dart';
export 'src/certificate.dart';
export 'src/framing.dart';
export 'src/mdns.dart';
export 'src/pairing_client.dart';
export 'src/pairing_secret.dart';
export 'src/polo.dart';
export 'src/remote.dart';
export 'src/remote_client.dart';
export 'src/wire.dart';
