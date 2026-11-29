import 'package:flutter/material.dart' show Switch;
import 'package:flutter_test/flutter_test.dart';
import 'package:yaozhi_remote/main.dart';

void main() {
  testWidgets('启动页：两个 Spike 入口齐全', (tester) async {
    await tester.pumpWidget(const SpikeLauncherApp());

    expect(find.text('遥指 · Phase 0 预研'), findsOneWidget);
    expect(find.text('布局引擎拖放演示'), findsOneWidget);
    expect(find.text('官方协议遥控真电视'), findsOneWidget);
  });

  testWidgets('启动页 → S3 演示页：连接视图渲染（不触网）', (tester) async {
    await tester.pumpWidget(const SpikeLauncherApp());

    await tester.tap(find.text('官方协议遥控真电视'));
    await tester.pumpAndSettle();

    expect(find.text('Spike S3 · 官方协议遥控'), findsOneWidget);
    expect(find.text('扫描电视'), findsOneWidget);
    expect(find.text('配对并连接'), findsOneWidget);
    expect(find.text('直连（已配对）'), findsOneWidget);
    expect(find.text('电视 IP'), findsOneWidget);
    expect(find.text('未连接：扫描或输入电视 IP'), findsOneWidget);
  });

  testWidgets('S2 演示页：组件渲染与形态切换', (tester) async {
    await tester.pumpWidget(const SpikeS2App());

    expect(find.text('触摸板'), findsOneWidget);
    expect(find.text('OK'), findsOneWidget);
    expect(find.text('电源'), findsOneWidget);

    // 切到横屏形态，布局换算后组件仍在
    await tester.tap(find.text('手机横屏'));
    await tester.pumpAndSettle();
    expect(find.text('触摸板'), findsOneWidget);
  });

  testWidgets('编辑模式：底部工具栏（取消/恢复默认/保存）', (tester) async {
    await tester.pumpWidget(const SpikeS2App());

    // 初始未编辑，无工具栏
    expect(find.text('恢复默认'), findsNothing);

    // 打开编辑模式 → 工具栏出现
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    expect(find.text('取消'), findsOneWidget);
    expect(find.text('恢复默认'), findsOneWidget);
    expect(find.text('保存布局'), findsOneWidget);

    // 恢复默认：组件仍完整渲染 + 状态提示
    await tester.tap(find.text('恢复默认'));
    await tester.pumpAndSettle();
    expect(find.text('触摸板'), findsOneWidget);
    expect(find.text('已恢复默认布局'), findsOneWidget);

    // 取消：退出编辑，工具栏消失
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(find.text('恢复默认'), findsNothing);
    expect(find.text('保存布局'), findsNothing);
  });
}
