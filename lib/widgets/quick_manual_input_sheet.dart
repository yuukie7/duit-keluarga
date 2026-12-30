import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../models/account_model.dart';
import '../models/category_model.dart';
import '../repositories/transaction_repository.dart';
import '../theme/app_theme.dart';

class QuickManualInputSheet extends StatefulWidget {
  final VoidCallback? onSaved;

  const QuickManualInputSheet({super.key, this.onSaved});

  static Future<void> show(BuildContext context, {VoidCallback? onSaved}) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (_) => QuickManualInputSheet(onSaved: onSaved),
    );
  }

  @override
  State<QuickManualInputSheet> createState() => _QuickManualInputSheetState();
}

class _QuickManualInputSheetState extends State<QuickManualInputSheet> {
  final TransactionRepository _repo = TransactionRepository();
  final TextEditingController _noteController = TextEditingController();
  final NumberFormat _currency = NumberFormat.currency(
    locale: 'id_ID',
    symbol: 'Rp ',
    decimalDigits: 0,
  );

  String _type = 'expense'; // expense | income | transfer
  String _rawAmount = '0';
  bool _isLoading = true;
  bool _isSaving = false;
  String? _error;

  List<AccountModel> _accounts = [];
  List<CategoryModel> _categories = [];
  String? _selectedAccountId;
  String? _selectedToAccountId;
  String? _selectedCategoryId;

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  @override
  void dispose() {
    _noteController.dispose();
    super.dispose();
  }

  Future<void> _loadData() async {
    try {
      final results = await Future.wait([
        _repo.getAccountsWithBalances(),
        _repo.getCategories(),
      ]);
      final accounts = (results[0] as List<AccountModel>)
          .where((a) => a.accountGroup == 'asset')
          .toList();
      final categories = results[1] as List<CategoryModel>;

      if (!mounted) return;
      setState(() {
        _accounts = accounts;
        _categories = categories;
        _selectedAccountId = accounts.isNotEmpty ? accounts.first.id : null;
        _selectedToAccountId = accounts.length > 1 ? accounts[1].id : null;
        _syncDefaultCategory();
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _error = 'Gagal memuat akun/kategori: $e';
      });
    }
  }

  void _syncDefaultCategory() {
    if (_type == 'transfer') {
      _selectedCategoryId = null;
      return;
    }
    final filtered = _categories.where((c) => c.type == _type).toList();
    if (filtered.isEmpty) {
      _selectedCategoryId = null;
    } else if (!filtered.any((c) => c.id == _selectedCategoryId)) {
      _selectedCategoryId = filtered.first.id;
    }
  }

  int get _amountValue => int.tryParse(_rawAmount) ?? 0;

  void _appendKey(String key) {
    setState(() {
      if (key == 'C') {
        _rawAmount = '0';
      } else if (key == 'DEL') {
        _rawAmount = _rawAmount.length > 1
            ? _rawAmount.substring(0, _rawAmount.length - 1)
            : '0';
      } else {
        if (_rawAmount == '0') {
          _rawAmount = key == '000' ? '0' : key;
        } else if (_rawAmount.length < 11) {
          _rawAmount += key;
        }
      }
    });
  }

