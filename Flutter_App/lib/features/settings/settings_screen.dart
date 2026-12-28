import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/providers.dart';
import '../../core/config/app_config.dart';
import '../../core/constants/protocol_constants.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/command_utils.dart';
import '../../core/utils/result.dart';
import '../../domain/models/device_settings.dart';
import '../../domain/models/device_snapshot.dart';
import '../../domain/models/display_state.dart';
import '../../domain/models/paired_device.dart';
import '../../shared/widgets/command_helper.dart';
import '../../shared/widgets/section_card.dart';
import '../../shared/widgets/status_pill.dart';
import '../../shared/widgets/system_health_card.dart';
import '../../shared/widgets/update_banner.dart';

class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  final _apiKeyCtrl = TextEditingController();
  final _dbUrlCtrl = TextEditingController();
  final _deviceIdCtrl = TextEditingController();
  final _ipCtrl = TextEditingController();
  final _pinCtrl = TextEditingController();
  final _wifiSsidCtrl = TextEditingController();
  final _wifiPassCtrl = TextEditingController();
  final _cloudEmailCtrl = TextEditingController();
  final _cloudPassCtrl = TextEditingController();

  final _gasThrCtrl = TextEditingController();
  final _tempThrCtrl = TextEditingController();
  final _intervalCtrl = TextEditingController();
  final _failsafeCtrl = TextEditingController();

  bool _loadedPrefs = false;
  bool _loadedDeviceSettings = false;
  bool _scanning = false;
  bool _pairing = false;
  List<DiscoveredDevice> _discovered = [];
  String? _localMsg;

  @override
  void dispose() {
    _apiKeyCtrl.dispose();
    _dbUrlCtrl.dispose();
    _deviceIdCtrl.dispose();
    _ipCtrl.dispose();
    _pinCtrl.dispose();
    _wifiSsidCtrl.dispose();
    _wifiPassCtrl.dispose();
    _cloudEmailCtrl.dispose();
    _cloudPassCtrl.dispose();
    _gasThrCtrl.dispose();
    _tempThrCtrl.dispose();
    _intervalCtrl.dispose();
    _failsafeCtrl.dispose();
    super.dispose();
  }

  void _syncPrefs() {
    if (_loadedPrefs) return;
    _loadedPrefs = true;
    final prefs = ref.read(appPreferencesProvider);
    _apiKeyCtrl.text = prefs.firebaseConfig.apiKey;
    _dbUrlCtrl.text = prefs.firebaseConfig.databaseUrl;
    _deviceIdCtrl.text = prefs.firebaseConfig.deviceId;
    _ipCtrl.text = prefs.lastManualIp;
  }

  void _syncDeviceSettings(DeviceSettings s, {required bool isLive}) {
    if (_loadedDeviceSettings) return;
    if (isLive) _loadedDeviceSettings = true;
    _gasThrCtrl.text = '${s.gasThresholdRaw}';
    _tempThrCtrl.text = s.tempThresholdC.toStringAsFixed(1);
    _intervalCtrl.text = '${s.telemetryIntervalMs}';
    _failsafeCtrl.text = '${s.failsafeTimeoutS}';
  }

  Future<void> _saveFirebaseConfig() async {
    final cfg = FirebaseConfig(
      apiKey: _apiKeyCtrl.text.trim(),
      databaseUrl: _dbUrlCtrl.text.trim(),
      deviceId: _deviceIdCtrl.text.trim(),
    );
    final err = cfg.validate();
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (err != null) {
      messenger?.showSnackBar(
        SnackBar(content: Text(err), backgroundColor: AppColors.emergency),
      );
      return;
    }
    await ref.read(appPreferencesProvider.notifier).setFirebaseConfig(cfg);
    messenger?.showSnackBar(
      const SnackBar(content: Text('Firebase configuration saved locally.')),
    );
  }

  Future<void> _scanLan() async {
    setState(() {
      _scanning = true;
      _localMsg = null;
    });
    final list = await ref.read(udpDiscoveryServiceProvider).discover();
    if (!mounted) return;
    setState(() {
      _scanning = false;
      _discovered = list;
      _localMsg = list.isEmpty
          ? 'No ESP32 replied on UDP 4210. Enter IP manually or use 192.168.4.1 (SoftAP).'
          : 'Found ${list.length} device(s) on LAN.';
    });
  }

  Future<void> _pairDevice(String ip, {String? deviceName}) async {
    final pin = _pinCtrl.text.trim();
    if (!isValidPin(pin)) {
      setState(() => _localMsg = 'Enter a 6–8 digit pairing PIN first.');
      return;
    }
    setState(() {
      _pairing = true;
      _localMsg = null;
    });
    final res = await ref
        .read(localLanClientProvider)
        .pairWithPin(
          ip: ip,
          pin: pin,
          clientName: 'W2W Flutter App',
          deviceName: deviceName,
        );
    _pinCtrl.clear();
    if (!mounted) return;
    setState(() => _pairing = false);
    switch (res) {
      case Ok(:final value):
        await ref.read(appPreferencesProvider.notifier).setLastManualIp(ip);
        await ref.read(pairedDeviceProvider.notifier).setPaired(value);
        setState(
          () => _localMsg = 'Paired with ${value.deviceId} (${value.ip}).',
        );
      case Err(:final failure):
        setState(() => _localMsg = failure.message);
    }
  }

  Future<void> _applyDeviceThresholds(
    DeviceSettings current,
    bool isAdmin,
  ) async {
    final gasThr = int.tryParse(_gasThrCtrl.text.trim());
    final tempThr = double.tryParse(_tempThrCtrl.text.trim());
    final intervalMs = int.tryParse(_intervalCtrl.text.trim());
    final failsafeS = int.tryParse(_failsafeCtrl.text.trim());
    if (gasThr == null ||
        tempThr == null ||
        intervalMs == null ||
        failsafeS == null) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(
          content: Text('Enter valid numbers in all threshold fields.'),
          backgroundColor: AppColors.emergency,
        ),
      );
      return;
    }
    final candidate = current.copyWith(
      gasThresholdRaw: gasThr,
      tempThresholdC: tempThr,
      telemetryIntervalMs: intervalMs,
      failsafeTimeoutS: failsafeS,
    );
    final errors = candidate.validate(isAdmin: isAdmin);
    if (errors.isNotEmpty) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          content: Text(errors.first),
          backgroundColor: AppColors.emergency,
        ),
      );
      return;
    }
    await dispatchCommandWithFeedback(
      context,
      ref,
      action: ProtocolActions.setSettings,
      params: {
        'gasThresholdRaw': candidate.gasThresholdRaw,
        'tempThresholdC': candidate.tempThresholdC,
        'telemetryIntervalMs': candidate.telemetryIntervalMs,
        'failsafeTimeoutS': candidate.failsafeTimeoutS,
      },
    );
  }

  Future<void> _setEsp32CloudSync(
    bool enable, {
    required String activePath,
  }) async {
    if (!enable && activePath != 'local') {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Disable ESP32 Cloud Sync?'),
          content: const Text(
            'You are not currently connected over Local Wi-Fi. Turning ESP32 '
            'Cloud Sync OFF will disconnect the app from Firebase until you '
            'pair locally or run "mode hybrid" on USB Serial.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('Turn OFF'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
    }
    await dispatchCommandWithFeedback(
      context,
      ref,
      action: ProtocolActions.setSettings,
      params: {'connectionMode': enable ? 'HYBRID' : 'LOCAL'},
    );
  }

  Future<void> _provisionWifiCloud(bool outputsOn) async {
    final ssid = _wifiSsidCtrl.text.trim();
    final pass = _wifiPassCtrl.text;
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (ssid.isEmpty || ssid.length > 32) {
      messenger?.showSnackBar(
        const SnackBar(
          content: Text('Enter a valid Wi-Fi SSID (1–32 characters).'),
          backgroundColor: AppColors.emergency,
        ),
      );
      return;
    }
    if (pass.length > 63) {
      messenger?.showSnackBar(
        const SnackBar(
          content: Text('Wi-Fi password must be 63 characters or fewer.'),
          backgroundColor: AppColors.emergency,
        ),
      );
      return;
    }
    final cfg = ref.read(appPreferencesProvider).firebaseConfig;
    final authClient = ref.read(firebaseAuthClientProvider);
    final rtdbClient = ref.read(rtdbClientProvider);
    final sessionRes = await authClient.ensureValidSession(cfg);
    if (!mounted) return;
    switch (sessionRes) {
      case Err(:final failure):
        messenger?.showSnackBar(
          SnackBar(
            content: Text(failure.message),
            backgroundColor: AppColors.emergency,
          ),
        );
      case Ok(:final value):
        final res = await rtdbClient.putJson(
          config: cfg,
          path: 'adminSecrets/${cfg.deviceId}/wifi',
          idToken: value.idToken,
          body: {
            'ssid': ssid,
            'password': pass,
            'reboot': !outputsOn,
            'at': {'.sv': 'timestamp'},
          },
        );
        _wifiPassCtrl.clear();
        if (!mounted) return;
        switch (res) {
          case Ok():
            messenger?.showSnackBar(
              SnackBar(
                content: Text(
                  outputsOn
                      ? 'Wi-Fi queued in Cloud (auto-deleted by ESP32). Turn outputs OFF and reboot to apply.'
                      : 'Wi-Fi sent via Cloud Admin. ESP32 saves to NVS, deletes the secret, and reboots in ~10s.',
                ),
              ),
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
  }

  Future<void> _provisionWifi(PairedDevice paired, bool outputsOn) async {
    final ssid = _wifiSsidCtrl.text.trim();
    final pass = _wifiPassCtrl.text;
    if (ssid.isEmpty) return;
    final res = await ref
        .read(localLanClientProvider)
        .setWifi(paired, ssid: ssid, password: pass);
    _wifiPassCtrl.clear();
    if (!mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    switch (res) {
      case Ok():
        if (!outputsOn) {
          final rebootRes = await ref
              .read(localLanClientProvider)
              .reboot(paired);
          if (!mounted) return;
          switch (rebootRes) {
            case Ok():
              messenger?.showSnackBar(
                const SnackBar(
                  content: Text('Wi-Fi saved & ESP32 reboot requested.'),
                ),
              );
            case Err(:final failure):
              messenger?.showSnackBar(
                SnackBar(
                  content: Text('Wi-Fi saved, but reboot failed: ${failure.message}'),
                  backgroundColor: AppColors.warning,
                ),
              );
          }
        } else {
          messenger?.showSnackBar(
            const SnackBar(
              content: Text(
                'Wi-Fi saved. Turn ALL outputs OFF before rebooting ESP32.',
              ),
              backgroundColor: AppColors.warning,
            ),
          );
        }
      case Err(:final failure):
        messenger?.showSnackBar(
          SnackBar(
            content: Text(failure.message),
            backgroundColor: AppColors.emergency,
          ),
        );
    }
  }

  Future<void> _provisionCloud(PairedDevice paired) async {
    final cfg = FirebaseConfig(
      apiKey: _apiKeyCtrl.text.trim(),
      databaseUrl: _dbUrlCtrl.text.trim(),
      deviceId: _deviceIdCtrl.text.trim(),
    );
    final err = cfg.validate();
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (err != null) {
      messenger?.showSnackBar(
        SnackBar(content: Text(err), backgroundColor: AppColors.emergency),
      );
      return;
    }
    final cloudEmail = _cloudEmailCtrl.text.trim();
    final cloudPass = _cloudPassCtrl.text;
    if (cloudEmail.isEmpty || cloudPass.isEmpty) {
      messenger?.showSnackBar(
        const SnackBar(
          content: Text('Device Firebase email and password are required.'),
          backgroundColor: AppColors.emergency,
        ),
      );
      return;
    }
    final res = await ref
        .read(localLanClientProvider)
        .setCloud(
          paired,
          apiKey: cfg.apiKey,
          databaseUrl: cfg.normalizedDatabaseUrl,
          email: cloudEmail,
          password: cloudPass,
          deviceId: cfg.deviceId,
        );
    _cloudPassCtrl.clear();
    if (!mounted) return;
    switch (res) {
      case Ok():
        messenger?.showSnackBar(
          const SnackBar(content: Text('Cloud credentials sent to ESP32 NVS.')),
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
    _syncPrefs();
    final prefs = ref.watch(appPreferencesProvider);
    final paired = ref.watch(pairedDeviceProvider);
    final snap =
        ref.watch(deviceSnapshotProvider).value ?? const DeviceSnapshot();
    final role = ref.watch(authControllerProvider).effectiveRole;
    final updateState = ref.watch(updateCheckProvider);
    final sessionBytes = ref.watch(sessionBandwidthProvider);
    final appVersion =
        ref.watch(appVersionProvider).value ?? AppConfig.appVersionFallback;

    if (snap.isLive) {
      _syncDeviceSettings(snap.settings, isLive: true);
    } else if (!_loadedDeviceSettings && _gasThrCtrl.text.isEmpty) {
      _syncDeviceSettings(snap.settings, isLive: false);
    }

    return ListView(
      padding: const EdgeInsets.all(AppSpacing.md),
      children: [
        // Self-Run Diagnostics (System Health)
        const SystemHealthCard(),
        const SizedBox(height: 12),

        // Connection Mode & Appearance
        SectionCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SectionHeader(
                title: 'Connection Mode & Theme',
                icon: Icons.settings_input_antenna_rounded,
                accent: AppColors.cyan,
              ),
              const SizedBox(height: 12),
              const Text(
                'Link Mode',
                style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: ConnectionMode.values.map((m) {
                  return ChoiceChip(
                    label: Text(m.label),
                    selected: prefs.connectionMode == m,
                    onSelected: (_) => ref
                        .read(appPreferencesProvider.notifier)
                        .setConnectionMode(m),
                  );
                }).toList(),
              ),
              const SizedBox(height: 12),
              Material(
                type: MaterialType.transparency,
                child: SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text(
                    'ESP32 Cloud Sync (Device)',
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  subtitle: Text(
                    snap.isLive
                        ? (snap.settings.connectionMode == 'LOCAL'
                              ? 'OFF — ESP32 runs offline (Local Wi-Fi only)'
                              : 'ON — ESP32 syncs with Firebase (${snap.settings.connectionMode})')
                        : 'Connect to ESP32 to toggle device-side Firebase sync',
                    style: const TextStyle(fontSize: 11.5),
                  ),
                  value: snap.settings.connectionMode != 'LOCAL',
                  onChanged: (role.canControl && snap.isLive)
                      ? (val) => _setEsp32CloudSync(
                          val,
                          activePath: snap.connectionStatus.activePath,
                        )
                      : null,
                ),
              ),
              const SizedBox(height: 8),
              const Text(
                'Appearance',
                style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  ChoiceChip(
                    label: const Text('Dark'),
                    selected: prefs.themeMode == ThemeMode.dark,
                    onSelected: (_) => ref
                        .read(appPreferencesProvider.notifier)
                        .setThemeMode(ThemeMode.dark),
                  ),
                  ChoiceChip(
                    label: const Text('Light'),
                    selected: prefs.themeMode == ThemeMode.light,
                    onSelected: (_) => ref
                        .read(appPreferencesProvider.notifier)
                        .setThemeMode(ThemeMode.light),
                  ),
                  ChoiceChip(
                    label: const Text('System'),
                    selected: prefs.themeMode == ThemeMode.system,
                    onSelected: (_) => ref
                        .read(appPreferencesProvider.notifier)
                        .setThemeMode(ThemeMode.system),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // OLED Display Access (show/hide extra OLED mode buttons in OLED tab)
        SectionCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SectionHeader(
                title: 'OLED Display Controls',
                subtitle:
                    'Enable or lock optional buttons in the OLED tab (Live, Sensors & Alerts stay on).',
                icon: Icons.display_settings_rounded,
                accent: AppColors.teal,
              ),
              const SizedBox(height: 6),
              Material(
                type: MaterialType.transparency,
                child: Column(
                  children: const [
                    (
                      DisplayMode.logo,
                      'LCIT Logo',
                      'Show/hide LCIT logo screen button',
                      Icons.eco_rounded,
                    ),
                    (
                      DisplayMode.developer,
                      'Developer Card',
                      'Show/hide developer info screen button',
                      Icons.badge_outlined,
                    ),
                    (
                      DisplayMode.custom,
                      'Custom Text',
                      'Show/hide custom message input & button',
                      Icons.edit_note_rounded,
                    ),
                    (
                      DisplayMode.team,
                      'Team List',
                      'Show/hide team members screen button',
                      Icons.groups_rounded,
                    ),
                    (
                      DisplayMode.eyes,
                      'Eyes Animation',
                      'Show/hide Desk-Buddy eyes animation button',
                      Icons.visibility_rounded,
                    ),
                  ].map((item) {
                    final enabled = prefs.isOledModeEnabled(item.$1);
                    return SwitchListTile(
                      key: Key('oled_toggle_${item.$1.wireValue.toLowerCase()}'),
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      secondary: Icon(item.$4, size: 20),
                      title: Text(
                        item.$2,
                        style: const TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      subtitle: Text(
                        item.$3,
                        style: const TextStyle(fontSize: 11.5),
                      ),
                      value: enabled,
                      onChanged: (v) => ref
                          .read(appPreferencesProvider.notifier)
                          .setOledModeEnabled(item.$1, v),
                    );
                  }).toList(),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // Cloud Account (raw Firebase config fields hidden in public builds)
        SectionCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SectionHeader(
                title: AppConfig.showFirebaseConfigUi
                    ? 'Firebase Configuration'
                    : 'Cloud Account',
                subtitle: AppConfig.showFirebaseConfigUi
                    ? 'REST Auth + RTDB SSE (used identically on Android & Windows)'
                    : 'Manage remote cloud sign-in (config hidden for security)',
                icon: Icons.cloud_outlined,
                accent: AppColors.teal,
                trailing: StatusPill(
                  label: prefs.firebaseConfig.isConfigured
                      ? 'Configured'
                      : 'Offline Only',
                  color: prefs.firebaseConfig.isConfigured
                      ? AppColors.running
                      : AppColors.cyan,
                  compact: true,
                ),
              ),
              if (AppConfig.showFirebaseConfigUi) ...[
                const SizedBox(height: 12),
                TextField(
                  controller: _apiKeyCtrl,
                  obscureText: true,
                  decoration: const InputDecoration(
                    labelText: 'Firebase Web API Key',
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _dbUrlCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Realtime Database URL (HTTPS)',
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _deviceIdCtrl,
                  decoration: const InputDecoration(labelText: 'Device ID'),
                ),
              ],
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (AppConfig.showFirebaseConfigUi)
                    FilledButton.icon(
                      onPressed: _saveFirebaseConfig,
                      icon: const Icon(Icons.save_rounded),
                      label: const Text('Save Firebase Config'),
                    ),
                  if (ref.watch(authControllerProvider).isAuthenticated)
                    OutlinedButton.icon(
                      onPressed: () =>
                          ref.read(authControllerProvider.notifier).signOut(),
                      icon: const Icon(Icons.logout_rounded),
                      label: const Text('Sign Out'),
                    )
                  else
                    OutlinedButton.icon(
                      onPressed: () => ref
                          .read(authControllerProvider.notifier)
                          .leaveLocalBypassToLogin(),
                      icon: const Icon(Icons.login_rounded),
                      label: const Text('Go to Cloud Sign In'),
                    ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // Local Wi-Fi Pairing & Provisioning
        SectionCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SectionHeader(
                title: 'Local Wi-Fi Pairing & Provisioning',
                subtitle: 'HMAC-SHA256 challenge-response (PIN is never sent over network)',
                icon: Icons.wifi_lock_rounded,
                accent: AppColors.cyan,
                trailing: StatusPill(
                  label: paired != null ? 'Paired' : 'Not Paired',
                  color: paired != null
                      ? AppColors.running
                      : AppColors.darkTextMuted,
                  compact: true,
                ),
              ),
              const SizedBox(height: 12),
              if (paired != null) ...[
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: AppColors.running.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: AppColors.running.withValues(alpha: 0.4),
                    ),
                  ),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.verified_rounded,
                        color: AppColors.running,
                        size: 18,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          '${paired.name} • ${paired.deviceId} @ ${paired.ip} (pairId ${paired.pairId})',
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      TextButton(
                        onPressed: () =>
                            ref.read(pairedDeviceProvider.notifier).unpair(),
                        child: const Text('Unpair'),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
              ],
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  FilledButton.tonalIcon(
                    onPressed: _scanning ? null : _scanLan,
                    icon: _scanning
                        ? const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.radar_rounded),
                    label: const Text('Scan LAN (UDP 4210)'),
                  ),
                  OutlinedButton(
                    onPressed: () => setState(
                      () => _ipCtrl.text = AppConfig.defaultSoftApIp,
                    ),
                    child: const Text('Use SoftAP 192.168.4.1'),
                  ),
                ],
              ),
              if (_discovered.isNotEmpty) ...[
                const SizedBox(height: 8),
                ..._discovered.map(
                  (d) => ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.developer_board_rounded),
                    title: Text('${d.name} (${d.deviceId})'),
                    subtitle: Text('IP ${d.ip} • FW ${d.fwVersion}'),
                    trailing: TextButton(
                      onPressed: () => _ipCtrl.text = d.ip,
                      child: const Text('Select'),
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 10),
              TextField(
                controller: _ipCtrl,
                decoration: const InputDecoration(
                  labelText: 'ESP32 IP Address',
                  hintText: '192.168.4.1',
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _pinCtrl,
                obscureText: true,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Device Pairing PIN (6–8 digits)',
                  hintText: 'Cleared immediately after pairing',
                ),
              ),
              const SizedBox(height: 10),
              FilledButton.icon(
                onPressed: _pairing
                    ? null
                    : () => _pairDevice(_ipCtrl.text.trim()),
                icon: const Icon(Icons.link_rounded),
                label: Text(_pairing ? 'Pairing...' : 'Pair with ESP32'),
              ),
              if (_localMsg != null) ...[
                const SizedBox(height: 8),
                Text(
                  _localMsg!,
                  style: const TextStyle(fontSize: 12, color: AppColors.cyan),
                ),
              ],
              if (paired != null) ...[
                const Divider(height: 24),
                const Text(
                  'Provision Cloud Account to ESP32',
                  style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: _cloudEmailCtrl,
                  keyboardType: TextInputType.emailAddress,
                  decoration: const InputDecoration(
                    labelText: 'ESP32 Device Auth Email',
                  ),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: _cloudPassCtrl,
                  obscureText: true,
                  decoration: const InputDecoration(
                    labelText: 'ESP32 Device Auth Password',
                  ),
                ),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: () => _provisionCloud(paired),
                  icon: const Icon(Icons.cloud_upload_outlined),
                  label: const Text('Send Cloud Config to ESP32'),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 12),

        // Always-visible ESP32 Wi-Fi Switch (Local HMAC or Cloud Admin)
        Builder(
          builder: (context) {
            final authRole = ref.watch(authControllerProvider).effectiveRole;
            final isCloudAdmin =
                ref.watch(authControllerProvider).session != null &&
                authRole == UserRole.admin &&
                ref.watch(appPreferencesProvider).firebaseConfig.isConfigured;
            final canDirect = paired != null;
            final canSwitch = canDirect || isCloudAdmin;
            final modeLabel = canDirect
                ? 'Direct Local Wi-Fi (Encrypted HMAC)'
                : (isCloudAdmin
                      ? 'Cloud Admin (Auto-deleted from Firebase after save)'
                      : 'Requires Admin Cloud login or Local Wi-Fi Pairing');
            final modeColor = canDirect
                ? AppColors.cyan
                : (isCloudAdmin ? AppColors.running : AppColors.warning);

            return SectionCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const SectionHeader(
                    title: 'Change ESP32 Wi-Fi (No Reflash)',
                    subtitle: 'Saved permanently in ESP32 NVS — works for home & exhibition hotspots',
                    icon: Icons.wifi_password_rounded,
                    accent: AppColors.teal,
                  ),
                  const SizedBox(height: 8),
                  StatusPill(
                    label: modeLabel,
                    color: modeColor,
                    icon: canDirect
                        ? Icons.wifi_lock_rounded
                        : Icons.cloud_done_rounded,
                    compact: true,
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    key: const Key('settings_wifi_ssid_field'),
                    controller: _wifiSsidCtrl,
                    enabled: canSwitch,
                    decoration: const InputDecoration(
                      labelText: 'New Wi-Fi SSID (Hotspot / Router Name)',
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    key: const Key('settings_wifi_pass_field'),
                    controller: _wifiPassCtrl,
                    enabled: canSwitch,
                    obscureText: true,
                    decoration: const InputDecoration(
                      labelText: 'New Wi-Fi Password',
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'If the password is mistyped, ESP32 automatically turns ON W2W-Setup-XXXX (192.168.4.1) so you can fix it.',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 10),
                  FilledButton.icon(
                    key: const Key('settings_save_wifi_btn'),
                    onPressed: !canSwitch
                        ? null
                        : () => canDirect
                              ? _provisionWifi(
                                  paired,
                                  snap.reportedState.anyOutputOn,
                                )
                              : _provisionWifiCloud(
                                  snap.reportedState.anyOutputOn,
                                ),
                    icon: const Icon(Icons.wifi_rounded),
                    label: Text(
                      canDirect
                          ? 'Save Wi-Fi & Reboot (Local)'
                          : 'Send Wi-Fi via Cloud & Reboot',
                    ),
                  ),
                ],
              ),
            );
          },
        ),
        const SizedBox(height: 12),

        // Device Thresholds & Timing
        SectionCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SectionHeader(
                title: 'Device Thresholds & Timing',
                subtitle: 'Sends SET_SETTINGS command; persisted to ESP32 NVS',
                icon: Icons.speed_rounded,
                accent: AppColors.warning,
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _gasThrCtrl,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Gas Threshold Raw ADC (200–4000)',
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _tempThrCtrl,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Temp Threshold °C (20–80)',
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _intervalCtrl,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Telemetry Interval ms (2000–30000)',
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _failsafeCtrl,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Failsafe Timeout s (10–600)',
                ),
              ),
              const SizedBox(height: 12),
              FilledButton.icon(
                onPressed: role.canControl && snap.isLive
                    ? () => _applyDeviceThresholds(snap.settings, role.canAdmin)
                    : null,
                icon: const Icon(Icons.send_rounded),
                label: const Text('Apply SET_SETTINGS'),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // Bandwidth & Updates
        SectionCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SectionHeader(
                title: 'Bandwidth & App Updates',
                icon: Icons.data_usage_rounded,
                accent: AppColors.teal,
              ),
              const SizedBox(height: 10),
              Text(
                'This session: ${formatBytes(sessionBytes)}  •  Cumulative: ${formatBytes(prefs.bandwidthTotalBytes)}',
                style: const TextStyle(
                  fontWeight: FontWeight.w700,
                  fontSize: 13,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                'Spark-plan reference: ~1.7 MB/hour per open app (≈ 35 MB for an 8 h exhibition day with 1 device + 2 apps).',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const Divider(height: 24),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Check GitHub Releases for updates'),
                subtitle: Text(
                  'Installed v$appVersion • Checks startup & every 6 h',
                ),
                value: prefs.updateCheckEnabled,
                onChanged: (v) => ref
                    .read(appPreferencesProvider.notifier)
                    .setUpdateCheckEnabled(v),
              ),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  FilledButton.tonalIcon(
                    onPressed: updateState.checking
                        ? null
                        : () async {
                            final res = await ref
                                .read(updateCheckProvider.notifier)
                                .checkNow(force: true);
                            if (!context.mounted) return;
                            if (res.hasUpdate && res.latestRelease != null) {
                              await showUpdateDialog(
                                context,
                                currentVersion: res.currentVersion,
                                release: res.latestRelease!,
                              );
                            } else {
                              ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                                SnackBar(
                                  content: Text(
                                    res.errorMessage ??
                                        'You are on the latest version (v${res.currentVersion}).',
                                  ),
                                ),
                              );
                            }
                          },
                    icon: const Icon(Icons.system_update_rounded),
                    label: Text(
                      updateState.checking
                          ? 'Checking...'
                          : 'Check for updates now',
                    ),
                  ),
                  if (updateState.result?.latestRelease != null)
                    StatusPill(
                      label:
                          'Latest: ${updateState.result!.latestRelease!.version}',
                      color: updateState.result!.hasUpdate
                          ? AppColors.warning
                          : AppColors.running,
                      compact: true,
                    ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}
