import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/providers.dart';
import '../../core/config/app_config.dart';
import '../../core/constants/protocol_constants.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/command_utils.dart';
import '../../core/utils/oled_image_converter.dart';
import '../../domain/models/device_snapshot.dart';
import '../../domain/models/display_state.dart';
import '../../shared/widgets/command_helper.dart';
import '../../shared/widgets/connectivity_banner.dart';
import '../../shared/widgets/section_card.dart';
import '../../shared/widgets/status_pill.dart';

/// Optional test hook allowing widget tests to supply an in-memory decoded
/// image without launching a native file dialog.
final oledImagePickerOverrideProvider =
    Provider<Future<DecodedOledSource?> Function()?>((_) => null);

class OledScreen extends ConsumerStatefulWidget {
  const OledScreen({super.key});

  @override
  ConsumerState<OledScreen> createState() => _OledScreenState();
}

class _OledScreenState extends ConsumerState<OledScreen> {
  DisplayMode _selectedMode = DisplayMode.auto;
  final _textCtrl = TextEditingController();
  double _durationS = 30;
  int _teamPreviewPage = 0;
  bool _initialized = false;
  DecodedOledSource? _decodedSource;
  OledBitmap? _customBitmap;
  double _threshold = 128;
  bool _invertImage = false;
  bool _pickingImage = false;

  @override
  void dispose() {
    _textCtrl.dispose();
    super.dispose();
  }

  /// Encodes custom team names for `SET_DISPLAY` `TEAM` mode (<= 63 ASCII chars).
  /// Returns empty string when [team] equals the built-in 5-member list so the
  /// ESP32 displays all 5 full names losslessly from firmware ROM.
  String _encodeTeamPayload(List<String> team) {
    if (AppConfig.isDefaultTeamList(team)) return '';
    final buffer = StringBuffer();
    for (final raw in team) {
      final clean = sanitizeOledText(
        raw,
        maxLength: AppConfig.oledMaxTextLength,
      ).replaceAll(';', ' ').trim();
      if (clean.isEmpty) continue;
      final candidate = buffer.isEmpty ? clean : '; $clean';
      if (buffer.length + candidate.length > AppConfig.oledMaxTextLength) {
        break;
      }
      buffer.write(candidate);
    }
    return buffer.toString();
  }

  Future<void> _showTeamOnOled(List<String> team) async {
    setState(() {
      _selectedMode = DisplayMode.team;
      _teamPreviewPage = 0;
    });
    final payload = _encodeTeamPayload(team);
    await dispatchCommandWithFeedback(
      context,
      ref,
      action: ProtocolActions.setDisplay,
      params: {
        'mode': DisplayMode.team.wireValue,
        'text': payload,
        'durationS': _durationS.round(),
      },
    );
  }

