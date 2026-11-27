import '../../models/proposal.dart';
import '../../utils/hk_time.dart';
import 'asana_task_ai_assistant.dart';

/// One meeting already on the proposal slide.
class AsanaProposalMeetingSnapshot {
  const AsanaProposalMeetingSnapshot({
    required this.id,
    required this.number,
    required this.date,
    required this.discussed,
    required this.actions,
    required this.raisedByAgreement,
    required this.raisedOnAgreement,
  });

  final String id;
  final int number;
  final DateTime? date;
  final String discussed;
  final List<String> actions;
  final String raisedByAgreement;
  final String raisedOnAgreement;
}

/// One solution already on the proposal slide.
class AsanaProposalSolutionSnapshot {
  const AsanaProposalSolutionSnapshot({
    required this.id,
    required this.number,
    required this.plan,
    required this.workLabels,
    required this.workKeys,
  });

  final String id;
  final int number;
  final String plan;
  final List<String> workLabels;
  final List<String> workKeys;
}

/// A task or sub-task the raised-on representative can link.
class AsanaProposalWorkChoice {
  const AsanaProposalWorkChoice({
    required this.key,
    required this.taskId,
    required this.name,
    required this.place,
    required this.workStatus,
    this.subtaskId,
    this.dueDate,
  });

  final String key;
  final String taskId;
  final String? subtaskId;
  final String name;
  final String place;
  final DateTime? dueDate;
  final String workStatus;

  String get label => subtaskId == null ? 'Task: $name' : 'Sub-task: $name';
}

/// A change to one meeting card.
class AsanaProposalMeetingEdit {
  const AsanaProposalMeetingEdit({
    required this.id,
    required this.number,
    this.date,
    this.setDate = false,
    this.discussed,
    this.actions,
    this.raisedByAgreement,
    this.raisedOnAgreement,
    this.remove = false,
  });

  final String id;
  final int number;
  final DateTime? date;
  final bool setDate;
  final String? discussed;
  final List<String>? actions;
  final String? raisedByAgreement;
  final String? raisedOnAgreement;
  final bool remove;
}

/// A change to one solution card.
class AsanaProposalSolutionEdit {
  const AsanaProposalSolutionEdit({
    required this.id,
    required this.number,
    this.plan,
    this.work,
    this.remove = false,
  });

  final String id;
  final int number;
  final String? plan;
  final List<AsanaProposalWorkChoice>? work;
  final bool remove;
}

List<AsanaProposalWorkChoice> asanaProposalWorkCatalog(
  List<ProposalWorkProject> projects,
) {
  final out = <AsanaProposalWorkChoice>[];
  var n = 1;
  for (final project in projects) {
    final projectName = project.id.trim().isEmpty ? 'No project' : project.name;
    for (final group in project.groups) {
      final groupName = group.id.trim().isEmpty ? 'No sub-project' : group.name;
      for (final task in group.tasks) {
        if (!proposalWorkCanLink(task.workStatus)) continue;
        if (out.length >= 200) return out;
        out.add(
          AsanaProposalWorkChoice(
            key: 'w$n',
            taskId: task.id,
            name: task.name,
            place: '$projectName / $groupName',
            dueDate: task.dueDate,
            workStatus: task.workStatus,
          ),
        );
        n++;
        for (final sub in task.subtasks) {
          if (!proposalWorkCanLink(sub.workStatus)) continue;
          if (out.length >= 200) return out;
          out.add(
            AsanaProposalWorkChoice(
              key: 'w$n',
              taskId: task.id,
              subtaskId: sub.id,
              name: sub.name,
              place: '$projectName / $groupName / ${task.name}',
              dueDate: sub.dueDate,
              workStatus: sub.workStatus,
            ),
          );
          n++;
        }
      }
    }
  }
  return out;
}

/// Current proposal form values sent to the assistant.
class AsanaProposalAiFormSnapshot {
  const AsanaProposalAiFormSnapshot({
    required this.title,
    required this.request,
    required this.commentDraft,
    required this.raisedByLabel,
    required this.raisedOnLabel,
    required this.raisedByRepName,
    required this.raisedOnRepName,
    required this.requestToSolveBy,
    required this.proposalToSolveBy,
    required this.raisedByStage,
    required this.raisedOnStage,
    required this.staff,
    required this.raisedByIds,
    required this.raisedOnIds,
    required this.creatorId,
    required this.canEditRaisedBy,
    required this.canEditRaisedOnList,
    required this.canEditRaisedOn,
    required this.canEditComment,
    required this.canEditLinks,
    required this.canManageMeetings,
    required this.canSetRaisedByAgreement,
    required this.canSetRaisedOnAgreement,
    required this.canEditSolutions,
    required this.meetings,
    required this.solutions,
    required this.workChoices,
    required this.fileNames,
    required this.postedComments,
    this.websiteAttachments = const [],
  });

