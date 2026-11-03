/// Replaceable presentation preferences, separate from the canonical ledger.
class DisplayPreferences {
  const DisplayPreferences({
    this.navigationMode = 'auto',
    this.showStatusChip = true,
    this.twoLineCompactHoldings = true,
  });

  final String navigationMode;
  final bool showStatusChip;
  final bool twoLineCompactHoldings;

  factory DisplayPreferences.fromJson(Map<String, dynamic> json) =>
      DisplayPreferences(
        navigationMode:
            {'auto', 'icons', 'labels'}.contains(json['navigationMode'])
            ? json['navigationMode'] as String
            : 'auto',
        showStatusChip: json['showStatusChip'] is bool
            ? json['showStatusChip'] as bool
            : true,
        twoLineCompactHoldings: json['twoLineCompactHoldings'] is bool
            ? json['twoLineCompactHoldings'] as bool
            : true,
      );

  Map<String, dynamic> toJson() => {
    'navigationMode': navigationMode,
    'showStatusChip': showStatusChip,
    'twoLineCompactHoldings': twoLineCompactHoldings,
  };
}
