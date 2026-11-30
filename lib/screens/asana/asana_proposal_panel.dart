import 'dart:typed_data';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:uuid/uuid.dart';

import '../../app_state.dart';
import '../asana_landing_screen.dart';
import '../../config/postgrest_config.dart';
import '../../models/proposal.dart';
import '../../models/staff_for_assignment.dart';
import '../../services/attachment_upload_service.dart';
import '../../services/database_service.dart';
import '../../services/task_fetch_visibility.dart';
import '../../utils/attachment_file_pick.dart';
import '../../utils/attachment_url_launch.dart';
import '../../utils/file_drop_region.dart';
import '../../utils/hk_time.dart';
import 'asana_assignee_field.dart';
import 'asana_assignee_picker.dart';
import 'asana_attachment_draft_tile.dart';
import 'asana_attachment_menu.dart';
import 'asana_blocking_loading_overlay.dart';
import 'asana_detail_widgets.dart';
import 'asana_due_badge.dart';
import 'asana_filter_widgets.dart';
import 'asana_name_freshness.dart';
import 'asana_proposal_ai_assistant.dart';
import 'asana_proposal_link_picker.dart';
import 'asana_task_ai_assistant.dart';
import 'asana_theme.dart';
import 'asana_value_chips.dart';

class _MeetingDraft {
  _MeetingDraft({
    required this.id,
    required this.date,
    required this.discussed,
    required this.actions,
    required this.byAgreement,
    required this.onAgreement,
    this.createdBy,
  });

  final String id;
  DateTime? date;
  final TextEditingController discussed;
  final List<TextEditingController> actions;
  String byAgreement;
  String onAgreement;
  final String? createdBy;

  void dispose() {
    discussed.dispose();
    for (final action in actions) {
      action.dispose();
    }
  }
}

class _ProposalAttachment {
  _ProposalAttachment({
    this.id,
    String? url,
    String? desc,
    this.pendingBytes,
    this.pendingFilename,
    this.mimeType,
    this.isWebsiteLink = false,
  }) : urlController = TextEditingController(text: url ?? ''),
       descController = TextEditingController(text: desc ?? '');

  final String? id;
  final TextEditingController urlController;
  final TextEditingController descController;
  Uint8List? pendingBytes;
  String? pendingFilename;
  String? mimeType;
  bool isWebsiteLink;

  bool get isPendingFile => pendingBytes != null;

  void dispose() {
    urlController.dispose();
    descController.dispose();
  }
}

class _SolutionDraft {
  _SolutionDraft({
    required this.id,
    required this.plan,
    required this.record,
    required this.date,
    required this.links,
  });

  final String id;
  final TextEditingController plan;
  String record;
  DateTime? date;
  List<ProposalSolutionLink> links;
  final LayerLink linkAnchor = LayerLink();

  void dispose() => plan.dispose();
}

/// Proposal rows. Opening or creating one uses the right-hand slide.
class AsanaProposalPanel extends StatefulWidget {
  const AsanaProposalPanel({
    super.key,
    required this.palette,
    this.refreshToken = 0,
    this.onOpen,
    this.onCreate,
  });

  final AsanaLandingPalette palette;
  final int refreshToken;
  final void Function(String proposalId)? onOpen;
  final VoidCallback? onCreate;

  @override
  State<AsanaProposalPanel> createState() => _AsanaProposalPanelState();
}

class _AsanaProposalPanelState extends State<AsanaProposalPanel> {
  static const _allKey = '__all__';

  List<ProposalRecord> _proposals = const [];
  bool _loading = true;
  String? _error;
  String? _loadedScope;
  Set<String> _raisedByRecords = {};
  Set<String> _raisedOnRecords = {};
  Set<String> _raisedByTeams = {};
  Set<String> _raisedByNames = {};
  Set<String> _raisedOnTeams = {};
  Set<String> _raisedOnNames = {};
  String _sort = 'updated';
  final Set<String> _expandedIds = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(AsanaProposalPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.refreshToken != widget.refreshToken) _load();
  }

  String _scopeOf(AppState state) {
    if (state.showAllDataAsAdmin) return 'all';
    final keys = state.taskVisibilityLookupKeys.toList()..sort();
    return keys.join('\n');
  }

  TaskFetchVisibility? _visibilityOf(AppState state) {
    if (state.showAllDataAsAdmin) return null;
    return state.buildTaskFetchVisibility() ?? const TaskFetchVisibility();
  }

  Future<void> _load() async {
    final state = context.read<AppState>();
    final scope = _scopeOf(state);
    _loadedScope = scope;
    try {
      final proposals = await DatabaseService.fetchProposals(
        visibility: _visibilityOf(state),
      );
      if (!mounted) return;
      setState(() {
        _proposals = proposals;
        _loading = false;
        _error = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  bool _selected(Set<String> selected, String value) {
    final keys = selected.where((key) => key != _allKey).toSet();
    if (keys.isEmpty) return true;
    return keys.contains(value.trim());
  }

  List<String> _choices(String Function(ProposalRecord proposal) read) {
    final values = <String>{
      for (final proposal in _proposals)
        if (read(proposal).trim().isNotEmpty) read(proposal).trim(),
    }.toList()
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    return values;
  }

  bool get _filtersClear =>
      _raisedByRecords.isEmpty &&
      _raisedOnRecords.isEmpty &&
      _raisedByTeams.isEmpty &&
      _raisedByNames.isEmpty &&
      _raisedOnTeams.isEmpty &&
      _raisedOnNames.isEmpty;

  List<ProposalRecord> get _visible {
    final by = _raisedByRecords.where((key) => key != _allKey).toSet();
    final on = _raisedOnRecords.where((key) => key != _allKey).toSet();
    final rows = [
      for (final proposal in _proposals)
        if ((by.isEmpty || by.contains(proposal.raisedByRecord)) &&
            (on.isEmpty || on.contains(proposal.raisedOnRecord)) &&
            _selected(_raisedByTeams, proposal.raisedByTeam) &&
            _selected(_raisedByNames, proposal.raisedByRepName) &&
            _selected(_raisedOnTeams, proposal.raisedOnTeam) &&
            _selected(_raisedOnNames, proposal.raisedOnRepName))
          proposal,
    ];
    rows.sort((a, b) {
      switch (_sort) {
        case 'title':
          return a.title.toLowerCase().compareTo(b.title.toLowerCase());
        case 'agreed':
          final ad = a.agreedDate;
          final bd = b.agreedDate;
          if (ad == null && bd == null) return 0;
          if (ad == null) return 1;
          if (bd == null) return -1;
          return ad.compareTo(bd);
        default:
          final au = a.updatedAt ?? a.createdAt;
          final bu = b.updatedAt ?? b.createdAt;
          if (au == null && bu == null) return 0;
          if (au == null) return 1;
          if (bu == null) return -1;
          return bu.compareTo(au);
      }
    });
    return rows;
  }

  bool _canExpandMeetings(ProposalRecord proposal) {
    for (final meeting in proposal.meetings) {
      if (meeting.summary.trim().isNotEmpty) return true;
      if (meeting.actions.any((action) => action.trim().isNotEmpty)) {
        return true;
      }
    }
    return false;
  }

  Widget? _meetingChevron(ProposalRecord proposal) {
    if (!_canExpandMeetings(proposal)) return null;
    final expanded = _expandedIds.contains(proposal.id);
    return _ProposalExpandChevron(
      expanded: expanded,
      onPressed: () {
        setState(() {
          if (!_expandedIds.add(proposal.id)) {
            _expandedIds.remove(proposal.id);
          }
        });
      },
    );
  }

  String _recordLabel(Set<String> selected) {
    final keys = selected.where((key) => key != _allKey).toList();
    if (keys.isEmpty) return 'All';
    return keys.join(', ');
  }

  String get _sortLabel {
    switch (_sort) {
      case 'title':
        return 'Title';
      case 'agreed':
        return 'Agreed delivery date';
      default:
        return 'Recently updated';
    }
  }

  Future<void> _showRecordMenu(
    BuildContext buttonContext, {
    required List<String> choices,
    required Set<String> current,
    required void Function(Set<String> next) apply,
  }) async {
    final selection = await showAsanaCheckboxFilterPanel(
      anchorContext: buttonContext,
      options: [
        const AsanaFilterCheckboxOption(
          key: _allKey,
          label: 'All',
          isAll: true,
        ),
        for (final choice in choices)
          AsanaFilterCheckboxOption(key: choice, label: choice),
      ],
      initialSelection: current,
    );
    if (selection == null || !mounted) return;
    setState(() => apply(selection.contains(_allKey) ? {} : selection));
  }

  Future<void> _showSortMenu(BuildContext buttonContext) async {
    final selection = await showAsanaCheckboxFilterPanel(
      anchorContext: buttonContext,
      singleSelect: true,
      options: const [
        AsanaFilterCheckboxOption(key: 'updated', label: 'Recently updated'),
        AsanaFilterCheckboxOption(key: 'title', label: 'Title'),
        AsanaFilterCheckboxOption(key: 'agreed', label: 'Agreed delivery date'),
      ],
      initialSelection: {_sort},
    );
    if (selection == null || selection.isEmpty || !mounted) return;
    setState(() => _sort = selection.first);
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final scope = _scopeOf(state);
    if (scope != _loadedScope) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (_scopeOf(context.read<AppState>()) != _loadedScope) _load();
      });
    }
    final theme = Theme.of(context);
    final compactTitle = MediaQuery.sizeOf(context).width < 600;
    if (_loading && _proposals.isEmpty && _error == null) {
      return ColoredBox(color: widget.palette.panelBackground);
    }
    final rows = _visible;
    return ColoredBox(
      color: widget.palette.panelBackground,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                'Proposal',
                style: theme.textTheme.titleMedium?.copyWith(
                  fontSize: compactTitle ? 14 : 18,
                  fontWeight: FontWeight.w600,
                  color: kAsanaTextPrimary,
                  height: 1.25,
                ),
                maxLines: compactTitle ? 1 : null,
                overflow: compactTitle
                    ? TextOverflow.ellipsis
                    : TextOverflow.visible,
              ),
            ),
          ),
          AsanaPanelFilterToolbar(
            palette: widget.palette,
            createLabel: 'Create Proposal',
            onCreate: widget.onCreate,
            onClearAll: () {
              setState(() {
                _raisedByRecords = {};
                _raisedOnRecords = {};
                _raisedByTeams = {};
                _raisedByNames = {};
                _raisedOnTeams = {};
                _raisedOnNames = {};
                _sort = 'updated';
              });
            },
            filterChildren: [
              AsanaFilterDropdown(
                title: 'Raised-by team',
                value: _recordLabel(_raisedByTeams),
                buttonWidth: 148,
                onPressed: (anchor) => _showRecordMenu(
                  anchor,
                  choices: _choices((proposal) => proposal.raisedByTeam),
                  current: _raisedByTeams,
                  apply: (next) => _raisedByTeams = next,
                ),
              ),
              AsanaFilterDropdown(
                title: 'Raised-by name',
                value: _recordLabel(_raisedByNames),
                buttonWidth: 148,
                onPressed: (anchor) => _showRecordMenu(
                  anchor,
                  choices: _choices((proposal) => proposal.raisedByRepName),
                  current: _raisedByNames,
                  apply: (next) => _raisedByNames = next,
                ),
              ),
              AsanaFilterDropdown(
                title: 'Raised-on team',
                value: _recordLabel(_raisedOnTeams),
                buttonWidth: 148,
                onPressed: (anchor) => _showRecordMenu(
                  anchor,
                  choices: _choices((proposal) => proposal.raisedOnTeam),
                  current: _raisedOnTeams,
                  apply: (next) => _raisedOnTeams = next,
                ),
              ),
              AsanaFilterDropdown(
                title: 'Raised-on name',
                value: _recordLabel(_raisedOnNames),
                buttonWidth: 148,
                onPressed: (anchor) => _showRecordMenu(
                  anchor,
                  choices: _choices((proposal) => proposal.raisedOnRepName),
                  current: _raisedOnNames,
                  apply: (next) => _raisedOnNames = next,
                ),
              ),
              AsanaFilterDropdown(
                title: 'Raised-by stage',
                value: _recordLabel(_raisedByRecords),
                buttonWidth: 148,
                onPressed: (anchor) => _showRecordMenu(
                  anchor,
                  choices: ProposalRecord.raisedByRecords,
                  current: _raisedByRecords,
                  apply: (next) => _raisedByRecords = next,
                ),
              ),
              AsanaFilterDropdown(
                title: 'Raised-on stage',
                value: _recordLabel(_raisedOnRecords),
                buttonWidth: 156,
                onPressed: (anchor) => _showRecordMenu(
                  anchor,
                  choices: ProposalRecord.raisedOnRecords,
                  current: _raisedOnRecords,
                  apply: (next) => _raisedOnRecords = next,
                ),
              ),
              AsanaFilterDropdown(
                title: 'Sort',
                value: _sortLabel,
                buttonWidth: 148,
                onPressed: _showSortMenu,
              ),
            ],
          ),
          Expanded(
            child: AsanaPanelListSurface(
              palette: widget.palette,
              child: _error != null
                  ? Center(
                      child: Text(
                        'Could not load proposals.\n$_error',
                        style: theme.textTheme.bodyLarge?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    )
                  : rows.isEmpty
                  ? Center(
                      child: Text(
                        _filtersClear
                            ? 'No proposals.'
                            : 'No proposals match your filters.',
                        style: theme.textTheme.bodyLarge?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    )
                  : LayoutBuilder(
                      builder: (context, constraints) {
                        final mobile = constraints.maxWidth < 600;
                        if (mobile) {
                          return ListView.builder(
                            itemCount: rows.length,
                            itemBuilder: (context, index) {
                              return Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (index > 0)
                                    Divider(
                                      height: 1,
                                      color: Colors.grey.shade300,
                                    ),
                                  _ProposalMobileRow(
                                    proposal: rows[index],
                                    rowColor: widget.palette.tableColors.taskRow,
                                    onTap: () =>
                                        widget.onOpen?.call(rows[index].id),
                                    expandControl: _meetingChevron(rows[index]),
                                  ),
                                  if (_expandedIds.contains(rows[index].id))
                                    _ProposalMeetingExpansion(
                                      meetings: rows[index].meetings,
                                      color: widget
                                          .palette
                                          .tableColors
                                          .subtaskSection,
                                      indent: 56,
                                    ),
                                ],
                              );
                            },
                          );
                        }
                        final tableWidth =
                            constraints.maxWidth <
                                _ProposalTableLayout.minTableWidth
                            ? _ProposalTableLayout.minTableWidth
                            : constraints.maxWidth;
                        final table = Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            _ProposalHeaderRow(
                              tableWidth: tableWidth,
                              fillColor:
                                  widget.palette.hierarchyHeaderColors.task,
                            ),
                            Divider(height: 1, color: Colors.grey.shade300),
                            Expanded(
                              child: ListView.builder(
                                itemCount: rows.length,
                                itemBuilder: (context, index) {
                                  return Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      if (index > 0)
                                        Divider(
                                          height: 1,
                                          color: Colors.grey.shade300,
                                        ),
                                      _ProposalTableRow(
                                        tableWidth: tableWidth,
                                        proposal: rows[index],
                                        rowColor:
                                            widget.palette.tableColors.taskRow,
                                        onTap: () => widget.onOpen?.call(
                                          rows[index].id,
                                        ),
                                        expandControl: _meetingChevron(
                                          rows[index],
                                        ),
                                      ),
                                      if (_expandedIds.contains(rows[index].id))
                                        _ProposalMeetingExpansion(
                                          meetings: rows[index].meetings,
                                          color: widget
                                              .palette
                                              .tableColors
                                              .subtaskSection,
                                          indent:
                                              _ProposalTableLayout.hPad +
                                              _ProposalTableLayout.typeCol +
                                              _ProposalTableLayout.typeColGap +
                                              _ProposalTableLayout.nameGutter,
                                        ),
                                    ],
                                  );
                                },
                              ),
                            ),
                          ],
                        );
                        if (constraints.maxWidth <
                            _ProposalTableLayout.minTableWidth) {
                          return ScrollConfiguration(
                            behavior: ScrollConfiguration.of(context).copyWith(
                              dragDevices: {
                                PointerDeviceKind.touch,
                                PointerDeviceKind.mouse,
                                PointerDeviceKind.trackpad,
                              },
                            ),
                            child: _HorizontalProposalTableScrollView(
                              tableWidth: tableWidth,
                              height: constraints.maxHeight,
                              child: table,
                            ),
                          );
                        }
                        return table;
                      },
                    ),
            ),
          ),
        ],
      ),
    );
  }
}

