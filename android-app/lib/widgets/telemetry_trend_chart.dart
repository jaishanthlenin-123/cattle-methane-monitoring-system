import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:material_ui/material_ui.dart';

import '../models/sensor_reading.dart';
import '../theme/app_theme.dart';
import '../utils/timestamp_utils.dart';

/// Interactive `fl_chart` line chart for IoT time-series telemetry.
/// Excludes null sensor values instead of plotting them as zero, computes
/// min/avg/max/latest summaries, and shows IST time tooltips on touch.
class TelemetryTrendChart extends StatelessWidget {
  const TelemetryTrendChart({
    super.key,
    required this.title,
    required this.subtitle,
    required this.unit,
    required this.icon,
    required this.lineColor,
    required this.readings,
    required this.valueExtractor,
    this.decimals = 1,
    this.height = 190,
  });

  final String title;
  final String subtitle;
  final String unit;
  final IconData icon;
  final Color lineColor;
  final List<SensorReading> readings;
  final double? Function(SensorReading reading) valueExtractor;
  final int decimals;
  final double height;

  @override
  Widget build(BuildContext context) {
    final points = <_PlottedPoint>[];
    for (final reading in readings) {
      final val = valueExtractor(reading);
      if (val != null && val.isFinite) {
        points.add(_PlottedPoint(reading: reading, value: val));
      }
    }

    if (points.isEmpty) {
      return Card(
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _ChartHeader(
                title: title,
                subtitle: subtitle,
                icon: icon,
                lineColor: lineColor,
              ),
              const SizedBox(height: 12),
              Container(
                width: double.infinity,
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 20),
                decoration: BoxDecoration(
                  color: AppTheme.backgroundNeutral,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: AppTheme.borderSubtle),
                ),
                child: const Text(
                  'No valid telemetry points available for this metric yet.',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 12, color: AppTheme.textMuted),
                ),
              ),
            ],
          ),
        ),
      );
    }

    double minY = points.first.value;
    double maxY = points.first.value;
    double sum = 0;
    for (final p in points) {
      if (p.value < minY) minY = p.value;
      if (p.value > maxY) maxY = p.value;
      sum += p.value;
    }
    final avgY = sum / points.length;
    final latestY = points.last.value;

    final span = maxY - minY;
    final padding = span == 0 ? math.max(1.0, maxY.abs() * 0.15) : span * 0.18;
    final chartMinY = math.max(0.0, minY - padding);
    final chartMaxY = maxY + padding;
    final yInterval = math.max(0.1, (chartMaxY - chartMinY) / 4);

    final spots = <FlSpot>[
      for (int i = 0; i < points.length; i++)
        FlSpot(i.toDouble(), points[i].value),
    ];

    final maxX = points.length == 1 ? 1.0 : (points.length - 1).toDouble();
    final minX = points.length == 1 ? -1.0 : 0.0;
    final xStep = math.max(1.0, (points.length / 4).ceilToDouble());

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _ChartHeader(
              title: title,
              subtitle: subtitle,
              icon: icon,
              lineColor: lineColor,
              pointCount: points.length,
            ),
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                spacing: 12,
                runSpacing: 8,
                children: [
                  _StatChip(
                    label: 'Latest',
                    value: '${latestY.toStringAsFixed(decimals)} $unit',
                    highlightColor: lineColor,
                  ),
                  _StatChip(
                    label: 'Min',
                    value: minY.toStringAsFixed(decimals),
                  ),
                  _StatChip(
                    label: 'Avg',
                    value: avgY.toStringAsFixed(decimals),
                  ),
                  _StatChip(
                    label: 'Max',
                    value: maxY.toStringAsFixed(decimals),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            SizedBox(
              height: height,
              child: LineChart(
                LineChartData(
                  minX: minX,
                  maxX: maxX,
                  minY: chartMinY,
                  maxY: chartMaxY,
                  clipData: const FlClipData.all(),
                  gridData: FlGridData(
                    show: true,
                    drawVerticalLine: false,
                    horizontalInterval: yInterval,
                    getDrawingHorizontalLine: (_) => const FlLine(
                      color: AppTheme.borderSubtle,
                      strokeWidth: 1,
                    ),
                  ),
                  borderData: FlBorderData(
                    show: true,
                    border: const Border(
                      left: BorderSide(color: AppTheme.borderSubtle),
                      bottom: BorderSide(color: AppTheme.borderSubtle),
                    ),
                  ),
                  titlesData: FlTitlesData(
                    topTitles: const AxisTitles(
                      sideTitles: SideTitles(showTitles: false),
                    ),
                    rightTitles: const AxisTitles(
                      sideTitles: SideTitles(showTitles: false),
                    ),
                    leftTitles: AxisTitles(
                      sideTitles: SideTitles(
                        showTitles: true,
                        reservedSize: 44,
                        interval: yInterval,
                        getTitlesWidget: (value, meta) {
                          return SideTitleWidget(
                            meta: meta,
                            space: 6,
                            child: Text(
                              value.toStringAsFixed(decimals == 0 ? 0 : 1),
                              style: const TextStyle(
                                fontSize: 10,
                                color: AppTheme.textMuted,
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                    bottomTitles: AxisTitles(
                      sideTitles: SideTitles(
                        showTitles: true,
                        reservedSize: 26,
                        interval: xStep,
                        getTitlesWidget: (value, meta) {
                          final idx = value.round();
                          if (idx < 0 || idx >= points.length) {
                            return const SizedBox.shrink();
                          }
                          final ts = points[idx].reading.timestamp;
                          return SideTitleWidget(
                            meta: meta,
                            space: 6,
                            child: Text(
                              TimestampUtils.formatShortIst(ts),
                              style: const TextStyle(
                                fontSize: 9.5,
                                color: AppTheme.textMuted,
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                  lineTouchData: LineTouchData(
                    handleBuiltInTouches: true,
                    touchTooltipData: LineTouchTooltipData(
                      getTooltipColor: (_) => AppTheme.textCharcoal,
                      getTooltipItems: (touchedSpots) {
                        return touchedSpots.map((spot) {
                          final idx = spot.x.round();
                          final ts = (idx >= 0 && idx < points.length)
                              ? TimestampUtils.formatShortIst(
                                  points[idx].reading.timestamp)
                              : '';
                          return LineTooltipItem(
                            '${spot.y.toStringAsFixed(decimals)} $unit\n$ts IST',
                            const TextStyle(
                              color: Colors.white,
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                            ),
                          );
                        }).toList();
                      },
                    ),
                  ),
                  lineBarsData: [
                    LineChartBarData(
                      spots: spots,
                      isCurved: points.length >= 3,
                      curveSmoothness: 0.25,
                      color: lineColor,
                      barWidth: 2.5,
                      isStrokeCapRound: true,
                      dotData: FlDotData(
                        show: points.length <= 20,
                      ),
                      belowBarData: BarAreaData(
                        show: true,
                        color: lineColor.withAlpha(28),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PlottedPoint {
  const _PlottedPoint({required this.reading, required this.value});

  final SensorReading reading;
  final double value;
}

class _ChartHeader extends StatelessWidget {
  const _ChartHeader({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.lineColor,
    this.pointCount,
  });

  final String title;
  final String subtitle;
  final IconData icon;
  final Color lineColor;
  final int? pointCount;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Container(
          padding: const EdgeInsets.all(7),
          decoration: BoxDecoration(
            color: lineColor.withAlpha(26),
            borderRadius: BorderRadius.circular(9),
          ),
          child: Icon(icon, size: 17, color: lineColor),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: const TextStyle(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w700,
                  color: AppTheme.textCharcoal,
                ),
              ),
              Text(
                subtitle,
                style: const TextStyle(
                  fontSize: 11.5,
                  color: AppTheme.textMuted,
                ),
              ),
            ],
          ),
        ),
        if (pointCount != null)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color: AppTheme.backgroundNeutral,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: AppTheme.borderSubtle),
            ),
            child: Text(
              '$pointCount pts',
              style: const TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: AppTheme.textMuted,
              ),
            ),
          ),
      ],
    );
  }
}

class _StatChip extends StatelessWidget {
  const _StatChip({
    required this.label,
    required this.value,
    this.highlightColor,
  });

  final String label;
  final String value;
  final Color? highlightColor;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: const TextStyle(fontSize: 10.5, color: AppTheme.textMuted),
        ),
        const SizedBox(height: 1),
        Text(
          value,
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w700,
            color: highlightColor ?? AppTheme.textCharcoal,
          ),
        ),
      ],
    );
  }
}
