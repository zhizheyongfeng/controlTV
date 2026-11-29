/// Spike S2 性能验收：单帧求解 ≤ 2ms（架构 §8）
///
/// 运行：dart run benchmark/solve_bench.dart
library;

import 'dart:math' as math;

import 'package:layout_engine/layout_engine.dart';

void main() {
  // 压力口径：60 组件（实际遥控器 <20），800×600 平板面板
  final panel = const SizeD(800, 600);
  final rng = math.Random(42);
  final comps = <LayoutComponent>[
    for (var i = 0; i < 60; i++)
      LayoutComponent(
          id: 'k$i',
          type: ComponentType.key,
          cx: rng.nextDouble(),
          cy: rng.nextDouble(),
          size: .06 + rng.nextDouble() * .05),
  ];

  const n = 2000;
  var solved = 0;
  var bounced = 0;
  final sw = Stopwatch()..start();
  for (var i = 0; i < n; i++) {
    final r = place(
        components: comps,
        draggedId: 'k0',
        targetCx: rng.nextDouble(),
        targetCy: rng.nextDouble(),
        panel: panel);
    r == null ? bounced++ : solved++;
  }
  sw.stop();

  final usPerSolve = sw.elapsedMicroseconds / n;
  const budgetUs = 2000; // 2ms
  print('60 组件 × $n 次求解：'
      '平均 ${usPerSolve.toStringAsFixed(1)} µs/次 '
      '(有解 $solved / 回弹 $bounced)');
  if (usPerSolve > budgetUs) {
    print('✗ 超出 2ms 预算——布局引擎不达标，Spike S2 失败');
    // 避免依赖 io 库：用非零退出码表达失败
    assert(false, 'layout solver over budget');
  } else {
    print('✓ 满足单帧 ≤ 2ms 预算（余量 ${(budgetUs - usPerSolve).toStringAsFixed(0)} µs）');
  }
}
