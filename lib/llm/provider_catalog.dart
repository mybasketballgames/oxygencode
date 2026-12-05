/// LLM 供应商模板目录(内置预置)。
///
/// 需求确认后在设置页中实现:可从模板一键创建配置(API Key 本地安全存储),
/// 并支持任意自定义 OpenAI 兼容端点。详见 docs/REQUIREMENTS.md FR-4。
library;

/// 上游协议类型。
enum ProviderProtocol { anthropic, openaiCompatible, gemini }

extension ProviderProtocolLabel on ProviderProtocol {
  String get label => switch (this) {
        ProviderProtocol.anthropic => 'Anthropic Messages',
        ProviderProtocol.openaiCompatible => 'OpenAI 兼容',
        ProviderProtocol.gemini => 'Google Gemini',
      };
}

/// 供应商区域。
enum ProviderRegion { international, domestic }

extension ProviderRegionLabel on ProviderRegion {
  String get label => switch (this) {
        ProviderRegion.international => '国际',
        ProviderRegion.domestic => '国内',
      };
}

/// 单个供应商模板。
class ProviderTemplate {
  const ProviderTemplate({
    required this.id,
    required this.name,
    required this.protocol,
    required this.baseUrl,
    required this.region,
    this.note = '',
  });

  final String id;
  final String name;
  final ProviderProtocol protocol;
  final String baseUrl;
  final ProviderRegion region;
  final String note;
}

