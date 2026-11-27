import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../commencement_status.dart';
import '../../priority.dart';
import '../../services/llm_service.dart';
import '../../services/database_service.dart';
import 'asana_project_ai_assistant.dart';
import 'asana_proposal_ai_assistant.dart';
import 'asana_subproject_ai_assistant.dart';
import 'asana_project_milestone_section.dart';
import '../../utils/hk_time.dart';
import '../asana_landing_screen.dart';
import 'asana_detail_widgets.dart';
import 'asana_recurrence.dart';
import 'asana_theme.dart';

/// Which form field an AI suggestion belongs to (for inline placement).
enum AsanaTaskAiFieldKey {
  global,
  taskName,
  description,
  project,
  assignees,
  pic,
  priority,
  complexity,
  startDate,
  dueDate,
  commencementStatus,
  reason,
  comment,
  websiteLink,
  projectStatus,
  recurrence,
  milestones,
  milestoneDescription,
  milestonePercent,
  proposalRaisedByStage,
  proposalRaisedOnStage,
  proposalPlan,
  proposalSolutionLinks,
  proposalMeetingDate,
  proposalMeetingDiscussed,
  proposalMeetingActions,
  proposalMeetingByAgreement,
  proposalMeetingOnAgreement,
  proposalNewMeeting,
  proposalNewSolution,
  proposalRemoveMeeting,
  proposalRemoveSolution,
}

class AsanaAiAuditContext {
  const AsanaAiAuditContext({
    required this.entityType,
    this.entityId,
    this.staffId,
    this.staffDisplayName,
    this.actionType = 'suggest',
  });

  final String entityType;
  final String? entityId;
  final String? staffId;
  final String? staffDisplayName;
  final String actionType;
}

/// Name, description, and comment use full slide width (no label column inset).
bool asanaTaskAiFieldUsesFullWidth(AsanaTaskAiFieldKey key) {
  return key == AsanaTaskAiFieldKey.taskName ||
      key == AsanaTaskAiFieldKey.description ||
      key == AsanaTaskAiFieldKey.reason ||
      key == AsanaTaskAiFieldKey.comment ||
      key == AsanaTaskAiFieldKey.websiteLink ||
      key == AsanaTaskAiFieldKey.recurrence ||
      key == AsanaTaskAiFieldKey.milestones ||
      key == AsanaTaskAiFieldKey.milestoneDescription ||
      key == AsanaTaskAiFieldKey.milestonePercent ||
      key == AsanaTaskAiFieldKey.proposalPlan ||
      key == AsanaTaskAiFieldKey.proposalSolutionLinks ||
      key == AsanaTaskAiFieldKey.proposalMeetingDiscussed ||
      key == AsanaTaskAiFieldKey.proposalMeetingActions ||
      key == AsanaTaskAiFieldKey.proposalNewMeeting ||
      key == AsanaTaskAiFieldKey.proposalNewSolution ||
      key == AsanaTaskAiFieldKey.proposalRemoveMeeting ||
      key == AsanaTaskAiFieldKey.proposalRemoveSolution;
}

/// Theme-derived colors for the AI assistant chrome and suggestion glow.
class AsanaTaskAiColors {
  const AsanaTaskAiColors({
    required this.boxBackground,
    required this.boxBorder,
    required this.accent,
    required this.suggestedLabel,
    required this.cardSurface,
    required this.adoptIcon,
  });

  final Color boxBackground;
  final Color boxBorder;
  final Color accent;
  final Color suggestedLabel;
  final Color cardSurface;
  final Color adoptIcon;

  factory AsanaTaskAiColors.fromPalette(AsanaLandingPalette palette) {
    final accent = palette.accent;
    return AsanaTaskAiColors(
      boxBackground: Color.alphaBlend(
        accent.withValues(alpha: palette.darkChrome ? 0.12 : 0.09),
        palette.content,
      ),
      boxBorder: accent.withValues(alpha: 0.4),
      accent: accent,
      suggestedLabel: accent,
      cardSurface: palette.listSurface,
      adoptIcon: palette.darkChrome
          ? const Color(0xFF66BB6A)
          : Color.lerp(accent, const Color(0xFF2E7D32), 0.45)!,
    );
  }
}

/// Current form values + pick lists (for LLM context and name resolution).
class AsanaTaskAiFormSnapshot {
  const AsanaTaskAiFormSnapshot({
    required this.name,
    required this.description,
    required this.commentDraft,
    required this.projectLabel,
    required this.projectDescription,
    required this.assigneesLabel,
    required this.picLabel,
    required this.priority,
    required this.complexity,
    required this.commencementStatus,
    required this.startDate,
    required this.dueDate,
    required this.reason,
    required this.projects,
    required this.staff,
    required this.canSuggestProject,
    required this.canSuggestAssignees,
    required this.selectedAssigneeIds,
    this.selectedProjectId,
    this.picAssigneeId,
    this.websiteAttachments = const [],
    this.canSuggestRecurrence = false,
    this.recurrenceEnabled = false,
    this.recurrence,
  });

  final String name;
  final String description;
  final String commentDraft;
  final String projectLabel;
  final String projectDescription;
  final String assigneesLabel;
  final String picLabel;
  final int priority;
  final String complexity;
  final String commencementStatus;
  final DateTime? startDate;
  final DateTime? dueDate;
  final String reason;
  final List<({String id, String name})> projects;
  final List<({String id, String name})> staff;
  final bool canSuggestProject;
  final bool canSuggestAssignees;
  final Set<String> selectedAssigneeIds;
  final String? selectedProjectId;
  final String? picAssigneeId;
  final List<({String url, String description})> websiteAttachments;
  final bool canSuggestRecurrence;
  final bool recurrenceEnabled;
  final AsanaRecurrenceDraft? recurrence;

  String buildLlmContext() {
    final buf = StringBuffer()
      ..writeln('Today (Hong Kong): ${_ymd(HkTime.todayDateOnlyHk())}')
      ..writeln(_relativeDateInstruction())
      ..writeln(
        'Current form values (user may change; suggest only what the prompt implies):',
      )
      ..writeln('- name: ${name.isEmpty ? "(empty)" : name}')
      ..writeln(
        '- description: ${description.isEmpty ? "(empty)" : description}',
      )
      ..writeln(
        '- comment (draft, posted on save): ${commentDraft.isEmpty ? "(empty)" : commentDraft}',
      )
      ..writeln('- project: ${projectLabel.isEmpty ? "(none)" : projectLabel}')
      ..writeln(
        '- project description: ${projectDescription.isEmpty ? "(empty)" : projectDescription}',
      )
      ..writeln(
        '- assignees: ${assigneesLabel.isEmpty ? "(none)" : assigneesLabel}',
      )
      ..writeln('- PIC: ${picLabel.isEmpty ? "(none)" : picLabel}')
      ..writeln('- priority: ${priorityToDisplayName(priority)}')
      ..writeln(
        '- commence: ${normalizeCommencementStatus(commencementStatus)}',
      )
      ..writeln('- complexity: ${complexity.isEmpty ? "(empty)" : complexity}')
      ..writeln(
        '- start date: ${startDate == null ? "(empty)" : _ymd(startDate!)}',
      )
      ..writeln('- due date: ${dueDate == null ? "(empty)" : _ymd(dueDate!)}')
      ..writeln(
        '- reason for long duration: ${reason.isEmpty ? "(empty)" : reason}',
      );
    _appendRecurrenceContext(
      buf,
      canSuggest: canSuggestRecurrence,
      enabled: recurrenceEnabled,
      draft: recurrence,
    );

    if (websiteAttachments.isNotEmpty) {
      buf.writeln('Current website link attachments:');
      for (final w in websiteAttachments) {
        buf.writeln(
          '- ${w.url} — ${w.description.isEmpty ? "(no description)" : w.description}',
        );
      }
    } else {
      buf.writeln('Current website link attachments: (none)');
    }

    if (canSuggestProject && projects.isNotEmpty) {
      buf.writeln(
        'Available projects: ${projects.map((p) => p.name).join('; ')}',
      );
    }
    if (canSuggestAssignees && staff.isNotEmpty) {
      buf.writeln('Available staff: ${staff.map((s) => s.name).join('; ')}');
    }
    buf.writeln('Priority options: Standard, URGENT');
    buf.writeln('Commence options: Commenced, To be commenced');
    buf.writeln('Complexity options: Low, Medium, High');
    return buf.toString();
  }

  static void _appendRecurrenceContext(
    StringBuffer buf, {
    required bool canSuggest,
    required bool enabled,
    required AsanaRecurrenceDraft? draft,
  }) {
    if (!canSuggest) {
      buf.writeln(
        'Recurrence cannot be suggested on this slide (create-only). Omit recurrence.',
      );
      return;
    }
    buf.writeln(
      '- recurrence: ${asanaFormatRecurrenceSummary(draft ?? AsanaRecurrenceDraft.seeded(), enabled: enabled)}',
    );
    buf.writeln(
      'Recurrence options: frequency Daily/Weekly/Monthly/Yearly; dailyMode everyNDays or everyWeekday; '
      'weeklyWeekdays Monday–Sunday; monthlyMode dayOfMonth or nthWeekday; '
      'weekdayNth First/Second/Third/Fourth/Last; yearlyMode monthDay or nthWeekdayOfMonth; '
      'endMode byDate or afterCount (1–52); workingDays 1–99 (Standard default 4, URGENT default 2).',
    );
  }

  static String _ymd(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  static String relativeDateInstruction() => _relativeDateInstruction();

  static String _relativeDateInstruction() {
    final today = HkTime.todayDateOnlyHk();
    final nextMonday = _nextWeekday(today, DateTime.monday);
    return 'Relative date reference: today is ${_weekdayName(today.weekday)}. '
        'Calculate "next Monday" from Today (Hong Kong); for today ${_ymd(today)}, next Monday is ${_ymd(nextMonday)}.';
  }

  static DateTime _nextWeekday(DateTime from, int weekday) {
    var delta = (weekday - from.weekday) % DateTime.daysPerWeek;
    if (delta == 0) delta = DateTime.daysPerWeek;
    return DateTime(from.year, from.month, from.day).add(Duration(days: delta));
  }

  static String _weekdayName(int weekday) {
    return const {
          DateTime.monday: 'Monday',
          DateTime.tuesday: 'Tuesday',
          DateTime.wednesday: 'Wednesday',
          DateTime.thursday: 'Thursday',
          DateTime.friday: 'Friday',
          DateTime.saturday: 'Saturday',
          DateTime.sunday: 'Sunday',
        }[weekday] ??
        '';
  }
}

/// Task-field assistant (create / creator edit) vs comment-only (assignees, etc.).
enum AsanaTaskAiAssistantMode {
  taskFields,
  commentOnly,
  projectFields,
  subprojectFields,
  subtaskFields,
  proposalFields,
}

class AsanaSubtaskAiFormSnapshot {
  const AsanaSubtaskAiFormSnapshot({
    required this.subtaskName,
    required this.description,
    required this.currentComment,
    required this.assigneesLabel,
    required this.picLabel,
    required this.priority,
    required this.complexity,
    required this.commencementStatus,
    required this.startDate,
    required this.dueDate,
    required this.canEditName,
    required this.canEditReason,
    required this.reason,
    required this.parentTaskContext,
    required this.staff,
    required this.canSuggestAssignees,
    required this.selectedAssigneeIds,
    this.picAssigneeId,
    this.websiteAttachments = const [],
    this.canSuggestRecurrence = false,
    this.recurrenceEnabled = false,
    this.recurrence,
  });

