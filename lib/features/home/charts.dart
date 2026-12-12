import 'package:fl_chart/fl_chart.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/money.dart';
import '../../data/stats.dart';
import 'axis_scale.dart';

// Chart marks only; the screen decides what goes in them. fl_chart plots
// doubles, but every label is formatted from the integer paise.

/// The two series colours, checked for colour-blind separation and contrast
/// against both surfaces.
Color incomeColor(BuildContext context) =>
    Theme.of(context).brightness == Brightness.dark
    ? const Color(0xFF3987E5)
    : const Color(0xFF2A78D6);

Color spendingColor(BuildContext context) =>
    Theme.of(context).brightness == Brightness.dark
    ? const Color(0xFFD95926)
    : const Color(0xFFEB6834);

String _shortMonth(String month) =>
    DateFormat('MMM').format(DateTime.parse('$month-01'));

String _longMonth(String month) =>
    DateFormat('MMMM yyyy').format(DateTime.parse('$month-01'));

const _axisWidth = 52.0;
const _axisHeight = 28.0;
const _chartHeight = 200.0;

FlTitlesData _titles(
  BuildContext context,
  List<MonthTotals> months,
  AxisScale scale,
) {
  final theme = Theme.of(context);
  final style = theme.textTheme.labelSmall?.copyWith(
    color: theme.colorScheme.onSurfaceVariant,
  );
  return FlTitlesData(
    topTitles: const AxisTitles(),
    rightTitles: const AxisTitles(),
    leftTitles: AxisTitles(
      sideTitles: SideTitles(
        showTitles: true,
        reservedSize: _axisWidth,
        interval: scale.step.toDouble(),
        getTitlesWidget: (value, meta) => SideTitleWidget(
          meta: meta,
          child: Text(formatPaiseCompact(value.round()), style: style),
        ),
      ),
    ),
    bottomTitles: AxisTitles(
      sideTitles: SideTitles(
        showTitles: true,
        reservedSize: _axisHeight,
        interval: 1,
        getTitlesWidget: (value, meta) {
          final i = value.round();
          // The line chart also asks for the half steps at its two edges.
          if (value != i || i < 0 || i >= months.length) {
            return const SizedBox.shrink();
          }
          return SideTitleWidget(
            meta: meta,
            child: Text(_shortMonth(months[i].month), style: style),
          );
        },
      ),
    ),
  );
}

FlGridData _grid(BuildContext context, AxisScale scale) {
  final colors = Theme.of(context).colorScheme;
  return FlGridData(
    drawVerticalLine: false,
    horizontalInterval: scale.step.toDouble(),
    getDrawingHorizontalLine: (value) => FlLine(
      color: value == 0 ? colors.outline : colors.outlineVariant,
      strokeWidth: 1,
    ),
  );
}

FlDotData _dots(Color color, Color surface) => FlDotData(
  getDotPainter: (_, _, _, _) => FlDotCirclePainter(
    radius: 4,
    color: color,
    strokeWidth: 2,
    strokeColor: surface,
  ),
);

/// Income and spending bars per month, with net savings as a line over them.
class IncomeSpendingChart extends StatelessWidget {
  const IncomeSpendingChart({super.key, required this.months});
  final List<MonthTotals> months;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final income = incomeColor(context);
    final spending = spendingColor(context);
    final net = [for (final m in months) m.incomeMinor - m.spendingMinor];
    final scale = axisScale([
      for (final m in months) ...[m.incomeMinor, m.spendingMinor],
      ...net,
    ]);
    final titles = _titles(context, months, scale);

    BarChartRodData rod(int value, Color color) {
      const r = Radius.circular(4);
      return BarChartRodData(
        toY: value.toDouble(),
        color: color,
        width: 10,
        borderRadius: value < 0
            ? const BorderRadius.vertical(bottom: r)
            : const BorderRadius.vertical(top: r),
      );
    }

