import 'dart:convert';
import 'dart:io';

import '../accounting/portfolio_accounting.dart';

/// Checkpoints are injectable to exercise interrupted writes without relying on
/// a real disk failure. A checkpoint must not modify the files itself.
enum JsonWriteStep {
  temporaryFlushed,
  previousFlushed,
  beforeReplace,
  replaced,
}

typedef JsonWriteCheckpoint = Future<void> Function(JsonWriteStep step);

class UnsupportedJsonSchemaException extends FormatException {
  const UnsupportedJsonSchemaException(super.message);
}

class DurableJsonCandidate<T> {
  const DurableJsonCandidate(this.file, this.value);

  final File file;
  final T value;
}

/// An atomic replacement with a last committed copy. Never deletes the main
/// file to make a rename succeed. Callers serialize writes to the same path.
class DurableJsonFile {
  const DurableJsonFile._();

  static Future<List<DurableJsonCandidate<T>>> candidates<T>(
    File file,
    T Function(Map<String, dynamic>) decode, {
    bool rejectUnsupportedMain = false,
  }) async {
    final result = <DurableJsonCandidate<T>>[];
    for (final path in [
      file.path,
      '${file.path}.previous',
      '${file.path}.tmp',
    ]) {
      final candidate = File(path);
      if (!await candidate.exists()) continue;
      try {
        final document = jsonDecode(utf8.decode(await candidate.readAsBytes()));
        if (document is! Map<String, dynamic>) continue;
        result.add(DurableJsonCandidate(candidate, decode(document)));
      } on UnsupportedJsonSchemaException {
        // A direct open must preserve a main file with an unsupported schema.
        if (rejectUnsupportedMain && path == file.path) rethrow;
      } on FormatException {
        // An invalid candidate is never promoted or overwritten here.
      } on TypeError {
        // A malformed field can fail a cast before validation finishes.
      } on ArgumentError {
        // Enum parsing can report malformed values as ArgumentError.
      } on PortfolioAccountingException {
        // A syntactically valid ledger must also be replayable.
      }
    }
    return result;
  }

  static Future<bool> hasArtifacts(File file) async {
    for (final path in [
      file.path,
      '${file.path}.previous',
      '${file.path}.tmp',
    ]) {
      if (await File(path).exists()) return true;
    }
    return false;
  }

  /// Prefer the valid committed main, then the previous committed file, then
  /// a flushed temporary file. A malformed store is never treated as empty.
  static Future<T?> read<T>(
    File file,
    T Function(Map<String, dynamic>) decode,
  ) async {
    final valid = await candidates(file, decode, rejectUnsupportedMain: true);
    if (valid.isEmpty) {
      if (await hasArtifacts(file)) {
        throw const FormatException(
          'No valid data file could be recovered. Original files were preserved.',
        );
      }
      return null;
    }
    final selected = valid.first;
    if (selected.file.path != file.path) {
      await promote(file, selected.file);
    }
    return selected.value;
  }

  /// Restore a validated candidate without consuming it. Preserve a damaged
  /// main separately for manual inspection rather than copying it over backup.
  static Future<void> promote(File file, File source) async {
    if (source.path == file.path) return;
    final bytes = await source.readAsBytes();
    await file.parent.create(recursive: true);
    if (await file.exists()) {
      await file.copy('${file.path}.rejected');
    }
    final recovery = File('${file.path}.recovering');
    await recovery.writeAsBytes(bytes, flush: true);
    await recovery.rename(file.path);
  }

  static Future<void> write(
    File file,
    Map<String, dynamic> document, {
    JsonWriteCheckpoint? checkpoint,
  }) async {
    // Encoding before I/O ensures unsupported/non-finite values cannot touch
    // either committed file.
    final encoded = '${const JsonEncoder.withIndent('  ').convert(document)}\n';
    await file.parent.create(recursive: true);
    final temporary = File('${file.path}.tmp');
    await temporary.writeAsString(encoded, flush: true);
    await checkpoint?.call(JsonWriteStep.temporaryFlushed);
    if (await file.exists()) {
      final previousTemporary = File('${file.path}.previous.tmp');
      await previousTemporary.writeAsBytes(
        await file.readAsBytes(),
        flush: true,
      );
      await previousTemporary.rename('${file.path}.previous');
      await checkpoint?.call(JsonWriteStep.previousFlushed);
    }
    await checkpoint?.call(JsonWriteStep.beforeReplace);
    await temporary.rename(file.path);
    await checkpoint?.call(JsonWriteStep.replaced);
  }
}