  final String subtaskName;
  final String description;
  final String currentComment;
  final String assigneesLabel;
  final String picLabel;
  final int priority;
  final String complexity;
  final String commencementStatus;
  final DateTime? startDate;
  final DateTime? dueDate;
  final bool canEditName;
  final bool canEditReason;
  final String reason;
  final String parentTaskContext;
  final List<({String id, String name})> staff;
  final bool canSuggestAssignees;
  final Set<String> selectedAssigneeIds;
  final String? picAssigneeId;
  final List<({String url, String description})> websiteAttachments;
  final bool canSuggestRecurrence;
  final bool recurrenceEnabled;
  final AsanaRecurrenceDraft? recurrence;

  String buildLlmContext() {
    final buf = StringBuffer()
      ..writeln(
        'Today (Hong Kong): ${AsanaTaskAiFormSnapshot._ymd(HkTime.todayDateOnlyHk())}',
      )
      ..writeln(AsanaTaskAiFormSnapshot._relativeDateInstruction())
      ..writeln('Parent task details (read-only context):')
      ..writeln(
        parentTaskContext.trim().isEmpty
            ? "(no details provided)"
            : parentTaskContext.trim(),
      )
      ..writeln('\nSub-task fields:')
      ..writeln('- name: ${subtaskName.isEmpty ? "(unnamed)" : subtaskName}')
      ..writeln(
        '- description: ${description.isEmpty ? "(empty)" : description}',
      )
      ..writeln(
        '- reason for long duration: ${reason.isEmpty ? "(empty)" : reason}',
      )
      ..writeln(
        '- comment (draft, posted on save): ${currentComment.isEmpty ? "(empty)" : currentComment}',
      )
      ..writeln(
        '- assignees: ${assigneesLabel.isEmpty ? "(none)" : assigneesLabel}',
      )
      ..writeln('- PIC: ${picLabel.isEmpty ? "(none)" : picLabel}')
      ..writeln('- priority: ${priorityToDisplayName(priority)}')
      ..writeln(
        '- commence: ${normalizeCommencementStatus(commencementStatus)}',
      )
      ..writeln('- complexity: ${complexity.isEmpty ? "(empty)" : complexity}')
      ..writeln(
        '- start date: ${startDate == null ? "(empty)" : AsanaTaskAiFormSnapshot._ymd(startDate!)}',
      )
      ..writeln(
        '- due date: ${dueDate == null ? "(empty)" : AsanaTaskAiFormSnapshot._ymd(dueDate!)}',
      );
    AsanaTaskAiFormSnapshot._appendRecurrenceContext(
      buf,
      canSuggest: canSuggestRecurrence,
      enabled: recurrenceEnabled,
      draft: recurrence,
    );

    if (websiteAttachments.isNotEmpty) {
      buf.writeln('Current website link attachments:');
      for (final w in websiteAttachments) {
        buf.writeln(
          '- ${w.url} — ${w.description.isEmpty ? "(no description)" : w.description}',
        );
      }
    } else {
      buf.writeln('Current website link attachments: (none)');
    }

    if (canEditName) {
      final editable = [
        'name',
        'description',
        if (canSuggestAssignees) 'assignees',
        if (canSuggestAssignees) 'PIC',
        'priority',
        'commencementStatus',
        'complexity',
        'startDate',
        'dueDate',
        if (canEditReason) 'reason',
        'comment',
        'websiteLinks',
        if (canSuggestRecurrence) 'recurrence',
      ];
      buf.writeln('\nYou may suggest changes to: ${editable.join(', ')}.');
    } else {
      final editable = [
        'description',
        if (canSuggestAssignees) 'assignees',
        if (canSuggestAssignees) 'PIC',
        'priority',
        'commencementStatus',
        'complexity',
        'startDate',
        'dueDate',
        if (canEditReason) 'reason',
        'comment',
        'websiteLinks',
        if (canSuggestRecurrence) 'recurrence',
      ];
      buf.writeln(
        '\nYou may suggest changes to: ${editable.join(', ')}. (name is NOT modifiable by this user)',
      );
    }
    if (canSuggestAssignees && staff.isNotEmpty) {
      buf.writeln(
        'Available staff for sub-task assignees and PIC: ${staff.map((s) => s.name).join('; ')}',
      );
    }
    buf.writeln('Priority options: Standard, URGENT');
    buf.writeln('Commence options: Commenced, To be commenced');
    buf.writeln('Complexity options: Low, Medium, High');
    return buf.toString();
  }
}

class AsanaSubtaskAiSuggestionBuilder {
  static List<AsanaTaskAiSuggestionLine> build({
    required Map<String, dynamic> raw,
    required AsanaSubtaskAiFormSnapshot form,
    required void Function(String name)? applyName,
    required void Function(String description)? applyDescription,
    required void Function(Set<String> assigneeIds)? applyAssignees,
    required void Function(String picAssigneeId)? applyPic,
    required void Function(int priority)? applyPriority,
    required void Function(String commencementStatus)? applyCommencementStatus,
    required void Function(String complexity)? applyComplexity,
    required void Function(DateTime start)? applyStartDate,
    required void Function(DateTime due)? applyDueDate,
    required void Function(String reason)? applyReason,
    required void Function(String comment) applyComment,
    required void Function(String url, String description)? applyWebsiteLink,
    void Function(AsanaRecurrenceDraft draft, {required bool enabled})?
    applyRecurrence,
    String userPrompt = '',
  }) {
    final lines = <AsanaTaskAiSuggestionLine>[];

    DateTime? proposedStart;
    DateTime? proposedDue;
    final startRaw = AsanaTaskAiSuggestionBuilder._str(raw['startDate']);
    final dueRaw = AsanaTaskAiSuggestionBuilder._str(raw['dueDate']);
    if (startRaw != null) {
      proposedStart = AsanaTaskAiSuggestionBuilder._parseYmd(startRaw);
    }
    if (dueRaw != null) {
      proposedDue = AsanaTaskAiSuggestionBuilder._parseYmd(dueRaw);
    }

    var datesBlocked = false;
    final recurrenceOn =
        AsanaTaskAiSuggestionBuilder.appendRecurrenceSuggestions(
          lines: lines,
          raw: raw['recurrence'],
          canSuggest: form.canSuggestRecurrence,
          currentEnabled: form.recurrenceEnabled,
          currentDraft: form.recurrence,
          apply: applyRecurrence,
          userPrompt: userPrompt,
        );
    if (recurrenceOn) {
      datesBlocked = true;
    } else if (proposedStart != null &&
        proposedDue != null &&
        AsanaTaskAiSuggestionBuilder._dateOnly(
          proposedStart,
        ).isAfter(AsanaTaskAiSuggestionBuilder._dateOnly(proposedDue))) {
      datesBlocked = true;
      lines.add(
        const AsanaTaskAiSuggestionLine.info(
          'Start and due dates were not suggested because the start date would be after the due date.',
          fieldKey: AsanaTaskAiFieldKey.startDate,
        ),
      );
    }

    if (form.canEditName && applyName != null) {
      final name = AsanaTaskAiSuggestionBuilder._str(raw['name']);
      if (name != null &&
          name.isNotEmpty &&
          !AsanaTaskAiSuggestionBuilder._sameNormalizedText(
            name,
            form.subtaskName,
          )) {
        lines.add(
          AsanaTaskAiSuggestionLine.adopt(
            fieldKey: AsanaTaskAiFieldKey.taskName,
            fieldLabel: 'Sub-task name',
            currentValue: AsanaTaskAiSuggestionLine._displayCurrent(
              form.subtaskName,
            ),
            suggestedText: name,
            onAdopt: () => applyName(name),
          ),
        );
      }
    }

    final desc = AsanaTaskAiSuggestionBuilder._str(raw['description']);
    if (applyDescription != null &&
        desc != null &&
        desc.isNotEmpty &&
        !AsanaTaskAiSuggestionBuilder._sameNormalizedText(
          desc,
          form.description,
        )) {
      lines.add(
        AsanaTaskAiSuggestionLine.adopt(
          fieldKey: AsanaTaskAiFieldKey.description,
          fieldLabel: 'Description',
          currentValue: AsanaTaskAiSuggestionLine._displayCurrent(
            form.description,
          ),
          suggestedText: desc,
          onAdopt: () => applyDescription(desc),
        ),
      );
    }

    if (form.canSuggestAssignees && applyAssignees != null) {
      var workingAssignees = Set<String>.from(form.selectedAssigneeIds);
      final names = AsanaTaskAiSuggestionBuilder._stringList(
        raw['assigneeNames'],
      );
      var resolvedFromPrompt = <String>{};
      if (names.isNotEmpty) {
        final missing = <String>[];
        for (final n in names) {
          final ids = AsanaTaskAiSuggestionBuilder._matchStaffIds(
            n,
            form.staff,
          );
          if (ids.isEmpty) {
            missing.add(n);
          } else {
            resolvedFromPrompt.addAll(ids);
          }
        }
        if (missing.isNotEmpty) {
          lines.add(
            AsanaTaskAiSuggestionLine.info(
              'Could not match assignee(s): ${missing.join(', ')}',
              fieldKey: AsanaTaskAiFieldKey.assignees,
            ),
          );
        }
        if (resolvedFromPrompt.isNotEmpty) {
          workingAssignees = resolvedFromPrompt;
        }
      }

      String? proposedPicId;
      final picName = AsanaTaskAiSuggestionBuilder._str(raw['picName']);
      if (picName != null && picName.isNotEmpty) {
        final picIds = AsanaTaskAiSuggestionBuilder._matchStaffIds(
          picName,
          form.staff,
        );
        if (picIds.isEmpty) {
          lines.add(
            AsanaTaskAiSuggestionLine.info(
              'PIC "$picName" was not found in the staff list.',
              fieldKey: AsanaTaskAiFieldKey.pic,
            ),
          );
        } else if (picIds.length > 1) {
          lines.add(
            AsanaTaskAiSuggestionLine.info(
              'Several staff match "$picName": '
              '${AsanaTaskAiSuggestionBuilder._staffNamesForIds(picIds, form.staff)}. Choose PIC manually.',
              fieldKey: AsanaTaskAiFieldKey.pic,
            ),
          );
        } else {
          proposedPicId = picIds.single;
        }
      }

      if (AsanaTaskAiSuggestionBuilder.singleNamedAssigneeIsPicOnly(
        resolvedAssignees: resolvedFromPrompt,
        proposedPicId: proposedPicId,
        assigneeNamesProvided: names.isNotEmpty,
      )) {
        proposedPicId ??= resolvedFromPrompt.single;
        workingAssignees = Set<String>.from(form.selectedAssigneeIds);
      } else if (proposedPicId != null) {
        workingAssignees = {...workingAssignees}..remove(proposedPicId);
      }

      if (!AsanaTaskAiSuggestionBuilder._sameIdSet(
        workingAssignees,
        form.selectedAssigneeIds,
      )) {
        final label = AsanaTaskAiSuggestionBuilder._staffNamesForIds(
          workingAssignees.toList(),
          form.staff,
        );
        final ids = workingAssignees;
        lines.add(
          AsanaTaskAiSuggestionLine.adopt(
            fieldKey: AsanaTaskAiFieldKey.assignees,
            fieldLabel: 'Assignees',
            currentValue: AsanaTaskAiSuggestionLine._displayCurrent(
              form.assigneesLabel,
            ),
            suggestedText: label,
            onAdopt: () => applyAssignees(ids),
          ),
        );
      }

      if (applyPic != null &&
          proposedPicId != null &&
          proposedPicId != form.picAssigneeId) {
        final picId = proposedPicId;
        lines.add(
          AsanaTaskAiSuggestionLine.adopt(
            fieldKey: AsanaTaskAiFieldKey.pic,
            fieldLabel: 'PIC',
            currentValue: AsanaTaskAiSuggestionLine._displayCurrent(
              form.picLabel,
            ),
            suggestedText: AsanaTaskAiSuggestionBuilder._staffNameForId(
              picId,
              form.staff,
            ),
            onAdopt: () => applyPic(picId),
          ),
        );
      }
    }

    final pr = AsanaTaskAiSuggestionBuilder._str(raw['priority']);
    if (applyPriority != null && pr != null && pr.isNotEmpty) {
      final p = AsanaTaskAiSuggestionBuilder._parsePriority(pr);
      if (p == null) {
        lines.add(
          AsanaTaskAiSuggestionLine.info(
            'Priority "$pr" was not recognized (use Standard or URGENT).',
            fieldKey: AsanaTaskAiFieldKey.priority,
          ),
        );
      } else if (p != form.priority) {
        lines.add(
          AsanaTaskAiSuggestionLine.adopt(
            fieldKey: AsanaTaskAiFieldKey.priority,
            fieldLabel: 'Priority',
            currentValue: priorityToDisplayName(form.priority),
            suggestedText: priorityToDisplayName(p),
            onAdopt: () => applyPriority(p),
          ),
        );
      }
    }

    if (applyCommencementStatus != null) {
      AsanaTaskAiSuggestionBuilder.appendCommencementSuggestion(
        lines: lines,
        commencementRaw: AsanaTaskAiSuggestionBuilder._str(
          raw['commencementStatus'],
        ),
        userPrompt: userPrompt,
        currentStatus: form.commencementStatus,
        recurrenceOn: recurrenceOn,
        hasProposedDates: proposedStart != null || proposedDue != null,
        apply: applyCommencementStatus,
      );
    }

    final complexityRaw = AsanaTaskAiSuggestionBuilder._str(raw['complexity']);
    if (applyComplexity != null &&
        complexityRaw != null &&
        complexityRaw.isNotEmpty) {
      final complexity = AsanaTaskAiSuggestionBuilder._parseComplexity(
        complexityRaw,
      );
      if (complexity == null) {
        lines.add(
          AsanaTaskAiSuggestionLine.info(
            'Complexity "$complexityRaw" was not recognized (use Low, Medium, or High).',
            fieldKey: AsanaTaskAiFieldKey.complexity,
          ),
        );
      } else {
        lines.add(
          AsanaTaskAiSuggestionLine.adopt(
            fieldKey: AsanaTaskAiFieldKey.complexity,
            fieldLabel: 'Complexity',
            currentValue: AsanaTaskAiSuggestionLine._displayCurrent(
              form.complexity,
            ),
            suggestedText: complexity,
            onAdopt: () => applyComplexity(complexity),
          ),
        );
      }
    }

    if (!datesBlocked) {
      final start = proposedStart;
      if (applyStartDate != null &&
          start != null &&
          !AsanaTaskAiSuggestionBuilder._sameDateOnly(start, form.startDate)) {
        lines.add(
          AsanaTaskAiSuggestionLine.adopt(
            fieldKey: AsanaTaskAiFieldKey.startDate,
            fieldLabel: 'Start date',
            currentValue: form.startDate == null
                ? '(empty)'
                : AsanaTaskAiSuggestionBuilder._formatDisplayDate(
                    form.startDate!,
                  ),
            suggestedText: AsanaTaskAiSuggestionBuilder._formatDisplayDate(
              start,
            ),
            onAdopt: () => applyStartDate(start),
          ),
        );
      } else if (startRaw != null && startRaw.isNotEmpty && start == null) {
        lines.add(
          AsanaTaskAiSuggestionLine.info(
            'Start date "$startRaw" could not be parsed (use YYYY-MM-DD).',
            fieldKey: AsanaTaskAiFieldKey.startDate,
          ),
        );
      }

      final due = proposedDue;
      if (applyDueDate != null &&
          due != null &&
          !AsanaTaskAiSuggestionBuilder._sameDateOnly(due, form.dueDate)) {
        lines.add(
          AsanaTaskAiSuggestionLine.adopt(
            fieldKey: AsanaTaskAiFieldKey.dueDate,
            fieldLabel: 'Due date',
            currentValue: form.dueDate == null
                ? '(empty)'
                : AsanaTaskAiSuggestionBuilder._formatDisplayDate(
                    form.dueDate!,
                  ),
            suggestedText: AsanaTaskAiSuggestionBuilder._formatDisplayDate(due),
            onAdopt: () => applyDueDate(due),
          ),
        );
      } else if (dueRaw != null && dueRaw.isNotEmpty && due == null) {
        lines.add(
          AsanaTaskAiSuggestionLine.info(
            'Due date "$dueRaw" could not be parsed (use YYYY-MM-DD).',
            fieldKey: AsanaTaskAiFieldKey.dueDate,
          ),
        );
      }
    }

    if (form.canEditReason && applyReason != null) {
      final reason = AsanaTaskAiSuggestionBuilder._str(raw['reason']);
      if (reason != null &&
          reason.isNotEmpty &&
          !AsanaTaskAiSuggestionBuilder._sameNormalizedText(
            reason,
            form.reason,
          )) {
        lines.add(
          AsanaTaskAiSuggestionLine.adopt(
            fieldKey: AsanaTaskAiFieldKey.reason,
            fieldLabel: 'Reason',
            currentValue: AsanaTaskAiSuggestionLine._displayCurrent(
              form.reason,
            ),
            suggestedText: reason,
            onAdopt: () => applyReason(reason),
          ),
        );
      }
    }

    final comment = AsanaTaskAiSuggestionBuilder._str(raw['comment']);
    if (comment != null && comment.isNotEmpty) {
      lines.add(
        AsanaTaskAiSuggestionLine.adopt(
          fieldKey: AsanaTaskAiFieldKey.comment,
          fieldLabel: 'Comment',
          currentValue: AsanaTaskAiSuggestionLine._displayCurrent(
            form.currentComment,
          ),
          suggestedText: comment,
          onAdopt: () => applyComment(comment),
        ),
      );
    }

    if (applyWebsiteLink != null) {
      final wList = AsanaTaskAiSuggestionBuilder._websiteLinksList(
        raw['websiteLinks'],
      );
      for (var i = 0; i < wList.length; i++) {
        final link = wList[i];
        final display = link.description.trim().isEmpty
            ? link.url
            : '${link.url}\n${link.description.trim()}';
        lines.add(
          AsanaTaskAiSuggestionLine.adopt(
            fieldKey: AsanaTaskAiFieldKey.websiteLink,
            linkIndex: i,
            fieldLabel: 'Website link',
            currentValue: '(none)',
            suggestedText: display,
            onAdopt: () => applyWebsiteLink(link.url, link.description),
          ),
        );
      }
    }

    asanaDropDescriptionWithoutName(lines);
    if (lines.isEmpty) {
      return [
        const AsanaTaskAiSuggestionLine.info(
          'No changes suggested from this prompt.',
        ),
      ];
    }
    return lines;
  }
}

/// A description suggestion is only shown together with a name suggestion.
void asanaDropDescriptionWithoutName(List<AsanaTaskAiSuggestionLine> lines) {
  final hasName = lines.any(
    (line) => line.adoptable && line.fieldKey == AsanaTaskAiFieldKey.taskName,
  );
  if (hasName) return;
  lines.removeWhere((line) => line.fieldKey == AsanaTaskAiFieldKey.description);
}

/// Context for comment-only assistant.
class AsanaCommentAiFormSnapshot {
  const AsanaCommentAiFormSnapshot({
    required this.taskName,
    required this.currentComment,
    this.websiteAttachments = const [],
  });

