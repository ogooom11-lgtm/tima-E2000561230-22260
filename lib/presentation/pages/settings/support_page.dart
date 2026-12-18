import 'dart:io';
import 'package:path_provider/path_provider.dart';
import 'package:path/path.dart' as p;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import '../../../core/storage/app_database.dart';
import '../../../core/storage/device_settings.dart';
import '../../../core/storage/support_repository.dart';
import '../../../core/services/support_telegram_service.dart';

class SupportPage extends StatefulWidget {
  final AppDatabase db;
  final User user;
  const SupportPage({super.key, required this.db, required this.user});
  @override
  State<SupportPage> createState() => _SupportPageState();
}

class _SupportPageState extends State<SupportPage> {
  late final repo = SupportRepository(widget.db);
  late Future<List<Map<String, dynamic>>> history = repo.history();
  final subject = TextEditingController();
  final details = TextEditingController();
  String category = 'بلاغ عن خطأ';
  bool busy = false;
  final List<File> attachments = [];

  Future<void> pickAttachments() async {
    final result = await FilePicker.platform.pickFiles(allowMultiple: true);
    if (!mounted || result == null || busy) return;
    setState(() {
      for (final item in result.files) {
        if (item.path != null && item.size <= 49 * 1024 * 1024 && !attachments.any((f) => f.path == item.path)) {
          attachments.add(File(item.path!));
        }
      }
    });
  }

  @override
  void dispose() {
    subject.dispose();
    details.dispose();
    super.dispose();
  }

  Future<void> submit() async {
    if (busy || subject.text.trim().isEmpty || details.text.trim().isEmpty) return;
    setState(() => busy = true);
    try {
      final office = await DeviceSettings.officeName() ?? 'غير محدد';
      final title = subject.text.trim();
      final description = details.text.trim();
      final id = await repo.create(office: office, employee: widget.user.username,
        category: category, subject: title, description: description);
      final root = await getApplicationSupportDirectory();
      final dir = await Directory(p.join(root.path, 'support', '$id')).create(recursive: true);
      for (var i = 0; i < attachments.length; i++) {
        final file = attachments[i];
        final copy = await file.copy(p.join(dir.path, '${i}_${p.basename(file.path)}'));
        await repo.addAttachment(id, copy.path);
      }
      if (mounted) {
        subject.clear();
        details.clear();
        attachments.clear();
      }
      final row = (await repo.history()).firstWhere((r) => r['id'] == id);
      await deliver(row);
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تم إرسال الطلب')));
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تعذر إكمال الإرسال. تحقق من سجل الطلبات.')));
    } finally {
      if (mounted) setState(() { busy = false; history = repo.history(); });
    }
  }

  Future<void> deliver(Map<String,dynamic> row) async {
    final id = row['id'] as int;
    final service = SupportTelegramService(
      token: (Platform.environment['FINAXIS_SUPPORT_BOT_TOKEN'] ?? '').trim(),
      chatId: (Platform.environment['FINAXIS_SUPPORT_CHAT_ID'] ?? '8597783492').trim(),
    );
    var messageId = row['telegram_message_id'] as int?;
    if (messageId == null) {
      messageId = await service.sendText('FinAxis Support #$id\nالإصدار: 1.0.0\nالمكتب: ${row['office']}\nالموظف: ${row['employee']}\nالنوع: ${row['category']}\nالعنوان: ${row['subject']}\n${row['description']}');
      await repo.recordMessage(id, messageId);
    }
    for (final item in await repo.pendingAttachments(id)) {
      await service.sendAttachment(File(item['path'] as String), replyTo: messageId);
      await repo.markAttachmentSent(item['id'] as int);
    }
    await repo.markSent(id, messageId);
  }

