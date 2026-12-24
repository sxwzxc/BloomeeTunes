import 'package:Bloomee/core/theme/app_theme.dart';
import 'package:Bloomee/screens/widgets/interaction_sheet.dart';
import 'package:Bloomee/core/theme/astertune_theme.dart';
import 'package:Bloomee/screens/screen/home_views/setting_views/custom_switch.dart';
import 'package:Bloomee/screens/widgets/astertune_surface.dart';
import 'package:Bloomee/screens/widgets/scroll_edge.dart';
import 'package:flutter/material.dart';

import 'settings_pane.dart';

export 'settings_pane.dart';

class SettingSectionHeader extends StatelessWidget {
  final String label;
  const SettingSectionHeader({required this.label, super.key});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(left: 4, bottom: 12),
      child: Text(
        label.toUpperCase(),
        style: Default_Theme.secondoryTextStyleMedium.copyWith(
          color: AppTheme.colorsOf(context).onSurfaceVariant,
          fontSize: 12,
          fontWeight: FontWeight.w700,
          letterSpacing: 1.5,
        ),
      ),
    );
  }
}

class SettingCard extends StatelessWidget {
  final List<Widget> children;
  const SettingCard({required this.children, super.key});

  @override
  Widget build(BuildContext context) {
    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: children,
    );
    if (SettingsPane.maybeOf(context) != null) {
      final colors = AppTheme.colorsOf(context);
      return Material(
        color: colors.surfaceContainerLow,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(8),
          side: BorderSide(color: colors.outlineVariant),
        ),
        clipBehavior: Clip.antiAlias,
        child: content,
      );
    }
    final appearance = Theme.of(context).extension<AsterTuneTheme>();
    if (appearance != null) {
      return AsterTuneGlassPanel(
        glass: appearance.card,
        radius: AsterTuneTheme.cardRadius,
        shadow: appearance.cardShadow,
        // The background wash is static; filtering each scrolling card adds
        // work without revealing any moving content behind it.
        blur: false,
        child: content,
      );
    }
    return Container(
      decoration: BoxDecoration(
        color: AppTheme.colorsOf(context).surfaceContainerLow,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: AppTheme.colorsOf(context).outlineVariant,
          width: 1,
        ),
      ),
      child: Material(type: MaterialType.transparency, child: content),
    );
  }
}

class SettingDivider extends StatelessWidget {
  const SettingDivider({super.key});
  @override
  Widget build(BuildContext context) => Divider(
        height: 1,
        indent: 16,
        endIndent: 16,
        color: AppTheme.colorsOf(context).outlineVariant,
      );
}

class SettingIconBox extends StatelessWidget {
  final IconData icon;
  final Color? color;
  const SettingIconBox({required this.icon, this.color, super.key});

  @override
  Widget build(BuildContext context) {
    final colors = AppTheme.colorsOf(context);
    final appearance = Theme.of(context).extension<AsterTuneTheme>();
    return Container(
      width: 40,
      height: 40,
      decoration: BoxDecoration(
        color: appearance?.selectionFill ??
            colors.onSurfaceVariant.withValues(alpha: .05),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: appearance?.selectionEdge ??
              colors.onSurfaceVariant.withValues(alpha: .05),
        ),
      ),
      child: Center(
        child: Icon(
          icon,
          size: 20,
          color: color ?? colors.onSurfaceVariant,
        ),
      ),
    );
  }
}

class SettingControlHeader extends StatelessWidget {
  const SettingControlHeader({
    super.key,
    required this.title,
    this.icon,
    this.subtitle,
    this.trailing,
    this.compact = false,
  });

  final String title;
  final IconData? icon;
  final String? subtitle;
  final Widget? trailing;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        if (icon != null) ...[
          SettingIconBox(icon: icon!),
          const SizedBox(width: 14),
        ],
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                title,
                style: Default_Theme.secondoryTextStyleMedium.copyWith(
                  fontSize: compact ? 14 : 16,
                  fontWeight: FontWeight.w600,
                  color: AppTheme.colorsOf(context).onSurface,
                ),
              ),
              if (subtitle != null && subtitle!.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(
                  subtitle!,
                  style: Default_Theme.secondoryTextStyle.copyWith(
                    color: AppTheme.colorsOf(context).onSurfaceVariant,
                    fontSize: 13,
                  ),
                ),
              ],
            ],
          ),
        ),
        if (trailing != null) ...[const SizedBox(width: 12), trailing!],
      ],
    );
  }
}

