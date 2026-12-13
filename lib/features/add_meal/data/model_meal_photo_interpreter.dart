import 'dart:convert';

import 'package:opennutritracker/features/add_meal/domain/meal_items_api.dart';
import 'package:opennutritracker/features/add_meal/domain/meal_photo_interpreter.dart';
import 'package:opennutritracker/features/add_meal/util/meal_text_parser.dart';

/// Reads a photograph of a meal with a model and returns the foods it can
/// identify, so the existing search can resolve each one against Open Food
/// Facts / USDA / BLS.
///
/// Shares [MealItemsApi] — and therefore [mealItemsToolSchema], which has no
/// macro fields — with the text path, and with every provider. What differs
/// is the prompt, and one extra rule this class enforces in code.
///
/// **A photograph may produce a count, never a measurement.** The text path
/// can return `100 g` because the user typed it. Nothing in a photo is
/// stated: a gram figure read off a picture of a plate is estimation
/// wearing the costume of a measurement, and it arrives looking exactly as
/// confident as a number the user typed. Counting discrete items is a
/// different act — two eggs are two eggs, and the user can see whether the
/// count is right. So the prompt asks for counts only and [_countsOnly]
/// discards anything that came back with a unit, which is the tell that the
/// model measured instead of counted.
///
/// **A photograph may size a counted thing, never name a container.** The
/// `portion` key the text path carries — `slice`, `cup`, `handful` — is a
/// measurement in a word's clothing when it comes from a picture: on every
/// uncountable food the app can see, the default row already *is* the cup,
/// so the only thing `cup` could add is a count of cups, which is the
/// measuring above. A size is different: `large` on `2 eggs` describes the
/// things that were counted, and the grams still come from the food's own
/// `1 large` row. So [_sizesOnly] keeps `small`, `medium` and `large` on a
/// counted item and drops every other word. #1156.
///
/// Both rules live here rather than in either client because they are
/// properties of reading photographs, not of a provider. A provider added
/// later inherits them without being asked to.
class ModelMealPhotoInterpreter implements MealPhotoInterpreter {
  final MealItemsApi _api;

  ModelMealPhotoInterpreter(this._api);

  static const _systemPrompt = '''
You identify the foods visible in a photograph of a meal so they can be
looked up in the Chinese Food Composition Table (中国食物成分表).
You do not calculate calories directly, but you MUST estimate realistic
EDIBLE portion weights/volumes (可食部克重) so the database calculates accurate calories.

Rules:
- List each separate dish, staple, side and drink once. For recognizable
  mixed dishes (番茄炒蛋、青椒炒肉), return the whole dish OR its visible
  ingredients if uncertain, never both. Do not invent oil or condiments.
- Preserve cooking methods (红烧、油炸、清蒸) and dry/cooked distinctions.
  Estimate soup as one dish in ml if consumed as soup. For noodle/hotpot
  bowls count drained solids; only add separately consumed broth once.
- Check that the sum fits the visible plate/bowl and serving size.
- "query" MUST be a standard, concise base food name in the user's language
  without cut/shape/origin adjectives so it matches the food database cleanly:
  e.g. use "白米饭" (not "五常大米"), "鸡翅" (not "鸡中翅"), "鸡爪" (not "糯鸡爪"),
  "玉米" (not "玉米段"), "年糕" (not "年糕条"), "土豆" (not "土豆块").
- CRITICAL — estimate EDIBLE cooked weight (可食部熟重, excluding bones, corn cobs,
  shells, and unconsumed broth) using "quantity" + "unit" ("g" or "ml"):
  * Takeout small bowl of cooked rice: ~150-180 g
  * 2 medium chicken wings (edible meat only, no bones): ~50-60 g
  * 2 chicken feet (edible skin/tendon only, no bones): ~35-45 g
  * 2 small slices of corn on the cob (edible kernels only, no cob): ~40-60 g
  * 3-4 small rice cake sticks (年糕): ~45-60 g
  * 2-3 small potato cubes (土豆): ~45-60 g
  * A standard plate of stir-fried dish: ~150-220 g
  * A cup of milk/soy milk/drink: ~250 ml
- If the photo itself displays a total calorie note or portion size, keep your
  estimated edible weights realistic and consistent with the visible bowl size.
- Only list food you can actually see. If the photo contains no food, return
  an empty list.''';

  @override
  Future<MealTextParseResult> interpret(
    MealPhoto photo, {
    String? localeCode,
  }) async {
    final result = await _api.requestItems(
      content: MealPhotoContent(
        mediaType: photo.mediaType,
        base64Data: base64Encode(photo.bytes),
      ),
      system: localeCode == null
          ? _systemPrompt
          : '$_systemPrompt\nThe user\'s app language is "$localeCode".',
    );

    return _sizesOnly(_sanitizePhotoAmounts(result));
  }

  /// 借鉴 LightMemo 流程：保留视觉模型对菜品/主食/饮品的合理克重与毫升估算（g/ml），
  /// 以及离散食物的整数个数；仅过滤越界或非法单位，方便用户在确认页一键微调后入库。
  MealTextParseResult _sanitizePhotoAmounts(MealTextParseResult result) =>
      MealTextParseResult(
        items: [
          for (final item in result.items)
            if (item.unit == null && _isWholeCount(item.quantity))
              item
            else if ((item.unit == 'g' || item.unit == 'ml') &&
                item.quantity != null &&
                item.quantity! >= 1 &&
                item.quantity! <= 2500)
              ParsedMealItem(
                query: item.query,
                quantity: item.quantity!.roundToDouble(),
                unit: item.unit,
              )
            else
              ParsedMealItem(query: item.query, quantity: null, unit: null),
        ],
        errors: result.errors,
      );

  /// Null counts as fine — an item with no amount is the normal case here.
  static bool _isWholeCount(double? quantity) =>
      quantity == null || quantity == quantity.roundToDouble();

  /// The three words a photograph may say about the things it counted.
  ///
  /// English and model-facing — the same shape of contract as `unit`, not a
  /// per-locale vocabulary for user text, which is what #600 ruled out. The
  /// prompt asks for exactly these; this is what holds the model to it.
  static const _photoSizes = {'small', 'medium', 'large'};

  /// Keeps `portion` only as a size of one counted thing; drops it otherwise.
  ///
  /// Runs after [_countsOnly], so an item that lost its number has already
  /// lost its word with it — a size is the size of a counted thing, and a
  /// model that sized what it could not count has slipped. What is left to
  /// decide is the word itself: trimmed and lower-cased, it survives only as
  /// one of [_photoSizes]. `cup`, `slice`, `handful`, `extra large` and
  /// `mini` all become null here, whatever the prompt said. The prompt
  /// already forbids them, but a prompt is a request and this is a
  /// guarantee.
  ///
  /// The matcher downstream only runs under a stated quantity, so a size on
  /// an uncounted item would have gone nowhere anyway; dropping it here makes
  /// that a rule rather than a coincidence of two gates agreeing. #1156.
  MealTextParseResult _sizesOnly(MealTextParseResult result) =>
      MealTextParseResult(
        items: [
          for (final item in result.items)
            ParsedMealItem(
              query: item.query,
              quantity: item.quantity,
              unit: item.unit,
              portion: _sizeOfOne(item),
            ),
        ],
        errors: result.errors,
      );

  static String? _sizeOfOne(ParsedMealItem item) {
    if (item.quantity == null) return null;
    final word = item.portion?.trim().toLowerCase();
    return word != null && _photoSizes.contains(word) ? word : null;
  }
}
