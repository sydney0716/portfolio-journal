import 'package:portfolio_journal/models/models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'current JSON preserves the supplied currency without legacy repair',
    () {
      final asset = Asset.fromJson(const <String, dynamic>{
        'ticker': '005930.KS',
        'name': 'Samsung Electronics',
        'type': 'stock',
        'market': 'KR',
        'sector': 'Semiconductors',
        'currency': 'USD',
      });

      expect(asset.currency, 'USD');
    },
  );
}
