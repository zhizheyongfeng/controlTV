/// 最小 mDNS/DNS-SD 发现器（零依赖手写，Spike S3 第 5 步）。
///
/// 用法（发现局域网内原生 Android TV）：
/// ```dart
/// final tvs = await discoverTvs(
///   timeout: const Duration(seconds: 3),
///   onFound: (tv) => print('$${tv.instanceName} @ $${tv.ips}'),
/// );
/// ```
///
/// 设计要点：
/// - 查询走 QU 位（one-shot unicast response）：从临时端口发问，
///   应答单播回到本 socket——避开 5353 端口占用，也无需 Android
///   MulticastLock（组播包在移动端被省电过滤，单播应答不受影响）；
/// - 应答解析支持 DNS 名称压缩（0xC0 指针 + 环检测）；
/// - SRV/TXT/A 常在 additional 区，answer/authority/additional 都扫；
/// - 全程 List<int>（本包不引 dart:typed_data）。
library;

import 'dart:async';
import 'dart:io';

const _mdnsGroup = '224.0.0.251';
const _mdnsPort = 5353;

const _typeA = 1;
const _typePtr = 12;
const _typeTxt = 16;
const _typeAaaa = 28;
const _typeSrv = 33;

/// 发现的电视条目。
class DiscoveredTv {
  /// 实例名（如 'Living Room'，即电视设置的设备名）。
  final String instanceName;

  /// SRV target 主机名（如 'androidtv-abcdef.local'）。
  final String host;
  final int port;

  /// TXT 键值对。
  final Map<String, String> txt;

  /// SRV 主机对应的 IPv4（点分字符串；IPv6/未解析时空，回退 [connectHost]）。
  final List<String> ips;

  const DiscoveredTv({
    required this.instanceName,
    required this.host,
    required this.port,
    this.txt = const {},
    this.ips = const [],
  });

  /// 连接用地址：有 IPv4 用之，无则回退主机名（交给 TLS/系统解析）。
  String get connectHost => ips.isEmpty ? host : ips.first;

  @override
  String toString() => 'DiscoveredTv($instanceName @ $connectHost:$port)';
}

/// 编码 DNS-SD 查询：单问 PTR，QU 位（class 最高位置 1）。
List<int> buildPtrQuery(String serviceNameFull) {
  final out = <int>[
    0x00, 0x00, // mDNS 事务 ID = 0
    0x00, 0x00, // flags
    0x00, 0x01, // QDCOUNT = 1
    0x00, 0x00, 0x00, 0x00, 0x00, 0x00, // 其余计数 = 0
  ];
  for (final label in serviceNameFull.split('.')) {
    final bytes = label.codeUnits; // 服务名/TCP/local 均为 ASCII
    if (bytes.isEmpty || bytes.length > 63) {
      throw ArgumentError('非法 DNS 标签: "$label"');
    }
    out.add(bytes.length);
    out.addAll(bytes);
  }
  out.add(0x00); // 根标签
  out.addAll([0x00, _typePtr]); // QTYPE = PTR
  out.addAll([0x80, 0x01]); // QCLASS = IN | QU（单播应答）
  return out;
}

/// 应答累积器：吃包 → 组装出 [DiscoveredTv]。
class MdnsQuerier {
  final String serviceType; // 如 '_androidtvremote2._tcp.local'
  final Map<String, ({String host, int port})> _srv = {}; // 实例全名 → SRV
  final Map<String, Map<String, String>> _txt = {}; // 实例全名 → TXT
  final Map<String, List<String>> _ips = {}; // 主机名 → IPv4 列表
  final Set<String> _emitted = {}; // 已上报的实例（增量回调用）

  MdnsQuerier({this.serviceType = '_androidtvremote2._tcp.local'});

  /// 解析一个应答包，返回本包新确认的电视条目（可能为空——
  /// SRV 常与 A 分包到达，累积器跨包拼装）。
  List<DiscoveredTv> ingest(List<int> packet) {
    if (packet.length < 12) return const [];
    final r = _DnsReader(packet);
    r.pos = 4;
    final qd = r.readUint16();
    final an = r.readUint16();
    final ns = r.readUint16();
    final ar = r.readUint16();

    for (var i = 0; i < qd; i++) {
      r.readName(); // QNAME（忽略）
      r.pos += 4; // QTYPE + QCLASS
    }

    final total = an + ns + ar;
    for (var i = 0; i < total; i++) {
      _readRecord(r, packet);
    }
    return [
      for (final e in _srv.entries)
        if (_emitted.add(e.key))
          _tvFor(e.key, e.value.host, e.value.port)
    ];
  }

  /// 截至当前已拼装的全部条目。
  List<DiscoveredTv> collected() => [
        for (final e in _srv.entries)
          _tvFor(e.key, e.value.host, e.value.port)
      ];

  // ── 内部 ──

