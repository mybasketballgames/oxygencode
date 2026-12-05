import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_pty/flutter_pty.dart';
import 'package:xterm/xterm.dart';

import '../../design/tokens.dart';
import '../../linux_env/linux_env_manager.dart';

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

  @override
  void initState() {
    super.initState();
    _start();
  }

  @override
  void dispose() {
    _pty?.kill();
    super.dispose();
  }

  Future<void> _start() async {
    try {
      final manager = LinuxEnvManager.instance;
      if (!manager.current.ready) {
        setState(() {
          _error = 'Linux 环境尚未安装:请先在「设置 → Linux 环境」中完成安装。';
        });
        return;
      }
      final terminal = Terminal(maxLines: 10000);
      final pty = await manager.startProotPty();
      pty.output.listen((data) {
        terminal.write(String.fromCharCodes(data));
      });
      terminal.onOutput = (data) {
        pty.write(Uint8List.fromList(utf8.encode(data)));
      };
      unawaited(pty.exitCode.then((code) {
        terminal.write('\r\n\x1b[90m[会话已退出,退出码 $code]\x1b[0m\r\n');
      }));
      setState(() {
        _terminal = terminal;
        _pty = pty;
      });
    } catch (e) {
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
            onPressed: () {
              _pty?.kill();
              setState(() {
                _terminal = null;
                _pty = null;
                _error = null;
              });
              _start();
            },
          ),
        ],
      ),
      backgroundColor: p.canvas,
      body: _error != null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  _error!,
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 14, color: p.textSecondary),
                ),
              ),
            )
          : _terminal == null
              ? const Center(child: CircularProgressIndicator())
              : TerminalView(
                  _terminal!,
                  autofocus: true,
                ),
    );
  }
}
