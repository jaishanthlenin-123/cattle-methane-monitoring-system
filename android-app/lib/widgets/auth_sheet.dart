import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../services/telemetry_provider.dart';
import '../theme/app_theme.dart';
import 'status_badge.dart';

/// Opens a clean Material 3 modal bottom sheet for Firebase Email/Password sign-in
/// or account/role inspection. Public telemetry remains readable when signed out.
Future<void> showAuthBottomSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    backgroundColor: AppTheme.cardSurface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (_) => const _AuthSheetContent(),
  );
}

class _AuthSheetContent extends StatefulWidget {
  const _AuthSheetContent();

  @override
  State<_AuthSheetContent> createState() => _AuthSheetContentState();
}

class _AuthSheetContentState extends State<_AuthSheetContent> {
  final _emailCtrl = TextEditingController();
  final _passwordCtrl = TextEditingController();
  String? _formError;
  bool _obscurePassword = true;

  @override
  void dispose() {
    _emailCtrl.dispose();
    _passwordCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final email = _emailCtrl.text.trim();
    final pass = _passwordCtrl.text;
    if (email.isEmpty || pass.isEmpty) {
      setState(() => _formError = 'Enter both email and password.');
      return;
    }
    setState(() => _formError = null);

    final err = await context.read<TelemetryProvider>().signIn(
          email: email,
          password: pass,
        );
    if (!mounted) return;
    if (err != null) {
      setState(() => _formError = err);
    } else {
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<TelemetryProvider>();
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;

    return Padding(
      padding: EdgeInsets.fromLTRB(20, 4, 20, bottomInset + 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.verified_user_outlined,
                  color: AppTheme.primaryGreen),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  'Researcher & Admin Account',
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                    color: AppTheme.textCharcoal,
                  ),
                ),
              ),
              StatusBadge(
                label: provider.isSignedIn
                    ? (provider.userRole ?? 'Signed In')
                    : 'Public Read-Only',
                color: provider.isSignedIn
                    ? AppTheme.statusLive
                    : AppTheme.textMuted,
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (provider.isSignedIn) ...[
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: AppTheme.backgroundNeutral,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: AppTheme.borderSubtle),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    provider.authEmail ?? 'Authenticated User',
                    style: const TextStyle(
                      fontWeight: FontWeight.w700,
                      color: AppTheme.textCharcoal,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Role: ${provider.userRole ?? 'Unassigned (read-only)'}',
                    style: const TextStyle(
                      fontSize: 12.5,
                      color: AppTheme.textMuted,
                    ),
                  ),
                  if (provider.authUid != null) ...[
                    const SizedBox(height: 2),
                    Text(
                      'UID: ${provider.authUid}',
                      style: const TextStyle(
                        fontSize: 11,
                        color: AppTheme.textMuted,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: provider.authBusy
                    ? null
                    : () async {
                        await provider.signOut();
                        if (context.mounted) Navigator.of(context).pop();
                      },
                icon: const Icon(Icons.logout_rounded),
                label: const Text('Sign Out'),
              ),
            ),
          ] else ...[
            const Text(
              'Public telemetry monitoring works without signing in. Sign in with Firebase Email/Password to unlock assigned device discovery and authorized calibration controls.',
              style: TextStyle(
                fontSize: 12.5,
                color: AppTheme.textMuted,
                height: 1.4,
              ),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: _emailCtrl,
              keyboardType: TextInputType.emailAddress,
              textInputAction: TextInputAction.next,
              decoration: const InputDecoration(
                labelText: 'Email',
                prefixIcon: Icon(Icons.email_outlined),
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _passwordCtrl,
              obscureText: _obscurePassword,
              textInputAction: TextInputAction.done,
              onSubmitted: (_) => _submit(),
              decoration: InputDecoration(
                labelText: 'Password',
                prefixIcon: const Icon(Icons.lock_outline),
                border: const OutlineInputBorder(),
                suffixIcon: IconButton(
                  icon: Icon(
                    _obscurePassword
                        ? Icons.visibility_outlined
                        : Icons.visibility_off_outlined,
                  ),
                  onPressed: () =>
                      setState(() => _obscurePassword = !_obscurePassword),
                ),
              ),
            ),
            if (_formError != null) ...[
              const SizedBox(height: 10),
              Text(
                _formError!,
                style: const TextStyle(
                  color: AppTheme.statusOffline,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton.icon(
                onPressed: provider.authBusy ? null : _submit,
                icon: const Icon(Icons.login_rounded),
                label: Text(provider.authBusy ? 'Signing In...' : 'Sign In'),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
