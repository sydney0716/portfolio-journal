import 'package:flutter_test/flutter_test.dart';
import 'package:portfolio_journal/models/models.dart';

void main() {
  test('round trips the exact asset profile contract', () {
    final profile = AssetProfile(
      id: 'asset-profile:PORT',
      profileSchemaVersion: 1,
      assetTicker: 'PORT',
      nameOverride: 'Custom name',
      sectorOverride: null,
      memo: '',
      createdAt: DateTime.utc(2026, 8, 4),
      updatedAt: DateTime.utc(2026, 8, 4, 1),
      revision: 2,
    );

    final decoded = AssetProfile.fromJson(profile.toJson());

    expect(decoded.id, profile.id);
    expect(decoded.assetTicker, 'PORT');
    expect(decoded.nameOverride, 'Custom name');
    expect(decoded.sectorOverride, isNull);
    expect(decoded.memo, isEmpty);
    expect(decoded.revision, 2);
  });

  test('rejects unsupported schemas, extra fields, and naive timestamps', () {
    final valid = AssetProfile.create(
      assetTicker: 'PORT',
      nameOverride: null,
      sectorOverride: null,
      memo: '',
      now: DateTime.utc(2026, 8, 4),
    ).toJson();

    expect(
      () => AssetProfile.fromJson({...valid, 'profileSchemaVersion': 2}),
      throwsFormatException,
    );
    expect(
      () => AssetProfile.fromJson({...valid, 'unexpected': true}),
      throwsFormatException,
    );
    expect(
      () => AssetProfile.fromJson({...valid, 'createdAt': '2026-08-04'}),
      throwsFormatException,
    );
  });

  test('rejects padded identity and override strings directly', () {
    AssetProfile build({
      String id = 'asset-profile:PORT',
      String assetTicker = 'PORT',
      String? nameOverride = 'Custom name',
      String? sectorOverride = 'Custom sector',
    }) {
      return AssetProfile(
        id: id,
        profileSchemaVersion: 1,
        assetTicker: assetTicker,
        nameOverride: nameOverride,
        sectorOverride: sectorOverride,
        memo: '',
        createdAt: DateTime.utc(2026, 8, 4),
        updatedAt: DateTime.utc(2026, 8, 4),
        revision: 1,
      );
    }

    expect(() => build(id: ' asset-profile:PORT'), throwsFormatException);
    expect(() => build(assetTicker: 'PORT '), throwsFormatException);
    expect(() => build(nameOverride: ' Custom name'), throwsFormatException);
    expect(
      () => build(sectorOverride: 'Custom sector '),
      throwsFormatException,
    );
  });

  test('rejects padded identity and override strings from JSON', () {
    final valid = AssetProfile.create(
      assetTicker: 'PORT',
      nameOverride: 'Custom name',
      sectorOverride: 'Custom sector',
      memo: '',
      now: DateTime.utc(2026, 8, 4),
    ).toJson();

    for (final fieldAndValue in {
      'id': ' asset-profile:PORT',
      'assetTicker': 'PORT ',
      'nameOverride': ' Custom name',
      'sectorOverride': 'Custom sector ',
    }.entries) {
      expect(
        () => AssetProfile.fromJson({
          ...valid,
          fieldAndValue.key: fieldAndValue.value,
        }),
        throwsFormatException,
        reason: fieldAndValue.key,
      );
    }
  });
}
