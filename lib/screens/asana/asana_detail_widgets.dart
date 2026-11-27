import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../asana_landing_screen.dart';
import '../../utils/hierarchy_cascade.dart';
import 'asana_blocking_loading_overlay.dart';
import 'asana_spell_check.dart';
import 'asana_theme.dart';
import 'asana_value_chips.dart';

/// Section label (Inter, secondary).
TextStyle asanaDetailLabelStyle(BuildContext context) {
  return asanaTextStyle(
    Theme.of(context).textTheme.bodySmall,
    fontSize: 12,
    fontWeight: FontWeight.w600,
    color: kAsanaTextSecondary,
    height: 1.3,
  )!;
}

/// Body value in slide detail (14px Inter).
TextStyle asanaDetailValueStyle(BuildContext context, {FontWeight? weight}) {
  return asanaTextStyle(
    Theme.of(context).textTheme.bodyMedium,
    fontSize: 14,
    fontWeight: weight ?? FontWeight.w400,
    color: kAsanaTextPrimary,
    height: 1.4,
  )!;
}

/// Large bold title at top of slide (task / sub-task / project name only).
TextStyle asanaDetailTitleStyle(BuildContext context) {
  return asanaTextStyle(
    Theme.of(context).textTheme.titleLarge,
    fontSize: 22,
    fontWeight: FontWeight.w700,
    color: kAsanaTextPrimary,
    height: 1.25,
  )!;
}

/// Multiline fields (description, comments).
TextStyle asanaDetailMultilineValueStyle(BuildContext context) {
  return asanaDetailValueStyle(context);
}

/// First column width for 2-column rows (50% wider than the prior 150px).
const double kAsanaDetailLabelColumnWidth = 225;

/// Label and value on one row (invisible 2-column table).
class AsanaDetailTwoColumnRow extends StatelessWidget {
  const AsanaDetailTwoColumnRow({
    super.key,
    required this.label,
    required this.child,
    this.labelTrailing,
    this.labelWidth = kAsanaDetailLabelColumnWidth,
    this.bottomPadding = 10,
    this.crossAxisAlignment = CrossAxisAlignment.center,
    this.labelMaxLines = 1,
    this.labelTopPadding,
  });

  final String label;
  final Widget child;
  final Widget? labelTrailing;
  final double labelWidth;
  final double bottomPadding;
  final CrossAxisAlignment crossAxisAlignment;
  final int labelMaxLines;

  /// Top inset on the label when the row is top-aligned. The default 8 lines a
  /// label up with a text field. Pass 0 when the value is already a text line.
  final double? labelTopPadding;

  @override
  Widget build(BuildContext context) {
    final effectiveLabelWidth = MediaQuery.sizeOf(context).width < 600
        ? (labelWidth < 136 ? labelWidth : 136.0)
        : labelWidth;
    return Padding(
      padding: EdgeInsets.only(bottom: bottomPadding),
      child: Row(
        crossAxisAlignment: crossAxisAlignment,
        children: [
          SizedBox(
            width: effectiveLabelWidth,
            child: Padding(
              padding: crossAxisAlignment == CrossAxisAlignment.start
                  ? EdgeInsets.only(top: labelTopPadding ?? 8)
                  : EdgeInsets.zero,
              child: labelTrailing == null
                ? Text(
                    label,
                    style: asanaDetailLabelStyle(context),
                    maxLines: labelMaxLines,
                    overflow: TextOverflow.ellipsis,
                    softWrap: labelMaxLines > 1,
                  )
                : Row(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Flexible(
                        child: Text(
                          label,
                          style: asanaDetailLabelStyle(context),
                          maxLines: labelMaxLines,
                          overflow: TextOverflow.ellipsis,
                          softWrap: labelMaxLines > 1,
                        ),
                      ),
                      const SizedBox(width: 6),
                      labelTrailing!,
                    ],
                  ),
            ),
          ),
          Expanded(child: child),
        ],
      ),
    );
  }
}

/// AI suggestion row: empty label column, then outlined value field with a
/// floating "Suggested" label that cuts through the border (like "Your prompt").
class AsanaDetailSuggestedValueRow extends StatelessWidget {
  const AsanaDetailSuggestedValueRow({
    super.key,
    required this.child,
    this.label = 'Suggested',
    this.labelWidth = kAsanaDetailLabelColumnWidth,
    this.labelColor,
    this.borderColor,
    this.fillColor,
    this.bottomPadding = 10,
    this.wrapField,
    this.insetLabelColumn = true,
  });

  final Widget child;
  final String label;
  final double labelWidth;
  final Color? labelColor;
  final Color? borderColor;
  final Color? fillColor;
  final double bottomPadding;

  /// When false, field spans full width (task name, description, comment).
  final bool insetLabelColumn;

  /// Optional outer wrap (e.g. glow shadow); outline stays on [InputDecorator].
  final Widget Function(Widget field)? wrapField;

