import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../desktop/platform.dart';
import '../l10n/tx.dart';
import '../mobile/widgets/pill_button.dart';

/// Continue with Google, as a soft pill the width of the form; it keeps its
/// label and shows a small spinner while the sign-in runs.
class GoogleSignInButton extends StatelessWidget {
  const GoogleSignInButton({
    required this.onPressed,
    this.loading = false,
    this.enabled = true,
    super.key,
  });

  final VoidCallback? onPressed;
  final bool loading;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    // Google's sign-in SDK has no Windows version; the same account works
    // with its e-mail and a password (set once via "Forgot password").
    if (isDesktop) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Text(
          tx('Google sign-in is not available on the PC. Signed up with Google? Use "Forgot password" with your Google e-mail to set a password, then sign in here with it; your lists sync as usual.'),
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.bodySmall,
        ),
      );
    }
    return SizedBox(
        width: double.infinity,
        child: PillButton(
          height: 50,
          busy: loading,
          icon: PhosphorIcons.googleLogo(),
          label: tr('continue_with_google'),
          onPressed: enabled ? onPressed : null,
        ),
      );
  }
}
