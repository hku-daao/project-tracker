import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../models/proposal.dart';
import 'asana_anchored_overlay.dart';
import 'asana_detail_widgets.dart';
import 'asana_theme.dart';

/// Pick one task or sub-task the raised-on representative can see.
/// Search and the dropdowns share one choice: the later action replaces the earlier one.
Future<ProposalSolutionLink?> showProposalWorkPicker({
  required LayerLink anchorLink,
  required BuildContext anchorContext,
  required List<ProposalWorkProject> projects,
  Set<String> takenTaskIds = const {},
  Set<String> takenSubtaskIds = const {},
}) {
  final media = MediaQuery.of(anchorContext);
  final maxHeight = math.max(160.0, media.size.height - 16);
  final width = math.max(280.0, math.min(420.0, media.size.width - 24));
  final result = Completer<ProposalSolutionLink?>();
  showAsanaAnchoredOverlay(
    anchorLink: anchorLink,
    anchorContext: anchorContext,
    panelWidth: width,
    builder: (context, close) {
      return _ProposalWorkPicker(
        projects: projects,
        maxHeight: maxHeight,
        takenTaskIds: takenTaskIds,
        takenSubtaskIds: takenSubtaskIds,
        onDone: (link) {
          if (!result.isCompleted) result.complete(link);
          close();
        },
      );
    },
  ).whenComplete(() {
    if (!result.isCompleted) result.complete(null);
  });
  return result.future;
}

class _WorkHit {
  const _WorkHit({
    required this.project,
    required this.group,
    required this.task,
    this.subtask,
  });

  final ProposalWorkProject project;
  final ProposalWorkGroup group;
  final ProposalWorkTaskNode task;
  final ProposalWorkItem? subtask;
}

class _ProposalWorkPicker extends StatefulWidget {
  const _ProposalWorkPicker({
    required this.projects,
    required this.maxHeight,
    required this.takenTaskIds,
    required this.takenSubtaskIds,
    required this.onDone,
  });

  final List<ProposalWorkProject> projects;
  final double maxHeight;
  final Set<String> takenTaskIds;
  final Set<String> takenSubtaskIds;
  final void Function(ProposalSolutionLink? link) onDone;

  @override
  State<_ProposalWorkPicker> createState() => _ProposalWorkPickerState();
}