  final String taskName;
  final String currentComment;
  final List<({String url, String description})> websiteAttachments;

  String buildLlmContext() {
    final buf = StringBuffer()
      ..writeln('Task: ${taskName.isEmpty ? "(unnamed task)" : taskName}')
      ..writeln(
        'Current comment draft: ${currentComment.isEmpty ? "(empty)" : currentComment}',
      );

    if (websiteAttachments.isNotEmpty) {
      buf.writeln('Current website link attachments:');
      for (final w in websiteAttachments) {
        buf.writeln(
          '- ${w.url} — ${w.description.isEmpty ? "(no description)" : w.description}',
        );
      }
    } else {
      buf.writeln('Current website link attachments: (none)');
    }

    buf.writeln(
      '\nYou may ONLY suggest an improved comment body or websiteLinks. Do not change task name, dates, assignees, or any other task field.',
    );
    return buf.toString();
  }
}

/// One adoptable suggestion or a skip / info line.
class AsanaTaskAiSuggestionLine {
  const AsanaTaskAiSuggestionLine.adopt({
    required this.fieldKey,
    required this.fieldLabel,
    required this.currentValue,
    required this.suggestedText,
    required this.onAdopt,
    this.linkIndex,
  }) : message = null,
       adoptable = true,
       isWarning = false;

  const AsanaTaskAiSuggestionLine.info(
    this.message, {
    this.fieldKey = AsanaTaskAiFieldKey.global,
    this.isWarning = false,
  }) : fieldLabel = null,
       linkIndex = null,
       currentValue = null,
       suggestedText = null,
       onAdopt = null,
       adoptable = false;

  const AsanaTaskAiSuggestionLine.warning(this.message)
    : fieldKey = AsanaTaskAiFieldKey.global,
      linkIndex = null,
      fieldLabel = null,
      currentValue = null,
      suggestedText = null,
      onAdopt = null,
      adoptable = false,
      isWarning = true;

  final AsanaTaskAiFieldKey fieldKey;

  /// Set for [AsanaTaskAiFieldKey.websiteLink] rows (multiple per analyse).
  final int? linkIndex;
  final String? fieldLabel;
  final String? currentValue;
  final String? suggestedText;
  final String? message;
  final VoidCallback? onAdopt;
  final bool adoptable;
  final bool isWarning;

  static String displayCurrent(String value) =>
      value.trim().isEmpty ? '(empty)' : value.trim();

