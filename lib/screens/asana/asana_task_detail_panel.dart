import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../app_state.dart';
import '../../commencement_status.dart';
import '../../config/dev_auth_context.dart';
import '../../config/postgrest_config.dart';
import '../../models/project_record.dart';
import '../../models/subproject_record.dart';
import '../../models/singular_comment.dart';
import '../../models/singular_subtask.dart';
import '../../models/staff_for_assignment.dart';
import '../../models/task.dart';
import '../../priority.dart';
import '../../services/attachment_upload_service.dart';
import '../../services/backend_api.dart';
import '../../services/database_service.dart';
import '../../utils/due_span_policy.dart';
import '../../utils/hierarchy_cascade.dart';
import '../../utils/hk_time.dart';
import '../../utils/holiday_date_picker.dart';
import '../../utils/singular_workflow_guards.dart';
import '../../utils/attachment_url_launch.dart';
import '../../utils/attachment_file_pick.dart';
import '../../utils/file_drop_region.dart';
import 'asana_assignee_field.dart';
import 'asana_project_filter.dart';
import 'asana_assignee_picker.dart';
import 'asana_attachment_draft_tile.dart';
import 'asana_attachment_menu.dart';
import 'asana_blocking_loading_overlay.dart';
import '../../widgets/task_list_card.dart';
import 'asana_task_ai_assistant.dart';
import '../asana_landing_screen.dart';
import 'asana_detail_subtask_list.dart';
import 'asana_detail_widgets.dart';
import 'asana_theme.dart';
import 'asana_filter_widgets.dart';
import 'asana_inline_image_widgets.dart';
import 'asana_recurrence.dart';
import 'asana_value_chips.dart';

class AsanaTaskDetailPanel extends StatefulWidget {
  const AsanaTaskDetailPanel({
    super.key,
    this.taskId,
    this.createMode = false,
    required this.palette,
    required this.onClose,
    this.refreshToken = 0,
    this.onPushCreateSubtask,
    this.onPushSubtask,
    this.onCreated,
    this.onChanged,
    this.initialProjectId,
    this.initialSubprojectId,
  }) : assert(createMode || taskId != null);

  final String? taskId;
  final bool createMode;
  final AsanaLandingPalette palette;
  final int refreshToken;
  final VoidCallback onClose;
  final VoidCallback? onChanged;
  final VoidCallback? onPushCreateSubtask;
  final void Function(String subtaskId)? onPushSubtask;
  final void Function(String taskId)? onCreated;
  final String? initialProjectId;
  final String? initialSubprojectId;

  @override
  State<AsanaTaskDetailPanel> createState() => _AsanaTaskDetailPanelState();
}