  final String title;
  final String request;
  final String commentDraft;
  final String raisedByLabel;
  final String raisedOnLabel;
  final String raisedByRepName;
  final String raisedOnRepName;
  final DateTime? requestToSolveBy;
  final DateTime? proposalToSolveBy;
  final String raisedByStage;
  final String raisedOnStage;
  final List<({String id, String name})> staff;
  final Set<String> raisedByIds;
  final Set<String> raisedOnIds;
  final String? creatorId;
  final bool canEditRaisedBy;
  final bool canEditRaisedOnList;
  final bool canEditRaisedOn;
  final bool canEditComment;
  final bool canEditLinks;
  final bool canManageMeetings;
  final bool canSetRaisedByAgreement;
  final bool canSetRaisedOnAgreement;
  final bool canEditSolutions;
  final List<AsanaProposalMeetingSnapshot> meetings;
  final List<AsanaProposalSolutionSnapshot> solutions;
  final List<AsanaProposalWorkChoice> workChoices;
  final List<String> fileNames;
  final List<String> postedComments;
  final List<({String url, String description})> websiteAttachments;

  String buildLlmContext() {
    final buf = StringBuffer()
      ..writeln('Today (Hong Kong): ${_ymd(HkTime.todayDateOnlyHk())}')
      ..writeln('Current proposal slide:')
      ..writeln('- title: ${_show(title)}')
      ..writeln('- request: ${_show(request)}')
      ..writeln('- raised-by representative: ${_show(raisedByRepName)} (not editable)')
      ..writeln('- raised by: ${_show(raisedByLabel)}')
      ..writeln('- raised-on representative: ${_show(raisedOnRepName)} (not editable here)')
      ..writeln('- raised on: ${_show(raisedOnLabel)}')
      ..writeln('- request to solve by: ${_day(requestToSolveBy)}')
      ..writeln('- proposal to solve by: ${_day(proposalToSolveBy)}')
      ..writeln('- agreed delivery date: derived when the two solve-by dates are the same day. Do not set it.')
      ..writeln('- raised-by stage: $raisedByStage')
      ..writeln('- raised-on stage: $raisedOnStage')
      ..writeln('- comment draft: ${_show(commentDraft)}');
    if (postedComments.isEmpty) {
      buf.writeln('Posted comments: (none)');
    } else {
      buf.writeln('Posted comments (already saved, do not rewrite them):');
      for (final comment in postedComments) {
        buf.writeln('- $comment');
      }
    }
    if (meetings.isEmpty) {
      buf.writeln('Meetings: (none)');
    } else {
      buf.writeln('Meetings:');
      for (final meeting in meetings) {
        final actions = meeting.actions
            .map((action) => action.trim())
            .where((action) => action.isNotEmpty)
            .toList();
        buf
          ..writeln('Meeting ${meeting.number}')
          ..writeln('  date: ${_day(meeting.date)}')
          ..writeln('  discussed: ${_show(meeting.discussed)}')
          ..writeln(
            '  actions: ${actions.isEmpty ? "(none)" : actions.join(" | ")}',
          )
          ..writeln(
            '  raised-by agreement: ${_agreement(meeting.raisedByAgreement)}',
          )
          ..writeln(
            '  raised-on agreement: ${_agreement(meeting.raisedOnAgreement)}',
          )
          ..writeln('  combined agreement: derived. Do not set it.');
      }
    }
    if (solutions.isEmpty) {
      buf.writeln('Solutions: (none)');
    } else {
      buf.writeln('Solutions:');
      for (final solution in solutions) {
        buf
          ..writeln('Solution ${solution.number}')
          ..writeln('  plan: ${_show(solution.plan)}')
          ..writeln(
            '  tasks and sub-tasks: ${solution.workLabels.isEmpty ? "(none)" : solution.workLabels.join(" | ")}',
          )
          ..writeln(
            '  current work keys: ${solution.workKeys.isEmpty ? "(none)" : solution.workKeys.join(", ")}',
          )
          ..writeln('  expected completion: derived from the linked due dates. Do not set it.')
          ..writeln('  status: derived from the linked work. Do not set it.');
      }
    }
    if (fileNames.isEmpty) {
      buf.writeln('Files: (none). A file cannot be created from this assistant.');
    } else {
      buf.writeln('Files already on the slide (cannot be created here):');
      for (final name in fileNames) {
        buf.writeln('- $name');
      }
    }
    if (websiteAttachments.isEmpty) {
      buf.writeln('Links: (none)');
    } else {
      buf.writeln('Links:');
      for (final link in websiteAttachments) {
        buf.writeln(
          '- ${link.url} — ${link.description.isEmpty ? "(no description)" : link.description}',
        );
      }
    }
    if (workChoices.isEmpty) {
      buf.writeln('Linkable work: (none loaded)');
    } else {
      buf.writeln('Linkable work (use these keys only):');
      for (final choice in workChoices) {
        buf.writeln('- [${choice.key}] ${choice.label} — ${choice.place}');
      }
    }
    if (staff.isNotEmpty) {
      buf.writeln('Available staff: ${staff.map((s) => s.name).join('; ')}');
    }
    buf
      ..writeln('Editable: ${_editableFields()}')
      ..writeln('Raised-by stage options: Requested, Resting, Withdrawn, Closed')
      ..writeln(
        'Raised-on stage options: Received, Studying, Can take up, Working on it, Cannot take up, Completed',
      );
    return buf.toString();
  }

