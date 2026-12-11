import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_pty/flutter_pty.dart';
import 'package:xterm/xterm.dart';

import '../../design/tokens.dart';
import '../../linux_env/linux_env_manager.dart';
import '../settings/env_page.dart';

/// 全屏终端页:proot Ubuntu bash(经 PTY)。
class TerminalPage extends StatefulWidget {
  const TerminalPage({super.key});

  @override
  State<TerminalPage> createState() => _TerminalPageState();
}

class _TerminalPageState extends State<TerminalPage> {
  Terminal? _terminal;
  Pty? _pty;
  String? _error;
  bool _loginShell = false;
  int _generation = 0;

  @override
  void dispose() {
    _generation++;
    _pty?.kill();
    super.dispose();
  }

  Future<void> _start() async {
    _pty?.kill();
    final generation = ++_generation;
    try {
      final manager = LinuxEnvManager.instance;
      if (!manager.current.ready) {
        if (!mounted) return;
        setState(() {
          _error = 'Linux 环境尚未安装:请先在「设置 → Linux 环境」中完成安装。';
        });
        return;
      }
      // 预检:验证 proot + bash 能否正常启动,给出明确错误而非 255。
      final preflight = await manager.preflightCheck();
      if (preflight != null) {
        if (!mounted || generation != _generation) return;
        setState(() {
          _error = '终端预检失败:$preflight\n请到「设置 → Linux 环境」重新安装。';
        });
        return;
      }
      final terminal = Terminal(maxLines: 10000);
      final pty = await manager.startProotPty(loginShell: _loginShell);
      if (generation != _generation) {
        pty.kill();
        return;
      }

      // 保留尾部输出:proot 的 fatal error 往往就是退出码 255 的真正原因。
      final output = StringBuffer();
      pty.output.listen((data) {
        final text = String.fromCharCodes(data);
        output.write(text);
        if (output.length > 8000) {
          output.clear();
          output.write(text);
        }
        terminal.write(text);
      });
      terminal.onOutput = (data) {
        pty.write(Uint8List.fromList(utf8.encode(data)));
      };
      unawaited(
        pty.exitCode.then((code) {
          if (!mounted || generation != _generation || code == 0) return;
          final tail = output.toString().trim();
          setState(() {
            _error =
                '会话已退出(退出码 $code)。\n'
                '${tail.isEmpty ? 'proot 未输出错误信息,可能是 rootfs 损坏或内核不兼容。' : tail.substring(tail.length > 1200 ? tail.length - 1200 : 0)}';
          });
        }),
      );
      if (!mounted) return;
      setState(() {
        _terminal = terminal;
        _pty = pty;
        _error = null;
      });
    } catch (e) {
      if (!mounted || generation != _generation) return;
      setState(() {
        _error = '终端启动失败:$e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = OxyPalette.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('终端 (Ubuntu)'),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: '重启会话',
            onPressed: _start,
          ),
        ],
      ),
      backgroundColor: p.canvas,
      body: _error != null
          ? Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      _error!,
                      textAlign: TextAlign.left,
                      style: TextStyle(
                        fontSize: 12,
                        color: p.danger,
                        fontFamily: 'monospace',
                      ),
                    ),
                    const SizedBox(height: 20),
                    FilledButton.icon(
                      style: FilledButton.styleFrom(
                        backgroundColor: OxyColors.brand,
                      ),
                      icon: const Icon(Icons.restart_alt),
                      label: Text(
                        _loginShell ? '改用普通 Shell 重试' : '以登录 Shell 重试',
                      ),
                      onPressed: () {
                        setState(() {
                          _loginShell = !_loginShell;
                          _error = null;
                          _terminal = null;
                          _pty = null;
                        });
                        _start();
                      },
                    ),
                    const SizedBox(height: 10),
                    OutlinedButton.icon(
                      icon: const Icon(Icons.download),
                      label: const Text('重新安装 Linux 环境'),
                      onPressed: () => Navigator.push(
                        context,
                        MaterialPageRoute(builder: (_) => const LinuxEnvPage()),
                      ),
                    ),
                  ],
                ),
              ),
            )
          : _terminal == null
          ? const Center(child: CircularProgressIndicator())
          : TerminalView(_terminal!, autofocus: true),
    );
  }
}
