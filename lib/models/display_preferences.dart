/// Replaceable presentation preferences, separate from the canonical ledger.
class DisplayPreferences {
  const DisplayPreferences({
    this.showStatusChip = true,
    this.twoLineCompactHoldings = true,
  });

  final bool showStatusChip;
  final bool twoLineCompactHoldings;

  factory DisplayPreferences.fromJson(Map<String, dynamic> json) =>
      DisplayPreferences(
        showStatusChip: json['showStatusChip'] is bool
            ? json['showStatusChip'] as bool
            : true,
        twoLineCompactHoldings: json['twoLineCompactHoldings'] is bool
            ? json['twoLineCompactHoldings'] as bool
            : true,
      );

  Map<String, dynamic> toJson() => {
    'showStatusChip': showStatusChip,
    'twoLineCompactHoldings': twoLineCompactHoldings,
  };
}