  String _editableFields() {
    final fields = <String>[
      if (canEditRaisedBy) 'title',
      if (canEditRaisedBy) 'request',
      if (canEditRaisedBy) 'raisedByNames',
      if (canEditRaisedOnList) 'raisedOnNames',
      if (canEditRaisedBy) 'requestToSolveBy',
      if (canEditRaisedBy) 'raisedByStage',
      if (canEditRaisedOn) 'proposalToSolveBy',
      if (canEditRaisedOn) 'raisedOnStage',
      if (canManageMeetings) 'newMeetings',
      if (canManageMeetings) 'updateMeetings date, discussed, actions, remove',
      if (canSetRaisedByAgreement) 'raisedByAgreement',
      if (canSetRaisedOnAgreement) 'raisedOnAgreement',
      if (canEditSolutions) 'newSolutions',
      if (canEditSolutions) 'updateSolutions plan, workKeys, remove',
      if (canEditComment) 'comment',
      if (canEditLinks) 'websiteLinks',
    ];
    return fields.isEmpty ? '(none)' : fields.join(', ');
  }

  static String _show(String value) =>
      value.trim().isEmpty ? '(empty)' : value.trim();

  static String _day(DateTime? date) =>
      date == null ? '(empty)' : _ymd(date);

  static String _agreement(String value) =>
      value.trim().isEmpty ? 'Not answered' : value.trim();

  static String _ymd(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
}

/// Callbacks when a proposal suggestion is adopted.
class AsanaProposalAiApply {
  const AsanaProposalAiApply({
    required this.applyTitle,
    required this.applyRequest,
    required this.applyRaisedBy,
    required this.applyRaisedOn,
    required this.applyRequestToSolveBy,
    required this.applyProposalToSolveBy,
    required this.applyRaisedByStage,
    required this.applyRaisedOnStage,
    required this.applyComment,
    required this.applyWebsiteLink,
    required this.applyNewMeeting,
    required this.applyMeetingEdit,
    required this.applyNewSolution,
    required this.applySolutionEdit,
  });

