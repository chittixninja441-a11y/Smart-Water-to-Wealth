import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/providers.dart';
import '../../core/config/app_config.dart';
import '../../core/constants/protocol_constants.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/command_utils.dart';
import '../../domain/models/command_ack.dart';
import '../../domain/models/connection_status.dart';
import '../../domain/models/device_snapshot.dart';
import '../../domain/models/display_state.dart';
import '../../domain/models/telemetry.dart';
import '../../shared/widgets/command_helper.dart';
import '../../shared/widgets/connectivity_banner.dart';
import '../../shared/widgets/section_card.dart';
import '../../shared/widgets/status_pill.dart';

/// Phosphor tint options for the in-app OLED preview mockup.
enum OledPreviewSkin {
  cyan('Ice Cyan', Color(0xFF7CE8FF), Color(0xFF040B12)),
  emerald('Eco Green', Color(0xFF4ADE80), Color(0xFF041009)),
  amber('Amber', Color(0xFFFCD34D), Color(0xFF120C03)),
  white('Pure White', Color(0xFFF8FAFC), Color(0xFF080A0D));

  final String label;
  final Color pixel;
  final Color bg;
  const OledPreviewSkin(this.label, this.pixel, this.bg);
}

/// Pages rotated by the ESP32 OLED during `Live` (`AUTO`) mode.
enum OledLivePage {
  stages('Stages'),
  sensors('Sensors'),
  network('Network'),
  alerts('Alerts');

  final String label;
  const OledLivePage(this.label);
}

class OledScreen extends ConsumerStatefulWidget {
  const OledScreen({super.key});

  @override
  ConsumerState<OledScreen> createState() => _OledScreenState();
}

class _OledScreenState extends ConsumerState<OledScreen> {
  static const List<String> _presets = [
    'Welcome to LCIT',
    'Dept of Chemistry',
    'Live Demo Active',
    'Safety First',
  ];

  DisplayMode _selectedMode = DisplayMode.auto;
  OledPreviewSkin _skin = OledPreviewSkin.cyan;
  OledLivePage _livePage = OledLivePage.stages;
  bool _autoRotatePreview = true;
  final _textCtrl = TextEditingController();
  double _durationS = 0;
  int _teamPreviewPage = 0;
  String _eyesMood = ''; // '' = Auto Mix, 'LASER' | 'HAPPY' | 'SAD'
  bool _initialized = false;
  Timer? _rotateTimer;

  @override
  void initState() {
    super.initState();
    _syncRotateTimer();
  }

  @override
  void dispose() {
    _rotateTimer?.cancel();
    _textCtrl.dispose();
    super.dispose();
  }