  @override
  Widget build(BuildContext context) {
    final effectiveLabelWidth = MediaQuery.sizeOf(context).width < 600
        ? labelWidth / 2
        : labelWidth;
    final labelStyle = asanaDetailLabelStyle(
      context,
    ).copyWith(color: labelColor ?? kAsanaTextSecondary);
    final edge = borderColor ?? kAsanaTextSecondary.withValues(alpha: 0.35);
    final outline = OutlineInputBorder(
      borderRadius: BorderRadius.circular(6),
      borderSide: BorderSide(color: edge),
    );

    Widget field = InputDecorator(
      decoration: InputDecoration(
        labelText: label,
        floatingLabelBehavior: FloatingLabelBehavior.always,
        alignLabelWithHint: true,
        isDense: true,
        filled: fillColor != null,
        fillColor: fillColor,
        border: outline,
        enabledBorder: outline,
        focusedBorder: outline,
        disabledBorder: outline,
        contentPadding: const EdgeInsets.fromLTRB(12, 12, 2, 10),
        labelStyle: labelStyle,
        floatingLabelStyle: labelStyle,
      ),
      child: child,
    );

    if (wrapField != null) {
      field = wrapField!(field);
    }

    if (!insetLabelColumn) {
      return Padding(
        padding: EdgeInsets.only(bottom: bottomPadding),
        child: field,
      );
    }

    return Padding(
      padding: EdgeInsets.only(bottom: bottomPadding),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(width: effectiveLabelWidth),
          Expanded(child: field),
        ],
      ),
    );
  }
}

class AsanaDetailLabelValue extends StatelessWidget {
  const AsanaDetailLabelValue({
    super.key,
    required this.label,
    required this.child,
    this.gap = 4,
  });

  final String label;
  final Widget child;
  final double gap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(label, style: asanaDetailLabelStyle(context)),
          SizedBox(height: gap),
          child,
        ],
      ),
    );
  }
}

class AsanaDetailPlainValue extends StatelessWidget {
  const AsanaDetailPlainValue({
    super.key,
    required this.text,
    this.maxLines,
    this.completed = false,
  });

  final String text;
  final int? maxLines;
  final bool completed;

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: asanaDetailValueStyle(
        context,
      ).copyWith(color: completed ? Colors.black38 : kAsanaTextPrimary),
      maxLines: maxLines,
      overflow: maxLines != null ? TextOverflow.ellipsis : null,
    );
  }
}

/// Text field used in slides; editable fields show an outline unless opted out.
class AsanaHoverTextField extends StatefulWidget {
  const AsanaHoverTextField({
    super.key,
    required this.controller,
    required this.canEdit,
    this.maxLines = 1,
    this.minLines = 1,
    this.style,
    this.readOnly = false,
    this.hintText,
    this.showOutline = true,
    this.keyboardType,
    this.inputFormatters,
    this.onChanged,
    this.focusNode,
    this.expands = false,
    this.spellCheck = true,
  });

  final TextEditingController controller;
  final bool canEdit;
  final int maxLines;
  final int minLines;
  final TextStyle? style;
  final bool readOnly;
  final String? hintText;
  final TextInputType? keyboardType;
  final List<TextInputFormatter>? inputFormatters;
  final ValueChanged<String>? onChanged;
  final FocusNode? focusNode;
  final bool expands;

  /// Red underline and click-to-apply spelling suggestions.
  final bool spellCheck;

  /// Always show a visible border (create-task slide).
  final bool showOutline;

  @override
  State<AsanaHoverTextField> createState() => _AsanaHoverTextFieldState();
}

class _AsanaHoverTextFieldState extends State<AsanaHoverTextField> {
  bool _hovering = false;

  @override
  Widget build(BuildContext context) {
    final baseStyle =
        widget.style ??
        (widget.maxLines > 1
            ? asanaDetailMultilineValueStyle(context)
            : asanaDetailValueStyle(context));
    if (!widget.canEdit) {
      final text = widget.controller.text;
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: SelectableText(
          text.isEmpty ? (widget.hintText ?? '') : text,
          style: text.isEmpty
              ? baseStyle.copyWith(color: kAsanaTextSecondary)
              : baseStyle,
        ),
      );
    }

    final showBorder = widget.showOutline || (_hovering && !widget.readOnly);

    Widget field = MouseRegion(
      onEnter: (_) => setState(() => _hovering = true),
      onExit: (_) => setState(() => _hovering = false),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 120),
        decoration: BoxDecoration(
          border: showBorder
              ? Border.all(color: const Color(0xFFB0BEC5))
              : Border.all(color: Colors.transparent),
          borderRadius: BorderRadius.circular(4),
        ),
        padding: EdgeInsets.symmetric(
          horizontal: showBorder ? 8 : 0,
          vertical: showBorder ? 6 : 2,
        ),
        child: AsanaSpellCheckBinding(
          controller: widget.controller,
          enabled: widget.spellCheck,
          interactive: !widget.readOnly,
          onTextReplaced: widget.onChanged,
          builder: (controller, onSpellTap) => TextField(
            controller: controller,
            focusNode: widget.focusNode,
            readOnly: widget.readOnly || !widget.canEdit,
            onTap: widget.readOnly
                ? null
                : () {
                    AsanaBlockingLoadingOverlay.hideAll();
                    onSpellTap?.call();
                  },
            enableInteractiveSelection: true,
            keyboardType: widget.keyboardType,
            inputFormatters: widget.inputFormatters,
            onChanged: widget.onChanged,
            expands: widget.expands,
            maxLines: widget.expands ? null : widget.maxLines,
            minLines: widget.expands ? null : widget.minLines,
            style: baseStyle,
            scrollPadding: EdgeInsets.zero,
            decoration: InputDecoration(
              isDense: true,
              border: InputBorder.none,
              contentPadding: EdgeInsets.zero,
              hintText: widget.hintText,
              hintStyle: asanaTextStyle(
                Theme.of(context).textTheme.bodyMedium,
                fontSize: 14,
                color: kAsanaTextSecondary,
              ),
            ),
          ),
        ),
      ),
    );
    if (widget.expands) return SizedBox.expand(child: field);
    return field;
  }
}