  final void Function(String title) applyTitle;
  final void Function(String request) applyRequest;
  final void Function(Set<String> staffIds) applyRaisedBy;
  final void Function(Set<String> staffIds) applyRaisedOn;
  final void Function(DateTime date) applyRequestToSolveBy;
  final void Function(DateTime date) applyProposalToSolveBy;
  final void Function(String stage) applyRaisedByStage;
  final void Function(String stage) applyRaisedOnStage;
  final void Function(String comment) applyComment;
  final void Function(String url, String description) applyWebsiteLink;
  final void Function({
    DateTime? date,
    required String discussed,
    required List<String> actions,
  }) applyNewMeeting;
  final void Function(AsanaProposalMeetingEdit edit) applyMeetingEdit;
  final void Function({
    required String plan,
    required List<AsanaProposalWorkChoice> work,
  }) applyNewSolution;
  final void Function(AsanaProposalSolutionEdit edit) applySolutionEdit;
}

/// Turns proposal assistant JSON into adoptable lines.
class AsanaProposalAiSuggestionBuilder {
  static List<AsanaTaskAiSuggestionLine> build({
    required Map<String, dynamic> raw,
    required AsanaProposalAiFormSnapshot form,
    required AsanaProposalAiApply apply,
  }) {
    final lines = <AsanaTaskAiSuggestionLine>[];
    if (form.canEditRaisedBy) {
      _header(lines, raw, form, apply);
    }
    if (form.canEditRaisedOnList) {
      _people(
        lines,
        rawNames: raw['raisedOnNames'],
        form: form,
        fieldKey: AsanaTaskAiFieldKey.pic,
        fieldLabel: 'Raised on',
        currentIds: form.raisedOnIds,
        currentLabel: form.raisedOnLabel,
        keepCreator: false,
        onAdopt: apply.applyRaisedOn,
      );
    }
    if (form.canEditRaisedOn) {
      _raisedOn(lines, raw, form, apply);
    }
    if (form.canManageMeetings) {
      _meetings(lines, raw, form, apply);
    }
    if (form.canEditSolutions) {
      _solutions(lines, raw, form, apply);
    }
    if (form.canEditComment) {
      final comment = _str(raw['comment']);
      if (comment != null && !_same(comment, form.commentDraft)) {
        lines.add(
          AsanaTaskAiSuggestionLine.adopt(
            fieldKey: AsanaTaskAiFieldKey.comment,
            fieldLabel: 'Comment',
            currentValue: AsanaTaskAiSuggestionLine.displayCurrent(
              form.commentDraft,
            ),
            suggestedText: comment,
            onAdopt: () => apply.applyComment(comment),
          ),
        );
      }
    }
    if (form.canEditLinks) {
      var index = 0;
      for (final link in _links(raw['websiteLinks'])) {
        if (_hasLink(form, link.url)) continue;
        final text = link.description.isEmpty
            ? link.url
            : '${link.url} — ${link.description}';
        final captured = link;
        lines.add(
          AsanaTaskAiSuggestionLine.adopt(
            fieldKey: AsanaTaskAiFieldKey.websiteLink,
            linkIndex: index,
            fieldLabel: 'Link',
            currentValue: '(none)',
            suggestedText: text,
            onAdopt: () =>
                apply.applyWebsiteLink(captured.url, captured.description),
          ),
        );
        index++;
      }
    }
    if (!lines.any((line) => line.adoptable)) {
      return [
        AsanaTaskAiSuggestionLine.info(
          _str(raw['message']) ??
              'No proposal fields could be inferred from this prompt. Try being more specific.',
        ),
      ];
    }
    return lines;
  }

  static void _header(
    List<AsanaTaskAiSuggestionLine> lines,
    Map<String, dynamic> raw,
    AsanaProposalAiFormSnapshot form,
    AsanaProposalAiApply apply,
  ) {
    final title = _str(raw['title']);
    if (title != null && !_same(title, form.title)) {
      lines.add(
        AsanaTaskAiSuggestionLine.adopt(
          fieldKey: AsanaTaskAiFieldKey.taskName,
          fieldLabel: 'Proposal name',
          currentValue: AsanaTaskAiSuggestionLine.displayCurrent(form.title),
          suggestedText: title,
          onAdopt: () => apply.applyTitle(title),
        ),
      );
    }
    final request = _str(raw['request']);
    if (request != null && !_same(request, form.request)) {
      lines.add(
        AsanaTaskAiSuggestionLine.adopt(
          fieldKey: AsanaTaskAiFieldKey.description,
          fieldLabel: 'Request',
          currentValue: AsanaTaskAiSuggestionLine.displayCurrent(form.request),
          suggestedText: request,
          onAdopt: () => apply.applyRequest(request),
        ),
      );
    }
    _people(
      lines,
      rawNames: raw['raisedByNames'],
      form: form,
      fieldKey: AsanaTaskAiFieldKey.assignees,
      fieldLabel: 'Raised by',
      currentIds: form.raisedByIds,
      currentLabel: form.raisedByLabel,
      keepCreator: true,
      onAdopt: apply.applyRaisedBy,
    );
    final requestDate = _date(_str(raw['requestToSolveBy']));
    if (requestDate != null && !_sameDay(requestDate, form.requestToSolveBy)) {
      lines.add(
        AsanaTaskAiSuggestionLine.adopt(
          fieldKey: AsanaTaskAiFieldKey.startDate,
          fieldLabel: 'Request to solve by',
          currentValue: form.requestToSolveBy == null
              ? '(empty)'
              : _displayDate(form.requestToSolveBy!),
          suggestedText: _displayDate(requestDate),
          onAdopt: () => apply.applyRequestToSolveBy(requestDate),
        ),
      );
    }
    final byStage = _choice(_str(raw['raisedByStage']), const [
      'Requested',
      'Resting',
      'Withdrawn',
      'Closed',
    ]);
    if (byStage != null && byStage != form.raisedByStage) {
      lines.add(
        AsanaTaskAiSuggestionLine.adopt(
          fieldKey: AsanaTaskAiFieldKey.proposalRaisedByStage,
          fieldLabel: 'Raised-by stage',
          currentValue: form.raisedByStage,
          suggestedText: byStage,
          onAdopt: () => apply.applyRaisedByStage(byStage),
        ),
      );
    }
  }

