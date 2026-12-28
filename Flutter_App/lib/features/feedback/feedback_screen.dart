import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../app/providers.dart';
import '../../core/config/app_config.dart';
import '../../core/constants/protocol_constants.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/command_utils.dart';
import '../../core/utils/result.dart';
import '../../domain/models/feedback_entry.dart';
import '../../shared/widgets/section_card.dart';
import '../../shared/widgets/status_pill.dart';

class FeedbackScreen extends ConsumerStatefulWidget {
  const FeedbackScreen({super.key});

  @override
  ConsumerState<FeedbackScreen> createState() => _FeedbackScreenState();
}

class _FeedbackScreenState extends ConsumerState<FeedbackScreen> {
  static const List<(String value, String label)> _roleFilters = [
    ('ALL', 'All'),
    ('JUDGE', 'Judge'),
    ('FACULTY', 'Faculty'),
    ('STUDENT', 'Student'),
    ('VISITOR', 'Visitor'),
  ];

  String _roleFilter = 'ALL';
  String _qrUrl = AppConfig.defaultFeedbackUrl;
  String? _deletingId;

  Future<void> _copyText(String text, String okMsg) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(content: Text(okMsg)),
    );
  }

  Future<void> _openForm() async {
    final uri = Uri.tryParse(_qrUrl.trim());
    if (uri == null || !uri.hasScheme) return;
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  void _showFullScreenQr() {
    showDialog<void>(
      context: context,
      builder: (ctx) => Dialog(
        insetPadding: const EdgeInsets.all(20),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                'Scan for Exhibition Feedback',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 4),
              Text(
                'Smart Waste-to-Wealth • LCIT',
                style: Theme.of(ctx).textTheme.bodySmall,
              ),
              const SizedBox(height: 16),
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: QrImageView(
                  data: _qrUrl,
                  version: QrVersions.auto,
                  size: 230,
                  backgroundColor: Colors.white,
                ),
              ),
              const SizedBox(height: 12),
              Text(
                _qrUrl,
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 11.5),
              ),
              const SizedBox(height: 14),
              FilledButton(
                onPressed: () => Navigator.of(ctx).pop(),
                child: const Text('Close'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _editQrUrl() async {
    final ctrl = TextEditingController(text: _qrUrl);
    final updated = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Feedback Form URL'),
        content: TextField(
          controller: ctrl,
          decoration: const InputDecoration(
            labelText: 'HTTPS URL encoded in QR',
            hintText: AppConfig.defaultFeedbackUrl,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(AppConfig.defaultFeedbackUrl),
            child: const Text('Reset Default'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(ctrl.text.trim()),
            child: const Text('Apply'),
          ),
        ],
      ),
    );
    ctrl.dispose();
    if (updated != null && updated.isNotEmpty) {
      setState(() => _qrUrl = updated);
    }
  }

  Future<void> _confirmDelete(FeedbackEntry entry) async {
    final repo = ref.read(feedbackRepositoryProvider);
    if (repo == null) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete Feedback?'),
        content: Text(
          'Remove feedback from "${entry.name}" (${entry.roleLabel})? This cannot be undone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.emergency),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    setState(() => _deletingId = entry.id);
    final res = await repo.deleteEntry(entry.id);
    if (!mounted) return;
    setState(() => _deletingId = null);
    final messenger = ScaffoldMessenger.maybeOf(context);
    switch (res) {
      case Ok():
        ref.invalidate(feedbackListProvider);
        messenger?.showSnackBar(
          const SnackBar(content: Text('Feedback entry removed.')),
        );
      case Err(:final failure):
        messenger?.showSnackBar(
          SnackBar(
            content: Text(failure.message),
            backgroundColor: AppColors.emergency,
          ),
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final auth = ref.watch(authControllerProvider);
    final isAdmin = auth.effectiveRole == UserRole.admin;
    final isCloudSignedIn = auth.session != null;
    final fbAsync = ref.watch(feedbackListProvider);
    final entries = fbAsync.value ?? const <FeedbackEntry>[];
    final summary = FeedbackSummary.fromEntries(entries);
    final filtered = _roleFilter == 'ALL'
        ? entries
        : entries.where((e) => e.role == _roleFilter).toList();

    return ListView(
      padding: const EdgeInsets.all(AppSpacing.md),
      children: [
        // 1. QR Code Card (works offline!)
        SectionCard(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SectionHeader(
                title: 'Exhibition Feedback QR',
                subtitle: 'Visitors scan to submit name, role, rating & comment',
                icon: Icons.qr_code_2_rounded,
                accent: AppColors.teal,
                trailing: IconButton(
                  tooltip: 'Refresh responses',
                  onPressed: isCloudSignedIn
                      ? () => ref.invalidate(feedbackListProvider)
                      : null,
                  icon: const Icon(Icons.refresh_rounded, size: 20),
                ),
              ),
              const SizedBox(height: 12),
              LayoutBuilder(
                builder: (context, constraints) {
                  final wide = constraints.maxWidth >= 520;
                  final qrBox = Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: QrImageView(
                      data: _qrUrl,
                      version: QrVersions.auto,
                      size: 132,
                      backgroundColor: Colors.white,
                    ),
                  );
                  final info = Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _qrUrl,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          FilledButton.icon(
                            key: const Key('feedback_fullscreen_qr_btn'),
                            onPressed: _showFullScreenQr,
                            icon: const Icon(Icons.fullscreen_rounded, size: 18),
                            label: const Text('Show QR'),
                          ),
                          OutlinedButton.icon(
                            onPressed: () => _copyText(
                              _qrUrl,
                              'Feedback link copied.',
                            ),
                            icon: const Icon(Icons.copy_rounded, size: 16),
                            label: const Text('Copy Link'),
                          ),
                          OutlinedButton.icon(
                            onPressed: _openForm,
                            icon: const Icon(Icons.open_in_new_rounded, size: 16),
                            label: const Text('Open Form'),
                          ),
                          TextButton.icon(
                            onPressed: _editQrUrl,
                            icon: const Icon(Icons.edit_rounded, size: 16),
                            label: const Text('Edit URL'),
                          ),
                        ],
                      ),
                    ],
                  );
                  if (wide) {
                    return Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        qrBox,
                        const SizedBox(width: 16),
                        Expanded(child: info),
                      ],
                    );
                  }
                  return Column(
                    children: [
                      Center(child: qrBox),
                      const SizedBox(height: 12),
                      info,
                    ],
                  );
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // 2. Summary KPIs
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            _MiniKpi(
              label: 'Total',
              value: '${summary.total}',
              color: AppColors.cyan,
            ),
            _MiniKpi(
              label: 'Avg Rating',
              value: summary.total == 0
                  ? '--'
                  : '★ ${summary.averageRating.toStringAsFixed(1)}',
              color: AppColors.gold,
            ),
            _MiniKpi(
              label: 'Judges',
              value: '${summary.judges}',
              color: AppColors.running,
            ),
            _MiniKpi(
              label: 'Others',
              value: '${summary.faculty + summary.students + summary.visitors}',
              color: AppColors.teal,
            ),
          ],
        ),
        const SizedBox(height: 12),

        // 3. Responses Card
        SectionCard(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SectionHeader(
                title: 'Visitor Responses (${filtered.length})',
                subtitle: isCloudSignedIn
                    ? 'Live from Firebase RTDB /feedback'
                    : 'Sign in with Cloud account to view submissions',
                icon: Icons.forum_outlined,
                accent: AppColors.cyan,
                trailing: entries.isEmpty
                    ? null
                    : OutlinedButton.icon(
                        key: const Key('feedback_export_csv_btn'),
                        onPressed: () => _copyText(
                          FeedbackEntry.toCsv(filtered),
                          'Copied ${filtered.length} feedback rows as CSV.',
                        ),
                        icon: const Icon(Icons.download_rounded, size: 16),
                        label: const Text('Copy CSV'),
                      ),
              ),
              const SizedBox(height: 10),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: _roleFilters.map((f) {
                    return Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: ChoiceChip(
                        label: Text(f.$2),
                        selected: _roleFilter == f.$1,
                        onSelected: (_) => setState(() => _roleFilter = f.$1),
                        visualDensity: VisualDensity.compact,
                      ),
                    );
                  }).toList(),
                ),
              ),
              const SizedBox(height: 10),
              if (!isCloudSignedIn)
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: AppColors.warning.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: AppColors.warning.withValues(alpha: 0.35),
                    ),
                  ),
                  child: const Text(
                    'Cloud sign-in is required to read visitor names & comments. The QR code above still works offline.',
                    style: TextStyle(fontSize: 12.5),
                  ),
                )
              else if (fbAsync.isLoading)
                const Padding(
                  padding: EdgeInsets.all(20),
                  child: Center(child: CircularProgressIndicator()),
                )
              else if (fbAsync.hasError)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Text(
                    'Could not load feedback: ${fbAsync.error}',
                    style: const TextStyle(color: AppColors.emergency, fontSize: 12.5),
                  ),
                )
              else if (filtered.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 16),
                  child: Center(
                    child: Text(
                      'No feedback submissions yet.',
                      style: TextStyle(fontSize: 13),
                    ),
                  ),
                )
              else
                ...filtered.map(
                  (e) => _FeedbackTile(
                    entry: e,
                    canDelete: isAdmin,
                    deleting: _deletingId == e.id,
                    onDelete: () => _confirmDelete(e),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _MiniKpi extends StatelessWidget {
  final String label;
  final String value;
  final Color color;
  const _MiniKpi({
    required this.label,
    required this.value,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: const BoxConstraints(minWidth: 76),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            label,
            style: TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w600,
              color: color,
            ),
          ),
          Text(
            value,
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w900),
          ),
        ],
      ),
    );
  }
}