class _HorizontalProposalTableScrollView extends StatefulWidget {
  const _HorizontalProposalTableScrollView({
    required this.tableWidth,
    required this.height,
    required this.child,
  });

  final double tableWidth;
  final double height;
  final Widget child;

  @override
  State<_HorizontalProposalTableScrollView> createState() =>
      _HorizontalProposalTableScrollViewState();
}

class _HorizontalProposalTableScrollViewState
    extends State<_HorizontalProposalTableScrollView> {
  late final ScrollController _controller;

  @override
  void initState() {
    super.initState();
    _controller = ScrollController();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scrollbar(
      controller: _controller,
      thumbVisibility: true,
      notificationPredicate: (notification) =>
          notification.metrics.axis == Axis.horizontal,
      child: SingleChildScrollView(
        controller: _controller,
        scrollDirection: Axis.horizontal,
        child: SizedBox(
          width: widget.tableWidth,
          height: widget.height,
          child: widget.child,
        ),
      ),
    );
  }
}

/// Column widths for the proposal table. Text columns shrink down to their
/// headers, then the table scrolls. Date and stage columns stay wide enough
/// for their full label.
class _ProposalTableLayout {
  _ProposalTableLayout(this.tableWidth);

  final double tableWidth;

  static const double typeCol = 48;
  static const double typeColGap = 10;
  static const double nameGutter = 36;
  static const double hPad = 12;
  static const int textColumnGapCount = 9;
  static const double agreedColWidth = 124;
  static const double stageColWidth = 120;
  static const double tasksCompletedColWidth = 108;
  static const double taskCountColWidth = 80;
  static const double actionsAgreedColWidth = 104;
  static const double actionCountColWidth = 92;

  static const double _minName = 240;
  static const double _minRep = 78;
  static const double _prefName = 520;
  static const double _prefRep = 140;

  static const double _minFlex = _minName + _minRep * 2;
  static const double _prefFlex = _prefName + _prefRep * 2;
  static const double _fixed =
      hPad * 2 +
      typeCol +
      typeColGap +
      kAsanaTextColumnGap * textColumnGapCount +
      agreedColWidth +
      stageColWidth * 2 +
      tasksCompletedColWidth +
      taskCountColWidth +
      actionsAgreedColWidth +
      actionCountColWidth;

  static const double minTableWidth = _fixed + _minFlex;

  late final double _flex = (tableWidth - _fixed).clamp(
    _minFlex,
    double.infinity,
  );

  double _col(double minW, double prefW) {
    final extra = _flex - _minFlex;
    final room = _prefFlex - _minFlex;
    if (room <= 0) return minW;
    return minW + extra * ((prefW - minW) / room);
  }

  double get nameCol => _col(_minName, _prefName);
  double get repCol => _col(_minRep, _prefRep);
  double get agreedCol => agreedColWidth;
  double get stageCol => stageColWidth;
  double get tasksCompletedCol => tasksCompletedColWidth;
  double get taskCountCol => taskCountColWidth;
  double get actionsAgreedCol => actionsAgreedColWidth;
  double get actionCountCol => actionCountColWidth;
}

String _proposalListDate(DateTime? date) {
  if (date == null) return '—';
  final today = HkTime.todayDateOnlyHk();
  final day = DateTime(date.year, date.month, date.day);
  if (day.year == today.year &&
      day.month == today.month &&
      day.day == today.day) {
    return 'Today';
  }
  return HkTime.formatInstantAsHk(date, 'MMM d');
}

String? _proposalAgreedDueLabel(DateTime? date) {
  return asanaTaskViewDueLabel(
    due: date,
    status: 'Incomplete',
    submission: null,
  );
}

class _ProposalAgreedDateCell extends StatelessWidget {
  const _ProposalAgreedDateCell({
    required this.date,
    required this.style,
  });

  final DateTime? date;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    final badge = _proposalAgreedDueLabel(date);
    if (badge == null) {
      return Text(
        _proposalListDate(date),
        style: style,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      );
    }
    return SizedBox(
      height: 32,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Align(
            alignment: Alignment.bottomLeft,
            child: Text(
              _proposalListDate(date),
              style: style,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          Positioned(
            top: -3,
            right: 0,
            child: AsanaTaskViewDueLabel(label: badge),
          ),
        ],
      ),
    );
  }
}

class _ProposalHeaderRow extends StatelessWidget {
  const _ProposalHeaderRow({
    required this.tableWidth,
    required this.fillColor,
  });

  final double tableWidth;
  final Color fillColor;

  @override
  Widget build(BuildContext context) {
    final cols = _ProposalTableLayout(tableWidth);
    final style = asanaTableHeaderStyle(
      context,
      color: asanaOnHeaderFill(fillColor),
    );
    return asanaTableHeaderShell(
      fillColor: fillColor,
      horizontalPad: _ProposalTableLayout.hPad,
      child: Row(
        children: [
          SizedBox(width: _ProposalTableLayout.typeCol, child: Text('', style: style)),
          const SizedBox(width: _ProposalTableLayout.typeColGap),
          SizedBox(
            width: cols.nameCol,
            child: Row(
              children: [
                const SizedBox(width: _ProposalTableLayout.nameGutter),
                Expanded(child: Text('Proposal Name', style: style)),
              ],
            ),
          ),
          asanaTextColumnGap(),
          asanaTableHeaderLabel(
            width: cols.repCol,
            label: 'Raised-by rep',
            style: style,
            rowHeight: kAsanaTableHeaderLineExtent,
          ),
          asanaTextColumnGap(),
          asanaTableHeaderLabel(
            width: cols.repCol,
            label: 'Raised-on rep',
            style: style,
            rowHeight: kAsanaTableHeaderLineExtent,
          ),
          asanaTextColumnGap(),
          asanaTableHeaderLabel(
            width: cols.agreedCol,
            label: 'Agreed delivery date',
            style: style,
            rowHeight: kAsanaTableHeaderLineExtent,
          ),
          asanaTextColumnGap(),
          asanaTableHeaderLabel(
            width: cols.stageCol,
            label: 'Raised-by Stage',
            style: style,
            rowHeight: kAsanaTableHeaderLineExtent,
          ),
          asanaTextColumnGap(),
          asanaTableHeaderLabel(
            width: cols.stageCol,
            label: 'Raised-on Stage',
            style: style,
            rowHeight: kAsanaTableHeaderLineExtent,
          ),
          asanaTextColumnGap(),
          asanaTableHeaderLabel(
            width: cols.tasksCompletedCol,
            label: 'Tasks completed',
            style: style,
            rowHeight: kAsanaTableHeaderLineExtent,
          ),
          asanaTextColumnGap(),
          asanaTableHeaderLabel(
            width: cols.taskCountCol,
            label: 'Task count',
            style: style,
            rowHeight: kAsanaTableHeaderLineExtent,
          ),
          asanaTextColumnGap(),
          asanaTableHeaderLabel(
            width: cols.actionsAgreedCol,
            label: 'Actions agreed',
            style: style,
            rowHeight: kAsanaTableHeaderLineExtent,
          ),
          asanaTextColumnGap(),
          asanaTableHeaderLabel(
            width: cols.actionCountCol,
            label: 'Action count',
            style: style,
            rowHeight: kAsanaTableHeaderLineExtent,
          ),
        ],
      ),
    );
  }
}

class _ProposalTableRow extends StatelessWidget {
  const _ProposalTableRow({
    required this.tableWidth,
    required this.proposal,
    required this.rowColor,
    required this.onTap,
    this.expandControl,
  });

  final double tableWidth;
  final ProposalRecord proposal;
  final Color rowColor;
  final VoidCallback onTap;
  final Widget? expandControl;