  void _syncRotateTimer() {
    _rotateTimer?.cancel();
    _rotateTimer = null;
    if (!_autoRotatePreview) return;
    _rotateTimer = Timer.periodic(const Duration(seconds: 4), (_) {
      if (!mounted) return;
      if (_selectedMode == DisplayMode.auto) {
        setState(() {
          const pages = OledLivePage.values;
          _livePage = pages[(_livePage.index + 1) % pages.length];
        });
      }
    });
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

  Future<void> _sendMode(DisplayMode mode, {String? text, int? durationS}) async {
    final disabledOled = ref.read(appPreferencesProvider).disabledOledModes;
    if (disabledOled.contains(mode.wireValue)) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          content: Text(
            '${mode.label} is disabled in Settings → OLED Display Controls.',
          ),
          backgroundColor: AppColors.warning,
        ),
      );
      return;
    }
    final team = ref.read(appPreferencesProvider).teamMembers;
    final dur = durationS ?? _durationS.round();
    final rawText = text ?? _textCtrl.text;
    final payload = mode == DisplayMode.team
        ? (rawText.trim().isEmpty
              ? _encodeTeamPayload(team)
              : sanitizeOledText(rawText, maxLength: AppConfig.oledMaxTextLength))
        : (mode == DisplayMode.eyes
              ? _eyesMood
              : (mode == DisplayMode.logo ||
                        mode == DisplayMode.auto ||
                        mode == DisplayMode.developer ||
                        mode == DisplayMode.telemetry ||
                        mode == DisplayMode.alerts
                    ? ''
                    : sanitizeOledText(
                        rawText,
                        maxLength: AppConfig.oledMaxTextLength,
                      )));

    setState(() {
      _selectedMode = mode;
      if (durationS != null) _durationS = durationS.toDouble();
      if (mode == DisplayMode.team) _teamPreviewPage = 0;
    });

    await dispatchCommandWithFeedback(
      context,
      ref,
      action: ProtocolActions.setDisplay,
      params: {
        'mode': mode.wireValue,
        'text': payload,
        'durationS': dur,
      },
    );
  }

  Future<void> _sendDisplay() async {
    final text = _textCtrl.text;
    if (_selectedMode == DisplayMode.custom &&
        !isValidOledText(text, maxLength: AppConfig.oledMaxTextLength)) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(
          content: Text('Custom text must be ≤ 63 printable ASCII characters.'),
          backgroundColor: AppColors.emergency,
        ),
      );
      return;
    }
    await _sendMode(_selectedMode);
  }

  @override
  Widget build(BuildContext context) {
    final snap =
        ref.watch(deviceSnapshotProvider).value ?? const DeviceSnapshot();
    final role = ref.watch(authControllerProvider).effectiveRole;
    final (teamMembers, disabledOledModes) = ref.watch(
      appPreferencesProvider.select((p) => (p.teamMembers, p.disabledOledModes)),
    );
    if (disabledOledModes.contains(_selectedMode.wireValue)) {
      _selectedMode = DisplayMode.auto;
    }
    final appVersion =
        ref.watch(appVersionProvider).value ?? AppConfig.appVersionFallback;
    final display = snap.display;
    final ack = snap.latestAckForAction(ProtocolActions.setDisplay);
    final inFlight = ref.watch(inFlightCommandsProvider);
    final pending =
        snap.isActionPending(ProtocolActions.setDisplay) ||
        inFlight.contains(ProtocolActions.setDisplay);

    if (!_initialized && display.revision > 0) {
      _initialized = true;
      _selectedMode = display.mode;
      _durationS = display.durationS.toDouble().clamp(0, 3600);
      final initialText = display.text;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _textCtrl.text != initialText) {
          _textCtrl.text = initialText;
        }
      });
    }

    final textValid =
        _selectedMode == DisplayMode.team ||
        _selectedMode != DisplayMode.custom ||
        isValidOledText(_textCtrl.text, maxLength: AppConfig.oledMaxTextLength);
    final canSend = role.canControl && snap.isLive && textValid && !pending;
    final teamVisibleOnOled = display.mode == DisplayMode.team;
    final netLabel = switch (snap.connectionStatus.state) {
      LivenessState.cloudConnected => 'Cloud Live',
      LivenessState.localConnected => 'LAN Live',
      LivenessState.reconnecting => 'Reconnecting',
      _ => 'Offline',
    };
    final netColor = switch (snap.connectionStatus.state) {
      LivenessState.cloudConnected => AppColors.running,
      LivenessState.localConnected => AppColors.cyan,
      LivenessState.reconnecting => AppColors.warning,
      _ => AppColors.emergency,
    };

    return ListView(
      padding: const EdgeInsets.all(AppSpacing.md),
      children: [
        if (!snap.isLive) ...[
          CachedDataBanner(status: snap.connectionStatus),
          const SizedBox(height: 12),
        ],

        // Top Overview: Live OLED Preview + Display Mode & Message (with Team button!)
        LayoutBuilder(
          builder: (context, constraints) {
            final isWide = constraints.maxWidth >= 820;
            final previewCard = _buildPreviewCard(
              context,
              snap: snap,
              display: display,
              teamMembers: teamMembers,
              teamVisibleOnOled: teamVisibleOnOled,
              netLabel: netLabel,
              netColor: netColor,
              appVersion: appVersion,
              onApplyEyesMood: (role.canControl && snap.isLive && !pending)
                  ? (m) => _sendMode(DisplayMode.eyes, text: m)
                  : null,
            );
            final controlsCard = _buildControlsCard(
              context,
              snap: snap,
              display: display,
              roleCanControl: role.canControl,
              canSend: canSend,
              pending: pending,
              textValid: textValid,
              teamMembers: teamMembers,
              disabledOledModes: disabledOledModes,
              teamVisibleOnOled: teamVisibleOnOled,
              ack: ack,
            );
            if (isWide) {
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(flex: 11, child: previewCard),
                  const SizedBox(width: 12),
                  Expanded(flex: 10, child: controlsCard),
                ],
              );
            }
            return Column(
              children: [
                previewCard,
                const SizedBox(height: 12),
                controlsCard,
              ],
            );
          },
        ),

        const SizedBox(height: 12),

        // Bottom Live Status: Outputs & Stages (Live) + Networking & Cloud
        _buildLiveStatusGrid(context, snap: snap),
      ],
    );
  }

  Widget _buildPreviewCard(
    BuildContext context, {
    required DeviceSnapshot snap,
    required DisplayState display,
    required List<String> teamMembers,
    required bool teamVisibleOnOled,
    required String netLabel,
    required Color netColor,
    required String appVersion,
    ValueChanged<String>? onApplyEyesMood,
  }) {
    final activeStages = snap.reportedState.activeOutputCount;
    return SectionCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SectionHeader(
            title: 'OLED Live Preview',
            subtitle:
                '128×64 monochrome display • ${display.mode.label} mode',
            icon: Icons.monitor_rounded,
            accent: _skin.pixel,
            trailing: IconButton(
              tooltip: _autoRotatePreview
                  ? 'Pause live page rotation'
                  : 'Resume live page rotation',
              onPressed: () {
                setState(() => _autoRotatePreview = !_autoRotatePreview);
                _syncRotateTimer();
              },
              icon: Icon(
                _autoRotatePreview
                    ? Icons.pause_circle_outline_rounded
                    : Icons.play_circle_outline_rounded,
                color: _autoRotatePreview
                    ? AppColors.running
                    : AppColors.darkTextMuted,
              ),
            ),
          ),
          const SizedBox(height: 12),
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: OledPreviewWidget(
                mode: _selectedMode,
                livePage: _livePage,
                skin: _skin,
                customText: _textCtrl.text,
                durationS: _durationS.round(),
                snapshot: snap,
                teamMembers: teamMembers,
                teamPage: _teamPreviewPage,
                eyesMood: _eyesMood,
                appVersion: appVersion,
              ),
            ),
          ),
          const SizedBox(height: 12),

          // Live page switcher tabs (mirrors physical ESP32 Live/AUTO rotation)
          if (_selectedMode == DisplayMode.auto) ...[
            Wrap(
              spacing: 6,
              runSpacing: 6,
              alignment: WrapAlignment.center,
              children: OledLivePage.values.map((page) {
                return ChoiceChip(
                  label: Text(page.label),
                  selected: _livePage == page,
                  onSelected: (_) => setState(() => _livePage = page),
                  visualDensity: VisualDensity.compact,
                );
              }).toList(),
            ),
            const SizedBox(height: 10),
          ],

          // Eyes mood selector chips right under preview when in EYES mode
          if (_selectedMode == DisplayMode.eyes) ...[
            Wrap(
              spacing: 6,
              runSpacing: 6,
              alignment: WrapAlignment.center,
              children: const [
                ('', 'Auto Mix'),
                ('LASER', 'Laser Angry'),
                ('HAPPY', 'Happy ^ ^'),
                ('SAD', 'Sad'),
              ].map((opt) {
                return ChoiceChip(
                  label: Text(opt.$2),
                  selected: _eyesMood == opt.$1,
                  onSelected: (_) {
                    setState(() => _eyesMood = opt.$1);
                    onApplyEyesMood?.call(opt.$1);
                  },
                  visualDensity: VisualDensity.compact,
                );
              }).toList(),
            ),
            const SizedBox(height: 10),
          ],

          // Team pagination when previewing TEAM
          if (_selectedMode == DisplayMode.team && teamMembers.length > 2) ...[
            Wrap(
              alignment: WrapAlignment.center,
              spacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                TextButton.icon(
                  onPressed: () => setState(() {
                    final total = (teamMembers.length + 1) ~/ 2;
                    _teamPreviewPage = (_teamPreviewPage - 1 + total) % total;
                  }),
                  icon: const Icon(Icons.chevron_left_rounded, size: 18),
                  label: const Text('Prev Page'),
                ),
                TextButton.icon(
                  onPressed: () => setState(() {
                    final total = (teamMembers.length + 1) ~/ 2;
                    _teamPreviewPage = (_teamPreviewPage + 1) % total;
                  }),
                  icon: const Icon(Icons.chevron_right_rounded, size: 18),
                  label: const Text('Next Page'),
                ),
              ],
            ),
            const SizedBox(height: 10),
          ],

          // Preview phosphor color themes
          Wrap(
            spacing: 6,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                'Preview Style:',
                style: Theme.of(context).textTheme.bodySmall
                    ?.copyWith(fontWeight: FontWeight.w700),
              ),
              ...OledPreviewSkin.values.map((s) {
                final selected = _skin == s;
                return InkWell(
                  borderRadius: BorderRadius.circular(20),
                  onTap: () => setState(() => _skin = s),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: selected
                          ? s.pixel.withValues(alpha: 0.2)
                          : Colors.transparent,
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(
                        color: selected
                            ? s.pixel
                            : Theme.of(context).dividerColor,
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 9,
                          height: 9,
                          decoration: BoxDecoration(
                            color: s.pixel,
                            shape: BoxShape.circle,
                          ),
                        ),
                        const SizedBox(width: 5),
                        Text(
                          s.label,
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: selected
                                ? FontWeight.w800
                                : FontWeight.w500,
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              }),
            ],
          ),
          const SizedBox(height: 12),

          // Live OLED status pills
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              StatusPill(
                label: display.detected
                    ? '${display.driver} @ ${display.i2cAddress}'
                    : 'OLED Not Detected',
                color: display.detected ? AppColors.running : AppColors.warning,
                icon: Icons.memory_rounded,
                compact: true,
              ),
              StatusPill(
                label: 'Active: ${display.mode.label}',
                color: AppColors.cyan,
                icon: Icons.visibility_rounded,
                compact: true,
              ),
              StatusPill(
                label: 'Stages: $activeStages/4 ON',
                color: activeStages > 0
                    ? AppColors.running
                    : AppColors.darkTextMuted,
                icon: Icons.power_rounded,
                compact: true,
              ),
              StatusPill(
                label: teamVisibleOnOled
                    ? 'Team: ON OLED'
                    : 'Team: Ready (${teamMembers.length})',
                color: teamVisibleOnOled ? AppColors.gold : AppColors.teal,
                icon: Icons.groups_rounded,
                compact: true,
              ),
              StatusPill(
                label: netLabel,
                color: netColor,
                icon: Icons.cloud_done_rounded,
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
  }

  Widget _buildControlsCard(
    BuildContext context, {
    required DeviceSnapshot snap,
    required DisplayState display,
    required bool roleCanControl,
    required bool canSend,
    required bool pending,
    required bool textValid,
    required List<String> teamMembers,
    required Set<String> disabledOledModes,
    required bool teamVisibleOnOled,
    required CommandAck? ack,
  }) {
    final durationOptions = const [
      (0, 'Permanent'),
      (30, '30s'),
      (120, '2m'),
      (300, '5m'),
      (600, '10m'),
    ];

    return SectionCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SectionHeader(
            title: 'Display Mode & Message',
            subtitle:
                'Choose what appears on the physical OLED screen (alerts always override)',
            icon: Icons.tune_rounded,
            accent: AppColors.teal,
          ),
          const SizedBox(height: 12),

          // Mode selector chips (respects Settings → OLED Display Controls)
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: DisplayMode.values
                .where((m) => !disabledOledModes.contains(m.wireValue))
                .map((m) {
                  return ChoiceChip(
                    label: Text(m.label),
                    selected: _selectedMode == m,
                    onSelected: (_) => setState(() {
                      _selectedMode = m;
                      if (m == DisplayMode.team) _teamPreviewPage = 0;
                    }),
                  );
                })
                .toList(),
          ),
          const SizedBox(height: 14),

          // Top Quick Actions directly inside Display Mode & Message (incl. Show Team on OLED!)
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton.icon(
                onPressed: canSend ? _sendDisplay : null,
                icon: pending
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.send_rounded, size: 18),
                label: Text(pending ? 'Sending...' : 'Send to OLED'),
              ),
              if (!disabledOledModes.contains(DisplayMode.team.wireValue))
                OutlinedButton.icon(
                  key: const Key('oled_show_team_button'),
                  onPressed: (roleCanControl && snap.isLive && !pending)
                      ? () => _sendMode(DisplayMode.team, text: '')
                      : null,
                  icon: Icon(
                    Icons.groups_rounded,
                    size: 18,
                    color: teamVisibleOnOled ? AppColors.gold : null,
                  ),
                  label: Text(
                    teamVisibleOnOled
                        ? 'Team Shown on OLED'
                        : 'Show Team on OLED',
                  ),
                ),
              if (!disabledOledModes.contains(DisplayMode.logo.wireValue))
                OutlinedButton.icon(
                  key: const Key('oled_restore_logo_button'),
                  onPressed: (roleCanControl && snap.isLive && !pending)
                      ? () => _sendMode(DisplayMode.logo, text: '', durationS: 0)
                      : null,
                  icon: const Icon(Icons.eco_rounded, size: 18),
                  label: const Text('LCIT Logo'),
                ),
            ],
          ),
          const SizedBox(height: 14),

          // Text input for CUSTOM / TEAM override
          if (_selectedMode == DisplayMode.custom ||
              _selectedMode == DisplayMode.team) ...[
            TextField(
              controller: _textCtrl,
              maxLength: AppConfig.oledMaxTextLength,
              maxLines: 2,
              decoration: InputDecoration(
                labelText: _selectedMode == DisplayMode.team
                    ? 'Optional team override (; separated, blank = default ${teamMembers.length})'
                    : 'Custom OLED Message (printable ASCII)',
                hintText: _selectedMode == DisplayMode.team
                    ? 'Leave blank to show all ${teamMembers.length} team members'
                    : 'Welcome to LCIT',
                errorText: textValid
                    ? null
                    : 'Use only printable ASCII characters (max 63).',
              ),
              onChanged: (_) => setState(() {}),
            ),
            if (_selectedMode == DisplayMode.custom) ...[
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: _presets.map((p) {
                  return ActionChip(
                    label: Text(p, style: const TextStyle(fontSize: 11.5)),
                    onPressed: () => setState(() => _textCtrl.text = p),
                    visualDensity: VisualDensity.compact,
                  );
                }).toList(),
              ),
            ],
            const SizedBox(height: 12),
          ] else ...[
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: Theme.of(context)
                    .colorScheme
                    .surfaceContainerHighest
                    .withValues(alpha: 0.45),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                switch (_selectedMode) {
                  DisplayMode.auto =>
                    'Live mode cycles live pages on the OLED: Stages (Outputs), Sensors, Network & Cloud, and Alerts every 4 seconds.',
                  DisplayMode.logo =>
                    'Shows the built-in LCIT College monochrome emblem and label on the OLED.',
                  DisplayMode.developer =>
                    'Shows developer credit: ${AppConfig.developerName} • ${AppConfig.departmentName}.',
                  DisplayMode.telemetry =>
                    'Pins live MQ-2 gas, DHT11 temp/humidity, and turbidity readings on the OLED.',
                  DisplayMode.alerts =>
                    'Pins active safety alarms & fault codes on the OLED.',
                  DisplayMode.eyes =>
                    'RoboEyes-style blinking & looking eyes (happy, curious, wink, surprised, sleepy). Alerts show animated angry eyes; crash/safe mode shows sad eyes with tear.',
                  _ => '',
                },
                style: const TextStyle(fontSize: 12),
              ),
            ),
            const SizedBox(height: 12),
          ],

          // Duration quick chips + fine slider
          const Text(
            'Display Duration',
            style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: durationOptions.map((opt) {
              return ChoiceChip(
                label: Text(opt.$2),
                selected: _durationS.round() == opt.$1,
                onSelected: (_) =>
                    setState(() => _durationS = opt.$1.toDouble()),
                visualDensity: VisualDensity.compact,
              );
            }).toList(),
          ),
          Row(
            children: [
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
                  _durationS == 0 ? 'Permanent' : '${_durationS.round()} s',
                  textAlign: TextAlign.right,
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),

          if (ack != null) ...[
            const SizedBox(height: 8),
            StatusPill(
              label: '${ack.status}: ${ack.displayMessage}',
              color: ack.isExecuted ? AppColors.running : AppColors.emergency,
              compact: true,
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildLiveStatusGrid(
    BuildContext context, {
    required DeviceSnapshot snap,
  }) {
    final sessionBytes = ref.watch(sessionBandwidthProvider);
    final totalBytes = ref.watch(
      appPreferencesProvider.select((p) => p.bandwidthTotalBytes),
    );
    final outputsCard = _buildOutputsSection(context, snap);
    final networkCard = _buildNetworkSection(
      context,
      snap: snap,
      sessionBytes: sessionBytes,
      totalBytes: totalBytes,
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth >= 820) {
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: outputsCard),
              const SizedBox(width: 12),
              Expanded(child: networkCard),
            ],
          );
        }
        return Column(
          children: [outputsCard, const SizedBox(height: 12), networkCard],
        );
      },
    );
  }

  Widget _buildOutputsSection(BuildContext context, DeviceSnapshot snap) {
    final rep = snap.reportedState;
    final gasFault =
        snap.telemetry?.gas.isFault == true ||
        snap.activeAlerts.any(
          (a) => a.active && a.type == 'GAS_SENSOR_FAULT',
        );
    return SectionCard(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SectionHeader(
            title: 'Outputs & Stages (Live)',
            subtitle:
                'Reported by ESP32 • Rev #${rep.revision} • No feedback sensor',
            icon: Icons.account_tree_rounded,
            accent: AppColors.running,
          ),
          const SizedBox(height: 10),
          ...kStageDescriptors.map((stage) {
            final n = stage.stageNumber;
            final on = rep.isStageOn(n);
            final spd = rep.stageSpeed(n);
            final ramp = rep.stageRampPct(n);
            final isS2 = !stage.switchable;
            final color = (isS2 && gasFault)
                ? AppColors.emergency
                : (isS2
                      ? AppColors.cyan
                      : (on ? AppColors.running : AppColors.darkTextMuted));
            final badgeText = isS2
                ? (gasFault ? 'FAULT' : (snap.telemetry?.gas.state ?? 'MON'))
                : (!snap.isLive
                      ? 'WAIT'
                      : (on
                            ? (stage.supportsSpeed ? 'ON $spd% ($ramp%)' : 'ON')
                            : 'OFF'));
            return Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Icon(stage.icon, size: 17, color: color),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      alignment: WrapAlignment.spaceBetween,
                      children: [
                        Text(
                          'S$n • ${stage.shortTitle} (${stage.actuatorLabel})',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        StatusPill(
                          label: badgeText,
                          color: color,
                          compact: true,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            );
          }),
          const Divider(height: 16),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              StatusPill(
                label: rep.buzzer.silenced
                    ? 'Buzzer Muted (${rep.buzzer.silenceLeftS}s)'
                    : 'Buzzer Armed',
                color: rep.buzzer.silenced
                    ? AppColors.warning
                    : AppColors.running,
                compact: true,
              ),
              if (rep.buzzer.isTesting)
                StatusPill(
                  label: 'Test: ${rep.buzzer.testPattern}',
                  color: AppColors.cyan,
                  compact: true,
                ),
              StatusPill(
                label: 'Lock: ${safetyLockLabel(rep.safetyLock)}',
                color: rep.hasSafetyLock
                    ? AppColors.emergency
                    : AppColors.darkTextMuted,
                compact: true,
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildNetworkSection(
    BuildContext context, {
    required DeviceSnapshot snap,
    required int sessionBytes,
    required int totalBytes,
  }) {
    final tel = snap.telemetry;
    final net = tel?.net;
    final hb = snap.heartbeat;
    final pathColor = switch (snap.connectionStatus.state) {
      LivenessState.cloudConnected => AppColors.running,
      LivenessState.localConnected => AppColors.cyan,
      LivenessState.reconnecting ||
      LivenessState.staleTelemetry => AppColors.warning,
      _ => AppColors.emergency,
    };

    return SectionCard(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SectionHeader(
            title: 'Networking & Cloud',
            subtitle: snap.connectionStatus.primaryHeadline(),
            icon: Icons.cloud_queue_rounded,
            accent: pathColor,
          ),
          const SizedBox(height: 10),
          _InfoRow(
            'Active Path',
            snap.connectionStatus.activePath.toUpperCase(),
          ),
          _InfoRow('ESP32 Mode', net?.mode ?? snap.settings.connectionMode),
          _InfoRow('Wi-Fi', net?.wifi == true ? 'Connected' : 'Down'),
          _InfoRow('IP Address', net?.ip.isNotEmpty == true ? net!.ip : '--'),
          _InfoRow('Signal (RSSI)', '${net?.rssi ?? 0} dBm'),
          _InfoRow(
            'Cloud Link',
            net?.cloud == true
                ? 'ONLINE'
                : (snap.connectionStatus.state == LivenessState.cloudConnected
                      ? 'ONLINE (SYNCING)'
                      : 'OFFLINE / WAIT'),
          ),
          _InfoRow(
            'Free Heap',
            tel != null ? '${(tel.heap / 1024).toStringAsFixed(1)} KB' : '--',
          ),
          _InfoRow(
            'Firmware',
            snap.meta?.fwVersion.isNotEmpty == true
                ? 'v${snap.meta!.fwVersion}'
                : '--',
          ),
          _InfoRow(
            'Uptime',
            formatUptime(hb?.uptimeMs ?? tel?.uptimeMs ?? 0),
          ),
          _InfoRow('Heartbeat Seq', '#${hb?.seq ?? 0}'),
          _InfoRow(
            'Data Used',
            '${formatBytes(sessionBytes)} session • ${formatBytes(totalBytes)} total',
          ),
        ],
      ),
    );
  }
}

class _InfoRow extends StatelessWidget {
  final String label;
  final String value;
  const _InfoRow(this.label, this.value);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2.5),
      child: Row(
        children: [
          Expanded(
            flex: 2,
            child: Text(
              label,
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(fontWeight: FontWeight.w600),
            ),
          ),
          Expanded(
            flex: 3,
            child: Text(
              value,
              textAlign: TextAlign.right,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );
  }
}

/// 128×64 monochrome OLED mockup widget faithfully mirroring ESP32 firmware pages.
class OledPreviewWidget extends StatelessWidget {
  final DisplayMode mode;
  final OledLivePage livePage;
  final OledPreviewSkin skin;
  final String customText;
  final int durationS;
  final DeviceSnapshot snapshot;
  final List<String> teamMembers;
  final int teamPage;
  final String eyesMood;
  final String appVersion;

  const OledPreviewWidget({
    super.key,
    required this.mode,
    this.livePage = OledLivePage.stages,
    this.skin = OledPreviewSkin.cyan,
    required this.customText,
    required this.durationS,
    required this.snapshot,
    this.teamMembers = AppConfig.defaultTeamMembers,
    this.teamPage = 0,
    this.eyesMood = '',
    this.appVersion = AppConfig.appVersionFallback,
  });

  @override
  Widget build(BuildContext context) {
    final pixel = skin.pixel;
    final hasCritical =
        snapshot.isEmergencyLatched ||
        snapshot.activeAlerts.any((a) => a.active && a.isCritical);

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: skin.bg,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: hasCritical
              ? AppColors.emergency
              : pixel.withValues(alpha: 0.55),
          width: 1.8,
        ),
        boxShadow: [
          BoxShadow(
            color: (hasCritical ? AppColors.emergency : pixel)
                .withValues(alpha: 0.16),
            blurRadius: 18,
            spreadRadius: 1,
          ),
        ],
      ),
      child: AspectRatio(
        aspectRatio: 2.0,
        child: MediaQuery.withNoTextScaling(
          child: DefaultTextStyle(
            style: TextStyle(
              fontFamily: 'monospace',
              color: pixel,
              height: 1.2,
            ),
            child: _buildScreen(pixel),
          ),
        ),
      ),
    );
  }

  Widget _header(String title, Color pixel) {
    final tel = snapshot.telemetry;
    final badge = tel?.net.cloud == true
        ? 'CLD'
        : (tel?.net.wifi == true ? 'LAN' : 'AP');
    return Column(
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
            const SizedBox(width: 6),
            Text(
              badge,
              style: const TextStyle(fontSize: 9.5, fontWeight: FontWeight.w700),
            ),
          ],
        ),
        Divider(color: pixel.withValues(alpha: 0.45), height: 6),
      ],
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
                fontSize: 15,
                fontWeight: FontWeight.w800,
                letterSpacing: 4,
              ),
            ),
          ],
        );

      case DisplayMode.developer:
        return Container(
          padding: const EdgeInsets.all(6),
          decoration: BoxDecoration(
            border: Border.all(color: pixel.withValues(alpha: 0.6)),
          ),
          child: const Column(
            crossAxisAlignment: CrossAxisAlignment.center,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text('Developed by', style: TextStyle(fontSize: 9.5)),
              SizedBox(height: 2),
              Text(
                AppConfig.developerName,
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800),
              ),
              SizedBox(height: 4),
              Text('M.Sc. Chemistry Sem 3', style: TextStyle(fontSize: 10.5)),
              Text('Dept. of Chemistry — LCIT', style: TextStyle(fontSize: 10)),
            ],
          ),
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
            Divider(color: pixel.withValues(alpha: 0.45), height: 6),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  Text(
                    first,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 11.5),
                  ),
                  if (second != null)
                    Text(
                      second,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 11.5),
                    ),
                ],
              ),
            ),
            const Text('LCIT - Dept Chemistry', style: TextStyle(fontSize: 9)),
          ],
        );

      case DisplayMode.custom:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Text(
                  'MESSAGE',
                  style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800),
                ),
                const Spacer(),
                Text(
                  durationS == 0 ? 'PERM' : '${durationS}s',
                  style: const TextStyle(fontSize: 9.5),
                ),
              ],
            ),
            Divider(color: pixel.withValues(alpha: 0.45), height: 6),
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
        return _buildAlertsPage(pixel);

      case DisplayMode.eyes:
        return _AnimatedOledEyes(
          pixel: pixel,
          bg: skin.bg,
          mood: eyesMood,
        );

      case DisplayMode.telemetry:
        return _buildSensorsPage(pixel);

      case DisplayMode.auto:
        return switch (livePage) {
          OledLivePage.stages => _buildStagesPage(pixel),
          OledLivePage.sensors => _buildSensorsPage(pixel),
          OledLivePage.network => _buildNetworkPage(pixel),
          OledLivePage.alerts => _buildAlertsPage(pixel),
        };
    }
  }

  Widget _buildStagesPage(Color pixel) {
    final rep = snapshot.reportedState;
    final tel = snapshot.telemetry;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        _header('STAGES (OUTPUTS)', pixel),
        Text(
          'S1 MotA: ${rep.stage1.on ? 'ON  ${rep.stage1.rampPct}%' : 'OFF 0%'}',
          style: const TextStyle(fontSize: 11.5),
        ),
        Text(
          'S2 Gas : ${tel?.gas.state ?? 'WAIT'}',
          style: const TextStyle(fontSize: 11.5),
        ),
        Text(
          'S3 Pump: ${rep.stage3.on ? 'ON' : 'OFF'}',
          style: const TextStyle(fontSize: 11.5),
        ),
        Text(
          'S4 MotB: ${rep.stage4.on ? 'ON  ${rep.stage4.rampPct}%' : 'OFF 0%'}',
          style: const TextStyle(fontSize: 11.5),
        ),
        Text(
          'S5 LED:${rep.stage5.on ? 'ON' : 'OFF'}  REV:${rep.revision}',
          style: const TextStyle(fontSize: 9.5),
        ),
      ],
    );
  }

  Widget _buildSensorsPage(Color pixel) {
    final tel = snapshot.telemetry;
    final gasRaw = tel?.gas.raw?.toString() ?? '--';
    final gasPct = tel?.gas.pct?.toStringAsFixed(1) ?? '--';
    final gasState = tel?.gas.state ?? 'WAIT';
    final dhtLine = tel?.dht.isFault == false && tel?.dht.tempC != null
        ? 'T:${tel!.dht.tempC!.toStringAsFixed(1)}C  H:${tel.dht.humidity?.toStringAsFixed(0) ?? '--'}%'
        : 'DHT: ${tel?.dht.state ?? 'WAIT'}';
    final ntuLine = tel?.turbidity.ntu != null
        ? 'NTU:${tel!.turbidity.ntu!.toStringAsFixed(0)} pH:${simulatedPhFromNtu(tel.turbidity.ntu!).toStringAsFixed(1)} [SIM]'
        : 'NTU:-- pH:-- [SIM]';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        _header('SENSORS', pixel),
        Text('MQ2: $gasRaw ($gasPct%)', style: const TextStyle(fontSize: 11.5)),
        Text('Gas: $gasState', style: const TextStyle(fontSize: 11.5)),
        Text(dhtLine, style: const TextStyle(fontSize: 11.5)),
        Text(ntuLine, style: const TextStyle(fontSize: 11.5)),
      ],
    );
  }

  Widget _buildNetworkPage(Color pixel) {
    final tel = snapshot.telemetry;
    final modeStr = tel?.net.mode ?? snapshot.settings.connectionMode;
    final ipStr = tel?.net.ip.isNotEmpty == true ? tel!.net.ip : '0.0.0.0';
    final wifiStr = tel?.net.wifi == true ? 'UP' : 'DOWN';
    final rssi = tel?.net.rssi ?? 0;
    final cloudStr = tel?.net.cloud == true
        ? 'ONLINE'
        : (snapshot.connectionStatus.isLive ? 'LOCAL' : 'WAIT');
    final heap = tel?.heap ?? 0;
    final fwLabel = snapshot.meta?.fwVersion.isNotEmpty == true
        ? snapshot.meta!.fwVersion
        : (snapshot.heartbeat?.fw.isNotEmpty == true
              ? snapshot.heartbeat!.fw
              : appVersion);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        _header('NETWORK / CLOUD', pixel),
        Text('Mode: $modeStr', style: const TextStyle(fontSize: 10.5)),
        Text('IP: $ipStr', style: const TextStyle(fontSize: 10.5)),
        Text('WiFi: $wifiStr  RSSI:$rssi', style: const TextStyle(fontSize: 10.5)),
        Text('Cloud: $cloudStr', style: const TextStyle(fontSize: 10.5)),
        Text('Heap:${heap}B  v$fwLabel', style: const TextStyle(fontSize: 9.5)),
      ],
    );
  }

  Widget _buildAlertsPage(Color pixel) {
    final alerts = snapshot.unacknowledgedActiveAlerts;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _header(
          snapshot.isEmergencyLatched ? '!! EMERGENCY !!' : 'ALERTS',
          pixel,
        ),
        Expanded(
          child: alerts.isEmpty
              ? const Center(
                  child: Text(
                    'No Active Alerts',
                    style: TextStyle(fontSize: 12.5),
                  ),
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: alerts
                      .take(4)
                      .map(
                        (a) => Text(
                          '! ${a.type}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 10),
                        ),
                      )
                      .toList(),
                ),
        ),
      ],
    );
  }
}

