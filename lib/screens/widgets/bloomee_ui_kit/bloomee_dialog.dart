import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:Bloomee/core/theme/astertune_theme.dart';
import 'package:Bloomee/utils/load_image.dart';
import 'package:flutter/material.dart';

/// Bloomee-branded dialog surface.
///
/// Uses the active app palette on an opaque raised surface.
/// All app dialogs, alerts, confirmation sheets, and popups should use this
/// as their root surface so the UI feels cohesive.
///
/// ```dart
/// showBloomeeDialog(
///   context: context,
///   title: 'Delete track?',
///   subtitle: 'This cannot be undone.',
///   actions: [
///     BloomeeDialogAction.text('Cancel'),
///     BloomeeDialogAction.filled('Delete', isDestructive: true, onPressed: () {}),
///   ],
/// );
/// ```
class BloomeeDialogAction {
  final String label;
  final VoidCallback? onPressed;
  final bool isDestructive;
  final bool isFilled;

  const BloomeeDialogAction.text(
    this.label, {
    this.onPressed,
    this.isDestructive = false,
  }) : isFilled = false;

  const BloomeeDialogAction.filled(
    this.label, {
    this.onPressed,
    this.isDestructive = false,
  }) : isFilled = true;
}

/// Display the standard Bloomee dialog.
Future<T?> showBloomeeDialog<T>({
  required BuildContext context,
  required String title,
  String? subtitle,
  Widget? body,
  IconData? icon,
  List<BloomeeDialogAction>? actions,
  bool barrierDismissible = true,
}) {
  return showDialog<T>(
    context: context,
    barrierDismissible: barrierDismissible,
    barrierColor: Theme.of(context).dialogTheme.barrierColor ?? Colors.black54,
    builder: (_) => BloomeeDialogSurface(
      title: title,
      subtitle: subtitle,
      body: body,
      icon: icon,
      actions: actions,
    ),
  );
}

/// The dialog surface widget. Can be used directly as a dialog builder return
/// value for dialogs that manage their own state (e.g., Smart Replace).
class BloomeeDialogSurface extends StatelessWidget {
  final String title;
  final String? subtitle;
  final Widget? body;
  final IconData? icon;
  final List<BloomeeDialogAction>? actions;

  const BloomeeDialogSurface({
    super.key,
    required this.title,
    this.subtitle,
    this.body,
    this.icon,
    this.actions,
  });

  @override
  Widget build(BuildContext context) {
    final colors = AppTheme.colorsOf(context);
    final mq = MediaQuery.of(context).size;
    final maxW = mq.width > 560 ? 480.0 : mq.width * 0.9;

    return Dialog(
      backgroundColor: colors.surfaceContainerHigh,
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AsterTuneTheme.dialogRadius),
        side: BorderSide(color: colors.outlineVariant),
      ),
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxW),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _header(colors),
            if (body != null)
              Flexible(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                  child: body!,
                ),
              ),
            if (actions != null && actions!.isNotEmpty) _actionBar(context),
          ],
        ),
      ),
    );
  }

  Widget _header(ColorScheme colors) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (icon != null) ...[
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: colors.primary.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(icon, color: colors.primary, size: 20),
            ),
            const SizedBox(width: 14),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: Default_Theme.secondoryTextStyleMedium.merge(
                    TextStyle(
                      color: colors.onSurface,
                      fontSize: 17,
                      height: 1.3,
                    ),
                  ),
                ),
                if (subtitle != null) ...[
                  const SizedBox(height: 6),
                  Text(
                    subtitle!,
                    style: TextStyle(
                      color: colors.onSurfaceVariant,
                      fontSize: 13,
                      height: 1.4,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _actionBar(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 14),
      child: OverflowBar(
        alignment: MainAxisAlignment.end,
        overflowAlignment: OverflowBarAlignment.end,
        spacing: 8,
        overflowSpacing: 8,
        children: [
          for (final action in actions!) _buildAction(context, action),
        ],
      ),
    );
  }

  Widget _buildAction(BuildContext context, BloomeeDialogAction action) {
    final colors = AppTheme.colorsOf(context);
    final color = action.isDestructive ? colors.error : colors.primary;

    if (action.isFilled) {
      final theme = Theme.of(context).extension<AsterTuneTheme>();
      final gradient = theme != null &&
          theme.isDark &&
          !action.isDestructive &&
          !MediaQuery.highContrastOf(context);
      final radius = BorderRadius.circular(12);
      final button = TextButton(
        onPressed: () {
          Navigator.of(context).pop();
          action.onPressed?.call();
        },
        style: TextButton.styleFrom(
          backgroundColor: gradient ? Colors.transparent : color,
          minimumSize: const Size(48, 48),
          foregroundColor:
              action.isDestructive ? colors.onError : colors.onPrimary,
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
          shape: RoundedRectangleBorder(borderRadius: radius),
          textStyle: const TextStyle(
            fontWeight: FontWeight.w700,
            fontSize: 14,
          ),
        ),
        child: Text(action.label),
      );
      if (!gradient) return button;
      return Material(
        type: MaterialType.transparency,
        child: Ink(
          decoration: BoxDecoration(
            borderRadius: radius,
            gradient: theme.accent,
            boxShadow: [theme.accentGlow],
          ),
          child: button,
        ),
      );
    }

    return TextButton(
      onPressed: () {
        Navigator.of(context).pop();
        action.onPressed?.call();
      },
      style: TextButton.styleFrom(
        minimumSize: const Size(48, 48),
        foregroundColor:
            action.isDestructive ? colors.error : colors.onSurfaceVariant,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        textStyle: const TextStyle(
          fontWeight: FontWeight.w600,
          fontSize: 14,
        ),
      ),
      child: Text(action.label),
    );
  }
}

