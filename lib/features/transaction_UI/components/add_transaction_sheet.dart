// lib/features/transactions/screens/add_transaction_sheet.dart

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

// Adjust path to match your project structure
import '../../../core/constants/transaction_categories.dart';

import '../../App/app_theme.dart';
import '../../App/app_widgets.dart';
import '../../bank_accounts/models/bank_account.dart';
import '../../bank_accounts/providers/bank_accounts_provider.dart';
import '../../transactions/providers/transaction_provider.dart';
import '../../../core/utils/inr_format.dart';

class AddTransactionSheet extends ConsumerStatefulWidget {
  const AddTransactionSheet({super.key});

  @override
  ConsumerState<AddTransactionSheet> createState() => _AddTransactionSheetState();
}

class _AddTransactionSheetState extends ConsumerState<AddTransactionSheet> {
  final _amountController = TextEditingController();
  final _noteController = TextEditingController();
  String _selectedType = 'debit';
  String _selectedCategory = 'Others';
  DateTime _selectedDate = DateTime.now();
  TimeOfDay _selectedTime = TimeOfDay.now();
  String? _selectedAccountId;
  bool _showAccountError = false;

  String _formatDate(DateTime d) {
    const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    return "${d.day} ${months[d.month - 1]} ${d.year}";
  }

  String _formatTime(TimeOfDay t) {
    final h = t.hourOfPeriod == 0 ? 12 : t.hourOfPeriod;
    final m = t.minute.toString().padLeft(2, '0');
    return '$h:$m ${t.period == DayPeriod.am ? 'AM' : 'PM'}';
  }

  /// Date + time combined, never later than now.
  DateTime get _when {
    final d = DateTime(_selectedDate.year, _selectedDate.month, _selectedDate.day,
        _selectedTime.hour, _selectedTime.minute);
    final now = DateTime.now();
    return d.isAfter(now) ? now : d;
  }

  bool _isToday(DateTime d) {
    final n = DateTime.now();
    return d.year == n.year && d.month == n.month && d.day == n.day;
  }

  @override
  void dispose() {
    _amountController.dispose();
    _noteController.dispose();
    super.dispose();
  }

  Widget _pickerTheme(BuildContext context, Widget? child, AppColorScheme c) {
    return Theme(
      data: Theme.of(context).copyWith(
        colorScheme: c.isDark
            ? ColorScheme.dark(
                primary: c.emerald,
                onPrimary: Colors.white,
                surface: c.surface,
                onSurface: c.textDark,
              )
            : ColorScheme.light(
                primary: c.textDark,
                onPrimary: Colors.white,
                surface: c.surface,
                onSurface: c.textDark,
              ),
      ),
      child: child!,
    );
  }

