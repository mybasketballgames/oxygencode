import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:oxygencode/agent/tools/image_tool.dart';
import 'package:oxygencode/agent/tools/tool.dart';

class _Ws implements WorkspaceRef {
  _Ws(this.rootPath) {
    Directory(rootPath).createSync(recursive: true);
  }

  @override
  final String rootPath;

  @override
  String? resolve(String input) =>
      input.startsWith('/') ? input : '$rootPath/$input';

  @override
  String display(String absolutePath) =>
      absolutePath.replaceFirst('$rootPath/', '');
}

AgentServices _services(WorkspaceRef ws) => AgentServices(
      workspace: ws,
      shell: UnavailableShell(),
      todos: _Todos(),
      web: _Web(),
    );

class _Todos implements TodoStore {
  @override
  List<TodoItem> get items => const [];

  @override
  TodoItem add(String subject) => TodoItem(id: '1', subject: subject);

  @override
  TodoItem? update(String id, {String? subject, String? status}) => null;

  @override
  TodoItem? get(String id) => null;
}

class _Web implements WebService {
  @override
  Future<FetchResult> fetch(String url, {String? prompt}) async =>
      FetchResult(text: '', finalUrl: url);

  @override
  Future<SearchResult> search(String query) async =>
      SearchResult(summary: '', results: const []);
}

Uint8List _noisyPng(int w, int h) {
  final image = img.Image(width: w, height: h);
  var seed = 12345;
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      seed = (seed * 1103515245 + 12345) & 0x7fffffff;
      image.setPixelRgb(
          x, y, seed & 0xff, (seed >> 8) & 0xff, (seed >> 16) & 0xff);
    }
  }
  return Uint8List.fromList(img.encodePng(image));
}

void main() {
  test('小图直接返回原图与原始 MIME', () {
    final image = img.Image(width: 32, height: 24);
    img.fill(image, color: img.ColorRgb8(255, 0, 0));
    final bytes = Uint8List.fromList(img.encodePng(image));

    final preview = buildImagePreview(bytes, 'png');
    expect(preview, isNotNull);
    expect(preview!.isThumbnail, isFalse);
    expect(preview.mime, 'image/png');
    expect(preview.bytes.length, bytes.length);
    expect(preview.width, 32);
    expect(preview.height, 24);
  });

  test('大图降采样为体积受控的 JPEG 缩略图', () {
    final bytes = _noisyPng(900, 700);
    expect(bytes.length, greaterThan(kMaxPreviewBytes));

    final preview = buildImagePreview(bytes, 'png');
    expect(preview, isNotNull);
    expect(preview!.isThumbnail, isTrue);
    expect(preview.mime, 'image/jpeg');
    expect(preview.bytes.length, lessThanOrEqualTo(kMaxPreviewBytes));
    expect(preview.width, lessThanOrEqualTo(1024));
    expect(preview.height, lessThanOrEqualTo(1024));
    expect(img.decodeImage(preview.bytes), isNotNull);
  });

  test('ViewImage 对大图仍返回 base64 内容', () async {
    final dir = Directory.systemTemp.createTempSync('oxy-image-test');
    addTearDown(() {
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    });
    await File('${dir.path}/big.png').writeAsBytes(_noisyPng(900, 700));

    final result = await ViewImageTool().execute(
      {'file_path': 'big.png'},
      _services(_Ws(dir.path)),
    );
    expect(result.isError, isFalse);
    expect(result.output, contains('BASE64_BEGIN'));
    expect(result.output, contains('BASE64_END'));
    expect(result.output, contains('缩略图'));
    final body = result.output
        .split('BASE64_BEGIN')[1]
        .split('BASE64_END')[0]
        .trim();
    expect(body.isNotEmpty, isTrue);
  });
}
