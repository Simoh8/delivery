import 'dart:convert';

import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

/// One queued request.
class OutboxItem {
  final int id;

  /// `action` (a submit_job_event body). `point` is reserved for location
  /// points once the contract supports them.
  final String kind;
  final String user;
  final String job;
  final Map<String, dynamic> payload;
  final DateTime createdAt;
  final int attempts;

  const OutboxItem({
    required this.id,
    required this.kind,
    required this.user,
    required this.job,
    required this.payload,
    required this.createdAt,
    this.attempts = 0,
  });

  String get action => payload['action']?.toString() ?? '';
}

abstract class OutboxStore {
  Future<int> add({required String kind, required String user, required String job, required Map<String, dynamic> payload});

  /// [user]'s items, oldest first.
  Future<List<OutboxItem>> pending(String user);
  Future<void> remove(int id);
  Future<void> bumpAttempts(int id);
  Future<void> clear();
}

/// The outbox table in SQLite.
///
/// The database version (`PRAGMA user_version`) covers the table layout, and
/// each row carries `schema`, the version of its payload format, so new kinds
/// (location points) or new payload shapes can be added next to old rows.
class SqfliteOutboxStore implements OutboxStore {
  SqfliteOutboxStore({DatabaseFactory? factory, String? path})
      : _factory = factory ?? databaseFactory,
        _path = path;

  static const dbVersion = 1;
  static const rowSchema = 1;

  final DatabaseFactory _factory;
  final String? _path;
  Future<Database>? _db;

  Future<Database> get _database => _db ??= _open();

  Future<Database> _open() async {
    final path = _path ?? p.join(await _factory.getDatabasesPath(), 'outbox.db');
    return _factory.openDatabase(
      path,
      options: OpenDatabaseOptions(
        version: dbVersion,
        onCreate: (db, version) => db.execute('''
          CREATE TABLE outbox (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            kind TEXT NOT NULL,
            schema INTEGER NOT NULL DEFAULT 1,
            user TEXT NOT NULL,
            job TEXT NOT NULL,
            payload TEXT NOT NULL,
            created_at TEXT NOT NULL,
            attempts INTEGER NOT NULL DEFAULT 0
          )'''),
        // Future versions: add columns or tables here (e.g. for points).
        onUpgrade: (db, from, to) async {},
      ),
    );
  }

  @override
  Future<int> add({
    required String kind,
    required String user,
    required String job,
    required Map<String, dynamic> payload,
  }) async {
    final db = await _database;
    return db.insert('outbox', {
      'kind': kind,
      'schema': rowSchema,
      'user': user,
      'job': job,
      'payload': jsonEncode(payload),
      'created_at': DateTime.now().toUtc().toIso8601String(),
    });
  }

  @override
  Future<List<OutboxItem>> pending(String user) async {
    final db = await _database;
    final rows = await db.query('outbox', where: 'user = ?', whereArgs: [user], orderBy: 'id ASC');
    return [
      for (final r in rows)
        OutboxItem(
          id: r['id'] as int,
          kind: r['kind'] as String,
          user: r['user'] as String,
          job: r['job'] as String,
          payload: Map<String, dynamic>.from(jsonDecode(r['payload'] as String) as Map),
          createdAt: DateTime.parse(r['created_at'] as String),
          attempts: r['attempts'] as int,
        ),
    ];
  }

  @override
  Future<void> remove(int id) async => (await _database).delete('outbox', where: 'id = ?', whereArgs: [id]);

  @override
  Future<void> bumpAttempts(int id) async =>
      (await _database).rawUpdate('UPDATE outbox SET attempts = attempts + 1 WHERE id = ?', [id]);

  @override
  Future<void> clear() async => (await _database).delete('outbox');
}
