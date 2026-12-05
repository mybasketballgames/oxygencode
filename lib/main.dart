import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app.dart';
import 'linux_env/linux_env_manager.dart';
import 'plugins/plugin_manager.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  // 恢复 Linux 环境状态并加载插件扩展点(不阻塞启动)。
  unawaited(LinuxEnvManager.instance.restore());
  unawaited(PluginManager.instance.loadInstalled());
  runApp(const ProviderScope(child: OxygencodeApp()));
}
