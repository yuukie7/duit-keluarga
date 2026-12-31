import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../models/account_model.dart';
import '../../models/transaction_model.dart';
import '../../repositories/transaction_repository.dart';
import '../../models/budget_model.dart';
import '../../models/goal_model.dart';
import '../../repositories/planning_repository.dart';
import '../../services/pdf_report_service.dart';
import '../../theme/app_theme.dart';

class DashboardPage extends StatefulWidget {
  const DashboardPage({super.key});

  @override
  State<DashboardPage> createState() => _DashboardPageState();
}

class _DashboardPageState extends State<DashboardPage> {
  final TransactionRepository _repo = TransactionRepository();
  final PlanningRepository _planningRepo = PlanningRepository();
  final NumberFormat _currency = NumberFormat.currency(
    locale: 'id_ID',
    symbol: 'Rp ',
    decimalDigits: 0,
  );

  bool _isLoading = true;
  String? _errorMessage;
  MonthlySummary _summary = const MonthlySummary(
    totalIncome: 0,
    totalExpense: 0,
    totalBalance: 0,
  );
  List<AccountModel> _accounts = [];
  List<AccountModel> _liabilityAccounts = [];
  List<_CategoryTotal> _topExpenses = [];
  List<TransactionModel> _recentTransactions = [];
  List<_MonthlyBarData> _monthlyBars = [];
  List<BudgetProgressModel> _dashboardBudgets = [];
  List<GoalProgressModel> _dashboardGoals = [];

  @override
  void initState() {
    super.initState();
    _loadDashboard();
  }

  Future<void> _loadDashboard() async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      final user = Supabase.instance.client.auth.currentUser;
      if (user == null) {
        setState(() {
          _isLoading = false;
          _errorMessage = 'Belum login ke akun Duit Keluarga. Silakan login terlebih dahulu agar saldo asli dapat dimuat.';
        });
        return;
      }

      final now = DateTime.now();
      final sixMonthsAgoStart = DateTime(now.year, now.month - 5, 1);
      final endOfCurrentMonth = DateTime(now.year, now.month + 1, 0);

      final results = await Future.wait([
        _repo.getMonthlySummary(now.year, now.month),
        _repo.getAccountsWithBalances(),
        _repo.getTransactions(
          startDate: sixMonthsAgoStart,
          endDate: endOfCurrentMonth,
          limit: 1000,
        ),
      ]);

      final summary = results[0] as MonthlySummary;
      final allAccounts = results[1] as List<AccountModel>;
      final accounts = allAccounts
          .where((a) => a.accountGroup == 'asset')
          .toList();
      final liabilityAccounts = allAccounts
          .where((a) => a.accountGroup == 'liability')
          .toList();
      final allTxs = results[2] as List<TransactionModel>;

      // 1. Siapkan bucket 6 bulan terakhir untuk grafik
      final List<_MonthlyBarData> bars = [];
      for (int i = 5; i >= 0; i--) {
        final d = DateTime(now.year, now.month - i, 1);
        final key = '${d.year}-${d.month.toString().padLeft(2, '0')}';
        final label = DateFormat('MMM', 'id_ID').format(d);
        bars.add(_MonthlyBarData(key: key, label: label));
      }

      final Map<String, _MonthlyBarData> barMap = {
        for (final b in bars) b.key: b,
      };

      // 2. Hitung pengeluaran terbesar bulan ini & isi data grafik
      final currentMonthKey =
          '${now.year}-${now.month.toString().padLeft(2, '0')}';
      final Map<String, int> expenseMap = {};
      final List<TransactionModel> currentMonthTxs = [];

      for (final tx in allTxs) {
        if (tx.status != 'confirmed') continue;

        final key =
            '${tx.transactionDate.year}-${tx.transactionDate.month.toString().padLeft(2, '0')}';
        final bucket = barMap[key];
        if (bucket != null) {
          if (tx.type == 'income') {
            bucket.income += tx.amount;
          } else if (tx.type == 'expense') {
            bucket.expense += tx.amount;
          }
        }

        if (key == currentMonthKey) {
          currentMonthTxs.add(tx);
          if (tx.type == 'expense') {
            final catName = tx.categoryName ?? 'Lain-lain';
            expenseMap[catName] = (expenseMap[catName] ?? 0) + tx.amount;
          }
        }
      }

