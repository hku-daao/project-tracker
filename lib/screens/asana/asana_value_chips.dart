import 'package:flutter/material.dart';

import '../../commencement_status.dart';
import '../../priority.dart';
import 'asana_theme.dart';

/// Matches task table [bodyMedium] (~14px).
const double kAsanaTableChipFontSize = 14;

/// Left column marker: **P**roject, **SP** sub-project, **T**ask, **ST** sub-task.
class AsanaRowTypeLetter extends StatelessWidget {
  const AsanaRowTypeLetter({
    super.key,
    required this.letter,
    this.completed = false,
    this.deleted = false,
    this.status,
  });

  final String letter;
  final bool completed;
  final bool deleted;
  final String? status;

  @override
  Widget build(BuildContext context) {
    final statusKey = status?.trim();
    final Color bg;
    final Color fg;
    if (statusKey != null && statusKey.isNotEmpty) {
      final style = AsanaStatusChip.statusStyle(statusKey);
      bg = style.$2;
      fg = style.$3;
    } else if (deleted) {
      bg = const Color(0xFFFFEBEE);
      fg = const Color(0xFFC62828);
    } else if (completed) {
      bg = const Color(0xFFE8F5E9);
      fg = const Color(0xFF2E7D32);
    } else {
      bg = const Color(0xFFECEFF1);
      fg = kAsanaTextPrimary;
    }

    final twoLetter = letter.trim().length > 1;
    return Container(
      width: twoLetter ? 30 : 24,
      height: 24,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: Colors.black12),
      ),
      child: Text(
        letter,
        style: TextStyle(
          fontSize: twoLetter ? 10 : 12,
          fontWeight: FontWeight.w700,
          color: fg,
          height: 1,
        ),
      ),
    );
  }
}

/// Keeps status/submission pills only as wide as their label (not the full column).
class AsanaTableCellChip extends StatelessWidget {
  const AsanaTableCellChip({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.centerLeft,
      child: IntrinsicWidth(child: child),
    );
  }
}

/// Colored pill for task / sub-task status in Asana tables.
class AsanaStatusChip extends StatelessWidget {
  const AsanaStatusChip({
    super.key,
    required this.status,
    this.fontSize = kAsanaTableChipFontSize,
    this.preserveFullLabel = false,
    this.displayLabel,
  });

  final String status;
  final double fontSize;
  final bool preserveFullLabel;
  final String? displayLabel;

  static (String label, Color bg, Color fg) statusStyle(String raw) {
    final s = raw.trim().toLowerCase();
    if (s == 'completed' || s == 'complete') {
      return ('Completed', const Color(0xFFE8F5E9), const Color(0xFF2E7D32));
    }
    if (s == 'deleted' || s == 'delete') {
      return ('Deleted', const Color(0xFFFFEBEE), const Color(0xFFC62828));
    }
    if (s == 'paused') {
      return ('Paused', const Color(0xFFEFEBE9), const Color(0xFF6D4C41));
    }
    if (s == 'not started') {
      return ('Not started', const Color(0xFFFFF3E0), const Color(0xFFE65100));
    }
    if (s == 'in progress') {
      return ('In progress', const Color(0xFFE3F2FD), const Color(0xFF1565C0));
    }
    if (s.isEmpty || s == 'incomplete') {
      return ('Incomplete', const Color(0xFFECEFF1), const Color(0xFF455A64));
    }
    final label = raw.trim().isEmpty
        ? '—'
        : '${raw[0].toUpperCase()}${raw.substring(1).toLowerCase()}';
    return (label, const Color(0xFFE3F2FD), const Color(0xFF1565C0));
  }

  @override
  Widget build(BuildContext context) {
    final (label, bg, fg) = statusStyle(status);
    final visibleLabel = displayLabel ?? label;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        visibleLabel,
        style: asanaTextStyle(
          Theme.of(context).textTheme.bodyMedium,
          fontSize: fontSize,
          fontWeight: FontWeight.w600,
          color: fg,
          height: 1.2,
        ),
        maxLines: 1,
        overflow: preserveFullLabel
            ? TextOverflow.visible
            : TextOverflow.ellipsis,
        softWrap: false,
      ),
    );
  }
}

/// Colored pill for task / sub-task priority.
class AsanaPriorityChip extends StatelessWidget {
  const AsanaPriorityChip({
    super.key,
    required this.priority,
    this.fontSize = kAsanaTableChipFontSize,
  });

  final int priority;
  final double fontSize;

  static (String label, Color bg, Color fg) priorityStyle(int priority) {
    if (priority == priorityUrgent) {
      return ('URGENT', const Color(0xFFFFEBEE), const Color(0xFFC62828));
    }
    return ('Standard', const Color(0xFFE0F2F1), const Color(0xFF00796B));
  }

  @override
  Widget build(BuildContext context) {
    final (label, bg, fg) = priorityStyle(priority);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        priorityToDisplayName(priority),
        style: asanaTextStyle(
          Theme.of(context).textTheme.bodyMedium,
          fontSize: fontSize,
          fontWeight: FontWeight.w600,
          color: fg,
          height: 1.2,
        ),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        softWrap: false,
      ),
    );
  }
}

