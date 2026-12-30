import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import '../models/account_model.dart';
import '../models/category_model.dart';
import '../theme/app_theme.dart';

class EditableTransactionDraft {
  final String type; // 'income' | 'expense' | 'transfer'
  final int amount;
  final String? accountId;
  final String? toAccountId;
  final String? categoryId;
  final DateTime date;
  final String? merchant;
  final String? note;

  const EditableTransactionDraft({
    required this.type,
    required this.amount,
    this.accountId,
    this.toAccountId,
    this.categoryId,
    required this.date,
    this.merchant,
    this.note,
  });
}

Future<EditableTransactionDraft?> showEditTransactionSheet(
  BuildContext context, {
  required EditableTransactionDraft initial,
  required List<AccountModel> accounts,
  required List<CategoryModel> categories,
  String title = 'Ubah Transaksi',
  String submitLabel = 'Simpan Perubahan',
}) {
  return showModalBottomSheet<EditableTransactionDraft>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.white,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
    ),
    builder: (_) => _EditTransactionSheet(
      initial: initial,
      accounts: accounts,
      categories: categories,
      title: title,
      submitLabel: submitLabel,
    ),
  );
}

class _EditTransactionSheet extends StatefulWidget {
  final EditableTransactionDraft initial;
  final List<AccountModel> accounts;
  final List<CategoryModel> categories;
  final String title;
  final String submitLabel;

  const _EditTransactionSheet({
    required this.initial,
    required this.accounts,
    required this.categories,
    required this.title,
    required this.submitLabel,
  });

  @override
  State<_EditTransactionSheet> createState() => _EditTransactionSheetState();
}

class _EditTransactionSheetState extends State<_EditTransactionSheet> {
  final NumberFormat _decimal = NumberFormat.decimalPattern('id_ID');

  late String _type;
  late DateTime _selectedDate;
  String? _accountId;
  String? _toAccountId;
  String? _categoryId;

  late final TextEditingController _amountController;
  late final TextEditingController _merchantController;
  late final TextEditingController _noteController;

  @override
  void initState() {
    super.initState();
    _type = widget.initial.type;
    _selectedDate = widget.initial.date;
    _accountId = widget.initial.accountId ??
        (widget.accounts.isNotEmpty ? widget.accounts.first.id : null);
    _toAccountId = widget.initial.toAccountId;
    _categoryId = widget.initial.categoryId;

    _amountController = TextEditingController(
      text: widget.initial.amount > 0
          ? _decimal.format(widget.initial.amount)
          : '',
    );
    _merchantController = TextEditingController(
      text: widget.initial.merchant ?? '',
    );
    _noteController = TextEditingController(
      text: widget.initial.note ?? '',
    );

    _ensureValidCategory();
  }

  @override
  void dispose() {
    _amountController.dispose();
    _merchantController.dispose();
    _noteController.dispose();
    super.dispose();
  }

  List<CategoryModel> get _filteredCategories =>
      widget.categories.where((c) => c.type == _type).toList();

  void _ensureValidCategory() {
    if (_type == 'transfer') {
      _categoryId = null;
      return;
    }
    final list = _filteredCategories;
    if (list.isEmpty) {
      _categoryId = null;
      return;
    }
    final exists = list.any((c) => c.id == _categoryId);
    if (!exists) {
      _categoryId = list.first.id;
    }
  }

