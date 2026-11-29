/// polo 配对协议（google-tv-pairing-protocol，端口 6466，TLS 双证书）。
///
/// 流程（客户端视角，《03 通信协议设计》路径 A）：
/// 1. TLS 连 6466（客户端出示自签 RSA-2048 证书）
/// 2. 发 PairingRequest(service_name='atvremote', client_name)
/// 3. 收 PairingRequestAck → 发 Options(role=INPUT, 编码=HEXADECIMAL/6)
/// 4. 收 Options → 发 Configuration(client_role=INPUT, encoding=HEXADECIMAL/6)
/// 5. 收 ConfigurationAck → 电视屏显示 6 字符 hex 配对码（前 2 字符为校验）
/// 6. 用户输入配对码 → 校验 + 计算 Secret → 发 Secret
/// 7. 收 SecretAck → 配对完成，持久化客户端证书
///
/// Secret = SHA256(bigEndian(clientModulus) ‖ bigEndian(clientExponent)
///           ‖ bigEndian(serverModulus) ‖ bigEndian(serverExponent) ‖ pin后4字节)
/// 且 hash 首字节 == int(pin前2字符, 16)。
library;

import 'dart:convert';
import 'dart:typed_data';

import 'wire.dart';

/// OuterMessage.Status。
enum PoloStatus {
  ok(200),
  error(400),
  badConfiguration(401),
  badSecret(402);

  const PoloStatus(this.value);
  final int value;

  static PoloStatus fromValue(int v) => PoloStatus.values.firstWhere(
    (s) => s.value == v,
    orElse: () => throw FormatException('未知 polo 状态: $v'),
  );
}

/// Options.Encoding.EncodingType。
enum EncodingType {
  unknown(0),
  alphanumeric(1),
  numeric(2),
  hexadecimal(3),
  qrcode(4);

  const EncodingType(this.value);
  final int value;
}

/// Options.RoleType。
enum RoleType {
  unknown(0),
  input(1),
  output(2);

  const RoleType(this.value);
  final int value;
}

/// Options.Encoding 子消息。
class Encoding {
  final EncodingType type;
  final int symbolLength;

  const Encoding({required this.type, required this.symbolLength});

  List<int> encode() {
    final w = PbWriter()..varint(1, type.value);
    w.varint(2, symbolLength);
    return w.take();
  }

  static Encoding decode(Uint8List buf) {
    var type = EncodingType.unknown;
    var len = 0;
    for (final f in readFields(buf)) {
      if (f.number == 1 && f.wireType == 0) type = _encType(f.varint);
      if (f.number == 2 && f.wireType == 0) len = f.varint;
    }
    return Encoding(type: type, symbolLength: len);
  }

  @override
  bool operator ==(Object o) =>
      o is Encoding && o.type == type && o.symbolLength == symbolLength;
  @override
  int get hashCode => Object.hash(type, symbolLength);
}

EncodingType _encType(int v) => EncodingType.values.firstWhere(
  (e) => e.value == v,
  orElse: () => EncodingType.unknown,
);

/// ── OuterMessage 的五种 payload 变体 ──

class PairingRequest {
  final String serviceName; // 'atvremote'
  final String clientName;
  const PairingRequest({required this.serviceName, required this.clientName});

  List<int> encode() {
    // proto2 required 字段：即使为空也必须序列化
    final w = PbWriter();
    _putStringAlways(w, 1, serviceName);
    _putStringAlways(w, 2, clientName);
    return w.take();
  }

  static PairingRequest decode(Uint8List buf) {
    var service = '', client = '';
    for (final f in readFields(buf)) {
      if (f.number == 1 && f.wireType == 2) service = _utf8(f.bytes);
      if (f.number == 2 && f.wireType == 2) client = _utf8(f.bytes);
    }
    return PairingRequest(serviceName: service, clientName: client);
  }

  @override
  bool operator ==(Object o) =>
      o is PairingRequest &&
      o.serviceName == serviceName &&
      o.clientName == clientName;
  @override
  int get hashCode => Object.hash(serviceName, clientName);
}

class PairingRequestAck {
  final String? serverName;
  const PairingRequestAck({this.serverName});

  List<int> encode() {
    final w = PbWriter();
    if (serverName case final n?) _putStringAlways(w, 1, n);
    return w.take();
  }

  static PairingRequestAck decode(Uint8List buf) {
    String? name;
    for (final f in readFields(buf)) {
      if (f.number == 1 && f.wireType == 2) name = _utf8(f.bytes);
    }
    return PairingRequestAck(serverName: name);
  }
}

class Options {
  final List<Encoding> inputEncodings;
  final List<Encoding> outputEncodings;
  final RoleType preferredRole;
  const Options({
    this.inputEncodings = const [],
    this.outputEncodings = const [],
    this.preferredRole = RoleType.unknown,
  });

  List<int> encode() {
    final w = PbWriter();
    for (final e in inputEncodings) w.bytes(1, e.encode());
    for (final e in outputEncodings) w.bytes(2, e.encode());
    w.varint(3, preferredRole.value);
    return w.take();
  }

  static Options decode(Uint8List buf) {
    final in_ = <Encoding>[], out = <Encoding>[];
    var role = RoleType.unknown;
    for (final f in readFields(buf)) {
      if (f.number == 1 && f.wireType == 2) in_.add(Encoding.decode(f.bytes));
      if (f.number == 2 && f.wireType == 2) out.add(Encoding.decode(f.bytes));
      if (f.number == 3 && f.wireType == 0) role = _role(f.varint);
    }
    return Options(
      inputEncodings: in_,
      outputEncodings: out,
      preferredRole: role,
    );
  }
}

