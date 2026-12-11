import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';

final class LocalDatabase extends GeneratedDatabase {
  LocalDatabase() : super(driftDatabase(name: 'plan_mate'));

  @override
  int get schemaVersion => 1;

  @override
  Iterable<TableInfo<Table, Object?>> get allTables => const [];

  @override
  List<DatabaseSchemaEntity> get allSchemaEntities => const [];

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (_) async {
      await customStatement('''
        CREATE TABLE app_state (
          id INTEGER PRIMARY KEY CHECK (id = 1),
          payload TEXT NOT NULL
        )
      ''');
      await customStatement('''
        CREATE TABLE execution_logs (
          id TEXT PRIMARY KEY,
          goal_id TEXT NOT NULL,
          session_id TEXT UNIQUE,
          reverses_id TEXT UNIQUE REFERENCES execution_logs(id),
          payload TEXT NOT NULL
        )
      ''');
      await customStatement('''
        CREATE TRIGGER execution_logs_no_update BEFORE UPDATE ON execution_logs
        BEGIN SELECT RAISE(ABORT, 'execution logs are append only'); END
      ''');
      await customStatement('''
        CREATE TRIGGER execution_logs_no_delete BEFORE DELETE ON execution_logs
        BEGIN SELECT RAISE(ABORT, 'execution logs are append only'); END
      ''');
      await customStatement('''
        CREATE TABLE plan_versions (
          id TEXT PRIMARY KEY,
          goal_id TEXT NOT NULL,
          version_number INTEGER NOT NULL,
          status TEXT NOT NULL,
          payload TEXT NOT NULL,
          UNIQUE (goal_id, version_number)
        )
      ''');
      await customStatement('''
        CREATE UNIQUE INDEX active_plan_per_goal ON plan_versions(goal_id)
        WHERE status = 'active'
      ''');
      await customStatement('''
        CREATE TABLE xp_transactions (
          source_id TEXT PRIMARY KEY REFERENCES execution_logs(id),
          xp_amount INTEGER NOT NULL,
          created_at TEXT NOT NULL
        )
      ''');
    },
    beforeOpen: (_) => customStatement('PRAGMA foreign_keys = ON'),
  );

  Future<Map<String, dynamic>> load() => transaction(() async {
    final row = await customSelect('SELECT payload FROM app_state WHERE id = 1')
        .getSingleOrNull();
    final payload = row == null ? <String, dynamic>{} : _decode(row);
    final logs = await customSelect(
      'SELECT payload FROM execution_logs ORDER BY rowid',
    ).get();
    final versions = await customSelect(
      'SELECT payload, status FROM plan_versions ORDER BY rowid',
    ).get();
    final xp = await customSelect(
      'SELECT source_id, xp_amount, created_at FROM xp_transactions ORDER BY rowid',
    ).get();
    return {
      ...payload,
      'logs': logs.map(_decode).toList(),
      'xp_transactions': xp.map((row) => row.data).toList(),
      'versions': [
        for (final row in versions)
          {..._decode(row), 'status': row.read<String>('status')},
      ],
    };
  });

  Future<void> write({
    required Map<String, Object?> state,
    List<Map<String, Object?>> versions = const [],
    Map<String, Object?>? record,
    Map<String, Object?>? xp,
  }) => transaction(() async {
    if (record != null) {
      await customStatement(
        'INSERT INTO execution_logs (id, goal_id, session_id, reverses_id, payload) VALUES (?, ?, ?, ?, ?)',
        [
          record['id'],
          record['goal_id'],
          record['focus_session_id'],
          record['reverses_log_id'],
          jsonEncode(record),
        ],
      );
    }
    if (xp != null) {
      await customStatement(
        'INSERT INTO xp_transactions (source_id, xp_amount, created_at) VALUES (?, ?, ?)',
        [xp['source_id'], xp['xp_amount'], xp['created_at']],
      );
    }
    for (final version in versions) {
      await customStatement(
        '''
        INSERT INTO plan_versions (id, goal_id, version_number, status, payload)
        VALUES (?, ?, ?, ?, ?)
        ON CONFLICT(id) DO UPDATE SET status = excluded.status
      ''',
        [
          version['id'],
          version['goal_id'],
          version['version_number'],
          version['status'],
          jsonEncode(version),
        ],
      );
    }
    await customStatement(
      '''
      INSERT INTO app_state (id, payload) VALUES (1, ?)
      ON CONFLICT(id) DO UPDATE SET payload = excluded.payload
    ''',
      [jsonEncode(state)],
    );
  });

  Map<String, dynamic> _decode(QueryRow row) =>
      jsonDecode(row.read<String>('payload')) as Map<String, dynamic>;
}