  static String _displayCurrent(String value) => displayCurrent(value);
}

/// Validates LLM JSON and builds adoptable lines (no auto-apply).
class AsanaTaskAiSuggestionBuilder {
  static List<AsanaTaskAiSuggestionLine> build({
    required Map<String, dynamic> raw,
    required AsanaTaskAiFormSnapshot form,
    required AsanaTaskAiApply apply,
    String userPrompt = '',
  }) {
    final lines = <AsanaTaskAiSuggestionLine>[];

    DateTime? proposedStart;
    DateTime? proposedDue;
    final startRaw = _str(raw['startDate']);
    final dueRaw = _str(raw['dueDate']);
    if (startRaw != null) proposedStart = _parseYmd(startRaw);
    if (dueRaw != null) proposedDue = _parseYmd(dueRaw);

    var datesBlocked = false;
    final recurrenceOn = appendRecurrenceSuggestions(
      lines: lines,
      raw: raw['recurrence'],
      canSuggest: form.canSuggestRecurrence,
      currentEnabled: form.recurrenceEnabled,
      currentDraft: form.recurrence,
      apply: apply.applyRecurrence,
      userPrompt: userPrompt,
    );
    if (recurrenceOn) {
      datesBlocked = true;
    } else if (proposedStart != null &&
        proposedDue != null &&
        _dateOnly(proposedStart).isAfter(_dateOnly(proposedDue))) {
      datesBlocked = true;
      lines.add(
        const AsanaTaskAiSuggestionLine.info(
          'Start and due dates were not suggested because the start date would be after the due date.',
          fieldKey: AsanaTaskAiFieldKey.startDate,
        ),
      );
    }

    final name = _str(raw['name']);
    if (name != null &&
        name.isNotEmpty &&
        !_sameNormalizedText(name, form.name)) {
      lines.add(
        AsanaTaskAiSuggestionLine.adopt(
          fieldKey: AsanaTaskAiFieldKey.taskName,
          fieldLabel: 'Task name',
          currentValue: AsanaTaskAiSuggestionLine._displayCurrent(form.name),
          suggestedText: name,
          onAdopt: () => apply.applyName(name),
        ),
      );
    }

    final desc = _str(raw['description']);
    if (desc != null &&
        desc.isNotEmpty &&
        !_sameNormalizedText(desc, form.description)) {
      lines.add(
        AsanaTaskAiSuggestionLine.adopt(
          fieldKey: AsanaTaskAiFieldKey.description,
          fieldLabel: 'Description',
          currentValue: AsanaTaskAiSuggestionLine._displayCurrent(
            form.description,
          ),
          suggestedText: desc,
          onAdopt: () => apply.applyDescription(desc),
        ),
      );
    }

    final comment = _str(raw['comment']);
    if (comment != null &&
        comment.isNotEmpty &&
        !_sameNormalizedText(comment, form.commentDraft)) {
      lines.add(
        AsanaTaskAiSuggestionLine.adopt(
          fieldKey: AsanaTaskAiFieldKey.comment,
          fieldLabel: 'Comment',
          currentValue: AsanaTaskAiSuggestionLine._displayCurrent(
            form.commentDraft,
          ),
          suggestedText: comment,
          onAdopt: () => apply.applyComment(comment),
        ),
      );
    }

    final reason = _str(raw['reason']);
    if (reason != null &&
        reason.isNotEmpty &&
        !_sameNormalizedText(reason, form.reason)) {
      lines.add(
        AsanaTaskAiSuggestionLine.adopt(
          fieldKey: AsanaTaskAiFieldKey.reason,
          fieldLabel: 'Reason',
          currentValue: AsanaTaskAiSuggestionLine._displayCurrent(form.reason),
          suggestedText: reason,
          onAdopt: () => apply.applyReason(reason),
        ),
      );
    }

    if (form.canSuggestProject) {
      final projName = _str(raw['projectName']);
      if (projName != null && projName.isNotEmpty) {
        final id = _matchProjectId(projName, form.projects);
        if (id == null) {
          lines.add(
            AsanaTaskAiSuggestionLine.info(
              'Project "$projName" was not found in your project list.',
              fieldKey: AsanaTaskAiFieldKey.project,
            ),
          );
        } else if (id != form.selectedProjectId) {
          lines.add(
            AsanaTaskAiSuggestionLine.adopt(
              fieldKey: AsanaTaskAiFieldKey.project,
              fieldLabel: 'Project',
              currentValue: AsanaTaskAiSuggestionLine._displayCurrent(
                form.projectLabel,
              ),
              suggestedText: projName,
              onAdopt: () => apply.applyProject(id),
            ),
          );
        }
      }
    }

    if (form.canSuggestAssignees) {
      var workingAssignees = Set<String>.from(form.selectedAssigneeIds);
      final names = _stringList(raw['assigneeNames']);
      var resolvedFromPrompt = <String>{};
      if (names.isNotEmpty) {
        final missing = <String>[];
        for (final n in names) {
          final ids = _matchStaffIds(n, form.staff);
          if (ids.isEmpty) {
            missing.add(n);
          } else {
            resolvedFromPrompt.addAll(ids);
          }
        }
        if (missing.isNotEmpty) {
          lines.add(
            AsanaTaskAiSuggestionLine.info(
              'Could not match assignee(s): ${missing.join(', ')}',
              fieldKey: AsanaTaskAiFieldKey.assignees,
            ),
          );
        }
        if (resolvedFromPrompt.isNotEmpty) {
          workingAssignees = resolvedFromPrompt;
        }
      }

      String? proposedPicId;
      final picName = _str(raw['picName']);
      if (picName != null && picName.isNotEmpty) {
        final picIds = _matchStaffIds(picName, form.staff);
        if (picIds.isEmpty) {
          lines.add(
            AsanaTaskAiSuggestionLine.info(
              'PIC "$picName" was not found in the staff list.',
              fieldKey: AsanaTaskAiFieldKey.pic,
            ),
          );
        } else if (picIds.length > 1) {
          lines.add(
            AsanaTaskAiSuggestionLine.info(
              'Several staff match "$picName": '
              '${_staffNamesForIds(picIds, form.staff)}. Choose PIC manually.',
              fieldKey: AsanaTaskAiFieldKey.pic,
            ),
          );
        } else {
          proposedPicId = picIds.single;
        }
      }

      if (singleNamedAssigneeIsPicOnly(
        resolvedAssignees: resolvedFromPrompt,
        proposedPicId: proposedPicId,
        assigneeNamesProvided: names.isNotEmpty,
      )) {
        proposedPicId ??= resolvedFromPrompt.single;
        workingAssignees = Set<String>.from(form.selectedAssigneeIds);
      } else if (proposedPicId != null) {
        workingAssignees = {...workingAssignees}..remove(proposedPicId);
      }

      if (!_sameIdSet(workingAssignees, form.selectedAssigneeIds)) {
        final label = _staffNamesForIds(workingAssignees.toList(), form.staff);
        final ids = workingAssignees;
        lines.add(
          AsanaTaskAiSuggestionLine.adopt(
            fieldKey: AsanaTaskAiFieldKey.assignees,
            fieldLabel: 'Assignees',
            currentValue: AsanaTaskAiSuggestionLine._displayCurrent(
              form.assigneesLabel,
            ),
            suggestedText: label,
            onAdopt: () => apply.applyAssignees(ids),
          ),
        );
      }

      if (proposedPicId != null && proposedPicId != form.picAssigneeId) {
        final picId = proposedPicId;
        lines.add(
          AsanaTaskAiSuggestionLine.adopt(
            fieldKey: AsanaTaskAiFieldKey.pic,
            fieldLabel: 'PIC',
            currentValue: AsanaTaskAiSuggestionLine._displayCurrent(
              form.picLabel,
            ),
            suggestedText: _staffNameForId(picId, form.staff),
            onAdopt: () => apply.applyPic(picId),
          ),
        );
      }
    }

    final pr = _str(raw['priority']);
    if (pr != null && pr.isNotEmpty) {
      final p = _parsePriority(pr);
      if (p == null) {
        lines.add(
          AsanaTaskAiSuggestionLine.info(
            'Priority "$pr" was not recognized (use Standard or URGENT).',
            fieldKey: AsanaTaskAiFieldKey.priority,
          ),
        );
      } else if (p != form.priority) {
        lines.add(
          AsanaTaskAiSuggestionLine.adopt(
            fieldKey: AsanaTaskAiFieldKey.priority,
            fieldLabel: 'Priority',
            currentValue: priorityToDisplayName(form.priority),
            suggestedText: priorityToDisplayName(p),
            onAdopt: () => apply.applyPriority(p),
          ),
        );
      }
    }

    appendCommencementSuggestion(
      lines: lines,
      commencementRaw: _str(raw['commencementStatus']),
      userPrompt: userPrompt,
      currentStatus: form.commencementStatus,
      recurrenceOn: recurrenceOn,
      hasProposedDates: proposedStart != null || proposedDue != null,
      apply: apply.applyCommencementStatus,
    );

    final complexityRaw = _str(raw['complexity']);
    if (complexityRaw != null && complexityRaw.isNotEmpty) {
      final complexity = _parseComplexity(complexityRaw);
      if (complexity == null) {
        lines.add(
          AsanaTaskAiSuggestionLine.info(
            'Complexity "$complexityRaw" was not recognized (use Low, Medium, or High).',
            fieldKey: AsanaTaskAiFieldKey.complexity,
          ),
        );
      } else {
        lines.add(
          AsanaTaskAiSuggestionLine.adopt(
            fieldKey: AsanaTaskAiFieldKey.complexity,
            fieldLabel: 'Complexity',
            currentValue: AsanaTaskAiSuggestionLine._displayCurrent(
              form.complexity,
            ),
            suggestedText: complexity,
            onAdopt: () => apply.applyComplexity(complexity),
          ),
        );
      }
    }

    if (!datesBlocked) {
      final start = proposedStart;
      if (start != null && !_sameDateOnly(start, form.startDate)) {
        lines.add(
          AsanaTaskAiSuggestionLine.adopt(
            fieldKey: AsanaTaskAiFieldKey.startDate,
            fieldLabel: 'Start date',
            currentValue: form.startDate == null
                ? '(empty)'
                : _formatDisplayDate(form.startDate!),
            suggestedText: _formatDisplayDate(start),
            onAdopt: () => apply.applyStartDate(start),
          ),
        );
      } else if (startRaw != null && startRaw.isNotEmpty && start == null) {
        lines.add(
          AsanaTaskAiSuggestionLine.info(
            'Start date "$startRaw" could not be parsed (use YYYY-MM-DD).',
            fieldKey: AsanaTaskAiFieldKey.startDate,
          ),
        );
      }

      final due = proposedDue;
      if (due != null && !_sameDateOnly(due, form.dueDate)) {
        lines.add(
          AsanaTaskAiSuggestionLine.adopt(
            fieldKey: AsanaTaskAiFieldKey.dueDate,
            fieldLabel: 'Due date',
            currentValue: form.dueDate == null
                ? '(empty)'
                : _formatDisplayDate(form.dueDate!),
            suggestedText: _formatDisplayDate(due),
            onAdopt: () => apply.applyDueDate(due),
          ),
        );
      } else if (dueRaw != null && dueRaw.isNotEmpty && due == null) {
        lines.add(
          AsanaTaskAiSuggestionLine.info(
            'Due date "$dueRaw" could not be parsed (use YYYY-MM-DD).',
            fieldKey: AsanaTaskAiFieldKey.dueDate,
          ),
        );
      }
    }

    final links = _websiteLinksList(raw['websiteLinks']);
    var linkIndex = 0;
    for (final link in links) {
      if (_hasWebsiteUrl(form, link.url)) continue;
      final idx = linkIndex++;
      final display = link.description.trim().isEmpty
          ? link.url
          : '${link.url}\n${link.description.trim()}';
      lines.add(
        AsanaTaskAiSuggestionLine.adopt(
          fieldKey: AsanaTaskAiFieldKey.websiteLink,
          linkIndex: idx,
          fieldLabel: 'Website link',
          currentValue: '(none)',
          suggestedText: display,
          onAdopt: () => apply.applyWebsiteLink(link.url, link.description),
        ),
      );
    }

    asanaDropDescriptionWithoutName(lines);
    final hasAdopt = lines.any((l) => l.adoptable);
    if (!hasAdopt && lines.isEmpty) {
      return [
        const AsanaTaskAiSuggestionLine.info(
          'No task fields could be inferred from this prompt. Try being more specific about name, dates, assignees, or priority.',
        ),
      ];
    }
    if (!hasAdopt && lines.every((l) => !l.adoptable)) {
      lines.add(
        const AsanaTaskAiSuggestionLine.info(
          'Nothing to apply — review the notes above.',
        ),
      );
    }

    return lines;
  }

