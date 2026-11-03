import 'utc_timestamp.dart';

class AssetProfile {
  factory AssetProfile({
    required String id,
    required int profileSchemaVersion,
    required String assetTicker,
    required String? nameOverride,
    required String? sectorOverride,
    required String memo,
    required DateTime createdAt,
    required DateTime updatedAt,
    required int revision,
  }) {
    _validateText(
      id,
      'id',
      maxLength: maxIdLength,
      allowEmpty: false,
      requireTrimmed: true,
    );
    _validateText(
      assetTicker,
      'assetTicker',
      maxLength: maxTickerLength,
      allowEmpty: false,
      requireTrimmed: true,
    );
    if (profileSchemaVersion != currentSchemaVersion) {
      throw FormatException(
        'Unsupported asset profile schema $profileSchemaVersion.',
      );
    }
    _validateOverride(nameOverride, 'nameOverride', maxNameLength);
    _validateOverride(sectorOverride, 'sectorOverride', maxSectorLength);
    _validateText(memo, 'memo', maxLength: maxMemoLength);
    if (!createdAt.isUtc || !updatedAt.isUtc) {
      throw const FormatException('Asset profile timestamps must be UTC.');
    }
    if (updatedAt.isBefore(createdAt)) {
      throw const FormatException(
        'Asset profile updatedAt cannot precede createdAt.',
      );
    }
    if (revision < 1) {
      throw const FormatException('Asset profile revision must be positive.');
    }
    return AssetProfile._(
      id: id,
      profileSchemaVersion: profileSchemaVersion,
      assetTicker: assetTicker,
      nameOverride: nameOverride,
      sectorOverride: sectorOverride,
      memo: memo,
      createdAt: createdAt,
      updatedAt: updatedAt,
      revision: revision,
    );
  }

  const AssetProfile._({
    required this.id,
    required this.profileSchemaVersion,
    required this.assetTicker,
    required this.nameOverride,
    required this.sectorOverride,
    required this.memo,
    required this.createdAt,
    required this.updatedAt,
    required this.revision,
  });

  static const currentSchemaVersion = 1;
  static const maxIdLength = 200;
  static const maxTickerLength = 64;
  static const maxNameLength = 200;
  static const maxSectorLength = 100;
  static const maxMemoLength = 20000;

  final String id;
  final int profileSchemaVersion;
  final String assetTicker;
  final String? nameOverride;
  final String? sectorOverride;
  final String memo;
  final DateTime createdAt;
  final DateTime updatedAt;
  final int revision;

  factory AssetProfile.create({
    required String assetTicker,
    required String? nameOverride,
    required String? sectorOverride,
    required String memo,
    DateTime? now,
  }) {
    final timestamp = (now ?? DateTime.now()).toUtc();
    return AssetProfile(
      id: 'asset-profile:$assetTicker',
      profileSchemaVersion: currentSchemaVersion,
      assetTicker: assetTicker,
      nameOverride: nameOverride,
      sectorOverride: sectorOverride,
      memo: memo,
      createdAt: timestamp,
      updatedAt: timestamp,
      revision: 1,
    );
  }

  AssetProfile withEdits({
    required String? nameOverride,
    required String? sectorOverride,
    required String memo,
    DateTime? now,
  }) {
    return AssetProfile(
      id: id,
      profileSchemaVersion: profileSchemaVersion,
      assetTicker: assetTicker,
      nameOverride: nameOverride,
      sectorOverride: sectorOverride,
      memo: memo,
      createdAt: createdAt,
      updatedAt: (now ?? DateTime.now()).toUtc(),
      revision: revision + 1,
    );
  }

  factory AssetProfile.fromJson(Map<String, dynamic> json) {
    const allowedKeys = {
      'id',
      'profileSchemaVersion',
      'assetTicker',
      'nameOverride',
      'sectorOverride',
      'memo',
      'createdAt',
      'updatedAt',
      'revision',
    };
    if (json.keys.any((key) => !allowedKeys.contains(key)) ||
        allowedKeys.any((key) => !json.containsKey(key))) {
      throw const FormatException('Asset profile fields are malformed.');
    }
    final id = json['id'];
    final schemaVersion = json['profileSchemaVersion'];
    final assetTicker = json['assetTicker'];
    final nameOverride = json['nameOverride'];
    final sectorOverride = json['sectorOverride'];
    final memo = json['memo'];
    final createdAt = json['createdAt'];
    final updatedAt = json['updatedAt'];
    final revision = json['revision'];
    if (id is! String ||
        schemaVersion is! int ||
        assetTicker is! String ||
        (nameOverride != null && nameOverride is! String) ||
        (sectorOverride != null && sectorOverride is! String) ||
        memo is! String ||
        createdAt is! String ||
        updatedAt is! String ||
        revision is! int) {
      throw const FormatException('Asset profile fields have invalid types.');
    }
    final parsedCreatedAt = parseOffsetTimestamp(
      createdAt,
      field: 'profile createdAt',
    );
    final parsedUpdatedAt = parseOffsetTimestamp(
      updatedAt,
      field: 'profile updatedAt',
    );
    if (!_isUtcTimestamp(createdAt) || !_isUtcTimestamp(updatedAt)) {
      throw const FormatException('Asset profile timestamps are malformed.');
    }
    return AssetProfile(
      id: id,
      profileSchemaVersion: schemaVersion,
      assetTicker: assetTicker,
      nameOverride: nameOverride as String?,
      sectorOverride: sectorOverride as String?,
      memo: memo,
      createdAt: parsedCreatedAt,
      updatedAt: parsedUpdatedAt,
      revision: revision,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'profileSchemaVersion': profileSchemaVersion,
      'assetTicker': assetTicker,
      'nameOverride': nameOverride,
      'sectorOverride': sectorOverride,
      'memo': memo,
      'createdAt': createdAt.toIso8601String(),
      'updatedAt': updatedAt.toIso8601String(),
      'revision': revision,
    };
  }

  static void _validateOverride(String? value, String field, int maxLength) {
    if (value == null) return;
    _validateText(
      value,
      field,
      maxLength: maxLength,
      allowEmpty: false,
      requireTrimmed: true,
    );
  }

  static bool _isUtcTimestamp(String value) {
    return value.endsWith('Z') ||
        value.endsWith('+00:00') ||
        value.endsWith('-00:00');
  }

  static void _validateText(
    String value,
    String field, {
    required int maxLength,
    bool allowEmpty = true,
    bool requireTrimmed = false,
  }) {
    if ((!allowEmpty && value.trim().isEmpty) ||
        (requireTrimmed && value != value.trim()) ||
        value.runes.length > maxLength) {
      throw FormatException('Asset profile $field is invalid.');
    }
  }
}