/// Compact label for task and sub-task complexity.
class AsanaComplexityChip extends StatelessWidget {
  const AsanaComplexityChip({
    super.key,
    required this.label,
    this.fontSize = kAsanaTableChipFontSize,
  });

  final String label;
  final double fontSize;

  static (String text, Color bg, Color fg) styleFor(String raw) {
    switch (raw.trim().toLowerCase()) {
      case 'high':
        return ('High', const Color(0xFFFFEBEE), const Color(0xFFC62828));
      case 'medium':
        return ('Medium', const Color(0xFFFFF3E0), const Color(0xFFE65100));
      default:
        return ('Low', const Color(0xFFE8F5E9), const Color(0xFF2E7D32));
    }
  }

  @override
  Widget build(BuildContext context) {
    final (text, bg, fg) = styleFor(label);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        text,
        style: asanaTextStyle(
          Theme.of(context).textTheme.bodyMedium,
          fontSize: fontSize,
          fontWeight: FontWeight.w600,
          color: fg,
          height: 1.2,
        ),
        maxLines: 1,
        overflow: TextOverflow.visible,
        softWrap: false,
      ),
    );
  }
}

/// The label used on a slide for [raw], when that value is shown as a label.
Widget? asanaFieldValueLabel(String raw) {
  final text = raw.trim();
  final key = text.toLowerCase();
  switch (key) {
    case 'low':
    case 'medium':
    case 'high':
      return AsanaComplexityChip(label: text);
    case 'standard':
      return AsanaPriorityChip(priority: priorityStandard);
    case 'urgent':
      return AsanaPriorityChip(priority: priorityUrgent);
    case 'incomplete':
    case 'completed':
    case 'deleted':
    case 'paused':
      return AsanaStatusChip(status: text, preserveFullLabel: true);
    case 'commenced':
    case 'to be commenced':
      return AsanaCommencementChip(status: text, preserveFullLabel: true);
    case 'requested':
    case 'resting':
    case 'withdrawn':
    case 'closed':
    case 'received':
    case 'studying':
    case 'can take up':
    case 'working on it':
    case 'cannot take up':
    case 'suggested':
    case 'in discussion':
    case 'agreed':
    case 'not agreed':
    case 'not answered':
    case 'drafted':
    case 'reviewing':
    case 'chosen':
    case 'set aside':
      return AsanaProposalValueChip(label: text);
    default:
      return null;
  }
}

/// Colored pill for task / sub-task commencement status.
class AsanaCommencementChip extends StatelessWidget {
  const AsanaCommencementChip({
    super.key,
    required this.status,
    this.fontSize = kAsanaTableChipFontSize,
    this.preserveFullLabel = false,
  });

  final String status;
  final double fontSize;
  final bool preserveFullLabel;

  static (String label, Color bg, Color fg) commencementStyle(String raw) {
    final normalized = normalizeCommencementStatus(raw);
    if (normalized == commencementToBeCommenced) {
      return (
        commencementToBeCommenced,
        const Color(0xFFFFF3E0),
        const Color(0xFFE65100),
      );
    }
    return (
      commencementCommenced,
      const Color(0xFFE3F2FD),
      const Color(0xFF1565C0),
    );
  }

  @override
  Widget build(BuildContext context) {
    final (label, bg, fg) = commencementStyle(status);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        label,
        style: asanaTextStyle(
          Theme.of(context).textTheme.bodyMedium,
          fontSize: fontSize,
          fontWeight: FontWeight.w600,
          color: fg,
          height: 1.2,
        ),
        maxLines: 1,
        overflow: preserveFullLabel
            ? TextOverflow.visible
            : TextOverflow.ellipsis,
        softWrap: false,
      ),
    );
  }
}

/// Colored pill for submission (same colours as [TaskListCard.buildSubmissionTag]).
class AsanaSubmissionChip extends StatelessWidget {
  const AsanaSubmissionChip({
    super.key,
    required this.submission,
    this.fontSize = kAsanaTableChipFontSize,
    this.preserveFullLabel = false,
    this.displayLabel,
  });

  final String? submission;
  final double fontSize;
  final String? displayLabel;

  /// When true, the pill label is never ellipsized (e.g. home table last column).
  final bool preserveFullLabel;

  static const Color _acceptedBg = Color(0xFF298A00);
  static const Color _returnedBg = Color(0xFF0B0094);

  static (String label, Color bg, Color fg) submissionStyle(String? raw) {
    final lower = (raw?.trim() ?? '').toLowerCase();
    if (lower.isEmpty || lower == 'pending') {
      return ('Pending', const Color(0xFF616161), Colors.white);
    }
    if (lower == 'submitted') {
      return ('Submitted', Colors.red, Colors.white);
    }
    if (lower == 'accepted') {
      return ('Accepted', _acceptedBg, Colors.white);
    }
    if (lower == 'returned') {
      return ('Returned', _returnedBg, Colors.white);
    }
    return (raw!.trim(), const Color(0xFF757575), Colors.white);
  }