  /// Returns true when a recurring series was suggested as enabled.
  static bool appendRecurrenceSuggestions({
    required List<AsanaTaskAiSuggestionLine> lines,
    required dynamic raw,
    required bool canSuggest,
    required bool currentEnabled,
    required AsanaRecurrenceDraft? currentDraft,
    required void Function(AsanaRecurrenceDraft draft, {required bool enabled})?
    apply,
    String userPrompt = '',
  }) {
    if (raw == null) return false;
    if (!canSuggest || apply == null) {
      if (raw is Map && raw.isNotEmpty) {
        lines.add(
          const AsanaTaskAiSuggestionLine.info(
            'Recurrence can be suggested only when creating a task or sub-task.',
            fieldKey: AsanaTaskAiFieldKey.recurrence,
          ),
        );
      }
      return false;
    }
    final parsed = asanaTryParseRecurrenceSuggestion(
      raw,
      fallback: currentDraft ?? AsanaRecurrenceDraft.seeded(),
    );
    if (parsed == null) return false;
    if (userPrompt.trim().isNotEmpty) {
      asanaCorrectWeeklyDurationCount(parsed.draft, userPrompt);
    }
    for (final warning in parsed.warnings) {
      lines.add(
        AsanaTaskAiSuggestionLine.info(
          warning,
          fieldKey: AsanaTaskAiFieldKey.recurrence,
        ),
      );
    }
    final same =
        parsed.enabled == currentEnabled &&
        (currentDraft == null
            ? !parsed.enabled
            : parsed.draft.samePatternAs(currentDraft));
    if (same) return parsed.enabled;
    final draft = parsed.draft;
    final enabled = parsed.enabled;
    lines.add(
      AsanaTaskAiSuggestionLine.adopt(
        fieldKey: AsanaTaskAiFieldKey.recurrence,
        fieldLabel: 'Recurring',
        currentValue: asanaFormatRecurrenceSummary(
          currentDraft ?? AsanaRecurrenceDraft.seeded(),
          enabled: currentEnabled,
        ),
        suggestedText: asanaFormatRecurrenceSummary(draft, enabled: enabled),
        onAdopt: () => apply(draft, enabled: enabled),
      ),
    );
    return enabled;
  }

  static String? _str(dynamic v) {
    if (v == null) return null;
    if (v is String) {
      final t = v.trim();
      return t.isEmpty ? null : t;
    }
    return v.toString().trim();
  }

  static List<String> _stringList(dynamic v) {
    if (v is! List) return [];
    return v
        .map((e) => e?.toString().trim() ?? '')
        .where((s) => s.isNotEmpty)
        .toList();
  }

  /// One named assignee in the prompt → PIC only, not a visible assignee.
  static bool singleNamedAssigneeIsPicOnly({
    required Set<String> resolvedAssignees,
    required String? proposedPicId,
    required bool assigneeNamesProvided,
  }) {
    if (!assigneeNamesProvided) return false;
    if (resolvedAssignees.length != 1) return false;
    if (proposedPicId != null && proposedPicId != resolvedAssignees.single) {
      return false;
    }
    return true;
  }

  static String? _matchProjectId(
    String name,
    List<({String id, String name})> projects,
  ) {
    final q = name.trim().toLowerCase();
    for (final p in projects) {
      if (p.name.trim().toLowerCase() == q) return p.id;
    }
    for (final p in projects) {
      if (p.name.trim().toLowerCase().contains(q)) return p.id;
    }
    return null;
  }

  /// All staff matching a name or partial token (e.g. "Ken" → Ken Lee & Ken Wong).
  static List<String> _matchStaffIds(
    String name,
    List<({String id, String name})> staff,
  ) {
    final q = name.trim().toLowerCase();
    if (q.isEmpty) return [];

    final exact = <String>[];
    for (final s in staff) {
      if (s.name.trim().toLowerCase() == q) exact.add(s.id);
    }
    if (exact.isNotEmpty) return exact;

    final matches = <String>[];
    for (final s in staff) {
      final n = s.name.trim().toLowerCase();
      final parts = n.split(RegExp(r'\s+'));
      if (parts.any((p) => p == q || p.startsWith(q)) || n.contains(q)) {
        matches.add(s.id);
      }
    }
    return matches;
  }

  static String _staffNameForId(
    String id,
    List<({String id, String name})> staff,
  ) {
    for (final s in staff) {
      if (s.id == id) return s.name.trim();
    }
    return id;
  }

  static String _staffNamesForIds(
    List<String> ids,
    List<({String id, String name})> staff,
  ) {
    return ids.map((id) => _staffNameForId(id, staff)).join(', ');
  }

  static int? _parsePriority(String raw) {
    final s = raw.trim().toLowerCase();
    if (s.contains('urgent')) return priorityUrgent;
    if (s.contains('standard')) return priorityStandard;
    return null;
  }

  static String? _parseComplexity(String raw) {
    final v = raw.trim().toLowerCase();
    if (v.isEmpty) return null;
    if (v == 'low' || v == 'simple' || v == 'easy' || v == 'minor') {
      return 'Low';
    }
    if (v == 'medium' || v == 'moderate' || v == 'normal') {
      return 'Medium';
    }
    if (v == 'high' || v == 'complex' || v == 'difficult' || v == 'hard') {
      return 'High';
    }
    return null;
  }

  static void appendCommencementSuggestion({
    required List<AsanaTaskAiSuggestionLine> lines,
    required String? commencementRaw,
    required String userPrompt,
    required String currentStatus,
    required bool recurrenceOn,
    required bool hasProposedDates,
    required void Function(String commencementStatus) apply,
  }) {
    final impliedToBe = asanaPromptImpliesToBeCommenced(userPrompt);
    final raw = commencementRaw?.trim() ?? '';
    final hadRaw = raw.isNotEmpty;
    var commencement = hadRaw ? _parseCommencementStatus(raw) : null;
    if (impliedToBe && !recurrenceOn) {
      commencement = commencementToBeCommenced;
    } else if (commencement == commencementToBeCommenced &&
        (hasProposedDates || recurrenceOn)) {
      commencement = commencementCommenced;
    }
    if (commencement == null) {
      if (hadRaw && !impliedToBe) {
        lines.add(
          AsanaTaskAiSuggestionLine.info(
            'Commence "$commencementRaw" was not recognized (use Commenced or To be commenced).',
            fieldKey: AsanaTaskAiFieldKey.commencementStatus,
          ),
        );
      }
      return;
    }
    if (commencement == normalizeCommencementStatus(currentStatus)) {
      return;
    }
    final resolvedCommencement = commencement;
    lines.add(
      AsanaTaskAiSuggestionLine.adopt(
        fieldKey: AsanaTaskAiFieldKey.commencementStatus,
        fieldLabel: 'Commence',
        currentValue: normalizeCommencementStatus(currentStatus),
        suggestedText: resolvedCommencement,
        onAdopt: () => apply(resolvedCommencement),
      ),
    );
  }

  static String? _parseCommencementStatus(String raw) {
    final v = raw.trim().toLowerCase();
    if (v.isEmpty) return null;
    if (asanaPromptImpliesToBeCommenced(v) || v.contains('to be commenced')) {
      return commencementToBeCommenced;
    }
    if (v.contains('commenced') ||
        v.contains('in progress') ||
        v.contains('started') ||
        v.contains('underway')) {
      return commencementCommenced;
    }
    return null;
  }

  static DateTime? _parseYmd(String raw) {
    final t = raw.trim();
    final m = RegExp(r'(\d{4})-(\d{1,2})-(\d{1,2})').firstMatch(t);
    if (m != null) {
      final year = int.parse(m.group(1)!);
      final month = int.parse(m.group(2)!);
      final day = int.parse(m.group(3)!);
      final parsed = DateTime(year, month, day);
      if (parsed.year != year || parsed.month != month || parsed.day != day) {
        return null;
      }
      return parsed;
    }
    try {
      final d = DateTime.parse(t);
      return DateTime(d.year, d.month, d.day);
    } catch (_) {
      return null;
    }
  }

  static DateTime _dateOnly(DateTime d) => DateTime(d.year, d.month, d.day);

  static bool _sameNormalizedText(String a, String b) =>
      a.trim().toLowerCase() == b.trim().toLowerCase();

  static bool _sameDateOnly(DateTime? a, DateTime? b) {
    if (a == null && b == null) return true;
    if (a == null || b == null) return false;
    return _dateOnly(a) == _dateOnly(b);
  }

  static bool _sameIdSet(Set<String> a, Set<String> b) =>
      a.length == b.length && a.every(b.contains);

  static String _formatDisplayDate(DateTime d) =>
      HkTime.formatInstantAsHk(d, 'MMM d, yyyy');

  static List<({String url, String description})> _websiteLinksList(dynamic v) {
    if (v is! List) return [];
    final out = <({String url, String description})>[];
    for (final item in v) {
      if (item is! Map) continue;
      final url = _str(item['url']);
      if (url == null || url.isEmpty) continue;
      final desc = _str(item['description']) ?? '';
      out.add((url: url, description: desc));
    }
    return out;
  }

  static bool _hasWebsiteUrl(AsanaTaskAiFormSnapshot form, String url) {
    final n = _normalizeUrl(url);
    return form.websiteAttachments.any((w) => _normalizeUrl(w.url) == n);
  }