/// Tappable value row; border on hover when [canEdit].
class AsanaHoverTapValue extends StatefulWidget {
  const AsanaHoverTapValue({
    super.key,
    required this.value,
    required this.canEdit,
    this.onTap,
    this.onClear,
    this.emptyPlaceholder = '',
    this.anchorLink,
    this.maxLines = 1,
    this.softWrap = false,
    this.overflow = TextOverflow.ellipsis,
    this.shrinkToContent = true,
    this.valueWidget,
  });

  final String value;
  final bool canEdit;

  /// Shown in place of the plain [value] text. The field stays tappable.
  final Widget? valueWidget;

  /// Receives this field's [BuildContext] (for anchored overlays).
  final void Function(BuildContext fieldContext)? onTap;
  final VoidCallback? onClear;
  final String emptyPlaceholder;

  /// When set, anchored overlays can follow this field on resize / scroll.
  final LayerLink? anchorLink;
  final int? maxLines;
  final bool softWrap;
  final TextOverflow overflow;
  final bool shrinkToContent;

  @override
  State<AsanaHoverTapValue> createState() => _AsanaHoverTapValueState();
}

class _AsanaHoverTapValueState extends State<AsanaHoverTapValue> {
  bool _hovering = false;

  @override
  Widget build(BuildContext context) {
    final showBorder = widget.canEdit && _hovering;
    final hasValue = widget.value.trim().isNotEmpty;
    final display = hasValue ? widget.value.trim() : widget.emptyPlaceholder;
    final showClear = widget.canEdit && widget.onClear != null && hasValue;

    Widget child = MouseRegion(
      onEnter: (_) => setState(() => _hovering = true),
      onExit: (_) => setState(() => _hovering = false),
      child: GestureDetector(
        onTap: widget.canEdit && widget.onTap != null
            ? () => widget.onTap!(context)
            : null,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          decoration: BoxDecoration(
            border: showBorder
                ? Border.all(color: const Color(0xFFB0BEC5))
                : Border.all(color: Colors.transparent),
            borderRadius: BorderRadius.circular(4),
          ),
          padding: EdgeInsets.symmetric(
            horizontal: showBorder ? 8 : 0,
            vertical: showBorder ? 6 : 2,
          ),
          child: Align(
            alignment: Alignment.centerLeft,
            child: _maybeShrinkToContent(
              widget.shrinkToContent,
              Stack(
                clipBehavior: Clip.none,
                children: [
                  Padding(
                    padding: EdgeInsets.only(right: showClear ? 14 : 0),
                    child: widget.valueWidget ??
                        Text(
                          display,
                          style: asanaDetailValueStyle(context).copyWith(
                            color: hasValue
                                ? kAsanaTextPrimary
                                : kAsanaTextSecondary,
                          ),
                          maxLines: widget.maxLines,
                          softWrap: widget.softWrap,
                          overflow: widget.overflow,
                        ),
                  ),
                  if (showClear)
                    Positioned(
                      top: -8,
                      right: -2,
                      child: _AsanaSmallClearButton(onTap: widget.onClear!),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    if (widget.anchorLink != null) {
      child = CompositedTransformTarget(link: widget.anchorLink!, child: child);
    }
    return child;
  }
}

Widget _maybeShrinkToContent(bool shrink, Widget child) {
  if (!shrink) return child;
  return IntrinsicWidth(child: child);
}

class _AsanaSmallClearButton extends StatelessWidget {
  const _AsanaSmallClearButton({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        customBorder: const CircleBorder(),
        child: Container(
          width: 18,
          height: 18,
          decoration: const BoxDecoration(
            color: Color(0xFF6D6E6F),
            shape: BoxShape.circle,
          ),
          child: const Icon(Icons.close, size: 12, color: Colors.white),
        ),
      ),
    );
  }
}

/// Status pill for slide detail rows (matches table chip size).
class AsanaDetailStatusPill extends StatelessWidget {
  const AsanaDetailStatusPill({super.key, required this.status});

  final String status;

  @override
  Widget build(BuildContext context) {
    return UnconstrainedBox(
      alignment: Alignment.centerLeft,
      constrainedAxis: Axis.vertical,
      child: AsanaStatusChip(status: status, preserveFullLabel: true),
    );
  }
}

class AsanaDetailCommencementPill extends StatelessWidget {
  const AsanaDetailCommencementPill({super.key, required this.status});

  final String status;

  @override
  Widget build(BuildContext context) {
    return UnconstrainedBox(
      alignment: Alignment.centerLeft,
      constrainedAxis: Axis.vertical,
      child: AsanaCommencementChip(status: status, preserveFullLabel: true),
    );
  }
}

/// Circular [+] control (Attachments section, assignee field, etc.).
class AsanaDetailCircleAddButton extends StatelessWidget {
  const AsanaDetailCircleAddButton({
    super.key,
    this.onTap,
    this.enabled = true,
    this.tooltip = 'Add',
    this.size = 24,
    this.anchorLink,
  });

  /// Receives this button's [BuildContext] (for anchored menus).
  final void Function(BuildContext buttonContext)? onTap;
  final bool enabled;
  final String tooltip;
  final double size;
  final LayerLink? anchorLink;

  @override
  Widget build(BuildContext context) {
    final canPress = enabled && onTap != null;
    Widget child = Tooltip(
      message: tooltip,
      child: Material(
        color: canPress ? const Color(0xFFECEFF1) : const Color(0xFFF5F6F7),
        shape: const CircleBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: canPress ? () => onTap!(context) : null,
          customBorder: const CircleBorder(),
          child: SizedBox(
            width: size,
            height: size,
            child: Center(
              child: Icon(
                Icons.add,
                size: 16,
                color: canPress ? kAsanaTextPrimary : kAsanaTextSecondary,
              ),
            ),
          ),
        ),
      ),
    );
    if (anchorLink != null) {
      child = CompositedTransformTarget(link: anchorLink!, child: child);
    }
    return child;
  }
}

/// Section title with circular [+] beside the label.
class AsanaDetailSectionHeader extends StatelessWidget {
  const AsanaDetailSectionHeader({
    super.key,
    required this.title,
    this.infoButton,
    this.showAddButton = false,
    this.onAdd,
    this.addEnabled = true,
    this.addTooltip = 'Add',
    this.showClearButton = false,
    this.onClear,
    this.clearEnabled = true,
    this.clearTooltip = 'Remove all',
    this.bottomPadding = 8,
    this.addAnchorLink,
  });

  final String title;
  final Widget? infoButton;
  final bool showAddButton;
  final void Function(BuildContext addButtonContext)? onAdd;
  final bool addEnabled;
  final String addTooltip;
  final bool showClearButton;
  final VoidCallback? onClear;
  final bool clearEnabled;
  final String clearTooltip;
  final double bottomPadding;
  final LayerLink? addAnchorLink;

  @override
  Widget build(BuildContext context) {
    final canClear = showClearButton && clearEnabled && onClear != null;
    return Padding(
      padding: EdgeInsets.only(bottom: bottomPadding),
      child: Row(
        children: [
          Text(title, style: asanaDetailLabelStyle(context)),
          if (infoButton != null) infoButton!,
          if (showAddButton) ...[
            const SizedBox(width: 8),
            AsanaDetailCircleAddButton(
              onTap: onAdd,
              enabled: addEnabled,
              tooltip: addTooltip,
              anchorLink: addAnchorLink,
            ),
          ],
          if (showClearButton) ...[
            const Spacer(),
            Tooltip(
              message: clearTooltip,
              child: Material(
                color: canClear
                    ? const Color(0xFFECEFF1)
                    : const Color(0xFFF5F6F7),
                shape: const CircleBorder(),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: canClear ? onClear : null,
                  customBorder: const CircleBorder(),
                  child: SizedBox(
                    width: 24,
                    height: 24,
                    child: Center(
                      child: Icon(
                        Icons.close,
                        size: 16,
                        color: canClear
                            ? kAsanaTextPrimary
                            : kAsanaTextSecondary,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Bottom action strip pinned to the slide panel (not the scroll content).
class AsanaDetailSlideFooter extends StatelessWidget {
  const AsanaDetailSlideFooter({
    super.key,
    required this.backgroundColor,
    required this.borderColor,
    required this.child,
  });

  final Color backgroundColor;
  final Color borderColor;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: backgroundColor,
      elevation: 0,
      child: SafeArea(
        top: false,
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          decoration: BoxDecoration(
            border: Border(top: BorderSide(color: borderColor)),
          ),
          child: child,
        ),
      ),
    );
  }
}

/// Scrollable body with an optional footer fixed to the slide bottom edge.
class AsanaDetailSlideScaffold extends StatelessWidget {
  const AsanaDetailSlideScaffold({
    super.key,
    required this.backgroundColor,
    required this.body,
    this.footer,
    this.contentPadding = const EdgeInsets.fromLTRB(20, 12, 20, 20),
    this.footerScrollPadding = 88,
  });

  final Color backgroundColor;
  final Widget body;
  final Widget? footer;

  /// Padding around scroll content when there is no footer.
  final EdgeInsets contentPadding;

  /// Legacy: ignored when [footer] is set — scroll area is sized above the footer.
  final double footerScrollPadding;

  @override
  Widget build(BuildContext context) {
    if (footer == null) {
      return ColoredBox(
        color: backgroundColor,
        child: SingleChildScrollView(padding: contentPadding, child: body),
      );
    }

    // Column layout: footer (AI dock + actions) does not overlay scroll content.
    return ColoredBox(
      color: backgroundColor,
      child: Column(
        children: [
          Expanded(
            child: SingleChildScrollView(padding: contentPadding, child: body),
          ),
          footer!,
        ],
      ),
    );
  }
}

/// Slide task detail bottom action bar button styles.
class AsanaTaskDetailActionStyles {
  AsanaTaskDetailActionStyles._();

  static const Color createTeal = Color(0xFF00897B);
  static const Color updateSlate = Color(0xFF455A64);
  static const Color submitPurple = Color(0xFF6A1B9A);
  static const Color successGreen = Color(0xFF2E7D32);
  static const Color returnOrange = Color(0xFFEF6C00);
  static const Color deleteRed = Color(0xFFC62828);
  static const Color pauseAmber = Color(0xFF8A5A00);
  static const Color resumeBlue = Color(0xFF1565C0);
  static const double _cornerRadius = 8;

  static const EdgeInsets _padding = EdgeInsets.symmetric(
    horizontal: 20,
    vertical: 12,
  );
  static const EdgeInsets _mobilePadding = EdgeInsets.symmetric(
    horizontal: 18,
    vertical: 11,
  );

  static final RoundedRectangleBorder _shape = RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(_cornerRadius),
  );

  static ButtonStyle _rounded(ButtonStyle style, {Size? minimumSize}) {
    return style.copyWith(
      shape: WidgetStatePropertyAll(_shape),
      minimumSize: WidgetStatePropertyAll(minimumSize ?? Size.zero),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    );
  }

  static EdgeInsets _responsivePadding(BuildContext? context) {
    if (context != null && MediaQuery.sizeOf(context).width < 600) {
      return _mobilePadding;
    }
    return _padding;
  }

  static TextStyle? _responsiveTextStyle(BuildContext? context) {
    if (context == null) return null;
    final base = Theme.of(context).textTheme.labelLarge;
    if (MediaQuery.sizeOf(context).width < 600) {
      return base?.copyWith(fontSize: 12.6);
    }
    return base;
  }

  static Size _responsiveActionMinimumSize(BuildContext? context) {
    if (context != null && MediaQuery.sizeOf(context).width < 600) {
      return const Size(76, 40);
    }
    return const Size(88, 40);
  }

  static bool isMobile(BuildContext context) =>
      MediaQuery.sizeOf(context).width < 600;

  static ButtonStyle updateFilled(
    AsanaLandingPalette palette, {
    BuildContext? context,
  }) {
    return _rounded(
      FilledButton.styleFrom(
        backgroundColor: updateSlate,
        foregroundColor: Colors.white,
        padding: _responsivePadding(context),
        textStyle: _responsiveTextStyle(context),
        elevation: 0,
      ),
      minimumSize: _responsiveActionMinimumSize(context),
    );
  }

  static ButtonStyle createFilled(
    AsanaLandingPalette palette, {
    BuildContext? context,
  }) {
    return _rounded(
      FilledButton.styleFrom(
        backgroundColor: createTeal,
        foregroundColor: Colors.white,
        padding: _responsivePadding(context),
        textStyle: _responsiveTextStyle(context),
        elevation: 0,
      ),
      minimumSize: _responsiveActionMinimumSize(context),
    );
  }

  static ButtonStyle successFilled({BuildContext? context}) {
    return _rounded(
      FilledButton.styleFrom(
        backgroundColor: successGreen,
        foregroundColor: Colors.white,
        padding: _responsivePadding(context),
        textStyle: _responsiveTextStyle(context),
        elevation: 0,
      ),
      minimumSize: _responsiveActionMinimumSize(context),
    );
  }

  static ButtonStyle returnFilled({BuildContext? context}) {
    return _rounded(
      FilledButton.styleFrom(
        backgroundColor: returnOrange,
        foregroundColor: Colors.white,
        padding: _responsivePadding(context),
        textStyle: _responsiveTextStyle(context),
        elevation: 0,
      ),
      minimumSize: _responsiveActionMinimumSize(context),
    );
  }

  static ButtonStyle submitFilled(
    AsanaLandingPalette palette, {
    BuildContext? context,
  }) {
    return _rounded(
      FilledButton.styleFrom(
        backgroundColor: submitPurple,
        foregroundColor: Colors.white,
        padding: _responsivePadding(context),
        textStyle: _responsiveTextStyle(context),
        elevation: 0,
      ),
      minimumSize: _responsiveActionMinimumSize(context),
    );
  }

  static ButtonStyle undoOutlined(
    AsanaLandingPalette palette, {
    BuildContext? context,
  }) {
    return _rounded(
      OutlinedButton.styleFrom(
        foregroundColor: kAsanaTextPrimary,
        backgroundColor: palette.listSurface,
        side: BorderSide(color: palette.accent.withValues(alpha: 0.35)),
        padding: _responsivePadding(context),
        textStyle: _responsiveTextStyle(context),
      ),
      minimumSize: _responsiveActionMinimumSize(context),
    );
  }

  static ButtonStyle pauseOutlined({BuildContext? context}) {
    return _rounded(
      OutlinedButton.styleFrom(
        foregroundColor: Colors.white,
        backgroundColor: pauseAmber,
        side: const BorderSide(color: pauseAmber),
        padding: _responsivePadding(context),
        textStyle: _responsiveTextStyle(context),
      ),
      minimumSize: _responsiveActionMinimumSize(context),
    );
  }

  static ButtonStyle resumeOutlined({BuildContext? context}) {
    return _rounded(
      OutlinedButton.styleFrom(
        foregroundColor: Colors.white,
        backgroundColor: resumeBlue,
        side: const BorderSide(color: resumeBlue),
        padding: _responsivePadding(context),
        textStyle: _responsiveTextStyle(context),
      ),
      minimumSize: _responsiveActionMinimumSize(context),
    );
  }

  /// Strong filled delete — visible on all five landing themes.
  static ButtonStyle deleteFilled({BuildContext? context}) {
    return _rounded(
      FilledButton.styleFrom(
        backgroundColor: deleteRed,
        foregroundColor: Colors.white,
        padding: _responsivePadding(context),
        textStyle: _responsiveTextStyle(context),
        elevation: 1,
        shadowColor: const Color(0x66B71C1C),
      ).copyWith(
        side: const WidgetStatePropertyAll(
          BorderSide(color: Color(0xFFB71C1C), width: 1.5),
        ),
      ),
      minimumSize: _responsiveActionMinimumSize(context),
    );
  }
}

const String _kDialogBoldOpen = '\uE000';
const String _kDialogBoldClose = '\uE001';

/// Marks a project, sub-project, task, or sub-task name so dialog text draws it bold.
String asanaDialogBold(String name) => '$_kDialogBoldOpen$name$_kDialogBoldClose';

/// Removes the bold markers added by [asanaDialogBold].
String asanaDialogUnbold(String marked) {
  return marked
      .replaceAll(_kDialogBoldOpen, '')
      .replaceAll(_kDialogBoldClose, '');
}

/// Vertical list area for a dialog. The scrollbar stays hidden.
/// A short list stays short. A long list scrolls and leaves room for the buttons.
Widget asanaDialogScroll({
  required BuildContext context,
  required Widget child,
}) {
  final dialogMax = MediaQuery.sizeOf(context).height - 48;
  final bodyMax = (dialogMax - 196).clamp(96.0, 520.0);
  return ScrollConfiguration(
    behavior: ScrollConfiguration.of(context).copyWith(
      scrollbars: false,
      dragDevices: {
        PointerDeviceKind.touch,
        PointerDeviceKind.mouse,
        PointerDeviceKind.trackpad,
        PointerDeviceKind.stylus,
      },
    ),
    child: ConstrainedBox(
      constraints: BoxConstraints(maxHeight: bodyMax),
      child: ListView(
        shrinkWrap: true,
        padding: EdgeInsets.zero,
        children: [child],
      ),
    ),
  );
}

List<InlineSpan> asanaDialogSpans(String text, TextStyle base) {
  final bold = base.copyWith(fontWeight: FontWeight.w700);
  final spans = <InlineSpan>[];
  var index = 0;
  while (index < text.length) {
    final start = text.indexOf(_kDialogBoldOpen, index);
    if (start < 0) {
      spans.add(TextSpan(text: text.substring(index), style: base));
      break;
    }
    if (start > index) {
      spans.add(TextSpan(text: text.substring(index, start), style: base));
    }
    final end = text.indexOf(_kDialogBoldClose, start + 1);
    if (end < 0) {
      spans.add(TextSpan(text: text.substring(start + 1), style: bold));
      break;
    }
    spans.add(TextSpan(text: text.substring(start + 1, end), style: bold));
    index = end + 1;
  }
  if (spans.isEmpty) {
    spans.add(TextSpan(text: '', style: base));
  }
  return spans;
}

Widget asanaDialogRichText(String text, TextStyle base) {
  return SelectableText.rich(
    TextSpan(children: asanaDialogSpans(text, base)),
  );
}

/// Asana-style custom dialog for confirmations.
Future<bool?> showAsanaConfirmDialog({
  required BuildContext context,
  required String title,
  required String content,
  required String confirmText,
  String cancelText = 'Cancel',
  bool isDestructive = false,
  required AsanaLandingPalette palette,
  List<String> scrollLines = const [],
}) {
  // The loading overlay is a root overlay, so it sits above this dialog.
  // Remove it first; otherwise the dialog cannot be read or dismissed and
  // the caller that is awaiting it never hides the overlay.
  AsanaBlockingLoadingOverlay.hideAll();
  return showDialog<bool>(
    context: context,
    builder: (ctx) {
      final theme = Theme.of(ctx);
      final dialogMax = MediaQuery.sizeOf(ctx).height - 48;
      final lineStyle = asanaTextStyle(
        theme.textTheme.bodyMedium,
        fontSize: 14,
        fontWeight: FontWeight.w700,
        color: kAsanaTextPrimary,
        height: 1.4,
      );
      return Dialog(
        backgroundColor: palette.panelBackground,
        insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(8),
          side: BorderSide(color: const Color(0xFFEDEAE9), width: 1),
        ),
        elevation: 12,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: 440, maxHeight: dialogMax),
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  title,
                  style: asanaTextStyle(
                    theme.textTheme.titleMedium,
                    fontSize: 18,
                    fontWeight: FontWeight.w600,
                    color: kAsanaTextPrimary,
                  ),
                ),
                const SizedBox(height: 12),
                asanaDialogScroll(
                  context: ctx,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      asanaDialogRichText(
                        content,
                        asanaTextStyle(
                          theme.textTheme.bodyMedium,
                          fontSize: 14,
                          fontWeight: FontWeight.w400,
                          color: kAsanaTextSecondary,
                          height: 1.4,
                        )!,
                      ),
                      if (scrollLines.isNotEmpty) ...[
                        const SizedBox(height: 12),
                        for (var i = 0; i < scrollLines.length; i++) ...[
                          if (i > 0) const SizedBox(height: 6),
                          Text(scrollLines[i], style: lineStyle),
                        ],
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 24),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    OutlinedButton(
                      onPressed: () => Navigator.of(ctx).pop(false),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: kAsanaTextPrimary,
                        side: const BorderSide(color: Color(0xFFEDEAE9)),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(6),
                        ),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 12,
                        ),
                      ),
                      child: Text(cancelText),
                    ),
                    const SizedBox(width: 12),
                    FilledButton(
                      onPressed: () => Navigator.of(ctx).pop(true),
                      style: FilledButton.styleFrom(
                        backgroundColor: isDestructive
                            ? const Color(0xFFC62828)
                            : palette.accent,
                        foregroundColor: Colors.white,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(6),
                        ),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 12,
                        ),
                      ),
                      child: Text(confirmText),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      );
    },
  );
}

/// Returns true when there is no cascade, or the user confirms it.
Future<bool> confirmHierarchyCascadeIfNeeded({
  required BuildContext context,
  required AsanaLandingPalette palette,
  required HierarchyCascadeAction action,
  required String parentKind,
  required HierarchyCascadeCounts counts,
}) async {
  if (!counts.hasChanges) return true;
  final ok = await showAsanaConfirmDialog(
    context: context,
    title: hierarchyCascadeTitle(action, parentKind),
    content: hierarchyCascadeContent(action, counts),
    confirmText: hierarchyCascadeConfirmText(action),
    isDestructive: action == HierarchyCascadeAction.delete,
    palette: palette,
    scrollLines: counts.itemNames,
  );
  return ok == true;
}

Future<void> showAsanaInfoDialog({
  required BuildContext context,
  required String title,
  required String content,
  required AsanaLandingPalette palette,
  String confirmText = 'OK',
}) async {
  await showAsanaConfirmDialog(
    context: context,
    title: title,
    content: content,
    confirmText: confirmText,
    palette: palette,
  );
}

class AsanaComplexityInfoButton extends StatelessWidget {
  const AsanaComplexityInfoButton({super.key, required this.palette});

  final AsanaLandingPalette palette;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: 'What is complexity?',
      child: IconButton(
        onPressed: () => _showAsanaFieldInfoDialog(
          context: context,
          palette: palette,
          title: 'How to choose Complexity',
          intro:
              'Complexity is about how difficult the work is to complete well, not about urgency or importance.',
          sections: const [
            (
              'Low',
              '- Clear goal and familiar steps.\n'
                  '- Few dependencies, low uncertainty, and minimal coordination.',
            ),
            (
              'Medium',
              '- Several steps, some analysis, or some coordination.\n'
                  '- Moderate dependencies or follow-up checks may be needed.',
            ),
            (
              'High',
              '- Significant uncertainty, risk, or many dependencies.\n'
                  '- Requires substantial coordination, decisions, validation, or extended effort.',
            ),
          ],
        ),
        icon: Icon(Icons.info_outline, size: 20, color: palette.accent),
        padding: EdgeInsets.zero,
        constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
        splashRadius: 18,
      ),
    );
  }
}

/// Complexity on a task or sub-task slide. A chosen value is a label.
class AsanaComplexityFieldValue extends StatelessWidget {
  const AsanaComplexityFieldValue({
    super.key,
    required this.value,
    required this.canEdit,
    this.onTap,
    this.anchorLink,
  });

  final String? value;
  final bool canEdit;
  final void Function(BuildContext anchorContext)? onTap;
  final LayerLink? anchorLink;

  @override
  Widget build(BuildContext context) {
    final text = value?.trim() ?? '';
    final hasValue = text.isNotEmpty;
    Widget child = Align(
      alignment: Alignment.centerLeft,
      child: MouseRegion(
        cursor: canEdit && onTap != null
            ? SystemMouseCursors.click
            : SystemMouseCursors.basic,
        child: GestureDetector(
          onTap: canEdit && onTap != null ? () => onTap!(context) : null,
          child: hasValue
              ? AsanaComplexityChip(label: text)
              : Text(
                  canEdit ? 'Select complexity' : '—',
                  style: asanaDetailValueStyle(context).copyWith(
                    color: kAsanaTextSecondary,
                  ),
                ),
        ),
      ),
    );
    if (anchorLink != null) {
      child = CompositedTransformTarget(link: anchorLink!, child: child);
    }
    return child;
  }
}

class AsanaPriorityInfoButton extends StatelessWidget {
  const AsanaPriorityInfoButton({super.key, required this.palette});

  final AsanaLandingPalette palette;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: 'What is priority?',
      child: IconButton(
        onPressed: () => _showAsanaFieldInfoDialog(
          context: context,
          palette: palette,
          title: 'How to choose Priority',
          intro:
              'Priority controls the assumed working-day target used by the app.',
          sections: const [
            ('Standard', 'Default priority. Assume 3 working days.'),
            ('URGENT', 'Urgent priority. Assume 1 working day.'),
          ],
        ),
        icon: Icon(Icons.info_outline, size: 20, color: palette.accent),
        padding: EdgeInsets.zero,
        constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
        splashRadius: 18,
      ),
    );
  }
}

class AsanaStatusInfoButton extends StatelessWidget {
  const AsanaStatusInfoButton({
    super.key,
    required this.palette,
    required this.entityLabel,
  });

  final AsanaLandingPalette palette;
  final String entityLabel;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: 'What is status?',
      child: IconButton(
        onPressed: () => _showAsanaFieldInfoDialog(
          context: context,
          palette: palette,
          title: 'How to read Status',
          intro: 'Status is the workflow-controlled state of the $entityLabel.',
          sections: [
            (
              'Incomplete',
              'Work has not been completed yet. This is not manually changed to Completed from this field.',
            ),
            ('Completed', 'Work is done and accepted through the workflow.'),
            (
              'Deleted',
              'The $entityLabel has been removed from normal active views.',
            ),
            (
              'Paused',
              'Work is temporarily stopped because this $entityLabel or its parent project is paused.',
            ),
          ],
        ),
        icon: Icon(Icons.info_outline, size: 20, color: palette.accent),
        padding: EdgeInsets.zero,
        constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
        splashRadius: 18,
      ),
    );
  }
}

