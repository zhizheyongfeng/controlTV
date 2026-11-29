/// 遥指 · Phase 0 预研启动页：两个 Spike 演示入口。
///
/// - S2 布局引擎拖放演示（已通过真机验收）
/// - S3 官方协议遥控（mDNS 发现 / 输 IP → 配对码 → 遥控键面）
library;

import 'package:flutter/material.dart';

import 'spike_s2_page.dart';
import 'spike_s3_page.dart';

// 兼容既有测试 import 'package:yaozhi_remote/main.dart'
export 'spike_s2_page.dart';
export 'spike_s3_page.dart';

void main() => runApp(const SpikeLauncherApp());

class SpikeLauncherApp extends StatelessWidget {
  const SpikeLauncherApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: '遥指 · Phase 0',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(brightness: Brightness.dark, useMaterial3: true),
      home: const LauncherPage(),
    );
  }
}

class LauncherPage extends StatelessWidget {
  const LauncherPage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('遥指 · Phase 0 预研')),
      body: ListView(
        padding: const EdgeInsets.all(12),
        children: [
          _SpikeCard(
            badge: 'S2 · 已通过',
            title: '布局引擎拖放演示',
            subtitle: '三形态拖放、防重叠、编辑工具栏',
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const SpikeS2App()),
            ),
          ),
          _SpikeCard(
            badge: 'S3 · 进行中',
            title: '官方协议遥控真电视',
            subtitle: '扫描/输 IP → 屏显配对码 → 方向键遥控（Android TV 6466/6467）',
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const SpikeS3App()),
            ),
          ),
        ],
      ),
    );
  }
}

class _SpikeCard extends StatelessWidget {
  final String badge;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  const _SpikeCard({
    required this.badge,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 8),
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(badge,
                  style: const TextStyle(
                      color: Colors.amber, fontSize: 12, letterSpacing: 1)),
              const SizedBox(height: 6),
              Text(title,
                  style: const TextStyle(
                      fontSize: 17, fontWeight: FontWeight.w600)),
              const SizedBox(height: 4),
              Text(subtitle,
                  style: const TextStyle(color: Colors.white54, fontSize: 12)),
            ],
          ),
        ),
      ),
    );
  }
}