  Future<void> _saveTransaction() async {
    if (_amountValue <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Masukkan nominal lebih dari Rp 0.')),
      );
      return;
    }
    if (_selectedAccountId == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Pilih akun terlebih dahulu.')),
      );
      return;
    }
    if (_type == 'transfer' &&
        (_selectedToAccountId == null ||
            _selectedToAccountId == _selectedAccountId)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Akun tujuan transfer harus berbeda dari akun asal.'),
        ),
      );
      return;
    }

    setState(() => _isSaving = true);
    try {
      await _repo.addTransaction(
        type: _type,
        amount: _amountValue,
        accountId: _selectedAccountId!,
        toAccountId: _type == 'transfer' ? _selectedToAccountId : null,
        categoryId: _type == 'transfer' ? null : _selectedCategoryId,
        note: _noteController.text.trim().isEmpty
            ? null
            : _noteController.text.trim(),
        transactionDate: DateTime.now(),
        inputMethod: 'manual',
        confidence: 1.0,
        status: 'confirmed',
      );

      if (!mounted) return;
      Navigator.pop(context);
      widget.onSaved?.call();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: AppTheme.primary,
          content: Text(
            'Tersimpan: ${_currency.format(_amountValue)}',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: AppTheme.expenseColor,
          content: Text('Gagal menyimpan: $e'),
        ),
      );
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final activeCategories =
        _categories.where((c) => c.type == _type).toList();
    final typeColor = _type == 'income'
        ? AppTheme.incomeColor
        : (_type == 'transfer'
            ? AppTheme.transferColor
            : AppTheme.expenseColor);

    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          16,
          12,
          16,
          MediaQuery.of(context).viewInsets.bottom + 16,
        ),
        child: _isLoading
            ? const SizedBox(
                height: 220,
                child: Center(
                  child: CircularProgressIndicator(color: AppTheme.primary),
                ),
              )
            : _error != null
                ? SizedBox(
                    height: 180,
                    child: Center(
                      child: Text(
                        _error!,
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: AppTheme.expenseColor),
                      ),
                    ),
                  )
                : SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 40,
                          height: 4,
                          margin: const EdgeInsets.only(bottom: 14),
                          decoration: BoxDecoration(
                            color: const Color(0xFFCBD5E1),
                            borderRadius: BorderRadius.circular(4),
                          ),
                        ),
                        // Switch Jenis Transaksi
                        SegmentedButton<String>(
                          segments: const [
                            ButtonSegment(
                              value: 'expense',
                              label: Text('Keluar'),
                            ),
                            ButtonSegment(
                              value: 'income',
                              label: Text('Masuk'),
                            ),
                            ButtonSegment(
                              value: 'transfer',
                              label: Text('Transfer'),
                            ),
                          ],
                          selected: {_type},
                          onSelectionChanged: (sel) {
                            setState(() {
                              _type = sel.first;
                              _syncDefaultCategory();
                            });
                          },
                        ),
                        const SizedBox(height: 16),

                        // Tampilan Nominal Besar
                        Text(
                          _currency.format(_amountValue),
                          style: TextStyle(
                            fontSize: 34,
                            fontWeight: FontWeight.w800,
                            color: typeColor,
                            letterSpacing: -0.5,
                          ),
                        ),
                        const SizedBox(height: 14),

                        // Dropdown Akun
                        Row(
                          children: [
                            Expanded(
                              child: DropdownButtonFormField<String>(
                                initialValue: _selectedAccountId,
                                isExpanded: true,
                                decoration: InputDecoration(
                                  labelText: _type == 'transfer'
                                      ? 'Dari Akun'
                                      : 'Akun',
                                  isDense: true,
                                ),
                                items: _accounts
                                    .map(
                                      (a) => DropdownMenuItem(
                                        value: a.id,
                                        child: Text(
                                          a.name,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                    )
                                    .toList(),
                                onChanged: (val) =>
                                    setState(() => _selectedAccountId = val),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: _type == 'transfer'
                                  ? DropdownButtonFormField<String>(
                                      initialValue: _selectedToAccountId,
                                      isExpanded: true,
                                      decoration: const InputDecoration(
                                        labelText: 'Ke Akun',
                                        isDense: true,
                                      ),
                                      items: _accounts
                                          .map(
                                            (a) => DropdownMenuItem(
                                              value: a.id,
                                              child: Text(
                                                a.name,
                                                overflow: TextOverflow.ellipsis,
                                              ),
                                            ),
                                          )
                                          .toList(),
                                      onChanged: (val) => setState(
                                        () => _selectedToAccountId = val,
                                      ),
                                    )
                                  : DropdownButtonFormField<String>(
                                      initialValue: _selectedCategoryId,
                                      isExpanded: true,
                                      decoration: const InputDecoration(
                                        labelText: 'Kategori',
                                        isDense: true,
                                      ),
                                      items: activeCategories
                                          .map(
                                            (c) => DropdownMenuItem(
                                              value: c.id,
                                              child: Text(
                                                c.name,
                                                overflow: TextOverflow.ellipsis,
                                              ),
                                            ),
                                          )
                                          .toList(),
                                      onChanged: (val) => setState(
                                        () => _selectedCategoryId = val,
                                      ),
                                    ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),

                        // Catatan Opsional
                        TextField(
                          controller: _noteController,
                          decoration: const InputDecoration(
                            hintText: 'Catatan (opsional)...',
                            isDense: true,
                          ),
                        ),
                        const SizedBox(height: 12),

                        // Numpad Besar
                        GridView.count(
                          shrinkWrap: true,
                          physics: const NeverScrollableScrollPhysics(),
                          crossAxisCount: 3,
                          childAspectRatio: 2.3,
                          mainAxisSpacing: 8,
                          crossAxisSpacing: 8,
                          children: [
                            '1', '2', '3',
                            '4', '5', '6',
                            '7', '8', '9',
                            '000', '0', 'DEL',
                          ].map((key) {
                            return ElevatedButton(
                              onPressed: () => _appendKey(key),
                              style: ElevatedButton.styleFrom(
                                backgroundColor: AppTheme.background,
                                foregroundColor: AppTheme.textPrimary,
                                elevation: 0,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(12),
                                ),
                              ),
                              child: key == 'DEL'
                                  ? const Icon(Icons.backspace_outlined, size: 20)
                                  : Text(
                                      key,
                                      style: const TextStyle(
                                        fontSize: 18,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                            );
                          }).toList(),
                        ),
                        const SizedBox(height: 14),

                        // Tombol Simpan
                        SizedBox(
                          width: double.infinity,
                          child: ElevatedButton.icon(
                            onPressed: _isSaving ? null : _saveTransaction,
                            icon: _isSaving
                                ? const SizedBox(
                                    width: 18,
                                    height: 18,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: Colors.white,
                                    ),
                                  )
                                : const Icon(Icons.check_rounded),
                            label: Text(
                              _isSaving ? 'Menyimpan...' : 'Simpan Transaksi',
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
      ),
    );
  }
}
