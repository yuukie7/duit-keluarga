import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../models/account_model.dart';
import '../../models/family_model.dart';
import '../../repositories/family_repository.dart';
import '../../repositories/transaction_repository.dart';
import '../../theme/app_theme.dart';

class _EditableAccount {
  final AccountModel model;
  int draftInitialBalance;

  _EditableAccount({required this.model, required this.draftInitialBalance});

  bool get isChanged => draftInitialBalance != model.initialBalance;
}

class OpeningBalancePage extends StatefulWidget {
  final bool isOnboarding;
  final VoidCallback? onCompleted;

  const OpeningBalancePage({
    super.key,
    this.isOnboarding = false,
    this.onCompleted,
  });

  @override
  State<OpeningBalancePage> createState() => _OpeningBalancePageState();
}

class _OpeningBalancePageState extends State<OpeningBalancePage> {
  final TransactionRepository _repo = TransactionRepository();
  final FamilyRepository _familyRepo = FamilyRepository();
  final NumberFormat _currency = NumberFormat.currency(
    locale: 'id_ID',
    symbol: 'Rp ',
    decimalDigits: 0,
  );
  final NumberFormat _decimal = NumberFormat.decimalPattern('id_ID');

  final List<_EditableAccount> _accounts = [];
  final Map<String, TextEditingController> _controllers = {};

  FamilyMemberModel? _membership;
  bool _isLoading = true;
  bool _isSaving = false;
  String? _errorMessage;

  bool get _isAdmin => _membership?.isAdmin ?? false;

  @override
  void initState() {
    super.initState();
    _loadAccounts();
  }

  @override
  void dispose() {
    for (final c in _controllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _loadAccounts() async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      final user = Supabase.instance.client.auth.currentUser;
      if (user == null) {
        setState(() {
          _isLoading = false;
          _errorMessage = 'Belum login. Silakan login terlebih dahulu.';
        });
        return;
      }

      final results = await Future.wait([
        _repo.getAccountsWithBalances(),
        _familyRepo.getMyMembership(),
      ]);
      final fetched = results[0] as List<AccountModel>;
      final membership = results[1] as FamilyMemberModel?;
      final sortedAccounts = [
        ...fetched.where((a) => a.accountGroup == 'asset'),
        ...fetched.where((a) => a.accountGroup == 'liability'),
      ];

      for (final c in _controllers.values) {
        c.dispose();
      }
      _controllers.clear();
      _accounts.clear();

      for (final acc in sortedAccounts) {
        _accounts.add(
          _EditableAccount(model: acc, draftInitialBalance: acc.initialBalance),
        );
        _controllers[acc.id] = TextEditingController(
          text: acc.initialBalance > 0
              ? _decimal.format(acc.initialBalance)
              : '',
        );
      }

      if (!mounted) return;
      setState(() {
        _membership = membership;
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _errorMessage = 'Gagal memuat akun dari Supabase: $e';
      });
    }
  }

  int get _totalAssetOpeningBalance => _accounts
      .where((a) => a.model.accountGroup == 'asset')
      .fold(0, (sum, item) => sum + item.draftInitialBalance);

  int get _totalLiabilityOpeningBalance => _accounts
      .where((a) => a.model.accountGroup == 'liability')
      .fold(0, (sum, item) => sum + item.draftInitialBalance);

  int get _netOpeningWorth =>
      _totalAssetOpeningBalance - _totalLiabilityOpeningBalance;

  void _onBalanceChanged(_EditableAccount acc, String rawText) {
    final digitsOnly = rawText.replaceAll(RegExp(r'[^0-9]'), '');
    final value = int.tryParse(digitsOnly) ?? 0;

    setState(() {
      acc.draftInitialBalance = value;
    });

    final formatted = value > 0 ? _decimal.format(value) : '';
    final controller = _controllers[acc.model.id]!;
    if (controller.text != formatted) {
      controller.value = TextEditingValue(
        text: formatted,
        selection: TextSelection.collapsed(offset: formatted.length),
      );
    }
  }