class SettingToggleTile extends StatefulWidget {
  final IconData icon;
  final String title;
  final String? subtitle;
  final bool value;
  final ValueChanged<bool>? onChanged;
  final bool optimistic;

  const SettingToggleTile({
    required this.icon,
    required this.title,
    this.subtitle,
    required this.value,
    required this.onChanged,
    this.optimistic = true,
    super.key,
  });

  @override
  State<SettingToggleTile> createState() => _SettingToggleTileState();
}

class _SettingToggleTileState extends State<SettingToggleTile> {
  late bool _currentValue;

  @override
  void initState() {
    super.initState();
    _currentValue = widget.value;
  }

  @override
  void didUpdateWidget(SettingToggleTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.value != widget.value) {
      _currentValue = widget.value;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: MergeSemantics(
        child: SettingControlHeader(
          icon: widget.icon,
          title: widget.title,
          subtitle: widget.subtitle,
          trailing: BloomeeSwitch(
            value: widget.optimistic ? _currentValue : widget.value,
            optimistic: widget.optimistic,
            onChanged: widget.onChanged == null
                ? null
                : () {
                    final next =
                        !(widget.optimistic ? _currentValue : widget.value);
                    if (widget.optimistic) _currentValue = next;
                    widget.onChanged!(next);
                  },
          ),
        ),
      ),
    );
  }
}

class SettingNavTile extends StatelessWidget {
  final IconData icon;
  final String title;
  final String? subtitle;
  final String? badge;
  final VoidCallback onTap;
  final bool roundBottom;

  const SettingNavTile({
    required this.icon,
    required this.title,
    this.subtitle,
    required this.onTap,
    this.badge,
    this.roundBottom = false,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: roundBottom
            ? const BorderRadius.vertical(bottom: Radius.circular(20))
            : BorderRadius.circular(20),
        highlightColor:
            AppTheme.colorsOf(context).onSurfaceVariant.withValues(alpha: 0.05),
        splashColor:
            AppTheme.colorsOf(context).onSurfaceVariant.withValues(alpha: 0.05),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
          child: Row(
            children: [
              SettingIconBox(icon: icon),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min, // Layout Performance Fix
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: Default_Theme.secondoryTextStyleMedium.copyWith(
                        color: AppTheme.colorsOf(context).onSurfaceVariant,
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        letterSpacing: -0.2,
                      ),
                    ),
                    if (subtitle case final details?) ...[
                      const SizedBox(height: 4),
                      Text(
                        details,
                        style: Default_Theme.secondoryTextStyle.copyWith(
                          color: AppTheme.colorsOf(context).onSurfaceVariant,
                          fontSize: 13,
                          fontWeight: FontWeight.w400,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (badge != null) ...[
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: AppTheme.colorsOf(context)
                        .primary
                        .withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(
                      color: AppTheme.colorsOf(context)
                          .primary
                          .withValues(alpha: 0.5),
                      width: 1,
                    ),
                  ),
                  child: Text(
                    badge!,
                    style: Default_Theme.secondoryTextStyle.copyWith(
                      color: AppTheme.colorsOf(context).primary,
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
              ],
              Icon(Icons.chevron_right_rounded,
                  color: AppTheme.colorsOf(context)
                      .onSurfaceVariant
                      .withValues(alpha: 0.4),
                  size: 22),
            ],
          ),
        ),
      ),
    );
  }
}

class SettingRadioTile<T> extends StatelessWidget {
  final String title;
  final String subtitle;
  final T value;
  final T groupValue;
  final ValueChanged<T?> onChanged;