  static void _raisedOn(
    List<AsanaTaskAiSuggestionLine> lines,
    Map<String, dynamic> raw,
    AsanaProposalAiFormSnapshot form,
    AsanaProposalAiApply apply,
  ) {
    final onDate = _date(_str(raw['proposalToSolveBy']));
    if (onDate != null && !_sameDay(onDate, form.proposalToSolveBy)) {
      lines.add(
        AsanaTaskAiSuggestionLine.adopt(
          fieldKey: AsanaTaskAiFieldKey.dueDate,
          fieldLabel: 'Proposal to solve by',
          currentValue: form.proposalToSolveBy == null
              ? '(empty)'
              : _displayDate(form.proposalToSolveBy!),
          suggestedText: _displayDate(onDate),
          onAdopt: () => apply.applyProposalToSolveBy(onDate),
        ),
      );
    }
    final onStage = _choice(_str(raw['raisedOnStage']), const [
      'Received',
      'Studying',
      'Can take up',
      'Working on it',
      'Cannot take up',
      'Completed',
    ]);
    if (onStage != null && onStage != form.raisedOnStage) {
      lines.add(
        AsanaTaskAiSuggestionLine.adopt(
          fieldKey: AsanaTaskAiFieldKey.proposalRaisedOnStage,
          fieldLabel: 'Raised-on stage',
          currentValue: form.raisedOnStage,
          suggestedText: onStage,
          onAdopt: () => apply.applyRaisedOnStage(onStage),
        ),
      );
    }
  }

