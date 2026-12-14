import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:uuid/uuid.dart';
import '../models/savings_pocket.dart';
import '../services/storage_service.dart';
import '../services/csv_service.dart';
import '../services/file_io_service.dart';
import '../theme/app_theme.dart';
import '../widgets/currency_input_formatter.dart';
import 'pocket_history_screen.dart';

import '../services/locale_service.dart';

class SavingsScreen extends StatefulWidget {
  final StorageService storageService;
  final LocaleService? localeService;
  final VoidCallback onDataChanged;
  final bool showAppBar;
  final bool? isBalanceHidden;

  const SavingsScreen({
    super.key,
    required this.storageService,
    this.localeService,
    required this.onDataChanged,
    this.showAppBar = true,
    this.isBalanceHidden,
  });

  @override
  State<SavingsScreen> createState() => _SavingsScreenState();
}

class _SavingsScreenState extends State<SavingsScreen> {
  bool _isBalanceHidden = false;
  bool get _effectiveBalanceHidden => widget.isBalanceHidden ?? _isBalanceHidden;

  final NumberFormat _currencyFormat = NumberFormat.currency(
    locale: 'id_ID',
    symbol: 'Rp ',
    decimalDigits: 0,
  );

  String t(String key) => widget.localeService?.t(key) ?? key;