class _AttachmentDraft {
  _AttachmentDraft({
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

class _InlineImageDraft {
  _InlineImageDraft({
    required this.id,
    required this.entityType,
    required this.entityId,
    required this.bytes,
    required this.label,
    this.mimeType = 'image/*',
    this.sortOrder = 0,
  });

  final String id;
  final String entityType;
  final String entityId;
  final Uint8List bytes;
  final String label;
  final String mimeType;
  final int sortOrder;
}

class _AsanaTaskDetailPanelState extends State<AsanaTaskDetailPanel> {
  static const List<String> _complexityOptions = ['Low', 'Medium', 'High'];

  final _nameController = TextEditingController();
  final _descController = TextEditingController();
  final _reasonController = TextEditingController();
  final _commencementNoteController = TextEditingController();
  final _commentController = TextEditingController();
  bool _recurrenceExpanded = false;
  bool _recurrenceSeeded = false;
  AsanaRecurrenceDraft _recurrence = AsanaRecurrenceDraft.seeded();

  List<SingularSubtask> _subtasks = [];
  List<SingularCommentRowDisplay> _comments = [];
  final Map<String, TextEditingController> _postedCommentControllers = {};
  final Map<String, String> _postedCommentSavedText = {};
  String? _savingPostedCommentId;
  final List<_AttachmentDraft> _attachments = [];
  final Map<String, String> _savedFileAttachmentLabelsById = {};
  final Map<String, String> _savedUrlAttachmentLabelsById = {};
  List<InlineAttachmentRow> _descriptionInlineImages = [];
  Map<String, List<InlineAttachmentRow>> _commentInlineImages = {};
  final List<_InlineImageDraft> _pendingInlineImageAdds = [];
  final List<InlineAttachmentRow> _pendingInlineImageDeletes = [];

  bool _loadingExtras = true;
  bool _saving = false;
  String? _myStaffUuid;
  String? _myStaffLookupKey;

  int _localPriority = priorityStandard;
  String? _localComplexity;
  String _localCommencementStatus = commencementCommenced;
  DateTime? _startDate;
  DateTime? _dueDate;
  DateTime? _completionDate;
  String? _selectedProjectId;
  String? _selectedSubprojectId;
  List<ProjectRecord> _myProjects = [];

  Set<String> _holidaySkipYmd = {};
  DateTime _anchorCreateDate = HkTime.todayDateOnlyHk();
  final Set<String> _selectedAssigneeIds = {};
  String? _picAssigneeId;

  /// Null until the creator popup changes the signed-in person.
  Set<String>? _onBehalfCreatorIds;
  bool _creatorInactive = false;
  List<OfficeOptionRow> _pickerOffices = [];
  List<TeamOptionRow> _pickerTeams = [];
  List<StaffForAssignment> _pickerStaff = [];
  bool _assigneePickerLoading = false;
  String? _assigneePickerError;
  final ValueNotifier<AsanaAssigneePickerSnapshot> _assigneeSnapshot =
      ValueNotifier(const AsanaAssigneePickerSnapshot(loading: true));
  final LayerLink _projectAnchorLink = LayerLink();
  final LayerLink _subprojectAnchorLink = LayerLink();
  final LayerLink _assigneeAnchorLink = LayerLink();
  final LayerLink _creatorAnchorLink = LayerLink();
  final LayerLink _picAnchorLink = LayerLink();
  final LayerLink _priorityAnchorLink = LayerLink();
  final LayerLink _commencementAnchorLink = LayerLink();
  final LayerLink _complexityAnchorLink = LayerLink();
  final LayerLink _attachmentAddAnchorLink = LayerLink();

  /// Value-column width/left for anchored menus (assignee field row).
  final GlobalKey _detailPopupWidthAlignKey = GlobalKey();
  List<AsanaAnchoredOption<String>> _projectMenuOptions = [];
  int _anchoredPickerReopenBlockedUntilMs = 0;

  AsanaTaskAiController? _taskAi;
  AsanaTaskAiController? _commentAi;
  bool _taskAiCanSuggestAssignees = true;

  @override
  void initState() {
    super.initState();
    _bootstrap();
  }

  @override
  void didUpdateWidget(covariant AsanaTaskDetailPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.taskId != widget.taskId ||
        oldWidget.createMode != widget.createMode ||
        oldWidget.initialProjectId != widget.initialProjectId ||
        oldWidget.initialSubprojectId != widget.initialSubprojectId) {
      if (widget.createMode) {
        _resetCreateDraft();
      } else {
        _syncFromTask();
      }
      _bootstrap();
    } else if (oldWidget.refreshToken != widget.refreshToken) {
      final id = widget.taskId?.trim();
      if (id != null && id.isNotEmpty) {
        DatabaseService.invalidateSubtasksCacheForTask(id);
      }
      _loadSubtasks();
    }
  }

  @override
  void dispose() {
    AsanaBlockingLoadingOverlay.hideAll();
    _assigneeSnapshot.dispose();
    _nameController.dispose();
    _descController.dispose();
    _reasonController.dispose();
    _commencementNoteController.dispose();
    _commentController.dispose();
    _disposePostedCommentControllers();
    _taskAi?.dispose();
    _commentAi?.dispose();
    _clearAttachments();
    super.dispose();
  }

  void _setSaving(bool saving) {
    if (!mounted) return;
    if (_saving == saving) return;
    setState(() => _saving = saving);
    if (saving) {
      AsanaBlockingLoadingOverlay.show(context);
    } else {
      AsanaBlockingLoadingOverlay.hide();
    }
  }

  void _notifyChanged() => widget.onChanged?.call();

  Future<T?> _withBlockingLoading<T>(Future<T?> Function() action) async {
    if (!mounted) return null;
    AsanaBlockingLoadingOverlay.show(context);
    try {
      return await action();
    } finally {
      AsanaBlockingLoadingOverlay.hide();
    }
  }

  Future<void> _showInfo(String title, String content) {
    dismissAsanaCheckboxFilterPanels();
    AsanaBlockingLoadingOverlay.hideAll();
    return showAsanaInfoDialog(
      context: context,
      title: title,
      content: content,
      palette: widget.palette,
    );
  }

  Future<bool> _blockAdminReadOnlyWrite() async {
    if (!context.read<AppState>().adminViewMode) return false;
    await _showInfo('Admin View', 'Admin View is read-only.');
    return true;
  }

  Future<void> _removeAttachmentDraft(_AttachmentDraft e) async {
    if (await _blockAdminReadOnlyWrite()) return;
    final persistedId = e.id?.trim();
    if (persistedId != null &&
        persistedId.isNotEmpty &&
        !widget.createMode &&
        PostgrestConfig.isConfigured) {
      final isWebsiteLink = _draftShowsAsWebsiteLink(e);
      if (!isWebsiteLink) {
        final storageErr =
            await AttachmentUploadService.deleteUploadedObjectByUrl(
              e.urlController.text.trim(),
            );
        if (!mounted) return;
        if (storageErr != null) {
          await _showInfo('Could not remove uploaded file', storageErr);
          return;
        }
      }
      final err = isWebsiteLink
          ? await DatabaseService.deleteUrlAttachmentById(persistedId)
          : await DatabaseService.deleteFileAttachmentById(persistedId);
      if (!mounted) return;
      if (err != null) {
        await _showInfo('Could not remove attachment', err);
        return;
      }
    }
    setState(() {
      e.dispose();
      _attachments.remove(e);
    });
  }

  bool _draftShowsAsWebsiteLink(_AttachmentDraft e) {
    if (e.isPendingFile) return false;
    if (e.isWebsiteLink) return true;
    final url = e.urlController.text.trim();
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

  bool _attachmentDraftIsImage(_AttachmentDraft e) {
    final mime = e.mimeType?.toLowerCase().trim() ?? '';
    if (mime.startsWith('image/')) return true;
    final name = e.pendingFilename?.trim().isNotEmpty == true
        ? e.pendingFilename!.trim()
        : e.descController.text.trim();
    if (_attachmentMimeTypeFromName(name) != null) return true;
    final rawUrl = e.urlController.text.trim();
    final uri = Uri.tryParse(rawUrl);
    final urlPath = uri?.path;
    if (_attachmentMimeTypeFromName(urlPath) != null) return true;
    final storagePath =
        AttachmentUploadService.objectPathFromStorageDownloadUrl(rawUrl);
    return _attachmentMimeTypeFromName(storagePath) != null;
  }

  bool _shouldAttemptAttachmentImagePreview(_AttachmentDraft e) {
    if (_attachmentDraftIsImage(e)) return true;
    return !e.isPendingFile &&
        isUploadedFileAttachmentUrl(e.urlController.text.trim());
  }

  Future<void> _editAttachmentLink(
    BuildContext anchorContext,
    _AttachmentDraft e,
  ) async {
    if (await _blockAdminReadOnlyWrite()) return;
    if (!_canOpenAnchoredPicker || _saving) return;
    final widthAlignContext =
        _detailPopupWidthAlignKey.currentContext ?? anchorContext;
    final updated = await showAsanaAnchoredLinkEditor(
      anchorLink: _attachmentAddAnchorLink,
      anchorContext: anchorContext,
      widthAlignContext: widthAlignContext,
      initialUrl: e.urlController.text,
      initialDescription: e.descController.text,
      onClosed: _blockAnchoredPickerReopen,
    );
    if (!mounted || updated == null) return;
    setState(() {
      e.urlController.text = updated.url;
      e.descController.text = updated.description;
      e.isWebsiteLink = true;
    });
  }

  void _clearAttachments() {
    for (final a in _attachments) {
      a.dispose();
    }
    _attachments.clear();
  }

  void _clearInlineImageDrafts() {
    _pendingInlineImageAdds.clear();
    _pendingInlineImageDeletes.clear();
  }

  void _resetCreateDraft() {
    _nameController.clear();
    _descController.clear();
    _reasonController.clear();
    _commencementNoteController.clear();
    _commentController.clear();
    _recurrenceExpanded = false;
    _recurrenceSeeded = false;
    _recurrence = AsanaRecurrenceDraft.seeded();
    _clearInlineImageDrafts();
    _localPriority = priorityStandard;
    _localComplexity = null;
    _localCommencementStatus = commencementCommenced;
    final initialProjectId = widget.initialProjectId?.trim();
    _selectedProjectId = initialProjectId == null || initialProjectId.isEmpty
        ? null
        : initialProjectId;
    final initialSubprojectId = widget.initialSubprojectId?.trim();
    _selectedSubprojectId =
        initialSubprojectId == null || initialSubprojectId.isEmpty
        ? null
        : initialSubprojectId;
    _selectedAssigneeIds.clear();
    _picAssigneeId = null;
    _onBehalfCreatorIds = null;
    _subtasks = [];
    _comments = [];
    _disposePostedCommentControllers();
    _clearAttachments();
    final today = HkTime.todayDateOnlyHk();
    _anchorCreateDate = HkTime.firstBusinessDayOnOrAfter(
      today,
      _holidaySkipYmd,
    );
    _startDate = _anchorCreateDate;
    _dueDate = _defaultDueForPriority(_localPriority);
  }

  DateTime _defaultDueForPriority(int priority) {
    final days = priority == priorityUrgent ? 1 : 3;
    return HkTime.addBusinessDaysAfter(
      _anchorCreateDate,
      days,
      _holidaySkipYmd,
    );
  }

  Future<void> _loadCalendarHolidaysForCreate() async {
    Set<String> skip = {};
    if (PostgrestConfig.isConfigured) {
      try {
        final rows = await DatabaseService.fetchCalendarHolidaysBetween(
          kHolidayPickerWideFirstDate,
          kHolidayPickerWideLastDate,
        );
        skip = HkTime.holidaySkipYmdFromCalendarRows(rows);
      } catch (_) {}
    }
    if (!mounted) return;
    setState(() {
      _holidaySkipYmd = skip;
      _anchorCreateDate = HkTime.firstBusinessDayOnOrAfter(
        HkTime.todayDateOnlyHk(),
        _holidaySkipYmd,
      );
      _startDate = _anchorCreateDate;
      _dueDate = _defaultDueForPriority(_localPriority);
    });
  }

  void _publishAssigneeSnapshot() {
    _assigneeSnapshot.value = AsanaAssigneePickerSnapshot(
      loading: _assigneePickerLoading,
      offices: _pickerOffices,
      teams: _pickerTeamsForRole(),
      staff: List<StaffForAssignment>.from(_pickerStaff),
      projectStaff: _projectAssigneeStaff(),
      hasProjectTeam: _selectedProjectRecord() != null,
      error: _assigneePickerError,
    );
  }

  ProjectRecord? _selectedProjectRecord() {
    final id = _selectedProjectId?.trim();
    if (id == null || id.isEmpty) return null;
    for (final p in _myProjects) {
      if (p.id == id) return p;
    }
    return null;
  }

  List<StaffForAssignment> _projectAssigneeStaff() {
    final project = _selectedProjectRecord();
    if (project == null || project.assigneeStaffUuids.isEmpty) {
      return const [];
    }
    final allowed = project.assigneeStaffUuids.map((u) => u.trim()).toSet();
    return _pickerStaff
        .where(
          (s) =>
              allowed.contains(s.staffUuid?.trim()) ||
              allowed.contains(s.assigneeId.trim()),
        )
        .toList();
  }

  Future<void> _loadAssigneePicker() async {
    if (!PostgrestConfig.isConfigured) {
      _assigneePickerLoading = false;
      _assigneePickerError = 'Database not configured';
      _pickerOffices = [];
      _pickerTeams = [];
      _pickerStaff = [];
      _publishAssigneeSnapshot();
      if (mounted) setState(() {});
      return;
    }
    _assigneePickerLoading = true;
    _assigneePickerError = null;
    _publishAssigneeSnapshot();
    if (mounted) setState(() {});
    try {
      final state = context.read<AppState>();
      final data = DatabaseService.scopeAssigneePickerToSameBossOffice(
        await DatabaseService.fetchStaffAssigneePickerData(),
        viewerAppId: state.effectiveStaffAppId,
        viewerStaffUuid: state.effectiveStaffUuid,
      );
      if (!mounted) return;
      _assigneePickerLoading = false;
      _pickerOffices = data.offices;
      _pickerTeams = data.teams;
      _pickerStaff = data.staff;
      _assigneePickerError = null;
      _publishAssigneeSnapshot();
      setState(() {});
    } catch (e) {
      if (!mounted) return;
      _assigneePickerLoading = false;
      _assigneePickerError = e.toString();
      _pickerOffices = [];
      _pickerTeams = [];
      _pickerStaff = [];
      _publishAssigneeSnapshot();
      setState(() {});
    }
  }

  List<TeamOptionRow> _pickerTeamsForRole() {
    final teamIds = _pickerStaff
        .map((s) => s.teamId)
        .whereType<String>()
        .where((t) => t.isNotEmpty)
        .toSet();
    if (teamIds.isEmpty) return List<TeamOptionRow>.from(_pickerTeams);
    return _pickerTeams.where((t) => teamIds.contains(t.teamId)).toList();
  }

  void _syncPicAfterAssigneesChange() {}

  String _labelForAssigneeId(String id, AppState state) {
    for (final s in _pickerStaff) {
      if (s.assigneeId == id) return s.name;
    }
    final named = state.assigneeById(id)?.name?.trim();
    if (named != null && named.isNotEmpty) return named;
    if (!widget.createMode) {
      final task = state.taskById(widget.taskId ?? '');
      final key = task?.createByAssigneeKey?.trim();
      final creatorName = task?.createByStaffName?.trim();
      if (key == id && creatorName != null && creatorName.isNotEmpty) {
        return creatorName;
      }
    }
    return id;
  }

  bool get _canOpenAnchoredPicker =>
      DateTime.now().millisecondsSinceEpoch >
      _anchoredPickerReopenBlockedUntilMs;

  void _blockAnchoredPickerReopen() {
    _anchoredPickerReopenBlockedUntilMs =
        DateTime.now().millisecondsSinceEpoch + 400;
  }

  void _rebuildProjectMenuOptions() {
    _projectMenuOptions = [
      const AsanaAnchoredOption(value: '', label: '— No project —'),
      ..._myProjects.map(
        (p) => AsanaAnchoredOption(
          value: p.id,
          label: p.name.trim().isEmpty ? p.id : p.name.trim(),
        ),
      ),
    ];
  }

  List<({String id, String name})> _assigneeRowsForDisplay(AppState state) {
    final hiddenPic = _picAssigneeId?.trim();
    final rows =
        _selectedAssigneeIds
            .where((id) => hiddenPic == null || id.trim() != hiddenPic)
            .map((id) => (id: id, name: _labelForAssigneeId(id, state)))
            .toList()
          ..sort((a, b) => a.name.compareTo(b.name));
    return rows;
  }

  Set<String> _visibleAssigneeIdsForPicker() {
    final hiddenPic = _picAssigneeId?.trim();
    return _selectedAssigneeIds
        .where((id) => hiddenPic == null || id.trim() != hiddenPic)
        .toSet();
  }

  List<String> _effectiveAssigneeIdsForSave({Set<String>? visibleIds}) {
    final ids = <String>{};
    for (final raw in visibleIds ?? _selectedAssigneeIds) {
      final id = raw.trim();
      if (id.isNotEmpty) ids.add(id);
    }
    final pic = _picAssigneeId?.trim();
    if (pic != null && pic.isNotEmpty) ids.add(pic);
    return ids.toList();
  }

  void _removeAssignee(String assigneeId) {
    final state = context.read<AppState>();
    final task = widget.createMode ? null : state.taskById(widget.taskId ?? '');
    if (_picSelfLockApplies(state, task) &&
        _matchesCurrentStaffKey(state, assigneeId)) {
      _showInfo(
        'PIC cannot remove themselves',
        'As PIC, you must remain both an assignee and the PIC.',
      );
      return;
    }
    setState(() {
      _selectedAssigneeIds.remove(assigneeId);
      _syncPicAfterAssigneesChange();
    });
  }

  Set<String> _creatorIds(AppState state) {
    if (!state.directorOrAbove || _onBehalfCreatorIds == null) {
      final self = state.userStaffAppId?.trim();
      if (self == null || self.isEmpty) return {};
      return {self};
    }
    return _onBehalfCreatorIds!;
  }

  List<({String id, String name})> _creatorRows(AppState state) {
    final ids = _creatorIds(state);
    if (ids.isEmpty) return const [];
    final id = asanaOneCreatorId(
          picked: ids,
          current: const {},
          fallback: state.userStaffAppId,
        ) ??
        ids.first;
    return [(id: id, name: _labelForAssigneeId(id, state))];
  }

  Future<void> _pickCreator(BuildContext anchorContext) async {
    if (!_canOpenAnchoredPicker) return;
    if (_assigneePickerLoading || !_assigneeSnapshot.value.hasData) {
      await _loadAssigneePicker();
    }
    if (!mounted) return;
    if (!_assigneeSnapshot.value.hasData) {
      final err = _assigneePickerError?.trim();
      await _showInfo(
        'Could not load teammates',
        err != null && err.isNotEmpty ? err : 'Please try again in a moment.',
      );
      return;
    }
    final state = context.read<AppState>();
    final creatorId = asanaOneCreatorId(
      picked: _creatorIds(state),
      current: const {},
      fallback: state.userStaffAppId,
    );
    await showAsanaAssigneePicker(
      anchorLink: _creatorAnchorLink,
      anchorContext: anchorContext,
      snapshot: _assigneeSnapshot,
      selectedIds: {if (creatorId != null) creatorId},
      singleSelect: true,
      whenClosed: _blockAnchoredPickerReopen,
      onSelectionChanged: (s) {
        if (!mounted) return;
        final next = asanaOneCreatorId(
          picked: s,
          current: _creatorIds(state),
          fallback: state.userStaffAppId,
        );
        if (next == null) return;
        setState(() => _onBehalfCreatorIds = {next});
      },
    );
    if (!mounted || widget.createMode || !_creatorInactive) return;
    await _commitInactiveCreator(state);
  }

  Future<void> _pickAssignees(BuildContext anchorContext) async {
    if (!_canOpenAnchoredPicker) return;
    if (_assigneePickerLoading || !_assigneeSnapshot.value.hasData) {
      await _loadAssigneePicker();
    }
    if (!mounted) return;
    if (!_assigneeSnapshot.value.hasData) {
      final err = _assigneePickerError?.trim();
      await _showInfo(
        'Could not load teammates',
        err != null && err.isNotEmpty ? err : 'Please try again in a moment.',
      );
      return;
    }
    await showAsanaAssigneePicker(
      anchorLink: _assigneeAnchorLink,
      anchorContext: anchorContext,
      snapshot: _assigneeSnapshot,
      selectedIds: _visibleAssigneeIdsForPicker(),
      whenClosed: _blockAnchoredPickerReopen,
      onSelectionChanged: (s) {
        if (!mounted) return;
        final state = context.read<AppState>();
        final task = widget.createMode
            ? null
            : state.taskById(widget.taskId ?? '');
        if (_picSelfLockApplies(state, task) &&
            !_effectiveAssigneeIdsForSave(
              visibleIds: s,
            ).any((id) => _matchesCurrentStaffKey(state, id))) {
          _showInfo(
            'PIC cannot remove themselves',
            'As PIC, you must remain both an assignee and the PIC.',
          );
          return;
        }
        setState(() {
          _selectedAssigneeIds
            ..clear()
            ..addAll(_effectiveAssigneeIdsForSave(visibleIds: s));
          _syncPicAfterAssigneesChange();
        });
      },
    );
  }

  Future<void> _pickPic(BuildContext anchorContext, AppState state) async {
    if (!_canOpenAnchoredPicker) return;
    if (_assigneePickerLoading || !_assigneeSnapshot.value.hasData) {
      await _loadAssigneePicker();
    }
    if (!mounted) return;
    if (!_assigneeSnapshot.value.hasData) {
      final err = _assigneePickerError?.trim();
      await _showInfo(
        'Could not load teammates',
        err != null && err.isNotEmpty ? err : 'Please try again in a moment.',
      );
      return;
    }
    await showAsanaAssigneePicker(
      anchorLink: _picAnchorLink,
      anchorContext: anchorContext,
      snapshot: _assigneeSnapshot,
      selectedIds: {
        if (_picAssigneeId?.trim().isNotEmpty == true) _picAssigneeId!.trim(),
      },
      singleSelect: true,
      whenClosed: _blockAnchoredPickerReopen,
      onSelectionChanged: (ids) {
        if (!mounted) return;
        final choice = ids.isEmpty ? null : ids.first;
        setState(() {
          final previousPic = _picAssigneeId?.trim();
          if (previousPic != null && previousPic.isNotEmpty) {
            _selectedAssigneeIds.remove(previousPic);
          }
          _picAssigneeId = choice;
          if (choice != null && choice.isNotEmpty) {
            _selectedAssigneeIds.add(choice);
          }
        });
      },
    );
  }

  List<String> _picMenuAssigneeIds(AppState state) {
    final projectPicKeys =
        _selectedProjectRecord()?.picStaffUuids
            .map((u) => u.trim())
            .where((u) => u.isNotEmpty)
            .toSet() ??
        const <String>{};
    final ids = _pickerStaff
        .map((s) => s.assigneeId.trim())
        .where((id) => id.isNotEmpty)
        .toSet()
        .toList();
    final currentPic = _picAssigneeId?.trim();
    if (currentPic != null &&
        currentPic.isNotEmpty &&
        !ids.contains(currentPic)) {
      ids.add(currentPic);
    }
    ids.sort((a, b) {
      final aProjectPic = _staffKeyMatchesProjectKeys(a, projectPicKeys);
      final bProjectPic = _staffKeyMatchesProjectKeys(b, projectPicKeys);
      if (aProjectPic != bProjectPic) return aProjectPic ? -1 : 1;
      return _labelForAssigneeId(
        a,
        state,
      ).compareTo(_labelForAssigneeId(b, state));
    });
    return ids;
  }

  bool _staffKeyMatchesProjectKeys(String staffKey, Set<String> projectKeys) {
    final key = staffKey.trim();
    if (key.isEmpty || projectKeys.isEmpty) return false;
    if (projectKeys.contains(key)) return true;
    for (final staff in _pickerStaff) {
      if (staff.assigneeId.trim() == key) {
        final uuid = staff.staffUuid?.trim();
        return uuid != null && projectKeys.contains(uuid);
      }
    }
    return false;
  }

  Future<void> _bootstrap() async {
    setState(() => _loadingExtras = true);
    if (widget.createMode) {
      _resetCreateDraft();
    } else {
      _syncFromTask();
    }
    final state = context.read<AppState>();
    await state.refreshDirectorOrAbove();
    if (!mounted) return;
    final lk = state.userStaffAppId?.trim();
    if (lk != null && lk.isNotEmpty) {
      _myStaffLookupKey = lk;
      _myStaffUuid = await DatabaseService.staffRowIdForAssigneeKey(lk);
    }
    final loads = <Future<void>>[_loadProjectsIfCreator()];
    if (widget.createMode) {
      loads.add(_loadCalendarHolidaysForCreate());
      loads.add(_loadAssigneePicker());
    } else {
      loads.addAll([
        _loadSubtasks(),
        _loadComments(),
        _loadAttachments(),
        _loadTaskDescriptionInlineImages(),
      ]);
      loads.add(_loadAssigneePicker());
    }
    await Future.wait(loads);
    if (!widget.createMode && mounted) {
      await _loadInactiveCreator(context.read<AppState>());
    }
    if (mounted) setState(() => _loadingExtras = false);
  }

  void _syncFromTask() {
    final id = widget.taskId;
    if (id == null) return;
    final task = context.read<AppState>().taskById(id);
    if (task == null) return;
    _nameController.text = task.name;
    _descController.text = stripInlineImageMarkers(task.description);
    _reasonController.text = task.changeDueReason ?? '';
    _commencementNoteController.text = task.commencementNote ?? '';
    _localPriority = task.priority;
    _localComplexity = task.complexity;
    _localCommencementStatus = normalizeCommencementStatus(
      task.commencementStatus,
    );
    _startDate = task.startDate;
    _dueDate = task.endDate;
    _completionDate = task.completionDate;
    _selectedProjectId = task.projectId;
    _selectedSubprojectId = task.subprojectId;
    _selectedAssigneeIds
      ..clear()
      ..addAll(task.assigneeIds);
    final pic = task.pic?.trim() ?? '';
    _picAssigneeId = pic.isEmpty ? null : pic;
    _onBehalfCreatorIds = null;
    _creatorInactive = false;
    _syncPicAfterAssigneesChange();
  }

  Future<void> _loadInactiveCreator(AppState state) async {
    if (widget.createMode || state.adminViewMode || !state.directorOrAbove) {
      if (mounted) setState(() => _creatorInactive = false);
      return;
    }
    final task = state.taskById(widget.taskId ?? '');
    if (task == null) {
      if (mounted) setState(() => _creatorInactive = false);
      return;
    }
    final key = task.createByAssigneeKey;
    final inactive = await DatabaseService.staffRecordIsInactive(key);
    if (!mounted) return;
    setState(() {
      _creatorInactive = inactive;
      if (inactive) {
        final trimmed = key?.trim() ?? '';
        if (trimmed.isNotEmpty) _onBehalfCreatorIds = {trimmed};
      }
    });
  }

  Future<void> _commitInactiveCreator(AppState state) async {
    if (widget.createMode || !_creatorInactive || state.adminViewMode) return;
    final taskId = widget.taskId?.trim() ?? '';
    if (taskId.isEmpty) return;
    final chosen = _creatorRows(state);
    if (chosen.isEmpty) return;
    final by = state.userStaffAppId?.trim() ?? '';
    if (by.isEmpty) return;
    final err = await DatabaseService.reassignInactiveCreator(
      table: 'task',
      rowId: taskId,
      creatorStaffLookupKey: chosen.single.id,
      reassignedByStaffLookupKey: by,
    );
    if (!mounted) return;
    if (err != null) {
      await _showInfo('Could not change creator', err);
      await _loadInactiveCreator(state);
      return;
    }
    final task = state.taskById(taskId);
    final newId = await DatabaseService.resolveStaffRowIdForAssigneeKey(
      chosen.single.id,
    );
    if (!mounted) return;
    if (task != null && newId != null && newId.isNotEmpty) {
      state.replaceTask(
        task.copyWith(
          createByStaffName: chosen.single.name,
          createByAssigneeKey: newId,
        ),
      );
    }
    _notifyChanged();
    await _loadInactiveCreator(context.read<AppState>());
  }

  Future<void> _loadSubtasks() async {
    final id = widget.taskId;
    if (id == null || !PostgrestConfig.isConfigured) return;
    try {
      final state = context.read<AppState>();
      final task = state.taskById(id);
      final list = await DatabaseService.fetchSubtasksForTaskIncludingDeleted(
        id,
      );
      final visible = list
          .where((s) => _childSubtaskStatusRank(state, task, s) < 2)
          .toList();
      _sortChildSubtasksForDetail(state, task, visible);
      if (mounted) setState(() => _subtasks = visible);
    } catch (_) {}
  }

  void _sortChildSubtasksForDetail(
    AppState state,
    Task? parentTask,
    List<SingularSubtask> list,
  ) {
    list.sort((a, b) {
      final status = _childSubtaskStatusRank(
        state,
        parentTask,
        a,
      ).compareTo(_childSubtaskStatusRank(state, parentTask, b));
      if (status != 0) return status;
      final due = _compareNullableDueDates(a.dueDate, b.dueDate);
      if (due != 0) return due;
      return a.subtaskName.toLowerCase().compareTo(b.subtaskName.toLowerCase());
    });
  }

  int _childSubtaskStatusRank(
    AppState state,
    Task? parentTask,
    SingularSubtask subtask,
  ) {
    if (subtask.isDeleted) return 3;
    if (parentTask != null && _taskEffectivelyPaused(state, parentTask)) {
      return 2;
    }
    if (subtask.isPaused) return 2;
    final status = subtask.status.trim().toLowerCase();
    if (status == 'completed' || status == 'complete') return 1;
    return 0;
  }

  int _compareNullableDueDates(DateTime? a, DateTime? b) {
    if (a == null && b == null) return 0;
    if (a == null) return 1;
    if (b == null) return -1;
    return DateUtils.dateOnly(a).compareTo(DateUtils.dateOnly(b));
  }

  Future<void> _loadComments() async {
    final id = widget.taskId;
    if (id == null || !PostgrestConfig.isConfigured) return;
    try {
      final list = await DatabaseService.fetchSingularCommentsForTask(id);
      if (mounted) {
        setState(() {
          _comments = list;
          _syncPostedCommentControllers();
        });
      }
      await _loadCommentInlineImages(list);
    } catch (_) {}
  }

  Future<void> _loadTaskDescriptionInlineImages() async {
    final id = widget.taskId;
    if (id == null || !PostgrestConfig.isConfigured) return;
    final list = await DatabaseService.fetchInlineAttachments(
      entityType: 'task_description',
      entityId: id,
    );
    if (mounted) setState(() => _descriptionInlineImages = list);
  }

  Future<void> _loadCommentInlineImages(
    List<SingularCommentRowDisplay> comments,
  ) async {
    if (!PostgrestConfig.isConfigured || comments.isEmpty) return;
    final next = <String, List<InlineAttachmentRow>>{};
    for (final c in comments) {
      final list = await DatabaseService.fetchInlineAttachments(
        entityType: 'task_comment',
        entityId: c.id,
      );
      if (list.isNotEmpty) next[c.id] = list;
    }
    if (mounted) setState(() => _commentInlineImages = next);
  }

  void _disposePostedCommentControllers() {
    for (final c in _postedCommentControllers.values) {
      c.dispose();
    }
    _postedCommentControllers.clear();
    _postedCommentSavedText.clear();
  }

  void _syncPostedCommentControllers() {
    final ids = _comments.map((c) => c.id).toSet();
    for (final id in _postedCommentControllers.keys.toList()) {
      if (!ids.contains(id)) {
        _postedCommentControllers[id]!.dispose();
        _postedCommentControllers.remove(id);
        _postedCommentSavedText.remove(id);
      }
    }
    for (final c in _comments) {
      if (!_postedCommentControllers.containsKey(c.id)) {
        _postedCommentControllers[c.id] = TextEditingController(
          text: stripInlineImageMarkers(c.description),
        );
        _postedCommentSavedText[c.id] = stripInlineImageMarkers(c.description);
      } else {
        final ctrl = _postedCommentControllers[c.id]!;
        final saved = _postedCommentSavedText[c.id] ?? '';
        final cleaned = stripInlineImageMarkers(c.description);
        if (ctrl.text == saved && ctrl.text != cleaned) {
          ctrl.text = cleaned;
          _postedCommentSavedText[c.id] = cleaned;
        }
      }
    }
  }

  Future<void> _savePostedCommentOnBlur(SingularCommentRowDisplay c) async {
    if (await _blockAdminReadOnlyWrite()) return;
    if (_savingPostedCommentId == c.id) return;
    final ctrl = _postedCommentControllers[c.id];
    if (ctrl == null) return;

    final newBody = stripInlineImageMarkers(ctrl.text);
    final saved = stripInlineImageMarkers(
      _postedCommentSavedText[c.id] ?? c.description,
    );
    if (newBody == saved) return;

    if (newBody.isEmpty) {
      ctrl.text = saved;
      await _showInfo('Comment required', 'Comment cannot be empty.');
      return;
    }

    final state = context.read<AppState>();
    _savingPostedCommentId = c.id;
    final err = await DatabaseService.updateSingularCommentRow(
      commentId: c.id,
      description: newBody,
      updaterStaffLookupKey: state.userStaffAppId,
    );
    _savingPostedCommentId = null;
    if (!mounted) return;
    if (err != null) {
      ctrl.text = saved;
      await _showInfo('Could not update comment', err);
      return;
    }
    _postedCommentSavedText[c.id] = newBody;
    await _loadComments();
  }

  bool _hasDirtyPostedComments() {
    for (final c in _comments) {
      if (!_isOwnComment(c)) continue;
      final ctrl = _postedCommentControllers[c.id];
      if (ctrl == null) continue;
      final newBody = stripInlineImageMarkers(ctrl.text);
      final saved = stripInlineImageMarkers(
        _postedCommentSavedText[c.id] ?? c.description,
      );
      if (newBody != saved) return true;
    }
    return false;
  }

  Future<bool> _saveDirtyPostedComments(AppState state) async {
    if (await _blockAdminReadOnlyWrite()) return false;
    for (final c in _comments) {
      if (!_isOwnComment(c)) continue;
      final ctrl = _postedCommentControllers[c.id];
      if (ctrl == null) continue;

      final newBody = stripInlineImageMarkers(ctrl.text);
      final saved = stripInlineImageMarkers(
        _postedCommentSavedText[c.id] ?? c.description,
      );
      if (newBody == saved) continue;

      if (newBody.isEmpty) {
        ctrl.text = saved;
        await _showInfo('Comment required', 'Comment cannot be empty.');
        return false;
      }

      _savingPostedCommentId = c.id;
      final err = await DatabaseService.updateSingularCommentRow(
        commentId: c.id,
        description: newBody,
        updaterStaffLookupKey: state.userStaffAppId,
      );
      _savingPostedCommentId = null;
      if (!mounted) return false;
      if (err != null) {
        ctrl.text = saved;
        await _showInfo('Could not update comment', err);
        return false;
      }
      _postedCommentSavedText[c.id] = newBody;
    }
    return true;
  }

  Future<void> _deletePostedComment(SingularCommentRowDisplay c) async {
    if (await _blockAdminReadOnlyWrite()) return;
    if (!_isOwnComment(c) || _saving) return;
    final ok = await showAsanaConfirmDialog(
      context: context,
      title: 'Remove comment',
      content: 'Remove this comment?',
      confirmText: 'Remove',
      isDestructive: true,
      palette: widget.palette,
    );
    if (ok != true || !mounted) return;
    final state = context.read<AppState>();
    _setSaving(true);
    AsanaBlockingLoadingOverlay.show(context);
    try {
      final err = await DatabaseService.softDeleteSingularCommentRow(
        commentId: c.id,
        updaterStaffLookupKey: state.userStaffAppId,
      );
      if (err != null && mounted) {
        await _showInfo('Could not remove comment', err);
        return;
      }
      _postedCommentControllers.remove(c.id)?.dispose();
      _postedCommentSavedText.remove(c.id);
      await _loadComments();
    } finally {
      AsanaBlockingLoadingOverlay.hide();
      if (mounted) _setSaving(false);
    }
  }

  Future<void> _loadAttachments() async {
    final id = widget.taskId;
    if (id == null || !PostgrestConfig.isConfigured) return;
    try {
      final files = await DatabaseService.fetchFileAttachments(
        entityType: 'task',
        entityId: id,
      );
      final urls = await DatabaseService.fetchUrlAttachments(
        entityType: 'task',
        entityId: id,
      );
      if (!mounted) return;
      setState(() {
        _clearAttachments();
        _savedFileAttachmentLabelsById.clear();
        _savedUrlAttachmentLabelsById.clear();
        for (final r in files) {
          final label = (r.description?.trim().isNotEmpty == true)
              ? r.description!
              : (r.filename ?? '');
          if (r.id.trim().isNotEmpty) {
            _savedFileAttachmentLabelsById[r.id] = label.trim();
          }
          _attachments.add(
            _AttachmentDraft(
              id: r.id,
              url: r.url,
              desc: label,
              mimeType: r.mimeType,
              isWebsiteLink: false,
            ),
          );
        }
        for (final r in urls) {
          if (r.id.trim().isNotEmpty) {
            _savedUrlAttachmentLabelsById[r.id] = r.label.trim();
          }
          _attachments.add(
            _AttachmentDraft(
              id: r.id,
              url: r.url,
              desc: r.label,
              isWebsiteLink: true,
            ),
          );
        }
      });
    } catch (_) {}
  }

  Future<void> _loadProjectsIfCreator() async {
    final state = context.read<AppState>();
    final task = widget.createMode ? null : state.taskById(widget.taskId ?? '');
    final canEditProject =
        widget.createMode ||
        (task != null && (_isCreator(state, task) || _isPic(state, task)));
    final currentProjectId = task?.projectId?.trim();
    if (!canEditProject &&
        (currentProjectId == null || currentProjectId.isEmpty)) {
      return;
    }
    final me = _myStaffUuid;
    if (canEditProject && (me == null || me.isEmpty)) return;
    if (!PostgrestConfig.isConfigured) return;
    try {
      final all = canEditProject
          ? await DatabaseService.fetchAllProjects()
          : <ProjectRecord>[];
      bool eligible(ProjectRecord p) {
        final s = p.status.trim();
        return s == 'Not started' || s == 'In progress';
      }

      final appId = state.userStaffAppId;
      bool canLink(ProjectRecord p) {
        if (p.staffMayLinkTasks(me!)) return true;
        if (p.isInvolvedStaff(staffUuid: me, staffAppId: appId)) return true;
        for (final sp in state.subprojectsForProject(p.id)) {
          if (sp.isInvolvedStaff(staffUuid: me, staffAppId: appId)) return true;
        }
        return false;
      }

      final linkable = canEditProject
          ? all.where(canLink).where(eligible).toList()
          : <ProjectRecord>[];
      final pid = currentProjectId;
      if (pid != null && pid.isNotEmpty && !linkable.any((p) => p.id == pid)) {
        final extra = await DatabaseService.fetchProjectById(pid);
        if (extra != null) linkable.add(extra);
      }
      linkable.sort(
        (a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
      );
      if (mounted) {
        setState(() {
          _myProjects = linkable;
          _rebuildProjectMenuOptions();
        });
        _publishAssigneeSnapshot();
      }
    } catch (_) {}
  }

  static bool _uuidEquals(String? a, String? b) {
    final x = a?.trim().toLowerCase() ?? '';
    final y = b?.trim().toLowerCase() ?? '';
    if (x.isEmpty || y.isEmpty) return false;
    return x == y;
  }

  bool _staffKeyIsCurrentUser(AppState state, String? staffKey) {
    final key = staffKey?.trim();
    if (key == null || key.isEmpty) return false;
    final keyLower = key.toLowerCase();
    final mine = <String>{
      if ((state.effectiveStaffAppId ?? state.userStaffAppId)?.trim().isNotEmpty ==
          true)
        (state.effectiveStaffAppId ?? state.userStaffAppId)!.trim(),
      if ((state.effectiveStaffUuid ?? state.userStaffId)?.trim().isNotEmpty ==
          true)
        (state.effectiveStaffUuid ?? state.userStaffId)!.trim(),
      if (_myStaffUuid?.trim().isNotEmpty == true) _myStaffUuid!.trim(),
    };
    for (final candidate in mine) {
      if (candidate.toLowerCase() == keyLower) return true;
    }
    return false;
  }

  bool _isCreator(AppState state, Task task) {
    return _staffKeyIsCurrentUser(state, task.createByAssigneeKey);
  }

  bool _isTaskAssignee(AppState state, Task task) {
    return task.assigneeIds.any((id) => _staffKeyIsCurrentUser(state, id));
  }

  bool _isPic(AppState state, Task task) {
    return state.superAdminActsAsPic ||
        _staffKeyIsCurrentUser(state, task.pic);
  }

  bool _matchesCurrentStaffKey(AppState state, String? staffKey) {
    return _staffKeyIsCurrentUser(state, staffKey);
  }

  bool _picSelfLockApplies(AppState state, Task? task) {
    if (task == null || widget.createMode) return false;
    return _staffKeyIsCurrentUser(state, task.pic) && !_isCreator(state, task);
  }

  Future<bool> _validatePicSelfLock() async {
    final state = context.read<AppState>();
    final task = widget.createMode ? null : state.taskById(widget.taskId ?? '');
    if (!_picSelfLockApplies(state, task)) return true;
    final selfInAssignees = _effectiveAssigneeIdsForSave().any(
      (id) => _matchesCurrentStaffKey(state, id),
    );
    final selfIsPic = _matchesCurrentStaffKey(state, _picAssigneeId);
    if (selfInAssignees && selfIsPic) return true;
    await _showInfo(
      'PIC cannot remove themselves',
      'As PIC, you must remain both an assignee and the PIC.',
    );
    return false;
  }

  bool _taskDeleted(Task task) =>
      (task.dbStatus ?? '').trim().toLowerCase() == 'deleted';

  bool _taskPaused(Task task) => task.isPaused;

  bool _taskProjectPaused(AppState state, Task task) {
    final projectId = task.projectId?.trim();
    if (projectId == null || projectId.isEmpty) return false;
    for (final project in state.projects) {
      if (project.id == projectId) return project.isPaused;
    }
    for (final project in _myProjects) {
      if (project.id == projectId) return project.isPaused;
    }
    return false;
  }

  bool _taskSubprojectPaused(AppState state, Task task) {
    final sid = (task.subprojectId ?? _selectedSubprojectId)?.trim();
    if (sid == null || sid.isEmpty) return false;
    return state.subprojectById(sid)?.isPaused ?? false;
  }

  bool _taskEffectivelyPaused(AppState state, Task task) =>
      _taskPaused(task) ||
      _taskProjectPaused(state, task) ||
      _taskSubprojectPaused(state, task);

  String _taskDisplayStatus(AppState state, Task task) =>
      _taskEffectivelyPaused(state, task)
      ? 'Paused'
      : TaskListCard.statusLabel(task);

  bool _taskCompleted(Task task) {
    final s = (task.dbStatus ?? '').trim().toLowerCase();
    return s == 'completed' ||
        s == 'complete' ||
        task.status == TaskStatus.done;
  }

  bool _canEditMetadata(AppState state, Task task) =>
      (_isCreator(state, task) || _isPic(state, task)) && !_taskDeleted(task);

  bool _isProjectInvolved(AppState state, ProjectRecord? project) {
    if (project == null) return false;
    return project.isInvolvedStaff(
      staffUuid: state.effectiveStaffUuid ?? _myStaffUuid,
      staffAppId: state.effectiveStaffAppId ?? state.userStaffAppId,
    );
  }

  bool _isSubprojectInvolved(AppState state, SubprojectRecord? subproject) {
    if (subproject == null) return false;
    return subproject.isInvolvedStaff(
      staffUuid: state.effectiveStaffUuid ?? _myStaffUuid,
      staffAppId: state.effectiveStaffAppId ?? state.userStaffAppId,
    );
  }

  ProjectRecord? _projectFor(AppState state, String? projectId) {
    final pid = projectId?.trim();
    if (pid == null || pid.isEmpty) return null;
    final fromState = state.projectById(pid);
    if (fromState != null) return fromState;
    for (final p in _myProjects) {
      if (p.id == pid) return p;
    }
    return null;
  }

  bool _canCreateTaskInSelectedScope(AppState state) {
    if (state.superAdminActsAsPic) return true;
    final pid = _selectedProjectId?.trim();
    if (pid == null || pid.isEmpty) return true;
    final project = _projectFor(state, pid);
    final sid = _selectedSubprojectId?.trim();
    if (sid == null || sid.isEmpty) {
      return _isProjectInvolved(state, project);
    }
    return _isProjectInvolved(state, project) ||
        _isSubprojectInvolved(state, state.subprojectById(sid));
  }

  bool _canCreateSubtask(AppState state, Task task) {
    if (_taskDeleted(task)) return false;
    if (_isCreator(state, task) ||
        _isTaskAssignee(state, task) ||
        _isPic(state, task)) {
      return true;
    }
    return _isProjectInvolved(state, _projectFor(state, task.projectId)) ||
        _isSubprojectInvolved(state, state.subprojectById(task.subprojectId));
  }

  bool _canWriteComments(AppState state, Task task) =>
      (_isCreator(state, task) || _isTaskAssignee(state, task)) &&
      !_taskDeleted(task);

  bool _canEditAttachments(AppState state, Task task) =>
      !_taskDeleted(task) && (_isCreator(state, task) || _isPic(state, task));

  String _nameFor(AppState state, String? key) {
    final k = key?.trim();
    if (k == null || k.isEmpty) return '';
    return state.assigneeById(k)?.name ?? k;
  }

  String _formatDate(DateTime? d) {
    if (d == null) return '';
    return HkTime.formatInstantAsHk(d, 'MMM d, yyyy');
  }

  String _formatDateTime(DateTime? d) {
    if (d == null) return '';
    return HkTime.formatInstantAsHk(d, 'MMM d, yyyy HH:mm');
  }

  String _formatCompletionDateTime(DateTime? d) {
    if (d == null) return '—';
    return HkTime.formatInstantAsHk(d, 'MMM d, yyyy HH:mm:ss');
  }

  Future<void> _pickCompletionDate(
    BuildContext anchorContext,
    Task task,
  ) async {
    if (await _blockAdminReadOnlyWrite()) return;
    final state = context.read<AppState>();
    if (!_isCreator(state, task) ||
        !_taskCompleted(task) ||
        _taskDeleted(task) ||
        _saving) {
      return;
    }
    final picked = await showAsanaAnchoredDateThenTimePicker(
      anchorContext: anchorContext,
      initialUtc: _completionDate ?? task.completionDate,
      dateHelpText: 'Select completion date',
      timeHelpText: 'Select completion time',
    );
    if (picked == null || !mounted) return;
    setState(() => _completionDate = picked);
  }

  DateTime? _completionDateOverrideToSave(DateTime? original) {
    if (_completionDate == null) return null;
    if (original == null) return _completionDate;
    final next = _completionDate!.toUtc();
    final prev = original.toUtc();
    if (next.year == prev.year &&
        next.month == prev.month &&
        next.day == prev.day &&
        next.hour == prev.hour &&
        next.minute == prev.minute &&
        next.second == prev.second) {
      return null;
    }
    return _completionDate;
  }

  void _showEmailWarning(String label, String error) {
    debugPrint('$label: $error');
    AsanaBlockingLoadingOverlay.hide();
    if (!mounted) return;
    if (error.toLowerCase().contains('can send assignment emails')) return;
    _showInfo(label, error);
  }

  Future<void> _notifyEmail(
    String label,
    Future<String?> Function(String idToken) send,
  ) async {
    try {
      final token = await activeUserIdToken();
      if (token == null) {
        _showEmailWarning(label, 'sign-in token missing');
        return;
      }
      final err = await send(token);
      if (err != null) _showEmailWarning(label, err);
    } catch (e) {
      _showEmailWarning(label, e.toString());
    }
  }

  Future<void> _notifyCreateAssignmentEmails({
    required List<String> createdIds,
    required String seriesName,
  }) async {
    if (createdIds.isEmpty) return;
    final firstId = createdIds.first;
    if (_recurrenceActive) {
      await _notifyEmail(
        'Recurring task assignment email',
        (token) => BackendApi().notifyRecurringTasksAssigned(
          idToken: token,
          taskIds: [firstId],
          seriesName: seriesName,
          recurrenceFields: asanaRecurrenceEmailFields(
            _recurrence,
            reason: _reasonController.text.trim(),
          ),
        ),
      );
      return;
    }
    await _notifyEmail(
      'Task assignment email',
      (token) => BackendApi().notifyTaskAssigned(
        idToken: token,
        taskId: firstId,
      ),
    );
  }

  String _namesFor(AppState state, Iterable<String> ids) {
    return ids
        .map((id) => _nameFor(state, id))
        .where((name) => name.trim().isNotEmpty)
        .join(', ');
  }

  void _addChange(
    List<Map<String, String>> changes,
    String field,
    String oldValue,
    String newValue,
  ) {
    if (oldValue.trim() == newValue.trim()) return;
    changes.add({'field': field, 'oldValue': oldValue, 'newValue': newValue});
  }

  String _projectNameForEmail(AppState state, String? projectId) {
    final id = projectId?.trim();
    if (id == null || id.isEmpty) return '';
    for (final project in state.projects) {
      if (project.id == id) return project.name;
    }
    for (final project in _myProjects) {
      if (project.id == id) return project.name;
    }
    return id;
  }

  List<Map<String, String>> _taskChangesForEmail(
    AppState state,
    Task task,
    List<String> assigneeIds,
  ) {
    final changes = <Map<String, String>>[];
    _addChange(changes, 'taskName', task.name, _nameController.text.trim());
    _addChange(
      changes,
      'description',
      task.description,
      stripInlineImageMarkers(_descController.text),
    );
    _addChange(
      changes,
      'project',
      _projectNameForEmail(state, task.projectId),
      _projectNameForEmail(state, _selectedProjectId),
    );
    _addChange(
      changes,
      'subproject',
      state.subprojectById(task.subprojectId)?.name ?? '',
      state.subprojectById(_selectedSubprojectId)?.name ?? '',
    );
    _addChange(
      changes,
      'assignees',
      _namesFor(state, task.assigneeIds),
      _namesFor(state, assigneeIds),
    );
    _addChange(
      changes,
      'pic',
      _nameFor(state, task.pic),
      _nameFor(state, _picAssigneeId),
    );
    _addChange(
      changes,
      'priority',
      priorityToDisplayName(task.priority),
      priorityToDisplayName(_localPriority),
    );
    _addChange(
      changes,
      'complexity',
      _complexityText(task.complexity),
      _complexityText(_localComplexity),
    );
    _addChange(
      changes,
      'commencementStatus',
      normalizeCommencementStatus(task.commencementStatus),
      _localCommencementStatus,
    );
    _addChange(
      changes,
      'commencementNote',
      (task.commencementNote ?? '').trim(),
      (_toBeCommenced ? _commencementNoteController.text : '').trim(),
    );
    _addChange(
      changes,
      'startDate',
      _formatDate(task.startDate),
      _formatDate(_startDate),
    );
    _addChange(
      changes,
      'dueDate',
      _formatDate(task.endDate),
      _formatDate(_dueDate),
    );
    _addChange(
      changes,
      'completionDate',
      _formatCompletionDateTime(task.completionDate),
      _formatCompletionDateTime(_completionDate),
    );
    _appendAttachmentChangesForEmail(changes);
    return changes;
  }

  List<String> _taskAssigneeChangeRecipientStaffKeys(Task task) {
    final seen = <String>{};
    final keys = <String>[];
    for (final raw in [...task.assigneeIds, ..._selectedAssigneeIds]) {
      final key = raw.trim();
      final norm = key.toLowerCase();
      if (key.isEmpty || seen.contains(norm)) continue;
      seen.add(norm);
      keys.add(key);
    }
    return keys;
  }

  String _attachmentEmailLabel(_AttachmentDraft draft) {
    final desc = draft.descController.text.trim();
    if (desc.isNotEmpty) return desc;
    final pending = draft.pendingFilename?.trim();
    if (pending != null && pending.isNotEmpty) return pending;
    return draft.urlController.text.trim();
  }

  void _appendAttachmentChangesForEmail(List<Map<String, String>> changes) {
    final currentFilesById = <String, String>{};
    final currentUrlsById = <String, String>{};
    final addedFiles = <String>[];
    final addedUrls = <String>[];

    for (final draft in _attachments) {
      final label = _attachmentEmailLabel(draft);
      if (label.isEmpty) continue;
      final id = draft.id?.trim();
      if (_draftShowsAsWebsiteLink(draft)) {
        if (id == null || id.isEmpty) {
          addedUrls.add('Added $label');
        } else {
          currentUrlsById[id] = label;
        }
      } else {
        if (id == null || id.isEmpty) {
          addedFiles.add('Added $label');
        } else {
          currentFilesById[id] = label;
        }
      }
    }

    final removedFiles = <String>[];
    for (final entry in _savedFileAttachmentLabelsById.entries) {
      if (!currentFilesById.containsKey(entry.key) && entry.value.isNotEmpty) {
        removedFiles.add('Removed ${entry.value}');
      }
    }
    final removedUrls = <String>[];
    for (final entry in _savedUrlAttachmentLabelsById.entries) {
      if (!currentUrlsById.containsKey(entry.key) && entry.value.isNotEmpty) {
        removedUrls.add('Removed ${entry.value}');
      }
    }

    final fileChanges = [...addedFiles, ...removedFiles].join('; ');
    if (fileChanges.isNotEmpty) {
      changes.add({'field': 'files', 'oldValue': '', 'newValue': fileChanges});
    }
    final urlChanges = [...addedUrls, ...removedUrls].join('; ');
    if (urlChanges.isNotEmpty) {
      changes.add({'field': 'urls', 'oldValue': '', 'newValue': urlChanges});
    }
  }

  /// Posted time on task comments (HK, 24h — matches legacy task detail).
  String _formatCommentPostedTs(DateTime? stored) {
    if (stored == null) return '';
    return HkTime.formatInstantAsHk(stored, 'yyyy-MM-dd HH:mm');
  }

  bool _isOwnComment(SingularCommentRowDisplay c) {
    if (context.read<AppState>().adminViewMode) return false;
    if (c.isDeleted) return false;
    final author = c.createByStaffId?.trim();
    if (author == null || author.isEmpty) return false;
    final myLookupKey = _myStaffLookupKey?.trim();
    if (myLookupKey != null &&
        myLookupKey.isNotEmpty &&
        author == myLookupKey) {
      return true;
    }
    return _uuidEquals(author, _myStaffUuid);
  }

  DateTime? _commentDisplayTimestamp(SingularCommentRowDisplay c) {
    final created = c.createTimestampUtc;
    final updated = c.updateTimestampUtc;
    if (updated != null && created != null && updated.isAfter(created)) {
      return updated;
    }
    return created ?? updated;
  }

  Widget _buildCommentDisplayTile(
    BuildContext context,
    SingularCommentRowDisplay c,
    Task task,
  ) {
    if (_isOwnComment(c) && !_postedCommentControllers.containsKey(c.id)) {
      final cleaned = stripInlineImageMarkers(c.description);
      _postedCommentControllers[c.id] = TextEditingController(text: cleaned);
      _postedCommentSavedText[c.id] = cleaned;
    }

    final deleted = c.isDeleted;
    final canEdit = _isOwnComment(c);
    final postedAt = _commentDisplayTimestamp(c);
    final edited =
        c.updateTimestampUtc != null &&
        c.createTimestampUtc != null &&
        c.updateTimestampUtc!.isAfter(c.createTimestampUtc!);
    final body = canEdit
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Focus(
                onFocusChange: (hasFocus) {
                  if (!hasFocus) _savePostedCommentOnBlur(c);
                },
                child: AsanaFileDropRegion(
                  enabled: !_saving,
                  imagesOnly: true,
                  onFiles: (files, rejected) => _stageInlineImage(
                    entityType: 'task_comment',
                    entityId: c.id,
                    files: files,
                    rejectedNonImages: rejected,
                  ),
                  child: AsanaHoverTextField(
                    controller: _postedCommentControllers[c.id]!,
                    canEdit: true,
                    readOnly: _saving || _savingPostedCommentId == c.id,
                    maxLines: 8,
                    minLines: 2,
                    style: asanaDetailMultilineValueStyle(
                      context,
                    ).copyWith(color: kAsanaTextPrimary),
                  ),
                ),
              ),
              InlineImageToolbar(
                enabled: !_saving,
                onAdd: () => _addExistingCommentInlineImage(task, c),
              ),
              InlineImagePreviewList(
                images: _inlinePreviewItems(
                  entityType: 'task_comment',
                  entityId: c.id,
                  saved: _commentInlineImages[c.id] ?? const [],
                ),
                onRemove: _removeInlineImagePreview,
              ),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  onPressed: _saving ? null : () => _deletePostedComment(c),
                  icon: const Icon(Icons.delete_outline, size: 16),
                  label: const Text('Remove'),
                  style: TextButton.styleFrom(
                    foregroundColor: const Color(0xFFC62828),
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    minimumSize: const Size(0, 32),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                ),
              ),
            ],
          )
        : Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SelectableText(
                stripInlineImageMarkers(c.description),
                style: asanaDetailMultilineValueStyle(context).copyWith(
                  color: deleted ? kAsanaTextSecondary : kAsanaTextPrimary,
                ),
              ),
              InlineImagePreviewList(
                images: _inlinePreviewItems(
                  entityType: 'task_comment',
                  entityId: c.id,
                  saved: _commentInlineImages[c.id] ?? const [],
                ),
              ),
            ],
          );
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(c.displayStaffName, style: asanaDetailLabelStyle(context)),
          const SizedBox(height: 4),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
            decoration: BoxDecoration(
              color: deleted ? const Color(0xFFF9FAFB) : Colors.white,
              border: Border.all(color: const Color(0xFFEDEAE9)),
              borderRadius: BorderRadius.circular(6),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                body,
                if (postedAt != null) ...[
                  const SizedBox(height: 6),
                  Align(
                    alignment: Alignment.centerRight,
                    child: Text(
                      edited
                          ? 'Edited ${_formatCommentPostedTs(postedAt)}'
                          : _formatCommentPostedTs(postedAt),
                      style: asanaDetailLabelStyle(
                        context,
                      ).copyWith(fontWeight: FontWeight.normal, fontSize: 11),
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

  bool _needsChangeDueReason() {
    if (_recurrenceActive) {
      return _recurrence.clampedWorkingDays >
          workingDaysInclusiveForPriority(_localPriority);
    }
    if (_startDate == null || _dueDate == null) return false;
    return dueDateExceedsPolicyForPriority(
      _startDate,
      _dueDate,
      _localPriority,
      calendarHolidayYmdSkip: _holidaySkipYmd,
    );
  }

  bool get _toBeCommenced =>
      _localCommencementStatus == commencementToBeCommenced;

  bool get _recurrenceActive =>
      widget.createMode && _recurrenceExpanded && !_toBeCommenced;

  String? _commencementNoteForSave() {
    if (!_toBeCommenced) return null;
    final t = _commencementNoteController.text.trim();
    return t.isEmpty ? null : t;
  }

  List<({DateTime? start, DateTime? due, String name})> _createOccurrencePlans(
    String baseName,
  ) {
    if (!_recurrenceActive) {
      return [(start: _startDate, due: _dueDate, name: baseName)];
    }
    final starts = _recurrence.occurrenceStartDates();
    return [
      for (final start in starts)
        (
          start: start,
          due: dueDateFromInclusiveWorkingDays(
            start,
            _recurrence.clampedWorkingDays,
            calendarHolidayYmdSkip: _holidaySkipYmd,
          ),
          name: asanaRecurringPrefixedName(baseName, start),
        ),
    ];
  }

  void _toggleRecurrence() {
    setState(() {
      _recurrenceExpanded = !_recurrenceExpanded;
      if (_recurrenceExpanded && !_recurrenceSeeded) {
        _recurrence = AsanaRecurrenceDraft.seeded(
          start: _startDate,
          workingDaysInclusive: workingDaysInclusiveForPriority(_localPriority),
        );
        _recurrenceSeeded = true;
      }
    });
  }

  Future<void> _pickRecurrenceStartAt(BuildContext anchorContext) async {
    final picked = await showAsanaAnchoredSingleDatePicker(
      anchorContext: anchorContext,
      initialDate: _recurrence.rangeStart,
      helpText: 'Start at',
    );
    if (picked == null || !mounted) return;
    setState(() {
      _recurrence.rangeStart = picked;
      if (_recurrence.rangeEnd.isBefore(picked)) {
        _recurrence.rangeEnd = picked;
      }
    });
  }

  Future<void> _pickRecurrenceEndBy(BuildContext anchorContext) async {
    final picked = await showAsanaAnchoredSingleDatePicker(
      anchorContext: anchorContext,
      initialDate: _recurrence.rangeEnd,
      helpText: 'End by',
    );
    if (picked == null || !mounted) return;
    setState(() => _recurrence.rangeEnd = picked);
  }

  Widget _commencementNoteSection({required bool canEdit}) {
    final hasNote = _commencementNoteController.text.trim().isNotEmpty;
    if (!_toBeCommenced && !(!canEdit && hasNote)) {
      return const SizedBox.shrink();
    }
    if (!canEdit) {
      return AsanaDetailTwoColumnRow(
        label: 'Commencement note',
        crossAxisAlignment: CrossAxisAlignment.start,
        labelMaxLines: 2,
        child: AsanaDetailPlainValue(
          text: _commencementNoteController.text.trim(),
        ),
      );
    }
    return AsanaDetailTwoColumnRow(
      label: 'Commencement note',
      crossAxisAlignment: CrossAxisAlignment.start,
      labelMaxLines: 2,
      child: AsanaHoverTextField(
        controller: _commencementNoteController,
        canEdit: canEdit,
        readOnly: _saving,
        showOutline: true,
        maxLines: 4,
        minLines: 2,
        hintText: 'Optional notes about commencement',
        style: asanaDetailMultilineValueStyle(context),
      ),
    );
  }

  void _restoreDefaultDatesIfMissing() {
    _anchorCreateDate = HkTime.firstBusinessDayOnOrAfter(
      HkTime.todayDateOnlyHk(),
      _holidaySkipYmd,
    );
    _startDate ??= _anchorCreateDate;
    _dueDate ??= _defaultDueForPriority(_localPriority);
  }

  Future<void> _pickCommencementStatus(BuildContext anchorContext) async {
    if (!_canOpenAnchoredPicker) return;
    final choice = await showAsanaAnchoredOptionMenu<String>(
      anchorLink: _commencementAnchorLink,
      anchorContext: anchorContext,
      onClosed: _blockAnchoredPickerReopen,
      options: commencementStatusOptions
          .map((v) => AsanaAnchoredOption(value: v, label: v))
          .toList(),
    );
    if (choice == null || !mounted) return;
    setState(() {
      _localCommencementStatus = normalizeCommencementStatus(choice);
      if (_toBeCommenced) {
        _startDate = null;
        _dueDate = null;
      } else {
        _restoreDefaultDatesIfMissing();
      }
    });
  }

  Future<void> _pickStartDueRange(BuildContext anchorContext) async {
    final picked = await showAsanaAnchoredDateRangePicker(
      anchorContext: anchorContext,
      start: _startDate,
      end: _dueDate,
      helpText: 'Start and due date',
    );
    if (picked == null || !mounted) return;
    setState(() {
      _startDate = picked.start;
      _dueDate = picked.end;
    });
  }

  Future<void> _pickPriority(BuildContext anchorContext) async {
    if (!_canOpenAnchoredPicker) return;
    final choice = await showAsanaAnchoredOptionMenu<int>(
      anchorLink: _priorityAnchorLink,
      anchorContext: anchorContext,
      onClosed: _blockAnchoredPickerReopen,
      options: priorityOptions
          .map(
            (p) =>
                AsanaAnchoredOption(value: p, label: priorityToDisplayName(p)),
          )
          .toList(),
    );
    if (choice == null || !mounted) return;
    setState(() {
      _localPriority = choice;
      if (widget.createMode && !_toBeCommenced) {
        _dueDate = _defaultDueForPriority(choice);
      }
      if (_recurrenceExpanded) {
        _recurrence.workingDaysInclusive = workingDaysInclusiveForPriority(
          choice,
        );
      }
    });
  }

  Future<void> _pickComplexity(BuildContext anchorContext) async {
    if (!_canOpenAnchoredPicker) return;
    final choice = await showAsanaAnchoredOptionMenu<String>(
      anchorLink: _complexityAnchorLink,
      anchorContext: anchorContext,
      onClosed: _blockAnchoredPickerReopen,
      options: _complexityOptions
          .map((v) => AsanaAnchoredOption(value: v, label: v))
          .toList(),
    );
    if (choice == null || !mounted) return;
    setState(() => _localComplexity = choice);
  }

  String _complexityText(String? value) {
    final v = value?.trim();
    return v == null || v.isEmpty ? '—' : v;
  }

  Future<void> _pickProject(BuildContext anchorContext) async {
    if (!_canOpenAnchoredPicker) return;
    if (_projectMenuOptions.isEmpty && _myProjects.isNotEmpty) {
      _rebuildProjectMenuOptions();
    }
    if (_projectMenuOptions.isEmpty) {
      if (_myProjects.isEmpty) {
        await _showInfo(
          'Projects still loading',
          'Please try again in a moment.',
        );
        _loadProjectsIfCreator();
      }
      return;
    }
    final choice = await showAsanaAnchoredOptionMenu<String>(
      anchorLink: _projectAnchorLink,
      anchorContext: anchorContext,
      onClosed: _blockAnchoredPickerReopen,
      options: _projectMenuOptions,
    );
    if (!mounted || choice == null) return;
    setState(() {
      _selectedProjectId = choice.isEmpty ? null : choice;
      _syncSubprojectToSelectedProject(context.read<AppState>());
    });
    _publishAssigneeSnapshot();
  }

  void _syncSubprojectToSelectedProject(AppState state) {
    final sid = _selectedSubprojectId?.trim();
    if (sid == null || sid.isEmpty) return;
    final belongs = AsanaProjectFilter.visibleSubprojectsForProject(
      state,
      _selectedProjectId,
    ).any((row) => row.id == sid);
    if (!belongs) _selectedSubprojectId = null;
  }

  List<AsanaAnchoredOption<String>> _subprojectMenuOptions(AppState state) {
    final rows = AsanaProjectFilter.visibleSubprojectsForProject(
      state,
      _selectedProjectId,
    );
    return [
      const AsanaAnchoredOption(value: '', label: 'No sub-project'),
      for (final row in rows)
        AsanaAnchoredOption(value: row.id, label: row.name.trim()),
    ];
  }

  Future<void> _pickSubproject(BuildContext anchorContext) async {
    if (!_canOpenAnchoredPicker) return;
    final state = context.read<AppState>();
    final options = _subprojectMenuOptions(state);
    if (options.length <= 1) return;
    final choice = await showAsanaAnchoredOptionMenu<String>(
      anchorLink: _subprojectAnchorLink,
      anchorContext: anchorContext,
      onClosed: _blockAnchoredPickerReopen,
      options: options,
    );
    if (!mounted || choice == null) return;
    setState(() => _selectedSubprojectId = choice.isEmpty ? null : choice);
  }

  String _subprojectLabel(AppState state) {
    final id = _selectedSubprojectId?.trim();
    if (id == null || id.isEmpty) return '';
    final row = state.subprojectById(id);
    if (row != null) return row.name.trim();
    return id;
  }

  bool _showSubprojectField(AppState state) {
    final pid = _selectedProjectId?.trim();
    if (pid == null || pid.isEmpty) return false;
    return AsanaProjectFilter.visibleSubprojectsForProject(
      state,
      pid,
    ).isNotEmpty;
  }

  List<String?> _createAttachmentAclKeys(AppState state, String picKey) {
    return [state.userStaffAppId, picKey, ..._effectiveAssigneeIdsForSave()];
  }

  Future<void> _addFileAttachment({
    Task? task,
    List<PickedFileBytes>? dropped,
  }) async {
    if (await _blockAdminReadOnlyWrite()) return;
    if (task != null) {
      final state = context.read<AppState>();
      final picKey = _picAssigneeId ?? task.pic ?? '';
      if (dropped != null) {
        if (dropped.isEmpty) return;
        final uploaded = <({String url, String label})>[];
        for (final file in dropped) {
          final label = file.name.trim().isEmpty
              ? 'attachment'
              : file.name.trim();
          final sizeError = AttachmentUploadService.uploadSizeError(
            file.bytes.length,
            label,
          );
          if (sizeError != null) {
            await _showInfo('Attachment upload failed', sizeError);
            return;
          }
          final upload = await _withBlockingLoading(
            () => AttachmentUploadService.uploadBytesForTask(
              task.id,
              bytes: file.bytes,
              originalFilename: label,
              aclStaffKeys: _createAttachmentAclKeys(state, picKey),
            ),
          );
          if (upload == null || !mounted) return;
          if (upload.error != null) {
            await _showInfo('Attachment upload failed', upload.error!);
            return;
          }
          final url = upload.url?.trim();
          if (url == null || url.isEmpty) {
            await _showInfo(
              'Attachment upload failed',
              'File upload did not return a download link.',
            );
            return;
          }
          uploaded.add((url: url, label: upload.label ?? label));
        }
        if (!mounted || uploaded.isEmpty) return;
        setState(() {
          for (final file in uploaded) {
            _attachments.add(
              _AttachmentDraft(
                url: file.url,
                desc: file.label,
                mimeType: _attachmentMimeTypeFromName(file.label),
              ),
            );
          }
        });
        return;
      }
      final r = await _withBlockingLoading(
        () => AttachmentUploadService.pickUploadFilesForTask(
          task.id,
          aclStaffKeys: _createAttachmentAclKeys(state, picKey),
          allowMultiple: true,
        ),
      );
      if (!mounted) return;
      if (r?.error != null) {
        await _showInfo('Attachment upload failed', r!.error!);
        return;
      }
      final files = r?.files ?? const <({String url, String label})>[];
      if (files.isEmpty) return;
      setState(() {
        for (final file in files) {
          _attachments.add(
            _AttachmentDraft(
              url: file.url,
              desc: file.label,
              mimeType: _attachmentMimeTypeFromName(file.label),
            ),
          );
        }
      });
    } else {
      late final List<({Uint8List bytes, String label})> staged;
      if (dropped != null) {
        if (dropped.isEmpty) return;
        staged = [];
        for (final file in dropped) {
          final label = file.name.trim().isEmpty
              ? 'attachment'
              : file.name.trim();
          final sizeError = AttachmentUploadService.uploadSizeError(
            file.bytes.length,
            label,
          );
          if (sizeError != null) {
            await _showInfo('Attachment upload failed', sizeError);
            return;
          }
          staged.add((bytes: file.bytes, label: label));
        }
      } else {
        final picked = await _withBlockingLoading(
          () => AttachmentUploadService.pickFilesForUpload(allowMultiple: true),
        );
        if (!mounted) return;
        if (picked?.error != null) {
          await _showInfo('Attachment upload failed', picked!.error!);
          return;
        }
        staged = picked?.files ?? const <({Uint8List bytes, String label})>[];
      }
      if (!mounted) return;
      if (staged.isEmpty) return;
      setState(() {
        for (final file in staged) {
          _attachments.add(
            _AttachmentDraft(
              pendingBytes: file.bytes,
              pendingFilename: file.label,
              desc: file.label,
              mimeType: _attachmentMimeTypeFromName(file.label),
            ),
          );
        }
      });
    }
  }

  Future<void> _addUrlAttachment(BuildContext anchorContext) async {
    if (await _blockAdminReadOnlyWrite()) return;
    if (!_canOpenAnchoredPicker) return;
    final widthAlignContext =
        _detailPopupWidthAlignKey.currentContext ?? anchorContext;
    final result = await showAsanaAnchoredLinkEditor(
      anchorLink: _attachmentAddAnchorLink,
      anchorContext: anchorContext,
      widthAlignContext: widthAlignContext,
      initialUrl: '',
      initialDescription: '',
      onClosed: _blockAnchoredPickerReopen,
    );
    if (!mounted || result == null) return;
    setState(() {
      _attachments.add(
        _AttachmentDraft(
          url: result.url,
          desc: result.description,
          isWebsiteLink: true,
        ),
      );
    });
  }

  Future<void> _addTaskDescriptionInlineImage(Task task) async {
    await _stageInlineImage(entityType: 'task_description', entityId: task.id);
  }

  Future<void> _addDraftTaskDescriptionInlineImage() async {
    await _stageInlineImage(
      entityType: 'task_description',
      entityId: 'draft_description',
    );
  }

  Future<void> _addExistingCommentInlineImage(
    Task task,
    SingularCommentRowDisplay comment,
  ) async {
    await _stageInlineImage(entityType: 'task_comment', entityId: comment.id);
  }

  Future<void> _addDraftCommentInlineImage() async {
    await _stageInlineImage(entityType: 'task_comment', entityId: 'draft');
  }

  Future<void> _stageInlineImage({
    required String entityType,
    required String entityId,
    List<PickedFileBytes>? files,
    int rejectedNonImages = 0,
  }) async {
    if (await _blockAdminReadOnlyWrite()) return;
    final resolved = await resolveInlineImageFiles(
      dropped: files,
      rejectedNonImages: rejectedNonImages,
    );
    if (!mounted) return;
    if (resolved.error != null) {
      await _showInfo('Inline image upload failed', resolved.error!);
      return;
    }
    if (resolved.files.isEmpty) return;
    setState(() {
      var order = _pendingInlineImageAdds
          .where(
            (draft) =>
                draft.entityType == entityType && draft.entityId == entityId,
          )
          .length;
      final stamp = DateTime.now().microsecondsSinceEpoch;
      for (final file in resolved.files) {
        final label = file.name.trim().isNotEmpty ? file.name.trim() : 'image';
        _pendingInlineImageAdds.add(
          _InlineImageDraft(
            id: 'draft_${stamp}_$order',
            entityType: entityType,
            entityId: entityId,
            bytes: file.bytes,
            label: label,
            sortOrder: order,
          ),
        );
        order++;
      }
    });
    if (resolved.warning != null && mounted) {
      await _showInfo('Inline image', resolved.warning!);
    }
  }

  void _removeInlineImagePreview(InlineImagePreviewItem image) {
    setState(() {
      final saved = image.inlineAttachment;
      if (saved != null) {
        if (!_pendingInlineImageDeletes.any((row) => row.id == saved.id)) {
          _pendingInlineImageDeletes.add(saved);
        }
      } else {
        _pendingInlineImageAdds.removeWhere((draft) => draft.id == image.id);
      }
    });
  }

  bool _canRemoveInlineAttachment(InlineAttachmentRow row) {
    return AttachmentUploadService.storageDownloadUrlBelongsToCurrentUser(
      row.url,
    );
  }

  List<InlineImagePreviewItem> _inlinePreviewItems({
    required String entityType,
    required String entityId,
    required List<InlineAttachmentRow> saved,
  }) {
    final deletedIds = _pendingInlineImageDeletes.map((row) => row.id).toSet();
    final savedItems = saved
        .where((row) => !deletedIds.contains(row.id))
        .map(
          (row) => InlineImagePreviewItem(
            id: row.id,
            inlineAttachment: row,
            url: row.url,
            description: row.description,
            mimeType: row.mimeType,
            canRemove: _canRemoveInlineAttachment(row),
          ),
        );
    final draftItems = _pendingInlineImageAdds
        .where(
          (draft) =>
              draft.entityType == entityType && draft.entityId == entityId,
        )
        .map(
          (draft) => InlineImagePreviewItem(
            id: draft.id,
            bytes: draft.bytes,
            description: draft.label,
            mimeType: draft.mimeType,
            canRemove: true,
          ),
        );
    return [...savedItems, ...draftItems];
  }

  bool _hasPendingInlineImages(String entityType, String entityId) {
    return _pendingInlineImageAdds.any(
      (draft) => draft.entityType == entityType && draft.entityId == entityId,
    );
  }

  Future<String?> _commitPendingInlineImages({
    required String taskId,
    required AppState state,
    required String? picKey,
    Map<String, String> entityIdOverrides = const {},
  }) async {
    for (final draft in List<_InlineImageDraft>.from(_pendingInlineImageAdds)) {
      final resolvedEntityId =
          entityIdOverrides[draft.entityId] ?? draft.entityId;
      if (resolvedEntityId.trim().isEmpty || resolvedEntityId == 'draft') {
        continue;
      }
      final upload = await AttachmentUploadService.uploadBytesForTask(
        taskId,
        bytes: draft.bytes,
        originalFilename: draft.label,
        aclStaffKeys: _createAttachmentAclKeys(state, picKey ?? ''),
      );
      if (upload.error != null) return upload.error;
      final url = upload.url?.trim();
      if (url == null || url.isEmpty) {
        return 'Inline image upload did not return a download link.';
      }
      final ins = await DatabaseService.insertInlineAttachment(
        entityType: draft.entityType,
        entityId: resolvedEntityId,
        url: url,
        description: upload.label ?? draft.label,
        mimeType: draft.mimeType,
        creatorStaffLookupKey: state.userStaffAppId,
        sortOrder: draft.sortOrder,
      );
      if (ins.error != null) return ins.error;
    }
    for (final row in List<InlineAttachmentRow>.from(
      _pendingInlineImageDeletes,
    )) {
      final deleteErr = await AttachmentUploadService.deleteUploadedObjectByUrl(
        row.url,
      );
      if (deleteErr != null) return deleteErr;
      final markErr = await DatabaseService.markInlineAttachmentDeleted(row.id);
      if (markErr != null) return markErr;
      if (row.entityType == 'task_comment') {
        final touchErr = await DatabaseService.touchSingularCommentRow(
          commentId: row.entityId,
          updaterStaffLookupKey: state.userStaffAppId,
        );
        if (touchErr != null) return touchErr;
      }
    }
    _clearInlineImageDrafts();
    return null;
  }

  Future<bool> _commitExistingTaskInlineChanges(
    AppState state,
    Task task,
  ) async {
    final err = await _commitPendingInlineImages(
      taskId: task.id,
      state: state,
      picKey: task.pic,
    );
    if (err != null && mounted) {
      await _showInfo('Could not save inline image', err);
      return false;
    }
    await _loadTaskDescriptionInlineImages();
    await _loadComments();
    return true;
  }

  Future<bool> _validateAssigneesAndPic() async {
    final assigneeIds = _effectiveAssigneeIdsForSave();
    if (assigneeIds.isEmpty) {
      await _showInfo('Assignee required', 'Select at least one assignee.');
      return false;
    }
    if (assigneeIds.length > DatabaseService.taskAssigneeSlotCount) {
      await _showInfo(
        'Too many assignees',
        'Select no more than ${DatabaseService.taskAssigneeSlotCount} assignees.',
      );
      return false;
    }
    if (assigneeIds.length == 1 && _picAssigneeId == null) {
      _picAssigneeId = assigneeIds.first;
      _selectedAssigneeIds.add(assigneeIds.first);
    }
    if (assigneeIds.length > 1 && _picAssigneeId == null) {
      await _showInfo('PIC required', 'Choose a PIC.');
      return false;
    }
    if (!await _validatePicSelfLock()) return false;
    return true;
  }

  String _resolvePicKeyForSave() {
    final pic = _picAssigneeId?.trim();
    if (pic != null && pic.isNotEmpty) return pic;
    final assigneeIds = _effectiveAssigneeIdsForSave();
    if (assigneeIds.length == 1) {
      return assigneeIds.first;
    }
    return '';
  }

  List<Widget> _buildAssigneePicSection(
    BuildContext context,
    AppState state, {
    required bool canEditAssignees,
    required bool canEditPic,
    required String creatorLabel,
    bool canChooseCreator = false,
    String readOnlyAssigneesText = '',
    String readOnlyPicText = '',
    bool showAiSuggestions = false,
  }) {
    return [
      AsanaDetailTwoColumnRow(
        label: 'Creator',
        child: canChooseCreator
            ? AsanaAssigneeFieldValue(
                anchorLink: _creatorAnchorLink,
                assignees: _creatorRows(state),
                canEdit: !_saving,
                emptyPlaceholder: 'Select creator',
                showAddButtonWhenNotEmpty: false,
                onOpenPicker: _pickCreator,
              )
            : AsanaDetailPlainValue(text: creatorLabel),
      ),
      AsanaDetailTwoColumnRow(
        label: 'Assignees',
        child: KeyedSubtree(
          key: _detailPopupWidthAlignKey,
          child: canEditAssignees
              ? AsanaAssigneeFieldValue(
                  anchorLink: _assigneeAnchorLink,
                  assignees: _assigneeRowsForDisplay(state),
                  canEdit: !_saving,
                  onOpenPicker: _pickAssignees,
                  onRemove: _removeAssignee,
                )
              : AsanaDetailPlainValue(text: readOnlyAssigneesText),
        ),
      ),
      if (showAiSuggestions) _aiSuggestions(AsanaTaskAiFieldKey.assignees),
      AsanaDetailTwoColumnRow(
        label: 'PIC',
        child: canEditPic
            ? AsanaHoverTapValue(
                anchorLink: _picAnchorLink,
                value: _picAssigneeId != null
                    ? _labelForAssigneeId(_picAssigneeId!, state)
                    : '',
                canEdit: !_saving,
                emptyPlaceholder: 'Select PIC',
                maxLines: null,
                softWrap: true,
                overflow: TextOverflow.visible,
                shrinkToContent: false,
                onTap: (ctx) => _pickPic(ctx, state),
              )
            : AsanaDetailPlainValue(text: readOnlyPicText),
      ),
      if (showAiSuggestions) _aiSuggestions(AsanaTaskAiFieldKey.pic),
    ];
  }

  Future<String?> _uploadPendingCreateAttachments(
    String taskId,
    AppState state,
    String picKey,
  ) async {
    for (final draft in _attachments) {
      if (!draft.isPendingFile) continue;
      final r = await AttachmentUploadService.uploadBytesForTask(
        taskId,
        bytes: draft.pendingBytes!,
        originalFilename: draft.pendingFilename ?? 'attachment',
        aclStaffKeys: _createAttachmentAclKeys(state, picKey),
      );
      if (r.error != null) return r.error;
      if (r.url == null || r.url!.trim().isEmpty) {
        return 'File upload did not return a download link.';
      }
      draft.urlController.text = r.url!.trim();
      draft.mimeType = _attachmentMimeTypeFromName(
        draft.pendingFilename ?? draft.descController.text,
      );
      if (draft.descController.text.trim().isEmpty) {
        draft.descController.text =
            r.label?.trim() ?? draft.pendingFilename ?? 'attachment';
      }
      draft.pendingBytes = null;
      draft.pendingFilename = null;
    }
    return null;
  }

  Future<void> _createTask(AppState state) async {
    if (await _blockAdminReadOnlyWrite()) return;
    if (!PostgrestConfig.isConfigured) {
      await _showInfo(
        'Database not configured',
        'Please configure the database API before continuing.',
      );
      return;
    }
    final name = _nameController.text.trim();
    if (name.isEmpty) {
      await _showInfo(
        'Task name required',
        'Please fill in the task name before continuing.',
      );
      return;
    }
    if (!await _validateAssigneesAndPic()) return;
    if (!mounted) return;
    if (!_canCreateTaskInSelectedScope(state)) {
      await _showInfo(
        'Not allowed',
        _selectedSubprojectId?.trim().isNotEmpty == true
            ? 'Only members of the project or sub-project (creator, assignee, or PIC) can create a task here.'
            : 'Only members of the project (creator, assignee, or PIC) can create a task here.',
      );
      return;
    }
    final complexity = _localComplexity?.trim();
    if (complexity == null || complexity.isEmpty) {
      await _showInfo(
        'Complexity required',
        'Please choose Low, Medium, or High before continuing.',
      );
      return;
    }
    final assigneeIds = _effectiveAssigneeIdsForSave();
    final picKey = _resolvePicKeyForSave();
    if (_needsChangeDueReason() && _reasonController.text.trim().isEmpty) {
      await showAsanaConfirmDialog(
        context: context,
        title: 'Reason required',
        content:
            'Please explain why this task needs more time than expected before continuing.',
        confirmText: 'OK',
        palette: widget.palette,
      );
      return;
    }
    if (_startDate != null &&
        _dueDate != null &&
        _startDate!.isAfter(_dueDate!)) {
      await _showInfo(
        'Invalid date range',
        'Start date cannot be after due date.',
      );
      return;
    }
    final plans = _createOccurrencePlans(name);
    if (_recurrenceActive && plans.isEmpty) {
      await _showInfo(
        'No recurring dates',
        'No start dates match this pattern for the selected Start at / End settings. Adjust the pattern or range.',
      );
      return;
    }
    final creatorRow = _creatorRows(state);
    if (state.directorOrAbove && creatorRow.isEmpty) {
      await _showInfo('Creator required', 'Choose one creator.');
      return;
    }
    if (mounted) setState(() => _saving = true);
    await AsanaBlockingLoadingOverlay.showAfterFrame(context);
    try {
      final slots = await DatabaseService.assigneeSlotsForTask(assigneeIds);
      String? firstId;
      var createdCount = 0;
      final createdIds = <String>[];
      try {
      for (var i = 0; i < plans.length; i++) {
        final plan = plans[i];
        final ins = await DatabaseService.insertTaskTableRow(
          taskName: plan.name,
          assignees: slots,
          description: stripInlineImageMarkers(_descController.text).isEmpty
              ? null
              : stripInlineImageMarkers(_descController.text),
          priority: priorityToDisplayName(_localPriority),
          complexity: complexity,
          commencementStatus: _localCommencementStatus,
          startDate: plan.start,
          dueDate: plan.due,
          creatorStaffLookupKey: state.directorOrAbove
              ? creatorRow.single.id
              : state.userStaffAppId,
          enteredByStaffLookupKey: state.userStaffAppId,
          picStaffLookupKey: picKey,
          changeDueReason: _needsChangeDueReason()
              ? _reasonController.text.trim()
              : null,
          commencementNote: _commencementNoteForSave(),
          projectId: _selectedProjectId,
          subprojectId: _selectedSubprojectId,
        );
        if (ins.error != null && mounted) {
          await _showInfo(
            createdCount == 0
                ? 'Could not create task'
                : 'Recurring create stopped',
            createdCount == 0
                ? ins.error!
                : 'Created $createdCount of ${plans.length}. ${ins.error!}',
          );
          if (firstId != null) widget.onCreated?.call(firstId);
          return;
        }
        final newId = ins.taskId;
        if (newId == null || newId.isEmpty) return;
        createdCount++;
        firstId ??= newId;
        createdIds.add(newId);
        if (i == 0) {
          _taskAi?.attachCreatedEntityId(newId);
          _taskAi?.clearAllSuggestions();
          final uploadErr = await _uploadPendingCreateAttachments(
            newId,
            state,
            picKey,
          );
          if (uploadErr != null && mounted) {
            await _showInfo('Attachment upload failed', uploadErr);
            return;
          }
          final comment = stripInlineImageMarkers(_commentController.text);
          String? draftCommentId;
          if (comment.isNotEmpty ||
              _hasPendingInlineImages('task_comment', 'draft')) {
            final c = await DatabaseService.insertSingularCommentRow(
              taskId: newId,
              description: comment.isNotEmpty
                  ? comment
                  : inlineImageOnlyCommentPlaceholder,
              creatorStaffLookupKey: state.userStaffAppId,
            );
            if (c.error != null && mounted) {
              await _showInfo('Could not add comment', c.error!);
              return;
            }
            final commentId = c.commentId;
            if (commentId == null || commentId.isEmpty) {
              if (mounted) {
                await _showInfo(
                  'Could not add comment',
                  'The comment was not saved because the database did not return a comment id.',
                );
              }
              return;
            }
            draftCommentId = commentId;
            _commentController.clear();
          }
          final inlineErr = await _commitPendingInlineImages(
            taskId: newId,
            state: state,
            picKey: picKey,
            entityIdOverrides: draftCommentId == null
                ? {'draft_description': newId}
                : {'draft_description': newId, 'draft': draftCommentId},
          );
          if (inlineErr != null && mounted) {
            await _showInfo('Could not save inline image', inlineErr);
            return;
          }
          if (_attachments.isNotEmpty) {
            final attErr = await _replaceTaskAttachments(newId);
            if (attErr != null && mounted) {
              await _showInfo('Could not save attachments', attErr);
              return;
            }
          }
        }
        final model = await DatabaseService.fetchSingularTaskModelById(newId);
        if (model != null) {
          state.upsertTask(model);
        }
      }
      } finally {
        await _notifyCreateAssignmentEmails(
          createdIds: createdIds,
          seriesName: name,
        );
      }
      if (mounted && firstId != null) widget.onCreated?.call(firstId);
    } finally {
      AsanaBlockingLoadingOverlay.hide();
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _save(AppState state, Task task) async {
    if (await _blockAdminReadOnlyWrite()) return;
    if (!PostgrestConfig.isConfigured) {
      await _showInfo(
        'Database not configured',
        'Please configure the database API before continuing.',
      );
      return;
    }
    if (!_canEditMetadata(state, task)) {
      if (_isPic(state, task)) {
        await _saveAttachmentsOnly(state, task);
        return;
      }
      await _postCommentOnly(state, task);
      return;
    }
    if (_needsChangeDueReason() && _reasonController.text.trim().isEmpty) {
      await showAsanaConfirmDialog(
        context: context,
        title: 'Reason required',
        content:
            'Please explain why this task needs more time than expected before continuing.',
        confirmText: 'OK',
        palette: widget.palette,
      );
      return;
    }
    if (_startDate != null &&
        _dueDate != null &&
        _startDate!.isAfter(_dueDate!)) {
      await _showInfo(
        'Invalid date range',
        'Start date cannot be after due date.',
      );
      return;
    }
    if (!await _validateAssigneesAndPic()) return;
    if (!mounted) return;
    _taskAi?.clearAllSuggestions();
    _setSaving(true);
    AsanaBlockingLoadingOverlay.show(context);
    try {
      final assigneeIds = _effectiveAssigneeIdsForSave();
      final slots = await DatabaseService.assigneeSlotsForTask(assigneeIds);
      final picKey = _resolvePicKeyForSave();
      final selProj = _selectedProjectId?.trim();
      final curProj = task.projectId?.trim();
      final clearProject =
          (selProj == null || selProj.isEmpty) &&
          curProj != null &&
          curProj.isNotEmpty;

      final changesForEmail = _taskChangesForEmail(state, task, assigneeIds);
      final err = await DatabaseService.updateSingularTaskRow(
        taskId: task.id,
        taskName: _nameController.text.trim(),
        description: stripInlineImageMarkers(_descController.text),
        priority: priorityToDisplayName(_localPriority),
        complexity: _localComplexity,
        commencementStatus: _localCommencementStatus,
        assigneeSlots: slots,
        startDate: _startDate,
        dueDate: _dueDate,
        clearStartDate: _startDate == null,
        clearDueDate: _dueDate == null,
        updateByStaffLookupKey: state.userStaffAppId,
        picStaffLookupKey: picKey,
        updateChangeDueReason: true,
        changeDueReason: _needsChangeDueReason()
            ? _reasonController.text.trim()
            : null,
        updateCommencementNote: true,
        commencementNote: _commencementNoteForSave(),
        clearProjectId: clearProject,
        projectId: !clearProject && selProj != null && selProj.isNotEmpty
            ? selProj
            : null,
        clearSubprojectId: clearProject ||
            (_selectedSubprojectId?.trim().isEmpty ?? true),
        subprojectId: !clearProject &&
                (_selectedSubprojectId?.trim().isNotEmpty ?? false)
            ? _selectedSubprojectId
            : null,
        completionDateAt: _taskCompleted(task)
            ? _completionDateOverrideToSave(task.completionDate)
            : null,
      );
      if (err != null && mounted) {
        await _showInfo('Could not update task', err);
        return;
      }
      if (_canEditAttachments(state, task)) {
        final errA = await _replaceTaskAttachments(task.id);
        if (errA != null && mounted) {
          await _showInfo('Task saved, attachments failed', errA);
        } else {
          await _loadAttachments();
        }
      }
      final comment = stripInlineImageMarkers(_commentController.text);
      String? commentId;
      if (comment.isNotEmpty ||
          _hasPendingInlineImages('task_comment', 'draft')) {
        final c = await DatabaseService.insertSingularCommentRow(
          taskId: task.id,
          description: comment.isNotEmpty
              ? comment
              : inlineImageOnlyCommentPlaceholder,
          creatorStaffLookupKey: state.userStaffAppId,
        );
        if (c.error != null && mounted) {
          await _showInfo('Could not add comment', c.error!);
          return;
        }
        commentId = c.commentId;
        if (commentId == null || commentId.isEmpty) {
          if (mounted) {
            await _showInfo(
              'Could not add comment',
              'The comment was not saved because the database did not return a comment id.',
            );
          }
          return;
        }
        _commentController.clear();
      }
      final inlineErr = await _commitPendingInlineImages(
        taskId: task.id,
        state: state,
        picKey: picKey,
        entityIdOverrides: commentId == null ? const {} : {'draft': commentId},
      );
      if (inlineErr != null && mounted) {
        await _showInfo('Could not save inline image', inlineErr);
        return;
      }
      await _loadTaskDescriptionInlineImages();
      await _loadComments();
      if (!mounted) return;
      final updated = _buildUpdatedTask(task, clearProject: clearProject);
      state.replaceTask(updated);
      DatabaseService.invalidateSubtasksCacheForTask(task.id);
      await _loadSubtasks();
      _notifyChanged();
      await _notifyEmail(
        'Task update email',
        (token) => BackendApi().notifyTaskUpdated(
          idToken: token,
          taskId: task.id,
          changes: changesForEmail,
          commentAddedText: comment,
          extraRecipientStaffKeys: task.assigneeIds,
          taskCommentId: commentId,
        ),
      );
    } finally {
      AsanaBlockingLoadingOverlay.hide();
      if (mounted) _setSaving(false);
    }
  }

  Future<void> _saveAttachmentsOnly(AppState state, Task task) async {
    if (await _blockAdminReadOnlyWrite()) return;
    _setSaving(true);
    AsanaBlockingLoadingOverlay.show(context);
    try {
      final err = await _replaceTaskAttachments(task.id);
      if (err != null && mounted) {
        await _showInfo('Could not save attachments', err);
      } else {
        await _loadAttachments();
      }
      if (!await _saveDirtyPostedComments(state)) return;
      if (!await _postDraftCommentWithoutOverlay(
        state,
        task,
        picKey: task.pic,
      )) {
        return;
      }
      await _loadComments();
    } finally {
      AsanaBlockingLoadingOverlay.hide();
      if (mounted) _setSaving(false);
    }
  }

  Future<
    ({
      List<Map<String, String>> changes,
      String comment,
      String? commentId,
      Task updatedTask,
    })?
  >
  _savePendingTaskEditsForWorkflowEmail(AppState state, Task task) async {
    if (_needsChangeDueReason() && _reasonController.text.trim().isEmpty) {
      AsanaBlockingLoadingOverlay.hide();
      if (mounted) _setSaving(false);
      await showAsanaConfirmDialog(
        context: context,
        title: 'Reason required',
        content:
            'Please explain why this task needs more time than expected before continuing.',
        confirmText: 'OK',
        palette: widget.palette,
      );
      return null;
    }
    if (_startDate != null &&
        _dueDate != null &&
        _startDate!.isAfter(_dueDate!)) {
      AsanaBlockingLoadingOverlay.hide();
      if (mounted) _setSaving(false);
      await _showInfo(
        'Invalid date range',
        'Start date cannot be after due date.',
      );
      return null;
    }
    if (!await _validateAssigneesAndPic()) {
      return null;
    }

    final assigneeIds = _effectiveAssigneeIdsForSave();
    final slots = await DatabaseService.assigneeSlotsForTask(assigneeIds);
    final picKey = _resolvePicKeyForSave();
    final selProj = _selectedProjectId?.trim();
    final curProj = task.projectId?.trim();
    final clearProject =
        (selProj == null || selProj.isEmpty) &&
        curProj != null &&
        curProj.isNotEmpty;

    final changesForEmail = _taskChangesForEmail(state, task, assigneeIds);
    final err = await DatabaseService.updateSingularTaskRow(
      taskId: task.id,
      taskName: _nameController.text.trim(),
      description: stripInlineImageMarkers(_descController.text),
      priority: priorityToDisplayName(_localPriority),
      complexity: _localComplexity,
      commencementStatus: _localCommencementStatus,
      assigneeSlots: slots,
      startDate: _startDate,
      dueDate: _dueDate,
      clearStartDate: _startDate == null,
      clearDueDate: _dueDate == null,
      updateByStaffLookupKey: state.userStaffAppId,
      picStaffLookupKey: picKey,
      updateChangeDueReason: true,
      changeDueReason: _needsChangeDueReason()
          ? _reasonController.text.trim()
          : null,
      updateCommencementNote: true,
      commencementNote: _commencementNoteForSave(),
      clearProjectId: clearProject,
      projectId: !clearProject && selProj != null && selProj.isNotEmpty
          ? selProj
          : null,
      clearSubprojectId: clearProject ||
          (_selectedSubprojectId?.trim().isEmpty ?? true),
      subprojectId: !clearProject &&
              (_selectedSubprojectId?.trim().isNotEmpty ?? false)
          ? _selectedSubprojectId
          : null,
    );
    if (err != null && mounted) {
      await _showInfo('Could not update task', err);
      return null;
    }

    if (_canEditAttachments(state, task)) {
      final errA = await _replaceTaskAttachments(task.id);
      if (errA != null && mounted) {
        await _showInfo('Task saved, attachments failed', errA);
        return null;
      }
      await _loadAttachments();
    }

    final comment = stripInlineImageMarkers(_commentController.text);
    String? commentId;
    if (comment.isNotEmpty ||
        _hasPendingInlineImages('task_comment', 'draft')) {
      final c = await DatabaseService.insertSingularCommentRow(
        taskId: task.id,
        description: comment.isNotEmpty
            ? comment
            : inlineImageOnlyCommentPlaceholder,
        creatorStaffLookupKey: state.userStaffAppId,
      );
      if (c.error != null && mounted) {
        await _showInfo('Could not add comment', c.error!);
        return null;
      }
      commentId = c.commentId;
      if (commentId == null || commentId.isEmpty) {
        if (mounted) {
          await _showInfo(
            'Could not add comment',
            'The comment was not saved because the database did not return a comment id.',
          );
        }
        return null;
      }
      _commentController.clear();
    }

    final inlineErr = await _commitPendingInlineImages(
      taskId: task.id,
      state: state,
      picKey: picKey,
      entityIdOverrides: commentId == null ? const {} : {'draft': commentId},
    );
    if (inlineErr != null && mounted) {
      await _showInfo('Could not save inline image', inlineErr);
      return null;
    }

    await _loadTaskDescriptionInlineImages();
    await _loadComments();
    final updatedTask = _buildUpdatedTask(task, clearProject: clearProject);
    state.replaceTask(updatedTask);
    DatabaseService.invalidateSubtasksCacheForTask(task.id);
    await _loadSubtasks();
    return (
      changes: changesForEmail,
      comment: comment,
      commentId: commentId,
      updatedTask: updatedTask,
    );
  }

  Future<bool> _postDraftCommentWithoutOverlay(
    AppState state,
    Task task, {
    required String? picKey,
  }) async {
    if (await _blockAdminReadOnlyWrite()) return false;
    final text = stripInlineImageMarkers(_commentController.text);
    if (text.isEmpty && !_hasPendingInlineImages('task_comment', 'draft')) {
      return true;
    }

    final c = await DatabaseService.insertSingularCommentRow(
      taskId: task.id,
      description: text.isNotEmpty ? text : inlineImageOnlyCommentPlaceholder,
      creatorStaffLookupKey: state.userStaffAppId,
    );
    if (c.error != null && mounted) {
      await _showInfo('Could not add comment', c.error!);
      return false;
    }
    final commentId = c.commentId;
    if (commentId == null || commentId.isEmpty) {
      await _showInfo(
        'Could not add comment',
        'The comment was not saved because the database did not return a comment id.',
      );
      return false;
    }
    final inlineErr = await _commitPendingInlineImages(
      taskId: task.id,
      state: state,
      picKey: picKey,
      entityIdOverrides: {'draft': commentId},
    );
    if (inlineErr != null) {
      await _showInfo('Could not save inline image', inlineErr);
      return false;
    }
    _commentController.clear();
    await _notifyEmail(
      'Task update email',
      (token) => BackendApi().notifyTaskUpdated(
        idToken: token,
        taskId: task.id,
        commentAddedText: text,
        taskCommentId: commentId,
      ),
    );
    return true;
  }

  Future<void> _postCommentOnly(AppState state, Task task) async {
    if (await _blockAdminReadOnlyWrite()) return;
    final text = stripInlineImageMarkers(_commentController.text);
    final dirtyPosted = _hasDirtyPostedComments();
    if (text.isEmpty &&
        !_hasPendingInlineImages('task_comment', 'draft') &&
        !dirtyPosted) {
      return;
    }
    _setSaving(true);
    AsanaBlockingLoadingOverlay.show(context);
    try {
      if (!await _saveDirtyPostedComments(state)) return;
      if (!await _postDraftCommentWithoutOverlay(
        state,
        task,
        picKey: task.pic,
      )) {
        return;
      }
      await _loadComments();
    } finally {
      AsanaBlockingLoadingOverlay.hide();
      if (mounted) _setSaving(false);
    }
  }

  bool _canMarkComplete(Task task) {
    final db = task.dbStatus?.trim() ?? '';
    if (db == 'Deleted') return false;
    if (task.status == TaskStatus.done || db == 'Completed') return false;
    if (task.submission?.trim() == 'Submitted') return false;
    return true;
  }

  Future<bool> _suggestComplexityBeforeTaskWorkflowIfEmpty(
    AppState state,
  ) async {
    if ((_localComplexity ?? '').trim().isNotEmpty) return false;
    _ensureTaskAi(state, canSuggestAssignees: true);
    final ai = _taskAi;
    if (ai == null) return false;
    await ai.analyseWithPrompt(
      'The Complexity field is empty. Please suggest only the most appropriate Complexity value for this task as Low, Medium, or High. Base the judgment on the task name, task description, and selected project context.',
    );
    if (!mounted) return true;
    await _showInfo(
      'Complexity suggestion ready',
      'Please review the AI suggestion under Complexity, adopt Low, Medium, or High if appropriate, then click the workflow button again.',
    );
    return true;
  }

  Future<bool> _confirmTaskCascade(
    String taskId,
    HierarchyCascadeAction action,
  ) async {
    final counts = await DatabaseService.countCascadeForTask(
      taskId: taskId,
      action: action,
    );
    if (!mounted) return false;
    return confirmHierarchyCascadeIfNeeded(
      context: context,
      palette: widget.palette,
      action: action,
      parentKind: 'task',
      counts: counts,
    );
  }

  Future<void> _markCompleted(AppState state, Task task) async {
    if (await _blockAdminReadOnlyWrite()) return;
    if (await _suggestComplexityBeforeTaskWorkflowIfEmpty(state)) return;
    if (!await _confirmTaskCascade(task.id, HierarchyCascadeAction.complete)) {
      return;
    }
    _setSaving(true);
    AsanaBlockingLoadingOverlay.show(context);
    try {
      final oldStatus =
          (task.dbStatus ??
                  (task.status == TaskStatus.done ? 'Completed' : 'Incomplete'))
              .trim();
      final oldSubmission = task.submission?.trim().isNotEmpty == true
          ? task.submission!.trim()
          : 'Pending';
      final assigneeChangeRecipientStaffKeys =
          _taskAssigneeChangeRecipientStaffKeys(task);
      final composite = await _savePendingTaskEditsForWorkflowEmail(
        state,
        task,
      );
      if (composite == null) return;
      final completedAt =
          composite.updatedTask.submitDate ?? DateTime.now().toUtc();
      final err = await DatabaseService.updateSingularTaskRow(
        taskId: task.id,
        status: 'Completed',
        submission: 'Accepted',
        updateByStaffLookupKey: state.userStaffAppId,
        completionDateAt: completedAt,
      );
      if (err != null && mounted) {
        await _showInfo('Could not mark task completed', err);
        return;
      }
      final completedTask = composite.updatedTask.copyWith(
        dbStatus: 'Completed',
        status: TaskStatus.done,
        submission: 'Accepted',
        completionDate: completedAt,
        updateDate: DateTime.now(),
        lastUpdated: DateTime.now(),
      );
      state.upsertTask(completedTask);
      if (mounted) {
        setState(() => _completionDate = completedAt);
      }
      AsanaBlockingLoadingOverlay.hide();
      if (mounted) _setSaving(false);
      // Invalidate the list reload started by Create before the next await.
      // That reload can still be in flight and would put the incomplete row
      // back over this completed one.
      _notifyChanged();
      unawaited(_refreshCompletedTaskSlide(completedTask));
      unawaited(_notifyEmail(
        'Task accepted email',
        (token) => BackendApi().notifyTaskAccepted(
          idToken: token,
          taskId: task.id,
          changes: [
            ...composite.changes,
            {
              'field': 'status',
              'oldValue': oldStatus.isNotEmpty ? oldStatus : 'Incomplete',
              'newValue': 'Completed',
            },
            {
              'field': 'submission',
              'oldValue': oldSubmission,
              'newValue': 'Accepted',
            },
          ],
          extraRecipientStaffKeys: assigneeChangeRecipientStaffKeys,
        ),
      ));
    } finally {
      AsanaBlockingLoadingOverlay.hide();
      if (mounted) _setSaving(false);
    }
  }

  Future<void> _refreshCompletedTaskSlide(Task completedTask) async {
    await _loadSubtasks();
    final fresh = await DatabaseService.fetchSingularTaskModelById(
      completedTask.id,
    );
    if (!mounted) return;
    final state = context.read<AppState>();
    final freshStatus = (fresh?.dbStatus ?? '').trim().toLowerCase();
    final rowAlreadyCompleted =
        freshStatus == 'completed' || freshStatus == 'complete';
    final shown = fresh != null && rowAlreadyCompleted
        ? fresh.copyWith(
            status: TaskStatus.done,
            completionDate: fresh.completionDate ?? completedTask.completionDate,
          )
        : completedTask;
    state.upsertTask(shown);
    _syncFromTask();
    setState(() => _completionDate = shown.completionDate);
  }

  Future<void> _submitTask(AppState state, Task task) async {
    if (await _blockAdminReadOnlyWrite()) return;
    if (await _suggestComplexityBeforeTaskWorkflowIfEmpty(state)) return;
    if (_subtasks.any(subtaskPreventsParentTaskSubmission)) {
      await _showInfo(
        'Sub-tasks incomplete',
        'Complete all sub-tasks before submitting.',
      );
      return;
    }
    _setSaving(true);
    AsanaBlockingLoadingOverlay.show(context);
    try {
      final assigneeChangeRecipientStaffKeys =
          _taskAssigneeChangeRecipientStaffKeys(task);
      final composite = await _savePendingTaskEditsForWorkflowEmail(
        state,
        task,
      );
      if (composite == null) return;
      final err = await DatabaseService.updateSingularTaskRow(
        taskId: task.id,
        submission: 'Submitted',
        updateByStaffLookupKey: state.userStaffAppId,
        stampSubmitDateNow: true,
      );
      if (err != null && mounted) {
        await _showInfo('Could not submit task', err);
        return;
      }
      state.replaceTask(
        composite.updatedTask.copyWith(
          submission: 'Submitted',
          submitDate: DateTime.now().toUtc(),
        ),
      );
      _notifyChanged();
      await _notifyEmail(
        'Task submission email',
        (token) => BackendApi().notifyTaskSubmission(
          idToken: token,
          taskId: task.id,
          changes: composite.changes,
          commentAddedText: composite.comment,
          taskCommentId: composite.commentId,
          extraRecipientStaffKeys: assigneeChangeRecipientStaffKeys,
        ),
      );
    } finally {
      AsanaBlockingLoadingOverlay.hide();
      if (mounted) _setSaving(false);
    }
  }

  Future<void> _acceptTask(AppState state, Task task) async {
    if (await _blockAdminReadOnlyWrite()) return;
    await _markCompleted(state, task);
  }

  Future<void> _returnTask(AppState state, Task task) async {
    if (await _blockAdminReadOnlyWrite()) return;
    if (await _suggestComplexityBeforeTaskWorkflowIfEmpty(state)) return;
    _setSaving(true);
    AsanaBlockingLoadingOverlay.show(context);
    try {
      final assigneeChangeRecipientStaffKeys =
          _taskAssigneeChangeRecipientStaffKeys(task);
      final composite = await _savePendingTaskEditsForWorkflowEmail(
        state,
        task,
      );
      if (composite == null) return;
      final changesForEmail = composite.changes
          .map((change) => Map<String, String>.from(change))
          .toList(growable: false);
      final commentForEmail = composite.comment;
      final err = await DatabaseService.updateSingularTaskRow(
        taskId: task.id,
        submission: 'Returned',
        updateByStaffLookupKey: state.userStaffAppId,
      );
      if (err != null && mounted) {
        await _showInfo('Could not return task', err);
        return;
      }
      state.replaceTask(composite.updatedTask.copyWith(submission: 'Returned'));
      _notifyChanged();
      await _notifyEmail(
        'Task returned email',
        (token) => BackendApi().notifyTaskReturned(
          idToken: token,
          taskId: task.id,
          changes: changesForEmail,
          commentAddedText: commentForEmail,
          extraRecipientStaffKeys: assigneeChangeRecipientStaffKeys,
        ),
      );
    } finally {
      AsanaBlockingLoadingOverlay.hide();
      if (mounted) _setSaving(false);
    }
  }

  bool _canUndoAcceptOrReturn(Task task) {
    if ((task.dbStatus ?? '').trim().toLowerCase() == 'deleted') return false;
    final s = task.submission?.trim().toLowerCase() ?? '';
    return s == 'accepted';
  }

  Future<void> _undoAcceptOrReturn(AppState state, Task task) async {
    if (await _blockAdminReadOnlyWrite()) return;
    if (await _suggestComplexityBeforeTaskWorkflowIfEmpty(state)) return;
    _setSaving(true);
    AsanaBlockingLoadingOverlay.show(context);
    try {
      final assigneeChangeRecipientStaffKeys =
          _taskAssigneeChangeRecipientStaffKeys(task);
      final oldStatus =
          (task.dbStatus ??
                  (task.status == TaskStatus.done ? 'Completed' : 'Incomplete'))
              .trim();
      final oldSubmission = task.submission?.trim().isNotEmpty == true
          ? task.submission!.trim()
          : 'Pending';
      final composite = await _savePendingTaskEditsForWorkflowEmail(
        state,
        task,
      );
      if (composite == null) return;
      final err = await DatabaseService.updateSingularTaskRow(
        taskId: task.id,
        status: 'Incomplete',
        submission: 'Pending',
        updateByStaffLookupKey: state.userStaffAppId,
        clearCompletionDate: true,
      );
      if (err != null && mounted) {
        await _showInfo('Could not undo task status', err);
        return;
      }
      state.replaceTask(
        composite.updatedTask.copyWith(
          dbStatus: 'Incomplete',
          status: TaskStatus.todo,
          submission: 'Pending',
          clearCompletionDate: true,
        ),
      );
      _notifyChanged();
      await _notifyEmail(
        'Task undo email',
        (token) => BackendApi().notifyTaskUndoSubmissionDecision(
          idToken: token,
          taskId: task.id,
          oldStatus: oldStatus.isNotEmpty ? oldStatus : 'Completed',
          oldSubmission: oldSubmission,
          changes: composite.changes,
          commentAddedText: composite.comment,
          extraRecipientStaffKeys: assigneeChangeRecipientStaffKeys,
        ),
      );
    } finally {
      AsanaBlockingLoadingOverlay.hide();
      if (mounted) _setSaving(false);
    }
  }

  Future<void> _undoDeleted(AppState state, Task task) async {
    if (await _blockAdminReadOnlyWrite()) return;
    if (await _suggestComplexityBeforeTaskWorkflowIfEmpty(state)) return;
    if (!await _confirmTaskCascade(task.id, HierarchyCascadeAction.restore)) {
      return;
    }
    _setSaving(true);
    AsanaBlockingLoadingOverlay.show(context);
    try {
      final assigneeChangeRecipientStaffKeys =
          _taskAssigneeChangeRecipientStaffKeys(task);
      final oldStatus =
          (task.dbStatus ??
                  (task.status == TaskStatus.done ? 'Completed' : 'Incomplete'))
              .trim();
      final err = await DatabaseService.updateSingularTaskRow(
        taskId: task.id,
        status: 'Incomplete',
        updateByStaffLookupKey: state.userStaffAppId,
      );
      if (err != null && mounted) {
        await _showInfo('Could not restore task', err);
        return;
      }
      final cascadeErr = await DatabaseService.markSubtasksRestoredForParentTask(
        taskId: task.id,
        updateByStaffLookupKey: state.userStaffAppId,
      );
      if (cascadeErr != null && mounted) {
        await _showInfo(
          'Task restored, but sub-tasks were not fully restored',
          cascadeErr,
        );
        return;
      }
      if (!await _commitExistingTaskInlineChanges(state, task)) return;
      state.replaceTask(
        task.copyWith(dbStatus: 'Incomplete', status: TaskStatus.todo),
      );
      _notifyChanged();
      await _loadSubtasks();
      await _notifyEmail(
        'Task restored email',
        (token) => BackendApi().notifyTaskRestored(
          idToken: token,
          taskId: task.id,
          changes: [
            {
              'field': 'status',
              'oldValue': oldStatus.isNotEmpty ? oldStatus : 'Deleted',
              'newValue': 'Incomplete',
            },
          ],
          extraRecipientStaffKeys: assigneeChangeRecipientStaffKeys,
        ),
      );
    } finally {
      AsanaBlockingLoadingOverlay.hide();
      if (mounted) _setSaving(false);
    }
  }

  Future<void> _deleteTask(AppState state, Task task) async {
    if (await _blockAdminReadOnlyWrite()) return;
    if (await _suggestComplexityBeforeTaskWorkflowIfEmpty(state)) return;
    final counts = await DatabaseService.countCascadeForTask(
      taskId: task.id,
      action: HierarchyCascadeAction.delete,
    );
    if (!mounted) return;
    final go = counts.hasChanges
        ? await confirmHierarchyCascadeIfNeeded(
            context: context,
            palette: widget.palette,
            action: HierarchyCascadeAction.delete,
            parentKind: 'task',
            counts: counts,
          )
        : await showAsanaConfirmDialog(
            context: context,
            title: 'Delete task?',
            content: 'This marks the task as deleted.',
            confirmText: 'Delete',
            isDestructive: true,
            palette: widget.palette,
          );
    if (go != true || !mounted) return;
    _setSaving(true);
    AsanaBlockingLoadingOverlay.show(context);
    try {
      final assigneeChangeRecipientStaffKeys =
          _taskAssigneeChangeRecipientStaffKeys(task);
      final oldStatus =
          (task.dbStatus ??
                  (task.status == TaskStatus.done ? 'Completed' : 'Incomplete'))
              .trim();
      final composite = await _savePendingTaskEditsForWorkflowEmail(
        state,
        task,
      );
      if (composite == null) return;
      final changesForEmail = composite.changes
          .map((change) => Map<String, String>.from(change))
          .toList(growable: true);
      final commentForEmail = composite.comment;
      final err = await DatabaseService.updateSingularTaskRow(
        taskId: task.id,
        status: 'Deleted',
        updateByStaffLookupKey: state.userStaffAppId,
      );
      if (err != null && mounted) {
        await _showInfo('Could not delete task', err);
        return;
      }
      await DatabaseService.markSubtasksDeletedForParentTask(
        taskId: task.id,
        updateByStaffLookupKey: state.userStaffAppId,
      );
      state.replaceTask(composite.updatedTask.copyWith(dbStatus: 'Deleted'));
      _notifyChanged();
      await _loadSubtasks();
      await _notifyEmail(
        'Task deleted email',
        (token) => BackendApi().notifyTaskDeleted(
          idToken: token,
          taskId: task.id,
          changes: [
            {
              'field': 'status',
              'oldValue': oldStatus.isNotEmpty ? oldStatus : 'Incomplete',
              'newValue': 'Deleted',
            },
            ...changesForEmail,
          ],
          commentAddedText: commentForEmail,
          extraRecipientStaffKeys: assigneeChangeRecipientStaffKeys,
        ),
      );
    } finally {
      AsanaBlockingLoadingOverlay.hide();
      if (mounted) _setSaving(false);
    }
  }

  Future<void> _pauseTask(AppState state, Task task) async {
    if (await _blockAdminReadOnlyWrite()) return;
    if (!_isCreator(state, task) || _taskDeleted(task) || _taskPaused(task)) {
      return;
    }
    if (await _suggestComplexityBeforeTaskWorkflowIfEmpty(state)) return;
    if (!await _confirmTaskCascade(task.id, HierarchyCascadeAction.pause)) {
      return;
    }
    _setSaving(true);
    AsanaBlockingLoadingOverlay.show(context);
    try {
      final assigneeChangeRecipientStaffKeys =
          _taskAssigneeChangeRecipientStaffKeys(task);
      final composite = await _savePendingTaskEditsForWorkflowEmail(
        state,
        task,
      );
      if (composite == null) return;
      final err = await DatabaseService.updateSingularTaskRow(
        taskId: task.id,
        updatePauseStatus: true,
        pauseStatus: 'Paused',
        updateByStaffLookupKey: state.userStaffAppId,
      );
      if (err != null && mounted) {
        await _showInfo('Could not pause task', err);
        return;
      }
      state.replaceTask(composite.updatedTask.copyWith(pauseStatus: 'Paused'));
      _notifyChanged();
      await _loadSubtasks();
      await _notifyEmail(
        'Task paused email',
        (token) => BackendApi().notifyTaskPaused(
          idToken: token,
          taskId: task.id,
          changes: composite.changes,
          commentAddedText: composite.comment,
          extraRecipientStaffKeys: assigneeChangeRecipientStaffKeys,
        ),
      );
    } finally {
      AsanaBlockingLoadingOverlay.hide();
      if (mounted) _setSaving(false);
    }
  }

  Future<void> _resumeTask(AppState state, Task task) async {
    if (await _blockAdminReadOnlyWrite()) return;
    if ((!_isCreator(state, task) && !_isPic(state, task)) ||
        !_taskPaused(task) ||
        _taskProjectPaused(state, task) ||
        _taskSubprojectPaused(state, task)) {
      return;
    }
    if (await _suggestComplexityBeforeTaskWorkflowIfEmpty(state)) return;
    if (!await _confirmTaskCascade(task.id, HierarchyCascadeAction.resume)) {
      return;
    }
    _setSaving(true);
    AsanaBlockingLoadingOverlay.show(context);
    try {
      final assigneeChangeRecipientStaffKeys =
          _taskAssigneeChangeRecipientStaffKeys(task);
      final composite = await _savePendingTaskEditsForWorkflowEmail(
        state,
        task,
      );
      if (composite == null) return;
      final err = await DatabaseService.updateSingularTaskRow(
        taskId: task.id,
        updatePauseStatus: true,
        pauseStatus: 'Not Paused',
        updateByStaffLookupKey: state.userStaffAppId,
      );
      if (err != null && mounted) {
        await _showInfo('Could not resume task', err);
        return;
      }
      state.replaceTask(
        composite.updatedTask.copyWith(pauseStatus: 'Not Paused'),
      );
      _notifyChanged();
      await _loadSubtasks();
      await _notifyEmail(
        'Task resumed email',
        (token) => BackendApi().notifyTaskResumed(
          idToken: token,
          taskId: task.id,
          changes: composite.changes,
          commentAddedText: composite.comment,
          extraRecipientStaffKeys: assigneeChangeRecipientStaffKeys,
        ),
      );
    } finally {
      AsanaBlockingLoadingOverlay.hide();
      if (mounted) _setSaving(false);
    }
  }

  Task _buildUpdatedTask(Task task, {required bool clearProject}) {
    String? projectName = task.projectName;
    final selProj = _selectedProjectId?.trim();
    if (clearProject) {
      projectName = null;
    } else if (selProj != null && selProj.isNotEmpty) {
      for (final p in _myProjects) {
        if (p.id == selProj) {
          projectName = p.name.trim();
          break;
        }
      }
    }
    return task.copyWith(
      name: _nameController.text.trim(),
      description: stripInlineImageMarkers(_descController.text),
      assigneeIds: _effectiveAssigneeIdsForSave(),
      pic: _picAssigneeId,
      priority: _localPriority,
      complexity: _localComplexity,
      commencementStatus: _localCommencementStatus,
      startDate: _startDate,
      endDate: _dueDate,
      projectId: clearProject ? null : _selectedProjectId,
      projectName: projectName,
      clearProject: clearProject,
      subprojectId: _selectedSubprojectId,
      subprojectName: context.read<AppState>().subprojectById(_selectedSubprojectId)?.name,
      clearSubproject: clearProject ||
          (_selectedSubprojectId?.trim().isEmpty ?? true),
      changeDueReason: _needsChangeDueReason()
          ? _reasonController.text.trim()
          : null,
      commencementNote: _commencementNoteForSave(),
      completionDate: _completionDate,
      updateDate: DateTime.now(),
      lastUpdated: DateTime.now(),
    );
  }

  List<({String? id, String? url, String? filename, String? description})>
  _fileAttachmentPayload() {
    return _attachments
        .where((a) => !a.isPendingFile && !_draftShowsAsWebsiteLink(a))
        .map((a) {
          final url = a.urlController.text.trim();
          final desc = a.descController.text.trim();
          return (
            id: a.id,
            url: url.isEmpty ? null : url,
            filename: desc.isEmpty ? null : desc,
            description: desc.isEmpty ? null : desc,
          );
        })
        .where((r) => (r.url ?? '').isNotEmpty)
        .toList();
  }

  List<({String? id, String? url, String? label})> _urlAttachmentPayload() {
    return _attachments
        .where((a) => !a.isPendingFile && _draftShowsAsWebsiteLink(a))
        .map((a) {
          final url = a.urlController.text.trim();
          final desc = a.descController.text.trim();
          return (
            id: a.id,
            url: url.isEmpty ? null : url,
            label: desc.isEmpty ? url : desc,
          );
        })
        .where((r) => (r.url ?? '').isNotEmpty)
        .toList();
  }

  Future<String?> _replaceTaskAttachments(String taskId) async {
    final fileErr = await DatabaseService.replaceFileAttachments(
      entityType: 'task',
      entityId: taskId,
      rows: _fileAttachmentPayload(),
    );
    if (fileErr != null) return fileErr;
    return DatabaseService.replaceUrlAttachments(
      entityType: 'task',
      entityId: taskId,
      rows: _urlAttachmentPayload(),
    );
  }

  List<_AttachmentDraft> get _fileAttachments => _attachments
      .where((a) => a.isPendingFile || !_draftShowsAsWebsiteLink(a))
      .toList();

  List<_AttachmentDraft> get _urlAttachments => _attachments
      .where((a) => !a.isPendingFile && _draftShowsAsWebsiteLink(a))
      .toList();

  Widget _attachmentFieldLabel({
    required String label,
    required bool showAdd,
    required bool enabled,
    required String tooltip,
    required void Function(BuildContext buttonContext)? onAdd,
    LayerLink? anchorLink,
  }) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(child: Text(label, style: asanaDetailLabelStyle(context))),
        if (showAdd) ...[
          const SizedBox(width: 8),
          AsanaDetailCircleAddButton(
            onTap: onAdd,
            enabled: enabled,
            tooltip: tooltip,
            size: 22,
            anchorLink: anchorLink,
          ),
        ],
      ],
    );
  }

  Widget _attachmentValueList(
    BuildContext context,
    List<_AttachmentDraft> attachments, {
    required bool createMode,
    required bool allowRemove,
    BuildContext? editAnchorContext,
  }) {
    if (attachments.isEmpty) return const SizedBox.shrink();
    final imageAttachments = attachments
        .where(
          (e) => !_draftShowsAsWebsiteLink(e) && _attachmentDraftIsImage(e),
        )
        .toList();
    final otherAttachments = attachments
        .where(
          (e) => _draftShowsAsWebsiteLink(e) || !_attachmentDraftIsImage(e),
        )
        .toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (imageAttachments.isNotEmpty)
          Padding(
            padding: EdgeInsets.only(
              bottom: otherAttachments.isNotEmpty ? 8 : 0,
            ),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: imageAttachments
                  .map(
                    (e) => _attachmentDraftTile(
                      context,
                      e,
                      createMode: createMode,
                      allowRemove: allowRemove,
                      editAnchorContext: editAnchorContext,
                    ),
                  )
                  .toList(),
            ),
          ),
        ...otherAttachments.map(
          (e) => _attachmentDraftTile(
            context,
            e,
            createMode: createMode,
            allowRemove: allowRemove,
            editAnchorContext: editAnchorContext,
          ),
        ),
      ],
    );
  }