  const SettingRadioTile({
    required this.title,
    required this.subtitle,
    required this.value,
    required this.groupValue,
    required this.onChanged,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    final isSelected = value == groupValue;

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: () => onChanged(value),
        borderRadius: BorderRadius.circular(20),
        highlightColor:
            AppTheme.colorsOf(context).onSurfaceVariant.withValues(alpha: 0.05),
        splashColor:
            AppTheme.colorsOf(context).onSurfaceVariant.withValues(alpha: 0.05),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          child: Row(
            children: [
              Container(
                width: 22,
                height: 22,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: isSelected
                        ? AppTheme.colorsOf(context).primary
                        : AppTheme.colorsOf(context)
                            .onSurfaceVariant
                            .withValues(alpha: 0.3),
                    width: 2,
                  ),
                ),
                child: isSelected
                    ? Center(
                        child: Container(
                          width: 10,
                          height: 10,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: AppTheme.colorsOf(context).primary,
                          ),
                        ),
                      )
                    : null,
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min, // Layout Performance Fix
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: Default_Theme.secondoryTextStyleMedium.copyWith(
                        color: isSelected
                            ? AppTheme.colorsOf(context).onSurfaceVariant
                            : AppTheme.colorsOf(context).onSurfaceVariant,
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        letterSpacing: -0.2,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: Default_Theme.secondoryTextStyle.copyWith(
                        color: AppTheme.colorsOf(context).onSurfaceVariant,
                        fontSize: 12,
                        fontWeight: FontWeight.w400,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class SettingQualityChip extends StatelessWidget {
  final String label;
  final bool isSelected;
  final VoidCallback onTap;

  const SettingQualityChip({
    required this.label,
    required this.isSelected,
    required this.onTap,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        splashColor: AppTheme.colorsOf(context).primary.withValues(alpha: 0.1),
        highlightColor:
            AppTheme.colorsOf(context).primary.withValues(alpha: 0.05),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeInOut,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          decoration: BoxDecoration(
            color: isSelected
                ? AppTheme.colorsOf(context).primary.withValues(alpha: 0.15)
                : AppTheme.colorsOf(context)
                    .onSurfaceVariant
                    .withValues(alpha: 0.04),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: isSelected
                  ? AppTheme.colorsOf(context).primary.withValues(alpha: 0.5)
                  : AppTheme.colorsOf(context)
                      .onSurfaceVariant
                      .withValues(alpha: 0.05),
              width: 1.5,
            ),
          ),
          child: Text(
            label,
            style: Default_Theme.secondoryTextStyleMedium.copyWith(
              color: isSelected
                  ? AppTheme.colorsOf(context).primary
                  : AppTheme.colorsOf(context).onSurfaceVariant,
              fontSize: 13,
              fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
            ),
          ),
        ),
      ),
    );
  }
}

class SettingQualityChipRow extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final List<String> options;
  final String selected;
  final ValueChanged<String> onSelected;

  const SettingQualityChipRow({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.options,
    required this.selected,
    required this.onSelected,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
      child: Column(
        mainAxisSize: MainAxisSize.min, // Layout Performance Fix
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              SettingIconBox(icon: icon),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: Default_Theme.secondoryTextStyleMedium.copyWith(
                        color: AppTheme.colorsOf(context).onSurfaceVariant,
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        letterSpacing: -0.2,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      subtitle,
                      style: Default_Theme.secondoryTextStyle.copyWith(
                        color: AppTheme.colorsOf(context).onSurfaceVariant,
                        fontSize: 13,
                        fontWeight: FontWeight.w400,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: options
                .map((opt) => SettingQualityChip(
                      label: opt,
                      isSelected: opt == selected,
                      onTap: () => onSelected(opt),
                    ))
                .toList(),
          ),
        ],
      ),
    );
  }
}

class SettingDestructiveTile extends StatelessWidget {
  final IconData icon;
  final String title;
  final String? subtitle;
  final VoidCallback? onTap;

  const SettingDestructiveTile({
    required this.icon,
    required this.title,
    this.subtitle,
    required this.onTap,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(20),
        highlightColor:
            AppTheme.colorsOf(context).error.withValues(alpha: 0.05),
        splashColor: AppTheme.colorsOf(context).error.withValues(alpha: 0.05),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
          child: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color:
                      AppTheme.colorsOf(context).error.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: AppTheme.colorsOf(context)
                        .error
                        .withValues(alpha: 0.15),
                  ),
                ),
                child: Center(
                  child: Icon(icon,
                      size: 20,
                      color: AppTheme.colorsOf(context)
                          .error
                          .withValues(alpha: 0.7)),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min, // Layout Performance Fix
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: Default_Theme.secondoryTextStyleMedium.copyWith(
                        color: AppTheme.colorsOf(context).error,
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        letterSpacing: 0,
                      ),
                    ),
                    if (subtitle case final details?) ...[
                      const SizedBox(height: 4),
                      Text(
                        details,
                        style: Default_Theme.secondoryTextStyle.copyWith(
                          color: AppTheme.colorsOf(context).error,
                          fontSize: 13,
                          fontWeight: FontWeight.w400,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              Icon(Icons.chevron_right_rounded,
                  color:
                      AppTheme.colorsOf(context).error.withValues(alpha: 0.3),
                  size: 22),
            ],
          ),
        ),
      ),
    );
  }
}

