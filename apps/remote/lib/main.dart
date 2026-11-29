import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:layout_engine/layout_engine.dart';

/// Spike S2：布局引擎交互演示（Phase 0 预研产物）
///
/// 验收口径（《06 开发计划》§2）：
/// - 三形态（竖/横/平板）下拖放 10 次，无重叠、无溢出；
/// - 拖到死角无解时回弹原位；
/// - 切换形态后同一份默认布局自动换算。
///
/// 用法：开启右上角「编辑模式」→ 拖动任意按键。
void main() => runApp(const SpikeS2App());

class SpikeS2App extends StatelessWidget {
  const SpikeS2App({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Spike S2 · 布局引擎',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(brightness: Brightness.dark, useMaterial3: true),
      home: const DemoPage(),
    );
  }
}

/// 演示用三形态 → 模拟面板尺寸（与《05 UI/UX》§2 规格一致）
enum DemoForm {
  portrait('手机竖屏', SizeD(390, 844)),
  landscape('手机横屏', SizeD(844, 390)),
  tablet('平板', SizeD(800, 600));

  const DemoForm(this.label, this.panel);
  final String label;
  final SizeD panel;
}

const _keyLabels = {
  'k_pow': '电源',
  'k_mute': '静音',
  'k_vold': '音量−',
  'k_volu': '音量+',
  'k_back': '返回',
  'k_home': '主页',
  'k_menu': '菜单',
  'k_prev': '上一个',
  'k_play': '播放',
  'k_next': '下一个',
};

List<LayoutComponent> _defaults() => const [
      LayoutComponent(
          id: 'pad', type: ComponentType.touchpad, cx: .5, cy: .27, w: .92, h: .20),
      LayoutComponent(id: 'dpad', type: ComponentType.dpad, cx: .5, cy: .55, size: .58),
      LayoutComponent(id: 'k_pow', type: ComponentType.key, cx: .12, cy: .06, size: .13),
      LayoutComponent(id: 'k_mute', type: ComponentType.key, cx: .62, cy: .06, size: .13),
      LayoutComponent(id: 'k_vold', type: ComponentType.key, cx: .78, cy: .06, size: .13),
      LayoutComponent(id: 'k_volu', type: ComponentType.key, cx: .93, cy: .06, size: .13),
      LayoutComponent(id: 'k_back', type: ComponentType.key, cx: .25, cy: .80, size: .13),
      LayoutComponent(id: 'k_home', type: ComponentType.key, cx: .5, cy: .80, size: .13),
      LayoutComponent(id: 'k_menu', type: ComponentType.key, cx: .75, cy: .80, size: .13),
      LayoutComponent(id: 'k_prev', type: ComponentType.key, cx: .25, cy: .93, size: .13),
      LayoutComponent(id: 'k_play', type: ComponentType.key, cx: .5, cy: .93, size: .13),
      LayoutComponent(id: 'k_next', type: ComponentType.key, cx: .75, cy: .93, size: .13),
    ];

class DemoPage extends StatefulWidget {
  const DemoPage({super.key});

  @override
  State<DemoPage> createState() => _DemoPageState();
}

class _DemoPageState extends State<DemoPage> {
  DemoForm _form = DemoForm.portrait;
  bool _editing = false;
  final Map<DemoForm, List<LayoutComponent>> _layouts = {};
  String _status = '默认布局已就绪';
  String? _dragId;
  final Map<String, ({double cx, double cy})> _dragBase = {};
  final Map<String, Offset> _dragDelta = {};
  List<LayoutComponent>? _editSnapshot; // 进入编辑时的快照，供「取消」还原

  /// 每种形态的布局独立保存（对应 FR-8.6「设备 × 形态」）；
  /// 初始时对每个组件跑一遍求解器，保证任何形态下起点无重叠。
  List<LayoutComponent> _layoutFor(DemoForm f) =>
      _layouts.putIfAbsent(f, () => _autoArrange(_defaults(), f.panel));

