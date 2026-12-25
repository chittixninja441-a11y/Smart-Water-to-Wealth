import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/providers.dart';
import '../../core/config/app_config.dart';
import '../../core/constants/protocol_constants.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/command_utils.dart';
import '../../domain/models/device_snapshot.dart';
import '../../domain/models/display_state.dart';
import '../../shared/widgets/command_helper.dart';
import '../../shared/widgets/connectivity_banner.dart';
import '../../shared/widgets/section_card.dart';
import '../../shared/widgets/status_pill.dart';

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

  Future<void> _sendDisplay() async {
    final text = _textCtrl.text;
    if (_selectedMode != DisplayMode.team &&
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
    final pending =
        snap.isActionPending(ProtocolActions.setDisplay) ||
        ref.watch(inFlightCommandsProvider).contains(ProtocolActions.setDisplay);

    if (!_initialized && display.revision > 0) {
      _initialized = true;
      _selectedMode = display.mode;
      _textCtrl.text = display.text;
      _durationS = display.durationS.toDouble().clamp(0, 3600);
    }

    final textValid =
        _selectedMode == DisplayMode.team ||
        isValidOledText(_textCtrl.text, maxLength: AppConfig.oledMaxTextLength);
    final canSend = role.canControl && snap.isLive && textValid;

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

            if (isWide) {
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: previewCard),
                  const SizedBox(width: 12),
                  Expanded(child: controlsCard),
                ],
              );
            }
            return Column(
              children: [previewCard, const SizedBox(height: 12), controlsCard],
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

  const OledPreviewWidget({
    super.key,
    required this.mode,
    required this.customText,
    required this.durationS,
    required this.snapshot,
    this.teamMembers = AppConfig.defaultTeamMembers,
    this.teamPage = 0,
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