class _FeedbackTile extends StatelessWidget {
  final FeedbackEntry entry;
  final bool canDelete;
  final bool deleting;
  final VoidCallback onDelete;

  const _FeedbackTile({
    required this.entry,
    required this.canDelete,
    required this.deleting,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final roleColor = switch (entry.role) {
      'JUDGE' => AppColors.gold,
      'FACULTY' => AppColors.cyan,
      'STUDENT' => AppColors.running,
      _ => AppColors.teal,
    };
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Theme.of(context)
            .colorScheme
            .surfaceContainerHighest
            .withValues(alpha: 0.35),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Theme.of(context).dividerColor),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      entry.name.isEmpty ? 'Anonymous' : entry.name,
                      style: const TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    StatusPill(
                      label: entry.roleLabel,
                      color: roleColor,
                      compact: true,
                    ),
                  ],
                ),
              ),
              Text(
                '${'★' * entry.rating}${'☆' * (5 - entry.rating)}',
                style: const TextStyle(
                  color: AppColors.gold,
                  fontSize: 13,
                  fontWeight: FontWeight.w800,
                ),
              ),
              if (canDelete)
                IconButton(
                  tooltip: 'Delete entry',
                  onPressed: deleting ? null : onDelete,
                  iconSize: 18,
                  visualDensity: VisualDensity.compact,
                  icon: deleting
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(
                          Icons.delete_outline_rounded,
                          color: AppColors.emergency,
                        ),
                ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            entry.message,
            style: const TextStyle(fontSize: 12.5, height: 1.35),
          ),
          if (entry.createdAtMs > 0) ...[
            const SizedBox(height: 4),
            Text(
              formatEpochMs(entry.createdAtMs),
              style: Theme.of(context).textTheme.bodySmall?.copyWith(fontSize: 10.5),
            ),
          ],
        ],
      ),
    );
  }
}
