/// RemoteMessage 遥控协议（端口 6467，TLS，与配对同一客户端证书）。
///
/// 帧格式：单个 RemoteMessage（proto3）整体作为一个 TLS 应用数据块发送。
/// V1 范围内只用到：configure / set_active / key_inject / ping / error /
/// volume（set_volume_level 上行有限，configure 后靠 ping 保活）。
library;

import 'dart:convert';
import 'dart:typed_data';

import 'wire.dart';

/// RemoteDirection：按键的三种形态。
enum RemoteDirection {
  unknown(0),
  startLong(1), // 长按开始
  endLong(2), // 长按结束
  short(3); // 单击

  const RemoteDirection(this.value);
  final int value;

  static RemoteDirection fromValue(int v) => RemoteDirection.values.firstWhere(
    (d) => d.value == v,
    orElse: () => RemoteDirection.unknown,
  );
}

/// AOSP keycodes.h 摘录（V1 全量见 docs/03 附录；完整表 304 项不复制）。
abstract final class KeyCodes {
  static const home = 3;
  static const back = 4;
  static const dpadUp = 19;
  static const dpadDown = 20;
  static const dpadLeft = 21;
  static const dpadRight = 22;
  static const dpadCenter = 23; // OK
  static const volumeUp = 24;
  static const volumeDown = 25;
  static const power = 26;
  static const enter = 66;
  static const menu = 82;
  static const mediaPlayPause = 85;
  static const mediaStop = 86;
  static const mediaNext = 87;
  static const mediaPrevious = 88;
  static const mute = 91; // 麦克风静音（非扬声器）
  static const volumeMute = 164; // 扬声器静音（FR-2 用这个）
  static const settings = 176;
  static const sleep = 223; // 待机（power 的安全替代）
  static const wakeup = 224;
}

/// RemoteKeyInject{key_code, direction} —— FR-3 按键注入帧。
class KeyInject {
  final int keyCode;
  final RemoteDirection direction;
  const KeyInject({required this.keyCode, required this.direction});

  List<int> encode() {
    final w = PbWriter()
      ..varint(1, keyCode)
      ..varint(2, direction.value);
    return w.take();
  }

  static KeyInject decode(Uint8List buf) {
    var code = 0;
    var dir = RemoteDirection.unknown;
    for (final f in readFields(buf)) {
      if (f.number == 1 && f.wireType == 0) code = f.varint;
      if (f.number == 2 && f.wireType == 0)
        dir = RemoteDirection.fromValue(f.varint);
    }
    return KeyInject(keyCode: code, direction: dir);
  }

  @override
  bool operator ==(Object o) =>
      o is KeyInject && o.keyCode == keyCode && o.direction == direction;
  @override
  int get hashCode => Object.hash(keyCode, direction);
}

/// RemoteConfigure{code1, device_info} —— 6467 连接后第一帧。
class ConfigureRequest {
  final int code1; // 0 = 正常建立
  final String model;
  final String vendor;
  final String packageName;
  final String appVersion;
  const ConfigureRequest({
    this.code1 = 0,
    this.model = 'yaozhi',
    this.vendor = 'yaozhi',
    this.packageName = 'dev.yaozhi.yaozhi_remote',
    this.appVersion = '0.1.0',
  });

  List<int> encode() {
    final w = PbWriter()..varint(1, code1);
    final info = PbWriter()
      ..string(1, model)
      ..string(2, vendor)
      ..string(5, packageName)
      ..string(6, appVersion);
    w.bytes(2, info.take());
    return w.take();
  }

  static ConfigureRequest decode(Uint8List buf) {
    var c = ConfigureRequest();
    for (final f in readFields(buf)) {
      if (f.number == 1 && f.wireType == 0) {
        c = ConfigureRequest(code1: f.varint);
      }
    }
    return c;
  }
}

/// RemoteSetActive{active} —— 表明本客户端接管输入。
class SetActive {
  final int active;
  const SetActive(this.active);

  List<int> encode() => (PbWriter()..varint(1, active)).take();
}

