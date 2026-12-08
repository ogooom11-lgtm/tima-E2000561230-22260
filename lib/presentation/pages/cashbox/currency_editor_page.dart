import 'package:drift/drift.dart' as drift;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/storage/app_database.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/currency_catalog.dart';
import '../../../core/utils/currency_denoms.dart';
import '../../widgets/app_ui.dart';
import '../../widgets/denom_picker.dart';

/// صفحة إضافة/تعديل العملة — تصميم أنيق واضح يُستخدم من الإعدادات
/// ومن الصندوق، بدل الحوارات المزدحمة.
///
/// تُحفظ الفئات ضمن اسم العملة بصيغة `الاسم|100, 50, 10` المعتمدة.
class CurrencyEditorPage extends StatefulWidget {
  final AppDatabase db;

  /// عند وجود قيمة تصبح الصفحة في وضع التعديل.
  final Currency? currency;

  const CurrencyEditorPage({super.key, required this.db, this.currency});

  @override
  State<CurrencyEditorPage> createState() => _CurrencyEditorPageState();
}

class _CurrencyEditorPageState extends State<CurrencyEditorPage> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _codeController;
  late final TextEditingController _nameController;
  late final TextEditingController _rateController;
  String _denoms = '';
  bool _saving = false;

  bool get _isEdit => widget.currency != null;

  @override
  void initState() {
    super.initState();
    final c = widget.currency;
    String initialName = '';
    String initialDenoms = '';
    if (c != null) {
      final name = c.name ?? '';
      final parts = name.split('|');
      initialName = parts.first;
      if (parts.length > 1) initialDenoms = parts[1];
    }
    _codeController = TextEditingController(text: c?.code ?? '');
    _nameController = TextEditingController(text: initialName);
    _rateController = TextEditingController(text: (c?.rate ?? 1.0).toString());
    _denoms = initialDenoms;
    // اقتراح فئات الرمز المعروف فوراً عند الإضافة.
    if (!_isEdit) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _applySpec(_codeController.text));
    }
  }

  @override
  void dispose() {
    _codeController.dispose();
    _nameController.dispose();
    _rateController.dispose();
    super.dispose();
  }

  /// يعبّئ الاسم والفئات تلقائياً من سجلّ العملات عند كتابة رمز معروف.
  void _applySpec(String code) {
    final spec = currencySpecForCode(code.trim().toUpperCase());
    if (spec == null || !mounted) return;
    setState(() {
      if (_nameController.text.trim().isEmpty) {
        _nameController.text = spec.name;
      }
      _denoms = spec.denomsText;
    });
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _saving = true);
    try {
      final code = _codeController.text.trim().toUpperCase();
      final name = _nameController.text.trim();
      final rate = double.parse(_rateController.text.trim());
      final denoms = _denoms.trim().isEmpty
          ? CurrencyDenoms.defaultsTextForCode(code)
          : _denoms.trim();
      final combined = '$name|$denoms';

      if (_isEdit) {
        await widget.db.updateCurrency(
          widget.currency!.id,
          CurrenciesCompanion(
            code: drift.Value(code),
            name: drift.Value(combined),
            rate: drift.Value(rate),
          ),
        );
      } else {
        await widget.db.insertCurrency(
          CurrenciesCompanion.insert(
            code: code,
            name: drift.Value(combined),
            rate: drift.Value(rate),
          ),
        );
      }

      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            _isEdit ? 'تم تعديل العملة بنجاح' : 'تمت إضافة العملة بنجاح',
          ),
          backgroundColor: AppColors.success,
        ),
      );
      Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('تعذر الحفظ: $e'), backgroundColor: AppColors.error),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: timaMaybeAppBar(
        context,
        title: _isEdit ? 'تعديل عملة' : 'إضافة عملة',
      ),
      body: TimaPageBackground(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(AppDims.pagePadding),
            child: TimaContentWidth(
              child: Form(
                key: _formKey,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    TimaHeaderPanel(
                      icon: _isEdit
                          ? Icons.edit_rounded
                          : Icons.add_card_rounded,
                      title: _isEdit
                          ? 'تعديل بيانات العملة'
                          : 'إضافة عملة جديدة',
                      subtitle:
                          'حدّد الرمز والاسم وسعر الصرف، ثم انتقِ الفئات الورقية بالنقر',
                    ),
                    const SizedBox(height: AppDims.sectionGap),

                    // ---- البيانات الأساسية ----
                    TimaPanel(
                      padding: const EdgeInsets.all(18),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          const TimaSectionTitle(
                            icon: Icons.info_outline_rounded,
                            title: 'بيانات العملة',
                          ),
                          const SizedBox(height: 14),
                          LayoutBuilder(
                            builder: (context, constraints) {
                              final wide = constraints.maxWidth >= 640;
                              final codeField = TextFormField(
                                controller: _codeController,
                                textCapitalization:
                                    TextCapitalization.characters,
                                inputFormatters: [
                                  UpperCaseTextFormatter(),
                                  FilteringTextInputFormatter.allow(
                                    RegExp(r'[A-Za-z]'),
                                  ),
                                  LengthLimitingTextInputFormatter(5),
                                ],
                                onChanged: _applySpec,
                                decoration: const InputDecoration(
                                  labelText: 'رمز العملة',
                                  hintText: 'USD, SYP, TRY…',
                                  prefixIcon: Icon(Icons.flag_rounded),
                                ),
                                validator: (v) =>
                                    v == null || v.trim().isEmpty
                                    ? 'مطلوب'
                                    : null,
                              );
                              final nameField = TextFormField(
                                controller: _nameController,
                                decoration: const InputDecoration(
                                  labelText: 'الاسم بالعربية',
                                  hintText: 'مثال: الدولار الأمريكي',
                                  prefixIcon: Icon(Icons.badge_outlined),
                                ),
                                validator: (v) =>
                                    v == null || v.trim().isEmpty
                                    ? 'مطلوب'
                                    : null,
                              );
                              final rateField = TextFormField(
                                controller: _rateController,
                                keyboardType:
                                    const TextInputType.numberWithOptions(
                                      decimal: true,
                                    ),
                                decoration: const InputDecoration(
                                  labelText: 'سعر الصرف الافتراضي',
                                  prefixIcon: Icon(Icons.trending_up_rounded),
                                ),
                                validator: (v) =>
                                    v == null || double.tryParse(v) == null
                                    ? 'أدخل رقماً صالحاً'
                                    : null,
                              );
                              if (!wide) {
                                return Column(
                                  children: [
                                    codeField,
                                    const SizedBox(height: 12),
                                    nameField,
                                    const SizedBox(height: 12),
                                    rateField,
                                  ],
                                );
                              }
                              return Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Expanded(child: codeField),
                                  const SizedBox(width: 12),
                                  Expanded(flex: 2, child: nameField),
                                  const SizedBox(width: 12),
                                  Expanded(child: rateField),
                                ],
                              );
                            },
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),

                    // ---- الفئات الورقية ----
                    TimaPanel(
                      padding: const EdgeInsets.all(18),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          const TimaSectionTitle(
                            icon: Icons.grid_view_rounded,
                            title: 'الفئات الورقية',
                            subtitle:
                                'انتقِ الفئات المتداولة بالنقر، أو أضف فئة مخصصة',
                          ),
                          const SizedBox(height: 14),
                          DenomPicker(
                            code: _codeController.text,
                            value: _denoms,
                            onChanged: (v) => setState(() => _denoms = v),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: AppDims.sectionGap),

                    // ---- الأزرار ----
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: _saving
                                ? null
                                : () => Navigator.pop(context, false),
                            icon: const Icon(Icons.close_rounded, size: 18),
                            label: const Text('إلغاء'),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          flex: 2,
                          child: FilledButton.icon(
                            onPressed: _saving ? null : _save,
                            icon: _saving
                                ? const SizedBox(
                                    width: 18,
                                    height: 18,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  )
                                : const Icon(Icons.save_rounded, size: 18),
                            label: Text(
                              _isEdit ? 'حفظ التعديلات' : 'إضافة العملة',
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// يحوّل النص المكتوب إلى أحرف لاتينية كبيرة (رمز العملة).
class UpperCaseTextFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    return TextEditingValue(
      text: newValue.text.toUpperCase(),
      selection: newValue.selection,
    );
  }
}
