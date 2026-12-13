import 'package:opennutritracker/core/domain/entity/intake_type_entity.dart';

const chinesePortions = {
  'bowl': ['碗'],
  'cup': ['杯'],
  'slice': ['片'],
  'piece': ['个', '块', '根', '条'],
  'bottle': ['瓶'],
  'bag': ['袋', '包', 'pack'],
  'box': ['盒', 'carton'],
  'tablespoon': ['汤匙', '勺', 'tbsp'],
  'teaspoon': ['茶匙', 'tsp'],
};

String normalizeChineseAmounts(String text) {
  const digits = {
    '一': 1,
    '二': 2,
    '两': 2,
    '三': 3,
    '四': 4,
    '五': 5,
    '六': 6,
    '七': 7,
    '八': 8,
    '九': 9,
  };
  return text
      .replaceAllMapped(
        RegExp(
          r'([一二两三四五六七八九十]+|半)(?=斤|两|千克|克|毫升|升|碗|杯|片|个|块|根|条|瓶|袋|包|盒|勺|汤匙|茶匙)',
        ),
        (m) {
          final word = m[0]!;
          if (word == '半') return '0.5';
          if (word.contains('十')) {
            final p = word.split('十');
            return '${(p.first.isEmpty ? 1 : digits[p.first] ?? 1) * 10 + (p.last.isEmpty ? 0 : digits[p.last] ?? 0)}';
          }
          return '${digits[word] ?? 1}';
        },
      )
      .replaceAllMapped(
        RegExp(r'(\d+(?:\.\d+)?)(碗|杯|包|袋|盒|瓶)半'),
        (m) => '${double.parse(m[1]!) + 0.5}${m[2]}',
      );
}

({IntakeTypeEntity? type, String text}) extractMealTypeHint(String input) {
  final match = RegExp(
    '早餐|早饭|早上|午餐|午饭|中午|晚餐|晚饭|晚上|加餐|下午茶|夜宵|零食',
  ).firstMatch(input);
  if (match == null) return (type: null, text: input);
  final word = match[0]!;
  final type = word.contains('早')
      ? IntakeTypeEntity.breakfast
      : RegExp('午餐|午饭|中午').hasMatch(word)
      ? IntakeTypeEntity.lunch
      : word.contains('晚')
      ? IntakeTypeEntity.dinner
      : IntakeTypeEntity.snack;
  return (
    type: type,
    text: input.replaceFirst(RegExp('$word(?:吃了|吃|是|：|:)?'), '').trim(),
  );
}
