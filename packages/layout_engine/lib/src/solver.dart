import 'dart:math' as math;

import 'model.dart';

/// 求解成功：落点的归一化坐标
typedef PlaceResult = ({double cx, double cy});

/// 防重叠落点求解（对应 SRS FR-8.3 / 架构 §5.3）：
///
/// 把 draggedId 组件放到 (targetCx, targetCy)：
/// 1. 先 clamp 进面板（含内边距）；
/// 2. 与任一可见组件间距不足 minGap 时，沿最小平移向量推开；
/// 3. 推开后再次 clamp，无处可放 / 迭代耗尽 → 返回 null（调用方回弹原位）。
///
/// 返回 null 与否是"落点合法性"的唯一判据——上层据此回弹或落位。
PlaceResult? place({
  required List<LayoutComponent> components,
  required String draggedId,
  required double targetCx,
  required double targetCy,
  required SizeD panel,
  double minGap = 8.0,
  double panelPadding = 4.0,
  int maxIterations = 12,
}) {
  LayoutComponent dragged;
  try {
    dragged = components.firstWhere((c) => c.id == draggedId);
  } on StateError {
    return null; // 拖动的组件不存在
  }

  final size = dragged.rectOf(panel); // 只取尺寸，位置由目标决定
  final blockers = components
      .where((c) => !c.hidden && c.id != draggedId)
      .map((c) => c.rectOf(panel))
      .toList(growable: false);

  final initial = _clampCenter(targetCx * panel.width, targetCy * panel.height,
      size.width, size.height, panel, panelPadding);
  if (initial == null) return null; // 组件本身放不进面板
  var rect = initial; // 非空：后续只在确认非空后重赋值

  for (var i = 0; i < maxIterations; i++) {
    var moved = false;
    for (final b in blockers) {
      final push = _mtv(rect, b, minGap);
      if (push == null) continue;
      final pushed = _clampCenter(rect.centerX + push.$1, rect.centerY + push.$2,
          rect.width, rect.height, panel, panelPadding);
      if (pushed == null) return null; // 推出了面板 → 无解
      rect = pushed;
      moved = true;
    }
    if (!moved) {
      return (cx: rect.centerX / panel.width, cy: rect.centerY / panel.height);
    }
  }
  return null; // 反复推挤未能分离（空间已满）→ 回弹
}

/// 把中心 clamp 到面板内边距内；放不下返回 null
RectD? _clampCenter(
    double px, double py, double w, double h, SizeD panel, double padding) {
  if (w > panel.width - 2 * padding || h > panel.height - 2 * padding) {
    return null;
  }
  final cx = px.clamp(padding + w / 2, panel.width - padding - w / 2);
  final cy = py.clamp(padding + h / 2, panel.height - padding - h / 2);
  return RectD.fromCenter(centerX: cx, centerY: cy, width: w, height: h);
}

/// 最小平移向量：a 相对 b 沿需位移较小的一轴推开，直至两轴间距均 ≥ gap。
/// 已满足间距时返回 null。返回 (dx, dy)。
(double, double)? _mtv(RectD a, RectD b, double gap) {
  final xViolated = a.right > b.left - gap && a.left < b.right + gap;
  final yViolated = a.bottom > b.top - gap && a.top < b.bottom + gap;
  if (!xViolated || !yViolated) return null; // 某一轴已留足间距

  final ox = math.min(a.right, b.right) - math.max(a.left, b.left) + gap;
  final oy = math.min(a.bottom, b.bottom) - math.max(a.top, b.top) + gap;

  if (ox <= oy) {
    final dir = a.centerX < b.centerX ? -1.0 : 1.0;
    return (dir * ox, 0.0);
  } else {
    final dir = a.centerY < b.centerY ? -1.0 : 1.0;
    return (0.0, dir * oy);
  }
}