/// Live RoboEyes-style animated preview matching the ESP32 `drawEyesPage` engine.
/// Uses a lightweight timer only while mounted in EYES mode.
class _AnimatedOledEyes extends StatefulWidget {
  final Color pixel;
  final Color bg;
  final String mood;
  const _AnimatedOledEyes({
    required this.pixel,
    required this.bg,
    this.mood = '',
  });

  @override
  State<_AnimatedOledEyes> createState() => _AnimatedOledEyesState();
}

class _AnimatedOledEyesState extends State<_AnimatedOledEyes> {
  Timer? _timer;
  int _elapsedMs = 0;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(milliseconds: 55), (_) {
      if (!mounted) return;
      setState(() => _elapsedMs += 55);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      painter: _RoboEyesPainter(
        elapsedMs: _elapsedMs,
        pixel: widget.pixel,
        bg: widget.bg,
        mood: widget.mood,
      ),
      size: Size.infinite,
    );
  }
}

class _RoboEyesPainter extends CustomPainter {
  final int elapsedMs;
  final Color pixel;
  final Color bg;
  final String mood;

  const _RoboEyesPainter({
    required this.elapsedMs,
    required this.pixel,
    required this.bg,
    this.mood = '',
  });

  double _smooth(double a, double b, double t) {
    final c = t.clamp(0.0, 1.0);
    final e = c * c * (3 - 2 * c);
    return a + (b - a) * e;
  }

