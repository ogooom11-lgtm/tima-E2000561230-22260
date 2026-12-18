import 'dart:io';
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
      subject.clear();
      details.clear();
      final service = SupportTelegramService(
        token: const String.fromEnvironment('FINAXIS_SUPPORT_BOT_TOKEN'),
        chatId: const String.fromEnvironment('FINAXIS_SUPPORT_CHAT_ID', defaultValue: '8597783492'),
      );
      final messageId = await service.sendText(
        'FinAxis Support #$id\nالمكتب: $office\nالموظف: ${widget.user.username}\nالنوع: $category\nالعنوان: $title\n$description');
      await repo.markSent(id, messageId);
      for (final file in attachments) {
        await service.sendAttachment(file, replyTo: messageId);
      }
      attachments.clear();
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تم إرسال الطلب')));
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تعذر إكمال الإرسال. تحقق من سجل الطلبات.')));
    } finally {
      if (mounted) setState(() { busy = false; history = repo.history(); });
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
      await SupportTelegramService(
        token: const String.fromEnvironment('FINAXIS_SUPPORT_BOT_TOKEN'),
        chatId: const String.fromEnvironment('FINAXIS_SUPPORT_CHAT_ID', defaultValue: '8597783492'),
      ).sendText('FinAxis Support #${row['id']} — تعديل الطلب\nالمكتب: ${row['office']}\nالموظف: ${row['employee']}\n$revised');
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
      const Divider(height: 40),
      Text('سجل الطلبات', style: Theme.of(context).textTheme.titleLarge),
      FutureBuilder<List<Map<String, dynamic>>>(
        future: history,
        builder: (context, snapshot) {
          if (snapshot.hasError) return const Text('تعذر تحميل السجل');
          if (!snapshot.hasData) return const LinearProgressIndicator();
          return Column(children: snapshot.data!.map((row) => Card(child: ListTile(
            trailing: canEdit(row) ? IconButton(icon: const Icon(Icons.edit_outlined), tooltip: 'تعديل الطلب', onPressed: busy ? null : () => editRequest(row)) : null,
            title: Text('#${row['id']} — ${row['subject']}'),
            subtitle: Text('${row['description']}\n${row['sent_at'] == null ? 'لم يرسل' : 'تم الإرسال'}'),
          ))).toList());
        },
      ),
    ]),
  );
}