class AsanaRecurrenceInfoButton extends StatelessWidget {
  const AsanaRecurrenceInfoButton({super.key, required this.palette});

  final AsanaLandingPalette palette;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: 'What is make recurring?',
      child: IconButton(
        onPressed: () => _showAsanaFieldInfoDialog(
          context: context,
          palette: palette,
          title: 'How to use Make recurring',
          intro:
              'Make recurring is available only when creating a task or sub-task. It creates several separate items from this one form, each with its own start and due date.',
          sections: const [
            (
              'What it does',
              'Turning it on opens the repeat settings. On Create, the app writes one task or sub-task for each occurrence.',
            ),
            (
              'Repeat',
              'Choose Daily, Weekly, Monthly, or Yearly, then set how often it repeats and when the series ends (by date or after a number of items).',
            ),
            (
              'After create',
              'The new items are not kept as a linked series. Edit or delete each one on its own.',
            ),
            (
              'To be commenced',
              'Make recurring is hidden when Commence is To be commenced, because those items do not have start and due dates yet.',
            ),
          ],
        ),
        icon: Icon(Icons.info_outline, size: 20, color: palette.accent),
        padding: EdgeInsets.zero,
        constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
        splashRadius: 18,
      ),
    );
  }
}

class AsanaMilestoneInfoButton extends StatelessWidget {
  const AsanaMilestoneInfoButton({super.key, required this.palette});

