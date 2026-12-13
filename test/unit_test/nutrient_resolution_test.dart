import 'package:flutter_test/flutter_test.dart';
import 'package:opennutritracker/core/utils/calc/dri_reference.dart';
import 'package:opennutritracker/features/food_library/data/nutrient_resolution.dart';

void main() {
  test('China defaults, explicit IOM fallback and override stay separate', () {
    final china = getChinaAdultDefaultReference('calcium');
    expect(china, isNotNull);
    expect(resolveFoodReference('calcium'), china);
    expect(resolveFoodReference('calcium', standard: DriStandard.iom), isNull);
    expect(resolveFoodReference('calcium', overrideAmount: 123), 123);
    expect(resolveFoodReference('unknown'), isNull);
  });
}