/// RemotePingRequest{val1, val2} / Response{val1} —— 保活。
class PingRequest {
  final int val1;
  final int val2;
  const PingRequest(this.val1, this.val2);

  List<int> encode() =>
      (PbWriter()
            ..varint(1, val1)
            ..varint(2, val2))
          .take();
}

class PingResponse {
  final int val1;
  const PingResponse(this.val1);

  List<int> encode() => (PbWriter()..varint(1, val1)).take();

  static PingResponse decode(Uint8List buf) {
    var v = 0;
    for (final f in readFields(buf)) {
      if (f.number == 1 && f.wireType == 0) v = f.varint;
    }
    return PingResponse(v);
  }
}

/// RemoteError{value, message}。
class RemoteError {
  final bool value;
  final String message;
  const RemoteError({required this.value, required this.message});

  static RemoteError decode(Uint8List buf) {
    var v = false;
    var m = '';
    for (final f in readFields(buf)) {
      if (f.number == 1 && f.wireType == 0) v = f.varint != 0;
      if (f.number == 2 && f.wireType == 2) m = utf8.decode(f.bytes);
    }
    return RemoteError(value: v, message: m);
  }
}

/// 顶层 RemoteMessage：同一时刻至多一个 payload 字段在线。
class RemoteMessage {
  final ConfigureRequest? configure; // 1
  final SetActive? setActive; // 2
  final RemoteError? error; // 3
  final PingRequest? pingRequest; // 8
  final PingResponse? pingResponse; // 9
  final KeyInject? keyInject; // 10

  const RemoteMessage({
    this.configure,
    this.setActive,
    this.error,
    this.pingRequest,
    this.pingResponse,
    this.keyInject,
  });

  static RemoteMessage key(int keyCode, RemoteDirection dir) => RemoteMessage(
    keyInject: KeyInject(keyCode: keyCode, direction: dir),
  );

  static RemoteMessage ping(int val1, int val2) =>
      RemoteMessage(pingRequest: PingRequest(val1, val2));

  Uint8List encode() {
    final w = PbWriter();
    if (configure != null) w.bytes(1, configure!.encode());
    if (setActive != null) w.bytes(2, setActive!.encode());
    if (error != null) {
      // error 只收不发，仍提供对称编码以便测试
      final e = PbWriter()..varint(1, error!.value ? 1 : 0);
      w.bytes(3, e.take());
    }
    if (pingRequest != null) w.bytes(8, pingRequest!.encode());
    if (pingResponse != null) w.bytes(9, pingResponse!.encode());
    if (keyInject != null) w.bytes(10, keyInject!.encode());
    return w.take();
  }

  static RemoteMessage decode(Uint8List buf) {
    ConfigureRequest? configure;
    SetActive? setActive;
    RemoteError? error;
    PingRequest? pingReq;
    PingResponse? pingResp;
    KeyInject? keyInject;
    for (final f in readFields(buf)) {
      if (f.wireType != 2) continue;
      switch (f.number) {
        case 1:
          configure = ConfigureRequest.decode(f.bytes);
        case 2:
          var v = 0;
          for (final g in readFields(f.bytes)) {
            if (g.number == 1 && g.wireType == 0) v = g.varint;
          }
          setActive = SetActive(v);
        case 3:
          error = RemoteError.decode(f.bytes);
        case 8:
          var a = 0, b = 0;
          for (final g in readFields(f.bytes)) {
            if (g.number == 1 && g.wireType == 0) a = g.varint;
            if (g.number == 2 && g.wireType == 0) b = g.varint;
          }
          pingReq = PingRequest(a, b);
        case 9:
          pingResp = PingResponse.decode(f.bytes);
        case 10:
          keyInject = KeyInject.decode(f.bytes);
      }
    }
    return RemoteMessage(
      configure: configure,
      setActive: setActive,
      error: error,
      pingRequest: pingReq,
      pingResponse: pingResp,
      keyInject: keyInject,
    );
  }
}