    return SizedBox(
      height: _chartHeight,
      // fl_chart has no combined chart, so a line chart with the same axes
      // sits on top. `spaceAround` centres group i where x = i falls below.
      child: Stack(
        children: [
          BarChart(
            BarChartData(
              minY: scale.min.toDouble(),
              maxY: scale.max.toDouble(),
              alignment: BarChartAlignment.spaceAround,
              titlesData: titles,
              gridData: _grid(context, scale),
              borderData: FlBorderData(show: false),
              barGroups: [
                for (final (i, m) in months.indexed)
                  BarChartGroupData(
                    x: i,
                    barsSpace: 2,
                    barRods: [
                      rod(m.incomeMinor, income),
                      rod(m.spendingMinor, spending),
                    ],
                  ),
              ],
              barTouchData: BarTouchData(
                // The whole column is the target, not just the thin bars.
                touchExtraThreshold: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 200,
                ),
                touchTooltipData: BarTouchTooltipData(
                  fitInsideHorizontally: true,
                  fitInsideVertically: true,
                  getTooltipColor: (_) => colors.inverseSurface,
                  getTooltipItem: (group, _, _, _) {
                    final m = months[group.x];
                    return BarTooltipItem(
                      '${_longMonth(m.month)}\n'
                      'Income ${formatPaise(m.incomeMinor)}\n'
                      'Spent ${formatPaise(m.spendingMinor)}\n'
                      'Net ${formatPaise(net[group.x])}',
                      theme.textTheme.bodySmall!.copyWith(
                        color: colors.onInverseSurface,
                      ),
                    );
                  },
                ),
              ),
            ),
          ),
          IgnorePointer(
            child: LineChart(
              LineChartData(
                minX: -0.5,
                maxX: months.length - 0.5,
                minY: scale.min.toDouble(),
                maxY: scale.max.toDouble(),
                // Same reserved space as the bars, but nothing drawn twice.
                titlesData: titles,
                gridData: const FlGridData(show: false),
                borderData: FlBorderData(show: false),
                lineTouchData: const LineTouchData(enabled: false),
                lineBarsData: [
                  LineChartBarData(
                    spots: [
                      for (final (i, v) in net.indexed)
                        FlSpot(i.toDouble(), v.toDouble()),
                    ],
                    color: colors.onSurface,
                    barWidth: 2,
                    dotData: _dots(colors.onSurface, colors.surface),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Total spending per month.
class SpendingTrendChart extends StatelessWidget {
  const SpendingTrendChart({super.key, required this.months});
  final List<MonthTotals> months;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final color = spendingColor(context);
    final scale = axisScale([for (final m in months) m.spendingMinor]);

    return SizedBox(
      height: _chartHeight,
      child: LineChart(
        LineChartData(
          minX: -0.5,
          maxX: months.length - 0.5,
          minY: scale.min.toDouble(),
          maxY: scale.max.toDouble(),
          titlesData: _titles(context, months, scale),
          gridData: _grid(context, scale),
          borderData: FlBorderData(show: false),
          lineBarsData: [
            LineChartBarData(
              spots: [
                for (final (i, m) in months.indexed)
                  FlSpot(i.toDouble(), m.spendingMinor.toDouble()),
              ],
              color: color,
              barWidth: 2,
              dotData: _dots(color, colors.surface),
            ),
          ],
          lineTouchData: LineTouchData(
            touchSpotThreshold: 32,
            touchTooltipData: LineTouchTooltipData(
              fitInsideHorizontally: true,
              fitInsideVertically: true,
              getTooltipColor: (_) => colors.inverseSurface,
              getTooltipItems: (spots) => [
                for (final s in spots)
                  LineTooltipItem(
                    '${_longMonth(months[s.spotIndex].month)}\n'
                    '${formatPaise(months[s.spotIndex].spendingMinor)}',
                    theme.textTheme.bodySmall!.copyWith(
                      color: colors.onInverseSurface,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

typedef DonutSlice = ({int valueMinor, Color color});

/// A ring of [slices] (all positive) around a total. The list beside it names
/// them, so the ring carries no labels of its own.
class Donut extends StatelessWidget {
  const Donut({super.key, required this.slices, required this.totalMinor});
  final List<DonutSlice> slices;
  final int totalMinor;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SizedBox(
      height: 200,
      child: Stack(
        alignment: Alignment.center,
        children: [
          PieChart(
            PieChartData(
              startDegreeOffset: -90,
              centerSpaceRadius: 68,
              sectionsSpace: slices.length > 1 ? 2 : 0,
              sections: [
                for (final s in slices)
                  PieChartSectionData(
                    value: s.valueMinor.toDouble(),
                    color: s.color,
                    radius: 28,
                    showTitle: false,
                  ),
              ],
            ),
          ),
          SizedBox(
            width: 120,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('Spent', style: theme.textTheme.labelMedium),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    formatPaise(totalMinor),
                    style: theme.textTheme.titleLarge,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
