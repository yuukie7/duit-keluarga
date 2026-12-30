import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../models/family_model.dart';
import '../../repositories/family_repository.dart';
import '../../theme/app_theme.dart';

class FamilyPage extends StatefulWidget {
  const FamilyPage({super.key});

  @override
  State<FamilyPage> createState() => _FamilyPageState();
}

class _FamilyPageState extends State<FamilyPage> {
  final FamilyRepository _repo = FamilyRepository();

  bool _isLoading = true;
  bool _isBusy = false;
  String? _errorMessage;

  FamilyModel? _family;
  FamilyMemberModel? _me;
  List<FamilyMemberModel> _members = [];

  @override
  void initState() {
    super.initState();
    _loadFamily();
  }

  String _readableError(Object e) {
    if (e is PostgrestException) {
      return e.message;
    }
    return e.toString().replaceFirst('Exception: ', '');
  }

  void _showSnack(String message, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        backgroundColor: isError ? AppTheme.expenseColor : AppTheme.primary,
        content: Text(message),
      ),
    );
  }

  Future<void> _loadFamily() async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      final results = await Future.wait([
        _repo.getCurrentFamily(),
        _repo.getMyMembership(),
        _repo.getFamilyMembers(),
      ]);

      if (!mounted) return;
      setState(() {
        _family = results[0] as FamilyModel?;
        _me = results[1] as FamilyMemberModel?;
        _members = results[2] as List<FamilyMemberModel>;
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _errorMessage = 'Gagal memuat data keluarga: ${_readableError(e)}';
      });
    }
  }

  Future<void> _copyInviteCode() async {
    final code = _family?.inviteCode ?? '';
    if (code.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: code));
    _showSnack('Kode undangan $code berhasil disalin!');
  }

  Future<void> _editFamilyName() async {
    final family = _family;
    if (family == null || !(_me?.isAdmin ?? false)) return;

    final newName = await showDialog<String>(
      context: context,
      builder: (_) => _SingleInputDialog(
        title: 'Ubah Nama Keluarga',
        label: 'Nama Keluarga',
        initialValue: family.name,
        confirmText: 'Simpan',
      ),
    );
    if (newName == null || newName.trim().isEmpty || newName == family.name) {
      return;
    }

    setState(() => _isBusy = true);
    try {
      await _repo.updateFamilyName(familyId: family.id, name: newName);
      _showSnack('Nama keluarga berhasil diperbarui.');
      await _loadFamily();
    } catch (e) {
      _showSnack(_readableError(e), isError: true);
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  Future<void> _editMyName() async {
    final me = _me;
    if (me == null) return;

    final newName = await showDialog<String>(
      context: context,
      builder: (_) => _SingleInputDialog(
        title: 'Ubah Nama Tampilan',
        label: 'Nama Anda (mis: Ayah, Ibu, Budi)',
        initialValue: me.displayName,
        confirmText: 'Simpan',
      ),
    );
    if (newName == null ||
        newName.trim().length < 2 ||
        newName == me.displayName) {
      return;
    }

    setState(() => _isBusy = true);
    try {
      await _repo.updateMyDisplayName(newName);
      _showSnack('Nama tampilan berhasil diperbarui.');
      await _loadFamily();
    } catch (e) {
      _showSnack(_readableError(e), isError: true);
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  Future<void> _regenerateCode() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Ganti Kode Undangan?'),
        content: const Text(
          'Kode lama tidak akan berlaku lagi. Anggota yang sudah bergabung tidak terpengaruh.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Batal'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Ganti Kode'),
          ),
        ],
      ),
    );
    if (confirm != true) return;

    setState(() => _isBusy = true);
    try {
      final newCode = await _repo.regenerateInviteCode();
      _showSnack('Kode undangan baru: $newCode');
      await _loadFamily();
    } catch (e) {
      _showSnack(_readableError(e), isError: true);
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  Future<void> _joinFamilyDialog() async {
    final code = await showDialog<String>(
      context: context,
      builder: (_) => const _SingleInputDialog(
        title: 'Gabung ke Keluarga',
        label: 'Kode Undangan (6 karakter)',
        initialValue: '',
        hintText: 'Contoh: AB12CD',
        confirmText: 'Gabung',
        uppercase: true,
        helperText:
            'Akun pribadi kosong akan otomatis dipindahkan ke dompet keluarga tujuan sebagai Member.',
      ),
    );
    if (code == null || code.trim().isEmpty) return;

    setState(() => _isBusy = true);
    try {
      final result = await _repo.joinFamilyByCode(code);
      _showSnack(
        'Berhasil bergabung ke ${result['family_name'] ?? 'keluarga'}!',
      );
      await _loadFamily();
    } catch (e) {
      _showSnack(_readableError(e), isError: true);
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  Future<void> _toggleMemberRole(FamilyMemberModel member) async {
    final nextRole = member.isAdmin ? 'member' : 'admin';
    setState(() => _isBusy = true);
    try {
      await _repo.updateMemberRole(memberId: member.id, role: nextRole);
      _showSnack(
        'Role ${member.displayName} diubah menjadi ${nextRole == 'admin' ? 'Admin' : 'Member'}.',
      );
      await _loadFamily();
    } catch (e) {
      _showSnack(_readableError(e), isError: true);
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  Future<void> _removeMember(FamilyMemberModel member) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Keluarkan Anggota?'),
        content: Text(
          '${member.displayName} akan dikeluarkan dari dompet keluarga ini dan dipindahkan ke keluarga pribadi baru.',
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
            child: const Text('Keluarkan'),
          ),
        ],
      ),
    );
    if (confirm != true) return;

    setState(() => _isBusy = true);
    try {
      await _repo.removeMember(member.id);
      _showSnack('${member.displayName} berhasil dikeluarkan.');
      await _loadFamily();
    } catch (e) {
      _showSnack(_readableError(e), isError: true);
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  Future<void> _leaveFamily() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Keluar dari Keluarga?'),
        content: const Text(
          'Anda akan keluar dari buku kas bersama ini dan dibuatkan keluarga pribadi baru yang kosong.',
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
            child: const Text('Keluar'),
          ),
        ],
      ),
    );
    if (confirm != true) return;

    setState(() => _isBusy = true);
    try {
      await _repo.leaveFamily();
      _showSnack('Anda telah keluar dan kembali ke keluarga pribadi baru.');
      await _loadFamily();
    } catch (e) {
      _showSnack(_readableError(e), isError: true);
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isAdmin = _me?.isAdmin ?? false;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Anggota Keluarga'),
        actions: [
          IconButton(
            onPressed: _isLoading ? null : _loadFamily,
            icon: const Icon(Icons.refresh_rounded),
            tooltip: 'Muat ulang',
          ),
        ],
      ),
      body: Stack(
        children: [
          if (_isLoading)
            const Center(
              child: CircularProgressIndicator(color: AppTheme.primary),
            )
          else if (_errorMessage != null)
            Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Card(
                  child: Padding(
                    padding: const EdgeInsets.all(20),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          _errorMessage!,
                          textAlign: TextAlign.center,
                          style: const TextStyle(color: AppTheme.textSecondary),
                        ),
                        const SizedBox(height: 12),
                        ElevatedButton.icon(
                          onPressed: _loadFamily,
                          icon: const Icon(Icons.refresh_rounded),
                          label: const Text('Coba Lagi'),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            )
          else
            RefreshIndicator(
              onRefresh: _loadFamily,
              color: AppTheme.primary,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
                children: [
                  // 1. Kartu Info Keluarga & Kode Undangan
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
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                _family?.name ?? 'Keluarga',
                                style: const TextStyle(
                                  fontSize: 20,
                                  fontWeight: FontWeight.w800,
                                  color: Colors.white,
                                ),
                              ),
                            ),
                            if (isAdmin)
                              IconButton(
                                onPressed: _editFamilyName,
                                icon: const Icon(
                                  Icons.edit_rounded,
                                  color: Colors.white70,
                                  size: 20,
                                ),
                                tooltip: 'Ubah nama keluarga',
                              ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          '${_members.length} Anggota • Role Anda: ${isAdmin ? 'Admin' : 'Member'}',
                          style: const TextStyle(
                            fontSize: 12,
                            color: Color(0xFFCBD5E1),
                          ),
                        ),
                        const SizedBox(height: 18),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 12,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.08),
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    const Text(
                                      'Kode Undangan Keluarga',
                                      style: TextStyle(
                                        fontSize: 11,
                                        color: Color(0xFF94A3B8),
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      _family?.inviteCode ?? '-',
                                      style: const TextStyle(
                                        fontSize: 22,
                                        fontWeight: FontWeight.w800,
                                        color: Color(0xFF34D399),
                                        letterSpacing: 3,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              IconButton(
                                onPressed: _copyInviteCode,
                                icon: const Icon(
                                  Icons.copy_rounded,
                                  color: Colors.white,
                                ),
                                tooltip: 'Salin kode',
                              ),
                              if (isAdmin)
                                IconButton(
                                  onPressed: _regenerateCode,
                                  icon: const Icon(
                                    Icons.autorenew_rounded,
                                    color: Colors.white70,
                                  ),
                                  tooltip: 'Ganti kode',
                                ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 10),
                        const Text(
                          'Bagikan kode ini ke pasangan atau anggota keluarga agar mereka bisa bergabung ke buku kas yang sama.',
                          style: TextStyle(
                            fontSize: 11.5,
                            color: Color(0xFF94A3B8),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 20),

                  // 2. Daftar Anggota
                  const Text(
                    'Daftar Anggota',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      color: AppTheme.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Card(
                    child: Column(
                      children: [
                        for (int i = 0; i < _members.length; i++) ...[
                          if (i > 0)
                            const Divider(height: 1, indent: 68, endIndent: 16),
                          _buildMemberTile(_members[i], isAdmin),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: 20),

                  // 3. Keterangan Hak Akses
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: const [
                          Text(
                            'Hak Akses Role',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: AppTheme.textPrimary,
                            ),
                          ),
                          SizedBox(height: 6),
                          Text(
                            '• Admin: kelola akun, saldo awal, anggota, kode undangan, serta edit/hapus semua transaksi.\n• Member: lihat semua saldo/laporan keluarga, catat transaksi baru, dan edit/hapus transaksi miliknya sendiri.',
                            style: TextStyle(
                              fontSize: 12,
                              color: AppTheme.textSecondary,
                              height: 1.45,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 20),

                  // 4. Tombol Gabung ke Keluarga Lain
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton.icon(
                      onPressed: _isBusy ? null : _joinFamilyDialog,
                      icon: const Icon(Icons.group_add_rounded),
                      label: const Text('Gabung dengan Kode Undangan'),
                    ),
                  ),
                  if (_members.length > 1) ...[
                    const SizedBox(height: 10),
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton.icon(
                        onPressed: _isBusy ? null : _leaveFamily,
                        style: OutlinedButton.styleFrom(
                          foregroundColor: AppTheme.expenseColor,
                          side: const BorderSide(color: AppTheme.expenseColor),
                        ),
                        icon: const Icon(Icons.exit_to_app_rounded),
                        label: const Text('Keluar dari Keluarga Ini'),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          if (_isBusy)
            Container(
              color: Colors.black.withValues(alpha: 0.12),
              child: const Center(
                child: CircularProgressIndicator(color: AppTheme.primary),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildMemberTile(FamilyMemberModel member, bool viewerIsAdmin) {
    final isMe = member.userId == _me?.userId;
    final initial = member.displayName.isNotEmpty
        ? member.displayName.substring(0, 1).toUpperCase()
        : '?';
    final badgeColor =
        member.isAdmin ? AppTheme.primary : AppTheme.transferColor;

    return ListTile(
      leading: CircleAvatar(
        backgroundColor: badgeColor.withValues(alpha: 0.14),
        child: Text(
          initial,
          style: TextStyle(
            fontWeight: FontWeight.w800,
            color: badgeColor,
          ),
        ),
      ),
      title: Row(
        children: [
          Flexible(
            child: Text(
              isMe ? '${member.displayName} (Anda)' : member.displayName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
            decoration: BoxDecoration(
              color: badgeColor.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(
              member.isAdmin ? 'Admin' : 'Member',
              style: TextStyle(
                fontSize: 10.5,
                fontWeight: FontWeight.w700,
                color: badgeColor,
              ),
            ),
          ),
        ],
      ),
      subtitle: Text(
        member.email,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontSize: 12, color: AppTheme.textSecondary),
      ),
      trailing: isMe
          ? IconButton(
              onPressed: _editMyName,
              icon: const Icon(Icons.edit_outlined, size: 19),
              tooltip: 'Ubah nama tampilan',
            )
          : (viewerIsAdmin
              ? PopupMenuButton<String>(
                  onSelected: (value) {
                    if (value == 'toggle_role') {
                      _toggleMemberRole(member);
                    } else if (value == 'remove') {
                      _removeMember(member);
                    }
                  },
                  itemBuilder: (_) => [
                    PopupMenuItem(
                      value: 'toggle_role',
                      child: Text(
                        member.isAdmin
                            ? 'Ubah menjadi Member'
                            : 'Jadikan Admin',
                      ),
                    ),
                    const PopupMenuItem(
                      value: 'remove',
                      child: Text(
                        'Keluarkan dari keluarga',
                        style: TextStyle(color: AppTheme.expenseColor),
                      ),
                    ),
                  ],
                )
              : null),
    );
  }
}

class _SingleInputDialog extends StatefulWidget {
  final String title;
  final String label;
  final String initialValue;
  final String? hintText;
  final String? helperText;
  final String confirmText;
  final bool uppercase;

  const _SingleInputDialog({
    required this.title,
    required this.label,
    required this.initialValue,
    this.hintText,
    this.helperText,
    required this.confirmText,
    this.uppercase = false,
  });

  @override
  State<_SingleInputDialog> createState() => _SingleInputDialogState();
}

class _SingleInputDialogState extends State<_SingleInputDialog> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialValue);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            controller: _controller,
            autofocus: true,
            textCapitalization: widget.uppercase
                ? TextCapitalization.characters
                : TextCapitalization.words,
            decoration: InputDecoration(
              labelText: widget.label,
              hintText: widget.hintText,
            ),
          ),
          if (widget.helperText != null) ...[
            const SizedBox(height: 10),
            Text(
              widget.helperText!,
              style: const TextStyle(
                fontSize: 12,
                color: AppTheme.textSecondary,
              ),
            ),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Batal'),
        ),
        ElevatedButton(
          onPressed: () {
            final text = widget.uppercase
                ? _controller.text.trim().toUpperCase()
                : _controller.text.trim();
            Navigator.pop(context, text);
          },
          child: Text(widget.confirmText),
        ),
      ],
    );
  }
}
