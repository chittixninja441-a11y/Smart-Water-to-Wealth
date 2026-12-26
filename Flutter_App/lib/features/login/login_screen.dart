import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/providers.dart';
import '../../core/config/app_config.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/result.dart';
import '../../shared/widgets/section_card.dart';

class LoginScreen extends ConsumerStatefulWidget {
  const LoginScreen({super.key});

  @override
  ConsumerState<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends ConsumerState<LoginScreen> {
  final _formKey = GlobalKey<FormState>();
  final _emailCtrl = TextEditingController();
  final _passwordCtrl = TextEditingController();
  bool _obscure = true;

  @override
  void dispose() {
    _emailCtrl.dispose();
    _passwordCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    await ref
        .read(authControllerProvider.notifier)
        .signIn(_emailCtrl.text.trim(), _passwordCtrl.text);
  }

  Future<void> _openResetPassword() async {
    final emailCtrl = TextEditingController(text: _emailCtrl.text.trim());
    bool? sent;
    String emailValue = '';
    try {
      sent = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Reset Password'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  'Enter your Firebase account email to receive a password reset link.',
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: emailCtrl,
                  keyboardType: TextInputType.emailAddress,
                  decoration: const InputDecoration(
                    labelText: 'Email address',
                    prefixIcon: Icon(Icons.email_outlined),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('Send Reset Link'),
            ),
          ],
        ),
      );
      emailValue = emailCtrl.text.trim();
    } finally {
      emailCtrl.dispose();
    }
    if (sent != true || !mounted) return;
    final res = await ref
        .read(authControllerProvider.notifier)
        .resetPassword(emailValue);
    if (!mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    switch (res) {
      case Ok():
        messenger?.showSnackBar(
          const SnackBar(content: Text('Password reset email requested.')),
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

  Future<void> _openFirebaseConfigDialog() async {
    final current = ref.read(appPreferencesProvider).firebaseConfig;
    final apiKeyCtrl = TextEditingController(text: current.apiKey);
    final dbUrlCtrl = TextEditingController(text: current.databaseUrl);
    final deviceIdCtrl = TextEditingController(text: current.deviceId);
    String? error;

    try {
      await showDialog<void>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setLocalState) => AlertDialog(
            title: const Text('Configure Firebase'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Enter your Firebase project REST credentials (stored locally on this device).',
                    style: TextStyle(fontSize: 12),
                  ),
                const SizedBox(height: 12),
                TextField(
                  controller: apiKeyCtrl,
                  obscureText: true,
                  decoration: const InputDecoration(
                    labelText: 'Firebase Web API Key',
                    hintText: 'AIza...',
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: dbUrlCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Realtime Database URL',
                    hintText: 'https://<project>-default-rtdb.firebaseio.com',
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: deviceIdCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Device ID',
                    hintText: 'w2w-esp32-01',
                  ),
                ),
                if (error != null) ...[
                  const SizedBox(height: 10),
                  Text(
                    error!,
                    style: const TextStyle(
                      color: AppColors.emergency,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () async {
                final cfg = FirebaseConfig(
                  apiKey: apiKeyCtrl.text.trim(),
                  databaseUrl: dbUrlCtrl.text.trim(),
                  deviceId: deviceIdCtrl.text.trim(),
                );
                final validation = cfg.validate();
                if (validation != null) {
                  setLocalState(() => error = validation);
                  return;
                }
                await ref
                    .read(appPreferencesProvider.notifier)
                    .setFirebaseConfig(cfg);
                if (ctx.mounted) Navigator.of(ctx).pop();
              },
              child: const Text('Save'),
            ),
          ],
        ),
      ),
      );
    } finally {
      apiKeyCtrl.dispose();
      dbUrlCtrl.dispose();
      deviceIdCtrl.dispose();
    }
  }

  @override
  Widget build(BuildContext context) {
    final auth = ref.watch(authControllerProvider);
    final configured = ref.watch(
      appPreferencesProvider.select((p) => p.firebaseConfig.isConfigured),
    );

    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Scaffold(
      body: Stack(
        fit: StackFit.expand,
        children: [
          IgnorePointer(
            child: Center(
              child: Opacity(
                opacity: isDark ? 0.065 : 0.085,
                child: FractionallySizedBox(
                  widthFactor: 0.72,
                  heightFactor: 0.72,
                  child: Image.asset(
                    AppConfig.emblemAssetPath,
                    fit: BoxFit.contain,
                    errorBuilder: (_, _, _) => const SizedBox.shrink(),
                  ),
                ),
              ),
            ),
          ),
          SafeArea(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final isWide = constraints.maxWidth >= 820;
                return Center(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(AppSpacing.md),
                    child: ConstrainedBox(
                      constraints: BoxConstraints(maxWidth: isWide ? 880 : 440),
                      child: isWide
                          ? Row(
                              crossAxisAlignment: CrossAxisAlignment.center,
                              children: [
                                Expanded(child: _buildBrandHero(context)),
                                const SizedBox(width: AppSpacing.lg),
                                Expanded(
                                  child: _buildFormCard(context, auth, configured),
                                ),
                              ],
                            )
                          : Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                _buildBrandHero(context, compact: true),
                                const SizedBox(height: AppSpacing.md),
                                _buildFormCard(context, auth, configured),
                              ],
                            ),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBrandHero(BuildContext context, {bool compact = false}) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      width: double.infinity,
      padding: EdgeInsets.all(compact ? 16 : 28),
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
        crossAxisAlignment: compact
            ? CrossAxisAlignment.center
            : CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisSize: compact ? MainAxisSize.min : MainAxisSize.max,
            children: [
              Container(
                width: compact ? 52 : 76,
                height: compact ? 52 : 76,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: AppColors.gold.withValues(alpha: 0.75),
                    width: 2,
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: AppColors.running.withValues(alpha: 0.25),
                      blurRadius: 14,
                    ),
                  ],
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
                        size: 28,
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Flexible(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      AppConfig.appName,
                      style: Theme.of(context).textTheme.titleLarge
                          ?.copyWith(fontWeight: FontWeight.w900),
                    ),
                    Text(
                      'Developed by ${AppConfig.developerName}',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: AppColors.cyan,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (!compact) ...[
            const SizedBox(height: 18),
            Text(
              'Real-time five-stage IoT monitoring & safety-interlocked control console for chemistry exhibition demonstrations.',
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                height: 1.45,
                color: Theme.of(context).colorScheme.onSurface
                    .withValues(alpha: 0.82),
              ),
            ),
            const SizedBox(height: 16),
            Text(
              '${AppConfig.departmentName}\n${AppConfig.courseSemester}\n${AppConfig.collegeName}',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                height: 1.5,
                color: Theme.of(context).colorScheme.onSurface
                    .withValues(alpha: 0.72),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildFormCard(BuildContext context, AuthState auth, bool configured) {
    return SectionCard(
      padding: const EdgeInsets.all(20),
      child: Form(
        key: _formKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Cloud Sign In',
              style: Theme.of(context).textTheme.titleLarge
                  ?.copyWith(fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 4),
            Text(
              'Sign in with your authorized account to monitor and control remotely.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            if (!configured) ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: AppColors.cyan.withValues(alpha: 0.10),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: AppColors.cyan.withValues(alpha: 0.35),
                  ),
                ),
                child: Row(
                  children: [
                    const Icon(
                      Icons.wifi_rounded,
                      color: AppColors.cyan,
                      size: 18,
                    ),
                    const SizedBox(width: 8),
                    const Expanded(
                      child: Text(
                        AppConfig.showFirebaseConfigUi
                            ? 'Cloud service is not configured yet.'
                            : 'Cloud login unavailable in this build. Use Local Wi-Fi Mode below.',
                        style: TextStyle(
                          fontSize: 12,
                          color: AppColors.cyan,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    if (AppConfig.showFirebaseConfigUi)
                      TextButton(
                        onPressed: _openFirebaseConfigDialog,
                        style: TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          minimumSize: Size.zero,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        child: const Text('Configure'),
                      ),
                  ],
                ),
              ),
            ],
            if (auth.errorMessage != null) ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: AppColors.emergency.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: AppColors.emergency.withValues(alpha: 0.45),
                  ),
                ),
                child: Text(
                  auth.errorMessage!,
                  style: const TextStyle(
                    fontSize: 12,
                    color: AppColors.emergency,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
            const SizedBox(height: 14),
            TextFormField(
              controller: _emailCtrl,
              keyboardType: TextInputType.emailAddress,
              autofillHints: const [AutofillHints.email],
              decoration: const InputDecoration(
                labelText: 'Email',
                prefixIcon: Icon(Icons.email_outlined),
              ),
              validator: (v) {
                final val = (v ?? '').trim();
                if (val.isEmpty || !val.contains('@')) {
                  return 'Enter a valid email address';
                }
                return null;
              },
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _passwordCtrl,
              obscureText: _obscure,
              autofillHints: const [AutofillHints.password],
              decoration: InputDecoration(
                labelText: 'Password',
                prefixIcon: const Icon(Icons.lock_outline_rounded),
                suffixIcon: IconButton(
                  onPressed: () => setState(() => _obscure = !_obscure),
                  icon: Icon(
                    _obscure
                        ? Icons.visibility_outlined
                        : Icons.visibility_off_outlined,
                  ),
                  tooltip: _obscure ? 'Show password' : 'Hide password',
                ),
              ),
              onFieldSubmitted: (_) => _submit(),
              validator: (v) {
                if ((v ?? '').isEmpty) return 'Enter your password';
                return null;
              },
            ),
            const SizedBox(height: 6),
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                TextButton(
                  onPressed: _openResetPassword,
                  child: const Text('Forgot password?'),
                ),
                if (AppConfig.showFirebaseConfigUi)
                  TextButton(
                    onPressed: _openFirebaseConfigDialog,
                    child: const Text('Cloud settings'),
                  ),
              ],
            ),
            const SizedBox(height: 6),
            FilledButton.icon(
              onPressed: auth.isLoading ? null : _submit,
              icon: auth.isLoading
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.login_rounded),
              label: Text(auth.isLoading ? 'Signing in...' : 'Sign In'),
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(46),
              ),
            ),
            const SizedBox(height: 10),
            const Divider(),
            const SizedBox(height: 10),
            OutlinedButton.icon(
              key: const Key('continue_local_mode_button'),
              onPressed: () =>
                  ref.read(authControllerProvider.notifier).enterLocalMode(),
              icon: const Icon(Icons.wifi_rounded, color: AppColors.cyan),
              label: const Text('Continue in Local Wi-Fi Mode'),
              style: OutlinedButton.styleFrom(
                minimumSize: const Size.fromHeight(44),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