  Widget _attachmentTwoColumnRow({
    required String label,
    required List<_AttachmentDraft> attachments,
    required bool createMode,
    required bool showAdd,
    required bool addEnabled,
    required String addTooltip,
    required void Function(BuildContext buttonContext)? onAdd,
    void Function(List<PickedFileBytes> files)? onDropFiles,
    LayerLink? addAnchorLink,
    bool allowRemove = true,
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
            child: _attachmentFieldLabel(
              label: label,
              showAdd: showAdd,
              enabled: addEnabled,
              tooltip: addTooltip,
              onAdd: onAdd,
              anchorLink: addAnchorLink,
            ),
          ),
          Expanded(
            child: asanaAttachmentValuesWithFileDrop(
              enabled: addEnabled,
              onDropFiles: onDropFiles,
              child: _attachmentValueList(
                context,
                attachments,
                createMode: createMode,
                allowRemove: allowRemove,
                editAnchorContext: editAnchorContext,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _attachmentDraftTile(
    BuildContext context,
    _AttachmentDraft e, {
    required bool createMode,
    required bool allowRemove,
    BuildContext? editAnchorContext,
  }) {
    if (e.isPendingFile) {
      final name = e.pendingFilename?.trim().isNotEmpty == true
          ? e.pendingFilename!.trim()
          : 'File';
      return AsanaAttachmentDraftTile(
        isWebsiteLink: false,
        title: name,
        subtitle: createMode
            ? 'Uploads when you create the task'
            : 'Uploads when you save',
        enabled: !_saving,
        onRemove: allowRemove ? () => _removeAttachmentDraft(e) : null,
        imageBytes: e.pendingBytes,
        mimeType: e.mimeType,
        showImagePreview: _shouldAttemptAttachmentImagePreview(e),
      );
    }
    final url = e.urlController.text.trim();
    if (url.isEmpty) return const SizedBox.shrink();
    final desc = e.descController.text.trim();
    final isLink = _draftShowsAsWebsiteLink(e);
    final title = desc.isNotEmpty ? desc : url;
    final canRemove =
        allowRemove &&
        (isLink ||
            AttachmentUploadService.storageDownloadUrlBelongsToCurrentUser(
              url,
            ));
    return AsanaAttachmentDraftTile(
      isWebsiteLink: isLink,
      title: title,
      url: url,
      enabled: !_saving,
      onRemove: canRemove ? () => _removeAttachmentDraft(e) : null,
      onEditLink: isLink && editAnchorContext != null
          ? () => _editAttachmentLink(editAnchorContext, e)
          : null,
      onDownload: !isLink
          ? () => openAttachmentUrl(context, url, displayFileName: title)
          : null,
      imageBytes: e.pendingBytes,
      mimeType: e.mimeType,
      showImagePreview: !isLink && _attachmentDraftIsImage(e),
    );
  }

  String _creatorDisplayName(AppState state) {
    final id = state.userStaffAppId?.trim();
    if (id == null || id.isEmpty) return '';
    return _nameFor(state, id);
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final chrome = AsanaSlideChrome(widget.palette);
    if (!widget.createMode) {
      final task = state.taskById(widget.taskId ?? '');
      if (task == null) {
        return SizedBox.expand(
          child: ColoredBox(
            color: chrome.body,
            child: const Center(child: Text('Task not found')),
          ),
        );
      }
      return _buildTaskBody(context, state, task, chrome);
    }
    return _buildCreateBody(context, state, chrome);
  }

  DateTime _dateOnly(DateTime d) => DateTime(d.year, d.month, d.day);

  List<({String url, String description})> _websiteAttachmentsForAi() {
    return _attachments
        .where((a) => a.isWebsiteLink)
        .map(
          (a) => (
            url: a.urlController.text.trim(),
            description: a.descController.text.trim(),
          ),
        )
        .where((w) => w.url.isNotEmpty)
        .toList();
  }

  AsanaTaskAiFormSnapshot _aiFormSnapshot(
    AppState state, {
    required bool canSuggestAssignees,
  }) {
    final assigneesLabel = _visibleAssigneeIdsForPicker()
        .map((id) => _labelForAssigneeId(id, state))
        .where((n) => n.isNotEmpty)
        .join(', ');
    final picLabel = _picAssigneeId != null
        ? _labelForAssigneeId(_picAssigneeId!, state)
        : '';
    var projectDescription = '';
    for (final p in _myProjects) {
      if (p.id == _selectedProjectId) {
        projectDescription = p.description.trim();
        break;
      }
    }
    return AsanaTaskAiFormSnapshot(
      name: _nameController.text.trim(),
      description: stripInlineImageMarkers(_descController.text),
      commentDraft: stripInlineImageMarkers(_commentController.text),
      projectLabel: _projectLabelForDraft(),
      projectDescription: projectDescription,
      assigneesLabel: assigneesLabel,
      picLabel: picLabel,
      priority: _localPriority,
      complexity: _localComplexity?.trim() ?? '',
      commencementStatus: _localCommencementStatus,
      startDate: _startDate,
      dueDate: _dueDate,
      reason: _reasonController.text.trim(),
      projects: _myProjects
          .map((p) => (id: p.id, name: p.name.trim()))
          .where((p) => p.name.isNotEmpty)
          .toList(),
      staff: _pickerStaff
          .map((s) => (id: s.assigneeId, name: s.name.trim()))
          .where((s) => s.name.isNotEmpty)
          .toList(),
      canSuggestProject: _myProjects.isNotEmpty,
      canSuggestAssignees: canSuggestAssignees,
      selectedAssigneeIds: _visibleAssigneeIdsForPicker(),
      selectedProjectId: _selectedProjectId,
      picAssigneeId: _picAssigneeId,
      websiteAttachments: _websiteAttachmentsForAi(),
      canSuggestRecurrence: widget.createMode,
      recurrenceEnabled: _recurrenceExpanded,
      recurrence: _recurrence,
    );
  }

  AsanaTaskAiApply _aiApplyHandlers() {
    return AsanaTaskAiApply(
      applyName: (v) => setState(() => _nameController.text = v),
      applyDescription: (v) => setState(() => _descController.text = v),
      applyProject: (id) {
        setState(() {
          _selectedProjectId = id;
          _syncSubprojectToSelectedProject(context.read<AppState>());
        });
        _publishAssigneeSnapshot();
      },
      applyAssignees: (ids) => setState(() {
        _selectedAssigneeIds
          ..clear()
          ..addAll(ids);
        _syncPicAfterAssigneesChange();
      }),
      applyPic: (id) => setState(() {
        final previousPic = _picAssigneeId?.trim();
        if (previousPic != null && previousPic.isNotEmpty) {
          _selectedAssigneeIds.remove(previousPic);
        }
        _picAssigneeId = id;
        _selectedAssigneeIds.add(id);
      }),
      applyPriority: (p) => setState(() => _localPriority = p),
      applyCommencementStatus: (v) => setState(() {
        _localCommencementStatus = normalizeCommencementStatus(v);
        if (_toBeCommenced) {
          _startDate = null;
          _dueDate = null;
        } else {
          _restoreDefaultDatesIfMissing();
        }
      }),
      applyComplexity: (v) => setState(() => _localComplexity = v),
      applyStartDate: (d) => setState(() => _startDate = _dateOnly(d)),
      applyDueDate: (d) => setState(() => _dueDate = _dateOnly(d)),
      applyReason: (v) => setState(() => _reasonController.text = v),
      applyWebsiteLink: (url, desc) => setState(() {
        _attachments.add(
          _AttachmentDraft(url: url, desc: desc, isWebsiteLink: true),
        );
      }),
      applyComment: (v) => setState(() => _commentController.text = v),
      applyRecurrence: _applyRecurrenceFromAi,
    );
  }

  void _applyRecurrenceFromAi(
    AsanaRecurrenceDraft draft, {
    required bool enabled,
  }) {
    setState(() {
      if (enabled && _toBeCommenced) {
        _localCommencementStatus = commencementCommenced;
        _restoreDefaultDatesIfMissing();
      }
      _recurrenceExpanded = enabled;
      if (enabled) {
        _recurrence = draft;
        _recurrenceSeeded = true;
      }
    });
  }

  void _ensureTaskAi(AppState state, {required bool canSuggestAssignees}) {
    _taskAiCanSuggestAssignees = canSuggestAssignees;
    _taskAi ??= AsanaTaskAiController(
      mode: AsanaTaskAiAssistantMode.taskFields,
      readOnly: () => _saving,
      auditContext: () => AsanaAiAuditContext(
        entityType: 'task',
        entityId: widget.createMode ? null : widget.taskId,
        staffId: state.userStaffId,
        staffDisplayName: _creatorDisplayName(state),
        actionType: widget.createMode ? 'create' : 'update',
      ),
      formSnapshot: () => _aiFormSnapshot(
        state,
        canSuggestAssignees: _taskAiCanSuggestAssignees,
      ),
      apply: _aiApplyHandlers(),
    );
  }

  void _ensureCommentAi(Task task) {
    _commentAi ??= AsanaTaskAiController(
      mode: AsanaTaskAiAssistantMode.commentOnly,
      readOnly: () => _saving,
      auditContext: () => AsanaAiAuditContext(
        entityType: 'task',
        entityId: task.id,
        staffId: context.read<AppState>().userStaffId,
        staffDisplayName: _creatorDisplayName(context.read<AppState>()),
        actionType: 'update',
      ),
      commentSnapshot: () => AsanaCommentAiFormSnapshot(
        taskName: task.name.trim().isNotEmpty
            ? task.name.trim()
            : _nameController.text.trim(),
        currentComment: _commentController.text,
        websiteAttachments: _websiteAttachmentsForAi(),
      ),
      onApplyComment: (v) => setState(() => _commentController.text = v),
      onApplyWebsiteLink: _applyWebsiteLinkFromAi,
    );
  }

  void _applyWebsiteLinkFromAi(String url, String desc) {
    setState(() {
      _attachments.add(
        _AttachmentDraft(
          id: 'ai_${DateTime.now().millisecondsSinceEpoch}',
          url: url,
          desc: desc,
          isWebsiteLink: true,
        ),
      );
    });
  }

  Widget? _buildSlideFooterStack({
    required AsanaSlideChrome chrome,
    required Widget? actionBar,
    AsanaTaskAiController? aiController,
  }) {
    if (aiController == null && actionBar == null) return null;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (aiController != null)
          AsanaTaskAiDock(
            controller: aiController,
            palette: widget.palette,
            footerBorder: chrome.footerBorder,
          ),
        if (actionBar != null)
          AsanaDetailSlideFooter(
            backgroundColor: chrome.footer,
            borderColor: chrome.footerBorder,
            child: actionBar,
          ),
      ],
    );
  }

  Widget _aiSuggestions(
    AsanaTaskAiFieldKey key, {
    AsanaTaskAiController? controller,
  }) {
    final c = controller ?? _taskAi;
    if (c == null) return const SizedBox.shrink();
    return AsanaTaskAiInlineSuggestions(
      controller: c,
      fieldKey: key,
      palette: widget.palette,
    );
  }

  Widget _buildCreateBody(
    BuildContext context,
    AppState state,
    AsanaSlideChrome chrome,
  ) {
    final canEdit = !state.adminViewMode;
    if (canEdit) _ensureTaskAi(state, canSuggestAssignees: true);
    return AsanaDetailSlideScaffold(
      backgroundColor: chrome.body,
      footer: _buildSlideFooterStack(
        chrome: chrome,
        aiController: canEdit ? _taskAi : null,
        actionBar: canEdit
            ? _ActionBar(
                createMode: true,
                saving: _saving,
                palette: widget.palette,
                onPrimary: () => _createTask(state),
              )
            : null,
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AsanaHoverTextField(
            controller: _nameController,
            canEdit: canEdit,
            readOnly: _saving,
            showOutline: false,
            maxLines: 6,
            minLines: 1,
            hintText: 'Please fill in task name',
            style: asanaDetailTitleStyle(context),
          ),
          _aiSuggestions(AsanaTaskAiFieldKey.taskName),
          const SizedBox(height: 12),
          AsanaDetailLabelValue(
            label: 'Description',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                AsanaFileDropRegion(
                  enabled: canEdit && !_saving,
                  imagesOnly: true,
                  onFiles: (files, rejected) => _stageInlineImage(
                    entityType: 'task_description',
                    entityId: 'draft_description',
                    files: files,
                    rejectedNonImages: rejected,
                  ),
                  child: AsanaHoverTextField(
                    controller: _descController,
                    canEdit: canEdit,
                    readOnly: _saving,
                    showOutline: false,
                    maxLines: 8,
                    minLines: 3,
                    hintText: 'Please fill in task description',
                    style: asanaDetailMultilineValueStyle(context),
                  ),
                ),
                InlineImageToolbar(
                  enabled: canEdit && !_saving,
                  onAdd: _addDraftTaskDescriptionInlineImage,
                ),
                InlineImagePreviewList(
                  images: _inlinePreviewItems(
                    entityType: 'task_description',
                    entityId: 'draft_description',
                    saved: const [],
                  ),
                  onRemove: _removeInlineImagePreview,
                ),
              ],
            ),
          ),
          _aiSuggestions(AsanaTaskAiFieldKey.description),
          AsanaDetailTwoColumnRow(
            label: 'Project',
            child: _myProjects.isNotEmpty
                ? AsanaHoverTapValue(
                    anchorLink: _projectAnchorLink,
                    value: _projectLabelForDraft(),
                    canEdit: canEdit,
                    emptyPlaceholder: 'Select project (optional)',
                    onTap: canEdit ? _pickProject : null,
                  )
                : const AsanaDetailPlainValue(text: ''),
          ),
          _aiSuggestions(AsanaTaskAiFieldKey.project),
          if (_showSubprojectField(state))
            AsanaDetailTwoColumnRow(
              label: 'Sub-project',
              child: AsanaHoverTapValue(
                anchorLink: _subprojectAnchorLink,
                value: _subprojectLabel(state),
                canEdit: canEdit,
                emptyPlaceholder: 'Select sub-project (optional)',
                onTap: canEdit ? _pickSubproject : null,
              ),
            ),
          ..._buildAssigneePicSection(
            context,
            state,
            canEditAssignees: canEdit,
            canEditPic: canEdit,
            creatorLabel: _creatorDisplayName(state),
            canChooseCreator: canEdit && state.directorOrAbove,
            showAiSuggestions: canEdit,
          ),
          AsanaDetailTwoColumnRow(
            label: 'Priority',
            labelTrailing: AsanaPriorityInfoButton(palette: widget.palette),
            child: Builder(
              builder: (anchorContext) => CompositedTransformTarget(
                link: _priorityAnchorLink,
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: MouseRegion(
                    cursor: canEdit
                        ? SystemMouseCursors.click
                        : SystemMouseCursors.basic,
                    child: GestureDetector(
                      onTap: !canEdit || _saving
                          ? null
                          : () => _pickPriority(anchorContext),
                      child: AsanaPriorityChip(priority: _localPriority),
                    ),
                  ),
                ),
              ),
            ),
          ),
          _aiSuggestions(AsanaTaskAiFieldKey.priority),
          AsanaDetailTwoColumnRow(
            label: 'Status',
            labelTrailing: AsanaStatusInfoButton(
              palette: widget.palette,
              entityLabel: 'task',
            ),
            child: const AsanaDetailStatusPill(status: 'Incomplete'),
          ),
          AsanaDetailTwoColumnRow(
            label: 'Commence',
            labelTrailing: AsanaCommencementInfoButton(
              palette: widget.palette,
              entityLabel: 'task',
            ),
            child: Builder(
              builder: (anchorContext) => CompositedTransformTarget(
                link: _commencementAnchorLink,
                child: GestureDetector(
                  onTap: !canEdit || _saving
                      ? null
                      : () => _pickCommencementStatus(anchorContext),
                  child: AsanaDetailCommencementPill(
                    status: _localCommencementStatus,
                  ),
                ),
              ),
            ),
          ),
          _aiSuggestions(AsanaTaskAiFieldKey.commencementStatus),
          _commencementNoteSection(canEdit: canEdit),
          AsanaDetailTwoColumnRow(
            label: 'Complexity',
            labelTrailing: AsanaComplexityInfoButton(palette: widget.palette),
            child: AsanaComplexityFieldValue(
              value: _localComplexity,
              canEdit: canEdit && !_saving,
              anchorLink: _complexityAnchorLink,
              onTap: _pickComplexity,
            ),
          ),
          _aiSuggestions(AsanaTaskAiFieldKey.complexity),
          if (!_recurrenceActive) ...[
            AsanaDetailTwoColumnRow(
              label: 'Start date',
              child: AsanaHoverTapValue(
                value: _formatDate(_startDate),
                canEdit: canEdit,
                emptyPlaceholder: 'Today',
                maxLines: 2,
                softWrap: true,
                overflow: TextOverflow.visible,
                shrinkToContent: false,
                onTap: !canEdit || _saving ? null : _pickStartDueRange,
              ),
            ),
            _aiSuggestions(AsanaTaskAiFieldKey.startDate),
            AsanaDetailTwoColumnRow(
              label: 'Due date',
              child: AsanaHoverTapValue(
                value: _formatDate(_dueDate),
                canEdit: canEdit,
                maxLines: 2,
                softWrap: true,
                overflow: TextOverflow.visible,
                shrinkToContent: false,
                onTap: !canEdit || _saving ? null : _pickStartDueRange,
              ),
            ),
            _aiSuggestions(AsanaTaskAiFieldKey.dueDate),
          ],
          if (canEdit && widget.createMode && !_toBeCommenced)
            AsanaRecurrenceCreateSection(
              expanded: _recurrenceExpanded,
              draft: _recurrence,
              canEdit: canEdit && !_saving,
              infoButton: AsanaRecurrenceInfoButton(palette: widget.palette),
              onToggle: _toggleRecurrence,
              onChanged: () => setState(() {}),
              onPickStartAt: _pickRecurrenceStartAt,
              onPickEndBy: _pickRecurrenceEndBy,
              defaultWorkingDays: workingDaysInclusiveForPriority(
                _localPriority,
              ),
              reasonController: _reasonController,
              reasonReadOnly: _saving,
            ),
          if (canEdit && widget.createMode)
            _aiSuggestions(AsanaTaskAiFieldKey.recurrence),
          if (!_recurrenceActive && _needsChangeDueReason())
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                AsanaDetailTwoColumnRow(
                  label: 'Reason',
                  crossAxisAlignment: CrossAxisAlignment.start,
                  child: AsanaHoverTextField(
                    controller: _reasonController,
                    canEdit: canEdit,
                    readOnly: _saving,
                    showOutline: true,
                    maxLines: 4,
                    minLines: 2,
                    hintText: 'Required for this due date span',
                    style: asanaDetailMultilineValueStyle(context),
                  ),
                ),
                _aiSuggestions(AsanaTaskAiFieldKey.reason),
              ],
            ),
          const AsanaDetailTwoColumnRow(
            label: 'Submission',
            child: AsanaDetailSubmissionPill(submission: 'Pending'),
          ),
          _attachmentTwoColumnRow(
            label: 'Files',
            attachments: _fileAttachments,
            createMode: true,
            showAdd: canEdit,
            addEnabled: canEdit && !_saving,
            addTooltip: 'Add file',
            onAdd: (_) => _addFileAttachment(),
            onDropFiles: (files) => _addFileAttachment(dropped: files),
            allowRemove: canEdit,
          ),
          _attachmentTwoColumnRow(
            label: 'Links',
            attachments: _urlAttachments,
            createMode: true,
            showAdd: canEdit,
            addEnabled: canEdit && !_saving,
            addTooltip: 'Add link',
            addAnchorLink: _attachmentAddAnchorLink,
            onAdd: _addUrlAttachment,
            allowRemove: canEdit,
            editAnchorContext: context,
          ),
          _aiSuggestions(AsanaTaskAiFieldKey.websiteLink),
          AsanaDetailLabelValue(
            label: 'Comments',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                AsanaFileDropRegion(
                  enabled: canEdit && !_saving,
                  imagesOnly: true,
                  onFiles: (files, rejected) => _stageInlineImage(
                    entityType: 'task_comment',
                    entityId: 'draft',
                    files: files,
                    rejectedNonImages: rejected,
                  ),
                  child: AsanaHoverTextField(
                    controller: _commentController,
                    canEdit: canEdit,
                    readOnly: _saving,
                    showOutline: true,
                    maxLines: 4,
                    minLines: 2,
                    hintText: 'Optional comment',
                    style: asanaDetailMultilineValueStyle(context),
                  ),
                ),
                InlineImageToolbar(
                  enabled: canEdit && !_saving,
                  onAdd: _addDraftCommentInlineImage,
                ),
                InlineImagePreviewList(
                  images: _inlinePreviewItems(
                    entityType: 'task_comment',
                    entityId: 'draft',
                    saved: const [],
                  ),
                  onRemove: canEdit ? _removeInlineImagePreview : null,
                ),
              ],
            ),
          ),
          _aiSuggestions(AsanaTaskAiFieldKey.comment),
        ],
      ),
    );
  }

  Widget _buildTaskBody(
    BuildContext context,
    AppState state,
    Task task,
    AsanaSlideChrome chrome,
  ) {
    final adminReadOnly = state.adminViewMode;
    final isCreator = !adminReadOnly && _isCreator(state, task);
    final isPic = !adminReadOnly && _isPic(state, task);
    final isAssigneeOnly =
        !adminReadOnly &&
        _isTaskAssignee(state, task) &&
        !_isCreator(state, task) &&
        !_isPic(state, task);
    final canEdit = !adminReadOnly && _canEditMetadata(state, task);
    final tc = widget.palette.tableColors;
    final effectivelyPaused = _taskEffectivelyPaused(state, task);

    final showActionFooter = _ActionBar.hasVisibleActions(
      createMode: false,
      task: task,
      isCreator: isCreator,
      isPic: isPic,
      isAssigneeOnly: isAssigneeOnly,
      canDelete: isCreator,
      canMarkComplete: !effectivelyPaused && _canMarkComplete(task),
      canUndoAcceptOrReturn: !effectivelyPaused && _canUndoAcceptOrReturn(task),
      canPause:
          isCreator &&
          !_taskDeleted(task) &&
          !effectivelyPaused &&
          !_taskCompleted(task),
      canResume:
          (isCreator || isPic) &&
          _taskPaused(task) &&
          !_taskProjectPaused(state, task) &&
          !_taskSubprojectPaused(state, task),
      workflowPaused: effectivelyPaused,
    );

    final showCommentAi =
        !adminReadOnly && _canWriteComments(state, task) && !canEdit;
    if (canEdit) {
      _ensureTaskAi(state, canSuggestAssignees: true);
    }
    if (showCommentAi) {
      _ensureCommentAi(task);
    }
    final aiController = canEdit
        ? _taskAi
        : (showCommentAi ? _commentAi : null);
    final actionBar = showActionFooter
        ? _ActionBar(
            createMode: false,
            saving: _saving,
            palette: widget.palette,
            state: state,
            task: task,
            isCreator: isCreator,
            isPic: isPic,
            isAssigneeOnly: isAssigneeOnly,
            canDelete: isCreator,
            onUpdate: () => _save(state, task),
            onMarkComplete: () => _markCompleted(state, task),
            onSubmit: () => _submitTask(state, task),
            onAccept: () => _acceptTask(state, task),
            onReturn: () => _returnTask(state, task),
            onDelete: () => _deleteTask(state, task),
            onPause: () => _pauseTask(state, task),
            onResume: () => _resumeTask(state, task),
            onUndoAcceptOrReturn: () => _undoAcceptOrReturn(state, task),
            onUndoDeleted: () => _undoDeleted(state, task),
            canMarkComplete: !effectivelyPaused && _canMarkComplete(task),
            canUndoAcceptOrReturn:
                !effectivelyPaused && _canUndoAcceptOrReturn(task),
            canPause:
                isCreator &&
                !_taskDeleted(task) &&
                !effectivelyPaused &&
                !_taskCompleted(task),
            canResume:
          (isCreator || isPic) &&
          _taskPaused(task) &&
          !_taskProjectPaused(state, task) &&
          !_taskSubprojectPaused(state, task),
            workflowPaused: effectivelyPaused,
          )
        : null;

    return AsanaDetailSlideScaffold(
      backgroundColor: chrome.body,
      footer: adminReadOnly
          ? null
          : _buildSlideFooterStack(
              chrome: chrome,
              aiController: aiController,
              actionBar: actionBar,
            ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AsanaHoverTextField(
            controller: _nameController,
            canEdit: canEdit,
            readOnly: _saving,
            showOutline: false,
            maxLines: 6,
            minLines: 1,
            style: asanaDetailTitleStyle(context),
          ),
          if (canEdit) _aiSuggestions(AsanaTaskAiFieldKey.taskName),
          const SizedBox(height: 12),
          AsanaDetailLabelValue(
            label: 'Description',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                AsanaFileDropRegion(
                  enabled: canEdit && !_saving,
                  imagesOnly: true,
                  onFiles: (files, rejected) => _stageInlineImage(
                    entityType: 'task_description',
                    entityId: task.id,
                    files: files,
                    rejectedNonImages: rejected,
                  ),
                  child: AsanaHoverTextField(
                    controller: _descController,
                    canEdit: canEdit,
                    readOnly: _saving,
                    showOutline: false,
                    maxLines: 8,
                    minLines: 2,
                    hintText: 'Please fill in task description',
                    style: asanaDetailMultilineValueStyle(context),
                  ),
                ),
                if (canEdit)
                  InlineImageToolbar(
                    enabled: !_saving,
                    onAdd: () => _addTaskDescriptionInlineImage(task),
                  ),
                InlineImagePreviewList(
                  images: _inlinePreviewItems(
                    entityType: 'task_description',
                    entityId: task.id,
                    saved: _descriptionInlineImages,
                  ),
                  onRemove: _removeInlineImagePreview,
                ),
              ],
            ),
          ),
          if (canEdit) _aiSuggestions(AsanaTaskAiFieldKey.description),
          AsanaDetailTwoColumnRow(
            label: 'Project',
            child: canEdit && _myProjects.isNotEmpty
                ? AsanaHoverTapValue(
                    anchorLink: _projectAnchorLink,
                    value: _projectLabel(task),
                    canEdit: true,
                    emptyPlaceholder: 'Select project (optional)',
                    onTap: _pickProject,
                  )
                : AsanaDetailPlainValue(text: task.projectName?.trim() ?? ''),
          ),
          if (canEdit) _aiSuggestions(AsanaTaskAiFieldKey.project),
          if (_showSubprojectField(state))
            AsanaDetailTwoColumnRow(
              label: 'Sub-project',
              child: canEdit
                  ? AsanaHoverTapValue(
                      anchorLink: _subprojectAnchorLink,
                      value: _subprojectLabel(state),
                      canEdit: true,
                      emptyPlaceholder: 'Select sub-project (optional)',
                      onTap: _pickSubproject,
                    )
                  : AsanaDetailPlainValue(text: _subprojectLabel(state)),
            ),
          ..._buildAssigneePicSection(
            context,
            state,
            canEditAssignees: canEdit,
            canEditPic: canEdit && !_picSelfLockApplies(state, task),
            creatorLabel: task.createByStaffName?.trim() ?? '',
            canChooseCreator: !state.adminViewMode &&
                state.directorOrAbove &&
                _creatorInactive,
            readOnlyAssigneesText: task.assigneeIds
                .where((id) => (task.pic ?? '').trim() != id.trim())
                .map((id) => _nameFor(state, id))
                .where((n) => n.isNotEmpty)
                .join(', '),
            readOnlyPicText: _nameFor(state, task.pic),
            showAiSuggestions: canEdit,
          ),
          AsanaDetailSectionHeader(
            title: 'Sub-tasks',
            showAddButton:
                !adminReadOnly &&
                widget.onPushCreateSubtask != null &&
                _canCreateSubtask(state, task),
            addTooltip: 'Create sub-task',
            onAdd:
                widget.onPushCreateSubtask == null ||
                    adminReadOnly ||
                    !_canCreateSubtask(state, task)
                ? null
                : (_) => widget.onPushCreateSubtask!(),
            addEnabled:
                !adminReadOnly &&
                _canCreateSubtask(state, task) &&
                !_saving &&
                widget.onPushCreateSubtask != null,
          ),
          if (_subtasks.isNotEmpty)
            LayoutBuilder(
              builder: (context, constraints) {
                return AsanaDetailSubtaskList(
                  viewportWidth: constraints.maxWidth,
                  subtasks: _subtasks,
                  tableColors: tc,
                  appState: state,
                  nameAndDueOnly: true,
                  parentPaused: _taskEffectivelyPaused(state, task),
                  onOpenSubtask: widget.onPushSubtask,
                );
              },
            ),
          if (_subtasks.isNotEmpty) const SizedBox(height: 8),
          AsanaDetailTwoColumnRow(
            label: 'Priority',
            labelTrailing: AsanaPriorityInfoButton(palette: widget.palette),
            child: Builder(
              builder: (anchorContext) => CompositedTransformTarget(
                link: _priorityAnchorLink,
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: canEdit
                      ? MouseRegion(
                          cursor: SystemMouseCursors.click,
                          child: GestureDetector(
                            onTap: _saving
                                ? null
                                : () => _pickPriority(anchorContext),
                            child: AsanaPriorityChip(priority: _localPriority),
                          ),
                        )
                      : AsanaPriorityChip(priority: task.priority),
                ),
              ),
            ),
          ),
          if (canEdit) _aiSuggestions(AsanaTaskAiFieldKey.priority),
          AsanaDetailTwoColumnRow(
            label: 'Status',
            labelTrailing: AsanaStatusInfoButton(
              palette: widget.palette,
              entityLabel: 'task',
            ),
            child: AsanaDetailStatusPill(
              status: _taskDisplayStatus(state, task),
            ),
          ),
          AsanaDetailTwoColumnRow(
            label: 'Commence',
            labelTrailing: AsanaCommencementInfoButton(
              palette: widget.palette,
              entityLabel: 'task',
            ),
            child: canEdit
                ? Builder(
                    builder: (anchorContext) => CompositedTransformTarget(
                      link: _commencementAnchorLink,
                      child: GestureDetector(
                        onTap: _saving
                            ? null
                            : () => _pickCommencementStatus(anchorContext),
                        child: AsanaDetailCommencementPill(
                          status: _localCommencementStatus,
                        ),
                      ),
                    ),
                  )
                : AsanaDetailCommencementPill(
                    status: normalizeCommencementStatus(
                      task.commencementStatus,
                    ),
                  ),
          ),
          if (canEdit) _aiSuggestions(AsanaTaskAiFieldKey.commencementStatus),
          _commencementNoteSection(canEdit: canEdit),
          AsanaDetailTwoColumnRow(
            label: 'Complexity',
            labelTrailing: AsanaComplexityInfoButton(palette: widget.palette),
            child: AsanaComplexityFieldValue(
              value: canEdit ? _localComplexity : task.complexity,
              canEdit: canEdit && !_saving,
              anchorLink: _complexityAnchorLink,
              onTap: _pickComplexity,
            ),
          ),
          if (canEdit) _aiSuggestions(AsanaTaskAiFieldKey.complexity),
          AsanaDetailTwoColumnRow(
            label: 'Start date',
            child: AsanaHoverTapValue(
              value: _formatDate(_startDate),
              canEdit: canEdit,
              maxLines: 2,
              softWrap: true,
              overflow: TextOverflow.visible,
              shrinkToContent: false,
              onTap: _saving ? null : _pickStartDueRange,
            ),
          ),
          if (canEdit) _aiSuggestions(AsanaTaskAiFieldKey.startDate),
          AsanaDetailTwoColumnRow(
            label: 'Due date',
            child: AsanaHoverTapValue(
              value: _formatDate(_dueDate),
              canEdit: canEdit,
              maxLines: 2,
              softWrap: true,
              overflow: TextOverflow.visible,
              shrinkToContent: false,
              onTap: _saving ? null : _pickStartDueRange,
            ),
          ),
          if (canEdit) _aiSuggestions(AsanaTaskAiFieldKey.dueDate),
          if (_needsChangeDueReason() ||
              (task.changeDueReason ?? '').trim().isNotEmpty)
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                AsanaDetailTwoColumnRow(
                  label: 'Reason',
                  crossAxisAlignment: CrossAxisAlignment.start,
                  child: AsanaHoverTextField(
                    controller: _reasonController,
                    canEdit: canEdit,
                    readOnly: _saving,
                    maxLines: 4,
                    minLines: 2,
                    style: asanaDetailMultilineValueStyle(context),
                  ),
                ),
                if (canEdit) _aiSuggestions(AsanaTaskAiFieldKey.reason),
              ],
            ),
          AsanaDetailTwoColumnRow(
            label: 'Submission',
            child: AsanaDetailSubmissionPill(submission: task.submission),
          ),
          if ((task.updateByStaffName ?? '').trim().isNotEmpty)
            AsanaDetailTwoColumnRow(
              label: 'Last updated by',
              child: AsanaDetailPlainValue(
                text: task.updateByStaffName!.trim(),
              ),
            ),
          if (task.lastUpdated != null)
            AsanaDetailTwoColumnRow(
              label: 'Last updated',
              child: AsanaDetailPlainValue(
                text: _formatDateTime(task.lastUpdated),
              ),
            ),
          if (_taskCompleted(task))
            AsanaDetailTwoColumnRow(
              label: 'Completion date',
              child: isCreator
                  ? AsanaHoverTapValue(
                      value: _formatCompletionDateTime(_completionDate),
                      canEdit: !_saving,
                      emptyPlaceholder: '—',
                      maxLines: 2,
                      softWrap: true,
                      overflow: TextOverflow.visible,
                      shrinkToContent: false,
                      onTap: _saving
                          ? null
                          : (ctx) => _pickCompletionDate(ctx, task),
                    )
                  : AsanaDetailPlainValue(
                      text: _formatCompletionDateTime(_completionDate),
                    ),
            ),
          if (_loadingExtras)
            const LinearProgressIndicator()
          else ...[
            _attachmentTwoColumnRow(
              label: 'Files',
              attachments: _fileAttachments,
              createMode: false,
              showAdd: !adminReadOnly,
              addEnabled:
                  !adminReadOnly &&
                  _canEditAttachments(state, task) &&
                  !_saving,
              addTooltip: 'Add file',
              onAdd: (_) => _addFileAttachment(task: task),
              onDropFiles: (files) =>
                  _addFileAttachment(task: task, dropped: files),
              allowRemove: !adminReadOnly && _canEditAttachments(state, task),
            ),
            Builder(
              builder: (attachmentCtx) => _attachmentTwoColumnRow(
                label: 'Links',
                attachments: _urlAttachments,
                createMode: false,
                showAdd: !adminReadOnly,
                addEnabled:
                    !adminReadOnly &&
                    _canEditAttachments(state, task) &&
                    !_saving,
                addTooltip: 'Add link',
                addAnchorLink: _attachmentAddAnchorLink,
                onAdd: _addUrlAttachment,
                allowRemove: !adminReadOnly && _canEditAttachments(state, task),
                editAnchorContext: attachmentCtx,
              ),
            ),
          ],
          if (canEdit)
            _aiSuggestions(AsanaTaskAiFieldKey.websiteLink)
          else if (showCommentAi)
            _aiSuggestions(
              AsanaTaskAiFieldKey.websiteLink,
              controller: _commentAi,
            ),
          AsanaDetailLabelValue(
            label: 'Comments',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (!adminReadOnly && _canWriteComments(state, task)) ...[
                  AsanaFileDropRegion(
                    enabled: !_saving,
                    imagesOnly: true,
                    onFiles: (files, rejected) => _stageInlineImage(
                      entityType: 'task_comment',
                      entityId: 'draft',
                      files: files,
                      rejectedNonImages: rejected,
                    ),
                    child: AsanaHoverTextField(
                      controller: _commentController,
                      canEdit: true,
                      readOnly: _saving,
                      maxLines: 4,
                      minLines: 2,
                      style: asanaDetailMultilineValueStyle(context),
                    ),
                  ),
                  InlineImageToolbar(
                    enabled: !_saving,
                    onAdd: _addDraftCommentInlineImage,
                  ),
                  InlineImagePreviewList(
                    images: _inlinePreviewItems(
                      entityType: 'task_comment',
                      entityId: 'draft',
                      saved: const [],
                    ),
                    onRemove: _removeInlineImagePreview,
                  ),
                  if (canEdit)
                    _aiSuggestions(AsanaTaskAiFieldKey.comment)
                  else if (showCommentAi)
                    _aiSuggestions(
                      AsanaTaskAiFieldKey.comment,
                      controller: _commentAi,
                    ),
                ],
                if (_comments.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  ..._comments.map(
                    (c) => _buildCommentDisplayTile(context, c, task),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  String _projectLabelForDraft() {
    final id = _selectedProjectId?.trim();
    if (id == null || id.isEmpty) return '';
    final hit = _myProjects.where((p) => p.id == id).toList();
    if (hit.isNotEmpty) return hit.first.name.trim();
    return id;
  }

  String _projectLabel(Task task) {
    final draft = _projectLabelForDraft();
    if (draft.isNotEmpty) return draft;
    return task.projectName?.trim() ?? '';
  }
}

class _ActionBar extends StatelessWidget {
  const _ActionBar({
    required this.createMode,
    required this.saving,
    required this.palette,
    this.onPrimary,
    this.state,
    this.task,
    this.isCreator = false,
    this.isPic = false,
    this.isAssigneeOnly = false,
    this.canDelete = false,
    this.onUpdate,
    this.onMarkComplete,
    this.onSubmit,
    this.onAccept,
    this.onReturn,
    this.onDelete,
    this.onPause,
    this.onResume,
    this.onUndoAcceptOrReturn,
    this.onUndoDeleted,
    this.canMarkComplete = false,
    this.canUndoAcceptOrReturn = false,
    this.canPause = false,
    this.canResume = false,
    this.workflowPaused = false,
  });

  final bool createMode;
  final bool saving;
  final AsanaLandingPalette palette;
  final VoidCallback? onPrimary;
  final AppState? state;
  final Task? task;
  final bool isCreator;
  final bool isPic;
  final bool isAssigneeOnly;
  final bool canDelete;
  final VoidCallback? onUpdate;
  final VoidCallback? onMarkComplete;
  final VoidCallback? onSubmit;
  final VoidCallback? onAccept;
  final VoidCallback? onReturn;
  final VoidCallback? onDelete;
  final VoidCallback? onPause;
  final VoidCallback? onResume;
  final VoidCallback? onUndoAcceptOrReturn;
  final VoidCallback? onUndoDeleted;
  final bool canMarkComplete;
  final bool canUndoAcceptOrReturn;
  final bool canPause;
  final bool canResume;
  final bool workflowPaused;

  /// Whether the slide footer should render (avoids an empty white bar).
  static bool hasVisibleActions({
    required bool createMode,
    Task? task,
    bool isCreator = false,
    bool isPic = false,
    bool isAssigneeOnly = false,
    bool canDelete = false,
    bool canMarkComplete = false,
    bool canUndoAcceptOrReturn = false,
    bool canPause = false,
    bool canResume = false,
    bool workflowPaused = false,
  }) {
    if (createMode) return true;
    if (task == null) return false;
    final deleted = (task.dbStatus ?? '').trim().toLowerCase() == 'deleted';
    if (!deleted && (isCreator || isPic || isAssigneeOnly)) return true;
    if (!deleted && isCreator && canMarkComplete) return true;
    if (!deleted && isCreator && canUndoAcceptOrReturn) return true;
    if (!deleted && isCreator && canPause) return true;
    if (!deleted && canResume) return true;
    if (!workflowPaused && !deleted && isPic && _canPicSubmit(task)) {
      return true;
    }
    if (!workflowPaused &&
        !deleted &&
        isCreator &&
        task.submission?.trim() == 'Submitted') {
      return true;
    }
    if (canDelete) return true;
    return false;
  }

  @override
  Widget build(BuildContext context) {
    if (createMode) {
      return Row(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          FilledButton(
            onPressed: saving ? null : onPrimary,
            style: AsanaTaskDetailActionStyles.createFilled(
              palette,
              context: context,
            ),
            child: Text(saving ? 'Creating' : 'Create'),
          ),
        ],
      );
    }

    final t = task!;
    final deleted = (t.dbStatus ?? '').trim().toLowerCase() == 'deleted';
    final showUpdate = !deleted && (isCreator || isPic || isAssigneeOnly);
    final mobileButtons = AsanaTaskDetailActionStyles.isMobile(context);
    final buttons = <Widget>[];

    if (showUpdate) {
      buttons.add(
        FilledButton(
          onPressed: saving ? null : onUpdate,
          style: AsanaTaskDetailActionStyles.updateFilled(
            palette,
            context: context,
          ),
          child: Text(saving ? 'Saving' : 'Update'),
        ),
      );
    }
    if (!deleted && isCreator && canMarkComplete) {
      buttons.add(
        FilledButton(
          onPressed: saving ? null : onMarkComplete,
          style: AsanaTaskDetailActionStyles.successFilled(context: context),
          child: Text(mobileButtons ? 'Complete' : 'Mark as Completed'),
        ),
      );
    }
    if (!deleted && isCreator && canUndoAcceptOrReturn) {
      buttons.add(
        OutlinedButton(
          onPressed: saving ? null : onUndoAcceptOrReturn,
          style: AsanaTaskDetailActionStyles.undoOutlined(
            palette,
            context: context,
          ),
          child: const Text('Undo'),
        ),
      );
    }
    if (!deleted && isCreator && canPause) {
      buttons.add(
        OutlinedButton(
          onPressed: saving ? null : onPause,
          style: AsanaTaskDetailActionStyles.pauseOutlined(context: context),
          child: const Text('Pause'),
        ),
      );
    }
    if (!deleted && canResume) {
      buttons.add(
        OutlinedButton(
          onPressed: saving ? null : onResume,
          style: AsanaTaskDetailActionStyles.resumeOutlined(context: context),
          child: const Text('Resume'),
        ),
      );
    }
    if (!workflowPaused && !deleted && isPic && _canPicSubmit(t)) {
      buttons.add(
        FilledButton(
          onPressed: saving ? null : onSubmit,
          style: AsanaTaskDetailActionStyles.submitFilled(
            palette,
            context: context,
          ),
          child: const Text('Submit'),
        ),
      );
    }
    if (!workflowPaused &&
        !deleted &&
        isCreator &&
        t.submission?.trim() == 'Submitted') {
      buttons.add(
        FilledButton(
          onPressed: saving ? null : onAccept,
          style: AsanaTaskDetailActionStyles.successFilled(context: context),
          child: const Text('Accept'),
        ),
      );
      buttons.add(
        FilledButton(
          onPressed: saving ? null : onReturn,
          style: AsanaTaskDetailActionStyles.returnFilled(context: context),
          child: const Text('Return'),
        ),
      );
    }
    if (canDelete) {
      if (deleted) {
        buttons.add(
          OutlinedButton(
            onPressed: saving ? null : onUndoDeleted,
            style: AsanaTaskDetailActionStyles.undoOutlined(
              palette,
              context: context,
            ),
            child: Text(mobileButtons ? 'Restore' : 'Restore to Incomplete'),
          ),
        );
      } else {
        buttons.add(
          FilledButton(
            onPressed: saving ? null : onDelete,
            style: AsanaTaskDetailActionStyles.deleteFilled(context: context),
            child: const Text('Delete'),
          ),
        );
      }
    }

    if (buttons.isEmpty) return const SizedBox.shrink();

    return Align(
      alignment: Alignment.centerRight,
      child: Wrap(
        alignment: WrapAlignment.end,
        spacing: 8,
        runSpacing: 8,
        children: buttons,
      ),
    );
  }

  static bool _canPicSubmit(Task task) {
    final s = task.submission?.trim().toLowerCase() ?? '';
    if (s.isEmpty) return true;
    if (s == 'returned') return true;
    return s != 'submitted' && s != 'accepted';
  }
}
