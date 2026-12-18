import 'package:drift/drift.dart';
import 'app_database.dart';

class SupportRepository {
  final AppDatabase db;
  SupportRepository(this.db);

  Future<void> initialize() async {
    await db.customStatement('''
      CREATE TABLE IF NOT EXISTS support_requests (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        office TEXT NOT NULL,
        employee TEXT NOT NULL,
        category TEXT NOT NULL,
        subject TEXT NOT NULL,
        description TEXT NOT NULL,
        created_at INTEGER NOT NULL,
        sent_at INTEGER,
        telegram_message_id INTEGER
      )
    ''');
    await db.customStatement('''
      CREATE TABLE IF NOT EXISTS support_revisions (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        request_id INTEGER NOT NULL REFERENCES support_requests(id),
        description TEXT NOT NULL,
        edited_at INTEGER NOT NULL
      )
    ''');
  }

  Future<void> initializeAttachments() async {
    await initialize();
    await db.customStatement('CREATE TABLE IF NOT EXISTS support_attachments (id INTEGER PRIMARY KEY AUTOINCREMENT, request_id INTEGER NOT NULL, path TEXT NOT NULL, sent INTEGER NOT NULL DEFAULT 0)');
  }

  Future<void> addAttachment(int id, String path) async {
    await initializeAttachments();
    await db.customStatement('INSERT INTO support_attachments (request_id,path) VALUES (?,?)', [id,path]);
  }

  Future<List<Map<String,dynamic>>> pendingAttachments(int id) async {
    await initializeAttachments();
    final rows = await db.customSelect('SELECT * FROM support_attachments WHERE request_id=? AND sent=0', variables: [Variable(id)]).get();
    return rows.map((r) => r.data).toList();
  }

  Future<void> markAttachmentSent(int id) async {
    await db.customStatement('UPDATE support_attachments SET sent=1 WHERE id=?', [id]);
  }

  Future<void> recordMessage(int id, int messageId) async {
    await db.customStatement('UPDATE support_requests SET telegram_message_id=? WHERE id=?', [messageId,id]);
  }

  Future<int> create({required String office, required String employee,
      required String category, required String subject, required String description}) async {
    await initialize();
    return db.customInsert(
      'INSERT INTO support_requests (office,employee,category,subject,description,created_at) VALUES (?,?,?,?,?,?)',
      variables: [Variable(office), Variable(employee), Variable(category), Variable(subject),
        Variable(description), Variable(DateTime.now().toUtc().millisecondsSinceEpoch)],
    );
  }

  Future<List<Map<String, dynamic>>> history() async {
    await initialize();
    final rows = await db.customSelect('SELECT * FROM support_requests ORDER BY id DESC').get();
    return rows.map((row) => row.data).toList();
  }

  Future<void> markSent(int id, int messageId) async {
    await db.customStatement(
      'UPDATE support_requests SET sent_at=?, telegram_message_id=? WHERE id=? AND sent_at IS NULL',
      [DateTime.now().toUtc().millisecondsSinceEpoch, messageId, id],
    );
  }

  Future<void> initializeRevisionQueue() async {
    await initialize();
    await db.customStatement('CREATE TABLE IF NOT EXISTS support_revision_queue (id INTEGER PRIMARY KEY AUTOINCREMENT, request_id INTEGER NOT NULL, description TEXT NOT NULL, edited_at INTEGER NOT NULL, sent INTEGER NOT NULL DEFAULT 0)');
  }

  Future<List<Map<String,dynamic>>> pendingRevisions() async {
    await initializeRevisionQueue();
    final rows = await db.customSelect('SELECT q.*, r.office, r.employee FROM support_revision_queue q JOIN support_requests r ON r.id=q.request_id WHERE q.sent=0 ORDER BY q.id').get();
    return rows.map((r) => r.data).toList();
  }

  Future<void> markRevisionSent(int id) async {
    await db.customStatement('UPDATE support_revision_queue SET sent=1 WHERE id=?', [id]);
  }

  Future<void> revise(int id, String description) async {
    await initializeRevisionQueue();
    await db.transaction(() async {
      final row = await db.customSelect('SELECT sent_at, description FROM support_requests WHERE id=?',
        variables: [Variable(id)]).getSingle();
      final sent = row.data['sent_at'] as int?;
      final now = DateTime.now().toUtc().millisecondsSinceEpoch;
      if (sent == null || now < sent || now - sent >= const Duration(hours: 2).inMilliseconds) {
        throw StateError('انتهت مهلة تعديل الطلب أو لم يتم إرساله');
      }
      await db.customStatement('INSERT INTO support_revisions (request_id,description,edited_at) VALUES (?,?,?)',
        [id, row.data['description'], now]);
      await db.customStatement('UPDATE support_requests SET description=? WHERE id=?', [description, id]);
      await db.customStatement('INSERT INTO support_revision_queue (request_id,description,edited_at) VALUES (?,?,?)', [id,description,now]);
    });
  }
}
