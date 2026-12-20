import 'seeded_average.dart';

List<double?> exponentialMovingAverage(List<double> values, int period) =>
    seededAverage(values, period, 2 / (period + 1));