  @override
  Widget build(BuildContext context) {
    final kb = MediaQuery.of(context).viewInsets.bottom;
    final c = context.appColors;
    final accounts = ref.watch(bankAccountsProvider).accounts;
    // One saved account: it is the only choice, so pick it for the user.
    if (accounts.length == 1) {
      _selectedAccountId = accounts.first.account.id;
    } else if (_selectedAccountId != null &&
        !accounts.any((v) => v.account.id == _selectedAccountId)) {
      _selectedAccountId = null;
    }

    // 🛠️ THE FIX: Wrap the ENTIRE sheet in the SingleChildScrollView,
    // and apply the keyboard padding here.
    return SingleChildScrollView(
      padding: EdgeInsets.only(bottom: kb),
      physics: const BouncingScrollPhysics(),
      child: AppGlassSheet(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              "New Transaction",
              style: AppTextStyles.sectionHeading.copyWith(color: c.textDark),
            ),
            const SizedBox(height: 24),

            // ── Type Toggle (Debit/Credit) ──
            Row(
              children: [
                Expanded(
                  child: _TypeToggleBtn(
                    c: c,
                    label: 'Paid (Debit)',
                    icon: Icons.arrow_upward_rounded,
                    isSelected: _selectedType == 'debit',
                    activeColor: c.rose,
                    onTap: () => setState(() => _selectedType = 'debit'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: _TypeToggleBtn(
                    c: c,
                    label: 'Received',
                    icon: Icons.arrow_downward_rounded,
                    isSelected: _selectedType == 'credit',
                    activeColor: c.emerald,
                    onTap: () => setState(() => _selectedType = 'credit'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 24),

            // ── Amount & Date Header ──
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                const AppSectionLabel(title: "AMOUNT", padding: EdgeInsets.zero),

                // Date & Time chips
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _PickerChip(
                      c: c,
                      icon: Icons.calendar_today_rounded,
                      label: _formatDate(_selectedDate),
                      onTap: () async {
                        final picked = await showDatePicker(
                          context: context,
                          initialDate: _selectedDate,
                          firstDate: DateTime(2000),
                          lastDate: DateTime.now(),
                          builder: (context, child) => _pickerTheme(context, child, c),
                        );
                        if (picked == null) return;
                        setState(() {
                          _selectedDate = picked;
                          // Today with a time still ahead of now → move to now.
                          if (_isToday(picked)) {
                            final now = TimeOfDay.now();
                            if (_selectedTime.hour * 60 + _selectedTime.minute >
                                now.hour * 60 + now.minute) {
                              _selectedTime = now;
                            }
                          }
                        });
                      },
                    ),
                    const SizedBox(width: 6),
                    _PickerChip(
                      c: c,
                      icon: Icons.schedule_rounded,
                      label: _formatTime(_selectedTime),
                      onTap: () async {
                        final picked = await showTimePicker(
                          context: context,
                          initialTime: _selectedTime,
                          builder: (context, child) => _pickerTheme(context, child, c),
                        );
                        if (picked == null) return;
                        if (_isToday(_selectedDate)) {
                          final now = TimeOfDay.now();
                          if (picked.hour * 60 + picked.minute > now.hour * 60 + now.minute) {
                            if (context.mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text("That time hasn't happened yet today",
                                      style: TextStyle(fontWeight: FontWeight.w600, color: c.bg)),
                                  backgroundColor: c.textDark,
                                  behavior: SnackBarBehavior.floating,
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.sm)),
                                ),
                              );
                            }
                            return;
                          }
                        }
                        setState(() => _selectedTime = picked);
                      },
                    ),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 8),

            // ── Amount Input ──
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 4),
              decoration: BoxDecoration(
                color: c.surface2,
                borderRadius: BorderRadius.circular(AppRadius.md),
                border: Border.all(color: c.border),
              ),
              child: Row(
                children: [
                  Text('₹ ', style: TextStyle(fontSize: 24, fontWeight: FontWeight.w800, color: c.textMuted.withOpacity(0.5))),
                  Expanded(
                    child: TextField(
                      controller: _amountController,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      autofocus: true,
                      style: TextStyle(fontSize: 28, fontWeight: FontWeight.w800, color: c.textDark),
                      decoration: InputDecoration(
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        filled: false,
                        hintText: '0',
                        hintStyle: TextStyle(color: c.textMuted.withOpacity(0.4)),
                        isDense: true,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 24),

            // ── Category Selector (Horizontal Pills) ──
            const AppSectionLabel(title: "CATEGORY", padding: EdgeInsets.zero),
            const SizedBox(height: 12),
            SizedBox(
              height: 40,
              child: ListView.builder(
                scrollDirection: Axis.horizontal,
                physics: const BouncingScrollPhysics(),
                clipBehavior: Clip.none,
                itemCount: kTransactionCategories.length,
                itemBuilder: (context, index) {
                  final cat = kTransactionCategories[index];
                  final isSelected = _selectedCategory == cat.label;
                  return Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: GestureDetector(
                      onTap: () => setState(() => _selectedCategory = cat.label),
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 200),
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                        decoration: BoxDecoration(
                          color: isSelected ? cat.color : cat.color.withOpacity(c.isDark ? 0.15 : 0.05),
                          borderRadius: BorderRadius.circular(AppRadius.sm),
                          border: Border.all(color: isSelected ? cat.color : cat.color.withOpacity(c.isDark ? 0.3 : 0.15)),
                          boxShadow: isSelected && c.isDark
                              ? [BoxShadow(color: cat.color.withOpacity(0.3), blurRadius: 8, offset: const Offset(0, 4))]
                              : [],
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(cat.icon, color: isSelected ? Colors.white : cat.color, size: 16),
                            const SizedBox(width: 6),
                            Text(
                              cat.label,
                              style: TextStyle(
                                color: isSelected ? Colors.white : c.textDark,
                                fontWeight: isSelected ? FontWeight.w700 : FontWeight.w600,
                                fontSize: 13,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
            const SizedBox(height: 24),

            // ── Bank Account Selector ──
            if (accounts.isNotEmpty) ...[
              AppSectionLabel(
                title: _selectedType == 'debit' ? "PAID FROM" : "RECEIVED IN",
                padding: EdgeInsets.zero,
              ),
              const SizedBox(height: 12),
              SizedBox(
                height: 62,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  physics: const BouncingScrollPhysics(),
                  clipBehavior: Clip.none,
                  itemCount: accounts.length,
                  separatorBuilder: (_, __) => const SizedBox(width: 8),
                  itemBuilder: (context, index) {
                    final v = accounts[index];
                    return _AccountPill(
                      c: c,
                      view: v,
                      isSelected: _selectedAccountId == v.account.id,
                      activeColor: _selectedType == 'debit' ? c.rose : c.emerald,
                      onTap: () => setState(() {
                        _selectedAccountId = v.account.id;
                        _showAccountError = false;
                      }),
                    );
                  },
                ),
              ),
              if (_showAccountError) ...[
                const SizedBox(height: 8),
                Text(
                  "Choose the account this money ${_selectedType == 'debit' ? 'left' : 'went into'}",
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: c.rose),
                ),
              ],
              const SizedBox(height: 24),
            ],

            // ── Note Input ──
            const AppSectionLabel(title: "NOTE (OPTIONAL)", padding: EdgeInsets.zero),
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 4),
              decoration: BoxDecoration(
                color: c.surface2,
                borderRadius: BorderRadius.circular(AppRadius.md),
                border: Border.all(color: c.border),
              ),
              child: TextField(
                controller: _noteController,
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: c.textDark),
                decoration: InputDecoration(
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  filled: false,
                  hintText: 'What was this for?',
                  hintStyle: TextStyle(color: c.textMuted.withOpacity(0.4)),
                  isDense: true,
                ),
              ),
            ),
            const SizedBox(height: 32),

            // ── Save Button ──
            SizedBox(
              width: double.infinity,
              child: AppGradientButton(
                label: "Save Transaction",
                onPressed: () async {
                  final amount = double.tryParse(_amountController.text);
                  if (amount == null || amount <= 0) return;
                  if (accounts.isNotEmpty && _selectedAccountId == null) {
                    setState(() => _showAccountError = true);
                    return;
                  }

                  await ref.read(transactionProvider.notifier).addManualTransaction(
                    amount: amount,
                    type: _selectedType,
                    date: _when,
                    category: _selectedCategory,
                    note: _noteController.text.trim(),
                    accountId: _selectedAccountId,
                  );

                  if (context.mounted) {
                    Navigator.pop(context);
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text("Transaction added", style: TextStyle(fontWeight: FontWeight.w600, color: c.bg)),
                        backgroundColor: c.textDark, // Inverted colors for high contrast
                        behavior: SnackBarBehavior.floating,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.sm)),
                      ),
                    );
                  }
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// Custom Toggle Button for Debit/Credit
class _TypeToggleBtn extends StatelessWidget {
  final AppColorScheme c; // Added dynamic scheme
  final String label;
  final IconData icon;
  final bool isSelected;
  final Color activeColor;
  final VoidCallback onTap;

  const _TypeToggleBtn({
    required this.c,
    required this.label, required this.icon,
    required this.isSelected, required this.activeColor, required this.onTap
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.symmetric(vertical: 14),
        decoration: BoxDecoration(
          color: isSelected ? activeColor.withOpacity(c.isDark ? 0.15 : 0.12) : c.surface2,
          borderRadius: BorderRadius.circular(AppRadius.md),
          border: Border.all(color: isSelected ? activeColor.withOpacity(0.3) : c.border),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, color: isSelected ? activeColor : c.textMuted, size: 18),
            const SizedBox(width: 8),
            Text(
              label,
              style: TextStyle(
                color: isSelected ? activeColor : c.textMuted,
                fontWeight: isSelected ? FontWeight.w800 : FontWeight.w600,
                fontSize: 14,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
// Small chip used for the date and time pickers.
class _PickerChip extends StatelessWidget {
  final AppColorScheme c;
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  const _PickerChip({required this.c, required this.icon, required this.label, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: c.surface2,
          borderRadius: BorderRadius.circular(AppRadius.sm),
          border: Border.all(color: c.border),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 12, color: c.textDark),
            const SizedBox(width: 6),
            Text(label, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: c.textDark)),
          ],
        ),
      ),
    );
  }
}

// One saved bank account: bank name, ••last4 (or nickname) and balance.
class _AccountPill extends StatelessWidget {
  final AppColorScheme c;
  final BankAccountView view;
  final bool isSelected;
  final Color activeColor;
  final VoidCallback onTap;

  const _AccountPill({
    required this.c,
    required this.view,
    required this.isSelected,
    required this.activeColor,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final a = view.account;
    final title = a.nickname?.isNotEmpty == true ? a.nickname! : a.bankName;
    final sub = a.nickname?.isNotEmpty == true
        ? '${a.bankName} ••${a.last4}'
        : '••${a.last4}${view.balance != null ? '  ·  ₹${formatInr(view.balance!)}' : ''}';
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: isSelected ? activeColor.withOpacity(c.isDark ? 0.15 : 0.12) : c.surface2,
          borderRadius: BorderRadius.circular(AppRadius.md),
          border: Border.all(color: isSelected ? activeColor.withOpacity(0.5) : c.border),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              isSelected ? Icons.check_circle_rounded : Icons.account_balance_rounded,
              size: 20,
              color: isSelected ? activeColor : c.textMuted,
            ),
            const SizedBox(width: 10),
            Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: isSelected ? FontWeight.w800 : FontWeight.w700,
                    color: c.textDark,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  sub,
                  style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: c.textMuted),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