  @override
  Widget build(BuildContext context) {
    final nameStyle = asanaTableRowNameStyle(context);
    final valueStyle = asanaTableRowValueStyle(context);
    final cols = _ProposalTableLayout(tableWidth);
    final title = proposal.title.trim().isEmpty
        ? '(Unnamed proposal)'
        : proposal.title.trim();
    return Material(
      color: rowColor,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            _ProposalTableLayout.hPad,
            10,
            _ProposalTableLayout.hPad,
            10,
          ),
          child: Row(
            children: [
              const SizedBox(
                width: _ProposalTableLayout.typeCol,
                child: Center(child: AsanaRowTypeLetter(letter: 'PR')),
              ),
              const SizedBox(width: _ProposalTableLayout.typeColGap),
              SizedBox(
                width: cols.nameCol,
                child: Row(
                  children: [
                    SizedBox(
                      width: _ProposalTableLayout.nameGutter,
                      height: 24,
                      child: expandControl ?? const SizedBox.shrink(),
                    ),
                    Expanded(
                      child: AsanaNameWithFreshness(
                        name: title,
                        style: nameStyle,
                        createdAt: proposal.createdAt,
                        updatedAt: proposal.updatedAt,
                        centerWithRow: true,
                      ),
                    ),
                  ],
                ),
              ),
              asanaTextColumnGap(),
              _proposalTextCell(
                proposal.raisedByRepName,
                valueStyle,
                cols.repCol,
              ),
              asanaTextColumnGap(),
              _proposalTextCell(
                proposal.raisedOnRepName,
                valueStyle,
                cols.repCol,
              ),
              asanaTextColumnGap(),
              SizedBox(
                width: cols.agreedCol,
                child: _ProposalAgreedDateCell(
                  date: proposal.agreedDate,
                  style: valueStyle,
                ),
              ),
              asanaTextColumnGap(),
              SizedBox(
                width: cols.stageCol,
                child: AsanaTableCellChip(
                  child: AsanaProposalValueChip(label: proposal.raisedByRecord),
                ),
              ),
              asanaTextColumnGap(),
              SizedBox(
                width: cols.stageCol,
                child: AsanaTableCellChip(
                  child: AsanaProposalValueChip(label: proposal.raisedOnRecord),
                ),
              ),
              asanaTextColumnGap(),
              _proposalTextCell(
                '${proposal.workCompleted}',
                valueStyle,
                cols.tasksCompletedCol,
              ),
              asanaTextColumnGap(),
              _proposalTextCell(
                '${proposal.workCount}',
                valueStyle,
                cols.taskCountCol,
              ),
              asanaTextColumnGap(),
              _proposalTextCell(
                '${proposalAgreedActionCount(proposal.meetings)}',
                valueStyle,
                cols.actionsAgreedCol,
              ),
              asanaTextColumnGap(),
              _proposalTextCell(
                '${proposalActionCount(proposal.meetings)}',
                valueStyle,
                cols.actionCountCol,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

Widget _proposalTextCell(String value, TextStyle? style, double width) {
  final text = value.trim().isEmpty ? '—' : value.trim();
  return SizedBox(
    width: width,
    child: Text(
      text,
      style: style,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    ),
  );
}

class _ProposalMobileRow extends StatelessWidget {
  const _ProposalMobileRow({
    required this.proposal,
    required this.rowColor,
    required this.onTap,
    this.expandControl,
  });

  final ProposalRecord proposal;
  final Color rowColor;
  final VoidCallback onTap;
  final Widget? expandControl;

  @override
  Widget build(BuildContext context) {
    final nameStyle = asanaTableRowNameStyle(context);
    final valueStyle = asanaTableRowValueStyle(context);
    final title = proposal.title.trim().isEmpty
        ? '(Unnamed proposal)'
        : proposal.title.trim();
    final by = proposal.raisedByRepName.trim().isEmpty
        ? '—'
        : proposal.raisedByRepName.trim();
    final on = proposal.raisedOnRepName.trim().isEmpty
        ? '—'
        : proposal.raisedOnRepName.trim();
    return Material(
      color: rowColor,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 32,
                child: Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: expandControl == null
                      ? const AsanaRowTypeLetter(letter: 'PR')
                      : Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const AsanaRowTypeLetter(letter: 'PR'),
                            expandControl!,
                          ],
                        ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    AsanaNameWithFreshness(
                      name: title,
                      style: nameStyle,
                      createdAt: proposal.createdAt,
                      updatedAt: proposal.updatedAt,
                      maxLines: 2,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'By $by · On $on',
                      style: valueStyle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 2),
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            'Agreed delivery date: ${_proposalListDate(proposal.agreedDate)}',
                            style: valueStyle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        if (_proposalAgreedDueLabel(proposal.agreedDate)
                            case final badge?) ...[
                          const SizedBox(width: 6),
                          AsanaTaskViewDueLabel(label: badge),
                        ],
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Tasks completed ${proposal.workCompleted} · Task count ${proposal.workCount}',
                      style: valueStyle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Actions agreed ${proposalAgreedActionCount(proposal.meetings)} · Action count ${proposalActionCount(proposal.meetings)}',
                      style: valueStyle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 4),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        AsanaProposalValueChip(label: proposal.raisedByRecord),
                        AsanaProposalValueChip(label: proposal.raisedOnRecord),
                      ],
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

class _ProposalExpandChevron extends StatelessWidget {
  const _ProposalExpandChevron({
    required this.expanded,
    required this.onPressed,
  });

  final bool expanded;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        onTap: onPressed,
        child: Center(
          child: Icon(
            expanded ? Icons.keyboard_arrow_up : Icons.keyboard_arrow_down,
            size: 20,
            color: kAsanaTextSecondary,
          ),
        ),
      ),
    );
  }
}

class _ProposalMeetingExpansion extends StatelessWidget {
  const _ProposalMeetingExpansion({
    required this.meetings,
    required this.color,
    required this.indent,
  });

  final List<ProposalMeeting> meetings;
  final Color color;
  final double indent;

  @override
  Widget build(BuildContext context) {
    final titleStyle = asanaTableRowNameStyle(context);
    final valueStyle = asanaTableRowValueStyle(context);
    final blocks = <Widget>[];
    for (var i = 0; i < meetings.length; i++) {
      final meeting = meetings[i];
      final summary = meeting.summary.trim();
      final actions = [
        for (final action in meeting.actions)
          if (action.trim().isNotEmpty) action.trim(),
      ];
      if (summary.isEmpty && actions.isEmpty) continue;
      if (blocks.isNotEmpty) blocks.add(const SizedBox(height: 10));
      blocks.add(Text('Meeting ${i + 1}', style: titleStyle));
      if (summary.isNotEmpty) {
        blocks.add(const SizedBox(height: 2));
        blocks.add(Text('Summary', style: valueStyle));
        blocks.add(Text(summary, style: valueStyle));
      }
      if (actions.isNotEmpty) {
        blocks.add(const SizedBox(height: 2));
        blocks.add(Text('Action', style: valueStyle));
        for (final action in actions) {
          blocks.add(Text('• $action', style: valueStyle));
        }
      }
    }
    if (blocks.isEmpty) return const SizedBox.shrink();
    return ColoredBox(
      color: color,
      child: Padding(
        padding: EdgeInsets.fromLTRB(indent, 8, 16, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: blocks,
        ),
      ),
    );
  }
}

/// The right-hand proposal slide.
class AsanaProposalDetailPanel extends StatefulWidget {
  const AsanaProposalDetailPanel({
    super.key,
    required this.palette,
    this.createMode = false,
    this.proposalId,
    this.onCreated,
    this.onChanged,
    this.onDeleted,
  });

  final AsanaLandingPalette palette;
  final bool createMode;
  final String? proposalId;
  final void Function(String proposalId)? onCreated;
  final VoidCallback? onChanged;
  final VoidCallback? onDeleted;

  @override
  State<AsanaProposalDetailPanel> createState() =>
      _AsanaProposalDetailPanelState();
}

class _AsanaProposalDetailPanelState extends State<AsanaProposalDetailPanel> {
  final _title = TextEditingController();
  final _request = TextEditingController();
  final _comment = TextEditingController();
  final _commentFocus = FocusNode();
  AsanaTaskAiController? _proposalAi;
  final _raisedByLink = LayerLink();
  final _raisedOnLink = LayerLink();
  final _staffSnapshot = ValueNotifier(
    const AsanaAssigneePickerSnapshot(loading: true),
  );

  List<StaffForAssignment> _staff = const [];
  bool _loading = true;
  bool _saving = false;
  String? _error;
  String? _me;
  String? _creatorId;
  String? _raisedOnRepresentative;

  DateTime? _dateWanted;
  DateTime? _dateDeveloped;
  String _raisedByRecord = 'Requested';
  String _raisedOnRecord = 'Received';
  final List<String> _raisedBy = [];
  final List<String> _raisedOn = [];
  List<ProposalComment> _comments = const [];
  final List<_MeetingDraft> _meetings = [];
  final List<_SolutionDraft> _solutions = [];
  final List<_ProposalAttachment> _attachments = [];
  final _attachmentAddAnchorLink = LayerLink();
  final _detailPopupWidthAlignKey = GlobalKey();
  int _anchoredPickerReopenBlockedUntilMs = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _title.dispose();
    _request.dispose();
    _comment.dispose();
    _commentFocus.dispose();
    _proposalAi?.dispose();
    _staffSnapshot.dispose();
    _clearDrafts();
    super.dispose();
  }

  void _clearDrafts() {
    for (final meeting in _meetings) {
      meeting.dispose();
    }
    for (final solution in _solutions) {
      solution.dispose();
    }
    _meetings.clear();
    _solutions.clear();
    for (final attachment in _attachments) {
      attachment.dispose();
    }
    _attachments.clear();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final state = context.read<AppState>();
      final me = state.effectiveStaffUuid?.trim();
      _me = (me != null && me.isNotEmpty)
          ? me
          : await DatabaseService.staffRowIdForAssigneeKey(
              state.userStaffAppId ?? '',
            );
      final picker = await DatabaseService.fetchStaffAssigneePickerData();
      if (!mounted) return;
      _staff = picker.staff;
      _staffSnapshot.value = AsanaAssigneePickerSnapshot(
        staff: picker.staff,
        teams: picker.teams,
        offices: picker.offices,
      );
      if (widget.createMode) {
        _startCreate();
        if (!mounted) return;
        setState(() => _loading = false);
        return;
      }
      final id = widget.proposalId;
      if (id != null && id.isNotEmpty) {
        await _open(id);
        if (!mounted) return;
        setState(() => _loading = false);
        return;
      }
      if (!mounted) return;
      setState(() => _loading = false);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  String _name(String? staffId) {
    final id = staffId?.trim() ?? '';
    if (id.isEmpty) return '';
    for (final person in _staff) {
      if (person.staffUuid == id) return person.name;
    }
    return id;
  }

  String? _uuidForAssignee(String assigneeId) {
    for (final person in _staff) {
      if (person.assigneeId == assigneeId) return person.staffUuid;
    }
    return null;
  }

  String? _assigneeForUuid(String staffId) {
    for (final person in _staff) {
      if (person.staffUuid == staffId) return person.assigneeId;
    }
    return null;
  }

  bool get _readOnly => context.read<AppState>().adminViewMode;

  bool _samePerson(String? left, String? right) {
    final a = left?.trim().toLowerCase() ?? '';
    final b = right?.trim().toLowerCase() ?? '';
    if (a.isEmpty || b.isEmpty) return false;
    if (a == b) return true;
    String? uuidOf(String key) {
      for (final person in _staff) {
        final uuid = person.staffUuid?.trim().toLowerCase() ?? '';
        final app = person.assigneeId.trim().toLowerCase();
        if (uuid == key || app == key) {
          return uuid.isEmpty ? null : uuid;
        }
      }
      return null;
    }

    final leftUuid = uuidOf(a);
    final rightUuid = uuidOf(b);
    return leftUuid != null && leftUuid == rightUuid;
  }

  bool _listHasMe(List<String> ids) => ids.any((id) => _samePerson(id, _me));

  bool get _isCreator =>
      !widget.createMode && _samePerson(_me, _creatorId);

  bool get _isRaisedOnRep =>
      !widget.createMode && _samePerson(_me, _raisedOnRepresentative);

  bool get _listed => _listHasMe(_raisedBy) || _listHasMe(_raisedOn);

  bool get _canManageMeetings =>
      !_readOnly && !_saving && (_isCreator || _isRaisedOnRep);

  DateTime? get _agreedDate => proposalAgreedDate(
    dateWanted: _dateWanted,
    dateDeveloped: _dateDeveloped,
  );

  Future<void> _open(String id) async {
    if (!_loading && mounted) setState(() => _saving = true);
    try {
      final state = context.read<AppState>();
      final detail = await DatabaseService.fetchProposalDetail(
        id,
        visibility: state.showAllDataAsAdmin
            ? null
            : (state.buildTaskFetchVisibility() ?? const TaskFetchVisibility()),
      );
      if (!mounted) return;
      if (detail == null) {
        setState(() {
          _saving = false;
          _loading = false;
          _error = 'This proposal is not in your view.';
        });
        return;
      }
      _applyDetail(detail);
      await _loadAttachments(id);
      if (mounted) {
        setState(() => _saving = false);
        _loadWorkCatalog();
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      await _tell('Could not open proposal', e.toString());
    }
  }

  void _applyDetail(ProposalDetail detail) {
    _clearDrafts();
    final proposal = detail.proposal;
    _title.text = proposal.title;
    _request.text = proposal.request;
    _creatorId = proposal.createdBy;
    _raisedOnRepresentative = proposal.raisedOnRepresentative;
    _dateWanted = proposal.dateWanted;
    _dateDeveloped = proposal.dateDeveloped;
    _raisedByRecord = _raisedByStage(proposal.raisedByRecord);
    _raisedOnRecord = _raisedOnStage(proposal.raisedOnRecord);
    _raisedBy
      ..clear()
      ..addAll(
        detail.members
            .where((member) => member.side == 'raised_by')
            .map((member) => member.staffId),
      );
    _raisedOn
      ..clear()
      ..addAll(
        detail.members
            .where((member) => member.side == 'raised_on')
            .map((member) => member.staffId),
      );
    _comments = detail.comments;
    for (final meeting in detail.meetings) {
      _meetings.add(
        _MeetingDraft(
          id: meeting.id,
          date: meeting.meetingDate,
          discussed: TextEditingController(text: meeting.summary),
          actions: [
            for (final action in meeting.actions)
              TextEditingController(text: action),
          ],
          byAgreement: meeting.raisedByAgreement,
          onAgreement: meeting.raisedOnAgreement,
          createdBy: meeting.createdBy,
        ),
      );
    }
    for (final solution in detail.solutions) {
      _solutions.add(
        _SolutionDraft(
          id: solution.id,
          plan: TextEditingController(text: solution.plan),
          record: _solutionRecord(solution.record),
          date: solution.date,
          links: List.of(solution.links),
        ),
      );
    }
  }

  void _startCreate() {
    _clearDrafts();
    _title.clear();
    _request.clear();
    _comment.clear();
    _creatorId = _me;
    _raisedOnRepresentative = null;
    _dateWanted = null;
    _dateDeveloped = null;
    _raisedByRecord = 'Requested';
    _raisedOnRecord = 'Received';
    _raisedBy
      ..clear()
      ..addAll([if (_me != null && _me!.isNotEmpty) _me!]);
    _raisedOn.clear();
    _comments = const [];
    _solutions.add(
      _SolutionDraft(
        id: 'local-${const Uuid().v4()}',
        plan: TextEditingController(),
        record: 'Drafted',
        date: null,
        links: [],
      ),
    );
    setState(() {});
  }

  Future<void> _tell(String title, String content) {
    return showAsanaInfoDialog(
      context: context,
      title: title,
      content: content,
      palette: widget.palette,
    );
  }

  Future<void> _pickPeople({
    required bool raisedBy,
    required BuildContext anchorContext,
  }) async {
    final selected = <String>{
      for (final id in (raisedBy ? _raisedBy : _raisedOn))
        if (_assigneeForUuid(id) != null) _assigneeForUuid(id)!,
    };
    await showAsanaAssigneePicker(
      anchorLink: raisedBy ? _raisedByLink : _raisedOnLink,
      anchorContext: anchorContext,
      snapshot: _staffSnapshot,
      selectedIds: selected,
      directListOnly: true,
      onSelectionChanged: (ids) {
        final uuids = <String>[
          for (final id in ids)
            if (_uuidForAssignee(id) != null) _uuidForAssignee(id)!,
        ];
        setState(() {
          if (raisedBy) {
            _applyRaisedByIds(uuids);
          } else {
            final next = uuids
                .where((id) => id != _me && !_raisedBy.contains(id))
                .toList();
            if (next.isEmpty) return;
            _raisedOn
              ..clear()
              ..addAll(next);
            if (_raisedOnRepresentative != null &&
                !_raisedOn.contains(_raisedOnRepresentative)) {
              _raisedOnRepresentative = null;
            }
          }
        });
      },
    );
  }

  Future<void> _save() async {
    if (_readOnly || _saving) return;
    final me = _me;
    if (me == null || me.isEmpty) {
      await _tell('Not signed in', 'Your staff record is not available.');
      return;
    }
    if (_raisedOn.isEmpty) {
      await _tell(
        'Raised on',
        'Raised on must include at least one person.',
      );
      return;
    }
    setState(() => _saving = true);
    try {
      if (widget.createMode) {
        final created = await DatabaseService.createProposal(
          title: _title.text,
          request: _request.text,
          creatorStaffId: me,
          raisedByStaffIds: _raisedBy,
          raisedOnStaffIds: _raisedOn,
          dateWanted: _dateWanted,
          raisedByRecord: _raisedByRecord,
        );
        if (created.error != null) {
          await _tell('Could not create proposal', created.error!);
          return;
        }
        final id = created.id;
        if (id != null) {
          final attachError = await _persistAttachments(id);
          if (attachError != null) {
            await _tell('Proposal saved, files and links failed', attachError);
          }
          widget.onCreated?.call(id);
        }
      _proposalAi?.clearAllSuggestions();
      widget.onChanged?.call();
      return;
    }
    final id = widget.proposalId;
      if (id == null) return;
      final error = await DatabaseService.saveProposalDetail(
        proposal: ProposalRecord(
          id: id,
          title: _title.text,
          request: _request.text,
          createdBy: _creatorId,
          raisedOnRepresentative: _raisedOnRepresentative,
          dateWanted: _dateWanted,
          dateDeveloped: _dateDeveloped,
          raisedByRecord: _raisedByRecord,
          raisedOnRecord: _raisedOnRecord,
        ),
        raisedByStaffIds: _raisedBy,
        raisedOnStaffIds: _raisedOn,
        meetings: [
          for (final meeting in _meetings)
            ProposalMeeting(
              id: meeting.id,
              meetingDate: meeting.date,
              summary: meeting.discussed.text,
              actions: [for (final action in meeting.actions) action.text],
              raisedByAgreement: meeting.byAgreement,
              raisedOnAgreement: meeting.onAgreement,
              createdBy: meeting.createdBy ?? me,
            ),
        ],
        solutions: [
          for (final solution in _solutions)
            ProposalSolution(
              id: solution.id,
              plan: solution.plan.text,
              record: solution.record,
              date: solution.date,
              links: solution.links,
            ),
        ],
      );
      if (error != null) {
        await _tell('Could not save proposal', error);
        return;
      }
      final attachError = await _persistAttachments(id);
      if (attachError != null) {
        await _tell('Proposal saved, files and links failed', attachError);
      }
      _proposalAi?.clearAllSuggestions();
    widget.onChanged?.call();
    await _open(id);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _delete() async {
    if (_readOnly || _saving || widget.createMode || !_isCreator) return;
    final id = widget.proposalId?.trim() ?? '';
    if (id.isEmpty) return;
    final name = _title.text.trim();
    final label = name.isEmpty ? 'this proposal' : '"$name"';
    final ok = await showAsanaConfirmDialog(
      context: context,
      title: 'Delete proposal?',
      content:
          'This deletes $label, including its meetings, solutions, comments, files, and links. This cannot be undone.',
      confirmText: 'Delete',
      isDestructive: true,
      palette: widget.palette,
    );
    if (ok != true || !mounted) return;
    setState(() => _saving = true);
    AsanaBlockingLoadingOverlay.show(context);
    try {
      final error = await DatabaseService.deleteProposal(proposalId: id);
      if (!mounted) return;
      if (error != null) {
        await _tell('Could not delete proposal', error);
        return;
      }
      for (final draft in _attachments) {
        if (draft.isPendingFile || _draftShowsAsWebsiteLink(draft)) continue;
        final url = draft.urlController.text.trim();
        if (url.isEmpty) continue;
        await AttachmentUploadService.deleteUploadedObjectByUrl(url);
      }
      widget.onDeleted?.call();
    } finally {
      AsanaBlockingLoadingOverlay.hide();
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _claim() async {
    final id = widget.proposalId;
    final me = _me;
    if (id == null || me == null || !_raisedOn.contains(me)) return;
    setState(() => _saving = true);
    final error = await DatabaseService.claimProposalRaisedOnRepresentative(
      proposalId: id,
      staffId: me,
    );
    if (!mounted) return;
    setState(() {
      _saving = false;
      if (error == null) _raisedOnRepresentative = me;
    });
    if (error != null) {
      await _tell('Could not become representative', error);
      return;
    }
    _loadWorkCatalog();
  }

  Future<void> _loadWorkCatalog() async {
    if (widget.createMode || !_isRaisedOnRep) return;
    final rep = _raisedOnRepresentative?.trim() ?? '';
    if (rep.isEmpty || rep == _workLoadedFor) return;
    _workLoadedFor = rep;
    try {
      final projects = await DatabaseService.fetchProposalWorkTree(rep);
      if (!mounted || (_raisedOnRepresentative?.trim() ?? '') != rep) return;
      setState(() => _workProjects = projects);
    } catch (e, st) {
      debugPrint('_loadWorkCatalog: $e\n$st');
      _workLoadedFor = null;
    }
  }

  Future<void> _addComment() async {
    final id = widget.proposalId;
    final me = _me;
    if (id == null || me == null) return;
    if (_comment.text.trim().isEmpty) {
      _commentFocus.requestFocus();
      return;
    }
    final error = await DatabaseService.addProposalComment(
      proposalId: id,
      body: _comment.text,
      staffId: me,
    );
    if (!mounted) return;
    if (error != null) {
      await _tell('Could not add comment', error);
      return;
    }
    _comment.clear();
    await _open(id);
  }

  Future<DateTime?> _pickDate(BuildContext anchor, DateTime? current) {
    return showAsanaAnchoredSingleDatePicker(
      anchorContext: anchor,
      initialDate: current ?? HkTime.todayDateOnlyHk(),
    );
  }

  String _dateLabel(DateTime? date) {
    if (date == null) return '';
    return HkTime.formatInstantAsHk(date, 'MMM d, yyyy');
  }

  List<({String id, String name})> _peopleRows(List<String> ids) {
    final rows = [
      for (final id in ids) (id: id, name: _name(id).isEmpty ? id : _name(id)),
    ];
    rows.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return rows;
  }

  void _applyRaisedByIds(Iterable<String> ids) {
    final creator = widget.createMode ? _me : _creatorId;
    _raisedBy
      ..clear()
      ..addAll(ids.where((id) => id.trim().isNotEmpty));
    if (creator != null &&
        creator.isNotEmpty &&
        !_raisedBy.any((id) => _samePerson(id, creator))) {
      _raisedBy.add(creator);
    }
    final nextOn = _raisedOn
        .where((id) => !_raisedBy.any((by) => _samePerson(by, id)))
        .toList();
    if (_raisedOn.isNotEmpty && nextOn.isEmpty) {
      _raisedBy.removeWhere(
        (id) =>
            _raisedOn.any((on) => _samePerson(on, id)) &&
            !_samePerson(id, creator),
      );
      return;
    }
    _raisedOn
      ..clear()
      ..addAll(nextOn);
    if (_raisedOnRepresentative != null &&
        !_raisedOn.any((id) => _samePerson(id, _raisedOnRepresentative))) {
      _raisedOnRepresentative = null;
    }
  }

  void _removePerson({required bool raisedBy, required String id}) {
    setState(() {
      if (raisedBy) {
        if (_samePerson(id, widget.createMode ? _me : _creatorId)) return;
        _raisedBy.remove(id);
        return;
      }
      if (_raisedOn.length <= 1) return;
      _raisedOn.remove(id);
      if (_samePerson(id, _raisedOnRepresentative)) {
        _raisedOnRepresentative = null;
      }
    });
  }

  Future<void> _pickChoice({
    required BuildContext anchor,
    required String value,
    required List<String> choices,
    required ValueChanged<String> onChanged,
    Map<String, String> labels = const {},
  }) async {
    final selection = await showAsanaCheckboxFilterPanel(
      anchorContext: anchor,
      singleSelect: true,
      options: [
        for (final choice in choices)
          AsanaFilterCheckboxOption(
            key: choice.isEmpty ? '__empty__' : choice,
            label: labels[choice] ?? (choice.isEmpty ? 'Not answered' : choice),
          ),
      ],
      initialSelection: {value.isEmpty ? '__empty__' : value},
    );
    if (selection == null || selection.isEmpty || !mounted) return;
    final picked = selection.first == '__empty__' ? '' : selection.first;
    onChanged(picked);
  }

  Widget _dateValue({
    required DateTime? date,
    required bool enabled,
    required Future<void> Function(BuildContext anchor) onPick,
    VoidCallback? onClear,
  }) {
    return AsanaHoverTapValue(
      value: _dateLabel(date),
      canEdit: enabled && !_saving,
      emptyPlaceholder: 'No date',
      onClear: onClear,
      onTap: enabled && !_saving ? (anchor) => onPick(anchor) : null,
    );
  }

  String _raisedByStage(String raw) {
    switch (raw.trim()) {
      case '':
      case 'Noted':
      case 'In discussion':
      case 'Taken up':
        return 'Requested';
      default:
        return raw.trim();
    }
  }

  String _raisedOnStage(String raw) {
    switch (raw.trim()) {
      case '':
      case 'Noted':
      case 'Proposed':
        return 'Received';
      case 'In discussion':
        return 'Studying';
      case 'Not able to take up':
        return 'Cannot take up';
      case 'Closed':
        return 'Completed';
      default:
        return raw.trim();
    }
  }

  String _solutionRecord(String raw) {
    switch (raw.trim()) {
      case '':
      case 'Noted':
      case 'Suggested':
        return 'Drafted';
      case 'In discussion':
      case 'Not able to take up':
        return 'Reviewing';
      case 'Agreed':
        return 'Chosen';
      case 'Closed':
        return 'Set aside';
      default:
        return raw.trim();
    }
  }

  Widget _info({
    required String tooltip,
    required String title,
    required String intro,
    required List<(String, String)> sections,
  }) {
    return AsanaFieldInfoButton(
      palette: widget.palette,
      tooltip: tooltip,
      title: title,
      intro: intro,
      sections: sections,
    );
  }

  Widget _dateInfo(String which) {
    return _info(
      tooltip: 'What is this date?',
      title: which,
      intro: 'Dates on a proposal are bookkeeping. They do not start or finish the work by themselves.',
      sections: switch (which) {
        'Request to solve by' => const [
          (
            'Who sets it',
            'The raised-by representative sets the date they want the work solved on or before.',
          ),
          (
            'What changes it',
            'Changing this date clears Agreed delivery date until both solve-by dates are the same day again.',
          ),
        ],
        'Proposal to solve by' => const [
          (
            'Who sets it',
            'The raised-on representative proposes the date they will solve the work by, on that day or before.',
          ),
          (
            'What changes it',
            'Changing this date clears Agreed delivery date until both solve-by dates are the same day again.',
          ),
        ],
        'Agreed delivery date' => const [
          (
            'When it fills',
            'It is the day Request to solve by and Proposal to solve by name the same day.',
          ),
          (
            'When it stays empty',
            'Either date is empty, or the two dates are different days.',
          ),
        ],
        _ => const [
          (
            'What it is',
            'The latest due date among the tasks and sub-tasks linked to this solution. It is calculated when you look at it, and it is not stored.',
          ),
        ],
      },
    );
  }

  Widget _agreementInfo(String which) {
    return _info(
      tooltip: 'What is this agreement?',
      title: which,
      intro: which == 'Combined agreement'
          ? 'What the two answers come to for this meeting.'
          : 'Where this side stands on the meeting.',
      sections: switch (which) {
        'Raised-by agreement' => const [
          ('Agreed', 'Raised-by agrees with this meeting.'),
          ('Not agreed', 'Raised-by does not agree with this meeting.'),
          ('Not answered', 'Raised-by has not answered.'),
        ],
        'Raised-on agreement' => const [
          ('Agreed', 'Raised-on agrees with this meeting.'),
          ('Not agreed', 'Raised-on does not agree with this meeting.'),
          ('Not answered', 'Raised-on has not answered.'),
        ],
        _ => const [
          ('Agreed', 'Both sides are Agreed.'),
          ('Not agreed', 'Either side is Not agreed.'),
          ('Not answered', 'A side has not answered.'),
        ],
      },
    );
  }

  Widget _choiceValue({
    required String label,
    required String value,
    required List<String> choices,
    required bool enabled,
    required ValueChanged<String> onChanged,
    Map<String, String> labels = const {},
    Widget? info,
    String? idleText,
  }) {
    if (idleText != null) {
      return AsanaDetailTwoColumnRow(
        label: label,
        labelMaxLines: 3,
        labelTrailing: info,
        child: AsanaDetailPlainValue(text: idleText),
      );
    }
    final shown = labels[value] ?? (value.isEmpty ? 'Not answered' : value);
    final canTap = enabled && !_saving;
    return AsanaDetailTwoColumnRow(
      label: label,
      labelMaxLines: 3,
      labelTrailing: info,
      child: Align(
        alignment: Alignment.centerLeft,
        child: Builder(
          builder: (anchor) => MouseRegion(
            cursor: canTap ? SystemMouseCursors.click : SystemMouseCursors.basic,
            child: GestureDetector(
              onTap: canTap
                  ? () => _pickChoice(
                      anchor: anchor,
                      value: value,
                      choices: choices,
                      labels: labels,
                      onChanged: onChanged,
                    )
                  : null,
              child: AsanaProposalValueChip(label: shown),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final chrome = AsanaSlideChrome(widget.palette);
    if (_loading) {
      return ColoredBox(
        color: chrome.body,
        child: const Center(child: CircularProgressIndicator()),
      );
    }
    if (_error != null) {
      return ColoredBox(
        color: chrome.body,
        child: Center(child: Text('Could not load the proposal.\n$_error')),
      );
    }
    return _detail(chrome);
  }

  List<ProposalWorkProject> _workProjects = const [];
  String? _workLoadedFor;

  AsanaProposalAiFormSnapshot _aiFormSnapshot() {
    final creating = widget.createMode;
    String labelOf(List<String> ids) => ids
        .map(_name)
        .where((name) => name.trim().isNotEmpty)
        .join(', ');
    final catalog = _isRaisedOnRep ? asanaProposalWorkCatalog(_workProjects) : const <AsanaProposalWorkChoice>[];
    String? keyFor(ProposalSolutionLink link) {
      for (final choice in catalog) {
        final sub = link.subtaskId?.trim() ?? '';
        if (sub.isNotEmpty) {
          if (choice.subtaskId == sub) return choice.key;
        } else if (choice.subtaskId == null && choice.taskId == link.taskId) {
          return choice.key;
        }
      }
      return null;
    }

    final canEditPeople = !_readOnly && (creating || _isCreator);
    return AsanaProposalAiFormSnapshot(
      title: _title.text.trim(),
      request: _request.text.trim(),
      commentDraft: _comment.text.trim(),
      raisedByLabel: labelOf(_raisedBy),
      raisedOnLabel: labelOf(_raisedOn),
      raisedByRepName: _name(creating ? _me : _creatorId),
      raisedOnRepName: _name(_raisedOnRepresentative),
      requestToSolveBy: _dateWanted,
      proposalToSolveBy: _dateDeveloped,
      raisedByStage: _raisedByRecord,
      raisedOnStage: _raisedOnRecord,
      staff: [
        for (final person in _staff)
          if ((person.staffUuid ?? '').trim().isNotEmpty &&
              person.name.trim().isNotEmpty)
            (id: person.staffUuid!.trim(), name: person.name.trim()),
      ],
      raisedByIds: Set<String>.from(_raisedBy),
      raisedOnIds: Set<String>.from(_raisedOn),
      creatorId: creating ? _me : _creatorId,
      canEditRaisedBy: canEditPeople,
      canEditRaisedOnList:
          !_readOnly && (creating || _isCreator || _isRaisedOnRep),
      canEditRaisedOn: !_readOnly && _isRaisedOnRep,
      canEditComment: !creating && !_readOnly && _listed,
      canEditLinks: !_readOnly &&
          (creating || _isCreator || _isRaisedOnRep || _listed),
      canManageMeetings: !creating && !_readOnly && (_isCreator || _isRaisedOnRep),
      canSetRaisedByAgreement: !creating && !_readOnly && _isCreator,
      canSetRaisedOnAgreement: !creating && !_readOnly && _isRaisedOnRep,
      canEditSolutions: !creating && !_readOnly && _isRaisedOnRep,
      meetings: [
        for (var i = 0; i < _meetings.length; i++)
          AsanaProposalMeetingSnapshot(
            id: _meetings[i].id,
            number: i + 1,
            date: _meetings[i].date,
            discussed: _meetings[i].discussed.text,
            actions: [for (final action in _meetings[i].actions) action.text],
            raisedByAgreement: _meetings[i].byAgreement,
            raisedOnAgreement: _meetings[i].onAgreement,
          ),
      ],
      solutions: [
        for (var i = 0; i < _solutions.length; i++)
          AsanaProposalSolutionSnapshot(
            id: _solutions[i].id,
            number: i + 1,
            plan: _solutions[i].plan.text,
            workLabels: [
              for (final link in _solutions[i].links)
                link.subtaskId == null
                    ? 'Task: ${link.label}'
                    : 'Sub-task: ${link.label}',
            ],
            workKeys: [
              for (final link in _solutions[i].links)
                if (keyFor(link) != null) keyFor(link)!,
            ],
          ),
      ],
      workChoices: catalog,
      fileNames: [
        for (final file in _fileAttachments)
          if ((file.pendingFilename ?? '').trim().isNotEmpty)
            file.pendingFilename!.trim()
          else if (file.descController.text.trim().isNotEmpty)
            file.descController.text.trim()
          else
            'File',
      ],
      postedComments: [
        for (final comment in _comments)
          '${comment.authorName}: ${comment.body}',
      ],
      websiteAttachments: [
        for (final draft in _attachments)
          if (_draftShowsAsWebsiteLink(draft))
            (
              url: draft.urlController.text.trim(),
              description: draft.descController.text.trim(),
            ),
      ],
    );
  }

  List<ProposalSolutionLink> _linksFromChoices(
    List<AsanaProposalWorkChoice> work,
  ) {
    final links = <ProposalSolutionLink>[];
    final tasks = <String>{};
    final subs = <String>{};
    for (final choice in work) {
      final sub = choice.subtaskId?.trim() ?? '';
      if (sub.isNotEmpty) {
        if (!subs.add(sub)) continue;
      } else if (!tasks.add(choice.taskId)) {
        continue;
      }
      links.add(
        ProposalSolutionLink(
          taskId: choice.taskId,
          subtaskId: sub.isEmpty ? null : sub,
          label: choice.name,
          dueDate: choice.dueDate,
          workStatus: choice.workStatus,
        ),
      );
    }
    return links;
  }

  void _applyNewMeeting({
    DateTime? date,
    required String discussed,
    required List<String> actions,
  }) {
    final lines = actions
        .map((action) => action.trim())
        .where((action) => action.isNotEmpty)
        .toList();
    setState(() {
      _meetings.add(
        _MeetingDraft(
          id: 'local-${const Uuid().v4()}',
          date: date ?? HkTime.todayDateOnlyHk(),
          discussed: TextEditingController(text: discussed.trim()),
          actions: [
            for (final line in (lines.isEmpty ? const [''] : lines))
              TextEditingController(text: line),
          ],
          byAgreement: '',
          onAgreement: '',
          createdBy: _me,
        ),
      );
    });
  }

  void _applyMeetingEdit(AsanaProposalMeetingEdit edit) {
    final index = _meetings.indexWhere((meeting) => meeting.id == edit.id);
    if (index < 0) return;
    final meeting = _meetings[index];
    if (edit.remove) {
      meeting.dispose();
      setState(() => _meetings.removeAt(index));
      return;
    }
    setState(() {
      final clearsAgreement = edit.discussed != null || edit.actions != null;
      if (edit.setDate) meeting.date = edit.date;
      if (edit.discussed != null) meeting.discussed.text = edit.discussed!;
      if (edit.actions != null) {
        final lines = edit.actions!
            .map((action) => action.trim())
            .where((action) => action.isNotEmpty)
            .toList();
        final wanted = lines.isEmpty ? const [''] : lines;
        final previous = List<TextEditingController>.from(meeting.actions);
        meeting.actions
          ..clear()
          ..addAll([
            for (final line in wanted) TextEditingController(text: line),
          ]);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          for (final action in previous) {
            action.dispose();
          }
        });
      }
      if (clearsAgreement) {
        meeting.byAgreement = '';
        meeting.onAgreement = '';
      } else {
        if (edit.raisedByAgreement != null && _isCreator) {
          meeting.byAgreement = edit.raisedByAgreement!;
        }
        if (edit.raisedOnAgreement != null && _isRaisedOnRep) {
          meeting.onAgreement = edit.raisedOnAgreement!;
        }
      }
    });
  }

  void _applyNewSolution({
    required String plan,
    required List<AsanaProposalWorkChoice> work,
  }) {
    setState(() {
      _solutions.add(
        _SolutionDraft(
          id: 'local-${const Uuid().v4()}',
          plan: TextEditingController(text: plan),
          record: 'Drafted',
          date: null,
          links: _linksFromChoices(work),
        ),
      );
    });
  }

  void _applySolutionEdit(AsanaProposalSolutionEdit edit) {
    final index = _solutions.indexWhere((solution) => solution.id == edit.id);
    if (index < 0) return;
    final solution = _solutions[index];
    if (edit.remove) {
      solution.dispose();
      setState(() => _solutions.removeAt(index));
      return;
    }
    setState(() {
      if (edit.plan != null) solution.plan.text = edit.plan!;
      if (edit.work != null) solution.links = _linksFromChoices(edit.work!);
    });
  }

  AsanaProposalAiApply _aiApplyHandlers() {
    return AsanaProposalAiApply(
      applyTitle: (value) => setState(() => _title.text = value),
      applyRequest: (value) => setState(() => _request.text = value),
      applyRaisedBy: (ids) => setState(() => _applyRaisedByIds(ids)),
      applyRaisedOn: (ids) {
        final creator = widget.createMode ? _me : _creatorId;
        final next = ids
            .where(
              (id) =>
                  id.trim().isNotEmpty &&
                  !_samePerson(id, creator) &&
                  !_raisedBy.any((by) => _samePerson(by, id)),
            )
            .toList();
        if (next.isEmpty) return;
        setState(() {
          _raisedOn
            ..clear()
            ..addAll(next);
          if (_raisedOnRepresentative != null &&
              !_raisedOn.any((id) => _samePerson(id, _raisedOnRepresentative))) {
            _raisedOnRepresentative = null;
          }
        });
      },
      applyRequestToSolveBy: (date) => setState(() => _dateWanted = date),
      applyProposalToSolveBy: (date) => setState(() => _dateDeveloped = date),
      applyRaisedByStage: (value) => setState(() => _raisedByRecord = value),
      applyRaisedOnStage: (value) => setState(() => _raisedOnRecord = value),
      applyComment: (value) => setState(() => _comment.text = value),
      applyWebsiteLink: (url, description) => setState(() {
        _attachments.add(
          _ProposalAttachment(url: url, desc: description, isWebsiteLink: true),
        );
      }),
      applyNewMeeting: _applyNewMeeting,
      applyMeetingEdit: _applyMeetingEdit,
      applyNewSolution: _applyNewSolution,
      applySolutionEdit: _applySolutionEdit,
    );
  }

  void _ensureProposalAi() {
    _proposalAi ??= AsanaTaskAiController(
      mode: AsanaTaskAiAssistantMode.proposalFields,
      readOnly: () => _saving,
      auditContext: () {
        final state = context.read<AppState>();
        return AsanaAiAuditContext(
          entityType: 'proposal',
          entityId: widget.createMode ? null : widget.proposalId,
          staffId: state.userStaffId,
          staffDisplayName: _name(_me),
          actionType: widget.createMode ? 'create' : 'update',
        );
      },
      proposalSnapshot: _aiFormSnapshot,
      proposalApply: _aiApplyHandlers(),
    );
  }

  Widget _aiSuggestions(AsanaTaskAiFieldKey key, {int? linkIndex}) {
    final controller = _proposalAi;
    if (controller == null) return const SizedBox.shrink();
    return AsanaTaskAiInlineSuggestions(
      controller: controller,
      fieldKey: key,
      linkIndex: linkIndex,
      palette: widget.palette,
    );
  }

  Widget _detail(AsanaSlideChrome chrome) {
    final creating = widget.createMode;
    final canRaisedBy = !_readOnly && (creating || _isCreator);
    final canRaisedOnList =
        !_readOnly && (creating || _isCreator || _isRaisedOnRep);
    final canRaisedOn = !_readOnly && _isRaisedOnRep;
    final canSave =
        !_readOnly && (creating || _isCreator || _isRaisedOnRep || _listed);
    final canClaim = !creating &&
        !_readOnly &&
        _listHasMe(_raisedOn) &&
        !_isRaisedOnRep;
    final canDelete = !creating && canRaisedBy;
    final showAi = !_readOnly && canSave;
    if (showAi) _ensureProposalAi();
    final actionFooter = !canSave && !canClaim && !canDelete
        ? null
        : AsanaDetailSlideFooter(
            backgroundColor: chrome.footer,
            borderColor: chrome.footerBorder,
            child: Align(
              alignment: Alignment.centerRight,
              child: Wrap(
                alignment: WrapAlignment.end,
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (canDelete)
                    FilledButton(
                      onPressed: _saving ? null : _delete,
                      style: AsanaTaskDetailActionStyles.deleteFilled(
                        context: context,
                      ),
                      child: const Text('Delete'),
                    ),
                  if (canSave)
                    FilledButton(
                      onPressed: _saving ? null : _save,
                      style: creating
                          ? AsanaTaskDetailActionStyles.createFilled(
                              widget.palette,
                              context: context,
                            )
                          : AsanaTaskDetailActionStyles.updateFilled(
                              widget.palette,
                              context: context,
                            ),
                      child: Text(
                        _saving
                            ? (creating ? 'Creating' : 'Saving')
                            : (creating ? 'Create' : 'Update'),
                      ),
                    ),
                ],
              ),
            ),
          );
    final footer = showAi || actionFooter != null
        ? Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (showAi && _proposalAi != null)
                AsanaTaskAiDock(
                  controller: _proposalAi!,
                  palette: widget.palette,
                  footerBorder: chrome.footerBorder,
                ),
              ?actionFooter,
            ],
          )
        : null;
    return AsanaDetailSlideScaffold(
      backgroundColor: chrome.body,
      footer: footer,
      body: Column(
        key: _detailPopupWidthAlignKey,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AsanaHoverTextField(
            controller: _title,
            canEdit: canRaisedBy,
            readOnly: _saving,
            showOutline: false,
            maxLines: 6,
            minLines: 1,
            hintText: 'Please fill in proposal title',
            style: asanaDetailTitleStyle(context),
          ),
          if (showAi) _aiSuggestions(AsanaTaskAiFieldKey.taskName),
          const SizedBox(height: 12),
          AsanaDetailLabelValue(
            label: 'Request',
            child: AsanaHoverTextField(
              controller: _request,
              canEdit: canRaisedBy,
              readOnly: _saving,
              showOutline: false,
              maxLines: 8,
              minLines: 3,
              hintText: 'Please fill in the request',
              style: asanaDetailMultilineValueStyle(context),
            ),
          ),
          if (showAi) _aiSuggestions(AsanaTaskAiFieldKey.description),
          AsanaDetailTwoColumnRow(
            label: 'Raised-by representative',
            labelMaxLines: 2,
            child: AsanaDetailPlainValue(
              text: _name(creating ? _me : _creatorId),
            ),
          ),
          AsanaDetailTwoColumnRow(
            label: 'Raised by',
            child: AsanaAssigneeFieldValue(
              anchorLink: _raisedByLink,
              assignees: _peopleRows(_raisedBy),
              canEdit: canRaisedBy && !_saving,
              emptyPlaceholder: 'Choose people',
              onOpenPicker: (anchor) =>
                  _pickPeople(raisedBy: true, anchorContext: anchor),
              onRemove: canRaisedBy && !_saving
                  ? (id) => _removePerson(raisedBy: true, id: id)
                  : null,
            ),
          ),
          if (showAi) _aiSuggestions(AsanaTaskAiFieldKey.assignees),
          AsanaDetailTwoColumnRow(
            label: 'Raised on',
            child: AsanaAssigneeFieldValue(
              anchorLink: _raisedOnLink,
              assignees: _peopleRows(_raisedOn),
              canEdit: canRaisedOnList && !_saving,
              emptyPlaceholder: 'Choose people',
              onOpenPicker: (anchor) =>
                  _pickPeople(raisedBy: false, anchorContext: anchor),
              onRemove: canRaisedOnList && !_saving
                  ? (id) => _removePerson(raisedBy: false, id: id)
                  : null,
            ),
          ),
          if (showAi) _aiSuggestions(AsanaTaskAiFieldKey.pic),
          if (!creating)
            AsanaDetailTwoColumnRow(
              label: 'Raised-on representative',
              labelMaxLines: 2,
              child: Row(
                children: [
                  Expanded(
                    child: AsanaDetailPlainValue(
                      text: _raisedOnRepresentative == null
                          ? 'No representative yet'
                          : _name(_raisedOnRepresentative),
                    ),
                  ),
                  if (canClaim) ...[
                    const SizedBox(width: 8),
                    OutlinedButton(
                      onPressed: _saving ? null : _claim,
                      style: AsanaTaskDetailActionStyles.undoOutlined(
                        widget.palette,
                        context: context,
                      ),
                      child: const Text('Become representative'),
                    ),
                  ],
                ],
              ),
            ),
          AsanaDetailTwoColumnRow(
            label: 'Request to solve by',
            labelMaxLines: 2,
            labelTrailing: _dateInfo('Request to solve by'),
            child: _dateValue(
              date: _dateWanted,
              enabled: canRaisedBy,
              onPick: (anchor) async {
                final picked = await _pickDate(anchor, _dateWanted);
                if (picked == null || !mounted) return;
                setState(() => _dateWanted = picked);
              },
              onClear: canRaisedBy
                  ? () => setState(() => _dateWanted = null)
                  : null,
            ),
          ),
          if (showAi) _aiSuggestions(AsanaTaskAiFieldKey.startDate),
          if (!creating) ...[
            AsanaDetailTwoColumnRow(
              label: 'Proposal to solve by',
              labelMaxLines: 2,
              labelTrailing: _dateInfo('Proposal to solve by'),
              child: _dateValue(
                date: _dateDeveloped,
                enabled: canRaisedOn,
                onPick: (anchor) async {
                  final picked = await _pickDate(anchor, _dateDeveloped);
                  if (picked == null || !mounted) return;
                  setState(() => _dateDeveloped = picked);
                },
                onClear: canRaisedOn
                    ? () => setState(() => _dateDeveloped = null)
                    : null,
              ),
            ),
            if (showAi) _aiSuggestions(AsanaTaskAiFieldKey.dueDate),
            AsanaDetailTwoColumnRow(
              label: 'Agreed delivery date',
              labelMaxLines: 2,
              labelTrailing: _dateInfo('Agreed delivery date'),
              child: AsanaDetailPlainValue(
                text: _dateLabel(_agreedDate).isEmpty
                    ? '—'
                    : _dateLabel(_agreedDate),
              ),
            ),
          ],
          _choiceValue(
            label: 'Raised-by stage',
            value: _raisedByRecord,
            choices: ProposalRecord.raisedByRecords,
            enabled: canRaisedBy,
            info: _info(
              tooltip: 'What is raised-by stage?',
              title: 'Raised-by stage',
              intro: 'Where the raised-by representative stands. It does not change the raised-on stage. While raised-on is studying or taking up the job, raised-by stays Requested unless they rest, withdraw, or close.',
              sections: const [
                ('Requested', 'Just asked. Nothing further from this side.'),
                ('Resting', 'Raised-by set it aside. It stays on the record.'),
                ('Withdrawn', 'Raised-by took the request back.'),
                ('Closed', 'Raised-by treats their part as finished.'),
              ],
            ),
            onChanged: (value) => setState(() => _raisedByRecord = value),
          ),
          if (showAi) _aiSuggestions(AsanaTaskAiFieldKey.proposalRaisedByStage),
          if (!creating)
            _choiceValue(
              label: 'Raised-on stage',
              value: _raisedOnRecord,
              choices: ProposalRecord.raisedOnRecords,
              enabled: canRaisedOn,
              info: _info(
                tooltip: 'What is raised-on stage?',
                title: 'Raised-on stage',
                intro: 'How far the raised-on representative has taken the work. It does not change the raised-by stage.',
                sections: const [
                  ('Received', 'It has reached raised-on. Nothing further yet.'),
                  (
                    'Studying',
                    'Raised-on is looking at the problem, and has not yet said they can take it up.',
                  ),
                  (
                    'Can take up',
                    'Raised-on can do it. They have not recorded that the work has started.',
                  ),
                  ('Working on it', 'Raised-on is doing the work.'),
                  ('Cannot take up', 'Raised-on cannot do it.'),
                  ('Completed', 'Raised-on treats their part as finished.'),
                ],
              ),
              onChanged: (value) => setState(() => _raisedOnRecord = value),
            ),
          if (showAi && !creating)
            _aiSuggestions(AsanaTaskAiFieldKey.proposalRaisedOnStage),
          if (!creating) ...[
            const SizedBox(height: 20),
            _meetingsSection(),
            const SizedBox(height: 20),
            _solutionsSection(canRaisedOn),
            const SizedBox(height: 12),
          ],
          _filesAndLinks(canSave && !_saving),
          if (showAi) _aiSuggestions(AsanaTaskAiFieldKey.websiteLink),
          if (!creating) ...[
            const SizedBox(height: 8),
            _commentsSection(),
          ],
        ],
      ),
    );
  }

  bool get _canOpenAnchoredPicker =>
      DateTime.now().millisecondsSinceEpoch >
      _anchoredPickerReopenBlockedUntilMs;

  void _blockAnchoredPickerReopen() {
    _anchoredPickerReopenBlockedUntilMs =
        DateTime.now().millisecondsSinceEpoch + 400;
  }

  Future<void> _loadAttachments(String id) async {
    final files = await DatabaseService.fetchFileAttachments(
      entityType: 'proposal',
      entityId: id,
    );
    final links = await DatabaseService.fetchUrlAttachments(
      entityType: 'proposal',
      entityId: id,
    );
    if (!mounted) return;
    for (final attachment in _attachments) {
      attachment.dispose();
    }
    _attachments
      ..clear()
      ..addAll([
        for (final file in files)
          _ProposalAttachment(
            id: file.id,
            url: file.url,
            desc: (file.filename ?? file.description ?? '').trim(),
            mimeType: file.mimeType,
          ),
        for (final link in links)
          _ProposalAttachment(
            id: link.id,
            url: link.url,
            desc: link.label,
            isWebsiteLink: true,
          ),
      ]);
  }

  List<String?> _attachmentAclKeys() {
    final state = context.read<AppState>();
    return [
      state.userStaffAppId,
      for (final id in [..._raisedBy, ..._raisedOn]) _assigneeForUuid(id),
    ];
  }

  bool _draftShowsAsWebsiteLink(_ProposalAttachment draft) {
    if (draft.isPendingFile) return false;
    if (draft.isWebsiteLink) return true;
    final url = draft.urlController.text.trim();
    return url.isNotEmpty && !isUploadedFileAttachmentUrl(url);
  }

  String? _attachmentMimeTypeFromName(String? name) {
    final n = name?.toLowerCase().trim() ?? '';
    if (n.endsWith('.png')) return 'image/png';
    if (n.endsWith('.jpg') || n.endsWith('.jpeg')) return 'image/jpeg';
    if (n.endsWith('.gif')) return 'image/gif';
    if (n.endsWith('.webp')) return 'image/webp';
    return null;
  }

  bool _attachmentDraftIsImage(_ProposalAttachment draft) {
    final mime = draft.mimeType?.toLowerCase().trim() ?? '';
    if (mime.startsWith('image/')) return true;
    final name = draft.pendingFilename?.trim().isNotEmpty == true
        ? draft.pendingFilename!.trim()
        : draft.descController.text.trim();
    if (_attachmentMimeTypeFromName(name) != null) return true;
    final rawUrl = draft.urlController.text.trim();
    if (_attachmentMimeTypeFromName(Uri.tryParse(rawUrl)?.path) != null) {
      return true;
    }
    return _attachmentMimeTypeFromName(
          AttachmentUploadService.objectPathFromStorageDownloadUrl(rawUrl),
        ) !=
        null;
  }

  Future<void> _removeAttachment(_ProposalAttachment draft) async {
    if (_readOnly) return;
    final persistedId = draft.id?.trim();
    if (persistedId != null &&
        persistedId.isNotEmpty &&
        !widget.createMode &&
        PostgrestConfig.isConfigured) {
      final isLink = _draftShowsAsWebsiteLink(draft);
      if (!isLink) {
        final storageError =
            await AttachmentUploadService.deleteUploadedObjectByUrl(
          draft.urlController.text.trim(),
        );
        if (!mounted) return;
        if (storageError != null) {
          await _tell('Could not remove uploaded file', storageError);
          return;
        }
      }
      final error = isLink
          ? await DatabaseService.deleteUrlAttachmentById(persistedId)
          : await DatabaseService.deleteFileAttachmentById(persistedId);
      if (!mounted) return;
      if (error != null) {
        await _tell('Could not remove attachment', error);
        return;
      }
    }
    setState(() {
      draft.dispose();
      _attachments.remove(draft);
    });
  }

  Future<String?> _uploadPendingAttachments(String proposalId) async {
    for (final draft in _attachments) {
      if (!draft.isPendingFile) continue;
      final uploaded = await AttachmentUploadService.uploadBytesForEntity(
        entityType: 'proposal',
        entityId: proposalId,
        bytes: draft.pendingBytes!,
        originalFilename: draft.pendingFilename ?? 'attachment',
        aclStaffKeys: _attachmentAclKeys(),
      );
      if (uploaded.error != null) return uploaded.error;
      final url = uploaded.url?.trim();
      if (url == null || url.isEmpty) {
        return 'File upload did not return a download link.';
      }
      draft.urlController.text = url;
      draft.mimeType = _attachmentMimeTypeFromName(
        draft.pendingFilename ?? draft.descController.text,
      );
      if (draft.descController.text.trim().isEmpty) {
        draft.descController.text =
            uploaded.label?.trim() ?? draft.pendingFilename ?? 'attachment';
      }
      draft.pendingBytes = null;
      draft.pendingFilename = null;
    }
    return null;
  }

  Future<String?> _persistAttachments(String proposalId) async {
    final uploadError = await _uploadPendingAttachments(proposalId);
    if (uploadError != null) return uploadError;
    final fileError = await DatabaseService.replaceFileAttachments(
      entityType: 'proposal',
      entityId: proposalId,
      rows: [
        for (final draft in _attachments)
          if (!draft.isPendingFile && !_draftShowsAsWebsiteLink(draft))
            (
              id: draft.id,
              url: draft.urlController.text.trim(),
              filename: draft.descController.text.trim(),
              description: draft.descController.text.trim(),
            ),
      ].where((row) => row.url.isNotEmpty).toList(),
    );
    if (fileError != null) return fileError;
    return DatabaseService.replaceUrlAttachments(
      entityType: 'proposal',
      entityId: proposalId,
      rows: [
        for (final draft in _attachments)
          if (!draft.isPendingFile && _draftShowsAsWebsiteLink(draft))
            (
              id: draft.id,
              url: draft.urlController.text.trim(),
              label: draft.descController.text.trim().isEmpty
                  ? draft.urlController.text.trim()
                  : draft.descController.text.trim(),
            ),
      ].where((row) => row.url.isNotEmpty).toList(),
    );
  }

  Future<void> _addFileAttachment({List<PickedFileBytes>? dropped}) async {
    if (_readOnly || _saving) return;
    final proposalId = widget.createMode ? null : widget.proposalId?.trim();
    if (proposalId != null && proposalId.isNotEmpty) {
      late final List<({Uint8List bytes, String label})> picked;
      if (dropped != null) {
        picked = [
          for (final file in dropped)
            (
              bytes: file.bytes,
              label: file.name.trim().isEmpty ? 'attachment' : file.name.trim(),
            ),
        ];
      } else {
        final result = await AttachmentUploadService.pickFilesForUpload(
          allowMultiple: true,
        );
        if (!mounted) return;
        if (result.error != null) {
          await _tell('Attachment upload failed', result.error!);
          return;
        }
        picked = result.files;
      }
      if (picked.isEmpty) return;
      AsanaBlockingLoadingOverlay.show(context);
      try {
        for (final file in picked) {
          final sizeError = AttachmentUploadService.uploadSizeError(
            file.bytes.length,
            file.label,
          );
          if (sizeError != null) {
            await _tell('Attachment upload failed', sizeError);
            return;
          }
          final uploaded = await AttachmentUploadService.uploadBytesForEntity(
            entityType: 'proposal',
            entityId: proposalId,
            bytes: file.bytes,
            originalFilename: file.label,
            aclStaffKeys: _attachmentAclKeys(),
          );
          if (!mounted) return;
          if (uploaded.error != null) {
            await _tell('Attachment upload failed', uploaded.error!);
            return;
          }
          final url = uploaded.url?.trim();
          if (url == null || url.isEmpty) {
            await _tell(
              'Attachment upload failed',
              'File upload did not return a download link.',
            );
            return;
          }
          setState(() {
            _attachments.add(
              _ProposalAttachment(
                url: url,
                desc: uploaded.label ?? file.label,
                mimeType: _attachmentMimeTypeFromName(file.label),
              ),
            );
          });
        }
      } finally {
        AsanaBlockingLoadingOverlay.hide();
      }
      return;
    }
    late final List<({Uint8List bytes, String label})> staged;
    if (dropped != null) {
      staged = [
        for (final file in dropped)
          (
            bytes: file.bytes,
            label: file.name.trim().isEmpty ? 'attachment' : file.name.trim(),
          ),
      ];
    } else {
      final result = await AttachmentUploadService.pickFilesForUpload(
        allowMultiple: true,
      );
      if (!mounted) return;
      if (result.error != null) {
        await _tell('Attachment upload failed', result.error!);
        return;
      }
      staged = result.files;
    }
    for (final file in staged) {
      final sizeError = AttachmentUploadService.uploadSizeError(
        file.bytes.length,
        file.label,
      );
      if (sizeError != null) {
        await _tell('Attachment upload failed', sizeError);
        return;
      }
    }
    if (!mounted || staged.isEmpty) return;
    setState(() {
      for (final file in staged) {
        _attachments.add(
          _ProposalAttachment(
            pendingBytes: file.bytes,
            pendingFilename: file.label,
            desc: file.label,
            mimeType: _attachmentMimeTypeFromName(file.label),
          ),
        );
      }
    });
  }

  Future<void> _addUrlAttachment(BuildContext anchorContext) async {
    if (_readOnly || _saving || !_canOpenAnchoredPicker) return;
    final result = await showAsanaAnchoredLinkEditor(
      anchorLink: _attachmentAddAnchorLink,
      anchorContext: anchorContext,
      widthAlignContext:
          _detailPopupWidthAlignKey.currentContext ?? anchorContext,
      initialUrl: '',
      initialDescription: '',
      onClosed: _blockAnchoredPickerReopen,
    );
    if (!mounted || result == null) return;
    setState(() {
      _attachments.add(
        _ProposalAttachment(
          url: result.url,
          desc: result.description,
          isWebsiteLink: true,
        ),
      );
    });
  }

  Future<void> _editAttachmentLink(
    BuildContext anchorContext,
    _ProposalAttachment draft,
  ) async {
    if (_readOnly || _saving || !_canOpenAnchoredPicker) return;
    final updated = await showAsanaAnchoredLinkEditor(
      anchorLink: _attachmentAddAnchorLink,
      anchorContext: anchorContext,
      widthAlignContext:
          _detailPopupWidthAlignKey.currentContext ?? anchorContext,
      initialUrl: draft.urlController.text,
      initialDescription: draft.descController.text,
      onClosed: _blockAnchoredPickerReopen,
    );
    if (!mounted || updated == null) return;
    setState(() {
      draft.urlController.text = updated.url;
      draft.descController.text = updated.description;
      draft.isWebsiteLink = true;
    });
  }

  List<_ProposalAttachment> get _fileAttachments => _attachments
      .where((draft) => draft.isPendingFile || !_draftShowsAsWebsiteLink(draft))
      .toList();

  List<_ProposalAttachment> get _urlAttachments => _attachments
      .where(
        (draft) => !draft.isPendingFile && _draftShowsAsWebsiteLink(draft),
      )
      .toList();

  Widget _attachmentTile(
    _ProposalAttachment draft, {
    required bool allowRemove,
    BuildContext? editAnchorContext,
  }) {
    if (draft.isPendingFile) {
      final name = draft.pendingFilename?.trim().isNotEmpty == true
          ? draft.pendingFilename!.trim()
          : 'File';
      return AsanaAttachmentDraftTile(
        isWebsiteLink: false,
        title: name,
        subtitle: widget.createMode
            ? 'Uploads when you create the proposal'
            : 'Uploads when you save',
        enabled: !_saving,
        onRemove: allowRemove ? () => _removeAttachment(draft) : null,
        imageBytes: draft.pendingBytes,
        mimeType: draft.mimeType,
        showImagePreview: _attachmentDraftIsImage(draft),
      );
    }
    final url = draft.urlController.text.trim();
    if (url.isEmpty) return const SizedBox.shrink();
    final desc = draft.descController.text.trim();
    final isLink = _draftShowsAsWebsiteLink(draft);
    final title = desc.isNotEmpty ? desc : url;
    return AsanaAttachmentDraftTile(
      isWebsiteLink: isLink,
      title: title,
      url: url,
      enabled: !_saving,
      onRemove: allowRemove ? () => _removeAttachment(draft) : null,
      onEditLink: isLink && editAnchorContext != null
          ? () => _editAttachmentLink(editAnchorContext, draft)
          : null,
      onDownload: !isLink
          ? () => openAttachmentUrl(context, url, displayFileName: title)
          : null,
      mimeType: draft.mimeType,
      showImagePreview: !isLink && _attachmentDraftIsImage(draft),
    );
  }

  Widget _attachmentValues(
    List<_ProposalAttachment> attachments, {
    required bool allowRemove,
    BuildContext? editAnchorContext,
  }) {
    if (attachments.isEmpty) return const SizedBox.shrink();
    final images = attachments
        .where(
          (draft) =>
              !_draftShowsAsWebsiteLink(draft) && _attachmentDraftIsImage(draft),
        )
        .toList();
    final others = attachments
        .where(
          (draft) =>
              _draftShowsAsWebsiteLink(draft) || !_attachmentDraftIsImage(draft),
        )
        .toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (images.isNotEmpty)
          Padding(
            padding: EdgeInsets.only(bottom: others.isNotEmpty ? 8 : 0),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final draft in images)
                  _attachmentTile(
                    draft,
                    allowRemove: allowRemove,
                    editAnchorContext: editAnchorContext,
                  ),
              ],
            ),
          ),
        for (final draft in others)
          _attachmentTile(
            draft,
            allowRemove: allowRemove,
            editAnchorContext: editAnchorContext,
          ),
      ],
    );
  }

  Widget _attachmentRow({
    required String label,
    required List<_ProposalAttachment> attachments,
    required bool canEdit,
    required String addTooltip,
    required void Function(BuildContext buttonContext)? onAdd,
    void Function(List<PickedFileBytes> files)? onDropFiles,
    LayerLink? addAnchorLink,
    BuildContext? editAnchorContext,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: MediaQuery.sizeOf(context).width < 600
                ? kAsanaDetailLabelColumnWidth / 2
                : kAsanaDetailLabelColumnWidth,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: Text(label, style: asanaDetailLabelStyle(context)),
                ),
                if (canEdit) ...[
                  const SizedBox(width: 8),
                  AsanaDetailCircleAddButton(
                    onTap: onAdd,
                    enabled: canEdit && !_saving,
                    tooltip: addTooltip,
                    size: 22,
                    anchorLink: addAnchorLink,
                  ),
                ],
              ],
            ),
          ),
          Expanded(
            child: asanaAttachmentValuesWithFileDrop(
              enabled: canEdit && onDropFiles != null,
              onDropFiles: onDropFiles,
              child: _attachmentValues(
                attachments,
                allowRemove: canEdit,
                editAnchorContext: editAnchorContext,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _filesAndLinks(bool canEdit) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _attachmentRow(
          label: 'Files',
          attachments: _fileAttachments,
          canEdit: canEdit,
          addTooltip: 'Add file',
          onAdd: (_) => _addFileAttachment(),
          onDropFiles: (files) => _addFileAttachment(dropped: files),
        ),
        _attachmentRow(
          label: 'Links',
          attachments: _urlAttachments,
          canEdit: canEdit,
          addTooltip: 'Add link',
          addAnchorLink: _attachmentAddAnchorLink,
          onAdd: _addUrlAttachment,
          editAnchorContext: context,
        ),
      ],
    );
  }

  Widget _commentsSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AsanaDetailSectionHeader(
          title: 'Comments',
          showAddButton: _listed && !_readOnly && !_saving,
          addTooltip: 'Add comment',
          onAdd: (_) => _addComment(),
        ),
        for (final comment in _comments)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text.rich(
              TextSpan(
                style: asanaDetailValueStyle(context),
                children: [
                  TextSpan(
                    text: '${comment.authorName}: ',
                    style: asanaDetailValueStyle(
                      context,
                      weight: FontWeight.w700,
                    ),
                  ),
                  TextSpan(text: comment.body),
                ],
              ),
            ),
          ),
        if (_listed && !_readOnly)
          AsanaHoverTextField(
            controller: _comment,
            focusNode: _commentFocus,
            canEdit: true,
            readOnly: _saving,
            showOutline: true,
            maxLines: 4,
            minLines: 2,
            hintText: 'Add a comment',
            style: asanaDetailMultilineValueStyle(context),
          ),
          _aiSuggestions(AsanaTaskAiFieldKey.comment),
      ],
    );
  }

  Widget _meetingsSection() {
    final canAdd = _canManageMeetings;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AsanaDetailSectionHeader(
          title: 'Meeting summaries',
          bottomPadding: 12,
          infoButton: _info(
            tooltip: 'What is a meeting summary?',
            title: 'Meeting summaries',
            intro: 'After a request is made, the two sides meet to talk through what is being asked. That talk is followed by action plans. This section keeps the record of those meetings.',
            sections: const [],
          ),
          showAddButton: canAdd,
          addTooltip: 'Add meeting summary',
          onAdd: (_) {
            setState(() {
              _meetings.add(
                _MeetingDraft(
                  id: 'local-${const Uuid().v4()}',
                  date: HkTime.todayDateOnlyHk(),
                  discussed: TextEditingController(),
                  actions: [TextEditingController()],
                  byAgreement: '',
                  onAgreement: '',
                  createdBy: _me,
                ),
              );
            });
          },
        ),
        _aiSuggestions(AsanaTaskAiFieldKey.proposalNewMeeting),
        for (var i = 0; i < _meetings.length; i++)
          _meetingCard(_meetings[i], i + 1),
      ],
    );
  }

  TextStyle _blockTitleStyle(BuildContext context) {
    return asanaDetailValueStyle(context, weight: FontWeight.w700).copyWith(
      fontSize: 16,
      height: 1.2,
      letterSpacing: 0.1,
    );
  }

  Widget _meetingCard(_MeetingDraft meeting, int number) {
    final combined = proposalCombinedAgreement(
      meeting.byAgreement,
      meeting.onAgreement,
    );
    final canEdit = _canManageMeetings;
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.fromLTRB(12, 4, 8, 8),
      decoration: BoxDecoration(
        border: Border.all(color: const Color(0xFFB0BEC5)),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Text('Meeting $number', style: _blockTitleStyle(context)),
              const Spacer(),
              if (canEdit)
                IconButton(
                  tooltip: 'Remove meeting',
                  onPressed: () {
                    meeting.dispose();
                    setState(() => _meetings.remove(meeting));
                  },
                  icon: const Icon(Icons.close, size: 18),
                  color: kAsanaTextSecondary,
                  splashRadius: 18,
                ),
            ],
          ),
          _aiSuggestions(
            AsanaTaskAiFieldKey.proposalRemoveMeeting,
            linkIndex: number - 1,
          ),
          AsanaDetailTwoColumnRow(
            label: 'Meeting date',
            child: _dateValue(
              date: meeting.date,
              enabled: canEdit,
              onPick: (anchor) async {
                final picked = await _pickDate(anchor, meeting.date);
                if (picked == null || !mounted) return;
                setState(() => meeting.date = picked);
              },
            ),
          ),
          _aiSuggestions(
            AsanaTaskAiFieldKey.proposalMeetingDate,
            linkIndex: number - 1,
          ),
          AsanaDetailLabelValue(
            label: 'Discussed',
            child: AsanaHoverTextField(
              controller: meeting.discussed,
              canEdit: canEdit,
              readOnly: _saving,
              showOutline: true,
              minLines: 2,
              maxLines: 4,
              hintText: 'Discussed about …',
              style: asanaDetailMultilineValueStyle(context),
              onChanged: (_) => setState(() {
                meeting.byAgreement = '';
                meeting.onAgreement = '';
              }),
            ),
          ),
          _aiSuggestions(
            AsanaTaskAiFieldKey.proposalMeetingDiscussed,
            linkIndex: number - 1,
          ),
          AsanaDetailSectionHeader(
            title: 'Action items',
            showAddButton: canEdit,
            addTooltip: 'Add action item',
            onAdd: (_) => setState(() {
              meeting.actions.add(TextEditingController());
              meeting.byAgreement = '';
              meeting.onAgreement = '';
            }),
          ),
          for (var i = 0; i < meeting.actions.length; i++)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: AsanaHoverTextField(
                controller: meeting.actions[i],
                canEdit: canEdit,
                readOnly: _saving,
                showOutline: true,
                hintText: 'Action item ${i + 1}',
                style: asanaDetailValueStyle(context),
                onChanged: (_) => setState(() {
                  meeting.byAgreement = '';
                  meeting.onAgreement = '';
                }),
              ),
            ),
          _aiSuggestions(
            AsanaTaskAiFieldKey.proposalMeetingActions,
            linkIndex: number - 1,
          ),
          _choiceValue(
            label: 'Raised-by agreement',
            value: meeting.byAgreement,
            choices: const ['', 'Agreed', 'Not agreed'],
            enabled: !_readOnly && _isCreator,
            labels: const {'': 'Not answered'},
            info: _agreementInfo('Raised-by agreement'),
            onChanged: (value) => setState(() => meeting.byAgreement = value),
          ),
          _aiSuggestions(
            AsanaTaskAiFieldKey.proposalMeetingByAgreement,
            linkIndex: number - 1,
          ),
          _choiceValue(
            label: 'Raised-on agreement',
            value: meeting.onAgreement,
            choices: const ['', 'Agreed', 'Not agreed'],
            enabled: !_readOnly && _isRaisedOnRep,
            labels: const {'': 'Not answered'},
            info: _agreementInfo('Raised-on agreement'),
            onChanged: (value) => setState(() => meeting.onAgreement = value),
          ),
          _aiSuggestions(
            AsanaTaskAiFieldKey.proposalMeetingOnAgreement,
            linkIndex: number - 1,
          ),
          AsanaDetailTwoColumnRow(
            label: 'Combined agreement',
            labelMaxLines: 2,
            labelTrailing: _agreementInfo('Combined agreement'),
            child: Align(
              alignment: Alignment.centerLeft,
              child: AsanaProposalValueChip(
                label: combined.isEmpty ? 'Not answered' : combined,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _solutionsSection(bool canRaisedOn) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AsanaDetailSectionHeader(
          title: 'Solutions',
          bottomPadding: 12,
          infoButton: _info(
            tooltip: 'What is a solution?',
            title: 'Solutions',
            intro: 'This is where the raised-on side reduces the request to work. A solution is that reduction: the plan, and the tasks and sub-tasks that carry it.',
            sections: const [],
          ),
          showAddButton: canRaisedOn && !_saving,
          addTooltip: 'Add solution',
          onAdd: (_) => setState(() {
            _solutions.add(
              _SolutionDraft(
                id: 'local-${const Uuid().v4()}',
                plan: TextEditingController(),
                record: 'Drafted',
                date: null,
                links: [],
              ),
            );
          }),
        ),
        _aiSuggestions(AsanaTaskAiFieldKey.proposalNewSolution),
        for (var i = 0; i < _solutions.length; i++)
          _solutionCard(_solutions[i], i + 1, canRaisedOn),
      ],
    );
  }

  Widget _solutionCard(_SolutionDraft solution, int number, bool canEdit) {
    final editable = canEdit && !_saving;
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.fromLTRB(12, 4, 8, 8),
      decoration: BoxDecoration(
        border: Border.all(color: const Color(0xFFB0BEC5)),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Text('Solution $number', style: _blockTitleStyle(context)),
              const Spacer(),
              if (editable)
                IconButton(
                  tooltip: 'Remove solution',
                  onPressed: () {
                    solution.dispose();
                    setState(() => _solutions.remove(solution));
                  },
                  icon: const Icon(Icons.close, size: 18),
                  color: kAsanaTextSecondary,
                  splashRadius: 18,
                ),
            ],
          ),
          _aiSuggestions(
            AsanaTaskAiFieldKey.proposalRemoveSolution,
            linkIndex: number - 1,
          ),
          AsanaHoverTextField(
            controller: solution.plan,
            canEdit: editable,
            readOnly: _saving,
            showOutline: false,
            minLines: 2,
            maxLines: 6,
            hintText: 'Plan',
            style: asanaDetailMultilineValueStyle(context),
          ),
          _aiSuggestions(
            AsanaTaskAiFieldKey.proposalPlan,
            linkIndex: number - 1,
          ),
          AsanaDetailTwoColumnRow(
            label: 'Tasks and sub-tasks',
            labelMaxLines: 2,
            crossAxisAlignment: CrossAxisAlignment.start,
            labelTopPadding: 0,
            labelTrailing: _info(
              tooltip: 'What are these?',
              title: 'Tasks and sub-tasks',
              intro: 'The work this plan becomes. These are tasks and sub-tasks, not web addresses.',
              sections: const [
                (
                  'Already added',
                  'A task or sub-task already on this plan is not offered again.',
                ),
              ],
            ),
            child: AsanaAssigneeFieldValue(
              assignees: [
                for (final link in solution.links)
                  (
                    id: '${link.taskId ?? ''}|${link.subtaskId ?? ''}',
                    name: link.subtaskId == null
                        ? 'Task: ${link.label}'
                        : 'Sub-task: ${link.label}',
                  ),
              ],
              canEdit: editable,
              anchorLink: solution.linkAnchor,
              onePerLine: true,
              emptyPlaceholder: 'None',
              onOpenPicker: editable
                  ? (fieldContext) => _pickLinks(solution, fieldContext)
                  : null,
              onRemove: editable
                  ? (id) => setState(() {
                      solution.links.removeWhere(
                        (link) =>
                            '${link.taskId ?? ''}|${link.subtaskId ?? ''}' == id,
                      );
                    })
                  : null,
            ),
          ),
          _aiSuggestions(
            AsanaTaskAiFieldKey.proposalSolutionLinks,
            linkIndex: number - 1,
          ),
          AsanaDetailTwoColumnRow(
            label: 'Expected completion',
            labelMaxLines: 2,
            labelTrailing: _dateInfo('Expected completion'),
            child: AsanaDetailPlainValue(
              text: _dateLabel(proposalExpectedCompletion(solution.links)).isEmpty
                  ? '—'
                  : _dateLabel(proposalExpectedCompletion(solution.links)),
            ),
          ),
          AsanaDetailTwoColumnRow(
            label: 'Status',
            labelTrailing: _info(
              tooltip: 'What is this status?',
              title: 'Status',
              intro: 'Taken from the tasks and sub-tasks on this plan. Nobody chooses it. A paused or deleted task or sub-task cannot be added.',
              sections: const [
                ('Dash', 'No task or sub-task is added.'),
                (
                  'Incomplete',
                  'A task or sub-task is not completed. When more than one is added, one incomplete item makes the solution incomplete.',
                ),
                ('Completed', 'Every task and sub-task is completed.'),
              ],
            ),
            child: Builder(
              builder: (context) {
                final status = proposalSolutionStatus(solution.links);
                if (status == null) {
                  return const AsanaDetailPlainValue(text: '—');
                }
                return Align(
                  alignment: Alignment.centerLeft,
                  child: AsanaStatusChip(
                    status: status,
                    preserveFullLabel: true,
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _pickLinks(
    _SolutionDraft solution,
    BuildContext anchor,
  ) async {
    final rep = _raisedOnRepresentative?.trim() ?? '';
    if (rep.isEmpty) {
      await _tell(
        'Raised-on representative',
        'Choose a raised-on representative before linking work.',
      );
      return;
    }
    List<ProposalWorkProject> projects;
    try {
      projects = await DatabaseService.fetchProposalWorkTree(rep);
    } catch (e) {
      if (mounted) await _tell('Could not load tasks', e.toString());
      return;
    }
    if (!mounted || !anchor.mounted) return;
    final picked = await showProposalWorkPicker(
      anchorLink: solution.linkAnchor,
      anchorContext: anchor,
      projects: projects,
      takenTaskIds: {
        for (final link in solution.links)
          if ((link.subtaskId ?? '').isEmpty && (link.taskId ?? '').isNotEmpty)
            link.taskId!,
      },
      takenSubtaskIds: {
        for (final link in solution.links)
          if ((link.subtaskId ?? '').isNotEmpty) link.subtaskId!,
      },
    );
    if (picked == null || !mounted) return;
    final duplicate = solution.links.any((link) {
      if ((picked.subtaskId ?? '').isNotEmpty) {
        return link.subtaskId == picked.subtaskId;
      }
      return (link.subtaskId ?? '').isEmpty && link.taskId == picked.taskId;
    });
    if (duplicate) return;
    setState(() => solution.links = [...solution.links, picked]);
  }
}