  final AsanaLandingPalette palette;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: 'What are milestones?',
      child: IconButton(
        onPressed: () => _showAsanaFieldInfoDialog(
          context: context,
          palette: palette,
          title: 'How to use Milestones',
          intro:
              'Milestones are optional project steps. They describe the path of the project and how progress is measured.',
          sections: const [
            (
              'What a milestone is',
              'Each milestone is one project step. Give it a description and a percent of the whole project.',
            ),
            (
              'Percentages',
              'The percents of all milestones must add up to 100%.',
            ),
            (
              'Progress',
              'When a milestone is marked Achieved, its percent is added to the project progress shown on the project slide and project view.',
            ),
            (
              'Completing the project',
              'If milestones are on, the project can be marked Completed only when every milestone is achieved.',
            ),
          ],
        ),
        icon: Icon(Icons.info_outline, size: 20, color: palette.accent),
        padding: EdgeInsets.zero,
        constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
        splashRadius: 18,
      ),
    );
  }
}

class AsanaCommencementInfoButton extends StatelessWidget {
  const AsanaCommencementInfoButton({
    super.key,
    required this.palette,
    required this.entityLabel,
  });

  final AsanaLandingPalette palette;
  final String entityLabel;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: 'What is commence?',
      child: IconButton(
        onPressed: () => _showAsanaFieldInfoDialog(
          context: context,
          palette: palette,
          title: 'How to choose Commence',
          intro:
              'Commence records whether the $entityLabel is already in progress or should be started later.',
          sections: [
            (
              'Commenced',
              'Default value. The $entityLabel has started or is ready to work on. Start date and due date follow the normal priority policy.',
            ),
            (
              'To be commenced',
              'The $entityLabel has not started yet. Start date and due date can be left blank.',
            ),
          ],
        ),
        icon: Icon(Icons.info_outline, size: 20, color: palette.accent),
        padding: EdgeInsets.zero,
        constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
        splashRadius: 18,
      ),
    );
  }
}