/// A Bloomee-styled list-tile for use inside dialog bodies.
///
/// Shows a leading thumbnail/icon, title, subtitle, and an optional trailing
/// widget. Used for candidate lists (Smart Replace, search picks, etc.).
class BloomeeDialogTile extends StatelessWidget {
  final String title;
  final String? subtitle;
  final String? imageUrl;
  final IconData? leadingIcon;
  final Widget? trailing;
  final VoidCallback? onTap;
  final bool selected;

  const BloomeeDialogTile({
    super.key,
    required this.title,
    this.subtitle,
    this.imageUrl,
    this.leadingIcon,
    this.trailing,
    this.onTap,
    this.selected = false,
  });

  @override
  Widget build(BuildContext context) {
    final colors = AppTheme.colorsOf(context);
    final theme = Theme.of(context).extension<AsterTuneTheme>();
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        splashColor: AppTheme.colorsOf(context).primary.withValues(alpha: 0.08),
        highlightColor:
            AppTheme.colorsOf(context).primary.withValues(alpha: 0.04),
        child: AnimatedContainer(
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : const Duration(milliseconds: 150),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: selected
                ? theme?.selectionFill ?? colors.primary.withValues(alpha: .08)
                : colors.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: selected
                  ? theme?.selectionEdge ??
                      colors.primary.withValues(alpha: .35)
                  : colors.outlineVariant,
            ),
          ),
          child: Row(
            children: [
              _leading(colors),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: AppTheme.colorsOf(context).onSurface,
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (subtitle != null) ...[
                      const SizedBox(height: 3),
                      Text(
                        subtitle!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: colors.onSurfaceVariant,
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (trailing != null) ...[
                const SizedBox(width: 8),
                trailing!,
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _leading(ColorScheme colors) {
    if (imageUrl != null && imageUrl!.isNotEmpty) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(10),
        child: SizedBox(
          width: 44,
          height: 44,
          child: LoadImageCached(
            imageUrl: imageUrl!,
            fit: BoxFit.cover,
            width: 44,
            height: 44,
          ),
        ),
      );
    }

    return Container(
      width: 44,
      height: 44,
      decoration: BoxDecoration(
        color: colors.primary.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Icon(
        leadingIcon ?? Icons.music_note_rounded,
        color: colors.primary,
        size: 20,
      ),
    );
  }
}

/// A small pill badge (e.g., "Best match", "79%").
class BloomeeDialogBadge extends StatelessWidget {
  final String label;
  final Color? color;

  const BloomeeDialogBadge(this.label, {super.key, this.color});

  @override
  Widget build(BuildContext context) {
    final c = color ?? AppTheme.colorsOf(context).primary;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: c.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: c,
          fontSize: 11,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}
