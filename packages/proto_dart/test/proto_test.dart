import 'dart:typed_data';

import 'package:proto_dart/proto_dart.dart';
import 'package:test/test.dart';

import 'vectors.dart';

Uint8List _h(String hex) => Uint8List.fromList([
  for (var i = 0; i < hex.length; i += 2)
    int.parse(hex.substring(i, i + 2), radix: 16),
]);

String _hex(List<int> b) =>
    [for (final v in b) v.toRadixString(16).padLeft(2, '0')].join();

void main() {
  group('wire: varint', () {
    for (final (value, hex) in varintVectors) {
      test('$value ↔ $hex', () {
        final out = <int>[];
        writeVarint(out, value);
        expect(_hex(out), hex);
        final r = readVarint(_h(hex), 0);
        expect(r.value, value);
      });
    }
  });

  group('polo 黄金向量（跨端一致性）', () {
    test('PairingRequest 帧', () {
      final m = const OuterMessage(
        payload: PairingRequest(serviceName: 'atvremote', clientName: 'yaozhi'),
      );
      expect(_hex(m.encode()), poloPairingRequest);
      final back = OuterMessage.decode(_h(poloPairingRequest));
      expect(back.protocolVersion, 2);
      expect(back.status, PoloStatus.ok);
      expect(
        back.payload,
        isA<PairingRequest>()
            .having((p) => p.serviceName, 'service', 'atvremote')
            .having((p) => p.clientName, 'client', 'yaozhi'),
      );
    });

    test('Options 帧', () {
      final m = const OuterMessage(
        payload: Options(
          inputEncodings: [
            Encoding(type: EncodingType.hexadecimal, symbolLength: 6),
          ],
          preferredRole: RoleType.input,
        ),
      );
      expect(_hex(m.encode()), poloOptions);
      final back = OuterMessage.decode(_h(poloOptions));
      final opts = back.payload as Options;
      expect(opts.inputEncodings.single.type, EncodingType.hexadecimal);
      expect(opts.inputEncodings.single.symbolLength, 6);
      expect(opts.preferredRole, RoleType.input);
    });

    test('Configuration 帧', () {
      final m = const OuterMessage(
        payload: Configuration(
          encoding: Encoding(type: EncodingType.hexadecimal, symbolLength: 6),
          clientRole: RoleType.input,
        ),
      );
      expect(_hex(m.encode()), poloConfiguration);
      final back = OuterMessage.decode(_h(poloConfiguration));
      expect(
        back.payload,
        isA<Configuration>()
            .having((c) => c.clientRole, 'role', RoleType.input)
            .having(
              (c) => c.encoding,
              'enc',
              const Encoding(type: EncodingType.hexadecimal, symbolLength: 6),
            ),
      );
    });

    test('Secret 帧', () {
      final secret = Uint8List.fromList(List.generate(16, (i) => i));
      final m = OuterMessage(payload: Secret(secret: secret));
      expect(_hex(m.encode()), poloSecret);
      final back = OuterMessage.decode(_h(poloSecret));
      expect((back.payload as Secret).secret, secret);
    });

    test('状态码解码（STATUS_BAD_SECRET）', () {
      // 手工：v2(08 02) + status 402(10 92 03) + secret_ack(F41=330→ca02, 空 secret)
      final raw = _h('0802109203ca02020a00');
      final back = OuterMessage.decode(raw);
      expect(back.status, PoloStatus.badSecret);
      expect(back.payload, isA<SecretAck>());
    });
  });

  group('remote 黄金向量（跨端一致性）', () {
    test('key_inject DPAD_UP SHORT', () {
      final m = RemoteMessage.key(KeyCodes.dpadUp, RemoteDirection.short);
      expect(_hex(m.encode()), remoteKeyDpadUpShort);
      final back = RemoteMessage.decode(_h(remoteKeyDpadUpShort));
      expect(
        back.keyInject,
        const KeyInject(keyCode: 19, direction: RemoteDirection.short),
      );
    });

    test('ping_request', () {
      final m = RemoteMessage.ping(0, 1);
      expect(_hex(m.encode()), remotePing);
      final back = RemoteMessage.decode(_h(remotePing));
      expect(back.pingRequest!.val1, 0);
      expect(back.pingRequest!.val2, 1);
    });

    test('configure 帧', () {
      final m = const ConfigureRequest();
      final frame = RemoteMessage(configure: m);
      expect(_hex(frame.encode()), remoteConfigure);
      final back = RemoteMessage.decode(_h(remoteConfigure));
      expect(back.configure, isNotNull);
    });

    test('长按键三段（START_LONG → END_LONG）', () {
      final start = RemoteMessage.key(
        KeyCodes.dpadLeft,
        RemoteDirection.startLong,
      );
      final end = RemoteMessage.key(KeyCodes.dpadLeft, RemoteDirection.endLong);
      final s = RemoteMessage.decode(start.encode());
      final e = RemoteMessage.decode(end.encode());
      expect(s.keyInject!.direction, RemoteDirection.startLong);
      expect(e.keyInject!.direction, RemoteDirection.endLong);
      expect(s.keyInject!.keyCode, KeyCodes.dpadLeft);
    });
  });

  group('pairing secret', () {
    test('bigIntToBytes 最短大端', () {
      expect(bigIntToBytes(BigInt.zero), [0]);
      expect(bigIntToBytes(BigInt.from(1)), [1]);
      expect(bigIntToBytes(BigInt.from(256)), [1, 0]);
      expect(bigIntToBytes(BigInt.parse('010000000000000001', radix: 16)), [
        0x01,
        0x00,
        0x00,
        0x00,
        0x00,
        0x00,
        0x00,
        0x00,
        0x01,
      ]);
    });

    test('verifyPairingCode', () {
      final secret = Uint8List.fromList([0xAB, ...List.filled(31, 0)]);
      expect(verifyPairingCode('ab1234', secret), isTrue);
      expect(verifyPairingCode('ac1234', secret), isFalse);
      expect(verifyPairingCode('12345', secret), isFalse); // 长度≠6
      expect(verifyPairingCode('zz1234', secret), isFalse); // 非 hex
    });

    test('computePoloSecret 黄金值（与参考实现独立对拍）', () {
      // 输入见向量注释；黄金值由 Python cryptography+hashlib 独立算出
      final s = computePoloSecret(
        clientModulus: BigInt.from(0x0100),
        clientExponent: BigInt.from(0x010001),
        serverModulus: BigInt.from(0x00ff),
        serverExponent: BigInt.from(0x010001),
        pinTail: _h('c0ffee'),
      );
      expect(_hex(s), poloSecretGolden);
    });
  });

  group('容错', () {
    test('未知字段跳过不报错（前向兼容）', () {
      // key_inject(10) 前插入未知 varint 字段 99（tag 99<<3=792→9806）与
      // 未知 len-delim 字段 100（tag 100<<3|2=802→a206）
      final raw = _h(
        '98062a'
        'a20600'
        '520408131003',
      );
      final back = RemoteMessage.decode(raw);
      expect(back.keyInject!.keyCode, KeyCodes.dpadUp);
    });

    test('varint 越界抛 FormatException', () {
      expect(() => readVarint(_h('80'), 0), throwsFormatException);
    });

    test('length 越界抛 FormatException', () {
      expect(() => readFields(_h('0a050001')), throwsFormatException);
    });
  });
}
