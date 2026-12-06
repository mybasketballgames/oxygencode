/// 多模态附件编码:把工作区附件转成三家上游协议通用的 base64 内容块。
///
/// 图片统一走降采样缩略图(复用 ViewImage 的预览逻辑),避免把大图直接
/// 塞进请求体;PDF 仅在小体积时直传。无法编码的附件会被静默跳过,
/// 保证请求仍可发送(不在文本里插入任何路径兜底)。
library;

import 'dart:convert';

import '../agent/tools/image_tool.dart';
import 'protocol.dart';

class EncodedAttachment {
  const EncodedAttachment(this.mime, this.data);

  final String mime;
  final String data;
}

/// PDF 直传上限(Anthropic/Gemini 均约 5MB,留余量)。
const int kMaxPdfBytes = 4 * 1024 * 1024;

EncodedAttachment? encodeAttachment(ChatAttachment attachment) {
  try {
    final raw = attachment.data;
    if (attachment.isImage) {
      final ext = attachment.path.split('.').last.toLowerCase();
      final preview = buildImagePreview(raw, ext);
      if (preview == null) return null;
      return EncodedAttachment(preview.mime, base64Encode(preview.bytes));
    }
    if (attachment.mime == 'application/pdf' && raw.length <= kMaxPdfBytes) {
      return EncodedAttachment('application/pdf', base64Encode(raw));
    }
    return null;
  } catch (_) {
    return null;
  }
}

List<EncodedAttachment> encodeAttachments(
  List<ChatAttachment>? attachments, {
  bool allowImages = true,
}) {
  final out = <EncodedAttachment>[];
  for (final a in attachments ?? const <ChatAttachment>[]) {
    if (a.isImage && !allowImages) continue;
    final encoded = encodeAttachment(a);
    if (encoded != null) out.add(encoded);
  }
  return out;
}
