import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:streak/features/integrations/data/external_event.dart';
import 'package:streak/features/integrations/services/gymmane_import.dart';

const _header =
    'date,exercise,muscle,set,reps,weight_kg,volume_kg,est_1rm_kg,'
    'distance_km,duration_s,set_type,rpe,rir,note\n';

void main() {
  test('reads working sets, volume and cardio minutes', () {
    final csv =
        '$_header'
        '2026-03-01,Squat,quads,1,5,100,500,120,,,normal,,\n'
        '2026-03-01,Squat,quads,2,5,100,500,120,,,warmup,,\n'
        '2026-03-02,Run,cardio,1,0,0,0,0,2.5,600,normal,,\n';

    final result = GymManeImport.parseCsvText(csv);

    expect(result.issues, isEmpty);
    expect(result.events, hasLength(2));
    final squat = result.events.firstWhere(
      (event) => event.externalId.contains('01-03'),
    );
    expect(squat.metric(IntegrationMetric.sets), 1);
    expect(squat.metric(IntegrationMetric.volumeKg), 500);
    final run = result.events.firstWhere(
      (event) => event.externalId.contains('02-03'),
    );
    expect(run.metric(IntegrationMetric.minutes), 10);
  });

  test('a repeated import produces the same stable ids', () {
    final csv =
        '$_header'
        '2026-03-01,Squat,quads,1,5,100,500,120,,,normal,,\n';

    final first = GymManeImport.parseCsvText(csv).events.single;
    final second = GymManeImport.parseCsvText(csv).events.single;

    expect(second.idempotencyKey, first.idempotencyKey);
  });

  test('quoted exercise names stay one cell', () {
    final csv =
        '$_header'
        '2026-03-01,"Bench, incline",chest,1,8,60,480,80,,,normal,,\n';

    final result = GymManeImport.parseCsvText(csv);

    expect(result.events.single.metric(IntegrationMetric.sets), 1);
  });

  test('a bad date is reported and the rest still imports', () {
    final csv =
        '$_header'
        'not-a-date,Squat,quads,1,5,100,500,120,,,normal,,\n'
        '2026-03-02,Run,cardio,1,0,0,0,0,2.5,600,normal,,\n';

    final result = GymManeImport.parseCsvText(csv);

    expect(result.events, hasLength(1));
    expect(result.issues.single.code, 'bad_date');
    expect(result.issues.single.row, 2);
  });

  test('a CSV that is not a workout export is refused', () {
    final result = GymManeImport.parseCsvText('name,age\nAda,36\n');

    expect(result.events, isEmpty);
    expect(result.issues.single.code, 'not_workout_csv');
  });

  test('an empty file is refused', () {
    final result = GymManeImport.parse(const []);

    expect(result.events, isEmpty);
    expect(result.issues.single.code, 'empty_file');
  });

  test('reads a workout CSV from inside a ZIP', () {
    final csvBytes = utf8.encode(
      '$_header'
      '2026-03-01,Squat,quads,1,5,100,500,120,,,normal,,\n',
    );
    final archive = Archive()
      ..addFile(ArchiveFile('workouts.csv', csvBytes.length, csvBytes))
      ..addFile(ArchiveFile('notes.txt', 2, utf8.encode('hi')));

    final result = GymManeImport.parse(ZipEncoder().encode(archive)!);

    expect(result.events, hasLength(1));
    expect(result.events.single.metric(IntegrationMetric.volumeKg), 500);
  });
}
