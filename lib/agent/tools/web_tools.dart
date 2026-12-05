/// 网络工具与实现:WebFetch / WebSearch。
library;

import 'dart:convert';

import 'package:dio/dio.dart';

import 'tool.dart';

/// 基于 dio 的网络服务实现。
class DioWebService implements WebService {
  DioWebService({Dio? dio}) : _dio = dio ?? Dio();

  final Dio _dio;

  static const _userAgent =
      'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 OxygenCode/1.0';

  @override
  Future<FetchResult> fetch(String url, {String? prompt}) async {
    final resp = await _dio.get<List<int>>(
      url,
      options: Options(
        responseType: ResponseType.bytes,
        headers: {'User-Agent': _userAgent},
        sendTimeout: const Duration(seconds: 20),
        receiveTimeout: const Duration(seconds: 30),
        validateStatus: (s) => s != null && s < 400,
      ),
    );
    final contentType = resp.headers.value('content-type') ?? '';
    String text;
    if (contentType.contains('text/html') ||
        contentType.isEmpty ||
        contentType.contains('text/plain') ||
        contentType.contains('json')) {
      final charset =
          contentType.contains('gbk') ? 'gbk' : 'utf-8';
      try {
        text = encodingDecode(resp.data ?? const [], charset);
      } catch (_) {
        text = utf8.decode(resp.data ?? const [], allowMalformed: true);
      }
      if (contentType.contains('text/html')) {
        text = htmlToText(text);
      }
    } else {
      text = '(二进制内容,${(resp.data?.length ?? 0)} 字节,类型 $contentType)';
    }
    if (text.length > 20000) {
      text = '${text.substring(0, 20000)}\n…[内容截断]';
    }
    return FetchResult(text: text, finalUrl: resp.headers.value('location') ?? url);
  }

  @override
  Future<SearchResult> search(String query) async {
    // 引擎回退:Bing(国内可达)→ DuckDuckGo。
    Object? lastError;
    try {
      return await _searchBing(query);
    } catch (e) {
      lastError = e;
    }
    try {
      return await _searchDuckDuckGo(query);
    } catch (e) {
      lastError = e;
    }
    throw Exception('两个搜索引擎均不可达(最后错误:$lastError)');
  }

  /// Bing 搜索(国内直连可用)。
  Future<SearchResult> _searchBing(String query) async {
    final resp = await _dio.get<String>(
      'https://www.bing.com/search',
      queryParameters: {'q': query, 'mkt': 'zh-CN'},
      options: Options(
        headers: {'User-Agent': _userAgent},
        responseType: ResponseType.plain,
        validateStatus: (s) => s != null && s < 400,
      ),
    );
    final hits = parseBingResults(resp.data ?? '');
    if (hits.isEmpty) {
      return SearchResult(summary: '未找到与「$query」相关的结果。', results: const []);
    }
    return _format(query, hits);
  }

  /// DuckDuckGo 搜索(回退引擎)。
  Future<SearchResult> _searchDuckDuckGo(String query) async {
    final resp = await _dio.get<String>(
      'https://html.duckduckgo.com/html/',
      queryParameters: {'q': query},
      options: Options(
        headers: {'User-Agent': _userAgent},
        responseType: ResponseType.plain,
        validateStatus: (s) => s != null && s < 400,
      ),
    );
    final hits = parseDuckDuckGoResults(resp.data ?? '');
    if (hits.isEmpty) {
      return SearchResult(summary: '未找到与「$query」相关的结果。', results: const []);
    }
    return _format(query, hits);
  }

  SearchResult _format(String query, List<SearchHit> hits) {
    final buf = StringBuffer();
    for (var i = 0; i < hits.length; i++) {
      final h = hits[i];
      buf.writeln('${i + 1}. ${h.title} — ${h.url}');
      if (h.snippet.isNotEmpty) buf.writeln('   ${h.snippet}');
    }
    return SearchResult(
      summary: '「$query」的前 ${hits.length} 条结果:\n$buf',
      results: hits,
    );
  }

  static String encodingDecode(List<int> bytes, String charset) =>
      charset == 'gbk'
          ? GbkCodec().decode(bytes)
          : utf8.decode(bytes, allowMalformed: true);
}

/// GBK 解码占位(移动端主用 UTF-8;GBK 暂以 latin1 降级避免崩溃)。
class GbkCodec extends Encoding {
  @override
  String get name => 'gbk-fallback';

  @override
  String decode(List<int> encoded, {bool? allowInvalid}) =>
      latin1.decode(encoded, allowInvalid: true);

  @override
  Converter<List<int>, String> get decoder =>
      Latin1ExtensionDecoder();

  @override
  Converter<String, List<int>> get encoder => latin1.encoder;
}

class Latin1ExtensionDecoder extends Converter<List<int>, String> {
  @override
  String convert(List<int> input, [int start = 0, int? end]) =>
      latin1.decode(input, allowInvalid: true);
}

