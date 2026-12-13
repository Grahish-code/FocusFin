// Profile > Account > Bank Information
//
// BankInfoSheet    — list of the banks picked during setup.
// BankDetailSheet  — accounts of one bank: balance (show / update / add),
//                    last-4 account number, optional debit card last-4.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/utils/inr_format.dart';
import '../../App/app_theme.dart';
import '../../App/app_widgets.dart';
import '../../bank_accounts/models/bank_account.dart';
import '../../bank_accounts/providers/bank_accounts_provider.dart';
import '../../setup/providers/setup_provider.dart';
import '../../sms/providers/balance_provider.dart';

void _openSheet(BuildContext context, Widget child) {
  showModalBottomSheet(
    context: context,
    backgroundColor: Colors.transparent,
    isScrollControlled: true,
    builder: (_) => child,
  );
}

/// Scrollable body that stays above the keyboard.
class _SheetScroll extends StatelessWidget {
  final Widget child;
  const _SheetScroll({required this.child});

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    return Padding(
      padding: EdgeInsets.only(bottom: mq.viewInsets.bottom),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: mq.size.height * 0.82),
        child: SingleChildScrollView(
          physics: const BouncingScrollPhysics(),
          child: child,
        ),
      ),
    );
  }
}

String _shortDate(DateTime d) {
  const m = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  final h = d.hour % 12 == 0 ? 12 : d.hour % 12;
  final min = d.minute.toString().padLeft(2, '0');
  return '${d.day} ${m[d.month - 1]} ${d.year}, $h:$min ${d.hour < 12 ? 'AM' : 'PM'}';
}

// ═══════════════════════════════════════════════════════════════
//  1. BANK LIST
// ═══════════════════════════════════════════════════════════════
class BankInfoSheet extends ConsumerWidget {
  const BankInfoSheet({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.appColors;
    final banks = ref.watch(setupProvider).selectedBankNames;
    final accounts = ref.watch(bankAccountsProvider);

    return AppGlassSheet(
      child: _SheetScroll(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text("Bank Information", style: AppTextStyles.sectionHeading.copyWith(color: c.textDark)),
            const SizedBox(height: 6),
            Text(
              "Save each account's last 4 digits so only SMS for your accounts are tracked, and add a balance for banks that don't send one.",
              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w500, color: c.textMuted, height: 1.4),
            ),
            const SizedBox(height: 20),
            if (banks.isEmpty)
              Text("No banks selected yet.", style: TextStyle(color: c.textDark, fontWeight: FontWeight.w600))
            else
              AppGlassCard(
                padding: EdgeInsets.zero,
                radius: AppRadius.lg,
                child: Column(
                  children: [
                    for (int i = 0; i < banks.length; i++) ...[
                      if (i > 0) const AppTileDivider(),
                      _BankRow(bankName: banks[i], accounts: accounts.forBank(banks[i])),
                    ],
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _BankRow extends StatelessWidget {
  final String bankName;
  final List<BankAccountView> accounts;
  const _BankRow({required this.bankName, required this.accounts});

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;

    String subtitle;
    Color subColor = c.textMuted;
    if (accounts.isEmpty) {
      subtitle = 'Add account number';
      subColor = c.amber;
    } else {
      final nums = accounts.map((a) => '••${a.account.last4}').join('  ');
      final known = accounts.where((a) => a.balance != null).toList();
      final total = known.fold<double>(0, (s, a) => s + a.balance!);
      subtitle = known.isEmpty ? '$nums · No balance yet' : '$nums · ₹${formatInr(total)}';
      if (accounts.any((a) => !a.account.isConfirmed)) subColor = c.amber;
    }

    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(AppRadius.md),
        onTap: () => _openSheet(context, BankDetailSheet(bankName: bankName)),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: c.surface2,
                  borderRadius: BorderRadius.circular(AppRadius.xs + 2),
                  border: Border.all(color: c.border),
                ),
                child: Icon(Icons.account_balance_outlined, color: c.textMuted, size: 18),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(bankName,
                        style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: c.textDark)),
                    const SizedBox(height: 2),
                    Text(subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: subColor)),
                  ],
                ),
              ),
              Icon(Icons.chevron_right_rounded, color: c.textMuted, size: 18),
            ],
          ),
        ),
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════
//  2. ONE BANK: ACCOUNTS + ADD FORM
// ═══════════════════════════════════════════════════════════════
class BankDetailSheet extends ConsumerStatefulWidget {
  final String bankName;
  const BankDetailSheet({super.key, required this.bankName});

