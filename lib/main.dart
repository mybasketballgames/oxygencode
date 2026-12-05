import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app.dart';
import 'linux_env/linux_env_manager.dart';
import 'plugins/plugin_manager.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  // 恢复 Linux 环境状态并加载插件扩展点(不阻塞启动)。
  unawaited(LinuxEnvManager.instance.restore());
  unawaited(PluginManager.instance.loadInstalled());
  // 前台服务:对话执行期间保活,避免退到后台后任务被系统冻结打断。
  FlutterForegroundTask.init(
    androidNotificationOptions: AndroidNotificationOptions(
      channelId: 'oxygencode_task',
      channelName: '任务执行保活',
      channelImportance: NotificationChannelImportance.LOW,
      priority: NotificationPriority.LOW,
      showBadge: false,
      showWhen: false,
    ),
    iosNotificationOptions: const IOSNotificationOptions(
      showNotification: true,
      playSound: false,
    ),
    foregroundTaskOptions: ForegroundTaskOptions(
      eventAction: ForegroundTaskEventAction.nothing(),
      stopWithTask: false,
      allowAutoRestart: false,
    ),
  );
  runApp(const ProviderScope(child: OxygencodeApp()));
}

