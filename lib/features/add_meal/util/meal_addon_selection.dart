import 'package:opennutritracker/features/food_library/data/food_addon_option.dart';

({FoodAddonOption? addon, double multiplier}) selectMealAddon(
  String text,
  List<FoodAddonOption> addons,
) {
  if (addons.isEmpty || RegExp('不加料|不要料包|无调料').hasMatch(text)) {
    return (addon: null, multiplier: 0);
  }
  var selected = addons.first;
  for (final addon in addons) {
    final keywords = addon.name.replaceAll(RegExp('味|调料包|料包|口味'), '').trim();
    if (keywords.isNotEmpty && text.contains(keywords)) {
      selected = addon;
      break;
    }
  }
  final multiplier = RegExp('半包|0[.]5包').hasMatch(text)
      ? 0.5
      : RegExp('双倍料|两包料|二包料|2包').hasMatch(text)
      ? 2.0
      : 1.0;
  return (addon: selected, multiplier: multiplier);
}