  DiscoveredTv _tvFor(String instanceFull, String host, int port) {
    // 实例名 = 全名第一个标签（'Living Room._tcp.local' → 'Living Room'）
    final dot = instanceFull.indexOf('.');
    final instance = dot > 0 ? instanceFull.substring(0, dot) : instanceFull;
    return DiscoveredTv(
      instanceName: instance,
      host: host,
      port: port,
      txt: _txt[instanceFull] ?? const {},
      ips: List.of(_ips[host] ?? const []),
    );
  }

  void _readRecord(_DnsReader r, List<int> packet) {
    final name = r.readName();
    final type = r.readUint16();
    r.readUint16(); // class
    r.readUint32(); // ttl
    final rdlen = r.readUint16();
    final rdataStart = r.pos;
    try {
      switch (type) {
        case _typePtr:
          r.readName(); // 实例全名（SRV 记录自带，此处不必存）
        case _typeSrv:
          r.readUint16(); // priority
          r.readUint16(); // weight
          final port = r.readUint16();
          final host = r.readName();
          _srv[name] = (host: host, port: port);
        case _typeTxt:
          final end = rdataStart + rdlen;
          final map = <String, String>{};
          while (r.pos < end) {
            final len = packet[r.pos];
            r.pos += 1;
            if (r.pos + len > end) break; // 截断保护
            final kv = String.fromCharCodes(packet, r.pos, r.pos + len);
            r.pos += len;
            final eq = kv.indexOf('=');
            if (eq < 0) {
              map[kv] = '';
            } else {
              map[kv.substring(0, eq)] = kv.substring(eq + 1);
            }
          }
          _txt[name] = map;
        case _typeA:
          final b = packet.sublist(r.pos, r.pos + 4);
          r.pos += 4;
          _ips.putIfAbsent(name, () => []).add(b.join('.'));
        case _typeAaaa:
          // IPv6：遥指 V1 连接场景走主机名回退即可，此处跳过
          r.pos += 16;
      }
    } on RangeError {
      // 截断记录：跳过
    } finally {
      r.pos = rdataStart + rdlen; // 对齐到下一条记录
    }
  }
}

/// 发现一圈（发包 → 收包直到超时）。[onFound] 每发现一台即回调。
Future<List<DiscoveredTv>> discoverTvs({
  String serviceType = '_androidtvremote2._tcp.local',
  Duration timeout = const Duration(seconds: 3),
  void Function(DiscoveredTv)? onFound,
  InternetAddress? group,
  int groupPort = _mdnsPort,
}) async {
  final querier = MdnsQuerier(serviceType: serviceType);
  final query = buildPtrQuery(serviceType);

  final socket = await RawDatagramSocket.bind(
    InternetAddress.anyIPv4,
    0,
    reuseAddress: true,
  );
  try {
    try {
      socket.joinMulticast(InternetAddress(_mdnsGroup));
    } catch (_) {} // 平台限制时忽略：QU 单播应答路径仍可用
    socket.send(query, group ?? InternetAddress(_mdnsGroup), groupPort);

    final sub = socket.listen((event) {
      if (event != RawSocketEvent.read) return;
      final dg = socket.receive();
      if (dg == null) return;
      // 局域网上的杂包/截断包只丢弃，不允许炸掉 socket 监听
      List<DiscoveredTv> fresh;
      try {
        fresh = querier.ingest(dg.data);
      } catch (_) {
        return;
      }
      for (final tv in fresh) {
        onFound?.call(tv);
      }
    });
    await Future<void>.delayed(timeout);
    await sub.cancel();
  } finally {
    socket.close();
  }
  return querier.collected();
}

// ── DNS 读取器（含名称压缩）──

class _DnsReader {
  final List<int> buf;
  int pos = 0;

  _DnsReader(this.buf);

  int readUint16() {
    _range(pos, pos + 2);
    final v = (buf[pos] << 8) | buf[pos + 1];
    pos += 2;
    return v;
  }

  int readUint32() {
    _range(pos, pos + 4);
    var v = 0;
    for (var i = 0; i < 4; i++) {
      v = (v << 8) | buf[pos + i];
    }
    pos += 4;
    return v;
  }

  /// 读域名（支持 0xC0 压缩指针 + 环检测）。
  String readName() {
    final labels = <String>[];
    var jumped = false;
    var returnPos = -1;
    var p = pos;
    final seen = <int>{};
    while (true) {
      _range(p, p + 1);
      final b = buf[p];
      if (b == 0) {
        p++;
        break;
      }
      if (b & 0xC0 == 0xC0) {
        _range(p, p + 2);
        final ptr = ((b & 0x3F) << 8) | buf[p + 1];
        if (!seen.add(ptr)) {
          throw const FormatException('DNS 名称压缩指针成环');
        }
        if (!jumped) returnPos = p + 2;
        jumped = true;
        p = ptr;
        continue;
      }
      final end = p + 1 + b;
      _range(p + 1, end);
      labels.add(String.fromCharCodes(buf, p + 1, end));
      p = end;
    }
    pos = jumped ? returnPos : p;
    return labels.join('.');
  }

  void _range(int a, int b) {
    if (a < 0 || b > buf.length || a > b) {
      throw RangeError('DNS 包越界');
    }
  }
}