  static String _normalizeUrl(String raw) {
    var s = raw.trim().toLowerCase();
    if (s.isEmpty) return s;
    if (!s.startsWith('http://') && !s.startsWith('https://')) {
      s = 'https://$s';
    }
    try {
      final uri = Uri.parse(s);
      final host = uri.host.toLowerCase();
      final path = uri.path == '/' ? '' : uri.path;
      final query = uri.hasQuery ? '?${uri.query}' : '';
      return '${uri.scheme}://$host$path$query';
    } catch (_) {
      return raw.trim().toLowerCase();
    }
  }
}

/// Comment-only suggestions (assignees editing a task).
class AsanaCommentAiSuggestionBuilder {
  static List<AsanaTaskAiSuggestionLine> build({
    required Map<String, dynamic> raw,
    required AsanaCommentAiFormSnapshot form,
    required void Function(String comment) applyComment,
    required void Function(String url, String description)? applyWebsiteLink,
  }) {
    final related = raw['related'];
    if (related is bool && !related) {
      final msg =
          _str(raw['message']) ??
          'This prompt does not look related to writing a task comment.';
      return [AsanaTaskAiSuggestionLine.warning(msg)];
    }

    final lines = <AsanaTaskAiSuggestionLine>[];
    final comment = _str(raw['comment']);
    if (comment != null && comment.isNotEmpty) {
      lines.add(
        AsanaTaskAiSuggestionLine.adopt(
          fieldKey: AsanaTaskAiFieldKey.comment,
          fieldLabel: 'Comment',
          currentValue: AsanaTaskAiSuggestionLine._displayCurrent(
            form.currentComment,
          ),
          suggestedText: comment,
          onAdopt: () => applyComment(comment),
        ),
      );
    }

    if (applyWebsiteLink != null) {
      final wList = AsanaTaskAiSuggestionBuilder._websiteLinksList(
        raw['websiteLinks'],
      );
      for (var i = 0; i < wList.length; i++) {
        final link = wList[i];
        final display = link.description.trim().isEmpty
            ? link.url
            : '${link.url}\n${link.description.trim()}';
        lines.add(
          AsanaTaskAiSuggestionLine.adopt(
            fieldKey: AsanaTaskAiFieldKey.websiteLink,
            linkIndex: i,
            fieldLabel: 'Website link',
            currentValue: '(none)',
            suggestedText: display,
            onAdopt: () => applyWebsiteLink(link.url, link.description),
          ),
        );
      }
    }

    if (lines.isEmpty) {
      return [
        const AsanaTaskAiSuggestionLine.info(
          'No comment or link suggestion from this prompt.',
        ),
      ];
    }
    return lines;
  }

  static String? _str(dynamic v) {
    if (v == null) return null;
    if (v is String) {
      final t = v.trim();
      return t.isEmpty ? null : t;
    }
    return v.toString().trim();
  }
}

/// Callbacks when user taps adopt (✓) on a suggestion.
class AsanaTaskAiApply {
  const AsanaTaskAiApply({
    required this.applyName,
    required this.applyDescription,
    required this.applyProject,
    required this.applyAssignees,
    required this.applyPic,
    required this.applyPriority,
    required this.applyCommencementStatus,
    required this.applyComplexity,
    required this.applyStartDate,
    required this.applyDueDate,
    required this.applyReason,
    required this.applyWebsiteLink,
    required this.applyComment,
    this.applyRecurrence,
  });

  final void Function(String name) applyName;
  final void Function(String description) applyDescription;
  final void Function(String projectId) applyProject;
  final void Function(Set<String> assigneeIds) applyAssignees;
  final void Function(String picAssigneeId) applyPic;
  final void Function(int priority) applyPriority;
  final void Function(String commencementStatus) applyCommencementStatus;
  final void Function(String complexity) applyComplexity;
  final void Function(DateTime start) applyStartDate;
  final void Function(DateTime due) applyDueDate;
  final void Function(String reason) applyReason;
  final void Function(String url, String description) applyWebsiteLink;
  final void Function(String comment) applyComment;
  final void Function(AsanaRecurrenceDraft draft, {required bool enabled})?
  applyRecurrence;
}

/// Holds prompt + suggestion state; shared by prompt bar and inline field rows.
class AsanaTaskAiController extends ChangeNotifier {
  AsanaTaskAiController({
    required this.mode,
    required this.readOnly,
    this.formSnapshot,
    this.apply,
    this.commentSnapshot,
    this.onApplyComment,
    this.onApplyWebsiteLink,
    this.projectSnapshot,
    this.projectApply,
    this.subprojectSnapshot,
    this.subprojectApply,
    this.proposalSnapshot,
    this.proposalApply,
    this.subtaskSnapshot,
    this.onApplySubtaskName,
    this.onApplySubtaskDescription,
    this.onApplySubtaskAssignees,
    this.onApplySubtaskPic,
    this.onApplySubtaskPriority,
    this.onApplySubtaskCommencementStatus,
    this.onApplySubtaskComplexity,
    this.onApplySubtaskStartDate,
    this.onApplySubtaskDueDate,
    this.onApplySubtaskRecurrence,
    this.onApplyReason,
    this.auditContext,
  }) : assert(
         mode == AsanaTaskAiAssistantMode.proposalFields
             ? proposalSnapshot != null && proposalApply != null
             : mode == AsanaTaskAiAssistantMode.taskFields
             ? formSnapshot != null && apply != null
             : mode == AsanaTaskAiAssistantMode.projectFields
             ? projectSnapshot != null && projectApply != null
             : mode == AsanaTaskAiAssistantMode.subprojectFields
             ? subprojectSnapshot != null && subprojectApply != null
             : mode == AsanaTaskAiAssistantMode.subtaskFields
             ? subtaskSnapshot != null && onApplyComment != null
             : commentSnapshot != null && onApplyComment != null,
       );

  final AsanaTaskAiAssistantMode mode;
  final bool Function() readOnly;
  final AsanaTaskAiFormSnapshot Function()? formSnapshot;
  final AsanaTaskAiApply? apply;
  final AsanaCommentAiFormSnapshot Function()? commentSnapshot;
  final void Function(String comment)? onApplyComment;
  final void Function(String url, String description)? onApplyWebsiteLink;
  final AsanaProjectAiFormSnapshot Function()? projectSnapshot;
  final AsanaProjectAiApply? projectApply;
  final AsanaSubprojectAiFormSnapshot Function()? subprojectSnapshot;
  final AsanaSubprojectAiApply? subprojectApply;
  final AsanaProposalAiFormSnapshot Function()? proposalSnapshot;
  final AsanaProposalAiApply? proposalApply;
  final AsanaSubtaskAiFormSnapshot Function()? subtaskSnapshot;
  final void Function(String name)? onApplySubtaskName;
  final void Function(String description)? onApplySubtaskDescription;
  final void Function(Set<String> assigneeIds)? onApplySubtaskAssignees;
  final void Function(String picAssigneeId)? onApplySubtaskPic;
  final void Function(int priority)? onApplySubtaskPriority;
  final void Function(String commencementStatus)?
  onApplySubtaskCommencementStatus;
  final void Function(String complexity)? onApplySubtaskComplexity;
  final void Function(DateTime start)? onApplySubtaskStartDate;
  final void Function(DateTime due)? onApplySubtaskDueDate;
  final void Function(AsanaRecurrenceDraft draft, {required bool enabled})?
  onApplySubtaskRecurrence;
  final void Function(String reason)? onApplyReason;
  final AsanaAiAuditContext Function()? auditContext;

  final TextEditingController promptController = TextEditingController();
  bool busy = false;
  String? error;
  List<AsanaTaskAiSuggestionLine> lines = [];
  String? _auditLogId;
  Map<String, dynamic> _auditFieldSuggestions = {};

  /// Summary of what the assistant inferred (shown collapsed and expanded).
  String? overallFeedback;

  /// Overall feedback when the dock is collapsed (mirrors [overallFeedback]).
  String? collapsedSummary;

  /// Called after a successful analyse (dock collapses, prompt cleared).
  VoidCallback? onAnalyseSuccess;

  List<AsanaTaskAiSuggestionLine> linesForField(AsanaTaskAiFieldKey key) =>
      lines.where((l) => l.fieldKey == key).toList();

  List<AsanaTaskAiSuggestionLine> get globalLines =>
      lines.where((l) => l.fieldKey == AsanaTaskAiFieldKey.global).toList();

  /// Removes inline suggestions for one field (after user taps ✓ or ✕).
  void dismissField(AsanaTaskAiFieldKey key) {
    final n = lines.length;
    lines.removeWhere((l) => l.fieldKey == key);
    if (lines.length != n) notifyListeners();
  }

  void acceptSuggestion(AsanaTaskAiSuggestionLine line) {
    line.onAdopt?.call();
    _markAuditSuggestion(line, true);
    _dismissLine(line);
  }

  void rejectSuggestion(AsanaTaskAiSuggestionLine line) {
    _markAuditSuggestion(line, false);
    _dismissLine(line);
  }

  void _dismissLine(AsanaTaskAiSuggestionLine line) {
    if (line.linkIndex != null && _aiLineDismissesByIndex(line.fieldKey)) {
      dismissIndexedField(line.fieldKey, line.linkIndex!);
    } else {
      dismissField(line.fieldKey);
    }
  }

  bool _aiLineDismissesByIndex(AsanaTaskAiFieldKey key) {
    switch (key) {
      case AsanaTaskAiFieldKey.websiteLink:
      case AsanaTaskAiFieldKey.milestoneDescription:
      case AsanaTaskAiFieldKey.milestonePercent:
      case AsanaTaskAiFieldKey.proposalPlan:
      case AsanaTaskAiFieldKey.proposalSolutionLinks:
      case AsanaTaskAiFieldKey.proposalMeetingDate:
      case AsanaTaskAiFieldKey.proposalMeetingDiscussed:
      case AsanaTaskAiFieldKey.proposalMeetingActions:
      case AsanaTaskAiFieldKey.proposalMeetingByAgreement:
      case AsanaTaskAiFieldKey.proposalMeetingOnAgreement:
      case AsanaTaskAiFieldKey.proposalNewMeeting:
      case AsanaTaskAiFieldKey.proposalNewSolution:
      case AsanaTaskAiFieldKey.proposalRemoveMeeting:
      case AsanaTaskAiFieldKey.proposalRemoveSolution:
        return true;
      default:
        return false;
    }
  }

  void dismissIndexedField(AsanaTaskAiFieldKey key, int index) {
    final n = lines.length;
    lines.removeWhere((l) => l.fieldKey == key && l.linkIndex == index);
    if (lines.length != n) notifyListeners();
  }

  void dismissWebsiteLink(int index) {
    final n = lines.length;
    lines.removeWhere(
      (l) =>
          l.fieldKey == AsanaTaskAiFieldKey.websiteLink && l.linkIndex == index,
    );
    if (lines.length != n) notifyListeners();
  }

  /// Clears all suggestions (e.g. user saved the task via Update).
  void clearAllSuggestions() {
    if (lines.isEmpty &&
        error == null &&
        collapsedSummary == null &&
        overallFeedback == null) {
      return;
    }
    lines = [];
    error = null;
    overallFeedback = null;
    collapsedSummary = null;
    _auditLogId = null;
    _auditFieldSuggestions = {};
    notifyListeners();
  }

  static String? deriveOverallFeedback(
    Map<String, dynamic> raw,
    List<AsanaTaskAiSuggestionLine> lines,
  ) {
    final adoptable = lines.where((l) => l.adoptable).toList();

    String? fromLlm() {
      final overall = _parseOptionalStr(raw['overallComment']);
      if (overall != null) return overall;
      return _parseOptionalStr(raw['message']);
    }

    if (adoptable.isNotEmpty) {
      return fromLlm() ?? _summaryFromAdoptable(adoptable);
    }

    final warnings = lines
        .where((l) => l.isWarning)
        .map((l) => l.message?.trim() ?? '')
        .where((s) => s.isNotEmpty)
        .toList();
    if (warnings.isNotEmpty) return warnings.join('\n\n');

    return fromLlm();
  }

