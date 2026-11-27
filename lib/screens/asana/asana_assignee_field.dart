import 'package:flutter/material.dart';

import 'asana_detail_widgets.dart';
import 'asana_theme.dart';

/// Create-task assignee row: names with hover ✕ to remove; tap empty area to open picker.
class AsanaAssigneeFieldValue extends StatefulWidget {
  const AsanaAssigneeFieldValue({
    super.key,
    required this.assignees,
    required this.canEdit,
    this.anchorLink,
    this.emptyPlaceholder = 'Select assignees',
    this.addTooltip = 'Add assignee',
    this.showAddButtonWhenNotEmpty = true,
    this.onePerLine = false,
    this.nameStyle,
    this.onOpenPicker,
    this.onRemove,
  });

  /// Sorted by display name.
  final List<({String id, String name})> assignees;
  final bool canEdit;
  final LayerLink? anchorLink;
  final String emptyPlaceholder;
  final String addTooltip;
  final bool showAddButtonWhenNotEmpty;

  /// First name shares the label row. Further names continue downward.
  final bool onePerLine;
  final TextStyle? nameStyle;
  final void Function(BuildContext fieldContext)? onOpenPicker;
  final void Function(String assigneeId)? onRemove;

  @override
  State<AsanaAssigneeFieldValue> createState() =>
      _AsanaAssigneeFieldValueState();
}

class _AsanaAssigneeFieldValueState extends State<AsanaAssigneeFieldValue> {
  bool _fieldHovering = false;

  @override
  Widget build(BuildContext context) {
    final hasNames = widget.assignees.isNotEmpty;
    final showBorder = widget.canEdit && _fieldHovering;

    Widget inner = MouseRegion(
      onEnter: (_) => setState(() => _fieldHovering = true),
      onExit: (_) => setState(() => _fieldHovering = false),
      child: GestureDetector(
        onTap: widget.canEdit && widget.onOpenPicker != null
            ? () => widget.onOpenPicker!(context)
            : null,
        behavior: HitTestBehavior.opaque,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          width: double.infinity,
          decoration: BoxDecoration(
            border: showBorder
                ? Border.all(color: const Color(0xFFB0BEC5))
                : null,
            borderRadius: BorderRadius.circular(4),
          ),
          padding: EdgeInsets.symmetric(
            horizontal: showBorder ? 7 : 0,
            vertical: showBorder ? 5 : 0,
          ),
          child: hasNames
              ? (widget.onePerLine
                    ? _onePerLine(context)
                    : Wrap(
                        spacing: 12,
                        runSpacing: 6,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          for (final a in widget.assignees)
                            _AssigneeNameChip(
                              name: a.name,
                              nameStyle: widget.nameStyle,
                              canRemove:
                                  widget.canEdit && widget.onRemove != null,
                              onRemove: () => widget.onRemove!(a.id),
                            ),
                          if (widget.canEdit &&
                              widget.showAddButtonWhenNotEmpty &&
                              widget.onOpenPicker != null)
                            AsanaDetailCircleAddButton(
                              tooltip: widget.addTooltip,
                              onTap: (_) => widget.onOpenPicker!(context),
                            ),
                        ],
                      ))
              : SizedBox(
                  height: widget.onePerLine ? 30 : null,
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      widget.emptyPlaceholder,
                      style: asanaDetailValueStyle(
                        context,
                      ).copyWith(color: kAsanaTextSecondary),
                    ),
                  ),
                ),
        ),
      ),
    );

    if (widget.anchorLink != null) {
      inner = CompositedTransformTarget(link: widget.anchorLink!, child: inner);
    }
    return inner;
  }

  Widget _onePerLine(BuildContext context) {
    final showAdd = widget.canEdit &&
        widget.showAddButtonWhenNotEmpty &&
        widget.onOpenPicker != null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (var i = 0; i < widget.assignees.length; i++)
          Padding(
            padding: EdgeInsets.only(top: i == 0 ? 0 : 6),
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: i == 0 ? 30 : 0),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Flexible(
                    child: _AssigneeNameChip(
                      name: widget.assignees[i].name,
                      nameStyle: widget.nameStyle,
                      canRemove: widget.canEdit && widget.onRemove != null,
                      onRemove: () => widget.onRemove!(widget.assignees[i].id),
                    ),
                  ),
                  if (showAdd && i == widget.assignees.length - 1) ...[
                    const SizedBox(width: 8),
                    AsanaDetailCircleAddButton(
                      tooltip: widget.addTooltip,
                      onTap: (_) => widget.onOpenPicker!(context),
                    ),
                  ],
                ],
              ),
            ),
          ),
      ],
    );
  }
}

class _AssigneeNameChip extends StatefulWidget {
  const _AssigneeNameChip({
    required this.name,
    required this.canRemove,
    required this.onRemove,
    this.nameStyle,
  });

  final String name;
  final bool canRemove;
  final VoidCallback onRemove;
  final TextStyle? nameStyle;

  @override
  State<_AssigneeNameChip> createState() => _AssigneeNameChipState();
}

class _AssigneeNameChipState extends State<_AssigneeNameChip> {
  @override
  Widget build(BuildContext context) {
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Padding(
          padding: EdgeInsets.only(top: 2, right: widget.canRemove ? 14 : 0),
          child: Text(
            widget.name,
            style: widget.nameStyle ?? asanaDetailValueStyle(context),
            softWrap: true,
            overflow: TextOverflow.visible,
          ),
        ),
        if (widget.canRemove)
          Positioned(
            top: -2,
            right: -2,
            child: Material(
              color: Colors.transparent,
              child: InkWell(
                onTap: widget.onRemove,
                customBorder: const CircleBorder(),
                child: Container(
                  width: 16,
                  height: 16,
                  decoration: const BoxDecoration(
                    color: Color(0xFF6D6E6F),
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(Icons.close, size: 11, color: Colors.white),
                ),
              ),
            ),
          ),
      ],
    );
  }
}