  @override
  Widget build(BuildContext context) {
    final (label, bg, fg) = submissionStyle(submission);
    final visibleLabel = displayLabel ?? label;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        visibleLabel,
        style: asanaTextStyle(
          Theme.of(context).textTheme.bodyMedium,
          fontSize: fontSize,
          fontWeight: FontWeight.w600,
          color: fg,
          height: 1.2,
        ),
        maxLines: 1,
        overflow: preserveFullLabel
            ? TextOverflow.visible
            : TextOverflow.ellipsis,
        softWrap: false,
      ),
    );
  }
}

/// Compact label for a proposal stage, agreement, or solution record.
class AsanaProposalValueChip extends StatelessWidget {
  const AsanaProposalValueChip({
    super.key,
    required this.label,
    this.fontSize = kAsanaTableChipFontSize,
  });

  final String label;
  final double fontSize;

  static (Color bg, Color fg) colorsFor(String raw) {
    switch (raw.trim().toLowerCase()) {
      case 'agreed':
      case 'closed':
      case 'completed':
        return (const Color(0xFFE8F5E9), const Color(0xFF2E7D32));
      case 'can take up':
        return (const Color(0xFFF3E8FF), const Color(0xFF6B21A8));
      case 'drafted':
        return (const Color(0xFFE0F7FA), const Color(0xFF006064));
      case 'reviewing':
        return (const Color(0xFFF3E5F5), const Color(0xFF6A1B9A));
      case 'chosen':
        return (const Color(0xFFE0F2F1), const Color(0xFF00695C));
      case 'set aside':
        return (const Color(0xFFECEFF1), const Color(0xFF546E7A));
      case 'working on it':
        return (const Color(0xFFE3F2FD), const Color(0xFF1565C0));
      case 'studying':
      case 'in discussion':
      case 'suggested':
        return (const Color(0xFFE8EAF6), const Color(0xFF3949AB));
      case 'requested':
        return (const Color(0xFFD6E6FF), const Color(0xFF1E40AF));
      case 'received':
        return (const Color(0xFFD1FAE5), const Color(0xFF047857));
      case 'resting':
        return (const Color(0xFFFFF3E0), const Color(0xFFE65100));
      case 'not agreed':
      case 'cannot take up':
      case 'withdrawn':
        return (const Color(0xFFFFEBEE), const Color(0xFFC62828));
      case 'not answered':
        return (const Color(0xFFF5F5F5), const Color(0xFF757575));
      default:
        return (const Color(0xFFECEFF1), const Color(0xFF455A64));
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = label.trim().isEmpty ? '—' : label.trim();
    final (bg, fg) = colorsFor(text);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        text,
        style: asanaTextStyle(
          Theme.of(context).textTheme.bodyMedium,
          fontSize: fontSize,
          fontWeight: FontWeight.w600,
          color: fg,
          height: 1.2,
        ),
        maxLines: 1,
        overflow: TextOverflow.visible,
        softWrap: false,
      ),
    );
  }
}

/// Purple label for a discussion category.
class AsanaDiscussionCategoryChip extends StatelessWidget {
  const AsanaDiscussionCategoryChip({
    super.key,
    required this.label,
    this.fontSize = 11,
  });

  final String label;
  final double fontSize;

  @override
  Widget build(BuildContext context) {
    final text = label.trim().isEmpty ? 'General' : label.trim();
    return _AsanaDiscussionPill(
      label: text,
      background: const Color(0xFF5E35B1),
      foreground: Colors.white,
      fontSize: fontSize,
    );
  }
}

/// Colored label for a discussion status: Open, Resolved, or Closed.
class AsanaDiscussionStatusChip extends StatelessWidget {
  const AsanaDiscussionStatusChip({
    super.key,
    required this.status,
    this.fontSize = 11,
  });

  final String status;
  final double fontSize;

  @override
  Widget build(BuildContext context) {
    final key = status.trim().toLowerCase();
    final (Color background, Color foreground) = switch (key) {
      'resolved' => (const Color(0xFF2E7D32), Colors.white),
      'closed' => (const Color(0xFF546E7A), Colors.white),
      _ => (const Color(0xFF1565C0), Colors.white),
    };
    final text = status.trim().isEmpty ? 'Open' : status.trim();
    return _AsanaDiscussionPill(
      label: text,
      background: background,
      foreground: foreground,
      fontSize: fontSize,
    );
  }
}

class _AsanaDiscussionPill extends StatelessWidget {
  const _AsanaDiscussionPill({
    required this.label,
    required this.background,
    required this.foreground,
    required this.fontSize,
  });

  final String label;
  final Color background;
  final Color foreground;
  final double fontSize;

  @override
  Widget build(BuildContext context) {
    final slideSize = fontSize >= kAsanaTableChipFontSize;
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: 8,
        vertical: slideSize ? 4 : 3,
      ),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        label,
        style: asanaTextStyle(
          Theme.of(context).textTheme.bodyMedium,
          fontSize: fontSize,
          fontWeight: FontWeight.w600,
          color: foreground,
          height: 1.2,
        ),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        softWrap: false,
      ),
    );
  }
}