  Future<void> _pickImage() async {
    if (_pickingImage) return;
    setState(() => _pickingImage = true);
    try {
      final override = ref.read(oledImagePickerOverrideProvider);
      final DecodedOledSource? src;
      if (override != null) {
        src = await override();
      } else {
        final file = await FilePicker.pickFile(
          dialogTitle: 'Select image for 128×64 OLED',
          type: FileType.image,
        );
        if (file == null) return;
        final bytes = await file.readAsBytes();
        src = await DecodedOledSource.decode(bytes, fileName: file.name);
      }
      if (src == null || !mounted) return;
      final bmp = src.toBitmap(
        threshold: _threshold.round(),
        invert: _invertImage,
      );
      setState(() {
        _decodedSource = src;
        _customBitmap = bmp;
        _selectedMode = DisplayMode.image;
      });
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          content: Text('Could not load image: $e'),
          backgroundColor: AppColors.emergency,
        ),
      );
    } finally {
      if (mounted) setState(() => _pickingImage = false);
    }
  }

  void _rebuildBitmap() {
    final src = _decodedSource;
    if (src == null) return;
    setState(() {
      _customBitmap = src.toBitmap(
        threshold: _threshold.round(),
        invert: _invertImage,
      );
    });
  }

  Future<void> _sendImage() async {
    final bmp = _customBitmap;
    if (bmp == null) return;
    setState(() => _selectedMode = DisplayMode.image);
    await dispatchCommandWithFeedback(
      context,
      ref,
      action: ProtocolActions.setOledImage,
      params: {
        'image': bmp.base64Data,
        'sha256': bmp.sha256Hex,
        'width': OledBitmap.width,
        'height': OledBitmap.height,
        'durationS': _durationS.round(),
      },
    );
  }

  Future<void> _restoreCollegeLogo() async {
    setState(() {
      _selectedMode = DisplayMode.logo;
      _durationS = 0;
    });
    await dispatchCommandWithFeedback(
      context,
      ref,
      action: ProtocolActions.setDisplay,
      params: {
        'mode': DisplayMode.logo.wireValue,
        'text': '',
        'durationS': 0,
      },
    );
  }

  Future<void> _sendDisplay() async {
    final text = _textCtrl.text;
    if (_selectedMode == DisplayMode.image &&
        ref.read(deviceSnapshotProvider).value?.display.hasImage != true) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(
          content: Text('Upload an image first using "Send Image".'),
          backgroundColor: AppColors.warning,
        ),
      );
      return;
    }
    if (_selectedMode != DisplayMode.team &&
        _selectedMode != DisplayMode.image &&
        !isValidOledText(text, maxLength: AppConfig.oledMaxTextLength)) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(
          content: Text('Custom text must be ≤ 63 printable ASCII characters.'),
          backgroundColor: AppColors.emergency,
        ),
      );
      return;
    }

    final team = ref.read(appPreferencesProvider).teamMembers;
    final payload = _selectedMode == DisplayMode.team
        ? (text.trim().isEmpty
              ? _encodeTeamPayload(team)
              : sanitizeOledText(text, maxLength: AppConfig.oledMaxTextLength))
        : sanitizeOledText(text, maxLength: AppConfig.oledMaxTextLength);

    await dispatchCommandWithFeedback(
      context,
      ref,
      action: ProtocolActions.setDisplay,
      params: {
        'mode': _selectedMode.wireValue,
        'text': payload,
        'durationS': _durationS.round(),
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final snap =
        ref.watch(deviceSnapshotProvider).value ?? const DeviceSnapshot();
    final role = ref.watch(authControllerProvider).effectiveRole;
    final teamMembers = ref.watch(
      appPreferencesProvider.select((p) => p.teamMembers),
    );
    final display = snap.display;
    final ack = snap.latestAckForAction(ProtocolActions.setDisplay);
    final imgAck = snap.latestAckForAction(ProtocolActions.setOledImage);
    final inFlight = ref.watch(inFlightCommandsProvider);
    final pending =
        snap.isActionPending(ProtocolActions.setDisplay) ||
        inFlight.contains(ProtocolActions.setDisplay);
    final imgPending =
        snap.isActionPending(ProtocolActions.setOledImage) ||
        inFlight.contains(ProtocolActions.setOledImage);

    if (!_initialized && display.revision > 0) {
      _initialized = true;
      _selectedMode = display.mode;
      _textCtrl.text = display.text;
      _durationS = display.durationS.toDouble().clamp(0, 3600);
    }

    final textValid =
        _selectedMode == DisplayMode.team ||
        _selectedMode == DisplayMode.image ||
        isValidOledText(_textCtrl.text, maxLength: AppConfig.oledMaxTextLength);
    final modeReady = _selectedMode != DisplayMode.image || display.hasImage;
    final canSend = role.canControl && snap.isLive && textValid && modeReady;
    final canSendImage =
        role.canControl && snap.isLive && _customBitmap != null && !imgPending;

    return ListView(
      padding: const EdgeInsets.all(AppSpacing.md),
      children: [
        if (!snap.isLive) ...[
          CachedDataBanner(status: snap.connectionStatus),
          const SizedBox(height: 12),
        ],

        LayoutBuilder(
          builder: (context, constraints) {
            final isWide = constraints.maxWidth >= 780;
            final previewCard = SectionCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const SectionHeader(
                    title: '128×64 Monochrome Preview',
                    subtitle:
                        'Simulated preview of the 1.3" SH1106 / SSD1306 OLED',
                    icon: Icons.monitor_rounded,
                    accent: AppColors.cyan,
                  ),
                  const SizedBox(height: 14),
                  Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 420),
                      child: OledPreviewWidget(
                        mode: _selectedMode,
                        customText: _textCtrl.text,
                        durationS: _durationS.round(),
                        snapshot: snap,
                        teamMembers: teamMembers,
                        teamPage: _teamPreviewPage,
                        customBitmap: _customBitmap,
                      ),
                    ),
                  ),
                  if (_selectedMode == DisplayMode.team &&
                      teamMembers.length > 2) ...[
                    const SizedBox(height: 8),
                    Wrap(
                      alignment: WrapAlignment.center,
                      spacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        TextButton.icon(
                          onPressed: () => setState(() {
                            final total = (teamMembers.length + 1) ~/ 2;
                            _teamPreviewPage =
                                (_teamPreviewPage - 1 + total) % total;
                          }),
                          icon: const Icon(Icons.chevron_left_rounded, size: 18),
                          label: const Text('Prev Page'),
                        ),
                        TextButton.icon(
                          onPressed: () => setState(() {
                            final total = (teamMembers.length + 1) ~/ 2;
                            _teamPreviewPage = (_teamPreviewPage + 1) % total;
                          }),
                          icon: const Icon(
                            Icons.chevron_right_rounded,
                            size: 18,
                          ),
                          label: const Text('Next Page'),
                        ),
                      ],
                    ),
                  ],
                  const SizedBox(height: 14),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      StatusPill(
                        label: display.detected
                            ? 'Detected (${display.driver} @ ${display.i2cAddress})'
                            : 'OLED Not Detected',
                        color: display.detected
                            ? AppColors.running
                            : AppColors.warning,
                        compact: true,
                      ),
                      StatusPill(
                        label: 'Applied: ${display.mode.wireValue}',
                        color: AppColors.cyan,
                        compact: true,
                      ),
                      if (display.hasImage)
                        const StatusPill(
                          label: 'Custom Image Stored',
                          color: AppColors.running,
                          compact: true,
                        ),
                      if (display.appliedAtMs > 0)
                        StatusPill(
                          label: formatEpochMs(display.appliedAtMs),
                          color: AppColors.darkTextMuted,
                          compact: true,
                        ),
                    ],
                  ),
                ],
              ),
            );

            final controlsCard = SectionCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const SectionHeader(
                    title: 'Display Mode & Message',
                    icon: Icons.tune_rounded,
                    accent: AppColors.teal,
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: DisplayMode.values.map((m) {
                      return ChoiceChip(
                        label: Text(m.label),
                        selected: _selectedMode == m,
                        onSelected: (_) => setState(() => _selectedMode = m),
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 14),
                  TextField(
                    controller: _textCtrl,
                    maxLength: AppConfig.oledMaxTextLength,
                    maxLines: 2,
                    decoration: InputDecoration(
                      labelText: _selectedMode == DisplayMode.team
                          ? 'Optional team override (; separated, blank = default 5)'
                          : 'Custom OLED Text (printable ASCII)',
                      hintText: _selectedMode == DisplayMode.team
                          ? 'Leave blank to show all 5 team members'
                          : 'Welcome to LCIT',
                      errorText: textValid
                          ? null
                          : 'Use only printable ASCII characters (max 63).',
                    ),
                    onChanged: (_) => setState(() {}),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      const Text(
                        'Duration',
                        style: TextStyle(fontWeight: FontWeight.w700),
                      ),
                      Expanded(
                        child: Slider(
                          value: _durationS,
                          min: 0,
                          max: 3600,
                          divisions: 60,
                          label: _durationS == 0
                              ? 'Permanent'
                              : '${_durationS.round()} s',
                          onChanged: (v) => setState(() => _durationS = v),
                        ),
                      ),
                      SizedBox(
                        width: 78,
                        child: Text(
                          _durationS == 0
                              ? 'Permanent'
                              : '${_durationS.round()} s',
                          textAlign: TextAlign.right,
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed: (canSend && !pending) ? _sendDisplay : null,
                      icon: pending
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.send_rounded),
                      label: Text(pending ? 'Sending...' : 'Send SET_DISPLAY'),
                    ),
                  ),
                  const SizedBox(height: 8),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      key: const Key('oled_show_team_button'),
                      onPressed: (role.canControl && snap.isLive && !pending)
                          ? () => _showTeamOnOled(teamMembers)
                          : null,
                      icon: const Icon(Icons.groups_rounded),
                      label: Text(
                        pending ? 'Sending...' : 'Show Team on OLED',
                      ),
                    ),
                  ),
                  if (ack != null) ...[
                    const SizedBox(height: 10),
                    StatusPill(
                      label: '${ack.status}: ${ack.displayMessage}',
                      color: ack.isExecuted
                          ? AppColors.running
                          : AppColors.emergency,
                      compact: true,
                    ),
                  ],
                ],
              ),
            );

            final imageCard = SectionCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const SectionHeader(
                    title: 'Custom Image on OLED',
                    subtitle:
                        '128×64 B&W (1024 B, aspect preserved, Android & Windows)',
                    icon: Icons.image_rounded,
                    accent: AppColors.cyan,
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      OutlinedButton.icon(
                        key: const Key('oled_pick_image_button'),
                        onPressed: _pickingImage ? null : _pickImage,
                        icon: _pickingImage
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(Icons.photo_library_rounded),
                        label: Text(
                          _pickingImage ? 'Loading...' : 'Pick Image',
                        ),
                      ),
                      OutlinedButton.icon(
                        key: const Key('oled_restore_logo_button'),
                        onPressed: (role.canControl && snap.isLive && !pending)
                            ? _restoreCollegeLogo
                            : null,
                        icon: const Icon(Icons.restore_rounded),
                        label: const Text('Restore College Logo'),
                      ),
                    ],
                  ),
                  if (_decodedSource != null && _customBitmap != null) ...[
                    const SizedBox(height: 10),
                    Text(
                      '${_decodedSource!.fileName} (${_decodedSource!.width}×${_decodedSource!.height} → 128×64)',
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 320),
                        child: Container(
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: const Color(0xFF040912),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: AppColors.cyan.withValues(alpha: 0.45),
                            ),
                          ),
                          child: AspectRatio(
                            aspectRatio: 2.0,
                            child: OledBitmapPreview(bitmap: _customBitmap!),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        const Text(
                          'Threshold',
                          style: TextStyle(fontWeight: FontWeight.w700),
                        ),
                        Expanded(
                          child: Slider(
                            key: const Key('oled_threshold_slider'),
                            value: _threshold,
                            min: 0,
                            max: 255,
                            divisions: 51,
                            label: '${_threshold.round()}',
                            onChanged: (v) {
                              _threshold = v;
                              _rebuildBitmap();
                            },
                          ),
                        ),
                        SizedBox(
                          width: 36,
                          child: Text(
                            '${_threshold.round()}',
                            textAlign: TextAlign.right,
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ],
                    ),
                    Row(
                      children: [
                        const Expanded(
                          child: Text(
                            'Invert Black / White',
                            style: TextStyle(fontWeight: FontWeight.w700),
                          ),
                        ),
                        Switch(
                          key: const Key('oled_invert_switch'),
                          value: _invertImage,
                          onChanged: (v) {
                            _invertImage = v;
                            _rebuildBitmap();
                          },
                        ),
                      ],
                    ),
                  ],
                  const SizedBox(height: 10),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      key: const Key('oled_send_image_button'),
                      onPressed: canSendImage ? _sendImage : null,
                      icon: imgPending
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.upload_rounded),
                      label: Text(
                        imgPending ? 'Sending...' : 'Send Image to OLED',
                      ),
                    ),
                  ),
                  if (imgAck != null) ...[
                    const SizedBox(height: 10),
                    StatusPill(
                      label: '${imgAck.status}: ${imgAck.displayMessage}',
                      color: imgAck.isExecuted
                          ? AppColors.running
                          : AppColors.emergency,
                      compact: true,
                    ),
                  ],
                  const SizedBox(height: 8),
                  const Text(
                    'Critical alerts (Gas, Temp, Emergency, Safe Mode) always override custom images. Device skips flash writes when the same image is re-sent.',
                    style: TextStyle(fontSize: 11.5),
                  ),
                ],
              ),
            );

            if (isWide) {
              return Column(
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(child: previewCard),
                      const SizedBox(width: 12),
                      Expanded(child: controlsCard),
                    ],
                  ),
                  const SizedBox(height: 12),
                  imageCard,
                ],
              );
            }
            return Column(
              children: [
                previewCard,
                const SizedBox(height: 12),
                controlsCard,
                const SizedBox(height: 12),
                imageCard,
              ],
            );
          },
        ),
      ],
    );
  }
}

