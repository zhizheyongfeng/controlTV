/// 最小 protobuf wire 编解码。
///
/// 遥指用到的协议（polo 配对 / RemoteMessage 遥控）只使用两种 wire type：
/// - varint (0)：整数 / 枚举
/// - length-delimited (2)：string / bytes / 嵌套消息
///
/// 不引入 protobuf 代码生成链：消息数量少且字段稳定（上游 AOSP 冻结），
/// 手写编解码配合黄金向量测试（test/vectors.dart）反而零依赖、可跨端对拍。
library;

import 'dart:convert';
import 'dart:typed_data';

/// protobuf varint 编码（LEB128）。value 必须非负。
void writeVarint(List<int> out, int value) {
  assert(value >= 0, 'protobuf varint 仅接受非负整数');
  while (value >= 0x80) {
    out.add((value & 0x7f) | 0x80);
    value >>= 7;
  }
  out.add(value);
}

/// 解析结果：[value] 与读完后下一个字节的 [pos]。
typedef VarintRead = ({int value, int pos});

/// 从 [buf] 的 [pos] 处读一个 varint；越界抛 [FormatException]。
VarintRead readVarint(Uint8List buf, int pos) {
  var value = 0;
  var shift = 0;
  while (true) {
    if (pos >= buf.length) {
      throw const FormatException('varint 越界');
    }
    final b = buf[pos++];
    value |= (b & 0x7f) << shift;
    if (b & 0x80 == 0) return (value: value, pos: pos);
    shift += 7;
    if (shift > 63) throw const FormatException('varint 超长');
  }
}

/// 解析出的单个字段。
typedef PbField = ({int number, int wireType, int varint, Uint8List bytes});

/// 遍历 [buf] 中全部字段（未知字段原样产出，调用方自行忽略；
/// 仅遇到已废弃的 group wire type 3/4 抛 [FormatException]）。
Iterable<PbField> readFields(Uint8List buf) sync* {
  var pos = 0;
  while (pos < buf.length) {
    final tag = readVarint(buf, pos);
    pos = tag.pos;
    final number = tag.value >> 3;
    final wireType = tag.value & 7;
    switch (wireType) {
      case 0:
        final v = readVarint(buf, pos);
        pos = v.pos;
        yield (number: number, wireType: 0, varint: v.value, bytes: buf);
      case 1: // 64-bit，跳过 8 字节
        _skip(buf, pos, 8);
        pos += 8;
        yield (number: number, wireType: 1, varint: 0, bytes: buf);
      case 2:
        final len = readVarint(buf, pos);
        pos = len.pos;
        if (pos + len.value > buf.length) {
          throw const FormatException('length-delimited 越界');
        }
        yield (
          number: number,
          wireType: 2,
          varint: 0,
          bytes: Uint8List.sublistView(buf, pos, pos + len.value),
        );
        pos += len.value;
      case 5: // 32-bit，跳过 4 字节
        _skip(buf, pos, 4);
        pos += 4;
        yield (number: number, wireType: 5, varint: 0, bytes: buf);
      default:
        throw FormatException('不支持的 wire type: $wireType');
    }
  }
}

void _skip(Uint8List buf, int pos, int n) {
  if (pos + n > buf.length) {
    throw const FormatException('定长字段越界');
  }
}

/// 编码侧 builder。
class PbWriter {
  final List<int> _bytes = [];

  /// 写 varint 字段（wire type 0）。
  void varint(int number, int value) {
    if (value == 0) return; // proto3 语义：默认值不上线
    writeVarint(_bytes, (number << 3) | 0);
    writeVarint(_bytes, value);
  }

  /// 写 length-delimited 字节串（wire type 2）。
  void bytes(int number, List<int> body) {
    writeVarint(_bytes, (number << 3) | 2);
    writeVarint(_bytes, body.length);
    _bytes.addAll(body);
  }

  /// 写 UTF-8 字符串字段。
  void string(int number, String s) {
    if (s.isEmpty) return; // proto3 语义
    bytes(number, utf8.encode(s));
  }

  Uint8List take() => Uint8List.fromList(_bytes);
}
