// Profile > Data & Support > SMS Activity
//
// Shows what the app did with each bank SMS (popup shown, skipped and why,
// saved) and what is actually stored in the local database, so a missing
// transaction can be traced without a computer.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/utils/inr_format.dart';
import '../../App/app_theme.dart';
import '../../App/app_widgets.dart';
import '../../database/providers/database_provider.dart';
import '../../sms/services/sms_debug_log.dart';
import '../../sms/services/sms_service.dart';

class SmsActivitySheet extends ConsumerStatefulWidget {
  const SmsActivitySheet({super.key});

  @override
  ConsumerState<SmsActivitySheet> createState() => _SmsActivitySheetState();
}

class _DbSummary {
  final bool isOpen;
  final int total;
  final int fromSms;
  final int uncategorized;
  final List<Map<String, dynamic>> latestSms;
  const _DbSummary(this.isOpen, this.total, this.fromSms, this.uncategorized, this.latestSms);
}

class _SmsActivitySheetState extends ConsumerState<SmsActivitySheet> {
  List<SmsLogEntry> _log = const [];
  _DbSummary? _db;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    // Save anything Android is still holding before counting.
    await ref.read(smsListenerServiceProvider).drainQueues();

    final db = ref.read(databaseProvider.notifier).databaseService;
    _DbSummary summary;
    if (!db.isOpen) {
      summary = const _DbSummary(false, 0, 0, 0, []);
    } else {
      final rows = await db.fetchAllTransactions(); // newest first
      final sms = rows.where((r) => r['raw_sms'] != null).toList();
      summary = _DbSummary(
        true,
        rows.length,
        sms.length,
        rows.where((r) => r['category'] == null).length,
        sms.take(5).toList(),
      );
    }
    final log = await SmsDebugLog.readAll();
    if (!mounted) return;
    setState(() {
      _db = summary;
      _log = log;
      _loading = false;
    });
  }

  Future<void> _clear() async {
    await SmsDebugLog.clear();
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    final mq = MediaQuery.of(context);

    return AppGlassSheet(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: mq.size.height * 0.82),
        child: SingleChildScrollView(
          physics: const BouncingScrollPhysics(),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text("SMS Activity",
                        style: AppTextStyles.sectionHeading.copyWith(color: c.textDark)),
                  ),
                  IconButton(
                    tooltip: 'Refresh',
                    icon: Icon(Icons.refresh_rounded, color: c.textMuted),
                    onPressed: _loading ? null : _load,
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                "What happened to each bank SMS, and what is saved on this phone.",
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w500, color: c.textMuted, height: 1.4),
              ),
              const SizedBox(height: 18),
              if (_loading && _db == null)
                const Center(child: Padding(padding: EdgeInsets.all(24), child: CircularProgressIndicator()))
              else ...[
                _dbCard(c),
                const SizedBox(height: 22),
                Row(
                  children: [
                    Expanded(
                      child: Text("Recent events",
                          style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: c.textDark)),
                    ),
                    if (_log.isNotEmpty)
                      TextButton(onPressed: _clear, child: Text("Clear", style: TextStyle(color: c.textMuted))),
                  ],
                ),
                const SizedBox(height: 8),
                if (_log.isEmpty)
                  Text("Nothing yet. Events appear here when a bank SMS arrives.",
                      style: TextStyle(fontSize: 13, color: c.textMuted))
                else
                  AppGlassCard(
                    padding: EdgeInsets.zero,
                    radius: AppRadius.lg,
                    child: Column(
                      children: [
                        for (int i = 0; i < _log.length; i++) ...[
                          if (i > 0) const AppTileDivider(),
                          _logRow(c, _log[i]),
                        ],
                      ],
                    ),
                  ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _dbCard(AppColorScheme c) {
    final db = _db!;
    if (!db.isOpen) {
      return Text("The database is locked. Log in to see saved transactions.",
          style: TextStyle(fontSize: 13, color: c.amber, fontWeight: FontWeight.w600));
    }
    Widget stat(String label, int n) => Expanded(
          child: Column(
            children: [
              Text('$n', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: c.textDark)),
              const SizedBox(height: 2),
              Text(label, style: TextStyle(fontSize: 11, color: c.textMuted, fontWeight: FontWeight.w600)),
            ],
          ),
        );

    return AppGlassCard(
      radius: AppRadius.lg,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            stat('Saved', db.total),
            stat('From SMS', db.fromSms),
            stat('No category', db.uncategorized),
          ]),
          if (db.latestSms.isNotEmpty) ...[
            const SizedBox(height: 14),
            Text("Latest from SMS",
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: c.textMuted)),
            const SizedBox(height: 6),
            for (final r in db.latestSms)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        '${_fmt(DateTime.tryParse(r['date'] as String? ?? ''))} · ${r['category'] ?? 'no category'}',
                        style: TextStyle(fontSize: 13, color: c.textDark),
                      ),
                    ),
                    Text(
                      '${r['type'] == 'credit' ? '+' : '−'}₹${formatInr((r['amount'] as num).toDouble())}',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: r['type'] == 'credit' ? c.emerald : c.rose,
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ],
      ),
    );
  }

  Widget _logRow(AppColorScheme c, SmsLogEntry e) {
    final saved = e.message.startsWith('Saved');
    final skipped = e.message.startsWith('Not saved') || e.message.startsWith('Skipped');
    final color = saved ? c.emerald : (skipped ? c.rose : c.textMuted);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 5),
            child: Container(width: 7, height: 7, decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(e.message, style: TextStyle(fontSize: 13, color: c.textDark, height: 1.35)),
                const SizedBox(height: 2),
                Text('${_fmt(e.time)} · ${e.source}',
                    style: TextStyle(fontSize: 11, color: c.textMuted)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  String _fmt(DateTime? d) {
    if (d == null) return '?';
    const m = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    final h = d.hour % 12 == 0 ? 12 : d.hour % 12;
    return '${d.day} ${m[d.month - 1]}, $h:${d.minute.toString().padLeft(2, '0')} ${d.hour < 12 ? 'AM' : 'PM'}';
  }
}
