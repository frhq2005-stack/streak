import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:streak/core/extensions/date_extensions.dart';
import 'package:streak/features/integrations/data/external_event.dart';

/// A row or file the importer could not use, kept as a code plus the raw value
/// so the page can translate it and still show what was wrong.
class ImportIssue {
  const ImportIssue({required this.code, this.row = 0, this.value = ''});

  final String code;
  final int row;
  final String value;
}

class GymManeImportResult {
  const GymManeImportResult({
    this.events = const [],
    this.issues = const [],
    this.rowsRead = 0,
  });

  final List<ExternalEvent> events;
  final List<ImportIssue> issues;
  final int rowsRead;

  int get skippedRows => issues.where((issue) => issue.row > 0).length;

  bool get hasEvents => events.isNotEmpty;
}

/// Reads GymMane's own workout export.
///
/// GymMane (GPL-3.0, InlitX) writes a CSV with the columns
/// `date,exercise,muscle,set,reps,weight_kg,volume_kg,est_1rm_kg,distance_km,
/// duration_s,set_type,rpe,rir,note`, and its backups are ZIP files. Only the
/// public file format is used here; no GymMane code was copied.
class GymManeImport {
  const GymManeImport._();

  static const _dateColumns = ['date', 'workout date', 'day'];
  static const _exerciseColumns = ['exercise', 'exercise name'];
  static const _repsColumns = ['reps', 'repetitions'];
  static const _weightColumns = ['weight_kg', 'weight', 'load_kg'];
  static const _volumeColumns = ['volume_kg', 'volume'];
  static const _durationColumns = ['duration_s', 'duration_sec', 'seconds'];
  static const _typeColumns = ['set_type', 'type'];

  static GymManeImportResult parse(List<int> bytes) {
    if (bytes.isEmpty) {
      return const GymManeImportResult(
        issues: [ImportIssue(code: 'empty_file')],
      );
    }
    if (_looksLikeZip(bytes)) return _parseZip(bytes);
    return _parseBytes(bytes);
  }

  static bool _looksLikeZip(List<int> bytes) =>
      bytes.length > 4 &&
      bytes[0] == 0x50 &&
      bytes[1] == 0x4B &&
      (bytes[2] == 0x03 || bytes[2] == 0x05 || bytes[2] == 0x07);

  static GymManeImportResult _parseZip(List<int> bytes) {
    final Archive archive;
    try {
      archive = ZipDecoder().decodeBytes(bytes);
    } catch (_) {
      return const GymManeImportResult(
        issues: [ImportIssue(code: 'unreadable_zip')],
      );
    }
    for (final file in archive.files) {
      if (!file.isFile || !file.name.toLowerCase().endsWith('.csv')) continue;
      final content = file.content;
      if (content is! List<int>) continue;
      final result = _parseBytes(content);
      if (result.events.isNotEmpty) return result;
      if (result.issues.any((issue) => issue.code == 'not_workout_csv')) {
        continue;
      }
      return result;
    }
    return const GymManeImportResult(
      issues: [ImportIssue(code: 'zip_without_workouts')],
    );
  }

  static GymManeImportResult _parseBytes(List<int> bytes) {
    final String text;
    try {
      text = utf8.decode(bytes);
    } catch (_) {
      return const GymManeImportResult(
        issues: [ImportIssue(code: 'not_utf8')],
      );
    }
    return parseCsvText(text);
  }