  static void _meetings(
    List<AsanaTaskAiSuggestionLine> lines,
    Map<String, dynamic> raw,
    AsanaProposalAiFormSnapshot form,
    AsanaProposalAiApply apply,
  ) {
    final created = raw['newMeetings'];
    if (created is List) {
      var index = 0;
      for (final item in created) {
        if (item is! Map || index >= 5) continue;
        final discussed = _str(item['discussed']) ?? '';
        final actions = _stringList(item['actions']);
        final date = _date(_str(item['date'])) ?? HkTime.todayDateOnlyHk();
        if (discussed.isEmpty &&
            actions.isEmpty &&
            _str(item['date']) == null) {
          continue;
        }
        final summary = [
          _displayDate(date),
          if (discussed.isNotEmpty) discussed,
          if (actions.isNotEmpty) actions.join('; '),
        ].join('\n');
        final capturedDiscussed = discussed;
        final capturedActions = actions;
        final capturedDate = date;
        lines.add(
          AsanaTaskAiSuggestionLine.adopt(
            fieldKey: AsanaTaskAiFieldKey.proposalNewMeeting,
            linkIndex: index,
            fieldLabel: 'New meeting',
            currentValue: '(none)',
            suggestedText: summary,
            onAdopt: () => apply.applyNewMeeting(
              date: capturedDate,
              discussed: capturedDiscussed,
              actions: capturedActions,
            ),
          ),
        );
        index++;
      }
    }
    final updates = raw['updateMeetings'];
    if (updates is! List) return;
    for (final item in updates) {
      if (item is! Map) continue;
      final number = _int(item['number']);
      if (number == null) continue;
      AsanaProposalMeetingSnapshot? meeting;
      for (final candidate in form.meetings) {
        if (candidate.number == number) meeting = candidate;
      }
      if (meeting == null) continue;
      final current = meeting;
      if (item['remove'] == true) {
        lines.add(
          AsanaTaskAiSuggestionLine.adopt(
            fieldKey: AsanaTaskAiFieldKey.proposalRemoveMeeting,
            linkIndex: number - 1,
            fieldLabel: 'Meeting $number',
            currentValue: current.discussed.trim().isEmpty
                ? '(empty)'
                : current.discussed.trim(),
            suggestedText: 'Remove this meeting',
            onAdopt: () => apply.applyMeetingEdit(
              AsanaProposalMeetingEdit(
                id: current.id,
                number: number,
                remove: true,
              ),
            ),
          ),
        );
        continue;
      }
      final date = _date(_str(item['date']));
      if (date != null && !_sameDay(date, current.date)) {
        lines.add(
          AsanaTaskAiSuggestionLine.adopt(
            fieldKey: AsanaTaskAiFieldKey.proposalMeetingDate,
            linkIndex: number - 1,
            fieldLabel: 'Meeting date',
            currentValue: current.date == null
                ? '(empty)'
                : _displayDate(current.date!),
            suggestedText: _displayDate(date),
            onAdopt: () => apply.applyMeetingEdit(
              AsanaProposalMeetingEdit(
                id: current.id,
                number: number,
                date: date,
                setDate: true,
              ),
            ),
          ),
        );
      }
      final discussed = _str(item['discussed']);
      if (discussed != null && !_same(discussed, current.discussed)) {
        lines.add(
          AsanaTaskAiSuggestionLine.adopt(
            fieldKey: AsanaTaskAiFieldKey.proposalMeetingDiscussed,
            linkIndex: number - 1,
            fieldLabel: 'Discussed',
            currentValue: AsanaTaskAiSuggestionLine.displayCurrent(
              current.discussed,
            ),
            suggestedText: discussed,
            onAdopt: () => apply.applyMeetingEdit(
              AsanaProposalMeetingEdit(
                id: current.id,
                number: number,
                discussed: discussed,
              ),
            ),
          ),
        );
      }
      if (item['actions'] is List) {
        final actions = _stringList(item['actions']);
        final now = current.actions
            .map((action) => action.trim())
            .where((action) => action.isNotEmpty)
            .toList();
        if (!_sameList(actions, now)) {
          lines.add(
            AsanaTaskAiSuggestionLine.adopt(
              fieldKey: AsanaTaskAiFieldKey.proposalMeetingActions,
              linkIndex: number - 1,
              fieldLabel: 'Action items',
              currentValue: now.isEmpty ? '(none)' : now.join('\n'),
              suggestedText: actions.isEmpty ? '(none)' : actions.join('\n'),
              onAdopt: () => apply.applyMeetingEdit(
                AsanaProposalMeetingEdit(
                  id: current.id,
                  number: number,
                  actions: actions,
                ),
              ),
            ),
          );
        }
      }
      final contentChanges =
          discussed != null || item['actions'] is List;
      if (!contentChanges && form.canSetRaisedByAgreement) {
        _agreementLine(
          lines,
          raw: _str(item['raisedByAgreement']),
          current: current.raisedByAgreement,
          fieldKey: AsanaTaskAiFieldKey.proposalMeetingByAgreement,
          label: 'Raised-by agreement',
          linkIndex: number - 1,
          onAdopt: (value) => apply.applyMeetingEdit(
            AsanaProposalMeetingEdit(
              id: current.id,
              number: number,
              raisedByAgreement: value,
            ),
          ),
        );
      }
      if (!contentChanges && form.canSetRaisedOnAgreement) {
        _agreementLine(
          lines,
          raw: _str(item['raisedOnAgreement']),
          current: current.raisedOnAgreement,
          fieldKey: AsanaTaskAiFieldKey.proposalMeetingOnAgreement,
          label: 'Raised-on agreement',
          linkIndex: number - 1,
          onAdopt: (value) => apply.applyMeetingEdit(
            AsanaProposalMeetingEdit(
              id: current.id,
              number: number,
              raisedOnAgreement: value,
            ),
          ),
        );
      }
    }
  }