  static String _summaryFromAdoptable(
    List<AsanaTaskAiSuggestionLine> adoptable,
  ) {
    final labels = <String>[];
    for (final l in adoptable) {
      final label = l.fieldKey == AsanaTaskAiFieldKey.websiteLink
          ? 'website link'
          : (l.fieldLabel ?? 'field');
      if (!labels.contains(label)) labels.add(label);
    }
    return 'Review suggested changes: ${labels.join(', ')}.';
  }

  static String? _parseOptionalStr(dynamic v) {
    if (v == null) return null;
    final t = v.toString().trim();
    return t.isEmpty ? null : t;
  }

  Future<void> _recordAudit({
    required String prompt,
    required Map<String, dynamic> raw,
  }) async {
    final ctx = auditContext?.call();
    if (ctx == null) return;
    final suggestions = _buildAuditSuggestions(lines);
    _auditFieldSuggestions = suggestions;
    _auditLogId = await DatabaseService.insertAiAssistantAuditLog(
      entityType: ctx.entityType,
      entityId: ctx.entityId,
      staffId: ctx.staffId,
      staffDisplayName: ctx.staffDisplayName,
      actionType: ctx.actionType,
      userPrompt: prompt,
      aiResponse: raw,
      fieldSuggestions: suggestions,
    );
  }

  void attachCreatedEntityId(String entityId) {
    final id = _auditLogId;
    if (id == null || entityId.trim().isEmpty) return;
    unawaited(
      DatabaseService.updateAiAssistantAuditEntityId(
        auditLogId: id,
        entityId: entityId,
      ),
    );
  }

  Map<String, dynamic> _buildAuditSuggestions(
    List<AsanaTaskAiSuggestionLine> source,
  ) {
    final out = <String, dynamic>{};
    for (var i = 0; i < source.length; i++) {
      final line = source[i];
      if (!line.adoptable) continue;
      final key = _auditSuggestionKey(line, i);
      out[key] = {
        'field': line.fieldKey.name,
        if (line.fieldLabel != null) 'fieldLabel': line.fieldLabel,
        'accepted': null,
        'oldValue': line.currentValue,
        'newValue': line.suggestedText,
      };
    }
    return out;
  }

  String _auditSuggestionKey(
    AsanaTaskAiSuggestionLine line,
    int fallbackIndex,
  ) {
    if (line.linkIndex != null && _aiLineDismissesByIndex(line.fieldKey)) {
      return '${line.fieldKey.name}_${line.linkIndex}';
    }
    return line.fieldKey.name;
  }

  void _markAuditSuggestion(AsanaTaskAiSuggestionLine line, bool accepted) {
    if (_auditFieldSuggestions.isEmpty) return;
    String? key;
    for (final entry in _auditFieldSuggestions.entries) {
      final v = entry.value;
      if (v is! Map) continue;
      if (v['field'] != line.fieldKey.name) continue;
      if (v['newValue'] != line.suggestedText) continue;
      key = entry.key;
      break;
    }
    if (key == null) return;
    final existing = Map<String, dynamic>.from(
      _auditFieldSuggestions[key] as Map,
    );
    existing['accepted'] = accepted;
    _auditFieldSuggestions = {..._auditFieldSuggestions, key: existing};
    final id = _auditLogId;
    if (id != null) {
      unawaited(
        DatabaseService.updateAiAssistantAuditSuggestions(
          auditLogId: id,
          fieldSuggestions: _auditFieldSuggestions,
        ),
      );
    }
  }

  void _refreshCollapsedSummary() {
    if (error != null && error!.trim().isNotEmpty) {
      collapsedSummary = error!.trim();
      return;
    }
    if (overallFeedback != null && overallFeedback!.trim().isNotEmpty) {
      collapsedSummary = overallFeedback!.trim();
      return;
    }
    final parts = globalLines
        .map((l) => l.message?.trim() ?? '')
        .where((s) => s.isNotEmpty)
        .toList();
    collapsedSummary = parts.isEmpty ? null : parts.join('\n\n');
  }

  @override
  void dispose() {
    promptController.dispose();
    super.dispose();
  }

  Future<void> analyse() async {
    if (readOnly() || !LlmService.isConfigured) return;
    busy = true;
    error = null;
    lines = [];
    overallFeedback = null;
    collapsedSummary = null;
    notifyListeners();
    try {
      final prompt = promptController.text;
      if (mode == AsanaTaskAiAssistantMode.proposalFields) {
        final form = proposalSnapshot!();
        final raw = await LlmService.suggestAsanaProposalDraft(
          userPrompt: prompt,
          formContext: form.buildLlmContext(),
        );
        lines = AsanaProposalAiSuggestionBuilder.build(
          raw: raw,
          form: form,
          apply: proposalApply!,
        );
        overallFeedback = deriveOverallFeedback(raw, lines);
        unawaited(_recordAudit(prompt: prompt, raw: raw));
      } else if (mode == AsanaTaskAiAssistantMode.commentOnly) {
        final form = commentSnapshot!();
        final raw = await LlmService.suggestCommentDraft(
          userPrompt: prompt,
          formContext: form.buildLlmContext(),
        );
        lines = AsanaCommentAiSuggestionBuilder.build(
          raw: raw,
          form: form,
          applyComment: onApplyComment!,
          applyWebsiteLink: onApplyWebsiteLink,
        );
        overallFeedback = deriveOverallFeedback(raw, lines);
        unawaited(_recordAudit(prompt: prompt, raw: raw));
      } else if (mode == AsanaTaskAiAssistantMode.projectFields) {
        final form = projectSnapshot!();
        final raw = await LlmService.suggestAsanaProjectDraft(
          userPrompt: prompt,
          formContext: form.buildLlmContext(),
        );
        if (asanaParseSuggestedMilestones(
          raw['milestones'] ?? raw['milestone'] ?? raw['steps'],
        ).isEmpty) {
          final inferred = asanaInferMilestonesFromPrompt(prompt);
          if (inferred.isNotEmpty) {
            raw['hasMilestone'] = true;
            raw['milestones'] = [
              for (final item in inferred)
                {
                  'description': item.description,
                  'progressPercent': item.progressPercent,
                },
            ];
          }
        }
        lines = AsanaProjectAiSuggestionBuilder.build(
          raw: raw,
          form: form,
          apply: projectApply!,
          userPrompt: prompt,
        );
        overallFeedback = deriveOverallFeedback(raw, lines);
        unawaited(_recordAudit(prompt: prompt, raw: raw));
      } else if (mode == AsanaTaskAiAssistantMode.subprojectFields) {
        final form = subprojectSnapshot!();
        final raw = await LlmService.suggestAsanaSubprojectDraft(
          userPrompt: prompt,
          formContext: form.buildLlmContext(),
        );
        lines = AsanaSubprojectAiSuggestionBuilder.build(
          raw: raw,
          form: form,
          apply: subprojectApply!,
        );
        overallFeedback = deriveOverallFeedback(raw, lines);
        unawaited(_recordAudit(prompt: prompt, raw: raw));
      } else if (mode == AsanaTaskAiAssistantMode.subtaskFields) {
        final form = subtaskSnapshot!();
        final raw = await LlmService.suggestAsanaSubtaskDraft(
          userPrompt: prompt,
          formContext: form.buildLlmContext(),
        );
        if (asanaPromptImpliesToBeCommenced(prompt)) {
          raw['commencementStatus'] = commencementToBeCommenced;
        }
        lines = AsanaSubtaskAiSuggestionBuilder.build(
          raw: raw,
          form: form,
          applyName: onApplySubtaskName,
          applyDescription: onApplySubtaskDescription,
          applyAssignees: onApplySubtaskAssignees,
          applyPic: onApplySubtaskPic,
          applyPriority: onApplySubtaskPriority,
          applyCommencementStatus: onApplySubtaskCommencementStatus,
          applyComplexity: onApplySubtaskComplexity,
          applyStartDate: onApplySubtaskStartDate,
          applyDueDate: onApplySubtaskDueDate,
          applyReason: onApplyReason,
          applyComment: onApplyComment!,
          applyWebsiteLink: onApplyWebsiteLink,
          applyRecurrence: onApplySubtaskRecurrence,
          userPrompt: prompt,
        );
        overallFeedback = deriveOverallFeedback(raw, lines);
        unawaited(_recordAudit(prompt: prompt, raw: raw));
      } else {
        final form = formSnapshot!();
        final raw = await LlmService.suggestAsanaTaskDraft(
          userPrompt: prompt,
          formContext: form.buildLlmContext(),
        );
        if (asanaPromptImpliesToBeCommenced(prompt)) {
          raw['commencementStatus'] = commencementToBeCommenced;
        }
        lines = AsanaTaskAiSuggestionBuilder.build(
          raw: raw,
          form: form,
          apply: apply!,
          userPrompt: prompt,
        );
        overallFeedback = deriveOverallFeedback(raw, lines);
        unawaited(_recordAudit(prompt: prompt, raw: raw));
      }
      busy = false;
      _refreshCollapsedSummary();
      promptController.clear();
      onAnalyseSuccess?.call();
      notifyListeners();
    } catch (e, st) {
      debugPrint('$e\n$st');
      busy = false;
      error = e.toString();
      _refreshCollapsedSummary();
      notifyListeners();
    }
  }

  Future<void> analyseWithPrompt(String prompt) async {
    promptController.text = prompt;
    await analyse();
  }
}

/// Collapsible AI dock pinned above the slide action footer.
class AsanaTaskAiDock extends StatefulWidget {
  const AsanaTaskAiDock({
    super.key,
    required this.controller,
    required this.palette,
    required this.footerBorder,
  });

  final AsanaTaskAiController controller;
  final AsanaLandingPalette palette;
  final Color footerBorder;

  @override
  State<AsanaTaskAiDock> createState() => _AsanaTaskAiDockState();
}

class _AsanaTaskAiDockState extends State<AsanaTaskAiDock> {
  bool _expanded = false;

  @override
  void initState() {
    super.initState();
    widget.controller.onAnalyseSuccess = _onAnalyseSuccess;
  }

  @override
  void didUpdateWidget(covariant AsanaTaskAiDock oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.onAnalyseSuccess = null;
      widget.controller.onAnalyseSuccess = _onAnalyseSuccess;
    }
  }

  @override
  void dispose() {
    widget.controller.onAnalyseSuccess = null;
    super.dispose();
  }

