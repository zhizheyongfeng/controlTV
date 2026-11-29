import 'dart:math' as math;

import 'package:layout_engine/layout_engine.dart';
import 'package:test/test.dart';

void main() {
  const panel = SizeD(390, 844); // 手机竖屏（效果图 02 规格）

  /// 不变式 A：与任一组件至少一个轴上留足 gap
  void expectSeparated(RectD a, RectD b, double gap) {
    final ok = a.right <= b.left - gap + 1e-9 ||
        a.left >= b.right + gap - 1e-9 ||
        a.bottom <= b.top - gap + 1e-9 ||
        a.top >= b.bottom + gap - 1e-9;
    expect(ok, isTrue, reason: 'a=$a 与 b=$b 未保持 $gap 间距');
  }

  /// 不变式 B：完全位于面板内边距内
  void expectInBounds(RectD r, SizeD p, double padding) {
    expect(r.left >= padding - 1e-9, isTrue, reason: 'left 越界: $r');
    expect(r.top >= padding - 1e-9, isTrue, reason: 'top 越界: $r');
    expect(r.right <= p.width - padding + 1e-9, isTrue, reason: 'right 越界: $r');
    expect(r.bottom <= p.height - padding + 1e-9, isTrue, reason: 'bottom 越界: $r');
  }

  test('空面板：目标点原样返回', () {
    final comps = [
      const LayoutComponent(id: 'k', type: ComponentType.key, cx: .5, cy: .5, size: .14),
    ];
    final r = place(components: comps, draggedId: 'k', targetCx: .3, targetCy: .4, panel: panel);
    expect(r, isNotNull);
    expect(r!.cx, closeTo(.3, 1e-9));
    expect(r.cy, closeTo(.4, 1e-9));
  });

  test('落在已有按键上：自动避让，不重叠不越界', () {
    final comps = [
      const LayoutComponent(id: 'blocker', type: ComponentType.key, cx: .5, cy: .5, size: .2),
      const LayoutComponent(id: 'drag', type: ComponentType.key, cx: .1, cy: .1, size: .2),
    ];
    final r = place(
        components: comps, draggedId: 'drag', targetCx: .5, targetCy: .5,
        panel: panel, minGap: 8);
    expect(r, isNotNull, reason: '面板空间充足，应能求解');
    final dragged = comps[1];
    final at = RectD.fromCenter(
        centerX: r!.cx * panel.width, centerY: r.cy * panel.height,
        width: dragged.rectOf(panel).width, height: dragged.rectOf(panel).height);
    expectSeparated(at, comps[0].rectOf(panel), 8);
    expectInBounds(at, panel, 4);
  });

  test('死角无解：返回 null（上层回弹原位）', () {
    final comps = [
      const LayoutComponent(id: 'huge', type: ComponentType.touchpad, cx: .5, cy: .5, w: .96, h: .96),
      const LayoutComponent(id: 'drag', type: ComponentType.dpad, cx: .05, cy: .05, size: .5),
    ];
    final r = place(
        components: comps, draggedId: 'drag', targetCx: .5, targetCy: .5, panel: panel);
    expect(r, isNull, reason: '巨大触摸板占满面板，D-pad 无处可放，应回弹');
  });

  test('目标超出边界：clamp 到面板内边距', () {
    final comps = [
      const LayoutComponent(id: 'k', type: ComponentType.key, cx: .5, cy: .5, size: .14),
    ];
    final r = place(
        components: comps, draggedId: 'k', targetCx: 2.0, targetCy: -1.0, panel: panel);
    expect(r, isNotNull);
    final size = comps[0].rectOf(panel);
    final at = RectD.fromCenter(
        centerX: r!.cx * panel.width, centerY: r.cy * panel.height,
        width: size.width, height: size.height);
    expectInBounds(at, panel, 4);
  });

  test('hidden 组件不参与碰撞', () {
    final comps = [
      const LayoutComponent(id: 'ghost', type: ComponentType.key, cx: .5, cy: .5, size: .9, hidden: true),
      const LayoutComponent(id: 'k', type: ComponentType.key, cx: .1, cy: .1, size: .14),
    ];
    final r = place(
        components: comps, draggedId: 'k', targetCx: .5, targetCy: .5, panel: panel);
    expect(r, isNotNull);
    expect(r!.cx, closeTo(.5, 1e-9));
  });

  test('属性测试：随机摆放 300 次，任何有解结果都满足两个不变式', () {
    final rng = math.Random(7);
    var solved = 0, bounced = 0;
    for (var t = 0; t < 300; t++) {
      final comps = <LayoutComponent>[
        for (var i = 0; i < 12; i++)
          LayoutComponent(
              id: 'b$i',
              type: ComponentType.key,
              cx: rng.nextDouble(),
              cy: rng.nextDouble(),
              size: .05 + rng.nextDouble() * .1),
        LayoutComponent(
            id: 'drag', type: ComponentType.key,
            cx: rng.nextDouble(), cy: rng.nextDouble(), size: .08 + rng.nextDouble() * .1),
      ];
      final r = place(
          components: comps, draggedId: 'drag',
          targetCx: rng.nextDouble(), targetCy: rng.nextDouble(),
          panel: panel, minGap: 8);
      if (r == null) {
        bounced++;
        continue;
      }
      solved++;
      final size = comps.last.rectOf(panel);
      final at = RectD.fromCenter(
          centerX: r.cx * panel.width, centerY: r.cy * panel.height,
          width: size.width, height: size.height);
      expectInBounds(at, panel, 4);
      for (final c in comps.where((c) => c.id != 'drag')) {
        expectSeparated(at, c.rectOf(panel), 8);
      }
    }
    // 两类分支都应被覆盖到（有解与回弹）
    expect(solved, greaterThan(0));
    expect(bounced, greaterThan(0));
  });

  test('三形态归一化换算：往返误差 ≤ 0.5px（07 测试文档 §4.1）', () {
    const formFactors = [SizeD(390, 844), SizeD(844, 390), SizeD(800, 600)];
    const comp = LayoutComponent(id: 'k', type: ComponentType.key, cx: .37, cy: .61, size: .14);
    for (final p in formFactors) {
      final r = comp.rectOf(p);
      final cx2 = r.centerX / p.width;
      final cy2 = r.centerY / p.height;
      expect((cx2 - comp.cx).abs() * p.width, lessThan(.5));
      expect((cy2 - comp.cy).abs() * p.height, lessThan(.5));
      // 圆形组件在任何纵横比下保持正方形
      expect(r.width, closeTo(r.height, 1e-9));
    }
  });

  test('JSON 序列化往返', () {
    const cfg = LayoutConfig(
      schema: 1,
      deviceId: 'living-room-tv',
      formFactor: FormFactor.portrait,
      components: [
        LayoutComponent(id: 'dpad', type: ComponentType.dpad, cx: .5, cy: .46, size: .6),
        LayoutComponent(id: 'pad', type: ComponentType.touchpad, cx: .5, cy: .2, w: .92, h: .22),
        LayoutComponent(id: 'm', type: ComponentType.key, cx: .5, cy: .9, size: .14, hidden: true),
      ],
    );
    final restored = LayoutConfig.fromJson(cfg.toJson());
    expect(restored.deviceId, cfg.deviceId);
    expect(restored.formFactor, cfg.formFactor);
    expect(restored.components.length, 3);
    expect(restored.components[2].hidden, isTrue);
    expect(restored.components[1].w, closeTo(.92, 1e-9));
  });

  test('拖动不存在的组件 id：返回 null 而非抛异常', () {
    final r = place(
        components: const [], draggedId: 'nope', targetCx: .5, targetCy: .5, panel: panel);
    expect(r, isNull);
  });
}