  static void _solutions(
    List<AsanaTaskAiSuggestionLine> lines,
    Map<String, dynamic> raw,
    AsanaProposalAiFormSnapshot form,
    AsanaProposalAiApply apply,
  ) {
    final created = raw['newSolutions'];
    if (created is List) {
      var index = 0;
      for (final item in created) {
        if (item is! Map || index >= 5) continue;
        final plan = _str(item['plan']);
        if (plan == null) continue;
        final work = _work(item['workKeys'], form);
        final text = [
          plan,
          if (work.isNotEmpty) work.map((choice) => choice.label).join('\n'),
        ].join('\n');
        final captured = work;
        lines.add(
          AsanaTaskAiSuggestionLine.adopt(
            fieldKey: AsanaTaskAiFieldKey.proposalNewSolution,
            linkIndex: index,
            fieldLabel: 'New solution',
            currentValue: '(none)',
            suggestedText: text,
            onAdopt: () => apply.applyNewSolution(plan: plan, work: captured),
          ),
        );
        index++;
      }
    }
    final updates = raw['updateSolutions'];
    if (updates is! List) return;
    for (final item in updates) {
      if (item is! Map) continue;
      final number = _int(item['number']);
      if (number == null) continue;
      AsanaProposalSolutionSnapshot? solution;
      for (final candidate in form.solutions) {
        if (candidate.number == number) solution = candidate;
      }
      if (solution == null) continue;
      final current = solution;
      if (item['remove'] == true) {
        lines.add(
          AsanaTaskAiSuggestionLine.adopt(
            fieldKey: AsanaTaskAiFieldKey.proposalRemoveSolution,
            linkIndex: number - 1,
            fieldLabel: 'Solution $number',
            currentValue: AsanaTaskAiSuggestionLine.displayCurrent(current.plan),
            suggestedText: 'Remove this solution',
            onAdopt: () => apply.applySolutionEdit(
              AsanaProposalSolutionEdit(
                id: current.id,
                number: number,
                remove: true,
              ),
            ),
          ),
        );
        continue;
      }
      final plan = _str(item['plan']);
      if (plan != null && !_same(plan, current.plan)) {
        lines.add(
          AsanaTaskAiSuggestionLine.adopt(
            fieldKey: AsanaTaskAiFieldKey.proposalPlan,
            linkIndex: number - 1,
            fieldLabel: 'Plan',
            currentValue: AsanaTaskAiSuggestionLine.displayCurrent(current.plan),
            suggestedText: plan,
            onAdopt: () => apply.applySolutionEdit(
              AsanaProposalSolutionEdit(
                id: current.id,
                number: number,
                plan: plan,
              ),
            ),
          ),
        );
      }
      if (item['workKeys'] is List) {
        final rawKeys = _stringList(item['workKeys']);
        final work = _work(item['workKeys'], form);
        if (rawKeys.isNotEmpty && work.isEmpty) continue;
        final keys = work.map((choice) => choice.key).toList();
        if (!_sameList(keys, current.workKeys)) {
          lines.add(
            AsanaTaskAiSuggestionLine.adopt(
              fieldKey: AsanaTaskAiFieldKey.proposalSolutionLinks,
              linkIndex: number - 1,
              fieldLabel: 'Tasks and sub-tasks',
              currentValue: current.workLabels.isEmpty
                  ? '(none)'
                  : current.workLabels.join('\n'),
              suggestedText: work.isEmpty
                  ? '(none)'
                  : work.map((choice) => choice.label).join('\n'),
              onAdopt: () => apply.applySolutionEdit(
                AsanaProposalSolutionEdit(
                  id: current.id,
                  number: number,
                  work: work,
                ),
              ),
            ),
          );
        }
      }
    }
  }

  static void _agreementLine(
    List<AsanaTaskAiSuggestionLine> lines, {
    required String? raw,
    required String current,
    required AsanaTaskAiFieldKey fieldKey,
    required String label,
    required int linkIndex,
    required void Function(String value) onAdopt,
  }) {
    final value = _agreement(raw);
    if (value == null || value == current.trim()) return;
    lines.add(
      AsanaTaskAiSuggestionLine.adopt(
        fieldKey: fieldKey,
        linkIndex: linkIndex,
        fieldLabel: label,
        currentValue: current.trim().isEmpty ? 'Not answered' : current.trim(),
        suggestedText: value.isEmpty ? 'Not answered' : value,
        onAdopt: () => onAdopt(value),
      ),
    );
  }

  static void _people(
    List<AsanaTaskAiSuggestionLine> lines, {
    required dynamic rawNames,
    required AsanaProposalAiFormSnapshot form,
    required AsanaTaskAiFieldKey fieldKey,
    required String fieldLabel,
    required Set<String> currentIds,
    required String currentLabel,
    required bool keepCreator,
    required void Function(Set<String> ids) onAdopt,
  }) {
    final names = _stringList(rawNames);
    if (names.isEmpty) return;
    final resolved = <String>{};
    final missing = <String>[];
    for (final name in names) {
      final ids = _matchStaff(name, form.staff);
      if (ids.isEmpty) {
        missing.add(name);
      } else {
        resolved.add(ids.first);
      }
    }
    final creator = form.creatorId?.trim() ?? '';
    if (keepCreator && creator.isNotEmpty) resolved.add(creator);
    if (!keepCreator && creator.isNotEmpty) {
      resolved.removeWhere(
        (id) => id.trim().toLowerCase() == creator.toLowerCase(),
      );
    }
    if (missing.isNotEmpty) {
      lines.add(
        AsanaTaskAiSuggestionLine.info(
          'Could not match $fieldLabel: ${missing.join(', ')}',
          fieldKey: fieldKey,
        ),
      );
    }
    if (resolved.isEmpty || _sameIds(resolved, currentIds)) return;
    final suggested = resolved
        .map((id) {
          for (final person in form.staff) {
            if (person.id == id) return person.name;
          }
          return id;
        })
        .join(', ');
    final ids = Set<String>.from(resolved);
    lines.add(
      AsanaTaskAiSuggestionLine.adopt(
        fieldKey: fieldKey,
        fieldLabel: fieldLabel,
        currentValue: currentLabel.trim().isEmpty ? '(none)' : currentLabel.trim(),
        suggestedText: suggested,
        onAdopt: () => onAdopt(ids),
      ),
    );
  }