class SettingInfoText extends StatelessWidget {
  final String text;
  final Color? color;
  const SettingInfoText({required this.text, this.color, super.key});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      child: Text(
        text,
        style: Default_Theme.secondoryTextStyle.copyWith(
          color: color ?? AppTheme.colorsOf(context).onSurfaceVariant,
          fontSize: 13,
          height: 1.5,
        ),
      ),
    );
  }
}

class SettingTextFieldTile extends StatelessWidget {
  final String label;
  final TextEditingController controller;
  final TextInputType? keyboardType;
  const SettingTextFieldTile({
    required this.label,
    required this.controller,
    this.keyboardType,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      child: TextField(
        controller: controller,
        keyboardType: keyboardType,
        style: TextStyle(
          color: AppTheme.colorsOf(context).onSurfaceVariant,
          fontSize: 15,
          fontWeight: FontWeight.w500,
        ),
        decoration: InputDecoration(
          labelText: label,
          labelStyle: TextStyle(
            color: AppTheme.colorsOf(context).onSurfaceVariant,
            fontSize: 13,
          ),
          enabledBorder: UnderlineInputBorder(
            borderSide: BorderSide(
                color: AppTheme.colorsOf(context)
                    .onSurfaceVariant
                    .withValues(alpha: 0.2)),
          ),
          focusedBorder: UnderlineInputBorder(
            borderSide: BorderSide(color: AppTheme.colorsOf(context).primary),
          ),
        ),
      ),
    );
  }
}

class SettingDropdownItem<T> {
  final T value;
  final String label;
  final String? description;
  final IconData? icon;

  const SettingDropdownItem({
    required this.value,
    required this.label,
    this.description,
    this.icon,
  });
}

class SettingDropdownTile<T> extends StatelessWidget {
  final IconData icon;
  final String title;
  final String? subtitle;
  final T value;
  final List<SettingDropdownItem<T>> items;
  final ValueChanged<T?>? onChanged;

  const SettingDropdownTile({
    required this.icon,
    required this.title,
    this.subtitle,
    required this.value,
    required this.items,
    required this.onChanged,
    super.key,
  });

  String _selectedLabel() {
    for (final item in items) {
      if (item.value == value) return item.label;
    }
    return '';
  }

