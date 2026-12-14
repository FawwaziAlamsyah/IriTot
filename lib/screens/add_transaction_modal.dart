import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';
import 'package:intl/intl.dart';
import 'package:image_picker/image_picker.dart';
import '../models/transaction_item.dart';
import '../models/wallet.dart';
import '../models/category.dart';
import '../services/storage_service.dart';
import '../services/ai_service.dart';
import '../services/locale_service.dart';
import '../services/speech_service.dart';
import '../widgets/voice_wave.dart';
import '../theme/app_theme.dart';
import '../widgets/currency_input_formatter.dart';

class AddTransactionModal extends StatefulWidget {
  final StorageService storageService;
  final AiService aiService;
  final LocaleService? localeService;
  final VoidCallback onTransactionAdded;
  final String? initialType;
  final bool openWithVoice;
  final double? initialAmount;
  final String? initialNote;
  final String? initialCategoryId;
  final String? initialWalletId;

  const AddTransactionModal({
    super.key,
    required this.storageService,
    required this.aiService,
    this.localeService,
    required this.onTransactionAdded,
    this.initialType,
    this.openWithVoice = false,
    this.initialAmount,
    this.initialNote,
    this.initialCategoryId,
    this.initialWalletId,
  });

  @override
  State<AddTransactionModal> createState() => _AddTransactionModalState();
}

class _AddTransactionModalState extends State<AddTransactionModal> {
  late String _type; // 'expense', 'income', 'transfer'
  final TextEditingController _amountController = TextEditingController();
  final TextEditingController _noteController = TextEditingController();
  final TextEditingController _voiceInputController = TextEditingController();

  late List<Wallet> _wallets;
  late List<CategoryItem> _categories;
  late String _selectedWalletId;
  String? _selectedDestWalletId;
  late String _selectedCategoryId;
  DateTime _selectedDate = DateTime.now();

  bool _isVoiceRecording = false;
  bool _isScanningReceipt = false;

  String t(String key) => widget.localeService?.t(key) ?? key;

