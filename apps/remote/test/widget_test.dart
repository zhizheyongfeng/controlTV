import 'package:flutter_test/flutter_test.dart';
import 'package:yaozhi_remote/main.dart';

void main() {
  testWidgets('S2 演示页构建：全部组件渲染、形态切换可用', (tester) async {
    await tester.pumpWidget(const SpikeS2App());

    expect(find.text('触摸板'), findsOneWidget);
    expect(find.text('OK'), findsOneWidget);
    expect(find.text('电源'), findsOneWidget);
    expect(find.text('手机横屏'), findsOneWidget);

    // 切到横屏形态，布局换算后组件仍在
    await tester.tap(find.text('手机横屏'));
    await tester.pumpAndSettle();
    expect(find.text('触摸板'), findsOneWidget);
    expect(find.text('OK'), findsOneWidget);
  });
}