class _ProposalWorkPickerState extends State<_ProposalWorkPicker> {
  final _search = TextEditingController();
  String? _projectId;
  String? _groupId;
  String? _taskId;
  String? _choice;
  String _open = '';

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  List<ProposalWorkProject> get _projects {
    final named = [
      for (final project in widget.projects)
        if (project.id.trim().isNotEmpty) project,
    ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    final none = [
      for (final project in widget.projects)
        if (project.id.trim().isEmpty) project,
    ];
    return [...named, ...none];
  }

  ProposalWorkProject? get _project {
    for (final project in widget.projects) {
      if (project.id == _projectId) return project;
    }
    return null;
  }

  List<ProposalWorkGroup> _groupsOf(ProposalWorkProject project) {
    final named = [
      for (final group in project.groups)
        if (group.id.trim().isNotEmpty) group,
    ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    final none = [
      for (final group in project.groups)
        if (group.id.trim().isEmpty)
          ProposalWorkGroup(
            id: group.id,
            name: 'No sub-project',
            tasks: group.tasks,
          ),
    ];
    return [...named, ...none];
  }

  ProposalWorkGroup? get _group {
    final project = _project;
    if (project == null || _groupId == null) return null;
    for (final group in _groupsOf(project)) {
      if (group.id == _groupId) return group;
    }
    return null;
  }

  bool _taskTaken(ProposalWorkTaskNode task) =>
      widget.takenTaskIds.contains(task.id);

  bool _subTaken(ProposalWorkItem sub) =>
      widget.takenSubtaskIds.contains(sub.id);

  List<({ProposalWorkGroup group, ProposalWorkTaskNode task})> get _taskRows {
    final project = _project;
    final group = _group;
    final Iterable<ProposalWorkGroup> groups;
    if (project != null && group != null) {
      groups = [group];
    } else if (project != null) {
      groups = _groupsOf(project);
    } else {
      groups = [
        for (final item in _projects)
          if (item.id.trim().isEmpty) ..._groupsOf(item),
      ];
    }
    return [
      for (final item in groups)
        for (final task in item.tasks)
          if (!_taskTaken(task)) (group: item, task: task),
    ];
  }

  bool get _canPickTask => _project != null || _taskRows.isNotEmpty;

  ProposalWorkTaskNode? get _task {
    for (final row in _taskRows) {
      if (row.task.id == _taskId) return row.task;
    }
    return null;
  }

  bool get _choiceReady {
    final task = _task;
    if (task == null || _choice == null) return false;
    if (_choice == 'task') return true;
    return task.subtasks.any((item) => item.id == _choice);
  }

  ProposalSolutionLink? get _link {
    final task = _task;
    if (task == null || !_choiceReady) return null;
    if (_choice == 'task') {
      return ProposalSolutionLink(
        taskId: task.id,
        label: task.name,
        dueDate: task.dueDate,
        workStatus: task.workStatus,
      );
    }
    for (final item in task.subtasks) {
      if (item.id == _choice) {
        return ProposalSolutionLink(
          taskId: task.id,
          subtaskId: item.id,
          label: item.name,
          dueDate: item.dueDate,
          workStatus: item.workStatus,
        );
      }
    }
    return null;
  }

  List<_WorkHit> get _hits {
    final query = _search.text.trim().toLowerCase();
    if (query.isEmpty) return const [];
    final hits = <_WorkHit>[];
    for (final project in _projects) {
      for (final group in _groupsOf(project)) {
        for (final task in group.tasks) {
          if (_taskTaken(task)) continue;
          if (task.name.toLowerCase().contains(query)) {
            hits.add(_WorkHit(project: project, group: group, task: task));
          }
          for (final sub in task.subtasks) {
            if (!_subTaken(sub) && sub.name.toLowerCase().contains(query)) {
              hits.add(
                _WorkHit(
                  project: project,
                  group: group,
                  task: task,
                  subtask: sub,
                ),
              );
            }
          }
          if (hits.length >= 12) return hits;
        }
      }
    }
    return hits;
  }

  void _applyHit(_WorkHit hit) {
    setState(() {
      _projectId = hit.project.id;
      _groupId = hit.group.id;
      _taskId = hit.task.id;
      _choice = hit.subtask?.id ?? 'task';
      _open = '';
      _search.clear();
    });
  }

  void _toggle(String which) {
    if (which == 'group' && _project == null) return;
    if (which == 'task' && !_canPickTask) return;
    if (which == 'sub' && _task == null) return;
    setState(() {
      _open = _open == which ? '' : which;
      _search.clear();
    });
  }

  String _place(_WorkHit hit) {
    final project = hit.project.id.trim().isEmpty ? 'No project' : hit.project.name;
    final group = hit.group.id.trim().isEmpty ? 'No sub-project' : hit.group.name;
    if (hit.subtask != null) return '$project · ${hit.task.name}';
    return '$project · $group';
  }

  @override
  Widget build(BuildContext context) {
    final project = _project;
    final group = _group;
    final task = _task;
    final hits = _hits;
    final searching = _search.text.trim().isNotEmpty;
    final link = _link;
    return Material(
      color: Colors.white,
      elevation: 8,
      borderRadius: BorderRadius.circular(8),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: widget.maxHeight),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Flexible(
              fit: FlexFit.loose,
              child: ListView(
                shrinkWrap: true,
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
                children: [
                  _searchField(),
                  if (searching) ...[
                    const SizedBox(height: 8),
                    if (hits.isEmpty)
                      Text(
                        'No match',
                        style: asanaDetailValueStyle(context).copyWith(
                          color: kAsanaTextSecondary,
                        ),
                      )
                    else
                      for (final hit in hits) _hitLine(hit),
                  ],
                  const SizedBox(height: 8),
                  _menu(
                    label: project == null
                        ? 'Select project'
                        : (project.id.trim().isEmpty ? 'No project' : project.name),
                    open: _open == 'project',
                    enabled: true,
                    onTap: () => _toggle('project'),
                  ),
                  if (_open == 'project')
                    _choices([
                      for (final item in _projects)
                        (
                          item.id.trim().isEmpty ? 'No project' : item.name,
                          item.id == _projectId,
                          () => setState(() {
                            _projectId = item.id;
                            _groupId = null;
                            _taskId = null;
                            _choice = null;
                            _open = '';
                          }),
                        ),
                    ]),
                  const SizedBox(height: 8),
                  _menu(
                    label: group == null
                        ? 'Select sub-project'
                        : (group.id.trim().isEmpty ? 'No sub-project' : group.name),
                    open: _open == 'group',
                    enabled: project != null,
                    onTap: () => _toggle('group'),
                  ),
                  if (_open == 'group' && project != null)
                    _choices([
                      for (final item in _groupsOf(project))
                        (
                          item.name,
                          item.id == _groupId,
                          () => setState(() {
                            _groupId = item.id;
                            _taskId = null;
                            _choice = null;
                            _open = '';
                          }),
                        ),
                    ]),
                  const SizedBox(height: 8),
                  _menu(
                    label: task == null ? 'Select task' : task.name,
                    open: _open == 'task',
                    enabled: _canPickTask,
                    onTap: () => _toggle('task'),
                  ),
                  if (_open == 'task' && _canPickTask)
                    _choices([
                      for (final row in _taskRows)
                        (
                          row.task.name,
                          row.task.id == _taskId,
                          () => setState(() {
                            _taskId = row.task.id;
                            _choice = 'task';
                            _open = '';
                          }),
                        ),
                    ]),
                  const SizedBox(height: 8),
                  _menu(
                    label: _subLabel(task),
                    open: _open == 'sub',
                    enabled: task != null,
                    onTap: () => _toggle('sub'),
                  ),
                  if (_open == 'sub' && task != null)
                    _choices([
                      (
                        '—',
                        _choice == 'task',
                        () => setState(() {
                          _choice = 'task';
                          _open = '';
                        }),
                      ),
                      for (final sub in task.subtasks)
                        if (!_subTaken(sub))
                          (
                            sub.name,
                            _choice == sub.id,
                            () => setState(() {
                              _choice = sub.id;
                              _open = '';
                            }),
                          ),
                    ]),
                ],
              ),
            ),
            const Divider(height: 1, color: Color(0xFFE5E7EB)),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 4, 8, 4),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      link == null
                          ? ''
                          : (link.subtaskId == null
                                ? 'Task: ${link.label}'
                                : 'Sub-task: ${link.label}'),
                      style: asanaDetailValueStyle(context).copyWith(
                        color: kAsanaTextSecondary,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => widget.onDone(link),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                      child: Text(
                        'Done',
                        style: asanaDetailValueStyle(
                          context,
                          weight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  String _subLabel(ProposalWorkTaskNode? task) {
    if (task == null) return 'Select sub-task';
    for (final sub in task.subtasks) {
      if (sub.id == _choice) return sub.name;
    }
    return '—';
  }

  Widget _searchField() {
    return Container(
      decoration: BoxDecoration(
        border: Border.all(color: const Color(0xFFB0BEC5)),
        borderRadius: BorderRadius.circular(4),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      child: Row(
        children: [
          const Icon(Icons.search, size: 16, color: kAsanaTextSecondary),
          const SizedBox(width: 6),
          Expanded(
            child: TextField(
              controller: _search,
              style: asanaDetailValueStyle(context),
              decoration: InputDecoration(
                isDense: true,
                border: InputBorder.none,
                hintText: 'Search task or sub-task',
                hintStyle: asanaDetailValueStyle(context).copyWith(
                  color: kAsanaTextSecondary,
                  fontWeight: FontWeight.w400,
                ),
                contentPadding: const EdgeInsets.symmetric(vertical: 8),
              ),
              onChanged: (_) => setState(() => _open = ''),
            ),
          ),
        ],
      ),
    );
  }

  Widget _hitLine(_WorkHit hit) {
    final name = hit.subtask?.name ?? hit.task.name;
    final kind = hit.subtask == null ? 'Task' : 'Sub-task';
    return InkWell(
      onTap: () => _applyHit(hit),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('$kind: $name', style: asanaDetailValueStyle(context)),
            Text(
              _place(hit),
              style: asanaDetailLabelStyle(context),
            ),
          ],
        ),
      ),
    );
  }

  Widget _menu({
    required String label,
    required bool open,
    required bool enabled,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: enabled ? onTap : null,
      borderRadius: BorderRadius.circular(4),
      child: Container(
        decoration: BoxDecoration(
          border: Border.all(color: const Color(0xFFB0BEC5)),
          borderRadius: BorderRadius.circular(4),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
        child: Row(
          children: [
            Expanded(
              child: Text(
                label,
                style: asanaDetailValueStyle(context).copyWith(
                  color: enabled ? null : kAsanaTextSecondary,
                ),
                overflow: TextOverflow.ellipsis,
              ),
            ),
            Icon(
              open ? Icons.keyboard_arrow_up : Icons.keyboard_arrow_down,
              size: 18,
              color: kAsanaTextSecondary,
            ),
          ],
        ),
      ),
    );
  }

  Widget _choices(List<(String label, bool selected, VoidCallback onTap)> rows) {
    return Container(
      margin: const EdgeInsets.only(top: 4),
      decoration: BoxDecoration(
        border: Border.all(color: const Color(0xFFE5E7EB)),
        borderRadius: BorderRadius.circular(4),
        color: const Color(0xFFF9FAFB),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < rows.length; i++) ...[
            if (i > 0) const Divider(height: 1, color: Color(0xFFE5E7EB)),
            InkWell(
              onTap: rows[i].$3,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                child: Text(
                  rows[i].$1,
                  style: asanaDetailValueStyle(
                    context,
                    weight: rows[i].$2 ? FontWeight.w700 : FontWeight.w400,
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
