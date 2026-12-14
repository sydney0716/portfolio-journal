import 'asset.dart';

class Note {
  Note({
    required this.id,
    this.asset,
    required this.date,
    required this.title,
    required this.body,
    required List<String> tags,
  }) : tags = List.unmodifiable(tags);

  static const maxTitleLength = 200;
  static const maxBodyLength = 20000;
  static const maxTags = 100;

  final String id;
  final Asset? asset;
  final DateTime date;
  final String title;
  final String body;
  final List<String> tags;

  factory Note.fromJson(Map<String, dynamic> json) {
    final asset = json['asset'] as Map<String, dynamic>?;
    return Note(
      id: json['id'] as String,
      asset: asset == null ? null : Asset.fromJson(asset),
      date: DateTime.parse(json['date'] as String),
      title: json['title'] as String,
      body: json['body'] as String,
      tags: (json['tags'] as List<dynamic>).cast<String>(),
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'asset': ?asset?.toJson(),
    'date': date.toUtc().toIso8601String(),
    'title': title,
    'body': body,
    'tags': List<String>.of(tags),
  };
}