  Future<void> retry(Map<String,dynamic> row) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await deliver(row);
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تم إرسال الطلب')));
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('لا يزال الطلب بانتظار الإرسال')));
    } finally {
      if (mounted) setState(() { busy = false; history = repo.history(); });
    }
  }

  Future<void> flushRevisions() async {
    final service = SupportTelegramService(
      token: (Platform.environment['FINAXIS_SUPPORT_BOT_TOKEN'] ?? '').trim(),
      chatId: (Platform.environment['FINAXIS_SUPPORT_CHAT_ID'] ?? '8597783492').trim(),
    );
    for (final row in await repo.pendingRevisions()) {
      await service.sendText('FinAxis Support #${row['request_id']} — تعديل #${row['id']}\nالمكتب: ${row['office']}\nالموظف: ${row['employee']}\n${row['description']}');
      await repo.markRevisionSent(row['id'] as int);
    }
  }

  Future<void> retryRevisions() async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await flushRevisions();
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('لا توجد تعديلات معلقة')));
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تعذر إرسال بعض التعديلات، حاول مجدداً')));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  bool canEdit(Map<String, dynamic> row) {
    final sent = row['sent_at'] as int?;
    final elapsed = sent == null ? -1 : DateTime.now().toUtc().millisecondsSinceEpoch - sent;
    return row['employee'] == widget.user.username &&
        elapsed >= 0 && elapsed < const Duration(hours: 2).inMilliseconds;
  }

  Future<void> editRequest(Map<String, dynamic> row) async {
    if (busy || !canEdit(row)) return;
    final controller = TextEditingController(text: row['description'] as String);
    final revised = await showDialog<String>(context: context, builder: (ctx) => AlertDialog(
      title: const Text('تعديل تفاصيل الطلب'),
      content: TextField(controller: controller, minLines: 3, maxLines: 8, maxLength: 2500),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
        FilledButton(onPressed: () => Navigator.pop(ctx, controller.text.trim()), child: const Text('حفظ وإبلاغ الدعم')),
      ],
    ));
    controller.dispose();
    if (!mounted || revised == null || revised.isEmpty || !canEdit(row)) return;
    setState(() => busy = true);
    try {
      await repo.revise(row['id'] as int, revised);
      await flushRevisions();
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تم حفظ التعديل وإبلاغ الدعم')));
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تعذر إكمال التعديل أو إبلاغ الدعم. راجع السجل.')));
    } finally {
      if (mounted) setState(() { busy = false; history = repo.history(); });
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('الدعم والملاحظات')),
    body: ListView(padding: const EdgeInsets.all(24), children: [
      Text('FinAxis Support', style: Theme.of(context).textTheme.headlineSmall),
      const SizedBox(height: 16),
      DropdownButtonFormField<String>(
        value: category,
        items: ['بلاغ عن خطأ', 'اقتراح تطوير', 'طلب مساعدة', 'ملاحظة عامة']
          .map((s) => DropdownMenuItem(value: s, child: Text(s))).toList(),
        onChanged: busy ? null : (s) => setState(() => category = s!),
      ),
      const SizedBox(height: 12),
      TextField(controller: subject, enabled: !busy, maxLength: 120, decoration: const InputDecoration(labelText: 'عنوان الطلب')),
      TextField(controller: details, enabled: !busy, maxLength: 2500, minLines: 4, maxLines: 8, decoration: const InputDecoration(labelText: 'شرح التفاصيل')),
      OutlinedButton.icon(
        onPressed: busy ? null : pickAttachments,
        icon: const Icon(Icons.attach_file),
        label: const Text('إضافة صور أو فيديو أو ملفات'),
      ),
      const Text('الحد الأقصى لكل ملف: 49 MiB'),
      ...attachments.map((file) => ListTile(
        leading: const Icon(Icons.insert_drive_file_outlined),
        title: Text(file.uri.pathSegments.last),
        trailing: IconButton(icon: const Icon(Icons.close),
          onPressed: busy ? null : () => setState(() => attachments.remove(file))),
      )),
      const Text('سيتم إرسال اسم المكتب والموظف مع الطلب إلى الدعم الفني.'),
      const SizedBox(height: 12),
      FilledButton(onPressed: busy ? null : submit, child: Text(busy ? 'جارٍ الإرسال...' : 'إرسال الطلب')),
      OutlinedButton.icon(onPressed: busy ? null : retryRevisions, icon: const Icon(Icons.sync), label: const Text('إعادة إرسال التعديلات المعلقة')),
      const Divider(height: 40),
      Text('سجل الطلبات', style: Theme.of(context).textTheme.titleLarge),
      FutureBuilder<List<Map<String, dynamic>>>(
        future: history,
        builder: (context, snapshot) {
          if (snapshot.hasError) return const Text('تعذر تحميل السجل');
          if (!snapshot.hasData) return const LinearProgressIndicator();
          return Column(children: snapshot.data!.map((row) => Card(child: ListTile(
            trailing: row['sent_at'] == null ? IconButton(icon: const Icon(Icons.refresh), tooltip: 'إعادة الإرسال', onPressed: busy ? null : () => retry(row)) : canEdit(row) ? IconButton(icon: const Icon(Icons.edit_outlined), tooltip: 'تعديل الطلب', onPressed: busy ? null : () => editRequest(row)) : null,
            title: Text('#${row['id']} — ${row['subject']}'),
            subtitle: Text('${row['description']}\n${row['sent_at'] == null ? 'لم يرسل' : 'تم الإرسال'}'),
          ))).toList());
        },
      ),
    ]),
  );
}