  @override
  void initState() {
    super.initState();
    _type = widget.initialType ?? 'expense';
    _wallets = widget.storageService.getWallets();
    _categories = widget.storageService.getCategories();

    _selectedWalletId = _wallets.isNotEmpty ? _wallets.first.id : 'w_cash';
    _selectedDestWalletId = _wallets.length > 1 ? _wallets[1].id : null;

    final initialCats = _categories.where((c) => c.type == _type).toList();
    _selectedCategoryId = _type == 'transfer'
        ? 'no_category'
        : (initialCats.isNotEmpty
            ? initialCats.first.id
            : (_categories.isNotEmpty ? _categories.first.id : 'cat_food'));

    if (widget.initialAmount != null && widget.initialAmount! > 0) {
      _amountController.text = ThousandsSeparatorInputFormatter.format(widget.initialAmount!);
    }
    if (widget.initialNote != null && widget.initialNote!.isNotEmpty) {
      _noteController.text = widget.initialNote!;
    }
    if (_type != 'transfer' && widget.initialCategoryId != null && _categories.any((c) => c.id == widget.initialCategoryId)) {
      _selectedCategoryId = widget.initialCategoryId!;
    }
    if (widget.initialWalletId != null && _wallets.any((w) => w.id == widget.initialWalletId)) {
      _selectedWalletId = widget.initialWalletId!;
    } else if (_type != 'transfer') {
      _autoSwitchWalletForCategory(_selectedCategoryId);
    }
    if (_selectedDestWalletId == _selectedWalletId) {
      _selectedDestWalletId = _wallets.where((w) => w.id != _selectedWalletId).firstOrNull?.id;
    }

    if (widget.openWithVoice) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _toggleVoiceRecording();
      });
    }
  }

  @override
  void dispose() {
    if (_isVoiceRecording) {
      SpeechService.instance.stopListening();
    }
    _amountController.dispose();
    _noteController.dispose();
    _voiceInputController.dispose();
    super.dispose();
  }

  bool _voiceCancelled = false;

  /// Called once when listening ends (silence, manual stop or engine end):
  /// the full spoken sentence is parsed against the user's categories and wallets.
  void _finishVoice() {
    if (!_isVoiceRecording || !mounted) return;
    setState(() => _isVoiceRecording = false);
    if (_voiceCancelled) return;
    final text = _voiceInputController.text.trim();
    if (text.isEmpty) return;
    _applyParsedVoice(text);
  }

  void _toggleVoiceRecording() async {
    if (_isVoiceRecording) {
      // Tap again = finish now and process what was said
      SpeechService.instance.stopListening();
      _finishVoice();
      return;
    }

    _voiceCancelled = false;
    _voiceInputController.clear();
    setState(() => _isVoiceRecording = true);

    final started = await SpeechService.instance.startListening(
      onResult: (text) {
        if (!mounted) return;
        // Only show live text; parsing waits until the user finishes speaking
        setState(() => _voiceInputController.text = text);
      },
      onEnd: _finishVoice,
      onError: (err) {
        if (mounted) {
          setState(() => _isVoiceRecording = false);
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(err),
              backgroundColor: AppTheme.coralRose,
              duration: const Duration(seconds: 2),
            ),
          );
        }
      },
    );

    if (!started && mounted) {
      setState(() => _isVoiceRecording = false);
    }
  }
  void _applyParsedVoice(String text) {
    if (text.trim().isEmpty) return;
    final parsed = widget.aiService.parseOfflineVoiceOrText(text, categories: _categories, wallets: _wallets);
    setState(() {
      _type = parsed['type'] as String;
      final amount = parsed['amount'] as double;
      if (amount > 0) {
        _amountController.text = ThousandsSeparatorInputFormatter.format(amount);
      }
      _selectedCategoryId = parsed['categoryId'] as String;
      _selectedWalletId = parsed['walletId'] as String;
      _noteController.text = parsed['note'] as String;
      _isVoiceRecording = false;
    });

    final typeLabel = _type == 'income' ? t('income') : (_type == 'transfer' ? t('transfer') : t('expense'));
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          t('addTxDetected').replaceAll('{type}', typeLabel).replaceAll('{amount}', _amountController.text),
        ),
        backgroundColor: AppTheme.emeraldGreen,
        duration: const Duration(seconds: 2),
      ),
    );
  }

  void _pickAndScanReceipt() async {
    showModalBottomSheet(
      context: context,
      backgroundColor: AppTheme.surfaceDark,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  t('scanReceiptTitle'),
                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: AppTheme.textPrimary),
                ),
                const SizedBox(height: 16),
                ListTile(
                  leading: const Icon(Icons.camera_alt_outlined, color: AppTheme.cyanAccent),
                  title: Text(t('takePhoto'), style: const TextStyle(color: AppTheme.textPrimary, fontSize: 14)),
                  onTap: () {
                    Navigator.pop(ctx);
                    _processReceipt(ImageSource.camera);
                  },
                ),
                const Divider(color: AppTheme.borderDark, height: 1),
                ListTile(
                  leading: const Icon(Icons.photo_library_outlined, color: AppTheme.emeraldGreen),
                  title: Text(t('chooseGallery'), style: const TextStyle(color: AppTheme.textPrimary, fontSize: 14)),
                  onTap: () {
                    Navigator.pop(ctx);
                    _processReceipt(ImageSource.gallery);
                  },
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  void _processReceipt(ImageSource source) async {
    try {
      final picker = ImagePicker();
      final file = await picker.pickImage(source: source);
      if (file == null) return;

      setState(() => _isScanningReceipt = true);

      final bytes = await file.readAsBytes();
      final result = await widget.aiService.analyzeReceiptImage(
        imageBytes: bytes,
        filePath: file.path,
        wallets: _wallets,
        categories: _categories,
      );

      if (!mounted) return;
      setState(() {
        _isScanningReceipt = false;
        final amount = result['amount'] as double? ?? 0.0;
        if (amount > 0) {
          _amountController.text = ThousandsSeparatorInputFormatter.format(amount);
        }
        final note = result['note'] as String? ?? '';
        if (note.isNotEmpty) {
          _noteController.text = note;
        }
        final catId = result['categoryId'] as String?;
        if (catId != null) {
          _selectedCategoryId = catId;
        }
        final walletId = result['walletId'] as String?;
        if (walletId != null) {
          _selectedWalletId = walletId;
        }
        _type = 'expense';
      });

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('${t('receiptLoggedSuccess')} Rp ${_amountController.text}'),
          backgroundColor: AppTheme.emeraldGreen,
          duration: const Duration(seconds: 2),
        ),
      );
    } catch (e) {
      if (mounted) {
        setState(() => _isScanningReceipt = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Gagal memindai struk: $e'), backgroundColor: AppTheme.coralRose),
        );
      }
    }
  }

  void _addQuickAmount(double amount) {
    final current = ThousandsSeparatorInputFormatter.parse(_amountController.text);
    final updated = current + amount;
    _amountController.text = ThousandsSeparatorInputFormatter.format(updated);
  }

  void _showValidationAlert(String message, {String? title}) {
    showDialog(
      context: context,
      builder: (dialogCtx) {
        return AlertDialog(
          backgroundColor: AppTheme.surfaceDark,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
            side: const BorderSide(color: AppTheme.borderDark),
          ),
          title: Row(
            children: [
              const Icon(Icons.warning_amber_rounded, color: AppTheme.coralRose, size: 22),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  title ?? t('notice'),
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: AppTheme.textPrimary,
                  ),
                ),
              ),
            ],
          ),
          content: Text(
            message,
            style: const TextStyle(
              fontSize: 13,
              color: AppTheme.textSecondary,
              height: 1.4,
            ),
          ),
          actionsPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          actions: [
            ElevatedButton(
              onPressed: () => Navigator.pop(dialogCtx),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.emeraldGreen,
                foregroundColor: Colors.black,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 8),
              ),
              child: Text(t('ok'), style: const TextStyle(fontWeight: FontWeight.w700)),
            ),
          ],
        );
      },
    );
  }

  String _formatDate(DateTime date) {
    final locale = widget.localeService?.isIndonesian == true ? 'id_ID' : 'en_US';
    return DateFormat('EEEE, dd MMM yyyy', locale).format(date);
  }

  bool _isTodayDate(DateTime date) {
    final now = DateTime.now();
    return date.year == now.year && date.month == now.month && date.day == now.day;
  }

  bool _isYesterdayDate(DateTime date) {
    final now = DateTime.now();
    final yest = now.subtract(const Duration(days: 1));
    return date.year == yest.year && date.month == yest.month && date.day == yest.day;
  }

  Future<void> _pickDate(BuildContext context) async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _selectedDate.isAfter(now) ? now : _selectedDate,
      firstDate: DateTime(2020),
      lastDate: now,
      builder: (context, child) {
        return Theme(
          data: ThemeData.dark().copyWith(
            scaffoldBackgroundColor: AppTheme.bgDark,
            colorScheme: const ColorScheme.dark(
              primary: AppTheme.emeraldGreen,
              onPrimary: Colors.black,
              surface: AppTheme.surfaceDark,
              onSurface: AppTheme.textPrimary,
            ),
            dialogTheme: const DialogThemeData(backgroundColor: AppTheme.surfaceDark),
          ),
          child: child!,
        );
      },
    );

    if (picked != null) {
      setState(() {
        _selectedDate = DateTime(
          picked.year,
          picked.month,
          picked.day,
          now.hour,
          now.minute,
          now.second,
        );
        _autoSwitchWalletForCategory(_selectedCategoryId);
      });
    }
  }

  void _autoSwitchWalletForCategory(String categoryId) {
    if (categoryId.isEmpty || categoryId == 'no_category') return;
    final budgets = widget.storageService.getBudgets(_selectedDate.month, _selectedDate.year);
    final b = budgets.where((b) => b.categoryId == categoryId).firstOrNull;
    if (b != null && b.walletId != null && b.walletId!.isNotEmpty) {
      if (_wallets.any((w) => w.id == b.walletId)) {
        _selectedWalletId = b.walletId!;
      }
    }
  }

  bool _isSavingsCategory(CategoryItem c) {
    if (c.id == 'cat_savings') return true;
    final name = c.name.toLowerCase();
    return name.contains('tabung') || name.contains('pocket') || name.contains('saving');
  }

  void _saveTransaction() async {
    final amount = ThousandsSeparatorInputFormatter.parse(_amountController.text);
    if (amount <= 0) {
      _showValidationAlert(t('addTxErrAmount'));
      return;
    }

    if (_type == 'transfer' && _selectedWalletId == _selectedDestWalletId) {
      _showValidationAlert(t('errSameWallet'));
      return;
    }

    final currentWallets = widget.storageService.getWallets();
    final selectedWallet = currentWallets.firstWhere(
      (w) => w.id == _selectedWalletId,
      orElse: () => _wallets.firstWhere(
        (w) => w.id == _selectedWalletId,
        orElse: () => _wallets.first,
      ),
    );

    // Strict wallet balance validation:
    // - Transfer only allows non-budget available balance (excludes Monthly Budget funds).
    // - Expense validates against full wallet balance (budgeted categories can spend their allocated funds).
    if (_type == 'transfer') {
      final availableBal = widget.storageService.getAvailableWalletBalance(
        selectedWallet.id,
        _selectedDate.month,
        _selectedDate.year,
      );
      if (amount > availableBal) {
        final fmtBal = availableBal <= 0
            ? '0'
            : ThousandsSeparatorInputFormatter.format(availableBal);
        _showValidationAlert(
          '${t('errInsufficientTransferBalance')} (${selectedWallet.name}: Rp $fmtBal). ${t('errTransferExcludesBudget')}',
        );
        return;
      }
    } else if (_type == 'expense') {
      if (amount > selectedWallet.balance) {
        final fmtBal = selectedWallet.balance <= 0
            ? '0'
            : ThousandsSeparatorInputFormatter.format(selectedWallet.balance);
        _showValidationAlert(
          '${t('errInsufficientWalletBalance')} (${selectedWallet.name}: Rp $fmtBal). ${t('errPleaseSelectWalletWithBalance')}',
        );
        return;
      }
    }

    final isNoCategory = _selectedCategoryId == 'no_category' || _selectedCategoryId.isEmpty;

    // Check if expense amount without category exceeds unallocated cash
    if (_type == 'expense') {
      final now = _selectedDate;
      final totalCash = widget.storageService.getTotalBalance();
      final activeExpenseCatIds = _categories
          .where((c) => c.type == 'expense' && !_isSavingsCategory(c))
          .map((c) => c.id)
          .toSet();
      final existingBudgets = widget.storageService
          .getBudgets(now.month, now.year)
          .where((b) => activeExpenseCatIds.contains(b.categoryId))
          .toList();
      final totalMonthlyBudget = existingBudgets.fold(0.0, (sum, b) => sum + b.monthlyLimit);
      final unallocatedCash = (totalCash - totalMonthlyBudget).clamp(0.0, double.infinity);

      if (isNoCategory) {
        if (amount > unallocatedCash) {
          final fmtAvailable = unallocatedCash <= 0
              ? '0'
              : ThousandsSeparatorInputFormatter.format(unallocatedCash);
          _showValidationAlert(
            '${t('errNonCategoryInsufficient')} (Rp $fmtAvailable). ${t('errPleaseSelectCategoryWithLimit')}',
          );
          return;
        }
      } else {
        final hasLimit = existingBudgets.any((b) => b.categoryId == _selectedCategoryId && b.monthlyLimit > 0);
        if (amount > unallocatedCash && !hasLimit) {
          _showValidationAlert(t('errCategoryHasNoLimit'));
          return;
        }
      }
    }

    final item = TransactionItem(
      id: const Uuid().v4(),
      walletId: _selectedWalletId,
      destinationWalletId: _type == 'transfer' ? _selectedDestWalletId : null,
      categoryId: _type == 'transfer'
          ? 'cat_transfer'
          : (isNoCategory ? 'no_category' : _selectedCategoryId),
      type: _type,
      amount: amount,
      note: _noteController.text.trim().isEmpty
          ? (_type == 'income' ? t('income') : (_type == 'transfer' ? t('transfer') : t('expense')))
          : _noteController.text.trim(),
      date: _selectedDate,
    );

    await widget.storageService.addTransaction(item);
    widget.onTransactionAdded();
    if (mounted) {
      Navigator.pop(context);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isExpense = _type == 'expense';
    final isIncome = _type == 'income';
    final isTransfer = _type == 'transfer';
    final filteredCategories = isTransfer
        ? _categories
        : _categories.where((c) => c.type == _type).toList();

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
        bottom: MediaQuery.of(context).viewInsets.bottom + 24,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Handle Bar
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

            // Header & Action Switchers (Voice & Camera)
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  t('addTxTitle'),
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                    color: AppTheme.textPrimary,
                  ),
                ),
                Row(
                  children: [
                    // Tombol Scan Foto Struk
                    IconButton(
                      onPressed: _isScanningReceipt ? null : _pickAndScanReceipt,
                      icon: _isScanningReceipt
                          ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: AppTheme.cyanAccent))
                          : const Icon(Icons.document_scanner_outlined, color: AppTheme.cyanAccent),
                      tooltip: t('addTxScanTooltip'),
                    ),
                    // Tombol Voice
                    IconButton(
                      onPressed: _toggleVoiceRecording,
                      icon: PulsingMic(
                        active: _isVoiceRecording,
                        color: AppTheme.coralRose,
                        child: Icon(
                          _isVoiceRecording ? Icons.mic : Icons.mic_none,
                          color: _isVoiceRecording ? AppTheme.coralRose : AppTheme.violetAI,
                        ),
                      ),
                      tooltip: t('addTxVoiceTooltip'),
                    ),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 12),

            // Voice Bar Active Indicator
            if (_isVoiceRecording)
              Container(
                margin: const EdgeInsets.only(bottom: 16),
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: AppTheme.violetAI.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: AppTheme.violetAI.withValues(alpha: 0.4)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const VoiceWave(color: AppTheme.violetAI, height: 22),
                        const SizedBox(width: 8),
                        Text(
                          t('addTxVoiceHeader'),
                          style: const TextStyle(fontWeight: FontWeight.w700, color: AppTheme.textPrimary, fontSize: 13),
                        ),
                        const Spacer(),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(
                            color: AppTheme.coralRose.withValues(alpha: 0.2),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            t('listeningVoice'),
                            style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: AppTheme.coralRose),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: _voiceInputController,
                      style: const TextStyle(color: AppTheme.textPrimary, fontSize: 13),
                      decoration: InputDecoration(
                        hintText: t('addTxVoiceHint'),
                        hintStyle: TextStyle(color: AppTheme.textMuted.withValues(alpha: 0.8), fontSize: 12),
                        filled: true,
                        fillColor: AppTheme.surfaceLighter,
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide.none),
                        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                      ),
                      onSubmitted: _applyParsedVoice,
                    ),
                    const SizedBox(height: 6),
                    Text(
                      t('voiceAutoStopHint'),
                      style: const TextStyle(fontSize: 10, color: AppTheme.textMuted),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        TextButton(
                          onPressed: () {
                            _voiceCancelled = true;
                            SpeechService.instance.stopListening();
                            setState(() => _isVoiceRecording = false);
                          },
                          child: Text(t('cancel'), style: const TextStyle(color: AppTheme.textMuted)),
                        ),
                        const SizedBox(width: 8),
                        ElevatedButton(
                          onPressed: () {
                            SpeechService.instance.stopListening();
                            _finishVoice();
                          },
                          style: ElevatedButton.styleFrom(
                            backgroundColor: AppTheme.violetAI,
                            foregroundColor: Colors.white,
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                          ),
                          child: Text(t('apply'), style: const TextStyle(fontWeight: FontWeight.w700)),
                        ),
                      ],
                    )
                  ],
                ),
              ),

            // Type Segmented Control
            Container(
              decoration: BoxDecoration(
                color: AppTheme.surfaceLighter,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: AppTheme.borderDark),
              ),
              padding: const EdgeInsets.all(4),
              child: Row(
                children: [
                  _buildTypeTab('expense', t('expense'), isExpense ? AppTheme.coralRose : null),
                  _buildTypeTab('income', t('income'), isIncome ? AppTheme.emeraldGreen : null),
                  _buildTypeTab('transfer', t('transfer'), isTransfer ? AppTheme.cyanAccent : null),
                ],
              ),
            ),
            const SizedBox(height: 20),

            // Amount Input Field
            Text(
              t('addTxAmount'),
              style: const TextStyle(color: AppTheme.textSecondary, fontSize: 12, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 6),
            TextField(
              controller: _amountController,
              keyboardType: TextInputType.number,
              inputFormatters: [ThousandsSeparatorInputFormatter()],
              style: TextStyle(
                fontSize: 26,
                fontWeight: FontWeight.w800,
                color: isExpense
                    ? AppTheme.coralRose
                    : (isIncome ? AppTheme.emeraldGreen : AppTheme.cyanAccent),
                letterSpacing: -0.5,
              ),
              decoration: InputDecoration(
                prefixText: 'Rp ',
                prefixStyle: const TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w700,
                  color: AppTheme.textMuted,
                ),
                hintText: '0',
                hintStyle: TextStyle(color: AppTheme.textMuted.withValues(alpha: 0.5)),
                filled: true,
                fillColor: AppTheme.surfaceLighter,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(16),
                  borderSide: const BorderSide(color: AppTheme.borderDark),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(16),
                  borderSide: const BorderSide(color: AppTheme.borderDark),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(16),
                  borderSide: BorderSide(
                    color: isExpense
                        ? AppTheme.coralRose
                        : (isIncome ? AppTheme.emeraldGreen : AppTheme.cyanAccent),
                    width: 1.5,
                  ),
                ),
                contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              ),
            ),
            const SizedBox(height: 10),

            // Quick Amount Chips
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  _buildQuickChip(10000, '+10rb'),
                  _buildQuickChip(20000, '+20rb'),
                  _buildQuickChip(50000, '+50rb'),
                  _buildQuickChip(100000, '+100rb'),
                  _buildQuickChip(500000, '+500rb'),
                ],
              ),
            ),
            const SizedBox(height: 18),

            // Wallet Selection
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        isTransfer ? t('addTxFromWallet') : t('addTxWallet'),
                        style: const TextStyle(color: AppTheme.textSecondary, fontSize: 12, fontWeight: FontWeight.w600),
                      ),
                      const SizedBox(height: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        decoration: BoxDecoration(
                          color: AppTheme.surfaceLighter,
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: AppTheme.borderDark),
                        ),
                        child: DropdownButtonHideUnderline(
                          child: DropdownButton<String>(
                            value: _selectedWalletId,
                            isExpanded: true,
                            dropdownColor: AppTheme.surfaceDark,
                            items: _wallets.map((w) {
                              final displayBal = isTransfer
                                  ? widget.storageService.getAvailableWalletBalance(w.id, _selectedDate.month, _selectedDate.year)
                                  : w.balance;
                              final isZero = displayBal <= 0;
                              final fmtBal = isZero ? '0' : ThousandsSeparatorInputFormatter.format(displayBal);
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
                                          fontWeight: FontWeight.w600,
                                          color: isZero ? AppTheme.textMuted : AppTheme.textPrimary,
                                        ),
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Text(
                                      isZero ? 'Rp 0 (${t('emptyBalance')})' : 'Rp $fmtBal',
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
                              if (val != null) {
                                setState(() {
                                  _selectedWalletId = val;
                                  if (_type == 'transfer' && _selectedDestWalletId == val) {
                                    _selectedDestWalletId = _wallets.where((w) => w.id != val).firstOrNull?.id;
                                  }
                                });
                              }
                            },
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                if (isTransfer) ...[
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          t('addTxToWallet'),
                          style: const TextStyle(color: AppTheme.textSecondary, fontSize: 12, fontWeight: FontWeight.w600),
                        ),
                        const SizedBox(height: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          decoration: BoxDecoration(
                            color: AppTheme.surfaceLighter,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: AppTheme.borderDark),
                          ),
                          child: DropdownButtonHideUnderline(
                            child: DropdownButton<String>(
                              value: _selectedDestWalletId,
                              isExpanded: true,
                              dropdownColor: AppTheme.surfaceDark,
                              items: _wallets
                                  .where((w) => w.id != _selectedWalletId)
                                  .map((w) {
                                final displayBal = widget.storageService.getAvailableWalletBalance(w.id, _selectedDate.month, _selectedDate.year);
                                final isZero = displayBal <= 0;
                                final fmtBal = isZero ? '0' : ThousandsSeparatorInputFormatter.format(displayBal);
                                return DropdownMenuItem(
                                  value: w.id,
                                  child: Row(
                                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                    children: [
                                      Flexible(
                                        child: Text(
                                          w.name,
                                          style: const TextStyle(fontSize: 13, color: AppTheme.textPrimary),
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Text(
                                        'Rp $fmtBal',
                                        style: const TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w600,
                                          color: AppTheme.textMuted,
                                        ),
                                      ),
                                    ],
                                  ),
                                );
                              }).toList(),
                              onChanged: (val) {
                                if (val != null) setState(() => _selectedDestWalletId = val);
                              },
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 18),

            // Date Selection
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  t('addTxDate'),
                  style: const TextStyle(color: AppTheme.textSecondary, fontSize: 12, fontWeight: FontWeight.w600),
                ),
                if (_isTodayDate(_selectedDate))
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                    decoration: BoxDecoration(
                      color: AppTheme.emeraldGreen.withValues(alpha: 0.15),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      t('today'),
                      style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: AppTheme.emeraldGreen),
                    ),
                  )
                else if (_isYesterdayDate(_selectedDate))
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                    decoration: BoxDecoration(
                      color: AppTheme.cyanAccent.withValues(alpha: 0.15),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      t('yesterday'),
                      style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: AppTheme.cyanAccent),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 6),
            InkWell(
              onTap: () => _pickDate(context),
              borderRadius: BorderRadius.circular(14),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                decoration: BoxDecoration(
                  color: AppTheme.surfaceLighter,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: AppTheme.borderDark),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.calendar_today_outlined, size: 16, color: AppTheme.cyanAccent),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        _formatDate(_selectedDate),
                        style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppTheme.textPrimary),
                      ),
                    ),
                    const Icon(Icons.arrow_drop_down, color: AppTheme.textMuted),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 8),

            // Quick Date Chips: Hari Ini | Kemarin | Kalender
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  _buildQuickDateChip(
                    label: t('today'),
                    isSelected: _isTodayDate(_selectedDate),
                    onTap: () {
                      final now = DateTime.now();
                      setState(() {
                        _selectedDate = now;
                        _autoSwitchWalletForCategory(_selectedCategoryId);
                      });
                    },
                  ),
                  const SizedBox(width: 8),
                  _buildQuickDateChip(
                    label: t('yesterday'),
                    isSelected: _isYesterdayDate(_selectedDate),
                    onTap: () {
                      final now = DateTime.now();
                      final yest = now.subtract(const Duration(days: 1));
                      setState(() {
                        _selectedDate = DateTime(yest.year, yest.month, yest.day, now.hour, now.minute, now.second);
                        _autoSwitchWalletForCategory(_selectedCategoryId);
                      });
                    },
                  ),
                  const SizedBox(width: 8),
                  _buildQuickDateChip(
                    label: t('chooseCalendar'),
                    isSelected: !_isTodayDate(_selectedDate) && !_isYesterdayDate(_selectedDate),
                    icon: Icons.edit_calendar_outlined,
                    onTap: () => _pickDate(context),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 18),

            // Category Selection (Optional: with "Tanpa Kategori", hidden for Transfer)
            if (!isTransfer) ...[
              Text(
                t('addTxCategory'),
                style: const TextStyle(color: AppTheme.textSecondary, fontSize: 12, fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 8),
              SizedBox(
                height: 40,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: filteredCategories.length + 1,
                  separatorBuilder: (context, index) => const SizedBox(width: 8),
                  itemBuilder: (context, index) {
                    if (index == 0) {
                      final isSelected = _selectedCategoryId == 'no_category' || _selectedCategoryId.isEmpty;
                      return GestureDetector(
                        onTap: () => setState(() => _selectedCategoryId = 'no_category'),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                          decoration: BoxDecoration(
                            color: isSelected ? AppTheme.cyanAccent.withValues(alpha: 0.2) : AppTheme.surfaceLighter,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: isSelected ? AppTheme.cyanAccent : AppTheme.borderDark,
                              width: isSelected ? 1.5 : 1,
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.label_off_outlined, size: 14, color: isSelected ? AppTheme.cyanAccent : AppTheme.textSecondary),
                              const SizedBox(width: 6),
                              Text(
                                t('noCategory'),
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                                  color: isSelected ? AppTheme.cyanAccent : AppTheme.textSecondary,
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    }

                    final cat = filteredCategories[index - 1];
                    final isSelected = cat.id == _selectedCategoryId;
                    return GestureDetector(
                      onTap: () {
                        final nextCatId = isSelected ? 'no_category' : cat.id;
                        setState(() {
                          _selectedCategoryId = nextCatId;
                          _autoSwitchWalletForCategory(nextCatId);
                        });
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                        decoration: BoxDecoration(
                          color: isSelected ? Color(cat.colorValue).withValues(alpha: 0.2) : AppTheme.surfaceLighter,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: isSelected ? Color(cat.colorValue) : AppTheme.borderDark,
                            width: isSelected ? 1.5 : 1,
                          ),
                        ),
                        child: Center(
                          child: Text(
                            cat.name,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                              color: isSelected ? Color(cat.colorValue) : AppTheme.textSecondary,
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
              const SizedBox(height: 18),
            ],

            // Note Input
            Text(
              t('addTxNote'),
              style: const TextStyle(color: AppTheme.textSecondary, fontSize: 12, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 6),
            TextField(
              controller: _noteController,
                maxLength: 500,
                minLines: 1,
                maxLines: 4,
                keyboardType: TextInputType.multiline,
              style: const TextStyle(color: AppTheme.textPrimary, fontSize: 13),
              decoration: InputDecoration(
                hintText: t('addTxNoteHint'),
                hintStyle: TextStyle(color: AppTheme.textMuted.withValues(alpha: 0.7), fontSize: 13),
                filled: true,
                fillColor: AppTheme.surfaceLighter,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: const BorderSide(color: AppTheme.borderDark),
                ),
                contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              ),
            ),
            const SizedBox(height: 24),

            // Submit Button
            SizedBox(
              width: double.infinity,
              height: 50,
              child: ElevatedButton(
                onPressed: _saveTransaction,
                style: ElevatedButton.styleFrom(
                  backgroundColor: isExpense
                      ? AppTheme.coralRose
                      : (isIncome ? AppTheme.emeraldGreen : AppTheme.cyanAccent),
                  foregroundColor: Colors.white,
                  elevation: 0,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                ),
                child: Text(
                  isTransfer
                      ? t('addTxSaveTransfer')
                      : (isExpense ? t('addTxSaveExpense') : t('addTxSaveIncome')),
                  style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTypeTab(String type, String label, Color? activeColor) {
    final isSelected = _type == type;
    return Expanded(
      child: GestureDetector(
        onTap: () {
          setState(() {
            _type = type;
            if (type == 'transfer') {
              _selectedCategoryId = 'no_category';
              if (_selectedDestWalletId == null || _selectedDestWalletId == _selectedWalletId) {
                _selectedDestWalletId = _wallets.where((w) => w.id != _selectedWalletId).firstOrNull?.id;
              }
            } else {
              final newCats = _categories.where((c) => c.type == type).toList();
              if (newCats.isNotEmpty) {
                _selectedCategoryId = newCats.first.id;
                _autoSwitchWalletForCategory(_selectedCategoryId);
              } else {
                _selectedCategoryId = 'no_category';
              }
            }
          });
        },
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 8),
          decoration: BoxDecoration(
            color: isSelected ? (activeColor ?? AppTheme.surfaceDark) : Colors.transparent,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Text(
            label,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 12,
              fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
              color: isSelected ? Colors.white : AppTheme.textMuted,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildQuickChip(double amount, String label) {
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: ActionChip(
        label: Text(label, style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: AppTheme.textSecondary)),
        backgroundColor: AppTheme.surfaceLighter,
        side: const BorderSide(color: AppTheme.borderDark),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        onPressed: () => _addQuickAmount(amount),
      ),
    );
  }

  Widget _buildQuickDateChip({
    required String label,
    required bool isSelected,
    required VoidCallback onTap,
    IconData? icon,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: isSelected ? AppTheme.cyanAccent.withValues(alpha: 0.15) : AppTheme.surfaceLighter,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: isSelected ? AppTheme.cyanAccent : AppTheme.borderDark,
            width: isSelected ? 1.2 : 1,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(icon, size: 13, color: isSelected ? AppTheme.cyanAccent : AppTheme.textSecondary),
              const SizedBox(width: 5),
            ],
            Text(
              label,
              style: TextStyle(
                fontSize: 11,
                fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                color: isSelected ? AppTheme.cyanAccent : AppTheme.textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
