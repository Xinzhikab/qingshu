import 'dart:convert';
import 'dart:io';

import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:http/http.dart' as http;
import 'package:opennutritracker/core/utils/ai_credential_storage.dart';
import 'package:opennutritracker/core/utils/ai_model_catalogue.dart';
import 'package:opennutritracker/core/utils/id_generator.dart';
import 'package:opennutritracker/core/utils/locator.dart';
import 'package:opennutritracker/features/add_meal/data/data_sources/cn_food_data_source.dart';

class NutritionLabelAiException implements Exception {
  final String message;
  const NutritionLabelAiException(this.message);
  @override
  String toString() => message;
}

/// 拍食品/补给品包装营养成分表 -> 调用用户已配置的 AI 模型（DeepSeek / OpenAI / Anthropic / 自建等）
/// 自动识别并结构化输出 [FoodLibraryItem]，直接回填至「添加到食物库」微调保存。
class NutritionLabelAiService {
  static const _systemPrompt = '''
你是专业的中文食品与运动补给品营养成分表识别助手。
用户会发送一张食品或运动补剂包装（营养成分表 / 配料表 / 正面包装）的照片。
请精准提取所有可见营养信息，并严格只输出一段合法的 JSON（不要输出任何额外说明文字或 markdown 之外的内容）：
{
  "name": "商品名称（尽量准确，若包装未拍全则填可见品名）",
  "brand": "品牌名，若无则 null",
  "category": "从以下8项中选最合适的一项：补给品、快餐菜肴、主食谷薯、肉蛋奶、蔬菜水果、饮品零食、调味酱料、自定义",
  "base_unit": "g 或 ml",
  "kcal_100": 0,
  "protein_100": 0,
  "carbs_100": 0,
  "fat_100": 0,
  "fiber_100": null,
  "sugars_100": null,
  "saturated_fat_100": null,
  "sodium_mg_100": null,
  "serving_label": "如 1勺 / 1袋 / 1瓶 / 1粒 / 1片 / 1份（补给品必填，必须与 micronutrients 对应同一份量基准）",
  "serving_grams": "每份对应克数或毫升数，如 30、1.4、10，必须为数字",
  "timing_tag": "若是补给品，可选 练前/练中/练后/随餐/睡前，否则 null",
  "micronutrients": {"成分名": "严格对应上述 1 个 serving_label 的含量与单位，格式为 '数字 单位'，如 '2000 IU'、'300 mg'"}
}
重要换算与联动规则：
1. 中国包装营养成分表常见能量单位为千焦(kJ)，必须除以 4.184 换算为千卡填入 kcal_100（保留1位小数）。
2. 若包装表只按“每份(如每30g/每瓶350ml/每2粒)”标注，请先换算为每100g或每100ml填入 *_100 字段，同时在 serving_label 和 serving_grams 填入该份量规格（如 "2粒", 2.8 或 "1勺", 30）。
3. 若是蛋白粉、维生素、鱼油、电解质、能量胶等，category 选"补给品"，并且 micronutrients 里每一项的剂量必须与 serving_label / serving_grams 完全对齐（同一份量基准），数值与单位用空格隔开便于按份数自动缩放。
''';

  static Future<FoodLibraryItem> analyzePhoto(File photoFile) async {
    final storage = locator<AiCredentialStorage>();
    final selection = await storage.readSelection();
    if (selection == null) {
      throw const NutritionLabelAiException(
        '尚未配置 AI 引擎，请先前往「我的 → AI 识餐引擎」填入 API Key',
      );
    }
    if (selection.provider != AiProvider.ownServer &&
        (selection.apiKey == null || selection.apiKey!.trim().isEmpty)) {
      throw const NutritionLabelAiException(
        '当前 AI 引擎未填写 API Key，请前往「我的 → AI 识餐引擎」配置',
      );
    }

    final resolvedModel =
        AiModelCatalogue.resolve(selection.provider, selection.modelId);
    final modelId = resolvedModel?.id ?? selection.modelId;
    if (modelId == null || modelId.isEmpty) {
      throw const NutritionLabelAiException('未找到可用的 AI 模型，请检查 AI 设置');
    }

    // 压缩为清晰适中的 JPEG（1024px 足够看清小号营养表数字，且体积小速度快）
    final compressed = await FlutterImageCompress.compressWithFile(
      photoFile.absolute.path,
      minWidth: 1024,
      minHeight: 1024,
      quality: 82,
      format: CompressFormat.jpeg,
    );
    final bytes = compressed ?? await photoFile.readAsBytes();
    final b64 = base64Encode(bytes);

    final rawContent = selection.provider == AiProvider.anthropic
        ? await _callAnthropic(selection, modelId, b64)
        : await _callOpenAiCompatible(selection, modelId, b64);

    return _parseToFoodItem(rawContent);
  }

