import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/command_utils.dart';
import '../../domain/models/update_info.dart';

class UpdateBanner extends StatelessWidget {
  final UpdateInfo release;
  final VoidCallback onView;
  final VoidCallback onDismiss;

  const UpdateBanner({
    super.key,
    required this.release,
    required this.onView,
    required this.onDismiss,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: AppColors.teal.withValues(alpha: 0.16),
        border: Border(
          bottom: BorderSide(color: AppColors.teal.withValues(alpha: 0.5)),
        ),
      ),
      child: Row(
        children: [
          const Icon(
            Icons.system_update_rounded,
            color: AppColors.cyan,
            size: 18,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'Update available ${release.version}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontWeight: FontWeight.w700,
                fontSize: 12.5,
              ),
            ),
          ),
          TextButton(
            onPressed: onView,
            style: TextButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              minimumSize: Size.zero,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            child: const Text('View'),
          ),
          IconButton(
            onPressed: onDismiss,
            icon: const Icon(Icons.close_rounded, size: 18),
            visualDensity: VisualDensity.compact,
            tooltip: 'Dismiss',
          ),
        ],
      ),
    );
  }
}

Future<void> showUpdateDialog(
  BuildContext context, {
  required String currentVersion,
  required UpdateInfo release,
}) {
  final asset = release.recommendedAsset;
  return showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Row(
        children: [
          const Icon(Icons.system_update_rounded, color: AppColors.cyan),
          const SizedBox(width: 8),
          Expanded(child: Text('Update available ${release.version}')),
        ],
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Current: v$currentVersion  →  Latest: ${release.version}',
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
            if (asset != null) ...[
              const SizedBox(height: 6),
              Text(
                'Package: ${asset.name} (${formatBytes(asset.sizeBytes)})',
                style: Theme.of(ctx).textTheme.bodySmall,
              ),
            ],
            const SizedBox(height: 12),
            const Text(
              'Release Notes',
              style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
            ),
            const SizedBox(height: 6),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: Theme.of(ctx).colorScheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                release.releaseNotes.trim().isEmpty
                    ? 'No release notes provided.'
                    : release.releaseNotes.trim(),
                style: const TextStyle(fontSize: 12, height: 1.4),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(),
          child: const Text('Later'),
        ),
        FilledButton.icon(
          onPressed: () async {
            final uri = Uri.tryParse(release.downloadUrl);
            if (uri != null) {
              await launchUrl(uri, mode: LaunchMode.externalApplication);
            }
            if (ctx.mounted) Navigator.of(ctx).pop();
          },
          icon: const Icon(Icons.download_rounded),
          label: Text(asset != null ? 'Download' : 'Open Release'),
        ),
      ],
    ),
  );
}
