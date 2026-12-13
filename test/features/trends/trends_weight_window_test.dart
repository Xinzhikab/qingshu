import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opennutritracker/core/domain/entity/body_weight_unit_entity.dart';
import 'package:opennutritracker/core/domain/entity/weight_log_entity.dart';
import 'package:opennutritracker/features/profile/presentation/widgets/weight_trend_chart.dart';
import 'package:opennutritracker/generated/l10n.dart';

void main() {
  testWidgets('empty period and one reading render without a trend line', (tester) async {
    final oldClock = WeightTrendChart.clock;
    addTearDown(() => WeightTrendChart.clock = oldClock);
    WeightTrendChart.clock = () => DateTime(2024, 3, 1);
    Widget chart(int day) => MaterialApp(
      localizationsDelegates: const [S.delegate],
      home: Scaffold(
        body: WeightTrendChart(
          entries: [WeightLogEntity(date: DateTime(2024, 2, day), weightKg: 65)],
          bodyWeightUnit: BodyWeightUnit.jin,
          targetWeightKg: null,
          windowDays: 7,
        ),
      ),
    );
    await tester.pumpWidget(chart(23));
    expect(find.byKey(const Key('weightHistoryChartEmptyState')), findsOneWidget);
    await tester.pumpWidget(chart(29));
    await tester.pumpAndSettle();
    final data = tester.widget<LineChart>(find.byType(LineChart)).data;
    final bar = data.lineBarsData.single;
    expect(bar.spots.single.y, 130);
    expect(bar.dotData.show, isTrue);
    expect(data.maxX, greaterThan(data.minX));
    expect(data.maxY, greaterThan(data.minY));
  });
}