  @override
  ConsumerState<BankDetailSheet> createState() => _BankDetailSheetState();
}

class _BankDetailSheetState extends ConsumerState<BankDetailSheet> {
  bool _showAddForm = false;

  Future<void> _afterChange() async {
    // Keep the Home card in step with Profile.
    await ref.read(balanceProvider.notifier).fetchBalance();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    final accounts = ref.watch(bankAccountsProvider).forBank(widget.bankName);
    final showForm = accounts.isEmpty || _showAddForm;

    return AppGlassSheet(
      child: _SheetScroll(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                AppCircleIcon(
                  icon: Icons.account_balance_rounded,
                  color: c.textDark,
                  size: 22,
                  padding: 10,
                  opacity: c.isDark ? 0.1 : 0.05,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(widget.bankName,
                      style: AppTextStyles.sectionHeading.copyWith(color: c.textDark)),
                ),
              ],
            ),
            const SizedBox(height: 20),

            for (final v in accounts) ...[
              _AccountCard(view: v, onChanged: _afterChange),
              const SizedBox(height: 12),
            ],

            if (showForm)
              _AddAccountForm(
                bankName: widget.bankName,
                isFirst: accounts.isEmpty,
                onCancel: accounts.isEmpty ? null : () => setState(() => _showAddForm = false),
                onSaved: () async {
                  setState(() => _showAddForm = false);
                  await _afterChange();
                },
              )
            else
              TextButton.icon(
                onPressed: () => setState(() => _showAddForm = true),
                icon: Icon(Icons.add_rounded, color: c.textDark, size: 18),
                label: Text("Add another account",
                    style: TextStyle(color: c.textDark, fontWeight: FontWeight.w700)),
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(AppRadius.md),
                    side: BorderSide(color: c.border),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

// ─── One account card ───
class _AccountCard extends ConsumerWidget {
  final BankAccountView view;
  final Future<void> Function() onChanged;
  const _AccountCard({required this.view, required this.onChanged});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.appColors;
    final a = view.account;
    final notifier = ref.read(bankAccountsProvider.notifier);
    final title = a.nickname ?? 'Account ••${a.last4}';

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: c.surface2,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(color: a.isConfirmed ? c.border : c.amber.withOpacity(0.6)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title,
                        style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: c.textDark)),
                    const SizedBox(height: 2),
                    Text(
                      [
                        if (a.nickname != null) 'A/c ••${a.last4}',
                        if (a.cardLast4 != null) 'Card ••${a.cardLast4}',
                      ].join('  ·  '),
                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: c.textMuted),
                    ),
                  ],
                ),
              ),
              PopupMenuButton<String>(
                icon: Icon(Icons.more_horiz_rounded, color: c.textMuted),
                color: c.surface,
                onSelected: (value) async {
                  if (value == 'edit') {
                    await _showEditDialog(context, ref, a);
                  } else if (value == 'remove') {
                    final ok = await _confirmRemove(context, a);
                    if (ok == true) {
                      await notifier.deleteAccount(a.id);
                      await onChanged();
                    }
                  }
                },
                itemBuilder: (_) => [
                  PopupMenuItem(value: 'edit', child: Text('Edit numbers', style: TextStyle(color: c.textDark))),
                  PopupMenuItem(value: 'remove', child: Text('Remove account', style: TextStyle(color: c.rose))),
                ],
              ),
            ],
          ),

          if (!a.isConfirmed) ...[
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
              decoration: BoxDecoration(
                color: c.amber.withOpacity(0.12),
                borderRadius: BorderRadius.circular(AppRadius.sm),
              ),
              child: Row(
                children: [
                  Icon(Icons.auto_awesome_rounded, color: c.amber, size: 16),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text("Detected from an SMS. Is ••${a.last4} your account?",
                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: c.textDark)),
                  ),
                  TextButton(
                    onPressed: () async {
                      await notifier.confirmAccount(a.id);
                      await onChanged();
                    },
                    child: Text("Confirm", style: TextStyle(color: c.amber, fontWeight: FontWeight.w800)),
                  ),
                ],
              ),
            ),
          ],

          const SizedBox(height: 14),
          if (view.balance != null) ...[
            Text('₹${formatInr(view.balance!)}',
                style: TextStyle(fontSize: 26, fontWeight: FontWeight.w800, color: c.textDark, letterSpacing: -0.5)),
            const SizedBox(height: 4),
            Text(
              '${view.balanceSource == 'manual' ? 'You set this' : 'From bank SMS'} on ${_shortDate(view.balanceAsOf!)}'
              '${view.balanceSource == 'manual' ? ', updated by later SMS' : ''}',
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w500, color: c.textMuted),
            ),
            const SizedBox(height: 10),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: () => _showBalanceDialog(context, ref, a, current: view.balance),
                icon: Icon(Icons.edit_outlined, size: 16, color: c.textDark),
                label: Text("Update balance", style: TextStyle(color: c.textDark, fontWeight: FontWeight.w700, fontSize: 13)),
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  backgroundColor: c.surface,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(AppRadius.sm),
                    side: BorderSide(color: c.border),
                  ),
                ),
              ),
            ),
          ] else ...[
            Text(
              "This bank hasn't sent a balance yet. Add your current balance and the app will keep it up to date from each SMS.",
              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w500, color: c.textMuted, height: 1.4),
            ),
            const SizedBox(height: 12),
            ElevatedButton.icon(
              onPressed: () => _showBalanceDialog(context, ref, a),
              icon: const Icon(Icons.add_rounded, size: 18),
              label: const Text("Add balance", style: TextStyle(fontWeight: FontWeight.w700)),
              style: ElevatedButton.styleFrom(
                backgroundColor: c.textDark,
                foregroundColor: c.bg,
                elevation: 0,
                padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 16),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.md)),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _showBalanceDialog(BuildContext context, WidgetRef ref, BankAccount a, {double? current}) async {
    final value = await showDialog<double>(
      context: context,
      builder: (_) => _BalanceDialog(
        title: current == null ? 'Add balance' : 'Update balance',
        subtitle: 'Current balance of ${a.bankName} ••${a.last4}',
        initial: current,
      ),
    );
    if (value != null) {
      await ref.read(bankAccountsProvider.notifier).setBalance(a.id, value);
      await onChanged();
    }
  }

  Future<void> _showEditDialog(BuildContext context, WidgetRef ref, BankAccount a) async {
    final result = await showDialog<_EditResult>(
      context: context,
      builder: (_) => _EditNumbersDialog(account: a),
    );
    if (result != null) {
      await ref.read(bankAccountsProvider.notifier).updateAccount(
            account: a,
            last4: result.last4,
            cardLast4: result.cardLast4,
            nickname: result.nickname,
          );
      await onChanged();
    }
  }

  Future<bool?> _confirmRemove(BuildContext context, BankAccount a) {
    final c = context.appColors;
    return showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: c.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.lg)),
        title: Text('Remove ••${a.last4}?', style: TextStyle(color: c.textDark, fontWeight: FontWeight.w800)),
        content: Text(
          'Past transactions stay in the app. New SMS for this account will be skipped until you add it again.',
          style: TextStyle(color: c.textMuted, height: 1.4),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text('Cancel', style: TextStyle(color: c.textMuted))),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: Text('Remove', style: TextStyle(color: c.rose, fontWeight: FontWeight.w800))),
        ],
      ),
    );
  }
}

