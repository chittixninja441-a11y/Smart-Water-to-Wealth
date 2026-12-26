import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/providers.dart';
import '../../core/config/app_config.dart';
import '../../core/theme/app_theme.dart';
import '../../domain/models/device_snapshot.dart';
import '../../shared/widgets/section_card.dart';
import '../../shared/widgets/status_pill.dart';

class AboutScreen extends ConsumerWidget {
  const AboutScreen({super.key});

  Future<void> _editTeamDialog(
    BuildContext context,
    WidgetRef ref,
    List<String> current,
  ) async {
    final ctrl = TextEditingController(text: current.join('\n'));
    List<String>? saved;
    try {
      saved = await showDialog<List<String>>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Edit Project Team'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Enter one team member name per line (stored locally on this device).',
                  style: TextStyle(fontSize: 12),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: ctrl,
                  maxLines: 8,
                  decoration: const InputDecoration(
                    hintText: 'Ankit Patel\nMD. Kaif',
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () =>
                  Navigator.of(ctx).pop(AppConfig.defaultTeamMembers),
              child: const Text('Reset Defaults'),
            ),
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(null),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () {
                final lines = ctrl.text
                    .split('\n')
                    .map((e) => e.trim())
                    .where((e) => e.isNotEmpty)
                    .toList();
                Navigator.of(ctx).pop(lines.isEmpty ? null : lines);
              },
              child: const Text('Save'),
            ),
          ],
        ),
      );
    } finally {
      ctrl.dispose();
    }
    if (saved != null) {
      await ref.read(appPreferencesProvider.notifier).setTeamMembers(saved);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final teamMembers = ref.watch(
      appPreferencesProvider.select((p) => p.teamMembers),
    );
    final appVersion =
        ref.watch(appVersionProvider).value ?? AppConfig.appVersionFallback;
    final snap =
        ref.watch(deviceSnapshotProvider).value ?? const DeviceSnapshot();
    final fwVersion = snap.meta?.fwVersion.isNotEmpty == true
        ? 'v${snap.meta!.fwVersion}'
        : (snap.heartbeat?.fw.isNotEmpty == true
              ? 'v${snap.heartbeat!.fw}'
              : 'Not connected');
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return ListView(
      padding: const EdgeInsets.all(AppSpacing.md),
      children: [
        // Exhibition hero banner
        Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: isDark
                  ? const [Color(0xFF0A2E20), Color(0xFF0C343A)]
                  : const [Color(0xFFDCFCE7), Color(0xFFCCFBF1)],
            ),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: AppColors.running.withValues(alpha: 0.45)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 72,
                    height: 72,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: AppColors.gold.withValues(alpha: 0.8),
                        width: 2,
                      ),
                    ),
                    child: ClipOval(
                      child: Image.asset(
                        AppConfig.emblemAssetPath,
                        fit: BoxFit.cover,
                        errorBuilder: (_, _, _) => Image.asset(
                          AppConfig.logoAssetPath,
                          fit: BoxFit.contain,
                          errorBuilder: (_, _, _) => const Icon(
                            Icons.eco_rounded,
                            color: AppColors.tealDark,
                            size: 32,
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const StatusPill(
                          label: 'SCIENCE EXHIBITION MODEL',
                          color: AppColors.gold,
                          compact: true,
                        ),
                        const SizedBox(height: 6),
                        Text(
                          AppConfig.appName,
                          style: Theme.of(context).textTheme.headlineSmall
                              ?.copyWith(fontWeight: FontWeight.w900),
                        ),
                        Text(
                          'Developed by ${AppConfig.developerName}',
                          style: const TextStyle(
                            color: AppColors.cyan,
                            fontWeight: FontWeight.w700,
                            fontSize: 13,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  StatusPill(label: 'App v$appVersion', color: AppColors.cyan),
                  StatusPill(
                    label: 'Firmware: $fwVersion',
                    color: AppColors.teal,
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),

        // Institution & Developer info
        LayoutBuilder(
          builder: (context, constraints) {
            final cols = constraints.maxWidth >= 680 ? 2 : 1;
            final w = (constraints.maxWidth - (cols - 1) * 12) / cols;
            final items = [
              (
                'Institution',
                AppConfig.collegeName,
                Icons.account_balance_rounded,
              ),
              ('Department', AppConfig.departmentName, Icons.science_rounded),
              ('Course', AppConfig.courseSemester, Icons.menu_book_rounded),
              ('Developed By', AppConfig.developerName, Icons.code_rounded),
            ];
            return Wrap(
              spacing: 12,
              runSpacing: 12,
              children: items
                  .map(
                    (it) => SizedBox(
                      width: w,
                      child: SectionCard(
                        padding: const EdgeInsets.all(14),
                        child: Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.all(9),
                              decoration: BoxDecoration(
                                color: AppColors.teal.withValues(alpha: 0.14),
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Icon(
                                it.$3,
                                color: AppColors.cyan,
                                size: 20,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    it.$1.toUpperCase(),
                                    style: const TextStyle(
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.w800,
                                      color: AppColors.teal,
                                    ),
                                  ),
                                  Text(
                                    it.$2,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w700,
                                      fontSize: 13.5,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  )
                  .toList(),
            );
          },
        ),
        const SizedBox(height: 16),

        // Team & Exhibition Model Showcase
        SectionCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SectionHeader(
                title: 'Exhibition Model & Team Showcase',
                subtitle: 'Five-stage waste valorization hardware prototype — tap photo to enlarge',
                icon: Icons.photo_camera_outlined,
                accent: AppColors.cyan,
              ),
              const SizedBox(height: 12),
              InkWell(
                borderRadius: BorderRadius.circular(14),
                onTap: () => showDialog<void>(
                  context: context,
                  builder: (ctx) => Dialog(
                    insetPadding: const EdgeInsets.all(16),
                    child: Stack(
                      alignment: Alignment.topRight,
                      children: [
                        InteractiveViewer(
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(14),
                            child: Image.asset(
                              AppConfig.teamGroupPhotoPath,
                              fit: BoxFit.contain,
                            ),
                          ),
                        ),
                        IconButton.filledTonal(
                          onPressed: () => Navigator.of(ctx).pop(),
                          icon: const Icon(Icons.close_rounded),
                        ),
                      ],
                    ),
                  ),
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(14),
                  child: AspectRatio(
                    aspectRatio: 16 / 9,
                    child: Image.asset(
                      AppConfig.teamGroupPhotoPath,
                      fit: BoxFit.cover,
                      errorBuilder: (_, _, _) => Container(
                        color: Theme.of(context)
                            .colorScheme
                            .surfaceContainerHighest
                            .withValues(alpha: 0.5),
                        child: const Center(
                          child: Text('Group photograph unavailable'),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  SizedBox(
                    width: 24,
                    height: 24,
                    child: Image.asset(
                      AppConfig.logoAssetPath,
                      fit: BoxFit.contain,
                      errorBuilder: (_, _, _) => const Icon(
                        Icons.school_rounded,
                        size: 18,
                      ),
                    ),
                  ),
                  Text(
                    'LCIT College of Commerce & Science • Dept. of Chemistry',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),

        // Editable Team Members
        SectionCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SectionHeader(
                title: 'Project Team (${teamMembers.length})',
                subtitle: 'Editable and persisted locally',
                icon: Icons.groups_rounded,
                accent: AppColors.teal,
                trailing: OutlinedButton.icon(
                  onPressed: () => _editTeamDialog(context, ref, teamMembers),
                  icon: const Icon(Icons.edit_outlined, size: 16),
                  label: const Text('Edit'),
                ),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: teamMembers.map((name) {
                  final highlighted = name == AppConfig.highlightedMember;
                  return Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: highlighted
                          ? AppColors.teal.withValues(alpha: 0.18)
                          : Theme.of(context)
                                .colorScheme
                                .surfaceContainerHighest
                                .withValues(alpha: 0.6),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: highlighted
                            ? AppColors.teal
                            : Theme.of(context).dividerColor,
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          highlighted
                              ? Icons.workspace_premium_rounded
                              : Icons.person_outline_rounded,
                          size: 16,
                          color: highlighted ? AppColors.cyan : null,
                        ),
                        const SizedBox(width: 6),
                        Text(
                          name,
                          style: TextStyle(
                            fontWeight: highlighted
                                ? FontWeight.w800
                                : FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  );
                }).toList(),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
