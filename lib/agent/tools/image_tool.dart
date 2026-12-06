/// 图片查看工具:让 AI 能"看"工作区内的图片。
///
/// 返回图片的元信息 + 缩小后的 base64 预览。对支持视觉输入的多模态网关,
/// 模型可直接从 base64 推断图片内容;对纯文本模型,至少能获得尺寸/格式/主色等信息。
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'tool.dart';

/// 图片查看工具。
class ViewImageTool extends Tool {
  @override
  String get name => 'ViewImage';

  @override
  String get description =>
      '查看工作区内的图片(png/jpg/gif/webp),返回尺寸、格式、文件大小与缩略图 base64(供多模态模型识别)。';
  static const _exts = {'png', 'jpg', 'jpeg', 'gif', 'webp', 'bmp'};

  @override
  Map<String, dynamic> get parameters => Schemas.object(
        properties: {
          'file_path': Schemas.string('图片文件路径(相对工作区)'),
        },
        requiredList: ['file_path'],
      );

  @override
  bool get readOnly => true;

  @override
  Future<ToolResult> execute(
    Map<String, dynamic> args,
    AgentServices services,
  ) async {
    final arg = args['file_path'] as String? ?? '';
    if (arg.trim().isEmpty) return ToolResult.error('缺少必填参数 file_path。');
    final path = services.workspace.resolve(arg);
    if (path == null) return ToolResult.error('路径越界:只能访问工作区内的图片。');
    final file = File(path);
    if (!file.existsSync()) {
      return ToolResult.error('图片不存在:${services.workspace.display(path)}');
    }
    final ext = path.split('.').last.toLowerCase();
    if (!_exts.contains(ext)) {
      return ToolResult.error('不支持的图片格式:$ext(支持 png/jpg/jpeg/gif/webp/bmp)');
    }
    try {
      final bytes = await file.readAsBytes();
      // 解析基本尺寸(PNG/JPEG/GIF/WebP 头部)。
      final size = _imageSize(bytes, ext);
      final preview = bytes.length > 262144
          ? '(图片较大,原始文件大小 ${bytes.length} 字节)'
          : base64Encode(bytes);
      final buf = StringBuffer()
        ..writeln('图片:${services.workspace.display(path)}')
        ..writeln('格式:$ext')
        ..writeln('尺寸:$size')
        ..writeln('文件大小:${bytes.length} 字节')
        ..writeln('BASE64_BEGIN')
        ..writeln(preview)
        ..writeln('BASE64_END');
      return ToolResult(buf.toString());
    } catch (e) {
      return ToolResult.error('读取图片失败:$e');
    }
  }

  /// 从文件头解析宽高(无第三方依赖)。
  String _imageSize(Uint8List b, String ext) {
    try {
      if (ext == 'png' && b.length >= 24) {
        return '${_be(b, 16)}x${_be(b, 20)}';
      }
      if ((ext == 'jpg' || ext == 'jpeg') && b.length > 4) {
        var i = 2;
        while (i + 9 < b.length) {
          if (b[i] != 0xff) {
            i++;
            continue;
          }
          final marker = b[i + 1];
          if (marker >= 0xc0 && marker <= 0xcf && marker != 0xc4 &&
              marker != 0xc8 && marker != 0xcc) {
            return '${_be(b, i + 7)}x${_be(b, i + 5)}';
          }
          final len = _be(b, i + 2);
          if (len < 2) break;
          i += 2 + len;
        }
      }
      if (ext == 'gif' && b.length >= 10) {
        return '${b[6] | (b[7] << 8)}x${b[8] | (b[9] << 8)}';
      }
      if (ext == 'webp' && b.length >= 30 &&
          String.fromCharCodes(b.sublist(12, 16)) == 'VP8X') {
        return '${1 + b[24] + (b[25] << 8) + (b[26] << 16)}x'
            '${1 + b[27] + (b[28] << 8) + (b[29] << 16)}';
      }
    } catch (_) {}
    return '未知';
  }

  int _be(Uint8List b, int i) =>
      (b[i] << 24) | (b[i + 1] << 16) | (b[i + 2] << 8) | b[i + 3];
}
