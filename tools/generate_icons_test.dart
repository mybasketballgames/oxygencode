// 图标生成脚本(通过 flutter test 执行):
//   flutter test tools/generate_icons_test.dart
// 把 assets/icons/*.svg 渲染为 PNG(512px),供 flutter_launcher_icons 使用。
//
// 这是本项目自研的构建辅助,渲染内容为项目自带的原创 SVG 图标。
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> _renderToFile(
  String assetPath,
  String outPath,
  int size,
) async {
  final info = SvgAssetLoader(assetPath);
  final pictureInfo = await vg.loadPicture(info, null);
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  canvas.scale(size / 256);
  canvas.drawPicture(pictureInfo.picture);
  final pic = recorder.endRecording();
  final image = await pic.toImage(size, size);
  final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
  final bytes = byteData!.buffer.asUint8List();
  File(outPath)
    ..createSync(recursive: true)
    ..writeAsBytesSync(bytes);
  // ignore: avoid_print
  print('生成 $outPath(${bytes.length} bytes)');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('生成应用图标 PNG', () async {
    await _renderToFile(
        'assets/icons/icon_light.svg', 'assets/icons/icon_512.png', 512);
    await _renderToFile(
        'assets/icons/icon_dark.svg', 'assets/icons/icon_dark_512.png', 512);
    expect(File('assets/icons/icon_512.png').existsSync(), isTrue);
  });
}
