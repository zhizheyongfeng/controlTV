/// 跨端一致性黄金向量库（《03 通信协议设计》§7：proto_dart / proto_kotlin
/// 共用同一组向量，任何一端 wire 编码变更必须先过这里的字节级断言）。
///
/// 格式约定：hex 字符串、小写、无分隔。
/// 推导备忘：字段号 > 15 的 tag 超过 127，按 varint 双字节编码
/// （如 F20=0xa2 01、F30=0xf2 01、F40=0xc2 02）。
library;

/// varint 编码向量。
const varintVectors = <(int, String)>[
  (0, '00'),
  (1, '01'),
  (127, '7f'),
  (128, '8001'),
  (300, 'ac02'),
  (16384, '808001'),
];

/// OuterMessage{protocol_version=2, status=OK} + PairingRequest{
///   service_name='atvremote', client_name='yaozhi' }。
///
/// 推导：08 02 | 10 c8 01 | 52 13 | 0a 09 'atvremote' | 12 06 'yaozhi'。
const poloPairingRequest =
    '080210c80152130a0961747672656d6f7465120679616f7a6869';

/// OuterMessage{v2, OK} + Options{ input_encodings=[{HEXADECIMAL,6}],
///   preferred_role=INPUT }。
///
/// a2 01（F20 双字节 tag）| 08 | 0a 04 08 03 10 06 | 18 01。
const poloOptions = '080210c801a201080a04080310061801';

/// OuterMessage{v2, OK} + Configuration{encoding={HEXADECIMAL,6}, client_role=INPUT}。
/// f2 01（F30 双字节 tag）| 08 | 0a 04 08 03 10 06 | 10 01。
const poloConfiguration = '080210c801f201080a04080310061001';

/// OuterMessage{v2, OK} + Secret{secret=00..0f 共 16 字节}。
/// c2 02（F40 双字节 tag）| 12 | 0a 10 <16 字节>。
const poloSecret =
    '080210c801c202120a10000102030405060708090a0b0c0d0e0f';

/// RemoteMessage{ key_inject={key_code=19(DPAD_UP), direction=SHORT(3)} }。
/// 52（F10 单字节 tag）| 04 | 08 13 | 10 03。
const remoteKeyDpadUpShort = '520408131003';

/// RemoteMessage{ ping_request={val1=0, val2=1} }。
/// 42（F8）| 02 | 10 01（val1=0 为 proto3 默认不上线）。
const remotePing = '42021001';

/// RemoteMessage{ remote_configure={code1=0 默认不上线,
///   device_info={model='yaozhi', vendor='yaozhi',
///   package_name='dev.yaozhi.yaozhi_remote', app_version='0.1.0'} } }。
/// 0a | 33（F1+len，内含 12 31 = F2+len）| 0a 06 'yaozhi' | 12 06 'yaozhi'
///   | 2a 18 pkg（24 字节）| 32 05 '0.1.0'。
const remoteConfigure =
    '0a3312310a0679616f7a6869120679616f7a68692a186465762e79616f7a68692e79616f7a68695f72656d6f74653205302e312e30';

/// computePoloSecret 黄金值：
/// SHA256( bigendian(0x0100) ‖ bigendian(0x010001) ‖ bigendian(0xff)
///         ‖ bigendian(0x010001) ‖ bytes c0ffee )
/// 输入串 hex: 0100 010001 ff 010001 c0ffee
/// 黄金值由 Python hashlib 独立算出（2026-11-29），Kotlin 端实现后同值对拍。
const poloSecretGolden =
    '6f864a5c0453d2a9eef96bffd22cf6317971e8380eb80ef02d16e059bc8e08bb';
