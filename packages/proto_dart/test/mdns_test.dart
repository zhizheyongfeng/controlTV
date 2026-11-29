import 'dart:io';

import 'package:proto_dart/proto_dart.dart';
import 'package:test/test.dart';

String _hex(List<int> b) =>
    [for (final v in b) v.toRadixString(16).padLeft(2, '0')].join();

void main() {
  group('查询编码黄金向量', () {
    test('PTR 查询 _androidtvremote2._tcp.local（QU 单播应答）', () {
      final q = buildPtrQuery('_androidtvremote2._tcp.local');
      // 头 12 字节：id=0 flags=0 QD=1 其余计数 0
      // + 标签 + 根 + QTYPE=PTR(12) + QCLASS=IN|QU(0x8001)
      expect(
        _hex(q),
        '0000' '0000' '0001' '0000' '0000' '0000' // header 12B
        '11' '5f616e64726f6964747672656d6f746532' // _androidtvremote2(17)
        '04' '5f746370' // _tcp
        '05' '6c6f63616c' // local
        '00' '000c' '8001',
      );
    });

    test('非法标签（空/超 63）抛 ArgumentError', () {
      expect(() => buildPtrQuery('..local'), throwsArgumentError);
      expect(
        () => buildPtrQuery('${'x' * 64}._tcp.local'),
        throwsArgumentError,
      );
    });
  });

  group('应答解析（含名称压缩）', () {
    // 手工构造典型 mDNS 应答：answer=PTR+SRV，additional=TXT+A，
    // SRV/TXT 的 NAME 用 0xC0 指针压缩指向包内偏移 52（'Living Room' 标签）。
    // 布局核对：header 0-11；PTR 名 12-41；TYPE/CLASS/TTL/RDLEN 42-51；
    // rdata 52-65 = 0b 'Living Room'(11B) + c00c(指向 12)；
    // 故 SRV/TXT 名指针 = c0 34（52=0x34）。
    final packet = <int>[
      0x00, 0x00, 0x84, 0x00, // id=0 flags=0x8400(应答)
      0x00, 0x00, // qd
      0x00, 0x02, // an=2
      0x00, 0x00, // ns
      0x00, 0x02, // ar=2
      // ── answer 1: PTR _androidtvremote2._tcp.local → Living Room._... ──
      0x11, ...'_androidtvremote2'.codeUnits,
      0x04, ...'_tcp'.codeUnits,
      0x05, ...'local'.codeUnits,
      0x00, 0x00, 0x0c, 0x00, 0x01, // PTR IN
      0x00, 0x00, 0x00, 0x78, // ttl 120
      0x00, 0x0e, // rdlen 14 = 1+11+2
      0x0b, ...'Living Room'.codeUnits,
      0xc0, 0x0c, // 压缩指针 → 偏移 12（服务名）
      // ── answer 2: SRV Living Room._... → androidtv-abc.local:6467 ──
      0xc0, 0x34, // 压缩指针 → 偏移 52（'Living Room' 标签）
      0x00, 0x21, 0x00, 0x01, // SRV IN
      0x00, 0x00, 0x00, 0x78,
      0x00, 0x1b, // rdlen 27 = 6 + (1+13) + (1+5) + 1
      0x00, 0x00, 0x00, 0x00, // priority weight
      0x19, 0x43, // port 6467
      0x0d, ...'androidtv-abc'.codeUnits, // 13 字节
      0x05, ...'local'.codeUnits,
      0x00,
      // ── additional 1: TXT ──
      0xc0, 0x34, 0x00, 0x10, 0x00, 0x01, // TXT IN
      0x00, 0x00, 0x00, 0x78,
      0x00, 0x07, // rdlen 7 = (1+4) + (1+1)
      0x04, ...'ft=1'.codeUnits, 0x01, 'b'.codeUnitAt(0),
      // ── additional 2: A ──
      0x0d, ...'androidtv-abc'.codeUnits,
      0x05, ...'local'.codeUnits,
      0x00, 0x00, 0x01, 0x00, 0x01, // A IN
      0x00, 0x00, 0x00, 0x78,
      0x00, 0x04, 0xc0, 0xa8, 0x01, 0x05, // 192.168.1.5
    ];

    test('完整应答：PTR + SRV + TXT + A → DiscoveredTv', () {
      final querier = MdnsQuerier();
      final found = querier.ingest(packet);
      expect(found, hasLength(1));
      final tv = found.single;
      expect(tv.instanceName, 'Living Room');
      expect(tv.host, 'androidtv-abc.local');
      expect(tv.port, 6467);
      expect(tv.txt['ft'], '1');
      expect(tv.txt['b'], '');
      expect(tv.ips, ['192.168.1.5']);
      expect(tv.connectHost, '192.168.1.5');
      expect(tv.toString(), contains('Living Room'));

      // 重复包不重复上报，collected 仍完整
      expect(querier.ingest(packet), isEmpty);
      expect(querier.collected(), hasLength(1));
    });

    test('SRV 与 A 分包到达也能拼装（跨包累积）', () {
      final querier = MdnsQuerier();
      // 包 1：只有 SRV（无 A）→ 已可上报，connectHost 回退主机名
      // A 记录占 21(名)+10(头)+4(数据)=35 字节，整段去掉
      final withSrv = List<int>.of(packet)
        ..removeRange(packet.length - 35, packet.length);
      // 修正 ar 计数 2→1
      withSrv[11] = 0x01;
      final first = querier.ingest(withSrv);
      expect(first, hasLength(1));
      expect(first.single.ips, isEmpty);
      expect(first.single.connectHost, 'androidtv-abc.local');

      // 包 2：只有 A → 已上报的实例不再重复返回，但 collected 里 IP 已补上
      final aOnly = <int>[
        0x00, 0x00, 0x84, 0x00, 0x00, 0x00, 0x00, 0x00,
        0x00, 0x00, 0x00, 0x01,
        0x0d, ...'androidtv-abc'.codeUnits,
        0x05, ...'local'.codeUnits,
        0x00, 0x00, 0x01, 0x00, 0x01,
        0x00, 0x00, 0x00, 0x78, 0x00, 0x04, 10, 0, 0, 7,
      ];
      expect(querier.ingest(aOnly), isEmpty);
      final all = querier.collected();
      expect(all.single.ips, contains('10.0.0.7'));
      expect(all.single.connectHost, '10.0.0.7');
    });

    test('压缩指针成环抛 FormatException', () {
      final loop = <int>[
        0x00, 0x00, 0x84, 0x00, 0x00, 0x00, 0x00, 0x01,
        0x00, 0x00, 0x00, 0x00,
        0xc0, 0x0c, // 指向自身
        0x00, 0x0c, 0x00, 0x01, 0x00, 0x00, 0x00, 0x78, 0x00, 0x00,
      ];
      expect(() => MdnsQuerier().ingest(loop), throwsFormatException);
    });

    test('短包安全返回空；截断包抛 RangeError（网络层捕获，不静默错位）', () {
      expect(MdnsQuerier().ingest([0x00, 0x01]), isEmpty);
      final truncated = List<int>.of(packet)..removeRange(40, packet.length);
      expect(() => MdnsQuerier().ingest(truncated), throwsRangeError);
    });
  });

  group('UDP 回环集成（QU 单播应答路径）', () {
    test('discoverTvs 收到模拟应答', () async {
      // 模拟电视：普通 UDP socket，收到查询后单播回应答
      final responder = await RawDatagramSocket.bind('127.0.0.1', 0);
      addTearDown(responder.close);

      responder.listen((event) async {
        if (event != RawSocketEvent.read) return;
        final dg = responder.receive();
        if (dg == null) return;
        // 收到查询（内容不细验），回 SRV+A 应答
        final response = <int>[
          0x00, 0x00, 0x84, 0x00, 0x00, 0x00, 0x00, 0x01,
          0x00, 0x00, 0x00, 0x01,
          // answer: SRV 'Living Room._androidtvremote2._tcp.local'
          0x0b, ...'Living Room'.codeUnits,
          0x11, ...'_androidtvremote2'.codeUnits,
          0x04, ...'_tcp'.codeUnits,
          0x05, ...'local'.codeUnits,
          0x00,
          0x00, 0x21, 0x00, 0x01,
          0x00, 0x00, 0x00, 0x78,
          0x00, 0x19, // rdlen 25 = 6 + (1+11) + (1+5) + 1
          0x00, 0x00, 0x00, 0x00,
          0x19, 0x43, // 6467
          0x0b, ...'androidtv-1'.codeUnits,
          0x05, ...'local'.codeUnits,
          0x00,
          // additional: A androidtv-1.local → 10.0.0.2
          0x0b, ...'androidtv-1'.codeUnits,
          0x05, ...'local'.codeUnits,
          0x00, 0x00, 0x01, 0x00, 0x01,
          0x00, 0x00, 0x00, 0x78, 0x00, 0x04,
          10, 0, 0, 2,
        ];
        responder.send(response, dg.address, dg.port);
      });

      final found = await discoverTvs(
        timeout: const Duration(milliseconds: 600),
        group: InternetAddress.loopbackIPv4,
        groupPort: responder.port,
      );
      expect(found, hasLength(1));
      expect(found.single.instanceName, 'Living Room');
      expect(found.single.port, 6467);
      expect(found.single.connectHost, '10.0.0.2');
    }, timeout: const Timeout(Duration(seconds: 5)));
  });
}