  Future<void> _openSelector(BuildContext context) async {
    if (SettingsPane.maybeOf(context) != null) {
      final selected = await showDialog<T>(
        context: context,
        builder: (dialogContext) => SimpleDialog(
          title: Text(title),
          children: [
            for (final item in items)
              Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
                child: _DropdownOption(
                  item: item,
                  isSelected: item.value == value,
                  onTap: () => Navigator.of(dialogContext).pop(item.value),
                ),
              ),
          ],
        ),
      );
      if (context.mounted && selected != null && selected != value) {
        onChanged?.call(selected);
      }
      return;
    }
    final selected = await showInteractionSheet<T>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      useSafeArea: true,
      constraints: const BoxConstraints(maxWidth: kSettingsContentMaxWidth),
      builder: (sheetContext) => _DropdownBottomSheet<T>(
        title: title,
        items: items,
        currentValue: value,
        onSelected: (selected) => Navigator.of(sheetContext).pop(selected),
      ),
    );
    if (context.mounted && selected != null && selected != value) {
      onChanged?.call(selected);
    }
  }

  @override
  Widget build(BuildContext context) {
    final embedded = SettingsPane.maybeOf(context) != null;
    final selected = _selectedLabel();
    final details = subtitle;
    final summary = !embedded || details == null || details == selected
        ? selected
        : '$details\n$selected';
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onChanged == null ? null : () => _openSelector(context),
        borderRadius: BorderRadius.circular(20),
        highlightColor:
            AppTheme.colorsOf(context).onSurfaceVariant.withValues(alpha: 0.05),
        splashColor:
            AppTheme.colorsOf(context).onSurfaceVariant.withValues(alpha: 0.05),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
          child: embedded || subtitle == null
              ? SettingControlHeader(
                  icon: icon,
                  title: title,
                  subtitle: summary,
                  trailing: Icon(
                    Icons.unfold_more_rounded,
                    size: 20,
                    color: AppTheme.colorsOf(context)
                        .onSurfaceVariant
                        .withValues(alpha: 0.60),
                  ),
                )
              : Row(
                  children: [
                    SettingIconBox(icon: icon),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        mainAxisSize:
                            MainAxisSize.min, // Layout Performance Fix
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            title,
                            style:
                                Default_Theme.secondoryTextStyleMedium.copyWith(
                              color:
                                  AppTheme.colorsOf(context).onSurfaceVariant,
                              fontSize: 16,
                              fontWeight: FontWeight.w600,
                              letterSpacing: -0.2,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            subtitle!,
                            style: Default_Theme.secondoryTextStyle.copyWith(
                              color:
                                  AppTheme.colorsOf(context).onSurfaceVariant,
                              fontSize: 13,
                              fontWeight: FontWeight.w400,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 7),
                      decoration: BoxDecoration(
                        color: AppTheme.colorsOf(context)
                            .primary
                            .withValues(alpha: 0.10),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: AppTheme.colorsOf(context)
                              .primary
                              .withValues(alpha: 0.25),
                          width: 1,
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            selected,
                            style:
                                Default_Theme.secondoryTextStyleMedium.copyWith(
                              color: AppTheme.colorsOf(context).primary,
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              letterSpacing: -0.1,
                            ),
                          ),
                          const SizedBox(width: 4),
                          Icon(
                            Icons.unfold_more_rounded,
                            color: AppTheme.colorsOf(context)
                                .primary
                                .withValues(alpha: 0.7),
                            size: 16,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
        ),
      ),
    );
  }
}

class _DropdownBottomSheet<T> extends StatelessWidget {
  final String title;
  final List<SettingDropdownItem<T>> items;
  final T currentValue;
  final ValueChanged<T> onSelected;

