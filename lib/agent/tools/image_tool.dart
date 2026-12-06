/// 图片查看工具:让 AI 能"看"工作区内的图片。
///
/// 返回图片的元信息 + base64 预览。大图会先生成降采样缩略图再编码,
/// 保证工具结果体积可控且始终包含可视内容(旧版大图直接省略 base64,
/// 导致多模态模型拿不到任何图像内容)。
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:image/image.dart' as img;

import 'tool.dart';

/// 预览结果。
class ImagePreview {
  const ImagePreview({
    required this.bytes,
    required this.mime,
    required this.width,
    required this.height,
    required this.isThumbnail,
  });

  /// 实际随工具结果返回的图片字节(原图或缩略图)。
  final Uint8List bytes;

  /// 对应的 MIME 类型。
  final String mime;

  /// 预览像素尺寸。
  final int width;
  final int height;

  /// 是否为缩放后的缩略图。
  final bool isThumbnail;
}

/// 生成图片预览:小图直接返回原图,大图降采样为 JPEG 缩略图。
///
/// 无法解码或分辨率异常时返回 null,由调用方给出可读提示。
ImagePreview? buildImagePreview(Uint8List bytes, String ext) {
  // 原图足够小:直接返回,保留原始格式与透明度。
  if (bytes.length <= kMaxPreviewBytes) {
    final wh = _imageSize(bytes, ext);
    return ImagePreview(
      bytes: bytes,
      mime: _mimeOf(ext),
      width: wh.$1 ?? 0,
      height: wh.$2 ?? 0,
      isThumbnail: false,
    );
  }

  // 先按文件头估算分辨率,避免解码超大图造成内存峰值。
  final headerSize = _imageSize(bytes, ext);
  if ((headerSize.$1 ?? 0) > 8000 || (headerSize.$2 ?? 0) > 8000) {
    return null;
  }

  final decoded = img.decodeImage(bytes);
  if (decoded == null) return null;

  // 逐级缩小,直到 base64 结果落在安全体积内。
  for (final side in const [1024, 768, 512, 384, 256]) {
    final resized = _fit(decoded, side);
    final encoded = img.encodeJpg(resized, quality: 78);
    if (encoded.length <= kMaxPreviewBytes) {
      return ImagePreview(
        bytes: Uint8List.fromList(encoded),
        mime: 'image/jpeg',
        width: resized.width,
        height: resized.height,
        isThumbnail: true,
      );
    }
  }

  // 极端情况下仍超限:用最低质量保底,至少让模型看到内容。
  final smallest = _fit(decoded, 256);
  return ImagePreview(
    bytes: Uint8List.fromList(img.encodeJpg(smallest, quality: 55)),
    mime: 'image/jpeg',
    width: smallest.width,
    height: smallest.height,
    isThumbnail: true,
  );
}

/// 单份预览的目标字节上限(base64 膨胀后约 240KB,避免撑爆上下文)。
const int kMaxPreviewBytes = 180 * 1024;

img.Image _fit(img.Image src, int maxSide) {
  final longest = src.width > src.height ? src.width : src.height;
  if (longest <= maxSide) return src;
  final scale = maxSide / longest;
  final w = src.width == longest ? maxSide : (src.width * scale).round();
  final h = src.height == longest ? maxSide : (src.height * scale).round();
  return img.copyResize(
    src,
    width: w < 1 ? 1 : w,
    height: h < 1 ? 1 : h,
    interpolation: img.Interpolation.average,
  );
}

String _mimeOf(String ext) => switch (ext) {
  'png' => 'image/png',
  'jpg' || 'jpeg' => 'image/jpeg',
  'gif' => 'image/gif',
  'webp' => 'image/webp',
  'bmp' => 'image/bmp',
  _ => 'application/octet-stream',
};

/// 图片查看工具。
class ViewImageTool extends Tool {
  @override
  String get name => 'ViewImage';

  @override
  String get description =>
      '查看工作区内的图片(png/jpg/gif/webp/bmp),返回尺寸、格式、文件大小与缩略图 base64(供多模态模型识别)。';
  static const _exts = {'png', 'jpg', 'jpeg', 'gif', 'webp', 'bmp'};

  @override
  Map<String, dynamic> get parameters => Schemas.object(
    properties: {'file_path': Schemas.string('图片文件路径(相对工作区)')},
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
      final size = _imageSize(bytes, ext);
      final buf = StringBuffer()
        ..writeln('图片:${services.workspace.display(path)}')
        ..writeln('格式:$ext')
        ..writeln('尺寸:${size.$1 ?? '未知'}x${size.$2 ?? '未知'}')
        ..writeln('文件大小:${bytes.length} 字节');

      final preview = buildImagePreview(bytes, ext);
      if (preview == null) {
        buf.writeln(
          '预览:无法生成(图片过大、损坏或格式不受支持);'
          '请先用 ImageMagick/ffmpeg 缩小后重试。',
        );
        return ToolResult(buf.toString());
      }

      buf
        ..writeln(
          '预览:${preview.isThumbnail ? '缩略图' : '原图'} '
          '${preview.width}x${preview.height} ${preview.mime}, '
          '${preview.bytes.length} 字节',
        )
        ..writeln('BASE64_BEGIN')
        ..writeln(base64Encode(preview.bytes))
        ..writeln('BASE64_END');
      return ToolResult(buf.toString());
    } catch (e) {
      return ToolResult.error('读取图片失败:$e');
    }
  }
}

/// 从文件头解析宽高(无第三方依赖)。
(int?, int?) _imageSize(Uint8List b, String ext) {
  try {
    if (ext == 'png' && b.length >= 24) {
      return (_be(b, 16), _be(b, 20));
    }
    if ((ext == 'jpg' || ext == 'jpeg') && b.length > 4) {
      var i = 2;
      while (i + 9 < b.length) {
        if (b[i] != 0xff) {
          i++;
          continue;
        }
        final marker = b[i + 1];
        if (marker >= 0xc0 &&
            marker <= 0xcf &&
            marker != 0xc4 &&
            marker != 0xc8 &&
            marker != 0xcc) {
          return (_be(b, i + 7), _be(b, i + 5));
        }
        final len = _be(b, i + 2);
        if (len < 2) break;
        i += 2 + len;
      }
    }
    if (ext == 'gif' && b.length >= 10) {
      return (b[6] | (b[7] << 8), b[8] | (b[9] << 8));
    }
    if (ext == 'webp' &&
        b.length >= 30 &&
        String.fromCharCodes(b.sublist(12, 16)) == 'VP8X') {
      return (
        1 + b[24] + (b[25] << 8) + (b[26] << 16),
        1 + b[27] + (b[28] << 8) + (b[29] << 16),
      );
    }
  } catch (_) {}
  return (null, null);
}

int _be(Uint8List b, int i) =>
    (b[i] << 24) | (b[i + 1] << 16) | (b[i + 2] << 8) | b[i + 3];