  Future<void> _saveOpeningBalances() async {
    if (!_isAdmin) return;

    final changed = _accounts.where((a) => a.isChanged).toList();
    if (changed.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Tidak ada perubahan saldo awal.')),
      );
      return;
    }

    setState(() => _isSaving = true);

    try {
      await Future.wait(
        changed.map(
          (item) => _repo.updateInitialBalance(
            accountId: item.model.id,
            initialBalance: item.draftInitialBalance,
          ),
        ),
      );

      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: AppTheme.primary,
          content: Text(
            _totalLiabilityOpeningBalance > 0
                ? '${changed.length} akun disimpan! Aset: ${_currency.format(_totalAssetOpeningBalance)} • Hutang: ${_currency.format(_totalLiabilityOpeningBalance)}'
                : '${changed.length} akun disimpan! Total saldo awal: ${_currency.format(_totalAssetOpeningBalance)}',
          ),
        ),
      );

      await _loadAccounts();
      widget.onCompleted?.call();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: AppTheme.expenseColor,
          content: Text('Gagal menyimpan saldo awal: $e'),
        ),
      );
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  String _nextAccountCode(String accountGroup) {
    final prefix = accountGroup == 'liability' ? 2000 : 1000;
    final existingCodes = _accounts.map((a) => a.model.code).toSet();
    int maxNum = prefix;
    for (final acc in _accounts) {
      if (acc.model.accountGroup != accountGroup) continue;
      final parsed = int.tryParse(acc.model.code);
      if (parsed != null && parsed >= prefix && parsed < prefix + 1000) {
        if (parsed > maxNum) maxNum = parsed;
      }
    }
    int candidate = maxNum + 1;
    while (existingCodes.contains(candidate.toString())) {
      candidate++;
    }
    return candidate.toString();
  }

  void _showAddAccountDialog() {
    if (!_isAdmin) return;

    const assetSubGroups = [
      'Tunai & Bank',
      'E-Wallet',
      'Tabungan',
      'Investasi',
    ];
    const liabilitySubGroups = [
      'Kartu Kredit',
      'Cicilan & KPR',
      'Cicilan Kendaraan',
      'Utang Lain',
    ];

    final nameController = TextEditingController();
    final initialBalanceController = TextEditingController();
    String selectedAccountGroup = 'asset';
    String selectedSubGroup = assetSubGroups.first;

    showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) {
          final isLiability = selectedAccountGroup == 'liability';
          final currentSubGroups = isLiability
              ? liabilitySubGroups
              : assetSubGroups;

          return AlertDialog(
            title: const Text('Tambah Akun Baru'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  DropdownButtonFormField<String>(
                    initialValue: selectedAccountGroup,
                    decoration: const InputDecoration(labelText: 'Jenis Akun'),
                    items: const [
                      DropdownMenuItem(
                        value: 'asset',
                        child: Text('Aset (Kas / Bank / E-Wallet)'),
                      ),
                      DropdownMenuItem(
                        value: 'liability',
                        child: Text('Hutang / Kewajiban'),
                      ),
                    ],
                    onChanged: (val) {
                      if (val != null && val != selectedAccountGroup) {
                        setDialogState(() {
                          selectedAccountGroup = val;
                          selectedSubGroup = val == 'liability'
                              ? liabilitySubGroups.first
                              : assetSubGroups.first;
                        });
                      }
                    },
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: nameController,
                    decoration: InputDecoration(
                      labelText: 'Nama Akun',
                      hintText: isLiability
                          ? 'Mis: Kartu Kredit BCA, KPR, Cicilan Motor'
                          : 'Mis: Bank BNI, BSI, SeaBank, GoPay',
                    ),
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    key: ValueKey('subgroup-$selectedAccountGroup'),
                    initialValue: selectedSubGroup,
                    decoration: const InputDecoration(labelText: 'Kelompok'),
                    items: [
                      for (final sg in currentSubGroups)
                        DropdownMenuItem(value: sg, child: Text(sg)),
                    ],
                    onChanged: (val) {
                      if (val != null) {
                        setDialogState(() => selectedSubGroup = val);
                      }
                    },
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: initialBalanceController,
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    decoration: InputDecoration(
                      labelText: isLiability
                          ? 'Sisa Hutang Awal (opsional)'
                          : 'Saldo Awal (opsional)',
                      prefixText: 'Rp ',
                      hintText: '0',
                      helperText: isLiability
                          ? 'Isi angka positif sebesar sisa hutang saat ini.'
                          : null,
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: const Text('Batal'),
              ),
              ElevatedButton(
                onPressed: () async {
                  final name = nameController.text.trim();
                  if (name.isEmpty) return;

                  final digitsOnly = initialBalanceController.text.replaceAll(
                    RegExp(r'[^0-9]'),
                    '',
                  );
                  final initialBalance = int.tryParse(digitsOnly) ?? 0;
                  final accountGroup = selectedAccountGroup;
                  final subGroup = selectedSubGroup;

                  Navigator.pop(dialogContext);
                  try {
                    final newCode = _nextAccountCode(accountGroup);
                    await _repo.createAccount(
                      code: newCode,
                      name: name,
                      accountGroup: accountGroup,
                      subGroup: subGroup,
                      initialBalance: initialBalance,
                    );
                    await _loadAccounts();
                    if (!mounted) return;
                    ScaffoldMessenger.of(this.context).showSnackBar(
                      SnackBar(
                        backgroundColor: AppTheme.primary,
                        content: Text(
                          'Akun "$name" (Kode $newCode) berhasil ditambahkan.',
                        ),
                      ),
                    );
                  } catch (e) {
                    if (!mounted) return;
                    ScaffoldMessenger.of(this.context).showSnackBar(
                      SnackBar(
                        backgroundColor: AppTheme.expenseColor,
                        content: Text('Gagal menambah akun: $e'),
                      ),
                    );
                  }
                },
                child: const Text('Tambah'),
              ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _openFamilyPage() async {
    await context.push('/family');
    if (mounted) _loadAccounts();
  }

  Future<void> _logout() async {
    await Supabase.instance.client.auth.signOut();
    if (!mounted) return;
    context.go('/login');
  }

  IconData _iconForSubGroup(String subGroup) {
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

  Color _colorForSubGroup(String subGroup) {
    switch (subGroup) {
      case 'E-Wallet':
        return const Color(0xFF00AED6);
      case 'Tabungan':
        return const Color(0xFFF59E0B);
      case 'Investasi':
        return const Color(0xFF8B5CF6);
      case 'Kartu Kredit':
        return AppTheme.expenseColor;
      case 'Cicilan & KPR':
        return const Color(0xFFDC2626);
      case 'Cicilan Kendaraan':
        return const Color(0xFFEA580C);
      case 'Utang Lain':
        return const Color(0xFFE11D48);
      default:
        return AppTheme.primary;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Saldo Awal Akun'),
        actions: [
          IconButton(
            onPressed: _openFamilyPage,
            icon: const Icon(Icons.group_rounded),
            tooltip: 'Anggota Keluarga',
          ),
          if (_isAdmin)
            TextButton.icon(
              onPressed: _showAddAccountDialog,
              icon: const Icon(Icons.add_rounded, size: 18),
              label: const Text('Akun'),
            ),
          IconButton(
            onPressed: _logout,
            icon: const Icon(Icons.logout_rounded),
            tooltip: 'Keluar',
          ),
        ],
      ),
      body: _isLoading
          ? const Center(
              child: CircularProgressIndicator(color: AppTheme.primary),
            )
          : _errorMessage != null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Card(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          _errorMessage!,
                          textAlign: TextAlign.center,
                          style: const TextStyle(color: AppTheme.textSecondary),
                        ),
                        const SizedBox(height: 16),
                        ElevatedButton.icon(
                          onPressed: _loadAccounts,
                          icon: const Icon(Icons.refresh_rounded),
                          label: const Text('Coba Lagi'),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            )
          : Column(
              children: [
                Expanded(
                  child: RefreshIndicator(
                    onRefresh: _loadAccounts,
                    color: AppTheme.primary,
                    child: _buildList(),
                  ),
                ),
                if (_isAdmin)
                  SafeArea(
                    top: false,
                    child: Container(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                      decoration: const BoxDecoration(
                        color: Colors.white,
                        border: Border(
                          top: BorderSide(color: Color(0xFFE2E8F0)),
                        ),
                      ),
                      child: SizedBox(
                        width: double.infinity,
                        child: ElevatedButton.icon(
                          onPressed: _isSaving ? null : _saveOpeningBalances,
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
                            widget.isOnboarding
                                ? 'Simpan & Mulai Pakai'
                                : 'Simpan Saldo Awal',
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
    );
  }

  Widget _buildList() {
    final assetItems = _accounts
        .where((e) => e.model.accountGroup == 'asset')
        .toList();
    final liabilityItems = _accounts
        .where((e) => e.model.accountGroup == 'liability')
        .toList();
    final assetGroups = assetItems
        .map((e) => e.model.subGroup)
        .toSet()
        .toList();
    final liabilityGroups = liabilityItems
        .map((e) => e.model.subGroup)
        .toSet()
        .toList();

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      children: [
        // Shortcut Anggota Keluarga
        Card(
          child: ListTile(
            onTap: _openFamilyPage,
            leading: CircleAvatar(
              backgroundColor: AppTheme.primary.withValues(alpha: 0.12),
              child: const Icon(Icons.group_rounded, color: AppTheme.primary),
            ),
            title: const Text(
              'Anggota Keluarga & Kode Undangan',
              style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
            ),
            subtitle: Text(
              'Role Anda: ${_isAdmin ? 'Admin' : 'Member'} • Tap untuk kelola/gabung',
              style: const TextStyle(
                fontSize: 12,
                color: AppTheme.textSecondary,
              ),
            ),
            trailing: const Icon(Icons.chevron_right_rounded),
          ),
        ),
        const SizedBox(height: 12),

        if (!_isAdmin) ...[
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0xFFEFF6FF),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: const Color(0xFFBFDBFE)),
            ),
            child: const Row(
              children: [
                Icon(
                  Icons.lock_outline_rounded,
                  size: 18,
                  color: AppTheme.transferColor,
                ),
                SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Mode Member: Anda dapat melihat saldo awal, namun hanya Admin keluarga yang bisa mengubahnya atau menambah akun.',
                    style: TextStyle(fontSize: 12, color: AppTheme.textPrimary),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
        ],

        Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              colors: [AppTheme.surfaceDark, Color(0xFF1E293B)],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
            borderRadius: BorderRadius.circular(20),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Total Aset / Saldo Awal Keluarga',
                style: TextStyle(fontSize: 13, color: Color(0xFFCBD5E1)),
              ),
              const SizedBox(height: 6),
              Text(
                _currency.format(_totalAssetOpeningBalance),
                style: const TextStyle(
                  fontSize: 28,
                  fontWeight: FontWeight.w800,
                  color: Colors.white,
                  letterSpacing: -0.5,
                ),
              ),
              if (liabilityItems.isNotEmpty) ...[
                const SizedBox(height: 12),
                const Divider(height: 1, color: Color(0xFF334155)),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Hutang Awal',
                            style: TextStyle(
                              fontSize: 11,
                              color: Color(0xFF94A3B8),
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            _currency.format(_totalLiabilityOpeningBalance),
                            style: const TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFFFCA5A5),
                            ),
                          ),
                        ],
                      ),
                    ),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          const Text(
                            'Kekayaan Bersih Awal',
                            style: TextStyle(
                              fontSize: 11,
                              color: Color(0xFF94A3B8),
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            _currency.format(_netOpeningWorth),
                            style: const TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFF34D399),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ],
              const SizedBox(height: 10),
              const Row(
                children: [
                  Icon(
                    Icons.info_outline_rounded,
                    size: 16,
                    color: Color(0xFF34D399),
                  ),
                  SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      'Saldo awal dibagikan ke seluruh anggota keluarga & tidak dihitung sebagai Pemasukan bulanan.',
                      style: TextStyle(fontSize: 12, color: Color(0xFF94A3B8)),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 20),
        if (_accounts.isEmpty)
          const Card(
            child: Padding(
              padding: EdgeInsets.all(20),
              child: Text(
                'Belum ada akun di database. Admin dapat menekan "+ Akun" untuk menambahkan.',
                textAlign: TextAlign.center,
                style: TextStyle(color: AppTheme.textSecondary),
              ),
            ),
          )
        else ...[
          for (final group in assetGroups) ...[
            Padding(
              padding: const EdgeInsets.only(bottom: 8, left: 4),
              child: Text(
                group,
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: AppTheme.textPrimary,
                ),
              ),
            ),
            Card(
              child: Column(
                children: [
                  for (
                    int i = 0;
                    i <
                        assetItems
                            .where((a) => a.model.subGroup == group)
                            .length;
                    i++
                  ) ...[
                    if (i > 0)
                      const Divider(height: 1, indent: 64, endIndent: 16),
                    _buildAccountRow(
                      assetItems
                          .where((a) => a.model.subGroup == group)
                          .elementAt(i),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 16),
          ],
          if (liabilityItems.isNotEmpty) ...[
            const SizedBox(height: 4),
            const Padding(
              padding: EdgeInsets.only(bottom: 4, left: 4),
              child: Text(
                'Hutang / Kewajiban',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w800,
                  color: AppTheme.expenseColor,
                ),
              ),
            ),
            const Padding(
              padding: EdgeInsets.only(bottom: 10, left: 4),
              child: Text(
                'Isi sisa hutang saat ini sebagai angka positif. Bayar cicilan via Transfer ke akun hutang akan mengurangi sisa hutang.',
                style: TextStyle(fontSize: 12, color: AppTheme.textSecondary),
              ),
            ),
            for (final group in liabilityGroups) ...[
              Padding(
                padding: const EdgeInsets.only(bottom: 8, left: 4),
                child: Text(
                  group,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: AppTheme.textPrimary,
                  ),
                ),
              ),
              Card(
                child: Column(
                  children: [
                    for (
                      int i = 0;
                      i <
                          liabilityItems
                              .where((a) => a.model.subGroup == group)
                              .length;
                      i++
                    ) ...[
                      if (i > 0)
                        const Divider(height: 1, indent: 64, endIndent: 16),
                      _buildAccountRow(
                        liabilityItems
                            .where((a) => a.model.subGroup == group)
                            .elementAt(i),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 16),
            ],
          ],
        ],
      ],
    );
  }

  Widget _buildAccountRow(_EditableAccount acc) {
    final isLiability = acc.model.accountGroup == 'liability';
    final color = _colorForSubGroup(acc.model.subGroup);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      child: Row(
        children: [
          CircleAvatar(
            radius: 20,
            backgroundColor: color.withValues(alpha: 0.12),
            child: Icon(
              _iconForSubGroup(acc.model.subGroup),
              size: 20,
              color: color,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            flex: 5,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  acc.model.name,
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: AppTheme.textPrimary,
                  ),
                ),
                Text(
                  isLiability
                      ? 'Kode ${acc.model.code} • Hutang'
                      : 'Kode ${acc.model.code}',
                  style: TextStyle(
                    fontSize: 11,
                    color: isLiability
                        ? AppTheme.expenseColor
                        : AppTheme.textSecondary,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            flex: 5,
            child: TextField(
              controller: _controllers[acc.model.id],
              readOnly: !_isAdmin,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              textAlign: TextAlign.right,
              onChanged: (val) => _onBalanceChanged(acc, val),
              decoration: const InputDecoration(
                prefixText: 'Rp ',
                hintText: '0',
                isDense: true,
                contentPadding: EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
              ),
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w700,
                color: !_isAdmin
                    ? AppTheme.textSecondary
                    : isLiability
                    ? AppTheme.expenseColor
                    : AppTheme.textPrimary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
