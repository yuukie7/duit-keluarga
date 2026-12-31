import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../models/budget_model.dart';
import '../../models/goal_model.dart';
import '../../repositories/planning_repository.dart';
import '../../theme/app_theme.dart';

class PlanningPage extends StatefulWidget {
  const PlanningPage({super.key});

  @override
  State<PlanningPage> createState() => _PlanningPageState();
}

class _PlanningPageState extends State<PlanningPage>
    with SingleTickerProviderStateMixin {
  final PlanningRepository _repo = PlanningRepository();
  final NumberFormat _currency = NumberFormat.currency(
    locale: 'id_ID',
    symbol: 'Rp ',
    decimalDigits: 0,
  );

  late final TabController _tabController;
  DateTime _selectedMonth = DateTime(
    DateTime.now().year,
    DateTime.now().month,
    1,
  );

  bool _loading = true;
  String? _error;

  List<BudgetProgressModel> _budgets = [];
  List<GoalProgressModel> _goals = [];
  List<SimpleOption> _expenseCategories = [];
  List<SimpleOption> _assetAccounts = [];

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    _loadData();
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  Future<void> _loadData() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final results = await Future.wait([
        _repo.fetchBudgetsForMonth(_selectedMonth),
        _repo.fetchGoals(),
        _repo.fetchExpenseCategories(),
        _repo.fetchAssetAccounts(),
      ]);
      if (!mounted) return;
      setState(() {
        _budgets = results[0] as List<BudgetProgressModel>;
        _goals = results[1] as List<GoalProgressModel>;
        _expenseCategories = results[2] as List<SimpleOption>;
        _assetAccounts = results[3] as List<SimpleOption>;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  void _changeMonth(int delta) {
    setState(() {
      _selectedMonth = DateTime(
        _selectedMonth.year,
        _selectedMonth.month + delta,
        1,
      );
    });
    _loadData();
  }

  int _parseAmount(String raw) {
    final digits = raw.replaceAll(RegExp(r'[^0-9]'), '');
    return int.tryParse(digits) ?? 0;
  }

  Future<void> _copyPreviousMonth() async {
    try {
      final count = await _repo.copyBudgetsFromPreviousMonth(_selectedMonth);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            count > 0
                ? 'Berhasil menyalin $count anggaran dari bulan sebelumnya.'
                : 'Tidak ada anggaran di bulan sebelumnya untuk disalin.',
          ),
        ),
      );
      if (count > 0) await _loadData();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Gagal menyalin anggaran: $e')));
    }
  }

  Future<void> _showBudgetDialog({BudgetProgressModel? existing}) async {
    if (_expenseCategories.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Kategori pengeluaran belum tersedia.')),
      );
      return;
    }

    String selectedCategoryId =
        existing?.categoryId ?? _expenseCategories.first.id;
    final amountCtrl = TextEditingController(
      text: existing != null ? existing.budgetAmount.toString() : '',
    );

    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: Text(existing == null ? 'Tambah Anggaran' : 'Ubah Anggaran'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              DropdownButtonFormField<String>(
                value: selectedCategoryId,
                decoration: const InputDecoration(
                  labelText: 'Kategori Pengeluaran',
                  border: OutlineInputBorder(),
                ),
                items: _expenseCategories
                    .map(
                      (c) => DropdownMenuItem(
                        value: c.id,
                        child: Text('${c.code} - ${c.name}'),
                      ),
                    )
                    .toList(),
                onChanged: existing != null
                    ? null
                    : (val) {
                        if (val != null) {
                          setDialogState(() => selectedCategoryId = val);
                        }
                      },
              ),
              const SizedBox(height: 12),
              TextField(
                controller: amountCtrl,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Batas Anggaran (Rp)',
                  hintText: 'Contoh: 1500000',
                  border: OutlineInputBorder(),
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Batal'),
            ),
            FilledButton(
              onPressed: () async {
                final amount = _parseAmount(amountCtrl.text);
                if (amount <= 0) {
                  ScaffoldMessenger.of(ctx).showSnackBar(
                    const SnackBar(
                      content: Text('Nominal anggaran harus lebih dari 0.'),
                    ),
                  );
                  return;
                }
                try {
                  await _repo.upsertBudget(
                    categoryId: selectedCategoryId,
                    month: _selectedMonth,
                    amount: amount,
                  );
                  if (ctx.mounted) Navigator.pop(ctx, true);
                } catch (e) {
                  if (ctx.mounted) {
                    ScaffoldMessenger.of(ctx).showSnackBar(
                      SnackBar(content: Text('Gagal menyimpan: $e')),
                    );
                  }
                }
              },
              child: const Text('Simpan'),
            ),
          ],
        ),
      ),
    );

    if (saved == true) await _loadData();
  }

  Future<void> _showGoalDialog({GoalProgressModel? existing}) async {
    final nameCtrl = TextEditingController(text: existing?.name ?? '');
    final targetCtrl = TextEditingController(
      text: existing != null ? existing.targetAmount.toString() : '',
    );
    final currentCtrl = TextEditingController(
      text: existing != null ? existing.manualAmount.toString() : '0',
    );
    String? linkedAccountId = existing?.linkedAccountId;
    DateTime? deadline = existing?.deadline;

    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: Text(
            existing == null
                ? 'Tambah Target Tabungan'
                : 'Ubah Target Tabungan',
          ),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: nameCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Nama Target',
                    hintText: 'Contoh: Dana Darurat',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: targetCtrl,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'Target Nominal (Rp)',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String?>(
                  value: linkedAccountId,
                  decoration: const InputDecoration(
                    labelText: 'Tautkan Akun Aset (Opsional)',
                    border: OutlineInputBorder(),
                  ),
                  items: [
                    const DropdownMenuItem<String?>(
                      value: null,
                      child: Text('Manual (Tidak ditautkan)'),
                    ),
                    ..._assetAccounts.map(
                      (a) => DropdownMenuItem<String?>(
                        value: a.id,
                        child: Text(
                          '${a.name} (${_currency.format(a.balance)})',
                        ),
                      ),
                    ),
                  ],
                  onChanged: (val) =>
                      setDialogState(() => linkedAccountId = val),
                ),
                if (linkedAccountId == null) ...[
                  const SizedBox(height: 12),
                  TextField(
                    controller: currentCtrl,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'Saldo Terkumpul Saat Ini (Rp)',
                      border: OutlineInputBorder(),
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        deadline != null
                            ? 'Target: ${DateFormat('d MMM yyyy', 'id_ID').format(deadline!)}'
                            : 'Tanpa tenggat waktu',
                        style: const TextStyle(fontSize: 13),
                      ),
                    ),
                    TextButton.icon(
                      onPressed: () async {
                        final picked = await showDatePicker(
                          context: ctx,
                          initialDate:
                              deadline ??
                              DateTime.now().add(const Duration(days: 180)),
                          firstDate: DateTime.now(),
                          lastDate: DateTime(2040),
                        );
                        if (picked != null) {
                          setDialogState(() => deadline = picked);
                        }
                      },
                      icon: const Icon(Icons.event_rounded, size: 18),
                      label: const Text('Pilih'),
                    ),
                  ],
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Batal'),
            ),
            FilledButton(
              onPressed: () async {
                final name = nameCtrl.text.trim();
                final target = _parseAmount(targetCtrl.text);
                final current = _parseAmount(currentCtrl.text);
                if (name.isEmpty || target <= 0) {
                  ScaffoldMessenger.of(ctx).showSnackBar(
                    const SnackBar(
                      content: Text('Nama dan target nominal wajib diisi.'),
                    ),
                  );
                  return;
                }
                try {
                  if (existing == null) {
                    await _repo.createGoal(
                      name: name,
                      targetAmount: target,
                      currentAmount: linkedAccountId == null ? current : 0,
                      linkedAccountId: linkedAccountId,
                      deadline: deadline,
                    );
                  } else {
                    await _repo.updateGoal(
                      id: existing.id,
                      name: name,
                      targetAmount: target,
                      currentAmount: linkedAccountId == null
                          ? current
                          : existing.manualAmount,
                      linkedAccountId: linkedAccountId,
                      deadline: deadline,
                    );
                  }
                  if (ctx.mounted) Navigator.pop(ctx, true);
                } catch (e) {
                  if (ctx.mounted) {
                    ScaffoldMessenger.of(ctx).showSnackBar(
                      SnackBar(content: Text('Gagal menyimpan target: $e')),
                    );
                  }
                }
              },
              child: const Text('Simpan'),
            ),
          ],
        ),
      ),
    );

    if (saved == true) await _loadData();
  }

  Future<void> _showDepositDialog(GoalProgressModel goal) async {
    final amountCtrl = TextEditingController();
    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Setor ke "${goal.name}"'),
        content: TextField(
          controller: amountCtrl,
          keyboardType: TextInputType.number,
          autofocus: true,
          decoration: const InputDecoration(
            labelText: 'Nominal Setoran (Rp)',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Batal'),
          ),
          FilledButton(
            onPressed: () async {
              final amount = _parseAmount(amountCtrl.text);
              if (amount <= 0) return;
              try {
                await _repo.addManualDeposit(
                  goalId: goal.id,
                  currentManualAmount: goal.manualAmount,
                  depositAmount: amount,
                );
                if (ctx.mounted) Navigator.pop(ctx, true);
              } catch (e) {
                if (ctx.mounted) {
                  ScaffoldMessenger.of(ctx).showSnackBar(
                    SnackBar(content: Text('Gagal menambah setoran: $e')),
                  );
                }
              }
            },
            child: const Text('Tambahkan'),
          ),
        ],
      ),
    );
    if (saved == true) await _loadData();
  }

  @override
  Widget build(BuildContext context) {
    final monthLabel = DateFormat('MMMM yyyy', 'id_ID').format(_selectedMonth);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Perencanaan'),
        bottom: TabBar(
          controller: _tabController,
          tabs: const [
            Tab(icon: Icon(Icons.pie_chart_outline_rounded), text: 'Anggaran'),
            Tab(icon: Icon(Icons.savings_outlined), text: 'Target Tabungan'),
          ],
        ),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      'Gagal memuat data perencanaan.\nPastikan migrasi 004_phase2_budgets_goals.sql sudah dijalankan.',
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      _error!,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 12,
                        color: Colors.redAccent,
                      ),
                    ),
                    const SizedBox(height: 12),
                    FilledButton.icon(
                      onPressed: _loadData,
                      icon: const Icon(Icons.refresh_rounded),
                      label: const Text('Coba Lagi'),
                    ),
                  ],
                ),
              ),
            )
          : TabBarView(
              controller: _tabController,
              children: [_buildBudgetsTab(monthLabel), _buildGoalsTab()],
            ),
    );
  }

  Widget _buildBudgetsTab(String monthLabel) {
    final totalBudget = _budgets.fold<int>(0, (sum, b) => sum + b.budgetAmount);
    final totalSpent = _budgets.fold<int>(0, (sum, b) => sum + b.spentAmount);
    final overallPct = totalBudget > 0
        ? (totalSpent / totalBudget).clamp(0.0, 1.0)
        : 0.0;

    return RefreshIndicator(
      onRefresh: _loadData,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
        children: [
          // Pemilih bulan
          Card(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              child: Row(
                children: [
                  IconButton(
                    onPressed: () => _changeMonth(-1),
                    icon: const Icon(Icons.chevron_left_rounded),
                  ),
                  Expanded(
                    child: Text(
                      monthLabel,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  IconButton(
                    onPressed: () => _changeMonth(1),
                    icon: const Icon(Icons.chevron_right_rounded),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 10),

          // Tombol aksi cepat
          Row(
            children: [
              Expanded(
                child: FilledButton.icon(
                  onPressed: () => _showBudgetDialog(),
                  icon: const Icon(Icons.add_rounded, size: 18),
                  label: const Text('Tambah Anggaran'),
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton.icon(
                onPressed: _copyPreviousMonth,
                icon: const Icon(Icons.copy_rounded, size: 18),
                label: const Text('Salin Lalu'),
              ),
            ],
          ),
          const SizedBox(height: 12),

          if (_budgets.isNotEmpty) ...[
            Card(
              color: AppTheme.primary.withValues(alpha: 0.08),
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Ringkasan Anggaran Bulan Ini',
                      style: TextStyle(fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      '${_currency.format(totalSpent)} / ${_currency.format(totalBudget)}',
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 8),
                    LinearProgressIndicator(
                      value: overallPct,
                      minHeight: 8,
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
          ],

          if (_budgets.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 48),
              child: Center(
                child: Text(
                  'Belum ada anggaran untuk bulan ini.\nTap "Tambah Anggaran" atau "Salin Lalu".',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Colors.black54),
                ),
              ),
            )
          else
            ..._budgets.map((b) {
              final color = b.isExceeded
                  ? Colors.red.shade700
                  : (b.isWarning
                        ? Colors.orange.shade800
                        : Colors.teal.shade700);
              final statusLabel = b.isExceeded
                  ? 'Melebihi'
                  : (b.isWarning ? 'Waspada' : 'Aman');
              final progress = (b.percentageUsed / 100.0).clamp(0.0, 1.0);

              return Card(
                margin: const EdgeInsets.only(bottom: 10),
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              '${b.categoryCode} - ${b.categoryName}',
                              style: const TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 14.5,
                              ),
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: color.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Text(
                              '$statusLabel (${b.percentageUsed.toStringAsFixed(0)}%)',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: color,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      LinearProgressIndicator(
                        value: progress,
                        color: color,
                        backgroundColor: color.withValues(alpha: 0.15),
                        minHeight: 7,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      const SizedBox(height: 8),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            'Terpakai: ${_currency.format(b.spentAmount)}',
                            style: const TextStyle(fontSize: 12.5),
                          ),
                          Text(
                            'Batas: ${_currency.format(b.budgetAmount)}',
                            style: const TextStyle(fontSize: 12.5),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            b.remainingAmount >= 0
                                ? 'Sisa: ${_currency.format(b.remainingAmount)}'
                                : 'Lewat: ${_currency.format(b.remainingAmount.abs())}',
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                              color: color,
                            ),
                          ),
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              IconButton(
                                tooltip: 'Ubah',
                                onPressed: () => _showBudgetDialog(existing: b),
                                icon: const Icon(Icons.edit_outlined, size: 18),
                              ),
                              IconButton(
                                tooltip: 'Hapus',
                                onPressed: () async {
                                  await _repo.deleteBudget(b.id);
                                  await _loadData();
                                },
                                icon: const Icon(
                                  Icons.delete_outline_rounded,
                                  size: 18,
                                  color: Colors.redAccent,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              );
            }),
        ],
      ),
    );
  }

  Widget _buildGoalsTab() {
    return RefreshIndicator(
      onRefresh: _loadData,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
        children: [
          FilledButton.icon(
            onPressed: () => _showGoalDialog(),
            icon: const Icon(Icons.add_rounded, size: 18),
            label: const Text('Tambah Target Tabungan'),
          ),
          const SizedBox(height: 12),
          if (_goals.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 48),
              child: Center(
                child: Text(
                  'Belum ada target tabungan keluarga.\nBuat target seperti Dana Darurat atau Liburan.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Colors.black54),
                ),
              ),
            )
          else
            ..._goals.map((g) {
              final progress = (g.percentageAchieved / 100.0).clamp(0.0, 1.0);
              final color = g.isCompleted
                  ? Colors.green.shade700
                  : AppTheme.primary;

              return Card(
                margin: const EdgeInsets.only(bottom: 10),
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  g.name,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 15,
                                  ),
                                ),
                                if (g.isLinkedToAccount)
                                  Text(
                                    'Otomatis dari akun: ${g.linkedAccountName ?? '-'}',
                                    style: const TextStyle(
                                      fontSize: 11.5,
                                      color: Colors.black54,
                                    ),
                                  ),
                                if (g.deadline != null)
                                  Text(
                                    'Target tanggal: ${DateFormat('d MMM yyyy', 'id_ID').format(g.deadline!)}',
                                    style: const TextStyle(
                                      fontSize: 11.5,
                                      color: Colors.black54,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: color.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Text(
                              '${g.percentageAchieved.toStringAsFixed(0)}%',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.bold,
                                color: color,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      LinearProgressIndicator(
                        value: progress,
                        color: color,
                        backgroundColor: color.withValues(alpha: 0.15),
                        minHeight: 8,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      const SizedBox(height: 8),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            _currency.format(g.effectiveAmount),
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              color: color,
                            ),
                          ),
                          Text(
                            'dari ${_currency.format(g.targetAmount)}',
                            style: const TextStyle(fontSize: 12.5),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            g.isCompleted
                                ? 'Target tercapai!'
                                : 'Kurang: ${_currency.format(g.remainingAmount)}',
                            style: TextStyle(
                              fontSize: 12,
                              color: g.isCompleted
                                  ? Colors.green.shade700
                                  : Colors.black54,
                            ),
                          ),
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (!g.isLinkedToAccount)
                                TextButton.icon(
                                  onPressed: () => _showDepositDialog(g),
                                  icon: const Icon(
                                    Icons.add_circle_outline,
                                    size: 16,
                                  ),
                                  label: const Text('Setor'),
                                ),
                              IconButton(
                                tooltip: 'Ubah',
                                onPressed: () => _showGoalDialog(existing: g),
                                icon: const Icon(Icons.edit_outlined, size: 18),
                              ),
                              IconButton(
                                tooltip: 'Hapus',
                                onPressed: () async {
                                  await _repo.deleteGoal(g.id);
                                  await _loadData();
                                },
                                icon: const Icon(
                                  Icons.delete_outline_rounded,
                                  size: 18,
                                  color: Colors.redAccent,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              );
            }),
        ],
      ),
    );
  }
}