  const _DropdownBottomSheet({
    required this.title,
    required this.items,
    required this.currentValue,
    required this.onSelected,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    final theme = AsterTuneTheme.of(context);
    return Container(
      margin: EdgeInsets.fromLTRB(
          12, 0, 12, MediaQuery.paddingOf(context).bottom + 12),
      decoration: BoxDecoration(
        color: AppTheme.colorsOf(context).surfaceContainerHigh,
        borderRadius: BorderRadius.circular(AsterTuneTheme.dialogRadius),
        border: Border.all(
          color: AppTheme.colorsOf(context).outlineVariant,
          width: 1,
        ),
        boxShadow: [theme.floatingShadow],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min, // Layout Performance Fix
        children: [
          const SizedBox(height: 12),
          Container(
            width: 36,
            height: 4,
            decoration: BoxDecoration(
              color: AppTheme.colorsOf(context)
                  .onSurfaceVariant
                  .withValues(alpha: 0.15),
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 6),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                title.toUpperCase(),
                style: Default_Theme.secondoryTextStyleMedium.copyWith(
                  color: AppTheme.colorsOf(context).onSurfaceVariant,
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 1.5,
                ),
              ),
            ),
          ),
          Flexible(
            child: ListView.separated(
              shrinkWrap: true,
              primary: interactionSheetPrimary(context),
              physics: interactionSheetPhysics(context),
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 20),
              itemCount: items.length,
              separatorBuilder: (_, __) => const SizedBox(height: 4),
              itemBuilder: (context, index) {
                final item = items[index];
                final isSelected = item.value == currentValue;
                return _DropdownOption<T>(
                  item: item,
                  isSelected: isSelected,
                  onTap: () => onSelected(item.value),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _DropdownOption<T> extends StatelessWidget {
  final SettingDropdownItem<T> item;
  final bool isSelected;
  final VoidCallback onTap;

  const _DropdownOption({
    required this.item,
    required this.isSelected,
    required this.onTap,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    final theme = AsterTuneTheme.of(context);
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 160);
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        highlightColor:
            AppTheme.colorsOf(context).primary.withValues(alpha: 0.06),
        splashColor: AppTheme.colorsOf(context).primary.withValues(alpha: 0.08),
        child: AnimatedContainer(
          duration: duration,
          curve: Curves.easeInOut,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          decoration: BoxDecoration(
            color: isSelected ? theme.selectionFill : Colors.transparent,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: isSelected
                  ? theme.selectionEdge
                  : AppTheme.colorsOf(context)
                      .onSurfaceVariant
                      .withValues(alpha: 0.04),
              width: 1,
            ),
          ),
          child: Row(
            children: [
              if (item.icon != null) ...[
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    color: isSelected
                        ? AppTheme.colorsOf(context)
                            .primary
                            .withValues(alpha: 0.12)
                        : AppTheme.colorsOf(context)
                            .onSurfaceVariant
                            .withValues(alpha: 0.05),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Center(
                    child: Icon(
                      item.icon,
                      size: 18,
                      color: isSelected
                          ? AppTheme.colorsOf(context).primary
                          : AppTheme.colorsOf(context)
                              .onSurfaceVariant
                              .withValues(alpha: 0.5),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
              ],
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min, // Layout Performance Fix
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      item.label,
                      style: Default_Theme.secondoryTextStyleMedium.copyWith(
                        color: isSelected
                            ? AppTheme.colorsOf(context).onSurfaceVariant
                            : AppTheme.colorsOf(context).onSurfaceVariant,
                        fontSize: 15,
                        fontWeight:
                            isSelected ? FontWeight.w700 : FontWeight.w500,
                        letterSpacing: -0.2,
                      ),
                    ),
                    if (item.description != null) ...[
                      const SizedBox(height: 3),
                      Text(
                        item.description!,
                        style: Default_Theme.secondoryTextStyle.copyWith(
                          color: AppTheme.colorsOf(context).onSurfaceVariant,
                          fontSize: 12,
                          fontWeight: FontWeight.w400,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              AnimatedContainer(
                duration: duration,
                curve: Curves.easeInOut,
                width: 22,
                height: 22,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: isSelected
                      ? AppTheme.colorsOf(context).primary
                      : Colors.transparent,
                  border: Border.all(
                    color: isSelected
                        ? AppTheme.colorsOf(context).primary
                        : AppTheme.colorsOf(context)
                            .onSurfaceVariant
                            .withValues(alpha: 0.20),
                    width: 2,
                  ),
                ),
                child: isSelected
                    ? Center(
                        child: Icon(
                          Icons.check_rounded,
                          size: 14,
                          color: AppTheme.colorsOf(context).onPrimary,
                        ),
                      )
                    : null,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Max width of settings content on wide screens (desktop / tablet).
const double kSettingsContentMaxWidth = 640;

/// Page padding that keeps list content within [kSettingsContentMaxWidth],
/// centered, on wide screens. Falls back to [minHorizontal] on phones.
EdgeInsets settingsPagePadding(
  BuildContext context, {
  double minHorizontal = 20,
  double vertical = 16,
}) {
  final width = MediaQuery.sizeOf(context).width;
  if (SettingsPane.maybeOf(context) != null) {
    final insets = MediaQuery.paddingOf(context);
    final start = width < 520 ? 16.0 : 24.0;
    final end = (width - kSettingsContentMaxWidth - start)
        .clamp(start, double.infinity)
        .toDouble();
    return EdgeInsetsDirectional.fromSTEB(
                start, vertical, end, vertical + insets.bottom)
            .resolve(Directionality.of(context)) +
        EdgeInsets.only(left: insets.left, right: insets.right);
  }
  final side = ((width - kSettingsContentMaxWidth) / 2)
      .clamp(minHorizontal, double.infinity)
      .toDouble();
  final top = ScrollEdgeBody.topInsetOf(context);
  if (top == 0) {
    return EdgeInsets.symmetric(horizontal: side, vertical: vertical);
  }
  final insets = MediaQuery.paddingOf(context);
  return EdgeInsets.fromLTRB(
    side + insets.left,
    vertical + top,
    side + insets.right,
    vertical,
  );
}
