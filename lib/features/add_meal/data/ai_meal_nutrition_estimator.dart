import 'dart:async';
import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:opennutritracker/core/utils/ai_credential_storage.dart';
import 'package:opennutritracker/core/utils/ai_model_catalogue.dart';
import 'package:opennutritracker/core/utils/plaintext_destination_guard.dart';
import 'package:opennutritracker/features/add_meal/domain/entity/meal_entity.dart';
import 'package:opennutritracker/features/add_meal/domain/entity/meal_nutriments_entity.dart';

class AiNutritionEstimate {
  final MealEntity meal;
  final double servingGrams;
  final String note;
  const AiNutritionEstimate(this.meal, this.servingGrams, this.note);
}

class AiNutritionEstimateException implements Exception {
  final String message;
  const AiNutritionEstimateException(this.message);
  @override
  String toString() => message;
}

/// Called only after an explicit user action. Never persists a food record.
class AiMealNutritionEstimator {
  final AiCredentialStorage storage;
  final http.Client client;
  AiMealNutritionEstimator(this.storage, this.client);

  static const prompt = '''根据菜名和明确描述的份量估算营养，不能作为精确测量。
仅输出 JSON，字段 name、servingGrams（本次整份可食部克重）、kcal100、protein100、carbs100、fat100、sodiumMg100（未知为 null）、note（简短中文估算依据与不确定性）。所有营养数值按每100克。保留用户提供的品牌、少糖、冰量、烹饪方式，不把饮品杯容量直接当成可食部重量。无法合理估算时返回 null。不要输出 Markdown。''';

  Future<AiNutritionEstimate> estimate(String description) async {
    if (description.trim().isEmpty) {
      throw const AiNutritionEstimateException('请先描述食物和份量');
    }
    final selection = await storage.readSelection();
    if (selection == null || !await storage.isEnabled()) {
      throw const AiNutritionEstimateException('请先在设置 → AI 助手配置并启用 AI');
    }
    final model = AiModelCatalogue.resolve(
      selection.provider,
      selection.modelId,
    );
    final modelId = model?.id ?? selection.modelId;
    if (modelId == null ||
        (selection.provider != AiProvider.ownServer &&
            (selection.apiKey?.trim().isEmpty ?? true))) {
      throw const AiNutritionEstimateException('请在设置 → AI 助手检查模型和密钥');
    }
    final anthropic = selection.provider == AiProvider.anthropic;
    final endpoint = switch (selection.provider) {
      AiProvider.anthropic => 'https://api.anthropic.com/v1/messages',
      AiProvider.openai => 'https://api.openai.com/v1/chat/completions',
      AiProvider.deepseek => 'https://api.deepseek.com/v1/chat/completions',
      AiProvider.openrouter => 'https://openrouter.ai/api/v1/chat/completions',
      AiProvider.ownServer => selection.endpoint ?? '',
    };
    try {
      final response = await GuardedPlaintextClient(client)
          .post(
            Uri.parse(endpoint),
            headers: {
              'Content-Type': 'application/json',
              if (anthropic) 'anthropic-version': '2023-06-01',
              if (selection.apiKey?.isNotEmpty == true)
                anthropic ? 'x-api-key' : 'Authorization': anthropic
                    ? selection.apiKey!
                    : 'Bearer ${selection.apiKey}',
            },
            body: jsonEncode({
              'model': modelId,
              'max_tokens': 1000,
              if (anthropic) 'system': prompt,
              if (selection.provider == AiProvider.openrouter &&
                  model?.providers != null)
                'provider': {
                  'only': model!.providers,
                  'allow_fallbacks': false,
                },
              'messages': [
                if (!anthropic) {'role': 'system', 'content': prompt},
                {'role': 'user', 'content': description.trim()},
              ],
            }),
          )
          .timeout(const Duration(seconds: 45));
      if (response.statusCode != 200) {
        throw AiNutritionEstimateException(switch (response.statusCode) {
          401 || 403 => 'AI 认证失败，请检查设置',
          429 => '请求较多，请稍后重试',
          _ => 'AI 估算服务暂时不可用，请稍后重试',
        });
      }
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      final String content = anthropic
          ? (decoded['content'] as List)
                .where((e) => e['type'] == 'text')
                .map((e) => e['text'])
                .join()
          : decoded['choices'][0]['message']['content'] as String;
      return parse(content);
    } on AiNutritionEstimateException {
      rethrow;
    } on TimeoutException {
      throw const AiNutritionEstimateException('AI 估算超时，请重试');
    } on InsecureDestinationException {
      throw const AiNutritionEstimateException('服务地址不安全，请检查 AI 设置');
    } catch (_) {
      throw const AiNutritionEstimateException('AI 响应或网络异常，请重试或手动录入');
    }
  }

  static AiNutritionEstimate parse(String raw) {
    try {
      final map = jsonDecode(raw.trim()) as Map<String, dynamic>;
      double number(String key, double max, {bool positive = false}) {
        final value = map[key];
        if (value is! num ||
            !value.isFinite ||
            value < 0 ||
            value > max ||
            (positive && value == 0)) {
          throw const FormatException();
        }
        return value.toDouble();
      }

      final name = map['name'];
      final note = map['note'];
      if (name is! String ||
          name.trim().isEmpty ||
          name.length > 120 ||
          note is! String ||
          note.trim().isEmpty ||
          note.length > 500) {
        throw const FormatException();
      }
      final grams = number('servingGrams', 10000, positive: true);
      final protein = number('protein100', 100);
      final carbs = number('carbs100', 100);
      final fat = number('fat100', 100);
      if (protein + carbs + fat > 105) throw const FormatException();
      final meal = MealEntity(
        code: null,
        name: name.trim(),
        brands: 'AI 估算 · ${note.trim()}',
        url: null,
        mealQuantity: null,
        mealUnit: 'g',
        servingQuantity: grams,
        servingUnit: 'g',
        servingSize: '1份',
        source: MealSourceEntity.unknown,
        nutriments: MealNutrimentsEntity(
          energyKcal100: number('kcal100', 1000),
          proteins100: protein,
          carbohydrates100: carbs,
          fat100: fat,
          sodium100: map['sodiumMg100'] == null
              ? null
              : number('sodiumMg100', 40000),
          sugars100: null,
          saturatedFat100: null,
          fiber100: null,
        ),
      );
      return AiNutritionEstimate(meal, grams, note.trim());
    } catch (_) {
      throw const AiNutritionEstimateException('估算数据不完整或超出合理范围，请补充份量后重试');
    }
  }
}