  static List<LayoutComponent> _autoArrange(
      List<LayoutComponent> comps, SizeD panel) {
    final placed = <LayoutComponent>[];
    for (final c in comps) {
      final r = place(
        components: [...placed, c],
        draggedId: c.id,
        targetCx: c.cx,
        targetCy: c.cy,
        panel: panel,
      );
      placed.add(r == null ? c : c.copyWith(cx: r.cx, cy: r.cy));
    }
    return placed;
  }

  // ── 编辑模式进出（对应 FR-8.1/8.8：长按进入，保存/取消退出）──

  void _enterEdit() {
    HapticFeedback.mediumImpact();
    setState(() {
      _editing = true;
      _editSnapshot = List.of(_layouts[_form]!);
      _status = '编辑模式：拖动按键调整位置';
    });
  }

  void _exitEdit({required bool save}) {
    setState(() {
      if (!save && _editSnapshot != null) {
        _layouts[_form] = _editSnapshot!;
      }
      _editing = false;
      _editSnapshot = null;
      _dragId = null;
      if (save) _status = '布局已保存';
    });
  }

  void _resetDefault() {
    setState(() {
      _layouts[_form] = _autoArrange(_defaults(), _form.panel);
      _status = '已恢复默认布局';
    });
  }

  void _onDragStart(String id, DragStartDetails details) {
    if (!_editing) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('先开启右上角「编辑模式」再拖动'),
        duration: Duration(seconds: 1),
      ));
      return;
    }
    final c = _layouts[_form]!.firstWhere((c) => c.id == id);
    _dragBase[id] = (cx: c.cx, cy: c.cy);
    _dragDelta[id] = Offset.zero;
    setState(() => _dragId = id);
  }

  void _onDragUpdate(String id, DragUpdateDetails details) {
    if (!_editing) return;
    final base = _dragBase[id];
    if (base == null) return;
    final delta = (_dragDelta[id] ?? Offset.zero) + details.delta;
    _dragDelta[id] = delta;
    final panel = _form.panel;
    final r = place(
      components: _layouts[_form]!,
      draggedId: id,
      targetCx: base.cx + delta.dx / panel.width,
      targetCy: base.cy + delta.dy / panel.height,
      panel: panel,
    );
    if (r == null) {
      // 无解空间：保持上一个有效位置（回弹由下一帧自然呈现）
      setState(() => _status = '回弹：附近无可用空间');
      return;
    }
    setState(() {
      _status = '落位 (cx ${r.cx.toStringAsFixed(2)}, cy ${r.cy.toStringAsFixed(2)})';
      _layouts[_form] = [
        for (final c in _layouts[_form]!)
          if (c.id == id) c.copyWith(cx: r.cx, cy: r.cy) else c
      ];
    });
  }

  void _onDragEnd(String id) {
    _dragBase.remove(id);
    _dragDelta.remove(id);
    setState(() => _dragId = null);
  }

  @override
  Widget build(BuildContext context) {
    final panel = _form.panel;
    final comps = _layoutFor(_form).where((c) => !c.hidden).toList();
    return Scaffold(
      appBar: AppBar(
        title: const Text('Spike S2 · 布局引擎拖放演示'),
        actions: [
          Row(children: [
            Switch(
                value: _editing,
                onChanged: (v) => v ? _enterEdit() : _exitEdit(save: true)),
            const Text('编辑模式'),
          ]),
        ],
      ),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          child: SegmentedButton<DemoForm>(
            segments: [
              for (final f in DemoForm.values)
                ButtonSegment<DemoForm>(value: f, label: Text(f.label))
            ],
            selected: {_form},
            onSelectionChanged: (s) => setState(() => _form = s.first),
          ),
        ),
        Padding(
          padding: const EdgeInsets.all(4),
          child: Text(_status, style: const TextStyle(color: Colors.white54)),
        ),
        Expanded(
          child: Center(
            child: FittedBox(
              fit: BoxFit.contain,
              child: SizedBox(
                width: panel.width,
                height: panel.height,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: const Color(0xFF0B0D12),
                    borderRadius: BorderRadius.circular(24),
                    border: _editing
                        ? Border.all(color: Colors.amber, width: 1.5)
                        : null,
                  ),
                  child: Stack(children: [
                    for (final c in comps) _positionedComponent(c, panel),
                  ]),
                ),
              ),
            ),
          ),
        ),
        if (_editing)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
            child: Row(children: [
              Expanded(
                  child: OutlinedButton(
                      onPressed: () => _exitEdit(save: false),
                      child: const Text('取消'))),
              const SizedBox(width: 10),
              Expanded(
                  child: OutlinedButton(
                      onPressed: _resetDefault,
                      child: const Text('恢复默认'))),
              const SizedBox(width: 10),
              Expanded(
                  child: FilledButton(
                      onPressed: () => _exitEdit(save: true),
                      child: const Text('保存布局'))),
            ]),
          ),
      ],
      ),
    );
  }
  Widget _positionedComponent(LayoutComponent c, SizeD panel) {
    final r = c.rectOf(panel);
    return Positioned(
      left: r.left,
      top: r.top,
      width: r.width,
      height: r.height,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onPanStart: (d) => _onDragStart(c.id, d),
        onPanUpdate: (d) => _onDragUpdate(c.id, d),
        onPanEnd: (_) => _onDragEnd(c.id),
        onLongPress: _editing ? null : _enterEdit,
        child: _visualFor(c),
      ),
    );
  }

  Widget _visualFor(LayoutComponent c) {
    final dragging = _dragId == c.id;
    switch (c.type) {
      case ComponentType.key:
        return Container(
          decoration: BoxDecoration(
            gradient: const LinearGradient(
                colors: [Color(0xFF2E323C), Color(0xFF1A1D23)]),
            borderRadius: BorderRadius.circular(14),
            border:
                dragging ? Border.all(color: Colors.amber, width: 2) : null,
            boxShadow: dragging
                ? const [
                    BoxShadow(
                        color: Colors.black45,
                        blurRadius: 12,
                        offset: Offset(0, 6))
                  ]
                : null,
          ),
          alignment: Alignment.center,
          child: Text(_keyLabels[c.id] ?? c.id,
              style: const TextStyle(color: Colors.white70, fontSize: 11)),
        );
      case ComponentType.dpad:
        return Container(
          decoration: BoxDecoration(
            gradient: const RadialGradient(
                colors: [Color(0xFF30343E), Color(0xFF181B21)]),
            shape: BoxShape.circle,
            border: dragging ? Border.all(color: Colors.amber, width: 2) : null,
            boxShadow: const [
              BoxShadow(
                  color: Colors.black45, blurRadius: 10, offset: Offset(0, 4))
            ],
          ),
          alignment: Alignment.center,
          child: Container(
            width: 60,
            height: 60,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: const Color(0xFF23262E),
              border: Border.all(color: Colors.white12),
            ),
            child: const Text('OK',
                style: TextStyle(
                    color: Colors.white, fontWeight: FontWeight.w600)),
          ),
        );
      case ComponentType.touchpad:
        return Container(
          decoration: BoxDecoration(
            gradient: const LinearGradient(
                colors: [Color(0xFF20242D), Color(0xFF101218)]),
            borderRadius: BorderRadius.circular(20),
            border: dragging
                ? Border.all(color: Colors.amber, width: 2)
                : Border.all(color: Colors.white10),
          ),
          alignment: Alignment.center,
          child: const Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('触摸板',
                  style: TextStyle(color: Colors.white54, letterSpacing: 4)),
              SizedBox(height: 6),
              Text('滑动移动指针 · 轻点确认',
                  style: TextStyle(color: Colors.white24, fontSize: 10)),
            ],
          ),
        );
    }
  }
}
