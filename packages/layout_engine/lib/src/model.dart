import 'dart:math' as math;

/// 屏幕形态（SRS NFR-2 三档：竖屏 / 横屏 / 平板）
enum FormFactor { portrait, landscape, tablet }

/// 组件类型：key=单键，dpad=方向圆盘（整体组件），touchpad=触摸板（整体组件）
enum ComponentType { key, dpad, touchpad }

/// 面板尺寸（像素）
class SizeD {
  const SizeD(this.width, this.height);

  final double width;
  final double height;

  double get minSide => math.min(width, height);
}

/// 双精度矩形（纯 Dart，避免依赖 dart:ui 以支持 headless 测试）
class RectD {
  const RectD(this.left, this.top, this.width, this.height);

  final double left;
  final double top;
  final double width;
  final double height;

  double get right => left + width;
  double get bottom => top + height;
  double get centerX => left + width / 2;
  double get centerY => top + height / 2;

  factory RectD.fromCenter({
    required double centerX,
    required double centerY,
    required double width,
    required double height,
  }) =>
      RectD(centerX - width / 2, centerY - height / 2, width, height);
}

/// 布局组件（归一化坐标，0~1 相对面板）
class LayoutComponent {
  const LayoutComponent({
    required this.id,
    required this.type,
    required this.cx,
    required this.cy,
    this.size = 0,
    this.w = 0,
    this.h = 0,
    this.hidden = false,
  });

  final String id;
  final ComponentType type;

  /// 归一化中心坐标（0~1）
  final double cx;
  final double cy;

  /// key / dpad：边长 = size × min(面板宽, 面板高)，保证圆形组件在任何纵横比下不变形
  final double size;

  /// touchpad：宽 = w × 面板宽，高 = h × 面板高
  final double w;
  final double h;

  /// 隐藏（"拖入按键库"），不参与碰撞
  final bool hidden;

  /// 面板像素空间中的外接矩形
  RectD rectOf(SizeD panel) {
    final px = cx * panel.width;
    final py = cy * panel.height;
    switch (type) {
      case ComponentType.key:
      case ComponentType.dpad:
        final side = size * panel.minSide;
        return RectD.fromCenter(
            centerX: px, centerY: py, width: side, height: side);
      case ComponentType.touchpad:
        return RectD.fromCenter(
            centerX: px, centerY: py, width: w * panel.width, height: h * panel.height);
    }
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'type': type.name,
        'cx': cx,
        'cy': cy,
        if (size > 0) 'size': size,
        if (w > 0) 'w': w,
        if (h > 0) 'h': h,
        if (hidden) 'hidden': true,
      };

  factory LayoutComponent.fromJson(Map<String, dynamic> json) =>
      LayoutComponent(
        id: json['id'] as String,
        type: ComponentType.values.byName(json['type'] as String),
        cx: (json['cx'] as num).toDouble(),
        cy: (json['cy'] as num).toDouble(),
        size: ((json['size'] ?? 0) as num).toDouble(),
        w: ((json['w'] ?? 0) as num).toDouble(),
        h: ((json['h'] ?? 0) as num).toDouble(),
        hidden: json['hidden'] == true,
      );

  /// 拖动落位时更新坐标；hidden 供"拖入/拖出按键库"使用
  LayoutComponent copyWith({double? cx, double? cy, bool? hidden}) =>
      LayoutComponent(
        id: id,
        type: type,
        cx: cx ?? this.cx,
        cy: cy ?? this.cy,
        size: size,
        w: w,
        h: h,
        hidden: hidden ?? this.hidden,
      );
}

/// 一份布局配置（按「设备 × 屏幕形态」存储，对应《02 架构》§5.1）
class LayoutConfig {
  const LayoutConfig({
    required this.schema,
    required this.deviceId,
    required this.formFactor,
    required this.components,
  });

  final int schema;
  final String deviceId;
  final FormFactor formFactor;
  final List<LayoutComponent> components;

  Map<String, dynamic> toJson() => {
        'schema': schema,
        'deviceId': deviceId,
        'formFactor': formFactor.name,
        'components': components.map((c) => c.toJson()).toList(),
      };

  factory LayoutConfig.fromJson(Map<String, dynamic> json) => LayoutConfig(
        schema: json['schema'] as int,
        deviceId: json['deviceId'] as String,
        formFactor: FormFactor.values.byName(json['formFactor'] as String),
        components: (json['components'] as List)
            .map((e) => LayoutComponent.fromJson(e as Map<String, dynamic>))
            .toList(),
      );
}
