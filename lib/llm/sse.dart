/// 流式辅助工具:SSE 行解析与网络错误转译。
///
/// 三家协议的流式响应均为 `data: <json>` 帧序列;解析函数为纯函数,
/// 便于单元测试。错误转译把 Dio 异常映射为面向用户的中文提示。
library;

import 'dart:convert';

import 'package:dio/dio.dart';

/// 从一行 SSE 文本中提取 data 载荷;非 data 行或空载荷返回 null。
String? sseDataPayload(String line) {
  final l = line.trimLeft();
  if (!l.startsWith('data:')) return null;
  final payload = l.substring(5).trim();
  return payload.isEmpty ? null : payload;
}

/// OpenAI 兼容流的结束哨兵。
const String kOpenAiDoneSentinel = '[DONE]';

/// 把 Dio 异常转译为面向用户的中文错误信息。
String friendlyDioError(DioException e) {
  final status = e.response?.statusCode;
  switch (e.type) {
    case DioExceptionType.connectionTimeout:
    case DioExceptionType.sendTimeout:
    case DioExceptionType.receiveTimeout:
      return '连接超时,请检查网络或 BaseURL';
    case DioExceptionType.connectionError:
      return '无法连接服务器,请检查 BaseURL 与网络(国内访问部分国际端点需要代理)';
    default:
      break;
  }
  if (status == 401 || status == 403) return '鉴权失败($status),请检查 API Key';
  if (status == 404) return '接口不存在(404),请检查 BaseURL 是否正确';
  if (status == 429) return '请求过于频繁或额度不足(429)';
  if (status != null && status >= 500) return '上游服务错误($status),请稍后重试';
  var detail = e.response?.data?.toString() ?? '';
  if (detail.length > 300) detail = detail.substring(0, 300);
  return '请求失败${status == null ? '' : '($status)'}${detail.isEmpty ? '' : ':$detail'}';
}

/// 解析上游返回体中的错误描述(尽力而为)。
String extractUpstreamErrorMessage(dynamic data) {
  try {
    if (data is Map) {
      final err = data['error'];
      if (err is Map) return err['message']?.toString() ?? jsonEncode(err);
      if (err != null) return err.toString();
      return jsonEncode(data);
    }
    if (data is String && data.isNotEmpty) return data;
  } catch (_) {}
  return '';
}