  void _paintLaserAngry(
    Canvas canvas,
    double sx,
    double sy,
    Paint fg,
    Paint cutout,
  ) {
    final phase = elapsedMs % 2800;
    final charging = phase >= 900 && phase < 1450;
    final firing = phase >= 1450 && phase < 2500;
    final shakeX = firing
        ? (((elapsedMs ~/ 55) & 1) == 1 ? 2.0 : -2.0)
        : (((elapsedMs ~/ 100) & 1) == 1 ? 1.0 : -1.0);
    final shakeY = firing ? (((elapsedMs ~/ 75) & 1) == 1 ? 1.0 : -1.0) : 0.0;

    final lcx = (38.0 + shakeX) * sx;
    final rcx = (90.0 + shakeX) * sx;
    final cy = (28.0 + shakeY) * sy;
    final ew = 34.0 * sx;
    final eh = 28.0 * sy;
    final r = 6.0 * (sx < sy ? sx : sy);

    for (final cx in [lcx, rcx]) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromCenter(center: Offset(cx, cy), width: ew, height: eh),
          Radius.circular(r),
        ),
        fg,
      );
    }
    final pDx = firing ? 0.0 : (phase < 450 ? -3.0 : (phase < 900 ? 3.0 : 0.0));
    final pY = cy + 2.0 * sy;
    final pr = 5.0 * (sx < sy ? sx : sy);
    canvas.drawCircle(Offset(lcx + pDx * sx, pY), pr, cutout);
    canvas.drawCircle(Offset(rcx + pDx * sx, pY), pr, cutout);
    final coreR = (firing ? 3.0 : (charging ? 2.0 : 1.0)) * (sx < sy ? sx : sy);
    canvas.drawCircle(Offset(lcx + pDx * sx, pY), coreR, fg);
    canvas.drawCircle(Offset(rcx + pDx * sx, pY), coreR, fg);

    // Angry slanted brows
    final leftBrow = Path()
      ..moveTo(lcx - ew / 2 - 2 * sx, cy - eh / 2 - 2 * sy)
      ..lineTo(lcx + ew / 2 + 2 * sx, cy - eh / 2 - 2 * sy)
      ..lineTo(lcx + ew / 2 + 2 * sx, cy + 2 * sy)
      ..close();
    final rightBrow = Path()
      ..moveTo(rcx - ew / 2 - 2 * sx, cy - eh / 2 - 2 * sy)
      ..lineTo(rcx + ew / 2 + 2 * sx, cy - eh / 2 - 2 * sy)
      ..lineTo(rcx - ew / 2 - 2 * sx, cy + 2 * sy)
      ..close();
    canvas.drawPath(leftBrow, cutout);
    canvas.drawPath(rightBrow, cutout);

    if (firing) {
      final flick = (((elapsedMs ~/ 50) & 1) == 1 ? 2.0 : -2.0) * sx;
      final beam = Paint()
        ..color = pixel
        ..strokeWidth = 3.0 * sx;
      final ltX = lcx - 10 * sx + flick;
      final rtX = rcx + 10 * sx - flick;
      canvas.drawLine(Offset(lcx, pY + 2 * sy), Offset(ltX, 63 * sy), beam);
      canvas.drawLine(Offset(rcx, pY + 2 * sy), Offset(rtX, 63 * sy), beam);
      final sparkR = (((elapsedMs ~/ 65) & 1) == 1 ? 4.0 : 6.0) * sx;
      canvas.drawCircle(Offset(ltX, 62 * sy), sparkR, fg);
      canvas.drawCircle(Offset(rtX, 62 * sy), sparkR, fg);
    }
  }

  @override
  void paint(Canvas canvas, Size size) {
    final sx = size.width / 128.0;
    final sy = size.height / 64.0;
    final fg = Paint()..color = pixel;
    final cutout = Paint()..color = bg;

    final cycle = elapsedMs % 12400;
    if (mood == 'LASER' || mood == 'ANGRY' || (mood.isEmpty && cycle >= 9600)) {
      _paintLaserAngry(canvas, sx, sy, fg, cutout);
      return;
    }

    if (mood == 'SAD') {
      final dx = (((elapsedMs % 3200) < 1600) ? -2.0 : 2.0) * sx;
      final cy = 27.0 * sy;
      final ew = 28.0 * sx;
      final eh = 20.0 * sy;
      for (final cx in [40.0 * sx + dx, 88.0 * sx + dx]) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromCenter(center: Offset(cx, cy), width: ew, height: eh),
            Radius.circular(6 * sx),
          ),
          fg,
        );
        canvas.drawCircle(Offset(cx, cy + 3 * sy), 5 * sx, cutout);
        canvas.drawCircle(Offset(cx - 1.5 * sx, cy + 1.5 * sy), 1.3 * sx, fg);
      }
      final lb = Path()
        ..moveTo(40 * sx + dx - ew / 2 - 2 * sx, cy - eh / 2 - 2 * sy)
        ..lineTo(40 * sx + dx + ew / 2 + 2 * sx, cy - eh / 2 - 2 * sy)
        ..lineTo(40 * sx + dx - ew / 2 - 2 * sx, cy + 1 * sy)
        ..close();
      final rb = Path()
        ..moveTo(88 * sx + dx - ew / 2 - 2 * sx, cy - eh / 2 - 2 * sy)
        ..lineTo(88 * sx + dx + ew / 2 + 2 * sx, cy - eh / 2 - 2 * sy)
        ..lineTo(88 * sx + dx + ew / 2 + 2 * sx, cy + 1 * sy)
        ..close();
      canvas.drawPath(lb, cutout);
      canvas.drawPath(rb, cutout);
      final tearY = (38 + ((elapsedMs ~/ 140) % 7)) * sy;
      canvas.drawCircle(Offset(33 * sx + dx, tearY), 1.6 * sx, fg);
      return;
    }

    double gx = 0;
    double gy = 0;
    if (cycle < 1200) {
      gx = 0;
      gy = 0;
    } else if (cycle < 1700) {
      final t = (cycle - 1200) / 500.0;
      gx = _smooth(0, -13, t);
      gy = _smooth(0, -1, t);
    } else if (cycle < 2700) {
      gx = -13;
      gy = -1;
    } else if (cycle < 3200) {
      final t = (cycle - 2700) / 500.0;
      gx = _smooth(-13, 13, t);
      gy = -1;
    } else if (cycle < 4400) {
      gx = 13;
      gy = -1;
    } else if (cycle < 5000) {
      final t = (cycle - 4400) / 600.0;
      gx = _smooth(13, 0, t);
      gy = _smooth(-1, -5, t);
    } else if (cycle < 6800) {
      gx = 0;
      gy = -2;
    } else if (cycle < 7400) {
      final t = (cycle - 6800) / 600.0;
      gx = _smooth(0, 6, t);
      gy = _smooth(-2, 0, t);
    } else {
      final t = (cycle - 7400) / 600.0;
      gx = _smooth(6, 0, t);
      gy = 0;
    }

    // Crisp blinks (single + double-blink pattern)
    double blinkScale = 1.0;
    final b = elapsedMs % 3000;
    if (b >= 2620 && b < 2960) {
      final p = b - 2620;
      if (p < 110) {
        blinkScale = 1.0 - (p / 110.0);
      } else if (p < 220) {
        blinkScale = 0.0;
      } else {
        blinkScale = (p - 220) / 120.0;
      }
    }

    final happy = mood == 'HAPPY' || (mood.isEmpty && cycle >= 5000 && cycle < 6800);
    final wink = mood.isEmpty && cycle >= 7600 && cycle < 8500;
    final shift = gx / 13.0;
    final breath = ((elapsedMs % 2800) < 1400)
        ? ((elapsedMs % 2800) / 1400.0) * 2.0 - 1.0
        : (1.0 - ((elapsedMs % 2800) - 1400) / 1400.0) * 2.0 - 1.0;

    double lw = 34.0 - shift * 3.0;
    double rw = 34.0 + shift * 3.0;
    double lh = (36.0 - shift * 4.0) * blinkScale;
    double rh = (36.0 + shift * 4.0) * blinkScale;
    if (blinkScale < 0.85 && blinkScale > 0.05) {
      lw += 3;
      rw += 3;
    }
    if (wink) {
      lh = 3;
      lw = 36;
    }

    final lcx = (39.0 + gx) * sx;
    final rcx = (89.0 + gx) * sx;
    final cy = (32.0 + gy + breath) * sy;

    void drawEye(double cx, double w, double h) {
      final ew = w * sx;
      final eh = (h <= 4 ? 3.0 : h) * sy;
      final r = (h <= 4 ? 1.5 : 10.0) * (sx < sy ? sx : sy);
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromCenter(center: Offset(cx, cy), width: ew, height: eh),
          Radius.circular(r.clamp(0.0, (ew < eh ? ew : eh) / 2)),
        ),
        fg,
      );
    }

    drawEye(lcx, lw, lh);
    drawEye(rcx, rw, rh);

    // Moving dark pupils + bright catchlight sparkle dot (matches ESP32 OLED)
    if (!happy && blinkScale > 0.45) {
      void drawPupil(double ecx, double w, double h, bool isWinked) {
        if (isWinked || h < 14) return;
        final maxPx = ((w / 2) - 8).clamp(0.0, 20.0);
        final maxPy = ((h / 2) - 8).clamp(0.0, 20.0);
        final pDx = (gx * 0.45).clamp(-maxPx, maxPx);
        final pDy = (gy * 0.45).clamp(-maxPy, maxPy);
        final pcx = ecx + pDx * sx;
        final pcy = cy + pDy * sy;
        final pr = 7.0 * (sx < sy ? sx : sy);
        canvas.drawCircle(Offset(pcx, pcy), pr, cutout);
        canvas.drawCircle(
          Offset(pcx - 2.0 * sx, pcy - 2.0 * sy),
          2.0 * (sx < sy ? sx : sy),
          fg,
        );
      }

      drawPupil(lcx, lw, lh, wink);
      drawPupil(rcx, rw, rh, false);
    }

    if (happy && blinkScale > 0.45) {
      canvas.drawCircle(
        Offset(lcx, cy + (lh * 0.5) * sy),
        20 * sx,
        cutout,
      );
      canvas.drawCircle(
        Offset(rcx, cy + (rh * 0.5) * sy),
        20 * sx,
        cutout,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _RoboEyesPainter old) =>
      old.elapsedMs != elapsedMs ||
      old.pixel != pixel ||
      old.bg != bg ||
      old.mood != mood;
}
