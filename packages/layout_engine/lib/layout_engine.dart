/// 遥指布局引擎：画布自由摆放的核心逻辑（纯 Dart，无 Flutter 依赖）
///
/// - 归一化坐标模型：任何面板尺寸下同一份布局配置有效
/// - 防重叠求解：拖动落点自动避让，无解时返回 null（调用方回弹原位）
library layout_engine;

export 'src/model.dart';
export 'src/solver.dart';