  void _openPocketHistory() {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => PocketHistoryScreen(
          storageService: widget.storageService,
          localeService: widget.localeService,
        ),
      ),
    ).then((_) {
      if (mounted) {
        setState(() {});
        widget.onDataChanged();
      }
    });
  }

  void _confirmDeletePocket(SavingsPocket p) {
    showDialog(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        backgroundColor: AppTheme.surfaceDark,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: const BorderSide(color: AppTheme.borderDark),
        ),
        title: Row(
          children: [
            const Icon(Icons.delete_outline, color: AppTheme.coralRose, size: 22),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                t('deletePocketTitle').replaceAll('{name}', p.name),
                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: AppTheme.textPrimary),
              ),
            ),
          ],
        ),
        content: Text(
          p.currentAmount > 0
              ? t('deletePocketHasBalance').replaceAll('{amount}', _currencyFormat.format(p.currentAmount))
              : t('deletePocketEmpty'),
          style: const TextStyle(fontSize: 13, color: AppTheme.textSecondary, height: 1.4),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogCtx),
            child: Text(t('cancel'), style: const TextStyle(color: AppTheme.textMuted)),
          ),
          ElevatedButton(
            onPressed: () async {
              Navigator.pop(dialogCtx);
              await widget.storageService.deleteSavingsPocketWithRefund(p.id);
              if (mounted) {
                setState(() {});
                widget.onDataChanged();
              }
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTheme.coralRose,
              foregroundColor: Colors.white,
            ),
            child: Text(t('deletePocketBtn'), style: const TextStyle(fontWeight: FontWeight.w700)),
          ),
        ],
      ),
    );
  }

  // Modal Setor / Nabung Masuk
  void _showDepositModal({SavingsPocket? preselectedPocket}) {
    final pockets = widget.storageService.getSavingsPockets();
    final wallets = widget.storageService.getWallets();

    if (pockets.isEmpty) {
      _showCreatePocketDialog();
      return;
    }
    if (wallets.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(t('addWalletFirstAlert')),
          backgroundColor: AppTheme.coralRose,
        ),
      );
      return;
    }

    final now = DateTime.now();
    final categories = widget.storageService.getCategories();
    final expenseCatMap = {
      for (final c in categories)
        if (c.type == 'expense' &&
            c.id != 'cat_savings' &&
            !c.name.toLowerCase().contains('tabung') &&
            !c.name.toLowerCase().contains('pocket') &&
            !c.name.toLowerCase().contains('saving'))
          c.id: c
    };
    final activeBudgets = widget.storageService
        .getBudgets(now.month, now.year)
        .where((b) => expenseCatMap.containsKey(b.categoryId) && b.monthlyLimit > 0)
        .toList();

    String depositSource = 'wallet'; // 'wallet' (Main Balance non-budget) or 'budget' (Monthly Budget)
    String selectedPocketId = preselectedPocket?.id ?? pockets.first.id;
    String selectedWalletId = wallets.first.id;
    String? selectedBudgetCategoryId = activeBudgets.isNotEmpty ? activeBudgets.first.categoryId : null;
    final amountCtrl = TextEditingController();
    final noteCtrl = TextEditingController(text: widget.localeService?.isIndonesian == true ? 'Nabung bulanan' : 'Monthly savings');

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (modalCtx, setModalState) {
            final isBudgetSource = depositSource == 'budget';
            final activeWallet = wallets.firstWhere(
              (w) => w.id == selectedWalletId,
              orElse: () => wallets.first,
            );
            final activeWalletAvailable = widget.storageService.getAvailableWalletBalance(
              activeWallet.id,
              now.month,
              now.year,
            );
            final targetPocket = pockets.firstWhere(
              (p) => p.id == selectedPocketId,
              orElse: () => pockets.first,
            );

            final selectedBudget = (isBudgetSource && activeBudgets.isNotEmpty)
                ? activeBudgets.firstWhere(
                    (b) => b.categoryId == selectedBudgetCategoryId,
                    orElse: () => activeBudgets.first,
                  )
                : null;
            final budgetWalletId = (selectedBudget != null &&
                    selectedBudget.walletId != null &&
                    wallets.any((w) => w.id == selectedBudget.walletId))
                ? selectedBudget.walletId!
                : wallets.first.id;
            final budgetWallet = wallets.firstWhere(
              (w) => w.id == budgetWalletId,
              orElse: () => wallets.first,
            );
            final double budgetAvailableLimit = selectedBudget != null
                ? (selectedBudget.monthlyLimit < budgetWallet.balance
                        ? selectedBudget.monthlyLimit
                        : budgetWallet.balance)
                    .clamp(0.0, double.infinity)
                : 0.0;

            return Container(
              decoration: const BoxDecoration(
                color: AppTheme.surfaceDark,
                borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
                border: Border(top: BorderSide(color: AppTheme.borderDark, width: 1)),
              ),
              padding: EdgeInsets.only(
                left: 20,
                right: 20,
                top: 16,
                bottom: MediaQuery.of(modalCtx).viewInsets.bottom + 24,
              ),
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
                          color: AppTheme.textMuted.withValues(alpha: 0.4),
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Row(
                      children: [
                        const Icon(Icons.arrow_downward_rounded, color: AppTheme.emeraldGreen, size: 22),
                        const SizedBox(width: 8),
                        Text(
                          t('depositTitle'),
                          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: AppTheme.textPrimary),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),

                    // Pilih Kantong Tujuan
                    Text(
                      preselectedPocket != null ? t('lockedTargetPocket') : t('targetPocketLabel'),
                      style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppTheme.textSecondary),
                    ),
                    const SizedBox(height: 6),
                    if (preselectedPocket != null)
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                        decoration: BoxDecoration(
                          color: AppTheme.surfaceLighter,
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: AppTheme.borderDark),
                        ),
                        child: Row(
                          children: [
                            Container(
                              width: 12,
                              height: 12,
                              decoration: BoxDecoration(color: Color(targetPocket.colorValue), shape: BoxShape.circle),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Text(
                                        targetPocket.name,
                                        style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: AppTheme.textPrimary),
                                      ),
                                      const SizedBox(width: 8),
                                      Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                        decoration: BoxDecoration(
                                          color: AppTheme.emeraldGreen.withValues(alpha: 0.15),
                                          borderRadius: BorderRadius.circular(4),
                                        ),
                                        child: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            const Icon(Icons.lock_outline, size: 10, color: AppTheme.emeraldGreen),
                                            const SizedBox(width: 3),
                                            Text(
                                              widget.localeService?.isIndonesian == true ? 'Target Terkunci' : 'Target Locked',
                                              style: const TextStyle(fontSize: 9, fontWeight: FontWeight.w700, color: AppTheme.emeraldGreen),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 3),
                                  Text(
                                    '${widget.localeService?.isIndonesian == true ? 'Saldo saat ini' : 'Current balance'}: ${_currencyFormat.format(targetPocket.currentAmount)}${targetPocket.targetAmount > 0 ? ' • Target: ${_currencyFormat.format(targetPocket.targetAmount)}' : ''}',
                                    style: const TextStyle(fontSize: 11, color: AppTheme.textMuted),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      )
                    else
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                        decoration: BoxDecoration(
                          color: AppTheme.surfaceLighter,
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: AppTheme.borderDark),
                        ),
                        child: DropdownButtonHideUnderline(
                          child: DropdownButton<String>(
                            value: selectedPocketId,
                            isExpanded: true,
                            dropdownColor: AppTheme.surfaceDark,
                            items: pockets.map((p) {
                              return DropdownMenuItem(
                                value: p.id,
                                child: Row(
                                  children: [
                                    Container(
                                      width: 10,
                                      height: 10,
                                      decoration: BoxDecoration(color: Color(p.colorValue), shape: BoxShape.circle),
                                    ),
                                    const SizedBox(width: 8),
                                    Text(p.name, style: const TextStyle(fontSize: 13, color: AppTheme.textPrimary)),
                                  ],
                                ),
                              );
                            }).toList(),
                            onChanged: (val) {
                              if (val != null) setModalState(() => selectedPocketId = val);
                            },
                          ),
                        ),
                      ),
                    const SizedBox(height: 14),

                    // Pilih Jenis Sumber Dana: Main Balance (Non-Budget) atau Monthly Budget
                    Text(
                      t('depositSourceLabel'),
                      style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppTheme.textSecondary),
                    ),
                    const SizedBox(height: 6),
                    Container(
                      padding: const EdgeInsets.all(4),
                      decoration: BoxDecoration(
                        color: AppTheme.surfaceLighter,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: AppTheme.borderDark),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: GestureDetector(
                              onTap: () => setModalState(() => depositSource = 'wallet'),
                              child: Container(
                                padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 8),
                                decoration: BoxDecoration(
                                  color: !isBudgetSource ? AppTheme.emeraldGreen.withValues(alpha: 0.18) : Colors.transparent,
                                  borderRadius: BorderRadius.circular(9),
                                  border: Border.all(
                                    color: !isBudgetSource ? AppTheme.emeraldGreen.withValues(alpha: 0.5) : Colors.transparent,
                                  ),
                                ),
                                child: Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Icon(
                                      Icons.account_balance_wallet_outlined,
                                      size: 13,
                                      color: !isBudgetSource ? AppTheme.emeraldGreen : AppTheme.textMuted,
                                    ),
                                    const SizedBox(width: 5),
                                    Flexible(
                                      child: Text(
                                        t('depositFromMainBalance'),
                                        style: TextStyle(
                                          fontSize: 11,
                                          fontWeight: !isBudgetSource ? FontWeight.w700 : FontWeight.w500,
                                          color: !isBudgetSource ? AppTheme.emeraldGreen : AppTheme.textMuted,
                                        ),
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 4),
                          Expanded(
                            child: GestureDetector(
                              onTap: () => setModalState(() => depositSource = 'budget'),
                              child: Container(
                                padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 8),
                                decoration: BoxDecoration(
                                  color: isBudgetSource ? AppTheme.cyanAccent.withValues(alpha: 0.18) : Colors.transparent,
                                  borderRadius: BorderRadius.circular(9),
                                  border: Border.all(
                                    color: isBudgetSource ? AppTheme.cyanAccent.withValues(alpha: 0.5) : Colors.transparent,
                                  ),
                                ),
                                child: Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Icon(
                                      Icons.pie_chart_outline_rounded,
                                      size: 13,
                                      color: isBudgetSource ? AppTheme.cyanAccent : AppTheme.textMuted,
                                    ),
                                    const SizedBox(width: 5),
                                    Flexible(
                                      child: Text(
                                        t('depositFromMonthlyBudget'),
                                        style: TextStyle(
                                          fontSize: 11,
                                          fontWeight: isBudgetSource ? FontWeight.w700 : FontWeight.w500,
                                          color: isBudgetSource ? AppTheme.cyanAccent : AppTheme.textMuted,
                                        ),
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),

                    if (!isBudgetSource) ...[
                      // Pilih Sumber Dompet (Hanya saldo bebas non-budget)
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(t('sourceWalletLabel'), style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppTheme.textSecondary)),
                          Text(
                            '${t('available')}: ${_currencyFormat.format(activeWalletAvailable)}',
                            style: TextStyle(
                              fontSize: 11,
                              color: activeWalletAvailable > 0 ? AppTheme.cyanAccent : AppTheme.coralRose,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                        decoration: BoxDecoration(
                          color: AppTheme.surfaceLighter,
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: AppTheme.borderDark),
                        ),
                        child: DropdownButtonHideUnderline(
                          child: DropdownButton<String>(
                            value: selectedWalletId,
                            isExpanded: true,
                            dropdownColor: AppTheme.surfaceDark,
                            items: wallets.map((w) {
                              final availBal = widget.storageService.getAvailableWalletBalance(w.id, now.month, now.year);
                              final isZero = availBal <= 0;
                              return DropdownMenuItem(
                                value: w.id,
                                child: Row(
                                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                  children: [
                                    Flexible(
                                      child: Text(
                                        w.name,
                                        style: TextStyle(
                                          fontSize: 13,
                                          color: isZero ? AppTheme.textMuted : AppTheme.textPrimary,
                                        ),
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Text(
                                      _currencyFormat.format(availBal),
                                      style: TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w700,
                                        color: isZero ? AppTheme.coralRose : AppTheme.emeraldGreen,
                                      ),
                                    ),
                                  ],
                                ),
                              );
                            }).toList(),
                            onChanged: (val) {
                              if (val != null) setModalState(() => selectedWalletId = val);
                            },
                          ),
                        ),
                      ),
                    ] else ...[
                      // Pilih Kategori Monthly Budget
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(t('selectBudgetCategoryLabel'), style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppTheme.textSecondary)),
                          if (selectedBudget != null)
                            Text(
                              '${t('available')}: ${_currencyFormat.format(budgetAvailableLimit)}',
                              style: TextStyle(
                                fontSize: 11,
                                color: budgetAvailableLimit > 0 ? AppTheme.cyanAccent : AppTheme.coralRose,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      if (activeBudgets.isEmpty)
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: AppTheme.surfaceLighter,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: AppTheme.coralRose.withValues(alpha: 0.35)),
                          ),
                          child: Row(
                            children: [
                              const Icon(Icons.info_outline, size: 16, color: AppTheme.coralRose),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  t('noActiveBudgetForDeposit'),
                                  style: const TextStyle(fontSize: 12, color: AppTheme.textSecondary),
                                ),
                              ),
                            ],
                          ),
                        )
                      else ...[
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 14),
                          decoration: BoxDecoration(
                            color: AppTheme.surfaceLighter,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: AppTheme.borderDark),
                          ),
                          child: DropdownButtonHideUnderline(
                            child: DropdownButton<String>(
                              value: selectedBudget?.categoryId,
                              isExpanded: true,
                              dropdownColor: AppTheme.surfaceDark,
                              items: activeBudgets.map((b) {
                                final cat = expenseCatMap[b.categoryId]!;
                                final bWallet = wallets.firstWhere(
                                  (w) => w.id == b.walletId,
                                  orElse: () => wallets.first,
                                );
                                return DropdownMenuItem(
                                  value: b.categoryId,
                                  child: Row(
                                    children: [
                                      Container(
                                        width: 9,
                                        height: 9,
                                        decoration: BoxDecoration(color: Color(cat.colorValue), shape: BoxShape.circle),
                                      ),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        child: Text(
                                          '${cat.name} (${bWallet.name})',
                                          style: const TextStyle(fontSize: 13, color: AppTheme.textPrimary),
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Text(
                                        _currencyFormat.format(b.monthlyLimit),
                                        style: const TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w700,
                                          color: AppTheme.cyanAccent,
                                        ),
                                      ),
                                    ],
                                  ),
                                );
                              }).toList(),
                              onChanged: (val) {
                                if (val != null) setModalState(() => selectedBudgetCategoryId = val);
                              },
                            ),
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          t('budgetDepositHint').replaceAll('{wallet}', budgetWallet.name),
                          style: const TextStyle(fontSize: 11, color: AppTheme.textMuted),
                        ),
                      ],
                    ],
                    const SizedBox(height: 14),

                    // Nominal Input
                    Text(t('nominal'), style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppTheme.textSecondary)),
                    const SizedBox(height: 6),
                    TextField(
                      controller: amountCtrl,
                      keyboardType: TextInputType.number,
                      inputFormatters: [ThousandsSeparatorInputFormatter()],
                      style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: AppTheme.emeraldGreen),
                      decoration: InputDecoration(
                        prefixText: 'Rp ',
                        prefixStyle: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: AppTheme.textMuted),
                        filled: true,
                        fillColor: AppTheme.surfaceLighter,
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: const BorderSide(color: AppTheme.borderDark)),
                        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                      ),
                    ),
                    const SizedBox(height: 8),

                    // Quick Chips
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [100000, 250000, 500000, 1000000, 2500000].map((amt) {
                          return Padding(
                            padding: const EdgeInsets.only(right: 6),
                            child: ActionChip(
                              label: Text(
                                '+${(amt / 1000).toInt()}k',
                                style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: AppTheme.textSecondary),
                              ),
                              backgroundColor: AppTheme.surfaceLighter,
                              side: const BorderSide(color: AppTheme.borderDark),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                              onPressed: () {
                                final cur = ThousandsSeparatorInputFormatter.parse(amountCtrl.text);
                                amountCtrl.text = ThousandsSeparatorInputFormatter.format(cur + amt);
                              },
                            ),
                          );
                        }).toList(),
                      ),
                    ),
                    const SizedBox(height: 14),

                    // Catatan
                    Text(t('noteOptional'), style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppTheme.textSecondary)),
                    const SizedBox(height: 6),
                    TextField(
                      controller: noteCtrl,
                maxLength: 500,
                minLines: 1,
                maxLines: 4,
                keyboardType: TextInputType.multiline,
                      style: const TextStyle(color: AppTheme.textPrimary, fontSize: 13),
                      decoration: InputDecoration(
                        hintText: widget.localeService?.isIndonesian == true ? 'Contoh: Alokasi gaji awal bulan' : 'e.g. Monthly salary allocation',
                        filled: true,
                        fillColor: AppTheme.surfaceLighter,
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: const BorderSide(color: AppTheme.borderDark)),
                        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                      ),
                    ),
                    const SizedBox(height: 20),

                    // Submit Button
                    SizedBox(
                      width: double.infinity,
                      height: 48,
                      child: ElevatedButton(
                        onPressed: () async {
                          final amount = ThousandsSeparatorInputFormatter.parse(amountCtrl.text);
                          if (amount <= 0) return;

                          if (isBudgetSource) {
                            if (selectedBudget == null) {
                              ScaffoldMessenger.of(modalCtx).showSnackBar(
                                SnackBar(
                                  content: Text(t('noActiveBudgetForDeposit')),
                                  backgroundColor: AppTheme.coralRose,
                                ),
                              );
                              return;
                            }
                            if (amount > budgetAvailableLimit) {
                              ScaffoldMessenger.of(modalCtx).showSnackBar(
                                SnackBar(
                                  content: Text(t('errInsufficientDepositBudget')),
                                  backgroundColor: AppTheme.coralRose,
                                ),
                              );
                              return;
                            }
                          } else {
                            if (amount > activeWalletAvailable) {
                              ScaffoldMessenger.of(modalCtx).showSnackBar(
                                SnackBar(
                                  content: Text(t('errInsufficientDepositMainBalance')),
                                  backgroundColor: AppTheme.coralRose,
                                ),
                              );
                              return;
                            }
                          }

                          final navigator = Navigator.of(modalCtx);
                          final messenger = ScaffoldMessenger.of(context);

                          await widget.storageService.depositToSavings(
                            pocketId: selectedPocketId,
                            walletId: isBudgetSource ? budgetWallet.id : selectedWalletId,
                            amount: amount,
                            note: noteCtrl.text,
                            budgetCategoryId: isBudgetSource ? selectedBudget?.categoryId : null,
                          );

                          if (mounted) {
                            setState(() {});
                            widget.onDataChanged();
                          }
                          navigator.pop();
                          messenger.showSnackBar(
                            SnackBar(
                              content: Text(widget.localeService?.isIndonesian == true ? 'Berhasil menabung ${_currencyFormat.format(amount)}!' : 'Successfully deposited ${_currencyFormat.format(amount)}!'),
                              backgroundColor: AppTheme.emeraldGreen,
                            ),
                          );
                        },
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppTheme.emeraldGreen,
                          foregroundColor: Colors.black,
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                        ),
                        child: Text(t('saveToPocket'), style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800)),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  // Modal Tarik Dana Tabungan (Keluar)
  void _showWithdrawModal({SavingsPocket? preselectedPocket}) {
    final pockets = widget.storageService.getSavingsPockets();
    final wallets = widget.storageService.getWallets();

    if (pockets.isEmpty) return;
    if (wallets.isEmpty) return;

    String selectedPocketId = preselectedPocket?.id ?? pockets.first.id;
    String selectedWalletId = wallets.first.id;
    final amountCtrl = TextEditingController();
    final noteCtrl = TextEditingController(text: 'Tarik dana tabungan');

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (modalCtx, setModalState) {
            final activePocket = pockets.firstWhere(
              (p) => p.id == selectedPocketId,
              orElse: () => pockets.first,
            );

            return Container(
              decoration: const BoxDecoration(
                color: AppTheme.surfaceDark,
                borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
                border: Border(top: BorderSide(color: AppTheme.borderDark, width: 1)),
              ),
              padding: EdgeInsets.only(
                left: 20,
                right: 20,
                top: 16,
                bottom: MediaQuery.of(modalCtx).viewInsets.bottom + 24,
              ),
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
                          color: AppTheme.textMuted.withValues(alpha: 0.4),
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Row(
                      children: [
                        const Icon(Icons.arrow_upward_rounded, color: AppTheme.coralRose, size: 22),
                        const SizedBox(width: 8),
                        Text(
                          t('withdrawTitle'),
                          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: AppTheme.textPrimary),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),

                    // Pilih Kantong Sumber
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          preselectedPocket != null
                              ? (widget.localeService?.isIndonesian == true ? 'Pos Asal (Terkunci):' : 'Source Pocket (Locked):')
                              : t('sourcePocketLabel'),
                          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppTheme.textSecondary),
                        ),
                        Text(
                          '${t('available')}: ${_currencyFormat.format(activePocket.currentAmount)}',
                          style: const TextStyle(fontSize: 11, color: AppTheme.emeraldGreen, fontWeight: FontWeight.w600),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    if (preselectedPocket != null)
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                        decoration: BoxDecoration(
                          color: AppTheme.surfaceLighter,
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: AppTheme.borderDark),
                        ),
                        child: Row(
                          children: [
                            Container(
                              width: 12,
                              height: 12,
                              decoration: BoxDecoration(color: Color(activePocket.colorValue), shape: BoxShape.circle),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                activePocket.name,
                                style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: AppTheme.textPrimary),
                              ),
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                              decoration: BoxDecoration(
                                color: AppTheme.coralRose.withValues(alpha: 0.15),
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Icon(Icons.lock_outline, size: 10, color: AppTheme.coralRose),
                                  const SizedBox(width: 3),
                                  Text(
                                    widget.localeService?.isIndonesian == true ? 'Pos Terkunci' : 'Pocket Locked',
                                    style: const TextStyle(fontSize: 9, fontWeight: FontWeight.w700, color: AppTheme.coralRose),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      )
                    else
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                        decoration: BoxDecoration(
                          color: AppTheme.surfaceLighter,
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: AppTheme.borderDark),
                        ),
                        child: DropdownButtonHideUnderline(
                          child: DropdownButton<String>(
                            value: selectedPocketId,
                            isExpanded: true,
                            dropdownColor: AppTheme.surfaceDark,
                            items: pockets.map((p) {
                              return DropdownMenuItem(
                                value: p.id,
                                child: Text(p.name, style: const TextStyle(fontSize: 13, color: AppTheme.textPrimary)),
                              );
                            }).toList(),
                            onChanged: (val) {
                              if (val != null) setModalState(() => selectedPocketId = val);
                            },
                          ),
                        ),
                      ),
                    const SizedBox(height: 14),

                    // Pilih Dompet Penerima
                    Text(t('destWalletLabel'), style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppTheme.textSecondary)),
                    const SizedBox(height: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      decoration: BoxDecoration(
                        color: AppTheme.surfaceLighter,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: AppTheme.borderDark),
                      ),
                      child: DropdownButtonHideUnderline(
                        child: DropdownButton<String>(
                          value: selectedWalletId,
                          isExpanded: true,
                          dropdownColor: AppTheme.surfaceDark,
                          items: wallets.map((w) {
                            return DropdownMenuItem(
                              value: w.id,
                              child: Text(w.name, style: const TextStyle(fontSize: 13, color: AppTheme.textPrimary)),
                            );
                          }).toList(),
                          onChanged: (val) {
                            if (val != null) setModalState(() => selectedWalletId = val);
                          },
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),

                    // Nominal Input
                    Text(t('nominal'), style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppTheme.textSecondary)),
                    const SizedBox(height: 6),
                    TextField(
                      controller: amountCtrl,
                      keyboardType: TextInputType.number,
                      inputFormatters: [ThousandsSeparatorInputFormatter()],
                      style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: AppTheme.coralRose),
                      decoration: InputDecoration(
                        prefixText: 'Rp ',
                        prefixStyle: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: AppTheme.textMuted),
                        filled: true,
                        fillColor: AppTheme.surfaceLighter,
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: const BorderSide(color: AppTheme.borderDark)),
                        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                      ),
                    ),
                    const SizedBox(height: 8),

                    // Quick Chips
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          ...[100000, 250000, 500000, 1000000].map((amt) {
                            return Padding(
                              padding: const EdgeInsets.only(right: 6),
                              child: ActionChip(
                                label: Text(
                                  '+${(amt / 1000).toInt()}k',
                                  style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: AppTheme.textSecondary),
                                ),
                                backgroundColor: AppTheme.surfaceLighter,
                                side: const BorderSide(color: AppTheme.borderDark),
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                                onPressed: () {
                                  final cur = ThousandsSeparatorInputFormatter.parse(amountCtrl.text);
                                  final next = (cur + amt).clamp(0.0, activePocket.currentAmount);
                                  amountCtrl.text = ThousandsSeparatorInputFormatter.format(next);
                                },
                              ),
                            );
                          }),
                          Padding(
                            padding: const EdgeInsets.only(right: 6),
                            child: ActionChip(
                              label: Text(
                                widget.localeService?.isIndonesian == true ? 'Tarik Semua' : 'Withdraw All',
                                style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: AppTheme.coralRose),
                              ),
                              backgroundColor: AppTheme.coralRose.withValues(alpha: 0.1),
                              side: BorderSide(color: AppTheme.coralRose.withValues(alpha: 0.3)),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                              onPressed: () {
                                amountCtrl.text = ThousandsSeparatorInputFormatter.format(activePocket.currentAmount);
                              },
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),

                    // Catatan
                    Text(t('noteOptional'), style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppTheme.textSecondary)),
                    const SizedBox(height: 6),
                    TextField(
                      controller: noteCtrl,
                maxLength: 500,
                minLines: 1,
                maxLines: 4,
                keyboardType: TextInputType.multiline,
                      style: const TextStyle(color: AppTheme.textPrimary, fontSize: 13),
                      decoration: InputDecoration(
                        hintText: widget.localeService?.isIndonesian == true ? 'Contoh: Biaya darurat atau servis' : 'e.g. Emergency expense',
                        filled: true,
                        fillColor: AppTheme.surfaceLighter,
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: const BorderSide(color: AppTheme.borderDark)),
                        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                      ),
                    ),
                    const SizedBox(height: 20),

                    // Submit Button
                    SizedBox(
                      width: double.infinity,
                      height: 48,
                      child: ElevatedButton(
                        onPressed: () async {
                          final amount = double.tryParse(amountCtrl.text.replaceAll('.', '')) ?? 0.0;
                          if (amount <= 0) return;

                          if (amount > activePocket.currentAmount) {
                            ScaffoldMessenger.of(modalCtx).showSnackBar(
                              SnackBar(
                                content: Text(widget.localeService?.isIndonesian == true ? 'Saldo tabungan tidak mencukupi untuk ditarik.' : 'Insufficient savings balance to withdraw.'),
                                backgroundColor: AppTheme.coralRose,
                              ),
                            );
                            return;
                          }

                          final navigator = Navigator.of(modalCtx);
                          final messenger = ScaffoldMessenger.of(context);

                          await widget.storageService.withdrawFromSavings(
                            pocketId: selectedPocketId,
                            walletId: selectedWalletId,
                            amount: amount,
                            note: noteCtrl.text,
                          );

                          if (mounted) {
                            setState(() {});
                            widget.onDataChanged();
                          }
                          navigator.pop();
                          messenger.showSnackBar(
                            SnackBar(
                              content: Text(widget.localeService?.isIndonesian == true ? 'Berhasil menarik ${_currencyFormat.format(amount)} ke dompet!' : 'Successfully withdrew ${_currencyFormat.format(amount)} to wallet!'),
                              backgroundColor: AppTheme.coralRose,
                            ),
                          );
                        },
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppTheme.coralRose,
                          foregroundColor: Colors.white,
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                        ),
                        child: Text(t('withdrawFromPocket'), style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800)),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  // Modal Transfer Dana Antar Pos / dari Dompet ke Pos Tabungan Tertentu
  void _showTransferBetweenPocketsModal({SavingsPocket? preselectedPocket}) {
    final pockets = widget.storageService.getSavingsPockets();
    final wallets = widget.storageService.getWallets();

    if (pockets.isEmpty) {
      _showCreatePocketDialog();
      return;
    }

    // Pos Sumber (FROM) TERKUNCI ke kantong/pos yang dipilih
    final sourcePocket = preselectedPocket ?? pockets.first;
    final otherPockets = pockets.where((p) => p.id != sourcePocket.id).toList();

    // Default target type: if other pockets exist, use 'pocket', otherwise 'wallet'
    String targetType = otherPockets.isNotEmpty ? 'pocket' : 'wallet';
    String selectedTargetPocketId = otherPockets.isNotEmpty ? otherPockets.first.id : '';
    String selectedTargetWalletId = wallets.isNotEmpty ? wallets.first.id : '';

    final amountCtrl = TextEditingController();
    final noteCtrl = TextEditingController(
      text: widget.localeService?.isIndonesian == true
          ? 'Transfer dana dari ${sourcePocket.name}'
          : 'Transfer funds from ${sourcePocket.name}',
    );

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (modalCtx, setModalState) {
            final activeTargetPocket = otherPockets.firstWhere(
              (p) => p.id == selectedTargetPocketId,
              orElse: () => otherPockets.isNotEmpty ? otherPockets.first : sourcePocket,
            );
            final activeTargetWallet = wallets.firstWhere(
              (w) => w.id == selectedTargetWalletId,
              orElse: () => wallets.first,
            );

            final double availableSourceBalance = sourcePocket.currentAmount;
            final String targetName = targetType == 'pocket'
                ? activeTargetPocket.name
                : activeTargetWallet.name;

            final enteredAmount = ThousandsSeparatorInputFormatter.parse(amountCtrl.text);
            final isOverBalance = enteredAmount > availableSourceBalance;

            return Container(
              decoration: const BoxDecoration(
                color: AppTheme.surfaceDark,
                borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
                border: Border(top: BorderSide(color: AppTheme.borderDark, width: 1)),
              ),
              padding: EdgeInsets.only(
                left: 20,
                right: 20,
                top: 16,
                bottom: MediaQuery.of(modalCtx).viewInsets.bottom + 24,
              ),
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
                          color: AppTheme.textMuted.withValues(alpha: 0.4),
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Row(
                      children: [
                        const Icon(Icons.swap_horiz_rounded, color: AppTheme.cyanAccent, size: 24),
                        const SizedBox(width: 8),
                        Text(
                          widget.localeService?.isIndonesian == true ? 'Transfer Dana dari Pos' : 'Transfer Funds from Pocket',
                          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: AppTheme.textPrimary),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),

                    // Pos Asal (FROM) - TERKUNCI KE POS YANG DIPILIH
                    Text(
                      t('lockedSourcePocket'),
                      style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppTheme.textSecondary),
                    ),
                    const SizedBox(height: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                      decoration: BoxDecoration(
                        color: AppTheme.surfaceLighter,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: AppTheme.borderDark),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Container(
                                width: 12,
                                height: 12,
                                decoration: BoxDecoration(color: Color(sourcePocket.colorValue), shape: BoxShape.circle),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  sourcePocket.name,
                                  style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: AppTheme.textPrimary),
                                ),
                              ),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                decoration: BoxDecoration(
                                  color: AppTheme.cyanAccent.withValues(alpha: 0.15),
                                  borderRadius: BorderRadius.circular(4),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const Icon(Icons.lock_outline, size: 10, color: AppTheme.cyanAccent),
                                    const SizedBox(width: 3),
                                    Text(
                                      t('lockedSourceBadge'),
                                      style: const TextStyle(fontSize: 9, fontWeight: FontWeight.w700, color: AppTheme.cyanAccent),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  '${widget.localeService?.isIndonesian == true ? 'Saldo saat ini' : 'Current balance'}: ${_currencyFormat.format(sourcePocket.currentAmount)}',
                                  style: const TextStyle(fontSize: 11, color: AppTheme.textMuted),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              if (sourcePocket.targetAmount > 0) ...[
                                const SizedBox(width: 8),
                                Text(
                                  'Target: ${_currencyFormat.format(sourcePocket.targetAmount)}',
                                  style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: AppTheme.textSecondary),
                                ),
                              ],
                            ],
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),

                    // Pos Tujuan (TARGET / TO) - BISA DIUBAH (Antar Pos atau Dompet)
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            t('targetFundsLabel'),
                            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppTheme.textSecondary),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          targetType == 'pocket'
                              ? '${t('currentBalance')}: ${_currencyFormat.format(activeTargetPocket.currentAmount)}'
                              : '${t('walletBalance')}: ${_currencyFormat.format(activeTargetWallet.balance)}',
                          style: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: AppTheme.cyanAccent,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),

                    // Toggle Tujuan: Pos Lain vs Dompet
                    Row(
                      children: [
                        if (otherPockets.isNotEmpty) ...[
                          Expanded(
                            child: InkWell(
                              onTap: () => setModalState(() => targetType = 'pocket'),
                              borderRadius: BorderRadius.circular(10),
                              child: Container(
                                padding: const EdgeInsets.symmetric(vertical: 8),
                                decoration: BoxDecoration(
                                  color: targetType == 'pocket' ? AppTheme.cyanAccent.withValues(alpha: 0.15) : AppTheme.surfaceLighter,
                                  borderRadius: BorderRadius.circular(10),
                                  border: Border.all(
                                    color: targetType == 'pocket' ? AppTheme.cyanAccent : AppTheme.borderDark,
                                  ),
                                ),
                                alignment: Alignment.center,
                                child: Text(
                                  widget.localeService?.isIndonesian == true ? 'Pos Kantong Lain' : 'Other Pocket',
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w700,
                                    color: targetType == 'pocket' ? AppTheme.cyanAccent : AppTheme.textMuted,
                                  ),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                        ],
                        if (wallets.isNotEmpty)
                          Expanded(
                            child: InkWell(
                              onTap: () => setModalState(() => targetType = 'wallet'),
                              borderRadius: BorderRadius.circular(10),
                              child: Container(
                                padding: const EdgeInsets.symmetric(vertical: 8),
                                decoration: BoxDecoration(
                                  color: targetType == 'wallet' ? AppTheme.emeraldGreen.withValues(alpha: 0.15) : AppTheme.surfaceLighter,
                                  borderRadius: BorderRadius.circular(10),
                                  border: Border.all(
                                    color: targetType == 'wallet' ? AppTheme.emeraldGreen : AppTheme.borderDark,
                                  ),
                                ),
                                alignment: Alignment.center,
                                child: Text(
                                  widget.localeService?.isIndonesian == true ? 'Dompet Kas/Bank' : 'Cash/Bank Wallet',
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w700,
                                    color: targetType == 'wallet' ? AppTheme.emeraldGreen : AppTheme.textMuted,
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 8),

                    // Dropdown pilihan tujuan
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      decoration: BoxDecoration(
                        color: AppTheme.surfaceLighter,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: AppTheme.borderDark),
                      ),
                      child: DropdownButtonHideUnderline(
                        child: targetType == 'pocket'
                            ? DropdownButton<String>(
                                value: selectedTargetPocketId.isNotEmpty ? selectedTargetPocketId : (otherPockets.isNotEmpty ? otherPockets.first.id : null),
                                isExpanded: true,
                                dropdownColor: AppTheme.surfaceDark,
                                items: otherPockets.map((p) {
                                  return DropdownMenuItem(
                                    value: p.id,
                                    child: Row(
                                      children: [
                                        Container(
                                          width: 10,
                                          height: 10,
                                          decoration: BoxDecoration(color: Color(p.colorValue), shape: BoxShape.circle),
                                        ),
                                        const SizedBox(width: 8),
                                        Text(p.name, style: const TextStyle(color: AppTheme.textPrimary, fontSize: 13, fontWeight: FontWeight.w600)),
                                        const Spacer(),
                                        Text(_currencyFormat.format(p.currentAmount), style: const TextStyle(color: AppTheme.textMuted, fontSize: 11)),
                                      ],
                                    ),
                                  );
                                }).toList(),
                                onChanged: (val) {
                                  if (val != null) setModalState(() => selectedTargetPocketId = val);
                                },
                              )
                            : DropdownButton<String>(
                                value: selectedTargetWalletId.isNotEmpty ? selectedTargetWalletId : (wallets.isNotEmpty ? wallets.first.id : null),
                                isExpanded: true,
                                dropdownColor: AppTheme.surfaceDark,
                                items: wallets.map((w) {
                                  return DropdownMenuItem(
                                    value: w.id,
                                    child: Row(
                                      children: [
                                        const Icon(Icons.account_balance_wallet_outlined, size: 14, color: AppTheme.emeraldGreen),
                                        const SizedBox(width: 8),
                                        Text(w.name, style: const TextStyle(color: AppTheme.textPrimary, fontSize: 13, fontWeight: FontWeight.w600)),
                                        const Spacer(),
                                        Text(_currencyFormat.format(w.balance), style: const TextStyle(color: AppTheme.textMuted, fontSize: 11)),
                                      ],
                                    ),
                                  );
                                }).toList(),
                                onChanged: (val) {
                                  if (val != null) setModalState(() => selectedTargetWalletId = val);
                                },
                              ),
                      ),
                    ),
                    const SizedBox(height: 14),

                    // Nominal Input
                    Text(t('nominal'), style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppTheme.textSecondary)),
                    const SizedBox(height: 6),
                    TextField(
                      controller: amountCtrl,
                      keyboardType: TextInputType.number,
                      inputFormatters: [ThousandsSeparatorInputFormatter()],
                      onChanged: (_) => setModalState(() {}),
                      style: TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w800,
                        color: isOverBalance ? AppTheme.coralRose : AppTheme.cyanAccent,
                      ),
                      decoration: InputDecoration(
                        prefixText: 'Rp ',
                        prefixStyle: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: AppTheme.textMuted),
                        filled: true,
                        fillColor: AppTheme.surfaceLighter,
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: const BorderSide(color: AppTheme.borderDark)),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(14),
                          borderSide: BorderSide(color: isOverBalance ? AppTheme.coralRose : AppTheme.cyanAccent, width: 1.5),
                        ),
                        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                      ),
                    ),
                    if (isOverBalance) ...[
                      const SizedBox(height: 6),
                      Row(
                        children: [
                          const Icon(Icons.warning_amber_rounded, size: 14, color: AppTheme.coralRose),
                          const SizedBox(width: 4),
                          Expanded(
                            child: Text(
                              '${widget.localeService?.isIndonesian == true ? 'Melebihi saldo pos sumber (Maks:' : 'Exceeds available source balance (Max:'} ${_currencyFormat.format(availableSourceBalance)})',
                              style: const TextStyle(fontSize: 11, color: AppTheme.coralRose, fontWeight: FontWeight.w600),
                            ),
                          ),
                        ],
                      ),
                    ],
                    const SizedBox(height: 8),

                    // Quick Chips
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          if (availableSourceBalance > 0)
                            Padding(
                              padding: const EdgeInsets.only(right: 6),
                              child: ActionChip(
                                label: Text(
                                  widget.localeService?.isIndonesian == true ? 'Semua Saldo' : 'All Balance',
                                  style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: AppTheme.cyanAccent),
                                ),
                                backgroundColor: AppTheme.cyanAccent.withValues(alpha: 0.12),
                                side: BorderSide(color: AppTheme.cyanAccent.withValues(alpha: 0.4)),
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                                onPressed: () {
                                  setModalState(() {
                                    amountCtrl.text = ThousandsSeparatorInputFormatter.format(availableSourceBalance);
                                  });
                                },
                              ),
                            ),
                          ...[50000, 100000, 250000, 500000, 1000000].map((amt) {
                            return Padding(
                              padding: const EdgeInsets.only(right: 6),
                              child: ActionChip(
                                label: Text(
                                  '+${(amt / 1000).toInt()}k',
                                  style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: AppTheme.textSecondary),
                                ),
                                backgroundColor: AppTheme.surfaceLighter,
                                side: const BorderSide(color: AppTheme.borderDark),
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                                onPressed: () {
                                  final cur = ThousandsSeparatorInputFormatter.parse(amountCtrl.text);
                                  final next = (cur + amt).clamp(0.0, availableSourceBalance);
                                  setModalState(() {
                                    amountCtrl.text = ThousandsSeparatorInputFormatter.format(next);
                                  });
                                },
                              ),
                            );
                          }),
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),

                    // Catatan
                    Text(t('noteOptional'), style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppTheme.textSecondary)),
                    const SizedBox(height: 6),
                    TextField(
                      controller: noteCtrl,
                      maxLength: 500,
                      minLines: 1,
                      maxLines: 4,
                      keyboardType: TextInputType.multiline,
                      style: const TextStyle(color: AppTheme.textPrimary, fontSize: 13),
                      decoration: InputDecoration(
                        hintText: widget.localeService?.isIndonesian == true ? 'Contoh: Pindah dana untuk pos lain' : 'e.g. Move funds to another pocket',
                        filled: true,
                        fillColor: AppTheme.surfaceLighter,
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: const BorderSide(color: AppTheme.borderDark)),
                        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                      ),
                    ),
                    const SizedBox(height: 20),

                    // Submit Button
                    SizedBox(
                      width: double.infinity,
                      height: 48,
                      child: ElevatedButton(
                        onPressed: () async {
                          final amount = ThousandsSeparatorInputFormatter.parse(amountCtrl.text);
                          if (amount <= 0) return;

                          if (amount > availableSourceBalance) {
                            ScaffoldMessenger.of(modalCtx).showSnackBar(
                              SnackBar(
                                content: Text(
                                  widget.localeService?.isIndonesian == true
                                      ? 'Saldo sumber tidak mencukupi.'
                                      : 'Insufficient source balance.',
                                ),
                                backgroundColor: AppTheme.coralRose,
                              ),
                            );
                            return;
                          }

                          final navigator = Navigator.of(modalCtx);
                          final messenger = ScaffoldMessenger.of(context);

                          if (targetType == 'pocket') {
                            await widget.storageService.transferBetweenPockets(
                              sourcePocketId: sourcePocket.id,
                              targetPocketId: selectedTargetPocketId,
                              amount: amount,
                              note: noteCtrl.text.trim().isEmpty ? null : noteCtrl.text.trim(),
                            );
                          } else {
                            await widget.storageService.withdrawFromSavings(
                              pocketId: sourcePocket.id,
                              walletId: selectedTargetWalletId,
                              amount: amount,
                              note: noteCtrl.text.trim().isEmpty
                                  ? 'Transfer ke $targetName'
                                  : noteCtrl.text.trim(),
                            );
                          }

                          if (mounted) {
                            setState(() {});
                            widget.onDataChanged();
                          }
                          navigator.pop();

                          messenger.showSnackBar(
                            SnackBar(
                              content: Text(
                                widget.localeService?.isIndonesian == true
                                    ? 'Berhasil mentransfer ${_currencyFormat.format(amount)} dari ${sourcePocket.name} ke $targetName!'
                                    : 'Transferred ${_currencyFormat.format(amount)} from ${sourcePocket.name} to $targetName!',
                              ),
                              backgroundColor: AppTheme.cyanAccent,
                              behavior: SnackBarBehavior.floating,
                            ),
                          );
                        },
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppTheme.cyanAccent,
                          foregroundColor: Colors.black,
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                        ),
                        child: Text(
                          '${widget.localeService?.isIndonesian == true ? 'Pindahkan Dana ke' : 'Transfer Funds to'} $targetName',
                          style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  // Dialog Buat Kantong Tabungan Baru
  void _showCreatePocketDialog() {
    final nameCtrl = TextEditingController();
    final targetCtrl = TextEditingController();
    final noteCtrl = TextEditingController();
    int selectedColor = 0xFF10B981;

    final colorOptions = [
      0xFF10B981, // Emerald Green
      0xFF38BDF8, // Sky Cyan
      0xFF8B5CF6, // Violet
      0xFFF59E0B, // Amber
      0xFFEC4899, // Pink Rose
      0xFF14B8A6, // Teal
    ];

    showDialog(
      context: context,
      builder: (dialogCtx) {
        return StatefulBuilder(
          builder: (ctx, setDialogState) {
            return AlertDialog(
              backgroundColor: AppTheme.surfaceDark,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(20),
                side: const BorderSide(color: AppTheme.borderDark),
              ),
              title: Text(
                t('createPocketTitle'),
                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: AppTheme.textPrimary),
              ),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(t('pocketNameLabel'), style: const TextStyle(fontSize: 12, color: AppTheme.textSecondary)),
                    const SizedBox(height: 6),
                    TextField(
                      controller: nameCtrl,
                      style: const TextStyle(color: AppTheme.textPrimary, fontSize: 13),
                      decoration: InputDecoration(
                        hintText: t('pocketNameHint'),
                        filled: true,
                        fillColor: AppTheme.surfaceLighter,
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: AppTheme.borderDark)),
                        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text(t('targetAmountLabel'), style: const TextStyle(fontSize: 12, color: AppTheme.textSecondary)),
                    const SizedBox(height: 6),
                    TextField(
                      controller: targetCtrl,
                      keyboardType: TextInputType.number,
                      inputFormatters: [ThousandsSeparatorInputFormatter()],
                      style: const TextStyle(color: AppTheme.textPrimary, fontSize: 14, fontWeight: FontWeight.w700),
                      decoration: InputDecoration(
                        prefixText: 'Rp ',
                        hintText: widget.localeService?.isIndonesian == true ? '0 (jika tanpa target tetap)' : '0 (optional)',
                        filled: true,
                        fillColor: AppTheme.surfaceLighter,
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: AppTheme.borderDark)),
                        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text(t('noteOptional'), style: const TextStyle(fontSize: 12, color: AppTheme.textSecondary)),
                    const SizedBox(height: 6),
                    TextField(
                      controller: noteCtrl,
                maxLength: 500,
                minLines: 1,
                maxLines: 4,
                keyboardType: TextInputType.multiline,
                      style: const TextStyle(color: AppTheme.textPrimary, fontSize: 13),
                      decoration: InputDecoration(
                        hintText: widget.localeService?.isIndonesian == true ? 'Contoh: Target tercapai sebelum akhir tahun' : 'e.g. Target reached before year end',
                        filled: true,
                        fillColor: AppTheme.surfaceLighter,
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: AppTheme.borderDark)),
                        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                      ),
                    ),
                    const SizedBox(height: 14),
                    Text(t('pocketColorLabel'), style: const TextStyle(fontSize: 12, color: AppTheme.textSecondary)),
                    const SizedBox(height: 8),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: colorOptions.map((c) {
                        final isSelected = c == selectedColor;
                        return GestureDetector(
                          onTap: () => setDialogState(() => selectedColor = c),
                          child: Container(
                            width: 32,
                            height: 32,
                            decoration: BoxDecoration(
                              color: Color(c),
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: isSelected ? Colors.white : Colors.transparent,
                                width: 2,
                              ),
                            ),
                            child: isSelected
                                ? const Icon(Icons.check, size: 16, color: Colors.black)
                                : null,
                          ),
                        );
                      }).toList(),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialogCtx),
                  child: Text(t('cancel'), style: const TextStyle(color: AppTheme.textMuted)),
                ),
                ElevatedButton(
                  onPressed: () async {
                    if (nameCtrl.text.trim().isEmpty) return;
                    final target = double.tryParse(targetCtrl.text.replaceAll('.', '')) ?? 0.0;

                    final pocket = SavingsPocket(
                      id: const Uuid().v4(),
                      name: nameCtrl.text.trim(),
                      targetAmount: target,
                      currentAmount: 0.0,
                      colorValue: selectedColor,
                      icon: 'savings',
                      notes: noteCtrl.text.trim().isEmpty ? null : noteCtrl.text.trim(),
                      createdAt: DateTime.now(),
                    );

                    final navigator = Navigator.of(dialogCtx);
                    await widget.storageService.addSavingsPocket(pocket);
                    if (mounted) {
                      setState(() {});
                      widget.onDataChanged();
                    }
                    navigator.pop();
                  },
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.emeraldGreen,
                    foregroundColor: Colors.black,
                  ),
                  child: Text(t('save'), style: const TextStyle(fontWeight: FontWeight.w700)),
                ),
              ],
            );
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final pockets = widget.storageService.getSavingsPockets();
    final records = widget.storageService.getSavingsRecords();
    final totalSavings = widget.storageService.getTotalSavingsBalance();
    final monthlyIn = widget.storageService.getMonthlySavingsIn(now.month, now.year);
    final monthlyOut = widget.storageService.getMonthlySavingsOut(now.month, now.year);
    final netGrowth = widget.storageService.getNetSavingsGrowth(now.month, now.year);

    final scrollContent = SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Hero Savings Balance Card
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    colors: [Color(0xFF142426), Color(0xFF0D1B1E)],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                  borderRadius: BorderRadius.circular(24),
                  border: Border.all(color: AppTheme.emeraldGreen.withValues(alpha: 0.3), width: 1.2),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.4),
                      blurRadius: 16,
                      offset: const Offset(0, 8),
                    ),
                  ],
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Row(
                          children: [
                            const Icon(Icons.savings_rounded, color: AppTheme.emeraldGreen, size: 16),
                            const SizedBox(width: 6),
                            Text(
                              widget.localeService?.t('totalSavings') ?? 'TOTAL SAVINGS',
                              style: const TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                letterSpacing: 0.8,
                                color: AppTheme.textMuted,
                              ),
                            ),
                          ],
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(
                            color: AppTheme.emeraldGreen.withValues(alpha: 0.15),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            '${pockets.length} Kantong Aktif',
                            style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: AppTheme.emeraldGreen),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(
                      _effectiveBalanceHidden ? 'Rp ••••••••' : _currencyFormat.format(totalSavings),
                      style: const TextStyle(
                        fontSize: 28,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.5,
                        color: AppTheme.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 16),
                    Container(
                      padding: const EdgeInsets.only(top: 14),
                      decoration: BoxDecoration(
                        border: Border(top: BorderSide(color: AppTheme.emeraldGreen.withValues(alpha: 0.2))),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text('Masuk Bln Ini', style: TextStyle(fontSize: 11, color: AppTheme.textMuted)),
                                const SizedBox(height: 2),
                                Text(
                                  _isBalanceHidden ? '+Rp •••' : '+${_currencyFormat.format(monthlyIn)}',
                                  style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: AppTheme.emeraldGreen),
                                ),
                              ],
                            ),
                          ),
                          Container(width: 1, height: 26, color: AppTheme.borderDark),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text('Keluar Bln Ini', style: TextStyle(fontSize: 11, color: AppTheme.textMuted)),
                                const SizedBox(height: 2),
                                Text(
                                  _isBalanceHidden ? '-Rp •••' : '-${_currencyFormat.format(monthlyOut)}',
                                  style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: AppTheme.coralRose),
                                ),
                              ],
                            ),
                          ),
                          Container(width: 1, height: 26, color: AppTheme.borderDark),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text('Tumbuh Bersih', style: TextStyle(fontSize: 11, color: AppTheme.textMuted)),
                                const SizedBox(height: 2),
                                Text(
                                  _isBalanceHidden
                                      ? 'Rp •••'
                                      : (netGrowth >= 0 ? '+${_currencyFormat.format(netGrowth)}' : _currencyFormat.format(netGrowth)),
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w700,
                                    color: netGrowth >= 0 ? AppTheme.cyanAccent : AppTheme.amberWarning,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 18),

              // Seksi Kantong Tabungan (Pockets / Goals)
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    widget.localeService?.t('secSavingsTargets') ?? 'POCKET TARGET',
                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, letterSpacing: 0.5, color: AppTheme.textSecondary),
                  ),
                  TextButton.icon(
                    onPressed: _showCreatePocketDialog,
                    icon: const Icon(Icons.add, size: 16, color: AppTheme.cyanAccent),
                    label: Text(widget.localeService?.t('add') ?? 'Add', style: const TextStyle(fontSize: 12, color: AppTheme.cyanAccent)),
                    style: TextButton.styleFrom(padding: EdgeInsets.zero, minimumSize: Size.zero),
                  ),
                ],
              ),
              const SizedBox(height: 10),

              if (pockets.isEmpty)
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(24),
                  decoration: BoxDecoration(
                    color: AppTheme.surfaceDark,
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(color: AppTheme.borderDark),
                  ),
                  child: Column(
                    children: [
                      const Icon(Icons.savings_outlined, size: 40, color: AppTheme.textMuted),
                      const SizedBox(height: 8),
                      Text(t('noPocketsYet'), style: const TextStyle(color: AppTheme.textSecondary, fontSize: 13, fontWeight: FontWeight.w600), textAlign: TextAlign.center),
                      const SizedBox(height: 12),
                      ElevatedButton(
                        onPressed: _showCreatePocketDialog,
                        style: ElevatedButton.styleFrom(backgroundColor: AppTheme.cyanAccent, foregroundColor: Colors.black),
                        child: Text(t('newPocket'), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12)),
                      ),
                    ],
                  ),
                )
              else
                ListView.separated(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  itemCount: pockets.length,
                  separatorBuilder: (context, index) => const SizedBox(height: 12),
                  itemBuilder: (context, index) {
                    final p = pockets[index];
                    final color = Color(p.colorValue);
                    final ratio = p.progressRatio;
                    final percent = p.progressPercent;
                    final isDone = p.isAchieved;

                    return Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: AppTheme.surfaceDark,
                        borderRadius: BorderRadius.circular(18),
                        border: Border.all(
                          color: isDone ? AppTheme.emeraldGreen : AppTheme.borderDark,
                          width: isDone ? 1.5 : 1,
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Row(
                                children: [
                                  Container(
                                    width: 36,
                                    height: 36,
                                    decoration: BoxDecoration(
                                      color: color.withValues(alpha: 0.15),
                                      borderRadius: BorderRadius.circular(10),
                                    ),
                                    child: Icon(Icons.savings_rounded, color: color, size: 18),
                                  ),
                                  const SizedBox(width: 10),
                                  Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        p.name,
                                        style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: AppTheme.textPrimary),
                                      ),
                                      if (p.notes != null)
                                        Text(
                                          p.notes!,
                                          style: const TextStyle(fontSize: 11, color: AppTheme.textMuted),
                                        ),
                                    ],
                                  ),
                                ],
                              ),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                decoration: BoxDecoration(
                                  color: isDone ? AppTheme.emeraldGreen.withValues(alpha: 0.2) : color.withValues(alpha: 0.15),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Text(
                                  isDone ? (widget.localeService?.isIndonesian == true ? 'Tercapai! 🎉' : 'Achieved! 🎉') : '$percent%',
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w800,
                                    color: isDone ? AppTheme.emeraldGreen : color,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 14),

                          // Nominal Progress
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(
                                _effectiveBalanceHidden ? 'Rp ••••••••' : _currencyFormat.format(p.currentAmount),
                                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: AppTheme.textPrimary),
                              ),
                              if (p.targetAmount > 0)
                                Text(
                                  '${t('target')}: ${_currencyFormat.format(p.targetAmount)}',
                                  style: const TextStyle(fontSize: 11, color: AppTheme.textMuted),
                                ),
                            ],
                          ),
                          const SizedBox(height: 8),

                          // Progress Bar
                          if (p.targetAmount > 0) ...[
                            ClipRRect(
                              borderRadius: BorderRadius.circular(4),
                              child: LinearProgressIndicator(
                                value: ratio,
                                backgroundColor: AppTheme.surfaceLighter,
                                valueColor: AlwaysStoppedAnimation<Color>(color),
                                minHeight: 6,
                              ),
                            ),
                            const SizedBox(height: 6),
                            if (!isDone)
                              Text(
                                widget.localeService?.isIndonesian == true
                                    ? 'Kurang ${_currencyFormat.format(p.remainingAmount)} lagi untuk mencapai target.'
                                    : '${_currencyFormat.format(p.remainingAmount)} left to reach target.',
                                style: const TextStyle(fontSize: 10, color: AppTheme.textSecondary),
                              ),
                          ],
                          const SizedBox(height: 12),

                          // Tombol Aksi per Kantong (UI Simpel & Kompak)
                          Row(
                            children: [
                              // Setor (+ Nabung)
                              Expanded(
                                child: InkWell(
                                  onTap: () => _showDepositModal(preselectedPocket: p),
                                  borderRadius: BorderRadius.circular(10),
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(vertical: 8),
                                    decoration: BoxDecoration(
                                      color: AppTheme.emeraldGreen.withValues(alpha: 0.15),
                                      borderRadius: BorderRadius.circular(10),
                                      border: Border.all(color: AppTheme.emeraldGreen.withValues(alpha: 0.3)),
                                    ),
                                    child: Row(
                                      mainAxisAlignment: MainAxisAlignment.center,
                                      children: [
                                        const Icon(Icons.add_circle_outline, size: 14, color: AppTheme.emeraldGreen),
                                        const SizedBox(width: 4),
                                        Text(
                                          widget.localeService?.isIndonesian == true ? 'Setor' : 'Deposit',
                                          style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: AppTheme.emeraldGreen),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 6),
                              // Tarik
                              Expanded(
                                child: InkWell(
                                  onTap: () => _showWithdrawModal(preselectedPocket: p),
                                  borderRadius: BorderRadius.circular(10),
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(vertical: 8),
                                    decoration: BoxDecoration(
                                      color: AppTheme.coralRose.withValues(alpha: 0.12),
                                      borderRadius: BorderRadius.circular(10),
                                      border: Border.all(color: AppTheme.coralRose.withValues(alpha: 0.3)),
                                    ),
                                    child: Row(
                                      mainAxisAlignment: MainAxisAlignment.center,
                                      children: [
                                        const Icon(Icons.remove_circle_outline, size: 14, color: AppTheme.coralRose),
                                        const SizedBox(width: 4),
                                        Text(
                                          widget.localeService?.isIndonesian == true ? 'Tarik' : 'Withdraw',
                                          style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: AppTheme.coralRose),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 6),
                              // Transfer (Pindah)
                              Expanded(
                                child: InkWell(
                                  onTap: () => _showTransferBetweenPocketsModal(preselectedPocket: p),
                                  borderRadius: BorderRadius.circular(10),
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(vertical: 8),
                                    decoration: BoxDecoration(
                                      color: AppTheme.cyanAccent.withValues(alpha: 0.12),
                                      borderRadius: BorderRadius.circular(10),
                                      border: Border.all(color: AppTheme.cyanAccent.withValues(alpha: 0.3)),
                                    ),
                                    child: Row(
                                      mainAxisAlignment: MainAxisAlignment.center,
                                      children: [
                                        const Icon(Icons.swap_horiz_rounded, size: 14, color: AppTheme.cyanAccent),
                                        const SizedBox(width: 4),
                                        Text(
                                          widget.localeService?.isIndonesian == true ? 'Transfer' : 'Transfer',
                                          style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: AppTheme.cyanAccent),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 6),
                              // Hapus
                              InkWell(
                                onTap: () => _confirmDeletePocket(p),
                                borderRadius: BorderRadius.circular(10),
                                child: Container(
                                  padding: const EdgeInsets.all(8),
                                  decoration: BoxDecoration(
                                    color: AppTheme.surfaceLighter,
                                    borderRadius: BorderRadius.circular(10),
                                    border: Border.all(color: AppTheme.borderDark),
                                  ),
                                  child: const Icon(Icons.delete_outline, size: 16, color: AppTheme.coralRose),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    );
                  },
                ),
              const SizedBox(height: 24),

              // Tombol Buka Halaman Riwayat Tabungan
              InkWell(
                onTap: _openPocketHistory,
                borderRadius: BorderRadius.circular(18),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
                  decoration: BoxDecoration(
                    color: AppTheme.surfaceDark,
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(color: AppTheme.borderDark),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.25),
                        blurRadius: 10,
                        offset: const Offset(0, 4),
                      ),
                    ],
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 44,
                        height: 44,
                        decoration: BoxDecoration(
                          color: AppTheme.cyanAccent.withValues(alpha: 0.15),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: AppTheme.cyanAccent.withValues(alpha: 0.3)),
                        ),
                        child: const Icon(Icons.history_rounded, color: AppTheme.cyanAccent, size: 22),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Text(
                                  t('viewPocketHistoryBtn'),
                                  style: const TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w700,
                                    color: AppTheme.textPrimary,
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: AppTheme.cyanAccent.withValues(alpha: 0.15),
                                    borderRadius: BorderRadius.circular(8),
                                    border: Border.all(color: AppTheme.cyanAccent.withValues(alpha: 0.3)),
                                  ),
                                  child: Text(
                                    '${records.length}',
                                    style: const TextStyle(
                                      fontSize: 10,
                                      fontWeight: FontWeight.w800,
                                      color: AppTheme.cyanAccent,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 4),
                            Text(
                              t('viewPocketHistorySubtitle'),
                              style: const TextStyle(fontSize: 11, color: AppTheme.textMuted),
                            ),
                          ],
                        ),
                      ),
                      const Icon(Icons.arrow_forward_ios_rounded, color: AppTheme.textMuted, size: 14),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 32),
            ],
          ),
        );

    if (widget.showAppBar) {
      return Scaffold(
        backgroundColor: AppTheme.bgDark,
        appBar: AppBar(
          title: Text(widget.localeService?.t('savingsScreenTitle') ?? 'Savings & Pockets'),
          actions: [
            IconButton(
              onPressed: () => setState(() => _isBalanceHidden = !_isBalanceHidden),
              icon: Icon(_effectiveBalanceHidden ? Icons.visibility_off : Icons.visibility, color: AppTheme.textSecondary, size: 20),
              tooltip: 'Balance Privacy',
            ),
            IconButton(
              onPressed: _openPocketHistory,
              icon: const Icon(Icons.history_rounded, color: AppTheme.cyanAccent, size: 20),
              tooltip: t('pocketHistoryTitle'),
            ),
            IconButton(
              onPressed: _showImportSavingsCsvDialog,
              icon: const Icon(Icons.file_upload_outlined, color: AppTheme.emeraldGreen, size: 20),
              tooltip: 'Import Pocket CSV',
            ),
          ],
        ),
        body: SafeArea(
          child: scrollContent,
        ),
      );
    }

    return scrollContent;
  }

  void _showImportSavingsCsvDialog() {
    final csvCtrl = TextEditingController();
    bool skipDuplicates = true;
    ParsedSavingsCsv? preview;
    String? validationMsg;

    void updatePreview(String text, StateSetter setModalState) {
      if (text.trim().isEmpty) {
        setModalState(() {
          preview = null;
          validationMsg = null;
        });
        return;
      }

      final parsed = CsvService.parseCsvToSavings(text);
      setModalState(() {
        preview = parsed;
        if (parsed.pockets.isEmpty && parsed.records.isEmpty) {
          validationMsg = t('importNoValid');
        } else {
          final pocketNames = parsed.pockets.map((p) => p.name).join(', ');
          validationMsg = '${t('importPocketDetected').replaceAll('{pockets}', '${parsed.pockets.length}').replaceAll('{count}', '${parsed.records.length}')}\n($pocketNames)';
        }
      });
    }

    showDialog(
      context: context,
      builder: (dialogCtx) => StatefulBuilder(
        builder: (ctx, setModalState) {
          final isValid = preview != null && (preview!.pockets.isNotEmpty || preview!.records.isNotEmpty);
          return AlertDialog(
            backgroundColor: AppTheme.surfaceDark,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(20),
              side: const BorderSide(color: AppTheme.borderDark),
            ),
            title: Row(
              children: [
                const Icon(Icons.file_upload_outlined, color: AppTheme.emeraldGreen, size: 22),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    widget.localeService?.isIndonesian == true ? 'Import Data Tabungan' : 'Import Pocket Data',
                    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: AppTheme.textPrimary),
                  ),
                ),
              ],
            ),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    widget.localeService?.isIndonesian == true
                        ? 'Pilih file CSV tabungan/pocket untuk memuat pos kantong dan riwayat setor/tarik.'
                        : 'Choose a pocket CSV file to import savings pockets and their records.',
                    style: const TextStyle(fontSize: 12, color: AppTheme.textSecondary),
                  ),
                  const SizedBox(height: 12),
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton.icon(
                      onPressed: () async {
                        try {
                          setModalState(() => validationMsg = t('readingFile'));
                          final text = await FileIoService.pickCsvText();
                          if (text == null) {
                            setModalState(() {
                              if (csvCtrl.text.isEmpty) {
                                validationMsg = null;
                              }
                            });
                            return;
                          }
                          if (text.trim().isEmpty) {
                            setModalState(() => validationMsg = t('fileEmpty'));
                            return;
                          }
                          csvCtrl.text = text;
                          updatePreview(text, setModalState);
                        } catch (e) {
                          setModalState(() => validationMsg = '${t('csvReadFailed')} $e');
                        }
                      },
                      icon: const Icon(Icons.folder_open_rounded, size: 18),
                      label: Text(t('chooseCsvFile'), style: const TextStyle(fontWeight: FontWeight.w700)),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppTheme.emeraldGreen,
                        foregroundColor: Colors.black,
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text(t('orPasteCsv'), style: const TextStyle(fontSize: 11, color: AppTheme.textMuted)),
                  const SizedBox(height: 6),
                  TextField(
                    controller: csvCtrl,
                    maxLines: 4,
                    style: const TextStyle(color: AppTheme.textPrimary, fontSize: 11, fontFamily: 'monospace'),
                    decoration: InputDecoration(
                      hintText: 'ID,Tanggal,Kantong,Tipe,Nominal,Catatan,Saldo_Akhir\n...',
                      hintStyle: TextStyle(color: AppTheme.textMuted.withValues(alpha: 0.5), fontSize: 11),
                      filled: true,
                      fillColor: AppTheme.surfaceLighter,
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: AppTheme.borderDark)),
                      contentPadding: const EdgeInsets.all(12),
                    ),
                    onChanged: (val) => updatePreview(val, setModalState),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      OutlinedButton.icon(
                        onPressed: () async {
                          final data = await Clipboard.getData(Clipboard.kTextPlain);
                          if (data?.text != null && data!.text!.trim().isNotEmpty) {
                            csvCtrl.text = data.text!;
                            updatePreview(data.text!, setModalState);
                          }
                        },
                        icon: const Icon(Icons.paste, size: 14, color: AppTheme.cyanAccent),
                        label: Text(
                          widget.localeService?.isIndonesian == true ? 'Tempel dari Clipboard' : 'Paste from Clipboard',
                          style: const TextStyle(fontSize: 11, color: AppTheme.cyanAccent),
                        ),
                        style: OutlinedButton.styleFrom(
                          side: const BorderSide(color: AppTheme.borderDark),
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                          minimumSize: Size.zero,
                        ),
                      ),
                      const SizedBox(width: 8),
                      if (csvCtrl.text.isNotEmpty)
                        TextButton(
                          onPressed: () {
                            csvCtrl.clear();
                            updatePreview('', setModalState);
                          },
                          child: Text(t('clear'), style: const TextStyle(fontSize: 11, color: AppTheme.textMuted)),
                        ),
                    ],
                  ),
                  if (validationMsg != null) ...[
                    const SizedBox(height: 12),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                      decoration: BoxDecoration(
                        color: isValid
                            ? AppTheme.emeraldGreen.withValues(alpha: 0.12)
                            : AppTheme.coralRose.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: isValid
                              ? AppTheme.emeraldGreen.withValues(alpha: 0.3)
                              : AppTheme.coralRose.withValues(alpha: 0.3),
                        ),
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(
                            isValid ? Icons.check_circle_outline : Icons.warning_amber_rounded,
                            size: 16,
                            color: isValid ? AppTheme.emeraldGreen : AppTheme.coralRose,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              validationMsg!,
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: isValid ? AppTheme.emeraldGreen : AppTheme.coralRose,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                  const SizedBox(height: 10),
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    value: skipDuplicates,
                    activeColor: AppTheme.emeraldGreen,
                    title: Text(
                      widget.localeService?.isIndonesian == true
                          ? 'Lewati duplikat catatan yang sudah ada'
                          : 'Skip existing duplicate records',
                      style: const TextStyle(fontSize: 11, color: AppTheme.textSecondary),
                    ),
                    onChanged: (val) => setModalState(() => skipDuplicates = val ?? true),
                    controlAffinity: ListTileControlAffinity.leading,
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogCtx),
                child: Text(t('cancel'), style: const TextStyle(color: AppTheme.textMuted)),
              ),
              ElevatedButton.icon(
                onPressed: isValid
                    ? () async {
                        Navigator.pop(dialogCtx);
                        final count = await widget.storageService.importSavingsData(
                          newPockets: preview!.pockets,
                          newRecords: preview!.records,
                          skipDuplicates: skipDuplicates,
                        );
                        if (mounted) {
                          setState(() {});
                          widget.onDataChanged();
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(t('importPocketSuccess').replaceAll('{pockets}', '${preview!.pockets.length}').replaceAll('{count}', '$count')),
                              backgroundColor: AppTheme.emeraldGreen,
                            ),
                          );
                        }
                      }
                    : null,
                icon: const Icon(Icons.file_upload, size: 16),
                label: Text(
                  widget.localeService?.isIndonesian == true ? 'Import Sekarang' : 'Import Now',
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.emeraldGreen,
                  foregroundColor: Colors.white,
                  disabledBackgroundColor: AppTheme.surfaceLighter,
                  disabledForegroundColor: AppTheme.textMuted,
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