/// 128×64 monochrome OLED mockup widget.
class OledPreviewWidget extends StatelessWidget {
  final DisplayMode mode;
  final String customText;
  final int durationS;
  final DeviceSnapshot snapshot;
  final List<String> teamMembers;
  final int teamPage;
  final OledBitmap? customBitmap;

  const OledPreviewWidget({
    super.key,
    required this.mode,
    required this.customText,
    required this.durationS,
    required this.snapshot,
    this.teamMembers = AppConfig.defaultTeamMembers,
    this.teamPage = 0,
    this.customBitmap,
  });

  @override
  Widget build(BuildContext context) {
    const pixel = Color(0xFF7CE8FF);
    const bg = Color(0xFF040912);

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: mode == DisplayMode.alerts && snapshot.isEmergencyLatched
              ? AppColors.emergency
              : AppColors.cyan.withValues(alpha: 0.5),
          width: 1.5,
        ),
      ),
      child: AspectRatio(
        aspectRatio: 2.0,
        child: DefaultTextStyle(
          style: const TextStyle(
            fontFamily: 'monospace',
            color: pixel,
            height: 1.2,
          ),
          child: _buildScreen(pixel),
        ),
      ),
    );
  }

  Widget _buildScreen(Color pixel) {
    switch (mode) {
      case DisplayMode.logo:
        return Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Expanded(
              child: Image.asset(
                AppConfig.logoAssetPath,
                fit: BoxFit.contain,
                errorBuilder: (_, _, _) =>
                    Icon(Icons.eco_rounded, color: pixel, size: 42),
              ),
            ),
            const Text(
              AppConfig.shortCollegeLabel,
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w800,
                letterSpacing: 4,
              ),
            ),
          ],
        );

      case DisplayMode.developer:
        return const Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text('Developed by', style: TextStyle(fontSize: 10)),
            Text(
              AppConfig.developerName,
              style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800),
            ),
            Divider(color: Color(0xFF337894), height: 10),
            Text('M.Sc. Chemistry', style: TextStyle(fontSize: 12)),
            Text('3rd Semester — LCIT', style: TextStyle(fontSize: 11.5)),
          ],
        );

      case DisplayMode.team:
        final names = teamMembers.isEmpty
            ? AppConfig.defaultTeamMembers
            : teamMembers;
        final totalPages = (names.length + 1) ~/ 2;
        final page = teamPage % totalPages;
        final start = page * 2;
        final first = names[start];
        final second = start + 1 < names.length ? names[start + 1] : null;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Text(
                  'PROJECT TEAM',
                  style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800),
                ),
                const Spacer(),
                Text(
                  '${page + 1}/$totalPages',
                  style: const TextStyle(fontSize: 10),
                ),
              ],
            ),
            const Divider(color: Color(0xFF337894), height: 6),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  Text(
                    first,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 11),
                  ),
                  if (second != null)
                    Text(
                      second,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 11),
                    ),
                ],
              ),
            ),
            const Text(
              'LCIT - Dept Chemistry',
              style: TextStyle(fontSize: 9),
            ),
          ],
        );

      case DisplayMode.custom:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Text(
                  'CUSTOM',
                  style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800),
                ),
                const Spacer(),
                Text(
                  durationS == 0 ? 'PERM' : '${durationS}s',
                  style: const TextStyle(fontSize: 10),
                ),
              ],
            ),
            const Divider(color: Color(0xFF337894), height: 6),
            Expanded(
              child: Text(
                customText.isEmpty ? '(No custom text)' : customText,
                maxLines: 4,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 12.5),
              ),
            ),
          ],
        );

      case DisplayMode.alerts:
        final alerts = snapshot.unacknowledgedActiveAlerts;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              snapshot.isEmergencyLatched
                  ? '!! EMERGENCY !!'
                  : 'ALERTS (${alerts.length})',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w800,
                color: snapshot.isEmergencyLatched
                    ? AppColors.emergency
                    : pixel,
              ),
            ),
            const Divider(color: Color(0xFF337894), height: 8),
            Expanded(
              child: Text(
                alerts.isEmpty
                    ? 'ALL CLEAR'
                    : alerts.take(3).map((a) => '- ${a.type}').join('\n'),
                style: const TextStyle(fontSize: 11.5),
              ),
            ),
          ],
        );

      case DisplayMode.image:
        if (customBitmap != null) {
          return OledBitmapPreview(bitmap: customBitmap!);
        }
        return Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.image_outlined, color: pixel, size: 32),
            const SizedBox(height: 6),
            Text(
              snapshot.display.hasImage
                  ? 'Custom image stored on ESP32'
                  : 'Pick an image below',
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 10.5),
            ),
          ],
        );

      case DisplayMode.telemetry:
      case DisplayMode.auto:
        final tel = snapshot.telemetry;
        final gas = tel?.gas.raw?.toString() ?? '--';
        final temp = tel?.dht.tempC?.toStringAsFixed(1) ?? '--';
        final hum = tel?.dht.humidity?.toStringAsFixed(0) ?? '--';
        final act = snapshot.reportedState.activeOutputCount;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: [
            Row(
              children: [
                Text(
                  mode == DisplayMode.auto ? 'W2W AUTO' : 'W2W TELEMETRY',
                  style: const TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const Spacer(),
                Text(
                  snapshot.isLive ? 'LIVE' : 'WAIT',
                  style: const TextStyle(fontSize: 9.5),
                ),
              ],
            ),
            const Divider(color: Color(0xFF337894), height: 4),
            Text('TEMP : $temp C', style: const TextStyle(fontSize: 12)),
            Text('HUM  : $hum %', style: const TextStyle(fontSize: 12)),
            Text('GAS  : $gas raw', style: const TextStyle(fontSize: 12)),
            Text('ACT  : $act/4  v4.0', style: const TextStyle(fontSize: 11)),
          ],
        );
    }
  }
}