  static List<AsanaProposalWorkChoice> _work(
    dynamic raw,
    AsanaProposalAiFormSnapshot form,
  ) {
    final wanted = _stringList(raw).map((key) => key.toLowerCase()).toSet();
    if (wanted.isEmpty) return const [];
    final out = <AsanaProposalWorkChoice>[];
    final seen = <String>{};
    for (final choice in form.workChoices) {
      if (!wanted.contains(choice.key.toLowerCase())) continue;
      final id = choice.subtaskId ?? choice.taskId;
      if (!seen.add(id)) continue;
      out.add(choice);
    }
    return out;
  }

  static String _displayDate(DateTime d) =>
      HkTime.formatInstantAsHk(d, 'MMM d, yyyy');

  static String? _str(dynamic value) {
    if (value == null) return null;
    final text = value.toString().trim();
    return text.isEmpty ? null : text;
  }

  static int? _int(dynamic value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    return int.tryParse(value?.toString().trim() ?? '');
  }

  static List<String> _stringList(dynamic value) {
    if (value is! List) return const [];
    return value
        .map((item) => item?.toString().trim() ?? '')
        .where((item) => item.isNotEmpty)
        .toList();
  }

  static bool _same(String a, String b) =>
      a.trim().toLowerCase() == b.trim().toLowerCase();

  static bool _sameList(List<String> a, List<String> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (!_same(a[i], b[i])) return false;
    }
    return true;
  }

  static bool _sameIds(Set<String> a, Set<String> b) {
    final left = a.map((id) => id.trim().toLowerCase()).toSet();
    final right = b.map((id) => id.trim().toLowerCase()).toSet();
    return left.length == right.length && left.containsAll(right);
  }

  static bool _sameDay(DateTime a, DateTime? b) =>
      b != null && a.year == b.year && a.month == b.month && a.day == b.day;

  static DateTime? _date(String? raw) {
    if (raw == null) return null;
    final match = RegExp(r'(\d{4})-(\d{1,2})-(\d{1,2})').firstMatch(raw);
    if (match == null) return null;
    final year = int.parse(match.group(1)!);
    final month = int.parse(match.group(2)!);
    final day = int.parse(match.group(3)!);
    final parsed = DateTime(year, month, day);
    if (parsed.year != year || parsed.month != month || parsed.day != day) {
      return null;
    }
    return parsed;
  }

  static String? _choice(String? raw, List<String> choices) {
    if (raw == null) return null;
    final query = raw.trim().toLowerCase();
    for (final choice in choices) {
      if (choice.toLowerCase() == query) return choice;
    }
    return null;
  }

  static String? _agreement(String? raw) {
    if (raw == null) return null;
    final query = raw.trim().toLowerCase();
    if (query == 'agreed') return 'Agreed';
    if (query == 'not agreed') return 'Not agreed';
    if (query == 'not answered' || query == 'empty') return '';
    return null;
  }

  static List<String> _matchStaff(
    String name,
    List<({String id, String name})> staff,
  ) {
    final query = name.trim().toLowerCase();
    if (query.isEmpty) return const [];
    final exact = [
      for (final person in staff)
        if (person.name.trim().toLowerCase() == query) person.id,
    ];
    if (exact.isNotEmpty) return exact;
    return [
      for (final person in staff)
        if (person.name.trim().toLowerCase().contains(query)) person.id,
    ];
  }

  static List<({String url, String description})> _links(dynamic value) {
    if (value is! List) return const [];
    final out = <({String url, String description})>[];
    for (final item in value) {
      if (item is! Map) continue;
      final url = _str(item['url']);
      if (url == null) continue;
      final shown = url.startsWith('http://') || url.startsWith('https://')
          ? url
          : 'https://$url';
      out.add((url: shown, description: _str(item['description']) ?? ''));
    }
    return out;
  }

  static bool _hasLink(AsanaProposalAiFormSnapshot form, String url) {
    String norm(String raw) {
      var text = raw.trim().toLowerCase();
      if (text.endsWith('/')) text = text.substring(0, text.length - 1);
      if (text.startsWith('https://')) text = text.substring(8);
      if (text.startsWith('http://')) text = text.substring(7);
      return text;
    }

    final wanted = norm(url);
    return form.websiteAttachments.any((link) => norm(link.url) == wanted);
  }
}