/// 极简 HTML → 纯文本(去 script/style/标签/压缩空白)。
String htmlToText(String html) {
  var s = html;
  s = s.replaceAll(RegExp(r'<script[\s\S]*?</script>', caseSensitive: false), '');
  s = s.replaceAll(RegExp(r'<style[\s\S]*?</style>', caseSensitive: false), '');
  s = s.replaceAll(RegExp(r'<noscript[\s\S]*?</noscript>', caseSensitive: false), '');
  s = s.replaceAll(RegExp(r'<br\s*/?>|</p>|</div>|</li>|</tr>|</h[1-6]>',
      caseSensitive: false), '\n');
  s = s.replaceAll(RegExp(r'<[^>]+>'), '');
  s = s.replaceAll(RegExp(r'&nbsp;'), ' ');
  s = s.replaceAll(RegExp(r'&amp;'), '&');
  s = s.replaceAll(RegExp(r'&lt;'), '<');
  s = s.replaceAll(RegExp(r'&gt;'), '>');
  s = s.replaceAll(RegExp(r'&quot;'), '"');
  s = s.replaceAll(RegExp(r'&#39;|&apos;'), "'");
  s = s.replaceAll(RegExp(r'[ \t]+'), ' ');
  s = s.replaceAll(RegExp(r'\n{3,}'), '\n\n');
  return s.trim();
}

/// 解析 Bing 搜索结果页。
List<SearchHit> parseBingResults(String html) {
  final hits = <SearchHit>[];
  // Bing 结果块:<li class="b_algo"> ... <h2><a href="URL">标题</a></h2> ... <p>摘要</p>
  final blockRe =
      RegExp(r'<li class="b_algo"[\s\S]*?</li>', caseSensitive: false);
  final linkRe = RegExp(r'<h2[^>]*><a[^>]+href="([^"]+)"[^>]*>([\s\S]*?)</a>',
      caseSensitive: false);
  final pRe = RegExp(r'<p[^>]*>([\s\S]*?)</p>', caseSensitive: false);
  for (final block in blockRe.allMatches(html)) {
    final b = block.group(0) ?? '';
    final link = linkRe.firstMatch(b);
    if (link == null) continue;
    var url = link.group(1) ?? '';
    if (url.startsWith('//')) url = 'https:$url';
    final title = htmlToText(link.group(2) ?? '');
    final pMatch = pRe.firstMatch(b);
    final snippet = pMatch == null ? '' : htmlToText(pMatch.group(1) ?? '');
    if (title.isEmpty || url.isEmpty) continue;
    hits.add(SearchHit(title: title, url: url, snippet: snippet));
    if (hits.length >= 8) break;
  }
  return hits;
}

/// 解析 DuckDuckGo HTML 结果。
List<SearchHit> parseDuckDuckGoResults(String html) {
  final hits = <SearchHit>[];
  final linkRe = RegExp(
    r'<a[^>]+class="result__a"[^>]*href="([^"]+)"[^>]*>([\s\S]*?)</a>',
    caseSensitive: false,
  );
  final snippetRe =
      RegExp(r'<a[^>]+class="result__snippet"[^>]*>([\s\S]*?)</a>',
          caseSensitive: false);
  final snippets = snippetRe.allMatches(html).toList();
  var idx = 0;
  for (final m in linkRe.allMatches(html)) {
    var url = m.group(1) ?? '';
    // DDG 常用 //duckduckgo.com/l/?uddg=<encoded> 跳转。
    final uddg = RegExp(r'uddg=([^&]+)').firstMatch(url);
    if (uddg != null) {
      url = Uri.decodeComponent(uddg.group(1) ?? url);
    }
    if (url.startsWith('//')) url = 'https:$url';
    final title = htmlToText(m.group(2) ?? '');
    final snippet =
        idx < snippets.length ? htmlToText(snippets[idx].group(1) ?? '') : '';
    idx++;
    if (title.isEmpty || url.isEmpty) continue;
    hits.add(SearchHit(title: title, url: url, snippet: snippet));
    if (hits.length >= 8) break;
  }
  return hits;
}

/// WebFetch 工具。
class WebFetchTool extends Tool {
  @override
  String get name => 'WebFetch';

  @override
  String get description =>
      '抓取指定 URL 的网页内容并转为纯文本(HTML 自动提取正文)。适合阅读文档、文章、API 说明。';

  @override
  Map<String, dynamic> get parameters => Schemas.object(
        properties: {
          'url': Schemas.string('完整的 http/https URL'),
        },
        requiredList: ['url'],
      );

  @override
  bool get readOnly => true;

  @override
  Future<ToolResult> execute(
    Map<String, dynamic> args,
    AgentServices services,
  ) async {
    final url = (args['url'] as String? ?? '').trim();
    if (!url.startsWith('http://') && !url.startsWith('https://')) {
      return ToolResult.error('url 必须以 http:// 或 https:// 开头。');
    }
    try {
      final result = await services.web.fetch(url);
      return ToolResult('URL:${result.finalUrl}\n\n${result.text}');
    } on DioException catch (e) {
      return ToolResult.error('抓取失败:${e.type.name}(状态码 ${e.response?.statusCode})');
    } catch (e) {
      return ToolResult.error('抓取失败:$e');
    }
  }
}

/// WebSearch 工具。
class WebSearchTool extends Tool {
  @override
  String get name => 'WebSearch';

  @override
  String get description => '联网搜索,返回前若干条结果的标题、链接与摘要。';

  @override
  Map<String, dynamic> get parameters => Schemas.object(
        properties: {
          'query': Schemas.string('搜索关键词'),
        },
        requiredList: ['query'],
      );

  @override
  bool get readOnly => true;

  @override
  Future<ToolResult> execute(
    Map<String, dynamic> args,
    AgentServices services,
  ) async {
    final query = (args['query'] as String? ?? '').trim();
    if (query.isEmpty) return ToolResult.error('query 不能为空。');
    try {
      final result = await services.web.search(query);
      return ToolResult(result.summary);
    } catch (e) {
      return ToolResult.error('搜索失败(可能网络受限):$e');
    }
  }
}