// ─── Add account form ───
class _AddAccountForm extends ConsumerStatefulWidget {
  final String bankName;
  final bool isFirst;
  final VoidCallback? onCancel;
  final Future<void> Function() onSaved;
  const _AddAccountForm({required this.bankName, required this.isFirst, required this.onSaved, this.onCancel});

  @override
  ConsumerState<_AddAccountForm> createState() => _AddAccountFormState();
}

class _AddAccountFormState extends ConsumerState<_AddAccountForm> {
  final _last4 = TextEditingController();
  final _card = TextEditingController();
  final _nick = TextEditingController();
  final _balance = TextEditingController();
  String? _error;
  bool _saving = false;

  @override
  void dispose() {
    _last4.dispose();
    _card.dispose();
    _nick.dispose();
    _balance.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final last4 = _last4.text.trim();
    final card = _card.text.trim();
    if (!RegExp(r'^\d{4}$').hasMatch(last4)) {
      setState(() => _error = 'Enter exactly 4 digits for the account number');
      return;
    }
    if (card.isNotEmpty && !RegExp(r'^\d{4}$').hasMatch(card)) {
      setState(() => _error = 'Debit card number must be 4 digits');
      return;
    }
    double? balance;
    if (_balance.text.trim().isNotEmpty) {
      balance = double.tryParse(_balance.text.replaceAll(',', '').trim());
      if (balance == null) {
        setState(() => _error = 'Balance must be a number');
        return;
      }
    }

    setState(() {
      _saving = true;
      _error = null;
    });
    final err = await ref.read(bankAccountsProvider.notifier).addAccount(
          bankName: widget.bankName,
          last4: last4,
          cardLast4: card,
          nickname: _nick.text,
          initialBalance: balance,
        );
    if (!mounted) return;
    if (err != null) {
      setState(() {
        _saving = false;
        _error = err;
      });
      return;
    }
    await widget.onSaved();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: c.surface2,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(color: c.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(widget.isFirst ? 'Add your account' : 'Add another account',
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: c.textDark)),
          const SizedBox(height: 4),
          Text(
            "Only SMS that mention these digits (like A/c XX1234) are tracked for this bank.",
            style: TextStyle(fontSize: 12, fontWeight: FontWeight.w500, color: c.textMuted, height: 1.4),
          ),
          const SizedBox(height: 14),
          _Field(controller: _last4, label: 'Account number, last 4 digits', hint: '1234', digits4: true, autofocus: widget.isFirst),
          const SizedBox(height: 10),
          _Field(controller: _card, label: 'Debit card, last 4 digits (optional)', hint: 'For card-swipe SMS', digits4: true),
          const SizedBox(height: 10),
          _Field(controller: _nick, label: 'Nickname (optional)', hint: 'e.g. Salary account'),
          const SizedBox(height: 10),
          _Field(controller: _balance, label: 'Current balance (optional)', hint: '₹ 0.00', money: true),
          if (_error != null) ...[
            const SizedBox(height: 10),
            Text(_error!, style: TextStyle(color: c.rose, fontSize: 12, fontWeight: FontWeight.w700)),
          ],
          const SizedBox(height: 16),
          Row(
            children: [
              if (widget.onCancel != null) ...[
                Expanded(
                  child: TextButton(
                    onPressed: _saving ? null : widget.onCancel,
                    child: Text('Cancel', style: TextStyle(color: c.textMuted, fontWeight: FontWeight.w700)),
                  ),
                ),
                const SizedBox(width: 12),
              ],
              Expanded(
                child: AppGradientButton(label: 'Save account', isLoading: _saving, onPressed: _save),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _Field extends StatelessWidget {
  final TextEditingController controller;
  final String label;
  final String hint;
  final bool digits4;
  final bool money;
  final bool autofocus;
  const _Field({
    required this.controller,
    required this.label,
    required this.hint,
    this.digits4 = false,
    this.money = false,
    this.autofocus = false,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: c.textMuted)),
        const SizedBox(height: 6),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14),
          decoration: BoxDecoration(
            color: c.surface,
            borderRadius: BorderRadius.circular(AppRadius.md),
            border: Border.all(color: c.border),
          ),
          child: TextField(
            controller: controller,
            autofocus: autofocus,
            keyboardType: digits4
                ? TextInputType.number
                : (money ? const TextInputType.numberWithOptions(decimal: true) : TextInputType.text),
            inputFormatters: digits4
                ? [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(4)]
                : (money ? [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))] : null),
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w700,
              color: c.textDark,
              letterSpacing: digits4 ? 3 : 0,
            ),
            decoration: InputDecoration(
              border: InputBorder.none,
              hintText: hint,
              hintStyle: TextStyle(color: c.textMuted.withOpacity(0.5), letterSpacing: 0, fontWeight: FontWeight.w500),
            ),
          ),
        ),
      ],
    );
  }
}