Widget _asanaInfoSectionTitle(String title, TextStyle boldStyle) {
  final label = asanaFieldValueLabel(title);
  if (label != null) {
    return Align(alignment: Alignment.centerLeft, child: label);
  }
  return SelectableText(title, style: boldStyle);
}

Future<void> _showAsanaFieldInfoDialog({
  required BuildContext context,
  required AsanaLandingPalette palette,
  required String title,
  required String intro,
  required List<(String title, String body)> sections,
}) async {
  final theme = Theme.of(context);
  final bodyStyle = asanaTextStyle(
    theme.textTheme.bodyMedium,
    fontSize: 14,
    fontWeight: FontWeight.w400,
    color: kAsanaTextSecondary,
    height: 1.4,
  )!;
  final titleStyle = asanaTextStyle(
    theme.textTheme.titleMedium,
    fontSize: 18,
    fontWeight: FontWeight.w600,
    color: kAsanaTextPrimary,
  )!;
  final boldStyle = bodyStyle.copyWith(
    color: kAsanaTextPrimary,
    fontWeight: FontWeight.w700,
  );

  await showDialog<void>(
    context: context,
    builder: (ctx) => Dialog(
      backgroundColor: palette.panelBackground,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(8),
        side: const BorderSide(color: Color(0xFFEDEAE9), width: 1),
      ),
      elevation: 12,
      child: Container(
        width: 440,
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SelectableText(title, style: titleStyle),
            const SizedBox(height: 12),
            ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(ctx).height * 0.7,
              ),
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SelectableText(intro, style: bodyStyle),
                    for (final section in sections) ...[
                      const SizedBox(height: 12),
                      _asanaInfoSectionTitle(section.$1, boldStyle),
                      const SizedBox(height: 4),
                      SelectableText(section.$2, style: bodyStyle),
                    ],
                  ],
                ),
              ),
            ),
            const SizedBox(height: 24),
            Align(
              alignment: Alignment.centerRight,
              child: FilledButton(
                onPressed: () => Navigator.of(ctx).pop(),
                style: FilledButton.styleFrom(
                  backgroundColor: palette.accent,
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(6),
                  ),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 12,
                  ),
                ),
                child: const Text('OK'),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

/// Information button used beside a slide field label.
class AsanaFieldInfoButton extends StatelessWidget {
  const AsanaFieldInfoButton({
    super.key,
    required this.palette,
    required this.tooltip,
    required this.title,
    required this.intro,
    required this.sections,
  });

  final AsanaLandingPalette palette;
  final String tooltip;
  final String title;
  final String intro;
  final List<(String title, String body)> sections;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: IconButton(
        onPressed: () => _showAsanaFieldInfoDialog(
          context: context,
          palette: palette,
          title: title,
          intro: intro,
          sections: sections,
        ),
        icon: Icon(Icons.info_outline, size: 20, color: palette.accent),
        padding: EdgeInsets.zero,
        constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
        splashRadius: 18,
      ),
    );
  }
}

/// Submission pill for slide detail rows (matches table chip size).
class AsanaDetailSubmissionPill extends StatelessWidget {
  const AsanaDetailSubmissionPill({super.key, required this.submission});

  final String? submission;

  @override
  Widget build(BuildContext context) {
    return UnconstrainedBox(
      alignment: Alignment.centerLeft,
      constrainedAxis: Axis.vertical,
      child: AsanaSubmissionChip(
        submission: submission,
        preserveFullLabel: true,
      ),
    );
  }
}