  static GymManeImportResult parseCsvText(String text) {
    final rows = _csvRows(text, _delimiter(text));
    if (rows.isEmpty) {
      return const GymManeImportResult(
        issues: [ImportIssue(code: 'empty_file')],
      );
    }
    final header = rows.first.map(_normalize).toList();
    final dateColumn = _column(header, _dateColumns);
    final exerciseColumn = _column(header, _exerciseColumns);
    final repsColumn = _column(header, _repsColumns);
    if (dateColumn < 0 || (exerciseColumn < 0 && repsColumn < 0)) {
      return const GymManeImportResult(
        issues: [ImportIssue(code: 'not_workout_csv')],
      );
    }
    final weightColumn = _column(header, _weightColumns);
    final volumeColumn = _column(header, _volumeColumns);
    final durationColumn = _column(header, _durationColumns);
    final typeColumn = _column(header, _typeColumns);

    final days = <String, _WorkoutDay>{};
    final issues = <ImportIssue>[];
    var rowsRead = 0;

    for (var index = 1; index < rows.length; index++) {
      final row = rows[index];
      rowsRead++;
      final rawDate = _cell(row, dateColumn);
      final date = _parseDate(rawDate);
      if (date == null) {
        issues.add(
          ImportIssue(code: 'bad_date', row: index + 1, value: rawDate),
        );
        continue;
      }
      final type = _normalize(_cell(row, typeColumn));
      if (type == 'warmup') continue;

      final reps = _number(_cell(row, repsColumn));
      final weight = _number(_cell(row, weightColumn));
      final volume = _number(_cell(row, volumeColumn));
      final duration = _number(_cell(row, durationColumn));
      final day = days[date.dayKey] ??= _WorkoutDay(date);
      day
        ..sets += 1
        ..volumeKg += volume > 0 ? volume : reps * weight
        ..seconds += duration > 0 ? duration : 0;
    }

    final events = [
      for (final day in days.values)
        if (day.sets > 0 || day.volumeKg > 0 || day.seconds > 0) day.toEvent(),
    ];
    if (events.isEmpty && issues.isEmpty) {
      issues.add(const ImportIssue(code: 'no_workouts'));
    }
    return GymManeImportResult(
      events: events,
      issues: issues,
      rowsRead: rowsRead,
    );
  }

  static int _column(List<String> header, List<String> names) {
    for (final name in names) {
      final index = header.indexOf(name);
      if (index >= 0) return index;
    }
    return -1;
  }

  static String _cell(List<String> row, int index) =>
      index < 0 || index >= row.length ? '' : row[index].trim();

  static String _normalize(String value) =>
      value.replaceFirst('\uFEFF', '').trim().toLowerCase();

  static double _number(String raw) =>
      double.tryParse(raw.trim().replaceAll(' ', '')) ?? 0;

  static String _delimiter(String text) {
    final firstLine = text.split('\n').first;
    return firstLine.contains(';') && !firstLine.contains(',') ? ';' : ',';
  }

  static DateTime? _parseDate(String raw) {
    final value = raw.trim().split(' ').first;
    if (value.isEmpty) return null;
    final iso = DateTime.tryParse(value);
    if (iso != null) return DateTime(iso.year, iso.month, iso.day);
    final parts = value.split('/');
    if (parts.length != 3) return null;
    final year = int.tryParse(parts[0]);
    final month = int.tryParse(parts[1]);
    final day = int.tryParse(parts[2]);
    if (year == null || month == null || day == null) return null;
    if (month < 1 || month > 12 || day < 1 || day > 31) return null;
    final date = DateTime(year, month, day);
    if (date.year != year || date.month != month || date.day != day) {
      return null;
    }
    return date;
  }

  static List<List<String>> _csvRows(String input, String delimiter) {
    final rows = <List<String>>[];
    var row = <String>[];
    final cell = StringBuffer();
    var quoted = false;
    for (var index = 0; index < input.length; index++) {
      final char = input[index];
      if (quoted) {
        if (char == '"') {
          if (index + 1 < input.length && input[index + 1] == '"') {
            cell.write('"');
            index++;
          } else {
            quoted = false;
          }
        } else {
          cell.write(char);
        }
      } else if (char == '"') {
        quoted = true;
      } else if (char == delimiter) {
        row.add(cell.toString());
        cell.clear();
      } else if (char == '\n') {
        row.add(cell.toString());
        cell.clear();
        if (row.any((value) => value.trim().isNotEmpty)) rows.add(row);
        row = <String>[];
      } else if (char != '\r') {
        cell.write(char);
      }
    }
    if (cell.isNotEmpty || row.isNotEmpty) {
      row.add(cell.toString());
      if (row.any((value) => value.trim().isNotEmpty)) rows.add(row);
    }
    return rows;
  }
}

class _WorkoutDay {
  _WorkoutDay(this.date);

  final DateTime date;
  int sets = 0;
  double volumeKg = 0;
  double seconds = 0;
  final List<String> exercises = [];

  ExternalEvent toEvent() {
    final noon = DateTime(date.year, date.month, date.day, 12);
    return ExternalEvent(
      source: IntegrationSource.gymMane,
      externalId: 'csv:${date.dayKey}',
      occurredAt: noon.toUtc(),
      utcOffsetMinutes: noon.timeZoneOffset.inMinutes,
      kind: 'workout',
      metrics: {
        IntegrationMetric.sets.id: sets.toDouble(),
        IntegrationMetric.volumeKg.id: volumeKg,
        IntegrationMetric.minutes.id: seconds / 60,
      },
    );
  }
}
