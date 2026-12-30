import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../../models/account_model.dart';
import '../../models/category_model.dart';
import '../../models/transaction_model.dart';
import '../../repositories/transaction_repository.dart';
import '../../theme/app_theme.dart';
import '../../widgets/edit_transaction_sheet.dart';
import '../../widgets/receipt_preview_dialog.dart';

class HistoryPage extends StatefulWidget {
  const HistoryPage({super.key});

  @override
  State<HistoryPage> createState() => _HistoryPageState();
}

class _HistoryPageState extends State<HistoryPage> {
  Future<void> _editTransaction(TransactionModel tx) async {
    final edited = await showEditTransactionSheet(
      context,
      title: 'Edit Transaksi',
      submitLabel: 'Simpan Perubahan',
      accounts: _accounts,
      categories: _categories,
      initial: EditableTransactionDraft(
        type: tx.type,
        amount: tx.amount,
        accountId: tx.accountId,
        toAccountId: tx.toAccountId,
        categoryId: tx.categoryId,
        date: tx.transactionDate,
        merchant: tx.merchant,
        note: tx.note,
      ),
    );
    if (edited == null) return;

    try {
      await _repo.updateTransaction(
        id: tx.id,
        type: edited.type,
        amount: edited.amount,
        accountId: edited.accountId ?? tx.accountId,
        toAccountId: edited.toAccountId,
        categoryId: edited.categoryId,
        transactionDate: edited.date,
        merchant: edited.merchant,
        note: edited.note,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          backgroundColor: AppTheme.primary,
          content: Text('Transaksi berhasil diperbarui.'),
        ),
      );
      await _loadInitialData();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: AppTheme.expenseColor,
          content: Text('Gagal memperbarui transaksi: $e'),
        ),
      );
    }
  }

  final TransactionRepository _repo = TransactionRepository();
  final TextEditingController _searchController = TextEditingController();
  final NumberFormat _currency = NumberFormat.currency(
    locale: 'id_ID',
    symbol: 'Rp ',
    decimalDigits: 0,
  );

  bool _isLoading = true;
  String? _errorMessage;

  List<TransactionModel> _transactions = [];
  List<AccountModel> _accounts = [];
  List<CategoryModel> _categories = [];

  // Filter state
  String _searchQuery = '';
  String? _selectedType; // null = semua | expense | income | transfer
  String? _selectedAccountId;
  String? _selectedCategoryId;
  DateTimeRange? _selectedDateRange;

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    _selectedDateRange = DateTimeRange(
      start: DateTime(now.year, now.month, 1),
      end: DateTime(now.year, now.month + 1, 0),
    );
    _loadInitialData();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _loadInitialData() async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      final results = await Future.wait([
        _repo.getAccountsWithBalances(),
        _repo.getCategories(),
        _repo.getTransactions(
          startDate: _selectedDateRange?.start,
          endDate: _selectedDateRange?.end,
          type: _selectedType,
          accountId: _selectedAccountId,
          categoryId: _selectedCategoryId,
          limit: 300,
        ),
      ]);

      if (!mounted) return;
      setState(() {
        _accounts = results[0] as List<AccountModel>;
        _categories = results[1] as List<CategoryModel>;
        _transactions = results[2] as List<TransactionModel>;
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _errorMessage = 'Gagal memuat riwayat transaksi: $e';
      });
    }
  }

  Future<void> _reloadTransactions() async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      final txs = await _repo.getTransactions(
        startDate: _selectedDateRange?.start,
        endDate: _selectedDateRange?.end,
        type: _selectedType,
        accountId: _selectedAccountId,
        categoryId: _selectedCategoryId,
        limit: 300,
      );

      if (!mounted) return;
      setState(() {
        _transactions = txs;
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _errorMessage = 'Gagal memuat transaksi: $e';
      });
    }
  }

  List<TransactionModel> get _filteredTransactions {
    final q = _searchQuery.trim().toLowerCase();
    if (q.isEmpty) return _transactions;

    return _transactions.where((tx) {
      final merchant = (tx.merchant ?? '').toLowerCase();
      final note = (tx.note ?? '').toLowerCase();
      final category = (tx.categoryName ?? '').toLowerCase();
      final account = (tx.accountName ?? '').toLowerCase();
      final toAccount = (tx.toAccountName ?? '').toLowerCase();

      return merchant.contains(q) ||
          note.contains(q) ||
          category.contains(q) ||
          account.contains(q) ||
          toAccount.contains(q);
    }).toList();
  }

  int get _activeFilterCount {
    int count = 0;
    if (_selectedType != null) count++;
    if (_selectedAccountId != null) count++;
    if (_selectedCategoryId != null) count++;
    return count;
  }

  String? _resolveReceiptRef(TransactionModel tx) {
    final att = tx.attachmentUrl?.trim();
    if (att != null && att.isNotEmpty) return att;
    final path = tx.receiptPath?.trim();
    if (path != null && path.isNotEmpty) return path;
    return null;
  }

  Future<void> _deleteTransaction(TransactionModel tx) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Hapus Transaksi?'),
        content: Text(
          'Hapus transaksi ${_currency.format(tx.amount)} (${tx.categoryName ?? tx.merchant ?? tx.type})?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Batal'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.expenseColor,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Hapus'),
          ),
        ],
      ),
    );

    if (confirm != true) return;

    try {
      final receiptRef = _resolveReceiptRef(tx);
      await _repo.deleteTransaction(tx.id);
      if (receiptRef != null) {
        try {
          await _repo.deleteReceiptFile(receiptRef);
        } catch (_) {}
      }
      if (!mounted) return;
      setState(() {
        _transactions.removeWhere((item) => item.id == tx.id);
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Transaksi berhasil dihapus.'),
          backgroundColor: AppTheme.primary,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Gagal menghapus transaksi: $e'),
          backgroundColor: AppTheme.expenseColor,
        ),
      );
    }
  }

  void _showFilterSheet() {
    String? tempType = _selectedType;
    String? tempAccountId = _selectedAccountId;
    String? tempCategoryId = _selectedCategoryId;
    DateTimeRange? tempRange = _selectedDateRange;

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (sheetContext) => StatefulBuilder(
        builder: (context, setSheetState) {
          final filteredCategories = tempType == null || tempType == 'transfer'
              ? _categories
              : _categories.where((c) => c.type == tempType).toList();

          final rangeLabel = tempRange == null
              ? 'Semua Waktu'
              : '${DateFormat('d MMM', 'id_ID').format(tempRange!.start)} - ${DateFormat('d MMM yyyy', 'id_ID').format(tempRange!.end)}';

          return SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Center(
                      child: Container(
                        width: 40,
                        height: 4,
                        margin: const EdgeInsets.only(bottom: 14),
                        decoration: BoxDecoration(
                          color: const Color(0xFFCBD5E1),
                          borderRadius: BorderRadius.circular(4),
                        ),
                      ),
                    ),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text(
                          'Filter Transaksi',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w700,
                            color: AppTheme.textPrimary,
                          ),
                        ),
                        TextButton(
                          onPressed: () {
                            setSheetState(() {
                              tempType = null;
                              tempAccountId = null;
                              tempCategoryId = null;
                              tempRange = null;
                            });
                          },
                          child: const Text('Reset'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),

                    // Rentang Tanggal
                    const Text(
                      'Rentang Tanggal',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: AppTheme.textSecondary,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        ActionChip(
                          label: const Text('Bulan Ini'),
                          onPressed: () {
                            final now = DateTime.now();
                            setSheetState(() {
                              tempRange = DateTimeRange(
                                start: DateTime(now.year, now.month, 1),
                                end: DateTime(now.year, now.month + 1, 0),
                              );
                            });
                          },
                        ),
                        ActionChip(
                          label: const Text('7 Hari'),
                          onPressed: () {
                            final now = DateTime.now();
                            setSheetState(() {
                              tempRange = DateTimeRange(
                                start: now.subtract(const Duration(days: 6)),
                                end: now,
                              );
                            });
                          },
                        ),
                        ActionChip(
                          label: const Text('Semua'),
                          onPressed: () => setSheetState(() => tempRange = null),
                        ),
                        OutlinedButton.icon(
                          onPressed: () async {
                            final picked = await showDateRangePicker(
                              context: context,
                              firstDate: DateTime(2020),
                              lastDate: DateTime.now()
                                  .add(const Duration(days: 365)),
                              initialDateRange: tempRange,
                            );
                            if (picked != null) {
                              setSheetState(() => tempRange = picked);
                            }
                          },
                          icon: const Icon(Icons.date_range_rounded, size: 16),
                          label: Text(rangeLabel),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),

                    // Jenis Transaksi
                    const Text(
                      'Jenis Transaksi',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: AppTheme.textSecondary,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      children: [
                        ChoiceChip(
                          label: const Text('Semua'),
                          selected: tempType == null,
                          onSelected: (_) => setSheetState(() {
                            tempType = null;
                            tempCategoryId = null;
                          }),
                        ),
                        ChoiceChip(
                          label: const Text('Pengeluaran'),
                          selected: tempType == 'expense',
                          onSelected: (_) => setSheetState(() {
                            tempType = 'expense';
                            tempCategoryId = null;
                          }),
                        ),
                        ChoiceChip(
                          label: const Text('Pemasukan'),
                          selected: tempType == 'income',
                          onSelected: (_) => setSheetState(() {
                            tempType = 'income';
                            tempCategoryId = null;
                          }),
                        ),
                        ChoiceChip(
                          label: const Text('Transfer'),
                          selected: tempType == 'transfer',
                          onSelected: (_) => setSheetState(() {
                            tempType = 'transfer';
                            tempCategoryId = null;
                          }),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),

                    // Dropdown Akun
                    DropdownButtonFormField<String?>(
                      initialValue: tempAccountId,
                      isExpanded: true,
                      decoration: const InputDecoration(
                        labelText: 'Akun',
                        isDense: true,
                      ),
                      items: [
                        const DropdownMenuItem<String?>(
                          value: null,
                          child: Text('Semua Akun'),
                        ),
                        ..._accounts.map(
                          (a) => DropdownMenuItem<String?>(
                            value: a.id,
                            child: Text(
                              a.name,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ),
                      ],
                      onChanged: (val) =>
                          setSheetState(() => tempAccountId = val),
                    ),
                    const SizedBox(height: 12),

                    // Dropdown Kategori
                    DropdownButtonFormField<String?>(
                      initialValue: tempCategoryId,
                      isExpanded: true,
                      decoration: const InputDecoration(
                        labelText: 'Kategori',
                        isDense: true,
                      ),
                      items: [
                        const DropdownMenuItem<String?>(
                          value: null,
                          child: Text('Semua Kategori'),
                        ),
                        ...filteredCategories.map(
                          (c) => DropdownMenuItem<String?>(
                            value: c.id,
                            child: Text(
                              c.name,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ),
                      ],
                      onChanged: (val) =>
                          setSheetState(() => tempCategoryId = val),
                    ),
                    const SizedBox(height: 20),

                    // Tombol Terapkan
                    SizedBox(
                      width: double.infinity,
                      child: ElevatedButton(
                        onPressed: () {
                          Navigator.pop(sheetContext);
                          setState(() {
                            _selectedType = tempType;
                            _selectedAccountId = tempAccountId;
                            _selectedCategoryId = tempCategoryId;
                            _selectedDateRange = tempRange;
                          });
                          _reloadTransactions();
                        },
                        child: const Text('Terapkan Filter'),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final items = _filteredTransactions;
    final totalIncome = items
        .where((t) => t.status == 'confirmed' && t.type == 'income')
        .fold<int>(0, (sum, t) => sum + t.amount);
    final totalExpense = items
        .where((t) => t.status == 'confirmed' && t.type == 'expense')
        .fold<int>(0, (sum, t) => sum + t.amount);

    final rangeLabel = _selectedDateRange == null
        ? 'Semua Waktu'
        : '${DateFormat('d MMM', 'id_ID').format(_selectedDateRange!.start)} – ${DateFormat('d MMM yyyy', 'id_ID').format(_selectedDateRange!.end)}';

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Riwayat Transaksi'),
            Text(
              rangeLabel,
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w400,
                color: AppTheme.textSecondary,
              ),
            ),
          ],
        ),
        actions: [
          Stack(
            alignment: Alignment.center,
            children: [
              IconButton(
                onPressed: _showFilterSheet,
                icon: const Icon(Icons.filter_list_rounded),
                tooltip: 'Filter',
              ),
              if (_activeFilterCount > 0)
                Positioned(
                  right: 8,
                  top: 8,
                  child: Container(
                    padding: const EdgeInsets.all(4),
                    decoration: const BoxDecoration(
                      color: AppTheme.primary,
                      shape: BoxShape.circle,
                    ),
                    child: Text(
                      '$_activeFilterCount',
                      style: const TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
      body: Column(
        children: [
          // Search Bar
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: TextField(
              controller: _searchController,
              onChanged: (val) => setState(() => _searchQuery = val),
              decoration: InputDecoration(
                hintText: 'Cari merchant, catatan, kategori, atau akun...',
                prefixIcon: const Icon(Icons.search_rounded),
                suffixIcon: _searchQuery.isNotEmpty
                    ? IconButton(
                        onPressed: () {
                          _searchController.clear();
                          setState(() => _searchQuery = '');
                        },
                        icon: const Icon(Icons.close_rounded, size: 18),
                      )
                    : null,
                isDense: true,
              ),
            ),
          ),

          // Ringkasan Cepat
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
            child: Row(
              children: [
                Expanded(
                  child: _MiniSummary(
                    label: 'Masuk',
                    amount: _currency.format(totalIncome),
                    color: AppTheme.incomeColor,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _MiniSummary(
                    label: 'Keluar',
                    amount: _currency.format(totalExpense),
                    color: AppTheme.expenseColor,
                  ),
                ),
              ],
            ),
          ),

          // List Transaksi
          Expanded(
            child: RefreshIndicator(
              onRefresh: _reloadTransactions,
              color: AppTheme.primary,
              child: _buildBody(items),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBody(List<TransactionModel> items) {
    if (_isLoading) {
      return const Center(
        child: CircularProgressIndicator(color: AppTheme.primary),
      );
    }

    if (_errorMessage != null) {
      return ListView(
        padding: const EdgeInsets.all(24),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                children: [
                  Text(
                    _errorMessage!,
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: AppTheme.textSecondary),
                  ),
                  const SizedBox(height: 12),
                  ElevatedButton.icon(
                    onPressed: _reloadTransactions,
                    icon: const Icon(Icons.refresh_rounded),
                    label: const Text('Coba Lagi'),
                  ),
                ],
              ),
            ),
          ),
        ],
      );
    }

    if (items.isEmpty) {
      return ListView(
        padding: const EdgeInsets.all(32),
        children: const [
          SizedBox(height: 60),
          Icon(
            Icons.receipt_long_outlined,
            size: 52,
            color: AppTheme.textSecondary,
          ),
          SizedBox(height: 12),
          Text(
            'Belum ada transaksi yang cocok.',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w600,
              color: AppTheme.textPrimary,
            ),
          ),
          SizedBox(height: 4),
          Text(
            'Ubah kata kunci/filter atau catat transaksi lewat Chat AI & tombol +.',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 13, color: AppTheme.textSecondary),
          ),
        ],
      );
    }

    // Kelompokkan berdasarkan tanggal (YYYY-MM-DD)
    final Map<String, List<TransactionModel>> grouped = {};
    for (final tx in items) {
      final key = tx.transactionDate.toIso8601String().substring(0, 10);
      grouped.putIfAbsent(key, () => []).add(tx);
    }
    final dateKeys = grouped.keys.toList()..sort((a, b) => b.compareTo(a));

    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 96),
      itemCount: dateKeys.length,
      itemBuilder: (context, index) {
        final key = dateKeys[index];
        final dayItems = grouped[key]!;
        final dateObj = DateTime.tryParse(key) ?? DateTime.now();
        final dateHeader =
            DateFormat('EEEE, d MMMM yyyy', 'id_ID').format(dateObj);

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 10, bottom: 6, left: 4),
              child: Text(
                dateHeader,
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: AppTheme.textSecondary,
                ),
              ),
            ),
            Card(
              child: Column(
                children: [
                  for (int i = 0; i < dayItems.length; i++) ...[
                    if (i > 0)
                      const Divider(height: 1, indent: 64, endIndent: 16),
                    _buildTransactionTile(dayItems[i]),
                  ],
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildTransactionTile(TransactionModel tx) {
    final isIncome = tx.type == 'income';
    final isTransfer = tx.type == 'transfer';
    final color = isIncome
        ? AppTheme.incomeColor
        : (isTransfer ? AppTheme.transferColor : AppTheme.expenseColor);
    final sign = isIncome ? '+' : (isTransfer ? '' : '-');
    final title = isTransfer
        ? '${tx.accountName ?? 'Akun'} → ${tx.toAccountName ?? 'Akun'}'
        : (tx.categoryName ?? tx.merchant ?? 'Transaksi');

    final receiptRef = _resolveReceiptRef(tx);
    final subtitleParts = <String>[
      if (!isTransfer) tx.accountName ?? '-',
      if (tx.merchant != null && tx.merchant!.isNotEmpty) tx.merchant!,
      if (tx.note != null && tx.note!.isNotEmpty) tx.note!,
    ];

    return Dismissible(
      key: ValueKey(tx.id),
      direction: DismissDirection.endToStart,
      confirmDismiss: (_) async {
        await _deleteTransaction(tx);
        return false; // Sudah ditangani di _deleteTransaction
      },
      background: Container(
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.only(right: 20),
        color: AppTheme.expenseColor,
        child: const Icon(Icons.delete_rounded, color: Colors.white),
      ),
      child: ListTile(
        onTap: () => _editTransaction(tx),
      onLongPress: () => _deleteTransaction(tx),
        leading: CircleAvatar(
          backgroundColor: color.withValues(alpha: 0.12),
          child: Icon(
            isIncome
                ? Icons.arrow_downward_rounded
                : (isTransfer
                    ? Icons.swap_horiz_rounded
                    : Icons.arrow_upward_rounded),
            color: color,
            size: 20,
          ),
        ),
        title: Text(
          title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
        ),
        subtitle: Text(
          subtitleParts.isEmpty ? '-' : subtitleParts.join(' • '),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 12, color: AppTheme.textSecondary),
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (receiptRef != null)
              Padding(
                padding: const EdgeInsets.only(right: 4),
                child: IconButton(
                  onPressed: () => showReceiptPreviewDialog(
                    context,
                    attachmentUrl: receiptRef,
                    title: tx.merchant?.trim().isNotEmpty == true
                        ? 'Struk • ${tx.merchant!.trim()}'
                        : 'Bukti Struk',
                  ),
                  tooltip: 'Lihat Foto Struk',
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.all(6),
                  constraints: const BoxConstraints(
                    minWidth: 32,
                    minHeight: 32,
                  ),
                  icon: const Icon(
                    Icons.receipt_long_rounded,
                    size: 19,
                    color: AppTheme.primary,
                  ),
                ),
              ),
            Text(
              '$sign${_currency.format(tx.amount)}',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: color,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MiniSummary extends StatelessWidget {
  final String label;
  final String amount;
  final Color color;

  const _MiniSummary({
    required this.label,
    required this.amount,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            label,
            style: const TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: AppTheme.textSecondary,
            ),
          ),
          Flexible(
            child: Text(
              amount,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: color,
              ),
            ),
          ),
        ],
      ),
    );
  }
}