      final topExpenses =
          expenseMap.entries
              .map((e) => _CategoryTotal(name: e.key, amount: e.value))
              .toList()
            ..sort((a, b) => b.amount.compareTo(a.amount));

      if (!mounted) return;
      List<BudgetProgressModel> budgets = [];
      List<GoalProgressModel> goals = [];
      try {
        final results = await Future.wait([
          _planningRepo.fetchBudgetsForMonth(now),
          _planningRepo.fetchGoals(),
        ]);
        budgets = results[0] as List<BudgetProgressModel>;
        goals = results[1] as List<GoalProgressModel>;
      } catch (_) {}

      if (!mounted) return;
      setState(() {
        _summary = summary;
        _accounts = accounts;
        _liabilityAccounts = liabilityAccounts;
        _topExpenses = topExpenses.take(5).toList();
        _recentTransactions =
            (currentMonthTxs.isNotEmpty ? currentMonthTxs : allTxs)
                .take(5)
                .toList();
        _monthlyBars = bars;
        _dashboardBudgets = budgets;
        _dashboardGoals = goals;
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _errorMessage = 'Gagal memuat data dashboard: $e';
      });
    }
  }

  Future<void> _exportMonthlyPdf() async {
    try {
      final now = DateTime.now();
      final start = DateTime(now.year, now.month, 1);
      final end = DateTime(now.year, now.month + 1, 0);
      final monthlyTxs = await _repo.getTransactions(
        startDate: start,
        endDate: end,
        limit: 500,
      );

      await PdfReportService.shareMonthlyReport(
        month: now,
        summary: _summary,
        accounts: _accounts,
        liabilityAccounts: _liabilityAccounts,
        transactions: monthlyTxs,
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: AppTheme.expenseColor,
          content: Text('Gagal membuat PDF: $e'),
        ),
      );
    }
  }

  IconData _accountIcon(String subGroup) {
    switch (subGroup) {
      case 'E-Wallet':
        return Icons.account_balance_wallet_rounded;
      case 'Tabungan':
        return Icons.savings_rounded;
      case 'Investasi':
        return Icons.trending_up_rounded;
      case 'Kartu Kredit':
        return Icons.credit_card_rounded;
      case 'Cicilan & KPR':
        return Icons.home_work_rounded;
      case 'Cicilan Kendaraan':
        return Icons.directions_car_rounded;
      case 'Utang Lain':
        return Icons.receipt_long_rounded;
      default:
        return Icons.account_balance_rounded;
    }
  }

  @override
  Widget build(BuildContext context) {
    final monthLabel = DateFormat('MMMM yyyy', 'id_ID').format(DateTime.now());

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Duit Keluarga'),
            Text(
              'Ringkasan $monthLabel',
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w400,
                color: AppTheme.textSecondary,
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            onPressed: _isLoading ? null : _exportMonthlyPdf,
            icon: const Icon(Icons.picture_as_pdf_rounded),
            tooltip: 'Export PDF Bulan Ini',
          ),
          IconButton(
            onPressed: _loadDashboard,
            icon: const Icon(Icons.refresh_rounded),
            tooltip: 'Muat ulang',
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _loadDashboard,
        color: AppTheme.primary,
        child: _buildBody(),
      ),
    );
  }

  Widget _buildBody() {
    if (_isLoading) {
      return const Center(
        child: CircularProgressIndicator(color: AppTheme.primary),
      );
    }

    if (_errorMessage != null) {
      return ListView(
        padding: const EdgeInsets.all(24),
        children: [
          const SizedBox(height: 60),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                children: [
                  const Icon(
                    Icons.info_outline_rounded,
                    size: 40,
                    color: AppTheme.primary,
                  ),
                  const SizedBox(height: 12),
                  Text(
                    _errorMessage!,
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: AppTheme.textSecondary),
                  ),
                  const SizedBox(height: 16),
                  ElevatedButton.icon(
                    onPressed: _loadDashboard,
                    icon: const Icon(Icons.refresh_rounded),
                    label: const Text('Coba Lagi'),
                  ),
                ],
              ),
            ),
          ),
          _buildPlanningSummaryCard(),
        ],
      );
    }

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
      children: [
        // 1. Hero Card Saldo Keluarga
        Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              colors: [AppTheme.surfaceDark, Color(0xFF1E293B)],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
            borderRadius: BorderRadius.circular(22),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Total Saldo Keluarga',
                style: TextStyle(fontSize: 13, color: Color(0xFFCBD5E1)),
              ),
              const SizedBox(height: 6),
              Text(
                _currency.format(_summary.totalBalance),
                style: const TextStyle(
                  fontSize: 30,
                  fontWeight: FontWeight.w800,
                  color: Colors.white,
                  letterSpacing: -0.5,
                ),
              ),
              if (_liabilityAccounts.isNotEmpty ||
                  _summary.totalLiability != 0) ...[
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'Total Hutang',
                              style: TextStyle(
                                fontSize: 11,
                                color: Color(0xFFCBD5E1),
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              _currency.format(_summary.totalLiability),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                                color: Color(0xFFFCA5A5),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            const Text(
                              'Kekayaan Bersih',
                              style: TextStyle(
                                fontSize: 11,
                                color: Color(0xFFCBD5E1),
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              _currency.format(_summary.netWorth),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                                color: _summary.netWorth >= 0
                                    ? const Color(0xFF34D399)
                                    : const Color(0xFFFCA5A5),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 18),
              Row(
                children: [
                  Expanded(
                    child: _SummaryPill(
                      label: 'Pemasukan',
                      amount: _currency.format(_summary.totalIncome),
                      icon: Icons.arrow_downward_rounded,
                      color: const Color(0xFF34D399),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: _SummaryPill(
                      label: 'Pengeluaran',
                      amount: _currency.format(_summary.totalExpense),
                      icon: Icons.arrow_upward_rounded,
                      color: const Color(0xFFF87171),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 20),

        // 2. Grafik Pemasukan vs Pengeluaran (6 Bulan Terakhir)
        const Text(
          'Pemasukan vs Pengeluaran (6 Bulan)',
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w700,
            color: AppTheme.textPrimary,
          ),
        ),
        const SizedBox(height: 10),
        _IncomeExpenseBarChart(
          bars: _monthlyBars,
          netThisMonth: _summary.netCashflow,
          currency: _currency,
        ),
        const SizedBox(height: 20),

        // 3. Daftar Akun & Saldo Akhir
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Text(
              'Saldo per Akun',
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w700,
                color: AppTheme.textPrimary,
              ),
            ),
            TextButton(
              onPressed: () => context.go('/settings'),
              child: const Text('Atur Saldo Awal'),
            ),
          ],
        ),
        if (_accounts.isEmpty)
          const Card(
            child: Padding(
              padding: EdgeInsets.all(16),
              child: Text(
                'Belum ada akun. Buka tab Akun untuk mengatur saldo awal.',
                style: TextStyle(color: AppTheme.textSecondary),
              ),
            ),
          )
        else
          SizedBox(
            height: 98,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: _accounts.length,
              separatorBuilder: (_, _) => const SizedBox(width: 10),
              itemBuilder: (context, index) {
                final acc = _accounts[index];
                return Container(
                  width: 152,
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: const Color(0xFFE2E8F0)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Row(
                        children: [
                          Icon(
                            _accountIcon(acc.subGroup),
                            size: 18,
                            color: AppTheme.primary,
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              acc.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: AppTheme.textSecondary,
                              ),
                            ),
                          ),
                        ],
                      ),
                      Text(
                        _currency.format(acc.currentBalance),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w800,
                          color: AppTheme.textPrimary,
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
        const SizedBox(height: 20),

        if (_liabilityAccounts.isNotEmpty) ...[
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text(
                'Hutang / Kewajiban',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                  color: AppTheme.textPrimary,
                ),
              ),
              Text(
                _currency.format(_summary.totalLiability),
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: AppTheme.expenseColor,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          SizedBox(
            height: 98,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: _liabilityAccounts.length,
              separatorBuilder: (_, _) => const SizedBox(width: 10),
              itemBuilder: (context, index) {
                final acc = _liabilityAccounts[index];
                return Container(
                  width: 152,
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: const Color(0xFFFECACA)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Row(
                        children: [
                          Icon(
                            _accountIcon(acc.subGroup),
                            size: 18,
                            color: AppTheme.expenseColor,
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              acc.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: AppTheme.textSecondary,
                              ),
                            ),
                          ),
                        ],
                      ),
                      Text(
                        _currency.format(acc.currentBalance),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w800,
                          color: AppTheme.expenseColor,
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 20),
        ],

        // 4. Pengeluaran Terbesar Bulan Ini
        const Text(
          'Pengeluaran Terbesar Bulan Ini',
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w700,
            color: AppTheme.textPrimary,
          ),
        ),
        const SizedBox(height: 10),
        if (_topExpenses.isEmpty)
          const Card(
            child: Padding(
              padding: EdgeInsets.all(16),
              child: Text(
                'Belum ada pengeluaran bulan ini.',
                style: TextStyle(color: AppTheme.textSecondary),
              ),
            ),
          )
        else
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                children: _topExpenses.map((item) {
                  final ratio = _summary.totalExpense > 0
                      ? (item.amount / _summary.totalExpense).clamp(0.0, 1.0)
                      : 0.0;
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Column(
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              item.name,
                              style: const TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: AppTheme.textPrimary,
                              ),
                            ),
                            Text(
                              _currency.format(item.amount),
                              style: const TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                                color: AppTheme.expenseColor,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        LinearProgressIndicator(
                          value: ratio,
                          minHeight: 7,
                          borderRadius: BorderRadius.circular(6),
                          backgroundColor: const Color(0xFFE2E8F0),
                          color: AppTheme.expenseColor,
                        ),
                      ],
                    ),
                  );
                }).toList(),
              ),
            ),
          ),
        const SizedBox(height: 20),

        // 5. Transaksi Terbaru
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Text(
              'Transaksi Terbaru',
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w700,
                color: AppTheme.textPrimary,
              ),
            ),
            TextButton(
              onPressed: () => context.go('/history'),
              child: const Text('Lihat Semua'),
            ),
          ],
        ),
        if (_recentTransactions.isEmpty)
          const Card(
            child: Padding(
              padding: EdgeInsets.all(16),
              child: Text(
                'Belum ada transaksi. Gunakan Chat AI atau tombol + untuk mencatat.',
                style: TextStyle(color: AppTheme.textSecondary),
              ),
            ),
          )
        else
          Card(
            child: Column(
              children: [
                for (int i = 0; i < _recentTransactions.length; i++) ...[
                  if (i > 0)
                    const Divider(height: 1, indent: 64, endIndent: 16),
                  _buildTransactionRow(_recentTransactions[i]),
                ],
              ],
            ),
          ),
      ],
    );
  }

  Widget _buildTransactionRow(TransactionModel tx) {
    final isIncome = tx.type == 'income';
    final isTransfer = tx.type == 'transfer';
    final color = isIncome
        ? AppTheme.incomeColor
        : (isTransfer ? AppTheme.transferColor : AppTheme.expenseColor);
    final sign = isIncome ? '+' : (isTransfer ? '' : '-');
    final title = isTransfer
        ? '${tx.accountName ?? 'Akun'} → ${tx.toAccountName ?? 'Akun'}'
        : (tx.categoryName ?? tx.merchant ?? 'Transaksi');

    return ListTile(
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
        '${tx.accountName ?? '-'} • ${DateFormat('d MMM', 'id_ID').format(tx.transactionDate)}',
        style: const TextStyle(fontSize: 12, color: AppTheme.textSecondary),
      ),
      trailing: Text(
        '$sign${_currency.format(tx.amount)}',
        style: TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w700,
          color: color,
        ),
      ),
    );
  }

  Widget _buildPlanningSummaryCard() {
    final totalBudget = _dashboardBudgets.fold<int>(
      0,
      (s, b) => s + b.budgetAmount,
    );
    final totalSpent = _dashboardBudgets.fold<int>(
      0,
      (s, b) => s + b.spentAmount,
    );
    final budgetRatio = totalBudget > 0
        ? (totalSpent / totalBudget).clamp(0.0, 1.0)
        : 0.0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 20),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Text(
              'Anggaran & Target',
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w700,
                color: AppTheme.textPrimary,
              ),
            ),
            TextButton(
              onPressed: () => context.go('/planning'),
              child: const Text('Kelola'),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Card(
          child: InkWell(
            borderRadius: BorderRadius.circular(16),
            onTap: () => context.go('/planning'),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text(
                        'Anggaran Bulan Ini',
                        style: TextStyle(
                          fontWeight: FontWeight.w600,
                          fontSize: 13.5,
                        ),
                      ),
                      Text(
                        '${_dashboardBudgets.length} kategori',
                        style: const TextStyle(
                          fontSize: 12,
                          color: AppTheme.textSecondary,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  if (_dashboardBudgets.isEmpty)
                    const Text(
                      'Belum diatur. Tap untuk membuat anggaran bulanan.',
                      style: TextStyle(
                        fontSize: 12,
                        color: AppTheme.textSecondary,
                      ),
                    )
                  else ...[
                    Text(
                      '${_currency.format(totalSpent)} / ${_currency.format(totalBudget)}',
                      style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 14,
                      ),
                    ),
                    const SizedBox(height: 6),
                    LinearProgressIndicator(
                      value: budgetRatio,
                      minHeight: 7,
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ],
                  const Divider(height: 20),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text(
                        'Target Tabungan',
                        style: TextStyle(
                          fontWeight: FontWeight.w600,
                          fontSize: 13.5,
                        ),
                      ),
                      Text(
                        '${_dashboardGoals.length} target',
                        style: const TextStyle(
                          fontSize: 12,
                          color: AppTheme.textSecondary,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  if (_dashboardGoals.isEmpty)
                    const Text(
                      'Belum ada target tabungan aktif.',
                      style: TextStyle(
                        fontSize: 12,
                        color: AppTheme.textSecondary,
                      ),
                    )
                  else
                    ..._dashboardGoals.take(2).map((g) {
                      final ratio = g.targetAmount > 0
                          ? (g.effectiveAmount / g.targetAmount).clamp(0.0, 1.0)
                          : 0.0;
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Expanded(
                                  child: Text(
                                    g.name,
                                    style: const TextStyle(fontSize: 12.5),
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                Text(
                                  '${g.percentageAchieved.toStringAsFixed(0)}%',
                                  style: const TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 4),
                            LinearProgressIndicator(
                              value: ratio,
                              minHeight: 6,
                              borderRadius: BorderRadius.circular(8),
                            ),
                          ],
                        ),
                      );
                    }),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _IncomeExpenseBarChart extends StatelessWidget {
  final List<_MonthlyBarData> bars;
  final int netThisMonth;
  final NumberFormat currency;

  const _IncomeExpenseBarChart({
    required this.bars,
    required this.netThisMonth,
    required this.currency,
  });

  String _compact(int value) {
    if (value >= 1000000) {
      return '${(value / 1000000).toStringAsFixed(1)}jt';
    }
    if (value >= 1000) {
      return '${(value / 1000).round()}rb';
    }
    return value.toString();
  }

  @override
  Widget build(BuildContext context) {
    int maxVal = 0;
    for (final b in bars) {
      if (b.income > maxVal) maxVal = b.income;
      if (b.expense > maxVal) maxVal = b.expense;
    }
    final isEmpty = maxVal == 0;
    final netColor = netThisMonth >= 0
        ? AppTheme.incomeColor
        : AppTheme.expenseColor;
    final netPrefix = netThisMonth >= 0 ? '+' : '';

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Legenda + Arus Kas Bersih Bulan Ini
            Row(
              children: [
                const _LegendDot(color: AppTheme.incomeColor, label: 'Masuk'),
                const SizedBox(width: 12),
                const _LegendDot(color: AppTheme.expenseColor, label: 'Keluar'),
                const Spacer(),
                Flexible(
                  child: Text(
                    'Net: $netPrefix${currency.format(netThisMonth)}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: netColor,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            if (isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 28),
                child: Center(
                  child: Text(
                    'Belum ada transaksi dalam 6 bulan terakhir.',
                    style: TextStyle(
                      fontSize: 13,
                      color: AppTheme.textSecondary,
                    ),
                  ),
                ),
              )
            else
              SizedBox(
                height: 150,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: bars.map((b) {
                    final incRatio = maxVal > 0 ? b.income / maxVal : 0.0;
                    final expRatio = maxVal > 0 ? b.expense / maxVal : 0.0;
                    final incHeight = (incRatio * 105).clamp(4.0, 105.0);
                    final expHeight = (expRatio * 105).clamp(4.0, 105.0);

                    return Expanded(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              Tooltip(
                                message:
                                    'Masuk ${b.label}: ${currency.format(b.income)}',
                                child: Container(
                                  width: 12,
                                  height: b.income > 0 ? incHeight : 4,
                                  decoration: BoxDecoration(
                                    color: b.income > 0
                                        ? AppTheme.incomeColor
                                        : const Color(0xFFE2E8F0),
                                    borderRadius: BorderRadius.circular(5),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 4),
                              Tooltip(
                                message:
                                    'Keluar ${b.label}: ${currency.format(b.expense)}',
                                child: Container(
                                  width: 12,
                                  height: b.expense > 0 ? expHeight : 4,
                                  decoration: BoxDecoration(
                                    color: b.expense > 0
                                        ? AppTheme.expenseColor
                                        : const Color(0xFFE2E8F0),
                                    borderRadius: BorderRadius.circular(5),
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          Text(
                            b.label,
                            style: const TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: AppTheme.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    );
                  }).toList(),
                ),
              ),
            if (!isEmpty) ...[
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerRight,
                child: Text(
                  'Skala maks: Rp ${_compact(maxVal)}',
                  style: const TextStyle(
                    fontSize: 10,
                    color: AppTheme.textSecondary,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _LegendDot extends StatelessWidget {
  final Color color;
  final String label;

  const _LegendDot({required this.color, required this.label});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 10,
          height: 10,
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(3),
          ),
        ),
        const SizedBox(width: 5),
        Text(
          label,
          style: const TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: AppTheme.textSecondary,
          ),
        ),
      ],
    );
  }
}

class _MonthlyBarData {
  final String key;
  final String label;
  int income = 0;
  int expense = 0;

  _MonthlyBarData({required this.key, required this.label});
}

class _SummaryPill extends StatelessWidget {
  final String label;
  final String amount;
  final IconData icon;
  final Color color;

  const _SummaryPill({
    required this.label,
    required this.amount,
    required this.icon,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        children: [
          CircleAvatar(
            radius: 15,
            backgroundColor: color.withValues(alpha: 0.2),
            child: Icon(icon, size: 16, color: color),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: const TextStyle(
                    fontSize: 11,
                    color: Color(0xFFCBD5E1),
                  ),
                ),
                Text(
                  amount,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: Colors.white,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _CategoryTotal {
  final String name;
  final int amount;

  const _CategoryTotal({required this.name, required this.amount});
}