/// Renders an exact 128×64 monochrome [OledBitmap] matching U8g2 `drawXBMP`.
class OledBitmapPreview extends StatelessWidget {
  final OledBitmap bitmap;
  final Color pixelColor;

  const OledBitmapPreview({
    super.key,
    required this.bitmap,
    this.pixelColor = const Color(0xFF7CE8FF),
  });

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      painter: _OledBitmapPainter(bitmap: bitmap, pixelColor: pixelColor),
      size: const Size(128, 64),
    );
  }
}

class _OledBitmapPainter extends CustomPainter {
  final OledBitmap bitmap;
  final Color pixelColor;

  const _OledBitmapPainter({required this.bitmap, required this.pixelColor});

  @override
  void paint(Canvas canvas, Size size) {
    final pxW = size.width / OledBitmap.width;
    final pxH = size.height / OledBitmap.height;
    final paint = Paint()..color = pixelColor;
    for (var y = 0; y < OledBitmap.height; y++) {
      final rowOff = y * OledBitmap.bytesPerRow;
      for (var byteCol = 0; byteCol < OledBitmap.bytesPerRow; byteCol++) {
        final byte = bitmap.xbmBytes[rowOff + byteCol];
        if (byte == 0) continue;
        final baseX = byteCol * 8;
        for (var bit = 0; bit < 8; bit++) {
          if ((byte & (1 << bit)) != 0) {
            canvas.drawRect(
              Rect.fromLTWH((baseX + bit) * pxW, y * pxH, pxW, pxH),
              paint,
            );
          }
        }
      }
    }
  }

  @override
  bool shouldRepaint(covariant _OledBitmapPainter oldDelegate) {
    return oldDelegate.bitmap.sha256Hex != bitmap.sha256Hex ||
        oldDelegate.pixelColor != pixelColor;
  }
}
