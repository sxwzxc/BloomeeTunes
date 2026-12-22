import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:Bloomee/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

class SnackbarService {
  static final GlobalKey<ScaffoldMessengerState> messengerKey =
      GlobalKey<ScaffoldMessengerState>();

  static Future<void> copyText(BuildContext context, String text) async {
    if (text.trim().isEmpty) return;
    try {
      await Clipboard.setData(ClipboardData(text: text));
    } on PlatformException catch (error) {
      debugPrint('Could not write to clipboard: ${error.code}');
      return;
    }
    if (context.mounted) {
      showMessage(AppLocalizations.of(context)!.snackbarCopiedToClipboard);
    }
  }

  static void showMessage(
    String message, {
    SnackBarAction? action,
    Duration duration = const Duration(seconds: 2),
    bool loading = false,
  }) {
    // If there's no ScaffoldMessenger available (e.g., in background service)
    // avoid throwing. Log and return early so background code doesn't crash.
    final messenger = messengerKey.currentState;
    if (messenger == null) {
      // Can't show snackbar right now; log and return.
      // UI layer can observe error streams and surface messages when ready.
      // ignore: avoid_print
      print(
          'SnackbarService: messengerKey.currentState is null, skipping snackbar: $message');
      return;
    }

    final colors = AppTheme.colorsOf(messenger.context);
    messenger.removeCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        content: loading
            ? Row(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Flexible(child: Text(message)),
                  Padding(
                    padding: const EdgeInsets.only(left: 10),
                    child: SizedBox(
                      height: 20,
                      width: 20,
                      child: CircularProgressIndicator(
                        valueColor:
                            AlwaysStoppedAnimation<Color>(colors.primary),
                      ),
                    ),
                  ),
                ],
              )
            : Text(message),
        duration: loading ? const Duration(minutes: 1) : duration,
        showCloseIcon: false,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(5),
        ),
        elevation: 0,
        action: action,
      ),
    );
  }
}