  static Future<String> _callOpenAiCompatible(
    AiSelection selection,
    String modelId,
    String base64Jpeg,
  ) async {
    final uri = switch (selection.provider) {
      AiProvider.deepseek =>
        Uri.parse('https://api.deepseek.com/v1/chat/completions'),
      AiProvider.openai =>
        Uri.parse('https://api.openai.com/v1/chat/completions'),
      AiProvider.openrouter =>
        Uri.parse('https://openrouter.ai/api/v1/chat/completions'),
      AiProvider.ownServer => Uri.parse(selection.endpoint ?? ''),
      AiProvider.anthropic => throw StateError('handled separately'),
    };

    final headers = <String, String>{
      'Content-Type': 'application/json',
      if (selection.apiKey != null && selection.apiKey!.trim().isNotEmpty)
        'Authorization': 'Bearer ${selection.apiKey!.trim()}',
    };

    final body = jsonEncode({
      'model': modelId,
      'temperature': 0.1,
      'messages': [
        {'role': 'system', 'content': _systemPrompt},
        {
          'role': 'user',
          'content': [
            {'type': 'text', 'text': '请识别这张包装营养成分表并按要求返回纯 JSON。'},
            {
              'type': 'image_url',
              'image_url': {'url': 'data:image/jpeg;base64,$base64Jpeg'},
            },
          ],
        },
      ],
    });

    final resp = await http
        .post(uri, headers: headers, body: body)
        .timeout(const Duration(seconds: 45));

    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      throw NutritionLabelAiException(
        'AI 识表请求失败（HTTP ${resp.statusCode}），请确认当前模型支持识图且 Key 有效',
      );
    }

    final decoded = jsonDecode(utf8.decode(resp.bodyBytes));
    final content = decoded['choices']?[0]?['message']?['content'];
    if (content is String && content.trim().isNotEmpty) {
      return content;
    }
    throw const NutritionLabelAiException('AI 未返回有效内容，请换一张更清晰的照片重试');
  }

  static Future<String> _callAnthropic(
    AiSelection selection,
    String modelId,
    String base64Jpeg,
  ) async {
    final uri = Uri.parse('https://api.anthropic.com/v1/messages');
    final resp = await http
        .post(
          uri,
          headers: {
            'Content-Type': 'application/json',
            'x-api-key': selection.apiKey!.trim(),
            'anthropic-version': '2023-06-01',
          },
          body: jsonEncode({
            'model': modelId,
            'max_tokens': 1024,
            'system': _systemPrompt,
            'messages': [
              {
                'role': 'user',
                'content': [
                  {
                    'type': 'image',
                    'source': {
                      'type': 'base64',
                      'media_type': 'image/jpeg',
                      'data': base64Jpeg,
                    },
                  },
                  {'type': 'text', 'text': '请识别这张包装营养成分表并按要求返回纯 JSON。'},
                ],
              },
            ],
          }),
        )
        .timeout(const Duration(seconds: 45));

    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      throw NutritionLabelAiException(
        'AI 识表请求失败（HTTP ${resp.statusCode}），请检查 API Key 或网络',
      );
    }

    final decoded = jsonDecode(utf8.decode(resp.bodyBytes));
    final list = decoded['content'];
    if (list is List && list.isNotEmpty) {
      final text = list.first['text'];
      if (text is String && text.trim().isNotEmpty) return text;
    }
    throw const NutritionLabelAiException('AI 未返回有效内容，请重试');
  }

  static FoodLibraryItem _parseToFoodItem(String raw) {
    final cleaned = raw.trim();
    final start = cleaned.indexOf('{');
    final end = cleaned.lastIndexOf('}');
    if (start == -1 || end <= start) {
      throw const NutritionLabelAiException('无法解析 AI 返回的营养数据，请拍得更清晰后重试');
    }
    final map = jsonDecode(cleaned.substring(start, end + 1))
        as Map<String, dynamic>;

    double? optNum(dynamic v) => v is num ? v.toDouble() : double.tryParse('$v');

    final cat = (map['category'] ?? '自定义').toString();
    final unit = (map['base_unit'] ?? 'g').toString().toLowerCase() == 'ml'
        ? 'ml'
        : 'g';

    final servings = <FoodServingOption>[];
    final sg = optNum(map['serving_grams']);
    final sl = map['serving_label']?.toString().trim();
    if (sg != null && sg > 0) {
      servings.add(
        FoodServingOption(
          label: (sl != null && sl.isNotEmpty) ? sl : '1份',
          grams: sg,
        ),
      );
    }

    final micros = <String, String>{};
    if (map['micronutrients'] is Map) {
      (map['micronutrients'] as Map).forEach((k, v) {
        final ks = k?.toString().trim() ?? '';
        final vs = v?.toString().trim() ?? '';
        if (ks.isNotEmpty && vs.isNotEmpty && vs != 'null') {
          micros[ks] = MicroDoseParser.normalize(vs);
        }
      });
    }

    final p = optNum(map['protein_100']) ?? 0.0;
    final c = optNum(map['carbs_100']) ?? 0.0;
    final f = optNum(map['fat_100']) ?? 0.0;
    var kcal = optNum(map['kcal_100']) ?? 0.0;
    if (kcal <= 0 && (p > 0 || c > 0 || f > 0)) {
      kcal = (p * 4 + c * 4 + f * 9).roundToDouble();
    }

    return FoodLibraryItem(
      id: 'user_food_${IdGenerator.getUniqueID()}',
      name: (map['name'] ?? '').toString().trim(),
      category: cat,
      brand: map['brand']?.toString().trim(),
      baseUnit: unit,
      kcal100: double.parse(kcal.toStringAsFixed(1)),
      protein100: double.parse(p.toStringAsFixed(1)),
      carbs100: double.parse(c.toStringAsFixed(1)),
      fat100: double.parse(f.toStringAsFixed(1)),
      fiber100: optNum(map['fiber_100']),
      sugars100: optNum(map['sugars_100']),
      saturatedFat100: optNum(map['saturated_fat_100']),
      sodiumMg100: optNum(map['sodium_mg_100']),
      servings: servings,
      micronutrients: micros,
      microBaseGrams: (sg != null && sg > 0) ? sg : 100.0,
      timingTag: map['timing_tag']?.toString().trim(),
      isUserCustom: true,
      isSupplement: cat == '补给品',
    );
  }
}
