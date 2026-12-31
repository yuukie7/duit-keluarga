import 'dart:typed_data';

import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import '../models/account_model.dart';
import '../models/transaction_model.dart';
import '../repositories/transaction_repository.dart';

class PdfReportService {
  static final NumberFormat _currency = NumberFormat.currency(
    locale: 'id_ID',
    symbol: 'Rp ',
    decimalDigits: 0,
  );

  static Future<Uint8List> buildMonthlyReportPdf({
    required DateTime month,
    required MonthlySummary summary,
    required List<AccountModel> accounts,
    List<AccountModel> liabilityAccounts = const [],
    required List<TransactionModel> transactions,
  }) async {
    final doc = pw.Document();
    final monthLabel = DateFormat('MMMM yyyy', 'id_ID').format(month);
    final printedAt = DateFormat(
      'd MMM yyyy HH:mm',
      'id_ID',
    ).format(DateTime.now());

    // Pisahkan akun aset & akun hutang / kewajiban
    final assetAccounts = accounts
        .where((a) => a.accountGroup != 'liability')
        .toList();
    final resolvedLiabilities = liabilityAccounts.isNotEmpty
        ? liabilityAccounts
        : accounts.where((a) => a.accountGroup == 'liability').toList();

    final totalAssetInitial = assetAccounts.fold<int>(
      0,
      (sum, a) => sum + a.initialBalance,
    );
    final totalAssetCurrent = assetAccounts.fold<int>(
      0,
      (sum, a) => sum + a.currentBalance,
    );
    final totalLiabilityInitial = resolvedLiabilities.fold<int>(
      0,
      (sum, a) => sum + a.initialBalance,
    );
    final totalLiabilityCurrent = resolvedLiabilities.fold<int>(
      0,
      (sum, a) => sum + a.currentBalance,
    );

    // Hitung pengeluaran per kategori bulan ini
    final Map<String, int> expenseByCategory = {};
    final confirmedTxs = transactions
        .where((t) => t.status == 'confirmed')
        .toList();

    for (final tx in confirmedTxs) {
      if (tx.type == 'expense') {
        final name = tx.categoryName ?? 'Lain-lain';
        expenseByCategory[name] = (expenseByCategory[name] ?? 0) + tx.amount;
      }
    }

    final topExpenses = expenseByCategory.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));

    final primaryColor = PdfColor.fromHex('#0F766E');
    final lightBg = PdfColor.fromHex('#F8FAFC');
    final borderColor = PdfColor.fromHex('#CBD5E1');
    final incomeColor = PdfColor.fromHex('#059669');
    final expenseColor = PdfColor.fromHex('#DC2626');
    final liabilityColor = PdfColor.fromHex('#B45309');

    doc.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(28),
        header: (context) => pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              crossAxisAlignment: pw.CrossAxisAlignment.end,
              children: [
                pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    pw.Text(
                      'Duit Keluarga',
                      style: pw.TextStyle(
                        fontSize: 22,
                        fontWeight: pw.FontWeight.bold,
                        color: primaryColor,
                      ),
                    ),
                    pw.Text(
                      'Laporan Ringkasan Keuangan Bulanan',
                      style: const pw.TextStyle(
                        fontSize: 12,
                        color: PdfColors.grey700,
                      ),
                    ),
                  ],
                ),
                pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.end,
                  children: [
                    pw.Text(
                      'Periode: $monthLabel',
                      style: pw.TextStyle(
                        fontSize: 11,
                        fontWeight: pw.FontWeight.bold,
                      ),
                    ),
                    pw.Text(
                      'Dicetak: $printedAt',
                      style: const pw.TextStyle(
                        fontSize: 9,
                        color: PdfColors.grey600,
                      ),
                    ),
                  ],
                ),
              ],
            ),
            pw.SizedBox(height: 8),
            pw.Divider(color: primaryColor, thickness: 1.5),
            pw.SizedBox(height: 10),
          ],
        ),
        footer: (context) => pw.Container(
          alignment: pw.Alignment.centerRight,
          margin: const pw.EdgeInsets.only(top: 10),
          child: pw.Text(
            'Halaman ${context.pageNumber} dari ${context.pagesCount}',
            style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey600),
          ),
        ),
        build: (context) => [
          // 1. Ringkasan Eksekutif (Posisi Keuangan & Arus Kas)
          pw.Row(
            children: [
              _summaryBox(
                label: 'Total Aset',
                value: _currency.format(summary.totalBalance),
                bgColor: lightBg,
                borderColor: borderColor,
                valueColor: primaryColor,
              ),
              pw.SizedBox(width: 8),
              _summaryBox(
                label: 'Total Hutang',
                value: _currency.format(summary.totalLiability),
                bgColor: lightBg,
                borderColor: borderColor,
                valueColor: liabilityColor,
              ),
              pw.SizedBox(width: 8),
              _summaryBox(
                label: 'Kekayaan Bersih',
                value: _currency.format(summary.netWorth),
                bgColor: lightBg,
                borderColor: borderColor,
                valueColor: summary.netWorth >= 0 ? primaryColor : expenseColor,
              ),
            ],
          ),
          pw.SizedBox(height: 8),
          pw.Row(
            children: [
              _summaryBox(
                label: 'Total Pemasukan',
                value: _currency.format(summary.totalIncome),
                bgColor: lightBg,
                borderColor: borderColor,
                valueColor: incomeColor,
              ),
              pw.SizedBox(width: 8),
              _summaryBox(
                label: 'Total Pengeluaran',
                value: _currency.format(summary.totalExpense),
                bgColor: lightBg,
                borderColor: borderColor,
                valueColor: expenseColor,
              ),
              pw.SizedBox(width: 8),
              _summaryBox(
                label: 'Arus Kas Bersih',
                value: _currency.format(summary.netCashflow),
                bgColor: lightBg,
                borderColor: borderColor,
                valueColor: summary.netCashflow >= 0
                    ? incomeColor
                    : expenseColor,
              ),
            ],
          ),
          pw.SizedBox(height: 18),

          // 2. Saldo per Akun Aset
          pw.Text(
            'Saldo per Akun Aset',
            style: pw.TextStyle(fontSize: 13, fontWeight: pw.FontWeight.bold),
          ),
          pw.SizedBox(height: 6),
          if (assetAccounts.isEmpty)
            pw.Text(
              'Belum ada data akun aset.',
              style: const pw.TextStyle(fontSize: 10),
            )
          else ...[
            pw.TableHelper.fromTextArray(
              headers: [
                'Kode',
                'Nama Akun',
                'Kelompok',
                'Saldo Awal',
                'Saldo Akhir',
              ],
              data: assetAccounts
                  .map(
                    (a) => [
                      a.code,
                      a.name,
                      a.subGroup,
                      _currency.format(a.initialBalance),
                      _currency.format(a.currentBalance),
                    ],
                  )
                  .toList(),
              headerStyle: pw.TextStyle(
                fontWeight: pw.FontWeight.bold,
                color: PdfColors.white,
                fontSize: 9,
              ),
              headerDecoration: pw.BoxDecoration(color: primaryColor),
              cellStyle: const pw.TextStyle(fontSize: 9),
              cellAlignments: {
                0: pw.Alignment.centerLeft,
                1: pw.Alignment.centerLeft,
                2: pw.Alignment.centerLeft,
                3: pw.Alignment.centerRight,
                4: pw.Alignment.centerRight,
              },
              border: pw.TableBorder.all(color: borderColor, width: 0.5),
              rowDecoration: pw.BoxDecoration(color: PdfColors.white),
              oddRowDecoration: pw.BoxDecoration(color: lightBg),
            ),
            pw.SizedBox(height: 4),
            pw.Align(
              alignment: pw.Alignment.centerRight,
              child: pw.Text(
                'Total Aset — Saldo Awal: ${_currency.format(totalAssetInitial)} | Saldo Akhir: ${_currency.format(totalAssetCurrent)}',
                style: pw.TextStyle(
                  fontSize: 9,
                  fontWeight: pw.FontWeight.bold,
                  color: primaryColor,
                ),
              ),
            ),
          ],
          pw.SizedBox(height: 18),

          // 3. Saldo Hutang / Kewajiban
          pw.Text(
            'Saldo Hutang / Kewajiban',
            style: pw.TextStyle(fontSize: 13, fontWeight: pw.FontWeight.bold),
          ),
          pw.SizedBox(height: 6),
          if (resolvedLiabilities.isEmpty)
            pw.Text(
              'Belum ada akun hutang / kewajiban.',
              style: const pw.TextStyle(fontSize: 10),
            )
          else ...[
            pw.TableHelper.fromTextArray(
              headers: [
                'Kode',
                'Nama Akun',
                'Kelompok',
                'Hutang Awal',
                'Sisa Hutang',
              ],
              data: resolvedLiabilities
                  .map(
                    (a) => [
                      a.code,
                      a.name,
                      a.subGroup,
                      _currency.format(a.initialBalance),
                      _currency.format(a.currentBalance),
                    ],
                  )
                  .toList(),
              headerStyle: pw.TextStyle(
                fontWeight: pw.FontWeight.bold,
                color: PdfColors.white,
                fontSize: 9,
              ),
              headerDecoration: pw.BoxDecoration(color: liabilityColor),
              cellStyle: const pw.TextStyle(fontSize: 9),
              cellAlignments: {
                0: pw.Alignment.centerLeft,
                1: pw.Alignment.centerLeft,
                2: pw.Alignment.centerLeft,
                3: pw.Alignment.centerRight,
                4: pw.Alignment.centerRight,
              },
              border: pw.TableBorder.all(color: borderColor, width: 0.5),
              rowDecoration: pw.BoxDecoration(color: PdfColors.white),
              oddRowDecoration: pw.BoxDecoration(color: lightBg),
            ),
            pw.SizedBox(height: 4),
            pw.Align(
              alignment: pw.Alignment.centerRight,
              child: pw.Text(
                'Total Hutang — Hutang Awal: ${_currency.format(totalLiabilityInitial)} | Sisa Hutang: ${_currency.format(totalLiabilityCurrent)}',
                style: pw.TextStyle(
                  fontSize: 9,
                  fontWeight: pw.FontWeight.bold,
                  color: liabilityColor,
                ),
              ),
            ),
          ],
          pw.SizedBox(height: 18),

          // 4. Pengeluaran per Kategori
          pw.Text(
            'Pengeluaran per Kategori',
            style: pw.TextStyle(fontSize: 13, fontWeight: pw.FontWeight.bold),
          ),
          pw.SizedBox(height: 6),
          if (topExpenses.isEmpty)
            pw.Text(
              'Belum ada pengeluaran pada periode ini.',
              style: const pw.TextStyle(fontSize: 10),
            )
          else
            pw.TableHelper.fromTextArray(
              headers: ['Kategori', 'Jumlah', 'Persentase'],
              data: topExpenses.map((e) {
                final pct = summary.totalExpense > 0
                    ? (e.value / summary.totalExpense * 100).toStringAsFixed(1)
                    : '0.0';
                return [e.key, _currency.format(e.value), '$pct%'];
              }).toList(),
              headerStyle: pw.TextStyle(
                fontWeight: pw.FontWeight.bold,
                color: PdfColors.white,
                fontSize: 9,
              ),
              headerDecoration: pw.BoxDecoration(color: expenseColor),
              cellStyle: const pw.TextStyle(fontSize: 9),
              cellAlignments: {
                0: pw.Alignment.centerLeft,
                1: pw.Alignment.centerRight,
                2: pw.Alignment.centerRight,
              },
              border: pw.TableBorder.all(color: borderColor, width: 0.5),
              rowDecoration: pw.BoxDecoration(color: PdfColors.white),
              oddRowDecoration: pw.BoxDecoration(color: lightBg),
            ),
          pw.SizedBox(height: 18),

          // 5. Rincian Transaksi
          pw.Text(
            'Rincian Transaksi ($monthLabel)',
            style: pw.TextStyle(fontSize: 13, fontWeight: pw.FontWeight.bold),
          ),
          pw.SizedBox(height: 6),
          if (confirmedTxs.isEmpty)
            pw.Text(
              'Belum ada transaksi terkonfirmasi pada periode ini.',
              style: const pw.TextStyle(fontSize: 10),
            )
          else
            pw.TableHelper.fromTextArray(
              headers: [
                'Tanggal',
                'Jenis',
                'Kategori / Keterangan',
                'Akun',
                'Nominal',
              ],
              data: confirmedTxs.map((tx) {
                final dateStr = DateFormat('dd/MM/yy')
                    .format(tx.transactionDate);
                final jenis = tx.type == 'income'
                    ? 'Masuk'
                    : (tx.type == 'transfer' ? 'Transfer' : 'Keluar');
                final ket = tx.type == 'transfer'
                    ? '${tx.accountName ?? '-'} -> ${tx.toAccountName ?? '-'}'
                    : [
                        if (tx.categoryName != null) tx.categoryName!,
                        if (tx.merchant != null && tx.merchant!.isNotEmpty)
                          tx.merchant!,
                        if (tx.note != null && tx.note!.isNotEmpty) tx.note!,
                      ].join(' - ');
                final akun = tx.accountName ?? '-';
                final sign = tx.type == 'income'
                    ? '+'
                    : (tx.type == 'transfer' ? '' : '-');
                return [
                  dateStr,
                  jenis,
                  ket.isEmpty ? '-' : ket,
                  akun,
                  '$sign${_currency.format(tx.amount)}',
                ];
              }).toList(),
              headerStyle: pw.TextStyle(
                fontWeight: pw.FontWeight.bold,
                color: PdfColors.white,
                fontSize: 9,
              ),
              headerDecoration: pw.BoxDecoration(color: primaryColor),
              cellStyle: const pw.TextStyle(fontSize: 8.5),
              cellAlignments: {
                0: pw.Alignment.centerLeft,
                1: pw.Alignment.centerLeft,
                2: pw.Alignment.centerLeft,
                3: pw.Alignment.centerLeft,
                4: pw.Alignment.centerRight,
              },
              border: pw.TableBorder.all(color: borderColor, width: 0.5),
              rowDecoration: pw.BoxDecoration(color: PdfColors.white),
              oddRowDecoration: pw.BoxDecoration(color: lightBg),
            ),
        ],
      ),
    );

    return doc.save();
  }

  static Future<void> shareMonthlyReport({
    required DateTime month,
    required MonthlySummary summary,
    required List<AccountModel> accounts,
    List<AccountModel> liabilityAccounts = const [],
    required List<TransactionModel> transactions,
  }) async {
    final bytes = await buildMonthlyReportPdf(
      month: month,
      summary: summary,
      accounts: accounts,
      liabilityAccounts: liabilityAccounts,
      transactions: transactions,
    );
    final fileName =
        'Laporan_DuitKeluarga_${DateFormat('yyyy_MM').format(month)}.pdf';

    await Printing.sharePdf(bytes: bytes, filename: fileName);
  }

  static pw.Widget _summaryBox({
    required String label,
    required String value,
    required PdfColor bgColor,
    required PdfColor borderColor,
    required PdfColor valueColor,
  }) {
    return pw.Expanded(
      child: pw.Container(
        padding: const pw.EdgeInsets.all(8),
        decoration: pw.BoxDecoration(
          color: bgColor,
          borderRadius: const pw.BorderRadius.all(pw.Radius.circular(6)),
          border: pw.Border.all(color: borderColor, width: 0.6),
        ),
        child: pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Text(
              label,
              style: const pw.TextStyle(
                fontSize: 7.5,
                color: PdfColors.grey700,
              ),
            ),
            pw.SizedBox(height: 3),
            pw.Text(
              value,
              style: pw.TextStyle(
                fontSize: 10.5,
                fontWeight: pw.FontWeight.bold,
                color: valueColor,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
