/// varint 长度前缀分帧（官方协议 TLS 流上的消息边界）。
///
/// 每条消息 = varint(长度) + 消息字节；一次 TCP 分段可能拆在任意位置
///（含 varint 中间），[FrameDecoder] 负责缓冲与重组。
library;

import 'dart:typed_data';

import 'wire.dart';

class FrameDecoder {
  Uint8List _buf = Uint8List(0);
  final List<Uint8List> _ready = [];

  /// 注入一段原始数据，内部尽量出帧。
  void add(List<int> data) {
    if (_buf.isEmpty) {
      _buf = Uint8List.fromList(data);
    } else {
      final merged = Uint8List(_buf.length + data.length);
      merged.setAll(0, _buf);
      merged.setAll(_buf.length, data);
      _buf = merged;
    }
    // 尽量连续出帧
    while (true) {
      final f = _tryPop();
      if (f == null) return;
      _ready.add(f);
    }
  }

  /// 取出下一个完整帧；无完整帧返回 null。
  Uint8List? next() => _ready.isEmpty ? null : _ready.removeAt(0);

  Uint8List? _tryPop() {
    int len = 0, pos = 0;
    try {
      final r = readVarint(_buf, 0);
      len = r.value;
      pos = r.pos;
    } on FormatException {
      return null; // varint 尚不完整（或流已坏，由上层超时兜底）
    }
    if (pos + len > _buf.length) return null;
    final frame = Uint8List.sublistView(_buf, pos, pos + len);
    _buf = Uint8List.sublistView(_buf, pos + len);
    return Uint8List.fromList(frame);
  }
}

/// 编码侧：varint(长度) + body。
Uint8List frameMessage(List<int> body) {
  final out = <int>[];
  writeVarint(out, body.length);
  out.addAll(body);
  return Uint8List.fromList(out);
}
