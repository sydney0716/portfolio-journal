import 'asset.dart';
import 'transaction_record.dart';

enum TradeJournalRating {
  good('Good'),
  moderate('Moderate'),
  bad('Bad');

  const TradeJournalRating(this.label);

  final String label;
}

class TradeJournalEntry {
  TradeJournalEntry({
    required this.id,
    required this.asset,
    required this.side,
    required this.date,
    required this.memo,
    required this.investmentRationale,
    required this.postTradeEvaluation,
    required List<String> tags,
    this.rating = TradeJournalRating.moderate,
    this.transactionId,
  }) : tags = List.unmodifiable(tags);

  final String id;
  final String? transactionId;
  final Asset asset;
  final TransactionSide side;
  final DateTime date;
  final String memo;
  final String investmentRationale;
  final String postTradeEvaluation;
  final List<String> tags;
  final TradeJournalRating rating;

  factory TradeJournalEntry.fromJson(Map<String, dynamic> json) {
    return TradeJournalEntry(
      id: json['id'] as String,
      transactionId: json['transactionId'] as String?,
      asset: Asset.fromJson(json['asset'] as Map<String, dynamic>),
      side: TransactionSide.values.byName(json['side'] as String),
      date: DateTime.parse(json['date'] as String),
      memo: json['memo'] as String,
      investmentRationale: json['investmentRationale'] as String,
      postTradeEvaluation: json['postTradeEvaluation'] as String,
      tags: (json['tags'] as List<dynamic>).cast<String>(),
      rating: TradeJournalRating.values.byName(
        json['rating'] as String? ?? TradeJournalRating.moderate.name,
      ),
    );
  }

  TradeJournalEntry copyWith({
    String? memo,
    String? investmentRationale,
    String? postTradeEvaluation,
    List<String>? tags,
    TradeJournalRating? rating,
  }) {
    return TradeJournalEntry(
      id: id,
      transactionId: transactionId,
      asset: asset,
      side: side,
      date: date,
      memo: memo ?? this.memo,
      investmentRationale: investmentRationale ?? this.investmentRationale,
      postTradeEvaluation: postTradeEvaluation ?? this.postTradeEvaluation,
      tags: tags ?? this.tags,
      rating: rating ?? this.rating,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'transactionId': transactionId,
      'asset': asset.toJson(),
      'side': side.name,
      'date': date.toUtc().toIso8601String(),
      'memo': memo,
      'investmentRationale': investmentRationale,
      'postTradeEvaluation': postTradeEvaluation,
      'tags': List<String>.of(tags),
      'rating': rating.name,
    };
  }
}