// ─── Balance dialog ───
class _BalanceDialog extends StatefulWidget {
  final String title;
  final String subtitle;
  final double? initial;
  const _BalanceDialog({required this.title, required this.subtitle, this.initial});

  @override
  State<_BalanceDialog> createState() => _BalanceDialogState();
}

class _BalanceDialogState extends State<_BalanceDialog> {
  late final TextEditingController _ctrl =
      TextEditingController(text: widget.initial?.toStringAsFixed(2) ?? '');
  String? _error;

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _submit() {
    final v = double.tryParse(_ctrl.text.replaceAll(',', '').trim());
    if (v == null) {
      setState(() => _error = 'Enter a valid amount');
      return;
    }
    Navigator.pop(context, v);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      child: AppGlassCard(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(widget.title,
                style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: c.textDark, letterSpacing: -0.5)),
            const SizedBox(height: 6),
            Text(widget.subtitle, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w500, color: c.textMuted)),
            const SizedBox(height: 20),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
              decoration: BoxDecoration(
                color: c.surface2,
                borderRadius: BorderRadius.circular(AppRadius.md),
                border: Border.all(color: _error != null ? c.rose : c.border),
              ),
              child: Row(
                children: [
                  Text('₹', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: c.textMuted)),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: _ctrl,
                      autofocus: true,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))],
                      onSubmitted: (_) => _submit(),
                      style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: c.textDark),
                      decoration: InputDecoration(
                        border: InputBorder.none,
                        hintText: '0.00',
                        hintStyle: TextStyle(color: c.textMuted.withOpacity(0.4)),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            if (_error != null) ...[
              const SizedBox(height: 8),
              Text(_error!, style: TextStyle(color: c.rose, fontSize: 12, fontWeight: FontWeight.w600)),
            ],
            const SizedBox(height: 8),
            Text(
              'A newer balance from a bank SMS will replace this automatically.',
              style: TextStyle(fontSize: 11, fontWeight: FontWeight.w500, color: c.textMuted),
            ),
            const SizedBox(height: 20),
            Row(
              children: [
                Expanded(
                  child: TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: Text("Cancel", style: TextStyle(color: c.textMuted, fontWeight: FontWeight.w700)),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(child: AppGradientButton(label: 'Save', onPressed: _submit)),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

// ─── Edit numbers dialog ───
class _EditResult {
  final String last4;
  final String? cardLast4;
  final String? nickname;
  const _EditResult(this.last4, this.cardLast4, this.nickname);
}

class _EditNumbersDialog extends StatefulWidget {
  final BankAccount account;
  const _EditNumbersDialog({required this.account});

  @override
  State<_EditNumbersDialog> createState() => _EditNumbersDialogState();
}

class _EditNumbersDialogState extends State<_EditNumbersDialog> {
  late final _last4 = TextEditingController(text: widget.account.last4);
  late final _card = TextEditingController(text: widget.account.cardLast4 ?? '');
  late final _nick = TextEditingController(text: widget.account.nickname ?? '');
  String? _error;

  @override
  void dispose() {
    _last4.dispose();
    _card.dispose();
    _nick.dispose();
    super.dispose();
  }

  void _submit() {
    final last4 = _last4.text.trim();
    final card = _card.text.trim();
    if (!RegExp(r'^\d{4}$').hasMatch(last4)) {
      setState(() => _error = 'Account number must be 4 digits');
      return;
    }
    if (card.isNotEmpty && !RegExp(r'^\d{4}$').hasMatch(card)) {
      setState(() => _error = 'Debit card number must be 4 digits');
      return;
    }
    Navigator.pop(context, _EditResult(last4, card.isEmpty ? null : card, _nick.text));
  }

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      child: AppGlassCard(
        padding: const EdgeInsets.all(24),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('Edit account',
                  style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: c.textDark, letterSpacing: -0.5)),
              const SizedBox(height: 16),
              _Field(controller: _last4, label: 'Account number, last 4 digits', hint: '1234', digits4: true),
              const SizedBox(height: 10),
              _Field(controller: _card, label: 'Debit card, last 4 digits (optional)', hint: '5678', digits4: true),
              const SizedBox(height: 10),
              _Field(controller: _nick, label: 'Nickname (optional)', hint: 'e.g. Salary account'),
              if (_error != null) ...[
                const SizedBox(height: 8),
                Text(_error!, style: TextStyle(color: c.rose, fontSize: 12, fontWeight: FontWeight.w600)),
              ],
              const SizedBox(height: 20),
              Row(
                children: [
                  Expanded(
                    child: TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: Text("Cancel", style: TextStyle(color: c.textMuted, fontWeight: FontWeight.w700)),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(child: AppGradientButton(label: 'Save', onPressed: _submit)),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