  void _onAmountChanged(String raw) {
    final digits = raw.replaceAll(RegExp(r'[^0-9]'), '');
    final value = int.tryParse(digits) ?? 0;
    final formatted = value > 0 ? _decimal.format(value) : '';
    if (_amountController.text != formatted) {
      _amountController.value = TextEditingValue(
        text: formatted,
        selection: TextSelection.collapsed(offset: formatted.length),
      );
    }
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _selectedDate,
      firstDate: DateTime(2020),
      lastDate: DateTime.now().add(const Duration(days: 30)),
    );
    if (picked != null) {
      setState(() => _selectedDate = picked);
    }
  }

  void _submit() {
    final digits = _amountController.text.replaceAll(RegExp(r'[^0-9]'), '');
    final amount = int.tryParse(digits) ?? 0;
    if (amount <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          backgroundColor: AppTheme.expenseColor,
          content: Text('Nominal transaksi harus lebih dari 0.'),
        ),
      );
      return;
    }
    if (_type == 'transfer' &&
        (_toAccountId == null || _toAccountId == _accountId)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          backgroundColor: AppTheme.expenseColor,
          content: Text('Pilih akun tujuan yang berbeda untuk transfer.'),
        ),
      );
      return;
    }

    Navigator.pop(
      context,
      EditableTransactionDraft(
        type: _type,
        amount: amount,
        accountId: _accountId,
        toAccountId: _type == 'transfer' ? _toAccountId : null,
        categoryId: _type == 'transfer' ? null : _categoryId,
        date: _selectedDate,
        merchant: _merchantController.text.trim().isEmpty
            ? null
            : _merchantController.text.trim(),
        note: _noteController.text.trim().isEmpty
            ? null
            : _noteController.text.trim(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    final filteredCats = _filteredCategories;

    return Padding(
      padding: EdgeInsets.fromLTRB(16, 14, 16, 16 + bottomInset),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: const Color(0xFFCBD5E1),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 12),
            Text(
              widget.title,
              style: const TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w800,
                color: AppTheme.textPrimary,
              ),
            ),
            const SizedBox(height: 14),

            // Pilih Jenis Transaksi
            SegmentedButton<String>(
              segments: const [
                ButtonSegment(value: 'expense', label: Text('Keluar')),
                ButtonSegment(value: 'income', label: Text('Masuk')),
                ButtonSegment(value: 'transfer', label: Text('Transfer')),
              ],
              selected: {_type},
              onSelectionChanged: (sel) {
                setState(() {
                  _type = sel.first;
                  _ensureValidCategory();
                });
              },
            ),
            const SizedBox(height: 14),

            // Nominal
            TextField(
              controller: _amountController,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              onChanged: _onAmountChanged,
              decoration: const InputDecoration(
                labelText: 'Nominal',
                prefixText: 'Rp ',
              ),
              style: const TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 12),

            // Akun Sumber
            DropdownButtonFormField<String>(
              initialValue: widget.accounts.any((a) => a.id == _accountId)
                  ? _accountId
                  : null,
              decoration: InputDecoration(
                labelText:
                    _type == 'transfer' ? 'Dari Akun' : 'Akun / Dompet',
              ),
              items: widget.accounts
                  .map(
                    (a) => DropdownMenuItem(
                      value: a.id,
                      child: Text(a.name),
                    ),
                  )
                  .toList(),
              onChanged: (val) => setState(() => _accountId = val),
            ),
            const SizedBox(height: 12),

            // Akun Tujuan (Transfer) atau Kategori (Income/Expense)
            if (_type == 'transfer')
              DropdownButtonFormField<String>(
                initialValue: widget.accounts.any((a) => a.id == _toAccountId)
                    ? _toAccountId
                    : null,
                decoration: const InputDecoration(labelText: 'Ke Akun'),
                items: widget.accounts
                    .map(
                      (a) => DropdownMenuItem(
                        value: a.id,
                        child: Text(a.name),
                      ),
                    )
                    .toList(),
                onChanged: (val) => setState(() => _toAccountId = val),
              )
            else
              DropdownButtonFormField<String>(
                initialValue: filteredCats.any((c) => c.id == _categoryId)
                    ? _categoryId
                    : null,
                decoration: const InputDecoration(labelText: 'Kategori'),
                items: filteredCats
                    .map(
                      (c) => DropdownMenuItem(
                        value: c.id,
                        child: Text(c.name),
                      ),
                    )
                    .toList(),
                onChanged: (val) => setState(() => _categoryId = val),
              ),
            const SizedBox(height: 12),

            // Tanggal
            InkWell(
              onTap: _pickDate,
              borderRadius: BorderRadius.circular(12),
              child: InputDecorator(
                decoration: const InputDecoration(
                  labelText: 'Tanggal Transaksi',
                  suffixIcon: Icon(Icons.calendar_today_rounded, size: 18),
                ),
                child: Text(
                  DateFormat('d MMMM yyyy', 'id_ID').format(_selectedDate),
                ),
              ),
            ),
            const SizedBox(height: 12),

            // Merchant (Opsional)
            TextField(
              controller: _merchantController,
              decoration: const InputDecoration(
                labelText: 'Merchant / Toko (opsional)',
              ),
            ),
            const SizedBox(height: 12),

            // Catatan (Opsional)
            TextField(
              controller: _noteController,
              decoration: const InputDecoration(
                labelText: 'Catatan (opsional)',
              ),
            ),
            const SizedBox(height: 18),

            // Tombol Simpan
            SizedBox(
              width: double.infinity,
              child: ElevatedButton.icon(
                onPressed: _submit,
                icon: const Icon(Icons.check_rounded),
                label: Text(widget.submitLabel),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
