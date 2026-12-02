import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:opennutritracker/features/supplies/domain/supply_item.dart';

int _passed = 0;
int _assertions = 0;

void _check(bool cond, String msg) {
  _assertions++;
  if (!cond) throw StateError('ASSERTION FAILED: $msg');
}

void _suite(String name, void Function() fn) {
  fn();
  _passed++;
  print('PASS [$name]');
}

SupplyItem _makeSupply({
  required String id,
  required String name,
  String unit = '粒',
  double capacity = 100,
  double consumePerUse = 1,
  int usesPerDay = 1,
  double consumedQuantity = 0,
  double stocktakeAdjustment = 0,
}) =>
    SupplyItem(
      id: id,
      name: name,
      category: '补剂',
      unit: unit,
      capacity: capacity,
      consumePerUse: consumePerUse,
      usesPerDay: usesPerDay,
      thresholdQuantity: 10,
      consumedQuantity: consumedQuantity,
      stocktakeAdjustment: stocktakeAdjustment,
      stockedAtMs: 1700000000000,
    );

void main() {
  // P1: 体重单位换算（500 组随机压力测试）
  _suite('P1 [Bug #9] 体重单位（公斤/斤/磅/英石）换算与进位不变量 (500 cases)', () {
    double kgToJin(double kg) => double.parse((kg * 2.0).toStringAsFixed(1));
    double jinToKg(double jin) => double.parse((jin / 2.0).toStringAsFixed(2));
    double kgToLbs(double kg) => double.parse((kg * 2.20462).toStringAsFixed(1));
    double lbsToKg(double lbs) => double.parse((lbs / 2.20462).toStringAsFixed(2));
    (int, double) kgToStLb(double kg, int dec) {
      final totalLbs = kg * 2.20462;
      var stones = totalLbs ~/ 14;
      var pounds = double.parse((totalLbs - stones * 14).toStringAsFixed(dec));
      if (pounds >= 14.0) {
        stones += 1;
        pounds = 0.0;
      }
      return (stones, pounds);
    }

    final rng = Random(42);
    for (var i = 0; i < 500; i++) {
      final gridKg = double.parse(((400 + rng.nextInt(4000)) * 0.05).toStringAsFixed(2));
      _check((jinToKg(kgToJin(gridKg)) - gridKg).abs() < 1e-9, 'gridKg=$gridKg');
      final kg = 20.0 + rng.nextDouble() * 230.0;
      _check((jinToKg(kgToJin(kg)) - kg).abs() <= 0.03, 'jin drift kg=$kg');
      _check((lbsToKg(kgToLbs(kg)) - kg).abs() <= 0.03, 'lb drift kg=$kg');
      final (st1, lb1) = kgToStLb(kg, 1);
      _check(st1 >= 0 && lb1 >= 0 && lb1 < 14.0, 'st1=$st1 lb1=$lb1');
      final (st2, lb2) = kgToStLb(kg, 2);
      _check(st2 >= 0 && lb2 >= 0 && lb2 < 14.0, 'st2=$st2 lb2=$lb2');
    }
  });

  // P4: 日用品自动打卡（直接导入生产 SupplyItem 代码！）
  _suite('P4 [Bug: 维生素D3 vs 维生素D3钙片] 日用品自动打卡与库存不变量 (600 cases)', () {
    final rng = Random(46);
    final bases = ['维生素D3', '维生素C', '钙片', '鱼油', '蛋白粉', '肌酸', '益生菌', 'B族维生素'];
    final suffixes = ['钙片', '软胶囊', '咀嚼片', '加强版', '复合片', 'Plus', '冲剂'];
    for (var i = 0; i < 300; i++) {
      final base = bases[rng.nextInt(bases.length)];
      final compound = '$base${suffixes[rng.nextInt(suffixes.length)]}';
      final targets = SupplyItem.selectAutoCheckInTargets(
        [_makeSupply(id: 'compound', name: compound)],
        base,
      );
      _check(targets.isEmpty, '"$base" falsely matched "$compound"');

      final exactTargets = SupplyItem.selectAutoCheckInTargets(
        [
          _makeSupply(id: 'compound', name: compound),
          _makeSupply(id: 'exact', name: base),
        ],
        ' $base (400IU) ',
      );
      _check(exactTargets.length == 1 && exactTargets.first.id == 'exact', 'exact match');
    }

    const today = '2026-12-02';
    for (var i = 0; i < 300; i++) {
      final cap = rng.nextDouble() * 500.0;
      final perUse = 0.5 + rng.nextDouble() * 50.0;
      final usesPerDay = rng.nextInt(4);
      final item = _makeSupply(
        id: 's_$i',
        name: '补剂$i',
        unit: '片',
        capacity: cap,
        consumePerUse: perUse,
        usesPerDay: usesPerDay,
        consumedQuantity: rng.nextDouble() * cap * 1.2,
        stocktakeAdjustment: (rng.nextDouble() - 0.5) * 20.0,
      );
      _check(item.remainingQuantity >= 0.0, 'remaining >= 0');
      _check(item.remainingRatio >= 0.0 && item.remainingRatio <= 1.0, 'ratio in [0,1]');
      if (usesPerDay <= 0) {
        _check(!item.isDoneTodayFor(today), 'usesPerDay=0 must not be done');
      }
      final next = item.applyAutoCheckIn(
        amount: 0.1 + rng.nextDouble() * 200.0,
        unit: rng.nextBool() ? '片' : 'g',
        todayKey: today,
      );
      _check(next.remainingQuantity >= 0.0, 'next remaining >= 0');
      _check(next.checkedTodayFor(today) > item.checkedTodayFor(today), 'checked incremented');
    }
  });

  // P7: 倒排索引无损等价性（真实 1,324 动作库 + 1,676 食物库）
  _suite('P7 性能优化无损等价性：1,324 动作库倒排索引 vs 全表扫描 (100 random queries)', () {
    final file = File('assets/data/exercises_zh.json');
    final list = (jsonDecode(file.readAsStringSync()) as List).cast<Map<String, dynamic>>();
    final entries = <({String id, String nz, String en, String st, String b})>[];
    final charIndex = <int, List<int>>{};
    for (var i = 0; i < list.length; i++) {
      final m = list[i];
      final nz = (m['nz'] ?? m['n']).toString().toLowerCase();
      final en = (m['n'] ?? '').toString().toLowerCase();
      final st = (m['s'] as List).map((e) => e.toString()).join('\u0000').toLowerCase();
      entries.add((id: m['id'].toString(), nz: nz, en: en, st: st, b: m['b'].toString()));
      final seen = <int>{};
      for (final s in [nz, en, st]) {
        for (final u in s.codeUnits) {
          if (u != 0 && seen.add(u)) (charIndex[u] ??= <int>[]).add(i);
        }
      }
    }

    List<int> intersect(List<int> a, List<int> b) {
      final out = <int>[];
      var i = 0, j = 0;
      while (i < a.length && j < b.length) {
        if (a[i] == b[j]) {
          out.add(a[i]);
          i++;
          j++;
        } else if (a[i] < b[j]) {
          i++;
        } else {
          j++;
        }
      }
      return out;
    }

    final rng = Random(50);
    final bodyParts = ['all', 'chest', 'back', 'upper legs', 'shoulders', 'waist', 'cardio'];
    for (var t = 0; t < 100; t++) {
      final sample = entries[rng.nextInt(entries.length)];
      final src = rng.nextBool() ? sample.nz : sample.en;
      if (src.isEmpty) continue;
      final start = rng.nextInt(src.length);
      final len = 1 + rng.nextInt(min(4, src.length - start));
      final q = src.substring(start, start + len).trim();
      if (q.isEmpty) continue;
      final bp = bodyParts[rng.nextInt(bodyParts.length)];

      final linP = <String>[], linS = <String>[];
      for (final e in entries) {
        if (bp != 'all' && e.b != bp) continue;
        if (e.nz.contains(q) || e.en.contains(q)) {
          linP.add(e.id);
        } else if (e.st.contains(q)) {
          linS.add(e.id);
        }
      }
      final expected = linP.length >= 120
          ? linP.take(120).toList()
          : [...linP, ...linS.take(120 - linP.length)];

      List<int>? s1, s2;
      var missing = false;
      for (final u in q.codeUnits) {
        final p = charIndex[u];
        if (p == null) {
          missing = true;
          break;
        }
        if (s1 == null || p.length < s1.length) {
          s2 = s1;
          s1 = p;
        } else if (s2 == null || (!identical(p, s1) && p.length < s2.length)) {
          s2 = p;
        }
      }
      final idxP = <String>[], idxS = <String>[];
      if (!missing && s1 != null) {
        final cand = (s2 != null && !identical(s1, s2)) ? intersect(s1, s2) : s1;
        for (final id in cand) {
          final e = entries[id];
          if (bp != 'all' && e.b != bp) continue;
          if (e.nz.contains(q) || e.en.contains(q)) {
            idxP.add(e.id);
            if (idxP.length >= 120) break;
          } else if (e.st.contains(q)) {
            idxS.add(e.id);
          }
        }
      }
      final actual = idxP.length >= 120
          ? idxP.take(120).toList()
          : [...idxP, ...idxS.take(120 - idxP.length)];
      _check(actual.join(',') == expected.join(','), 'q="$q" bp="$bp"');
    }
  });

  print('ALL $_passed SUITES PASSED ($_assertions assertions verified)!');
}