  void _onAnalyseSuccess() {
    if (!mounted) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _expanded = false);
  }

  @override
  Widget build(BuildContext context) {
    final colors = AsanaTaskAiColors.fromPalette(widget.palette);
    final mode = widget.controller.mode;
    final commentOnly = mode == AsanaTaskAiAssistantMode.commentOnly;
    final projectOnly = mode == AsanaTaskAiAssistantMode.projectFields;
    final subprojectOnly = mode == AsanaTaskAiAssistantMode.subprojectFields;
    final proposalOnly = mode == AsanaTaskAiAssistantMode.proposalFields;

    return Material(
      color: colors.boxBackground,
      elevation: 4,
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border(top: BorderSide(color: widget.footerBorder)),
        ),
        child: SafeArea(
          top: false,
          child: AnimatedSize(
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeInOut,
            alignment: Alignment.bottomCenter,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ListenableBuilder(
                  listenable: widget.controller,
                  builder: (context, _) {
                    final summary = widget.controller.collapsedSummary;
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        InkWell(
                          onTap: () => setState(() => _expanded = !_expanded),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 10,
                            ),
                            child: Row(
                              children: [
                                Icon(
                                  Icons.auto_awesome,
                                  size: 18,
                                  color: colors.accent,
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    'AI assistant',
                                    style: asanaDetailValueStyle(
                                      context,
                                      weight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                                Icon(
                                  _expanded
                                      ? Icons.keyboard_arrow_down
                                      : Icons.keyboard_arrow_up,
                                  color: kAsanaTextSecondary,
                                ),
                              ],
                            ),
                          ),
                        ),
                        if (!_expanded && summary != null && summary.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                            child: Text(
                              summary,
                              style: asanaDetailLabelStyle(context).copyWith(
                                color: kAsanaTextSecondary,
                                height: 1.35,
                              ),
                              maxLines: 8,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                      ],
                    );
                  },
                ),
                if (_expanded)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                    child: _AsanaTaskAiPromptContent(
                      controller: widget.controller,
                      palette: widget.palette,
                      colors: colors,
                      commentOnly: commentOnly,
                      projectOnly: projectOnly,
                      subprojectOnly: subprojectOnly,
                      proposalOnly: proposalOnly,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _AsanaTaskAiPromptContent extends StatelessWidget {
  const _AsanaTaskAiPromptContent({
    required this.controller,
    required this.palette,
    required this.colors,
    required this.commentOnly,
    required this.projectOnly,
    required this.subprojectOnly,
    required this.proposalOnly,
  });

  final AsanaTaskAiController controller;
  final AsanaLandingPalette palette;
  final AsanaTaskAiColors colors;
  final bool commentOnly;
  final bool projectOnly;
  final bool subprojectOnly;
  final bool proposalOnly;

  bool _enterSubmitsPrompt(BuildContext context) {
    if (!kIsWeb) return false;
    return MediaQuery.sizeOf(context).width >= 600;
  }

  @override
  Widget build(BuildContext context) {
    final configured = LlmService.isConfigured;
    final enterSubmits = _enterSubmitsPrompt(context);
    final readOnly = controller.readOnly();

    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final globalLines = controller.globalLines;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              commentOnly
                  ? 'This assistant helps you write a better comment.'
                  : projectOnly
                  ? 'Describe the project, then tap Analyse. Suggestions appear on matching fields.'
                  : subprojectOnly
                  ? 'Describe the sub-project, then tap Analyse. Suggestions appear on matching fields.'
                  : proposalOnly
                  ? 'Describe what to change on this proposal, then tap Analyse. Suggestions appear on the matching fields, including a new meeting or solution.'
                  : 'Describe the task, then tap Analyse. Suggestions appear on matching fields.',
              style: asanaDetailLabelStyle(context),
            ),
            if (!configured) ...[
              const SizedBox(height: 8),
              Text(
                'HKU IT LLM not configured. Set LOCAL_LLM_BASE_URL, '
                'LOCAL_LLM_MODEL, and LOCAL_LLM_API_KEY '
                '(see scripts/local_llm.env.example).',
                style: asanaDetailLabelStyle(
                  context,
                ).copyWith(color: const Color(0xFFC62828)),
              ),
            ],
            const SizedBox(height: 10),
            Focus(
              onKeyEvent: (node, event) {
                if (!enterSubmits) return KeyEventResult.ignored;
                if (event is! KeyDownEvent) return KeyEventResult.ignored;
                if (event.logicalKey != LogicalKeyboardKey.enter) {
                  return KeyEventResult.ignored;
                }
                if (HardwareKeyboard.instance.isShiftPressed ||
                    HardwareKeyboard.instance.isControlPressed ||
                    HardwareKeyboard.instance.isMetaPressed ||
                    HardwareKeyboard.instance.isAltPressed) {
                  return KeyEventResult.ignored;
                }
                if (readOnly || !configured || controller.busy) {
                  return KeyEventResult.handled;
                }
                controller.analyse();
                return KeyEventResult.handled;
              },
              child: TextField(
                controller: controller.promptController,
                readOnly: readOnly || !configured,
                minLines: 2,
                maxLines: 6,
                decoration: InputDecoration(
                  labelText: 'Your prompt',
                  floatingLabelBehavior: FloatingLabelBehavior.always,
                  alignLabelWithHint: true,
                  helperText: enterSubmits
                      ? 'Enter to analyse · Shift+Enter for new line'
                      : null,
                  filled: true,
                  fillColor: palette.listSurface,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(6),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(6),
                    borderSide: BorderSide(color: colors.boxBorder),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(6),
                    borderSide: BorderSide(color: colors.accent, width: 2),
                  ),
                  isDense: true,
                ),
              ),
            ),
            const SizedBox(height: 10),
            Align(
              alignment: Alignment.centerRight,
              child: FilledButton(
                onPressed: readOnly || !configured || controller.busy
                    ? null
                    : controller.analyse,
                style: FilledButton.styleFrom(
                  backgroundColor: colors.accent,
                  foregroundColor: palette.darkChrome
                      ? Colors.white
                      : palette.onBanner,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 10,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
                child: controller.busy
                    ? SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: palette.darkChrome
                              ? Colors.white
                              : palette.onBanner,
                        ),
                      )
                    : const Text('Analyse prompt'),
              ),
            ),
            if (controller.error != null) ...[
              const SizedBox(height: 10),
              SelectableText(
                controller.error!,
                style: asanaDetailLabelStyle(
                  context,
                ).copyWith(color: const Color(0xFFC62828)),
              ),
            ],
            if (controller.overallFeedback != null &&
                controller.overallFeedback!.trim().isNotEmpty) ...[
              const SizedBox(height: 12),
              _OverallFeedbackBlock(text: controller.overallFeedback!.trim()),
            ],
            if (globalLines.isNotEmpty) ...[
              const SizedBox(height: 12),
              ...globalLines.map(
                (line) => _SuggestionRow(line: line, colors: colors),
              ),
            ],
          ],
        );
      },
    );
  }
}

/// Inline suggestion(s) beside or under the matching form field.
class AsanaTaskAiInlineSuggestions extends StatelessWidget {
  const AsanaTaskAiInlineSuggestions({
    super.key,
    required this.controller,
    required this.fieldKey,
    required this.palette,
    this.linkIndex,
  });

  final AsanaTaskAiController controller;
  final AsanaTaskAiFieldKey fieldKey;
  final AsanaLandingPalette palette;
  final int? linkIndex;

  @override
  Widget build(BuildContext context) {
    final colors = AsanaTaskAiColors.fromPalette(palette);
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final fieldLines = [
          for (final line in controller.linesForField(fieldKey))
            if (linkIndex == null || line.linkIndex == linkIndex) line,
        ];
        if (fieldLines.isEmpty) return const SizedBox.shrink();

        final fullWidth = asanaTaskAiFieldUsesFullWidth(fieldKey);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: fieldLines.map((line) {
            final isWarning = line.isWarning;
            return AsanaDetailSuggestedValueRow(
              insetLabelColumn: !fullWidth,
              labelColor: colors.suggestedLabel,
              borderColor: isWarning
                  ? const Color(0xFFFDBA74)
                  : colors.boxBorder,
              fillColor: line.adoptable || isWarning
                  ? (isWarning ? const Color(0xFFFFF7ED) : colors.cardSurface)
                  : null,
              wrapField: line.adoptable
                  ? (field) => _GlowingAdoptCard(colors: colors, child: field)
                  : null,
              child: _SuggestionRow(
                line: line,
                colors: colors,
                onAdopt: line.adoptable
                    ? () => controller.acceptSuggestion(line)
                    : null,
                onReject: line.adoptable
                    ? () => controller.rejectSuggestion(line)
                    : null,
              ),
            );
          }).toList(),
        );
      },
    );
  }
}

class _OverallFeedbackBlock extends StatelessWidget {
  const _OverallFeedbackBlock({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return SelectableText(
      text,
      style: asanaDetailLabelStyle(
        context,
      ).copyWith(color: kAsanaTextSecondary, height: 1.35),
    );
  }
}

class _SuggestionRow extends StatelessWidget {
  const _SuggestionRow({
    required this.line,
    required this.colors,
    this.onAdopt,
    this.onReject,
  });

  final AsanaTaskAiSuggestionLine line;
  final AsanaTaskAiColors colors;
  final VoidCallback? onAdopt;
  final VoidCallback? onReject;

  static const _warningColor = Color(0xFFB45309);
  static const _rejectColor = Color(0xFFC62828);

  @override
  Widget build(BuildContext context) {
    final valueStyle = asanaDetailValueStyle(context);

    if (!line.adoptable) {
      final isWarning = line.isWarning;
      return Padding(
        padding: const EdgeInsets.only(top: 4),
        child: Text(
          line.message ?? '',
          style: asanaDetailLabelStyle(context).copyWith(
            color: isWarning ? _warningColor : kAsanaTextSecondary,
            fontWeight: isWarning ? FontWeight.w600 : FontWeight.normal,
            height: 1.35,
          ),
        ),
      );
    }

    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          child: Text(
            line.suggestedText!,
            style: valueStyle.copyWith(
              fontWeight: FontWeight.w500,
              height: 1.35,
            ),
          ),
        ),
        if (onReject != null)
          _compactActionIcon(
            tooltip: 'Dismiss suggestion',
            icon: Icons.cancel_outlined,
            color: _rejectColor,
            onPressed: onReject,
          ),
        if (onAdopt != null)
          _compactActionIcon(
            tooltip: 'Apply this suggestion',
            icon: Icons.check_circle_outline,
            color: colors.adoptIcon,
            onPressed: onAdopt,
          ),
      ],
    );
  }

  Widget _compactActionIcon({
    required String tooltip,
    required IconData icon,
    required Color color,
    required VoidCallback? onPressed,
  }) {
    return Tooltip(
      message: tooltip,
      child: IconButton(
        onPressed: onPressed,
        icon: Icon(icon, size: 20, color: color),
        padding: EdgeInsets.zero,
        constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
        visualDensity: VisualDensity.compact,
        style: IconButton.styleFrom(
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
      ),
    );
  }
}

/// Pulsing border glow on adoptable suggestion cards.
class _GlowingAdoptCard extends StatefulWidget {
  const _GlowingAdoptCard({required this.colors, required this.child});

  final AsanaTaskAiColors colors;
  final Widget child;

  @override
  State<_GlowingAdoptCard> createState() => _GlowingAdoptCardState();
}

class _GlowingAdoptCardState extends State<_GlowingAdoptCard>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2000),
    )..repeat(reverse: true);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, child) {
        final t = _controller.value;
        final edge = Color.lerp(
          widget.colors.accent,
          Color.lerp(widget.colors.accent, Colors.white, 0.45)!,
          t,
        )!;
        return Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(8),
            boxShadow: [
              BoxShadow(
                color: edge.withValues(alpha: 0.22 + t * 0.28),
                blurRadius: 6 + t * 10,
                spreadRadius: 0.5 + t * 1.5,
              ),
            ],
          ),
          child: child,
        );
      },
      child: widget.child,
    );
  }
}