class Configuration {
  final Encoding encoding;
  final RoleType clientRole;
  const Configuration({required this.encoding, required this.clientRole});

  List<int> encode() {
    final w = PbWriter()..bytes(1, encoding.encode());
    w.varint(2, clientRole.value);
    return w.take();
  }

  static Configuration decode(Uint8List buf) {
    var enc = const Encoding(type: EncodingType.unknown, symbolLength: 0);
    var role = RoleType.unknown;
    for (final f in readFields(buf)) {
      if (f.number == 1 && f.wireType == 2) enc = Encoding.decode(f.bytes);
      if (f.number == 2 && f.wireType == 0) role = _role(f.varint);
    }
    return Configuration(encoding: enc, clientRole: role);
  }

  @override
  bool operator ==(Object o) =>
      o is Configuration &&
      o.encoding == encoding &&
      o.clientRole == clientRole;
  @override
  int get hashCode => Object.hash(encoding, clientRole);
}

class ConfigurationAck {
  const ConfigurationAck();
  List<int> encode() => <int>[];
  static ConfigurationAck decode(Uint8List _) => const ConfigurationAck();
}

class Secret {
  final Uint8List secret;
  const Secret({required this.secret});

  List<int> encode() {
    // proto2 required bytes：空也序列化
    final w = PbWriter();
    _putBytesAlways(w, 1, secret);
    return w.take();
  }

  static Secret decode(Uint8List buf) {
    var s = Uint8List(0);
    for (final f in readFields(buf)) {
      if (f.number == 1 && f.wireType == 2) s = Uint8List.fromList(f.bytes);
    }
    return Secret(secret: s);
  }

  @override
  bool operator ==(Object o) => o is Secret && _eq(o.secret, secret);
  @override
  int get hashCode => Object.hashAll(secret);
}

class SecretAck {
  final Uint8List secret;
  const SecretAck({required this.secret});

  List<int> encode() {
    final w = PbWriter();
    _putBytesAlways(w, 1, secret);
    return w.take();
  }

  static SecretAck decode(Uint8List buf) {
    var s = Uint8List(0);
    for (final f in readFields(buf)) {
      if (f.number == 1 && f.wireType == 2) s = Uint8List.fromList(f.bytes);
    }
    return SecretAck(secret: s);
  }
}

/// polo 的外层消息：protocol_version + status + 单个阶段 payload。
class OuterMessage {
  /// proto2 default=1；本实现始终发 2（对齐 google-tv-pairing-protocol v2）。
  final int protocolVersion;
  final PoloStatus status;
  final Object?
  payload; // PairingRequest/Ack、Options、Configuration/Ack、Secret/Ack

  const OuterMessage({
    this.protocolVersion = 2,
    this.status = PoloStatus.ok,
    this.payload,
  });

  static const _fieldOf = {
    PairingRequest: 10,
    PairingRequestAck: 11,
    Options: 20,
    Configuration: 30,
    ConfigurationAck: 31,
    Secret: 40,
    SecretAck: 41,
  };

  Uint8List encode() {
    final w = PbWriter()
      ..varint(1, protocolVersion)
      ..varint(2, status.value);
    if (payload case final p?) {
      final number = _fieldOf[p.runtimeType]!;
      w.bytes(number, (p as dynamic).encode() as List<int>);
    }
    return w.take();
  }

  static OuterMessage decode(Uint8List buf) {
    var version = 1; // proto2 default
    var status = PoloStatus.ok;
    Object? payload;
    for (final f in readFields(buf)) {
      switch (f.number) {
        case 1 when f.wireType == 0:
          version = f.varint;
        case 2 when f.wireType == 0:
          status = PoloStatus.fromValue(f.varint);
        case 10 when f.wireType == 2:
          payload = PairingRequest.decode(f.bytes);
        case 11 when f.wireType == 2:
          payload = PairingRequestAck.decode(f.bytes);
        case 20 when f.wireType == 2:
          payload = Options.decode(f.bytes);
        case 30 when f.wireType == 2:
          payload = Configuration.decode(f.bytes);
        case 31 when f.wireType == 2:
          payload = const ConfigurationAck();
        case 40 when f.wireType == 2:
          payload = Secret.decode(f.bytes);
        case 41 when f.wireType == 2:
          payload = SecretAck.decode(f.bytes);
      }
    }
    return OuterMessage(
      protocolVersion: version,
      status: status,
      payload: payload,
    );
  }

  @override
  String toString() =>
      'OuterMessage(v$protocolVersion, ${status.name}, ${payload.runtimeType})';
}

// ── 内部工具 ──

RoleType _role(int v) => RoleType.values.firstWhere(
  (r) => r.value == v,
  orElse: () => RoleType.unknown,
);

/// proto2 required 字段：即使空字符串也写 tag+长度（区别于 PbWriter.string 的 proto3 语义）。
void _putStringAlways(PbWriter w, int number, String s) =>
    w.bytes(number, utf8.encode(s));

void _putBytesAlways(PbWriter w, int number, List<int> b) => w.bytes(number, b);

String _utf8(Uint8List b) => utf8.decode(b);

bool _eq(Uint8List a, Uint8List b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