/// 内置供应商模板列表(M1 里程碑接入设置页)。
const List<ProviderTemplate> kProviderTemplates = [
  // ---------- 国际 ----------
  ProviderTemplate(id: 'anthropic', name: 'Anthropic (Claude)', protocol: ProviderProtocol.anthropic, baseUrl: 'https://api.anthropic.com', region: ProviderRegion.international, note: 'Claude 系列原厂协议'),
  ProviderTemplate(id: 'openai', name: 'OpenAI', protocol: ProviderProtocol.openaiCompatible, baseUrl: 'https://api.openai.com/v1', region: ProviderRegion.international),
  ProviderTemplate(id: 'google', name: 'Google Gemini', protocol: ProviderProtocol.gemini, baseUrl: 'https://generativelanguage.googleapis.com', region: ProviderRegion.international),
  ProviderTemplate(id: 'xai', name: 'xAI (Grok)', protocol: ProviderProtocol.openaiCompatible, baseUrl: 'https://api.x.ai/v1', region: ProviderRegion.international),
  ProviderTemplate(id: 'mistral', name: 'Mistral AI', protocol: ProviderProtocol.openaiCompatible, baseUrl: 'https://api.mistral.ai/v1', region: ProviderRegion.international),
  ProviderTemplate(id: 'groq', name: 'Groq', protocol: ProviderProtocol.openaiCompatible, baseUrl: 'https://api.groq.com/openai/v1', region: ProviderRegion.international),
  ProviderTemplate(id: 'openrouter', name: 'OpenRouter', protocol: ProviderProtocol.openaiCompatible, baseUrl: 'https://openrouter.ai/api/v1', region: ProviderRegion.international, note: '聚合多家模型'),
  ProviderTemplate(id: 'azure', name: 'Azure OpenAI', protocol: ProviderProtocol.openaiCompatible, baseUrl: 'https://{resource}.openai.azure.com', region: ProviderRegion.international, note: '需要部署名/资源名'),
  ProviderTemplate(id: 'bedrock', name: 'AWS Bedrock', protocol: ProviderProtocol.anthropic, baseUrl: 'https://bedrock-runtime.{region}.amazonaws.com', region: ProviderRegion.international, note: 'SigV4 签名,M 期评估'),
  ProviderTemplate(id: 'together', name: 'Together AI', protocol: ProviderProtocol.openaiCompatible, baseUrl: 'https://api.together.xyz/v1', region: ProviderRegion.international),
  ProviderTemplate(id: 'fireworks', name: 'Fireworks AI', protocol: ProviderProtocol.openaiCompatible, baseUrl: 'https://api.fireworks.ai/inference/v1', region: ProviderRegion.international),
  ProviderTemplate(id: 'cerebras', name: 'Cerebras', protocol: ProviderProtocol.openaiCompatible, baseUrl: 'https://api.cerebras.ai/v1', region: ProviderRegion.international),
  ProviderTemplate(id: 'perplexity', name: 'Perplexity', protocol: ProviderProtocol.openaiCompatible, baseUrl: 'https://api.perplexity.ai', region: ProviderRegion.international),
  ProviderTemplate(id: 'ollama', name: 'Ollama (本机/局域网)', protocol: ProviderProtocol.openaiCompatible, baseUrl: 'http://127.0.0.1:11434/v1', region: ProviderRegion.international, note: '本地模型'),
  ProviderTemplate(id: 'lmstudio', name: 'LM Studio (本机/局域网)', protocol: ProviderProtocol.openaiCompatible, baseUrl: 'http://127.0.0.1:1234/v1', region: ProviderRegion.international, note: '本地模型'),
  // ---------- 国内 ----------
  ProviderTemplate(id: 'deepseek', name: 'DeepSeek 深度求索', protocol: ProviderProtocol.openaiCompatible, baseUrl: 'https://api.deepseek.com/v1', region: ProviderRegion.domestic, note: '同时兼容 Anthropic 协议端点'),
  ProviderTemplate(id: 'qwen', name: '通义千问 (DashScope)', protocol: ProviderProtocol.openaiCompatible, baseUrl: 'https://dashscope.aliyuncs.com/compatible-mode/v1', region: ProviderRegion.domestic),
  ProviderTemplate(id: 'zhipu', name: '智谱 GLM', protocol: ProviderProtocol.openaiCompatible, baseUrl: 'https://open.bigmodel.cn/api/paas/v4', region: ProviderRegion.domestic),
  ProviderTemplate(id: 'kimi', name: 'Kimi (月之暗面)', protocol: ProviderProtocol.openaiCompatible, baseUrl: 'https://api.moonshot.cn/v1', region: ProviderRegion.domestic),
  ProviderTemplate(id: 'doubao', name: '豆包 (火山方舟)', protocol: ProviderProtocol.openaiCompatible, baseUrl: 'https://ark.cn-beijing.volces.com/api/v3', region: ProviderRegion.domestic, note: '需接入点 ID'),
  ProviderTemplate(id: 'minimax', name: 'MiniMax', protocol: ProviderProtocol.openaiCompatible, baseUrl: 'https://api.minimax.chat/v1', region: ProviderRegion.domestic),
  ProviderTemplate(id: 'qianfan', name: '百度千帆', protocol: ProviderProtocol.openaiCompatible, baseUrl: 'https://qianfan.baidubce.com/v2', region: ProviderRegion.domestic),
  ProviderTemplate(id: 'hunyuan', name: '腾讯混元', protocol: ProviderProtocol.openaiCompatible, baseUrl: 'https://api.hunyuan.cloud.tencent.com/v1', region: ProviderRegion.domestic),
  ProviderTemplate(id: 'siliconflow', name: '硅基流动 SiliconFlow', protocol: ProviderProtocol.openaiCompatible, baseUrl: 'https://api.siliconflow.cn/v1', region: ProviderRegion.domestic),
  ProviderTemplate(id: 'stepfun', name: '阶跃星辰', protocol: ProviderProtocol.openaiCompatible, baseUrl: 'https://api.stepfun.com/v1', region: ProviderRegion.domestic),
  ProviderTemplate(id: 'spark', name: '讯飞星火', protocol: ProviderProtocol.openaiCompatible, baseUrl: 'https://spark-api-open.xf-yun.com/v1', region: ProviderRegion.domestic),
  ProviderTemplate(id: 'yi', name: '零一万物', protocol: ProviderProtocol.openaiCompatible, baseUrl: 'https://api.lingyiwanwu.com/v1', region: ProviderRegion.domestic),
  ProviderTemplate(id: 'custom', name: '自定义 OpenAI 兼容端点', protocol: ProviderProtocol.openaiCompatible, baseUrl: '', region: ProviderRegion.international, note: '手动填写 BaseURL'),
];
