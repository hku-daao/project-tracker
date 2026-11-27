import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../app_state.dart';
import '../../commencement_status.dart';
import '../../config/dev_auth_context.dart';
import '../../config/postgrest_config.dart';
import '../../models/project_record.dart';
import '../../models/singular_subtask.dart';
import '../../models/staff_for_assignment.dart';
import '../../models/task.dart';
import '../../priority.dart';
import '../../services/backend_api.dart';
import '../../services/attachment_upload_service.dart';
import '../../services/database_service.dart';
import '../../utils/due_span_policy.dart';
import '../../utils/hk_time.dart';
import '../../utils/attachment_url_launch.dart';
import '../../utils/attachment_file_pick.dart';
import '../../utils/file_drop_region.dart';
import '../asana_landing_screen.dart';
import 'asana_attachment_draft_tile.dart';
import 'asana_attachment_menu.dart';
import 'asana_assignee_field.dart';
import 'asana_assignee_picker.dart';
import 'asana_blocking_loading_overlay.dart';
import 'asana_detail_widgets.dart';
import 'asana_filter_widgets.dart';
import 'asana_inline_image_widgets.dart';
import 'asana_recurrence.dart';
import 'asana_task_ai_assistant.dart';
import 'asana_theme.dart';
import 'asana_value_chips.dart';

class _SubtaskAttachmentDraft {
  _SubtaskAttachmentDraft({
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

class _SubtaskInlineImageDraft {
  _SubtaskInlineImageDraft({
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

class _SubtaskCommentDisplayTile extends StatelessWidget {
  const _SubtaskCommentDisplayTile({
    required this.comment,
    required this.inlineImages,
    required this.canAddInlineImage,
    required this.inlineImageEnabled,
    required this.onAddInlineImage,
  });

  final SubtaskCommentRowDisplay comment;
  final List<InlineImagePreviewItem> inlineImages;
  final bool canAddInlineImage;
  final bool inlineImageEnabled;
  final VoidCallback onAddInlineImage;

  DateTime? get _displayTimestamp {
    final created = comment.createTimestampUtc;
    final updated = comment.updateTimestampUtc;
    if (updated != null && created != null && updated.isAfter(created)) {
      return updated;
    }
    return created ?? updated;
  }

  @override
  Widget build(BuildContext context) {
    final deleted = comment.isDeleted;
    final timestamp = _displayTimestamp;
    final edited =
        comment.updateTimestampUtc != null &&
        comment.createTimestampUtc != null &&
        comment.updateTimestampUtc!.isAfter(comment.createTimestampUtc!);
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(comment.displayStaffName, style: asanaDetailLabelStyle(context)),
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
                SelectableText(
                  stripInlineImageMarkers(comment.description),
                  style: asanaDetailMultilineValueStyle(context).copyWith(
                    color: deleted ? kAsanaTextSecondary : kAsanaTextPrimary,
                  ),
                ),
                if (canAddInlineImage)
                  InlineImageToolbar(
                    enabled: inlineImageEnabled,
                    onAdd: onAddInlineImage,
                  ),
                InlineImagePreviewList(images: inlineImages),
                if (timestamp != null) ...[
                  const SizedBox(height: 6),
                  Align(
                    alignment: Alignment.centerRight,
                    child: Text(
                      edited
                          ? 'Edited ${HkTime.formatInstantAsHk(timestamp, 'yyyy-MM-dd HH:mm')}'
                          : HkTime.formatInstantAsHk(
                              timestamp,
                              'yyyy-MM-dd HH:mm',
                            ),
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
}

class AsanaSubtaskDetailPanel extends StatefulWidget {
  const AsanaSubtaskDetailPanel({
    super.key,
    this.subtaskId,
    this.createMode = false,
    this.parentTaskId,
    required this.palette,
    this.onClose,
    this.onCreated,
    this.onChanged,
  }) : assert(createMode ? parentTaskId != null : subtaskId != null);

  final String? subtaskId;
  final bool createMode;
  final String? parentTaskId;
  final AsanaLandingPalette palette;
  final VoidCallback? onClose;
  final void Function(String subtaskId)? onCreated;
  final VoidCallback? onChanged;

  @override
  State<AsanaSubtaskDetailPanel> createState() =>
      _AsanaSubtaskDetailPanelState();
}

class _AsanaSubtaskDetailPanelState extends State<AsanaSubtaskDetailPanel> {
  static const List<String> _complexityOptions = ['Low', 'Medium', 'High'];

  SingularSubtask? _subtask;
  Task? _parentTask;
  ProjectRecord? _parentProject;
  bool _loading = true;
  bool _saving = false;
  bool _createdInPlace = false;

  final _nameController = TextEditingController();
  final _descController = TextEditingController();
  final _reasonController = TextEditingController();
  final _commencementNoteController = TextEditingController();
  final _commentController = TextEditingController();
  bool _recurrenceExpanded = false;
  bool _recurrenceSeeded = false;
  AsanaRecurrenceDraft _recurrence = AsanaRecurrenceDraft.seeded();
  final List<_SubtaskAttachmentDraft> _attachments = [];
  final Map<String, String> _savedFileAttachmentLabelsById = {};
  final Map<String, String> _savedUrlAttachmentLabelsById = {};
  List<SubtaskCommentRowDisplay> _comments = [];
  final Map<String, TextEditingController> _postedCommentControllers = {};
  final Map<String, String> _postedCommentSavedText = {};
  String? _savingPostedCommentId;
  List<InlineAttachmentRow> _descriptionInlineImages = [];
  Map<String, List<InlineAttachmentRow>> _commentInlineImages = {};
  final List<_SubtaskInlineImageDraft> _pendingInlineImageAdds = [];
  final List<InlineAttachmentRow> _pendingInlineImageDeletes = [];

  final Set<String> _assigneeIds = {};

  /// Null until the creator popup changes the signed-in person.
  Set<String>? _onBehalfCreatorIds;
  bool _creatorInactive = false;
  String? _picAssigneeId;
  int _localPriority = priorityStandard;
  String? _localComplexity;
  String _localCommencementStatus = commencementCommenced;
  DateTime? _startDate;
  DateTime? _dueDate;
  DateTime? _completionDate;
  String? _draftStatus;
  DateTime _anchorCreateDate = HkTime.todayDateOnlyHk();

  bool _assigneePickerLoading = false;
  String? _assigneePickerError;
  List<OfficeOptionRow> _pickerOffices = [];
  List<TeamOptionRow> _pickerTeams = [];
  List<StaffForAssignment> _pickerStaff = [];
  final ValueNotifier<AsanaAssigneePickerSnapshot> _assigneeSnapshot =
      ValueNotifier(const AsanaAssigneePickerSnapshot(loading: true));
  final ValueNotifier<AsanaAssigneePickerSnapshot> _picSnapshot = ValueNotifier(
    const AsanaAssigneePickerSnapshot(loading: true),
  );

  final LayerLink _assigneeAnchorLink = LayerLink();
  final LayerLink _creatorAnchorLink = LayerLink();
  final LayerLink _picAnchorLink = LayerLink();
  final LayerLink _priorityAnchorLink = LayerLink();
  final LayerLink _commencementAnchorLink = LayerLink();
  final LayerLink _complexityAnchorLink = LayerLink();
  final LayerLink _attachmentAddAnchorLink = LayerLink();
  final GlobalKey _detailPopupWidthAlignKey = GlobalKey();
  int _anchoredPickerReopenBlockedUntilMs = 0;
  Set<String> _holidaySkipYmd = {};

  AsanaTaskAiController? _subtaskAi;

  bool get _effectiveCreateMode => widget.createMode && !_createdInPlace;

  @override
  void initState() {
    super.initState();
    if (_effectiveCreateMode) {
      _loadHolidaysOnly().then((_) async {
        if (!mounted) return;
        await context.read<AppState>().refreshDirectorOrAbove();
        if (mounted) {
          setState(() {
            _resetCreateDraft();
          });
          _loadParentContext(widget.parentTaskId);
          _loadAssigneeStaff();
        }
      });
    } else {
      _load();
    }
  }

  Future<void> _loadHolidaysOnly() async {
    if (PostgrestConfig.isConfigured) {
      try {
        final rows = await DatabaseService.fetchCalendarHolidaysBetween(
          HkTime.todayDateOnlyHk().subtract(const Duration(days: 30)),
          HkTime.todayDateOnlyHk().add(const Duration(days: 365)),
        );
        _holidaySkipYmd = HkTime.holidaySkipYmdFromCalendarRows(rows);
      } catch (_) {}
    }
  }

  @override
  void didUpdateWidget(covariant AsanaSubtaskDetailPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.subtaskId != widget.subtaskId ||
        oldWidget.createMode != widget.createMode) {
      if (_effectiveCreateMode) {
        _createdInPlace = false;
        _resetCreateDraft();
        _loadAssigneeStaff();
      } else {
        _load();
      }
    }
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
    _clearAttachments();
    _comments = [];
    _descriptionInlineImages = [];
    _commentInlineImages = {};
    _clearInlineImageDrafts();
    _assigneeIds.clear();
    _picAssigneeId = null;
    _localPriority = priorityStandard;
    _localComplexity = null;
    _localCommencementStatus = commencementCommenced;
    _draftStatus = 'Incomplete';
    final today = HkTime.todayDateOnlyHk();
    _anchorCreateDate = HkTime.firstBusinessDayOnOrAfter(
      today,
      _holidaySkipYmd,
    );
    _startDate = _anchorCreateDate;
    _dueDate = _defaultDueForPriority(_localPriority);
    _subtask = null;
    _loading = false;
  }

  DateTime _defaultDueForPriority(int priority) {
    final days = priority == priorityUrgent ? 1 : 3;
    return HkTime.addBusinessDaysAfter(
      _anchorCreateDate,
      days,
      _holidaySkipYmd,
    );
  }

  Future<T?> _withBlockingLoading<T>(Future<T?> Function() action) async {
    if (!mounted) return null;
    AsanaBlockingLoadingOverlay.show(context);
    try {
      return await action();
    } finally {
      AsanaBlockingLoadingOverlay.hide();
    }
  }

  void _notifyParentTaskOfSubtaskChange() {
    final taskId = (_subtask?.taskId ?? widget.parentTaskId ?? '').trim();
    if (taskId.isNotEmpty) {
      DatabaseService.invalidateSubtasksCacheForTask(taskId);
    }
    widget.onChanged?.call();
  }

  @override
  void dispose() {
    AsanaBlockingLoadingOverlay.hideAll();
    _nameController.dispose();
    _descController.dispose();
    _reasonController.dispose();
    _commencementNoteController.dispose();
    _commentController.dispose();
    _disposePostedCommentControllers();
    _clearAttachments();
    _subtaskAi?.dispose();
    _assigneeSnapshot.dispose();
    _picSnapshot.dispose();
    super.dispose();
  }

  Future<void> _load({bool quiet = false}) async {
    if (!quiet) setState(() => _loading = true);
    try {
      await context.read<AppState>().refreshDirectorOrAbove();
      if (!mounted) return;
      if (PostgrestConfig.isConfigured) {
        try {
          final rows = await DatabaseService.fetchCalendarHolidaysBetween(
            HkTime.todayDateOnlyHk().subtract(const Duration(days: 30)),
            HkTime.todayDateOnlyHk().add(const Duration(days: 365)),
          );
          _holidaySkipYmd = HkTime.holidaySkipYmdFromCalendarRows(rows);
        } catch (_) {}

        final row = await DatabaseService.fetchSubtaskById(widget.subtaskId!);
        if (mounted) {
          setState(() {
            _subtask = row;
            _nameController.text = row?.subtaskName ?? '';
            _descController.text = stripInlineImageMarkers(
              row?.description ?? '',
            );
            _reasonController.text = row?.changeDueReason ?? '';
            _commencementNoteController.text = row?.commencementNote ?? '';
            _assigneeIds.clear();
            if (row != null)
              _assigneeIds.addAll(row.assigneeIds.where((e) => e.isNotEmpty));
            _picAssigneeId = row?.pic;
            if (_picAssigneeId?.isEmpty == true) _picAssigneeId = null;
            _localPriority = row?.priority ?? priorityStandard;
            _localComplexity = row?.complexity;
            _localCommencementStatus = normalizeCommencementStatus(
              row?.commencementStatus,
            );
            _startDate = row?.startDate;
            _dueDate = row?.dueDate;
            _completionDate = row?.completionDate;
            _draftStatus = row?.status;
          });
          await _loadParentContext(row?.taskId);
          _loadAssigneeStaff();
          _loadAttachments(row);
          _loadComments(row);
          _loadSubtaskDescriptionInlineImages(row);
          await _loadInactiveCreator();
        }
      }
    } finally {
      if (!quiet && mounted) setState(() => _loading = false);
    }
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

  Future<void> _loadAttachments(SingularSubtask? row) async {
    if (row == null || !PostgrestConfig.isConfigured) return;
    try {
      final files = await DatabaseService.fetchFileAttachments(
        entityType: 'subtask',
        entityId: row.id,
      );
      final urls = await DatabaseService.fetchUrlAttachments(
        entityType: 'subtask',
        entityId: row.id,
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
            _SubtaskAttachmentDraft(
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
            _SubtaskAttachmentDraft(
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

  Future<void> _loadComments(SingularSubtask? row) async {
    if (row == null || !PostgrestConfig.isConfigured) return;
    try {
      final list = await DatabaseService.fetchSubtaskComments(row.id);
      if (!mounted) return;
      setState(() {
        _comments = list;
        _syncPostedCommentControllers();
      });
      await _loadCommentInlineImages(list);
    } catch (_) {}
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
        final cleaned = stripInlineImageMarkers(c.description);
        _postedCommentControllers[c.id] = TextEditingController(text: cleaned);
        _postedCommentSavedText[c.id] = cleaned;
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

  Future<void> _loadSubtaskDescriptionInlineImages(SingularSubtask? row) async {
    if (row == null || !PostgrestConfig.isConfigured) {
      if (mounted) setState(() => _descriptionInlineImages = []);
      return;
    }
    final list = await DatabaseService.fetchInlineAttachments(
      entityType: 'subtask_description',
      entityId: row.id,
    );
    if (mounted) setState(() => _descriptionInlineImages = list);
  }

  Future<void> _loadCommentInlineImages(
    List<SubtaskCommentRowDisplay> comments,
  ) async {
    if (!PostgrestConfig.isConfigured || comments.isEmpty) {
      if (mounted) setState(() => _commentInlineImages = {});
      return;
    }
    final next = <String, List<InlineAttachmentRow>>{};
    for (final c in comments) {
      final list = await DatabaseService.fetchInlineAttachments(
        entityType: 'subtask_comment',
        entityId: c.id,
      );
      if (list.isNotEmpty) next[c.id] = list;
    }
    if (mounted) setState(() => _commentInlineImages = next);
  }

  String _nameFor(AppState state, String? key) {
    final k = key?.trim();
    if (k == null || k.isEmpty) return '';
    return state.assigneeById(k)?.name ?? k;
  }

  String _date(DateTime? d) {
    if (d == null) return '';
    return HkTime.formatInstantAsHk(d, 'MMM d, yyyy');
  }

  Widget _buildCommentDisplayTile(
    AppState state,
    SubtaskCommentRowDisplay comment,
    SingularSubtask? subtask,
  ) {
    final inlineImages = _inlinePreviewItems(
      entityType: 'subtask_comment',
      entityId: comment.id,
      saved: _commentInlineImages[comment.id] ?? const [],
    );
    final ownComment = _isOwnComment(state, comment);
    if (ownComment && !_postedCommentControllers.containsKey(comment.id)) {
      final cleaned = stripInlineImageMarkers(comment.description);
      _postedCommentControllers[comment.id] = TextEditingController(
        text: cleaned,
      );
      _postedCommentSavedText[comment.id] = cleaned;
    }
    if (ownComment) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Focus(
              onFocusChange: (hasFocus) {
                if (!hasFocus) {
                  _savePostedCommentOnBlur(state, comment);
                }
              },
              child: AsanaFileDropRegion(
                enabled: !_saving && subtask != null,
                imagesOnly: true,
                onFiles: (files, rejected) => _stageInlineImage(
                  entityType: 'subtask_comment',
                  entityId: comment.id,
                  files: files,
                  rejectedNonImages: rejected,
                ),
                child: AsanaHoverTextField(
                  controller: _postedCommentControllers[comment.id]!,
                  canEdit: true,
                  readOnly: _saving || _savingPostedCommentId == comment.id,
                  maxLines: 8,
                  minLines: 2,
                  style: asanaDetailMultilineValueStyle(context),
                ),
              ),
            ),
            InlineImageToolbar(
              enabled: !_saving && subtask != null,
              onAdd: subtask == null
                  ? () {}
                  : () => _addExistingCommentInlineImage(subtask, comment),
            ),
            InlineImagePreviewList(
              images: inlineImages,
              onRemove: _removeInlineImagePreview,
            ),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                onPressed: _saving
                    ? null
                    : () => _deletePostedComment(state, comment),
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
        ),
      );
    }
    return _SubtaskCommentDisplayTile(
      comment: comment,
      inlineImages: inlineImages,
      canAddInlineImage: false,
      inlineImageEnabled: !_saving,
      onAddInlineImage: () {},
    );
  }

  void _showEmailWarning(String label, String error) {
    debugPrint('$label: $error');
    AsanaBlockingLoadingOverlay.hide();
    if (!mounted) return;
    if (error.toLowerCase().contains('can send assignment emails')) return;
    showAsanaInfoDialog(
      context: context,
      title: label,
      content: error,
      palette: widget.palette,
    );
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
        'Recurring sub-task assignment email',
        (token) => BackendApi().notifyRecurringSubtasksAssigned(
          idToken: token,
          subtaskIds: [firstId],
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
      'Sub-task assignment email',
      (token) => BackendApi().notifySubtaskAssigned(
        idToken: token,
        subtaskId: firstId,
      ),
    );
  }

  void _notifyEmailInBackground(
    String label,
    Future<String?> Function(String idToken) send,
  ) {
    unawaited(_notifyEmail(label, send));
  }

  Future<bool> _blockAdminReadOnlyWrite() async {
    if (!context.read<AppState>().adminViewMode) return false;
    AsanaBlockingLoadingOverlay.hideAll();
    await showAsanaInfoDialog(
      context: context,
      title: 'Admin View',
      content: 'Admin View is read-only.',
      palette: widget.palette,
    );
    return true;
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

  String _namesFor(AppState state, Iterable<String> ids) {
    return ids
        .map((id) => _nameFor(state, id))
        .where((name) => name.trim().isNotEmpty)
        .join(', ');
  }

  List<Map<String, String>> _subtaskChangesForEmail(
    AppState state,
    SingularSubtask s,
  ) {
    final changes = <Map<String, String>>[];
    _addChange(
      changes,
      'subtaskName',
      s.subtaskName,
      _nameController.text.trim(),
    );
    _addChange(
      changes,
      'description',
      s.description,
      stripInlineImageMarkers(_descController.text),
    );
    _addChange(
      changes,
      'assignees',
      _namesFor(state, s.assigneeIds),
      _namesFor(state, _assigneeIds),
    );
    _addChange(
      changes,
      'pic',
      _nameFor(state, s.pic),
      _nameFor(state, _picAssigneeId),
    );
    _addChange(
      changes,
      'priority',
      priorityToDisplayName(s.priority),
      priorityToDisplayName(_localPriority),
    );
    _addChange(
      changes,
      'complexity',
      _complexityText(s.complexity),
      _complexityText(_localComplexity),
    );
    _addChange(
      changes,
      'commencementStatus',
      normalizeCommencementStatus(s.commencementStatus),
      _localCommencementStatus,
    );
    _addChange(
      changes,
      'commencementNote',
      (s.commencementNote ?? '').trim(),
      (_toBeCommenced ? _commencementNoteController.text : '').trim(),
    );
    _addChange(changes, 'startDate', _date(s.startDate), _date(_startDate));
    _addChange(changes, 'dueDate', _date(s.dueDate), _date(_dueDate));
    _addChange(
      changes,
      'completionDate',
      HkTime.formatInstantAsHk(s.completionDate, 'MMM d, yyyy HH:mm:ss'),
      HkTime.formatInstantAsHk(_completionDate, 'MMM d, yyyy HH:mm:ss'),
    );
    _appendAttachmentChangesForEmail(changes);
    return changes;
  }

  String _attachmentEmailLabel(_SubtaskAttachmentDraft draft) {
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

  List<String> _subtaskAssigneeChangeRecipientStaffKeys(SingularSubtask s) {
    final seen = <String>{};
    final keys = <String>[];
    for (final raw in [...s.assigneeIds, ..._assigneeIds]) {
      final key = raw.trim();
      final norm = key.toLowerCase();
      if (key.isEmpty || seen.contains(norm)) continue;
      seen.add(norm);
      keys.add(key);
    }
    return keys;
  }

  bool _isCreator(AppState state) {
    if (_effectiveCreateMode) return true;
    final s = _subtask;
    if (s == null) return false;
    return _matchesCurrentStaff(state, s.createByStaffId);
  }

  bool _canCreateUnderParent(AppState state) {
    if (state.superAdminActsAsPic) return true;
    final parent =
        _parentTask ?? state.taskById(widget.parentTaskId ?? '');
    if (parent == null) return false;
    if (_matchesCurrentStaff(state, parent.createByAssigneeKey)) return true;
    if (parent.assigneeIds.any((id) => _matchesCurrentStaff(state, id))) {
      return true;
    }
    if (_matchesCurrentStaff(state, parent.pic)) return true;
    final project = state.projectById(parent.projectId);
    if (project != null &&
        project.isInvolvedStaff(
          staffUuid: state.effectiveStaffUuid ?? state.userStaffId,
          staffAppId: state.effectiveStaffAppId ?? state.userStaffAppId,
        )) {
      return true;
    }
    final subproject = state.subprojectById(parent.subprojectId);
    return subproject != null &&
        subproject.isInvolvedStaff(
          staffUuid: state.effectiveStaffUuid ?? state.userStaffId,
          staffAppId: state.effectiveStaffAppId ?? state.userStaffAppId,
        );
  }

  bool _isPic(AppState state, SingularSubtask s) {
    return state.superAdminActsAsPic || _matchesCurrentStaff(state, s.pic);
  }

  bool _picSelfLockApplies(AppState state, SingularSubtask? s) {
    if (s == null || _effectiveCreateMode) return false;
    return _matchesCurrentStaff(state, s.pic) && !_isCreator(state);
  }

  Future<bool> _validatePicSelfLock(AppState state, SingularSubtask? s) async {
    if (!_picSelfLockApplies(state, s)) return true;
    final selfInAssignees = _effectiveAssigneeIdsForSave().any(
      (id) => _matchesCurrentStaff(state, id),
    );
    final selfIsPic = _matchesCurrentStaff(state, _picAssigneeId);
    if (selfInAssignees && selfIsPic) return true;
    await showAsanaInfoDialog(
      context: context,
      title: 'PIC cannot remove themselves',
      content: 'As PIC, you must remain both an assignee and the PIC.',
      palette: widget.palette,
    );
    return false;
  }

  bool _canEditSubtaskDetails(AppState state, SingularSubtask? s) {
    if (_effectiveCreateMode || _isCreator(state)) return true;
    return s != null && !s.isDeleted && _isPic(state, s);
  }

  bool _isAssignee(AppState state, SingularSubtask s) {
    return s.assigneeIds.any((id) => _matchesCurrentStaff(state, id));
  }

  bool _matchesCurrentStaff(AppState state, String? staffKey) {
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
    };
    for (final candidate in mine) {
      if (candidate.toLowerCase() == keyLower) return true;
    }
    return false;
  }

  bool _isOwnComment(AppState state, SubtaskCommentRowDisplay comment) {
    return !state.adminViewMode &&
        !comment.isDeleted &&
        _matchesCurrentStaff(state, comment.createByStaffId);
  }

  Future<void> _savePostedCommentOnBlur(
    AppState state,
    SubtaskCommentRowDisplay comment,
  ) async {
    if (await _blockAdminReadOnlyWrite()) return;
    if (_savingPostedCommentId == comment.id) return;
    final ctrl = _postedCommentControllers[comment.id];
    if (ctrl == null) return;

    final newBody = stripInlineImageMarkers(ctrl.text);
    final saved = stripInlineImageMarkers(
      _postedCommentSavedText[comment.id] ?? comment.description,
    );
    if (newBody == saved) return;
    if (newBody.isEmpty) {
      await showAsanaInfoDialog(
        context: context,
        title: 'Comment required',
        content: 'Comment cannot be empty.',
        palette: widget.palette,
      );
      return;
    }

    _savingPostedCommentId = comment.id;
    final err = await DatabaseService.updateSubtaskCommentRow(
      commentId: comment.id,
      description: newBody,
      updaterStaffLookupKey: state.userStaffAppId,
    );
    _savingPostedCommentId = null;
    if (!mounted) return;
    if (err != null) {
      await showAsanaInfoDialog(
        context: context,
        title: 'Could not update comment',
        content: err,
        palette: widget.palette,
      );
      return;
    }
    _postedCommentSavedText[comment.id] = newBody;
    await _loadComments(_subtask);
  }

  Future<bool> _saveDirtyPostedComments(AppState state) async {
    if (await _blockAdminReadOnlyWrite()) return false;
    for (final comment in _comments) {
      if (!_isOwnComment(state, comment)) continue;
      final ctrl = _postedCommentControllers[comment.id];
      if (ctrl == null) continue;

      final newBody = stripInlineImageMarkers(ctrl.text);
      final saved = stripInlineImageMarkers(
        _postedCommentSavedText[comment.id] ?? comment.description,
      );
      if (newBody == saved) continue;

      if (newBody.isEmpty) {
        ctrl.text = saved;
        await showAsanaInfoDialog(
          context: context,
          title: 'Comment required',
          content: 'Comment cannot be empty.',
          palette: widget.palette,
        );
        return false;
      }

      _savingPostedCommentId = comment.id;
      final err = await DatabaseService.updateSubtaskCommentRow(
        commentId: comment.id,
        description: newBody,
        updaterStaffLookupKey: state.userStaffAppId,
      );
      _savingPostedCommentId = null;
      if (!mounted) return false;
      if (err != null) {
        ctrl.text = saved;
        await showAsanaInfoDialog(
          context: context,
          title: 'Could not update comment',
          content: err,
          palette: widget.palette,
        );
        return false;
      }
      _postedCommentSavedText[comment.id] = newBody;
    }
    return true;
  }

  Future<void> _deletePostedComment(
    AppState state,
    SubtaskCommentRowDisplay comment,
  ) async {
    if (await _blockAdminReadOnlyWrite()) return;
    if (!_isOwnComment(state, comment) || _saving) return;
    final ok = await showAsanaConfirmDialog(
      context: context,
      title: 'Remove comment',
      content: 'Remove this comment?',
      confirmText: 'Remove',
      isDestructive: true,
      palette: widget.palette,
    );
    if (ok != true || !mounted) return;
    setState(() => _saving = true);
    AsanaBlockingLoadingOverlay.show(context);
    try {
      final err = await DatabaseService.softDeleteSubtaskCommentRow(
        commentId: comment.id,
        updaterStaffLookupKey: state.userStaffAppId,
      );
      if (err != null && mounted) {
        await showAsanaInfoDialog(
          context: context,
          title: 'Could not remove comment',
          content: err,
          palette: widget.palette,
        );
        return;
      }
      _postedCommentControllers.remove(comment.id)?.dispose();
      _postedCommentSavedText.remove(comment.id);
      await _loadComments(_subtask);
    } finally {
      AsanaBlockingLoadingOverlay.hide();
      if (mounted) setState(() => _saving = false);
    }
  }

  bool _canMarkComplete(SingularSubtask s) {
    if (s.isDeleted) return false;
    if (s.status.trim().toLowerCase() == 'completed') return false;
    if (s.submission?.trim().toLowerCase() == 'submitted') return false;
    return true;
  }

  bool _canUndoAcceptOrReturn(SingularSubtask s) {
    if (s.isDeleted) return false;
    final submission = s.submission?.trim().toLowerCase() ?? '';
    return submission == 'accepted';
  }

  bool _canPicSubmit(SingularSubtask s) {
    if (s.isDeleted) return false;
    final submission = s.submission?.trim().toLowerCase() ?? '';
    if (submission.isEmpty || submission == 'pending') return true;
    if (submission == 'returned') return true;
    return submission != 'submitted' && submission != 'accepted';
  }

  Future<bool> _suggestComplexityBeforeSubtaskWorkflowIfEmpty(
    AppState state,
  ) async {
    if ((_localComplexity ?? '').trim().isNotEmpty) return false;
    _ensureSubtaskAi(state);
    final ai = _subtaskAi;
    if (ai == null) return false;
    await ai.analyseWithPrompt(
      'The Complexity field is empty. Please suggest only the most appropriate Complexity value for this sub-task as Low, Medium, or High. Base the judgment on the sub-task name, sub-task description, parent task context, and parent project context if available.',
    );
    if (!mounted) return true;
    await showAsanaInfoDialog(
      context: context,
      title: 'Complexity suggestion ready',
      content:
          'Please review the AI suggestion under Complexity, adopt Low, Medium, or High if appropriate, then click the workflow button again.',
      palette: widget.palette,
    );
    return true;
  }

  void _publishAssigneeSnapshot() {
    _assigneeSnapshot.value = AsanaAssigneePickerSnapshot(
      loading: _assigneePickerLoading,
      offices: _pickerOffices,
      teams: _pickerTeamsForRole(),
      staff: List<StaffForAssignment>.from(_pickerStaff),
      projectStaff: _projectAssigneeStaff(),
      hasProjectTeam: _parentProject != null,
      error: _assigneePickerError,
    );
    _picSnapshot.value = AsanaAssigneePickerSnapshot(
      loading: _assigneePickerLoading,
      offices: _pickerOffices,
      teams: _pickerTeamsForRole(),
      staff: List<StaffForAssignment>.from(_pickerStaff),
      error: _assigneePickerError,
    );
  }

  Future<void> _loadParentContext(String? taskId) async {
    final id = taskId?.trim();
    if (id == null || id.isEmpty || !PostgrestConfig.isConfigured) {
      if (mounted) {
        setState(() {
          _parentTask = null;
          _parentProject = null;
        });
        _publishAssigneeSnapshot();
      }
      return;
    }
    Task? parent = context.read<AppState>().taskById(id);
    parent ??= await DatabaseService.fetchSingularTaskModelById(id);
    final projectId = parent?.projectId?.trim();
    if (projectId == null ||
        projectId.isEmpty ||
        !PostgrestConfig.isConfigured) {
      if (mounted) {
        setState(() {
          _parentTask = parent;
          _parentProject = null;
        });
        _publishAssigneeSnapshot();
      }
      return;
    }
    try {
      final project = await DatabaseService.fetchProjectById(projectId);
      if (mounted) {
        setState(() {
          _parentTask = parent;
          _parentProject = project;
        });
        _publishAssigneeSnapshot();
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _parentTask = parent;
          _parentProject = null;
        });
        _publishAssigneeSnapshot();
      }
    }
  }

  List<StaffForAssignment> _projectAssigneeStaff() {
    final project = _parentProject;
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

  Future<void> _loadAssigneeStaff() async {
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

  void _syncPicAfterAssigneesChange() {
    _publishAssigneeSnapshot();
  }

  String _labelForAssigneeId(String id, AppState state) {
    for (final s in _pickerStaff) {
      if (s.assigneeId == id) return s.name;
    }
    return state.assigneeById(id)?.name ?? id;
  }

  bool get _canOpenAnchoredPicker =>
      DateTime.now().millisecondsSinceEpoch >
      _anchoredPickerReopenBlockedUntilMs;

  void _blockAnchoredPickerReopen() {
    _anchoredPickerReopenBlockedUntilMs =
        DateTime.now().millisecondsSinceEpoch + 400;
  }

  List<({String id, String name})> _assigneeRowsForDisplay(AppState state) {
    final hiddenPic = _picAssigneeId?.trim();
    final rows =
        _assigneeIds
            .where((id) => hiddenPic == null || id.trim() != hiddenPic)
            .map((id) => (id: id, name: _labelForAssigneeId(id, state)))
            .toList()
          ..sort((a, b) => a.name.compareTo(b.name));
    return rows;
  }

  Set<String> _visibleAssigneeIdsForPicker() {
    final hiddenPic = _picAssigneeId?.trim();
    return _assigneeIds
        .where((id) => hiddenPic == null || id.trim() != hiddenPic)
        .toSet();
  }

  List<String> _effectiveAssigneeIdsForSave({Set<String>? visibleIds}) {
    final ids = <String>{};
    for (final raw in visibleIds ?? _assigneeIds) {
      final id = raw.trim();
      if (id.isNotEmpty) ids.add(id);
    }
    final pic = _picAssigneeId?.trim();
    if (pic != null && pic.isNotEmpty) ids.add(pic);
    return ids.toList();
  }

  void _removeAssignee(String assigneeId) {
    final state = context.read<AppState>();
    if (_picSelfLockApplies(state, _subtask) &&
        _matchesCurrentStaff(state, assigneeId)) {
      showAsanaInfoDialog(
        context: context,
        title: 'PIC cannot remove themselves',
        content: 'As PIC, you must remain both an assignee and the PIC.',
        palette: widget.palette,
      );
      return;
    }
    setState(() {
      _assigneeIds.remove(assigneeId);
      _syncPicAfterAssigneesChange();
    });
  }

  void _removePic(String assigneeId) {
    final state = context.read<AppState>();
    if (_picSelfLockApplies(state, _subtask) &&
        _matchesCurrentStaff(state, assigneeId)) {
      showAsanaInfoDialog(
        context: context,
        title: 'PIC cannot remove themselves',
        content: 'As PIC, you must remain both an assignee and the PIC.',
        palette: widget.palette,
      );
      return;
    }
    setState(() {
      final previousPic = _picAssigneeId?.trim();
      _picAssigneeId = null;
      if (previousPic != null && previousPic.isNotEmpty) {
        _assigneeIds.remove(previousPic);
      }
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
      await _loadAssigneeStaff();
    }
    if (!mounted || !_assigneeSnapshot.value.hasData) {
      final err = _assigneePickerError?.trim();
      await showAsanaInfoDialog(
        context: context,
        title: 'Could not load teammates',
        content: err != null && err.isNotEmpty
            ? err
            : 'Please try again in a moment.',
        palette: widget.palette,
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
    if (!mounted || _effectiveCreateMode || !_creatorInactive) return;
    await _commitInactiveCreator(state);
  }

  Future<void> _loadInactiveCreator() async {
    final state = context.read<AppState>();
    if (_effectiveCreateMode || state.adminViewMode || !state.directorOrAbove) {
      if (mounted) setState(() => _creatorInactive = false);
      return;
    }
    final row = _subtask;
    if (row == null) {
      if (mounted) setState(() => _creatorInactive = false);
      return;
    }
    final key = row.createByStaffId;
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
    if (_effectiveCreateMode || !_creatorInactive || state.adminViewMode) {
      return;
    }
    final row = _subtask;
    final id = row?.id.trim() ?? '';
    if (row == null || id.isEmpty) return;
    final chosen = _creatorRows(state);
    if (chosen.isEmpty) return;
    final by = state.userStaffAppId?.trim() ?? '';
    if (by.isEmpty) return;
    final err = await DatabaseService.reassignInactiveCreator(
      table: 'subtask',
      rowId: id,
      creatorStaffLookupKey: chosen.single.id,
      reassignedByStaffLookupKey: by,
    );
    if (!mounted) return;
    if (err != null) {
      await showAsanaInfoDialog(
        context: context,
        title: 'Could not change creator',
        content: err,
        palette: widget.palette,
      );
      await _loadInactiveCreator();
      return;
    }
    final fresh = await DatabaseService.fetchSubtaskById(id);
    if (!mounted) return;
    if (fresh != null) setState(() => _subtask = fresh);
    widget.onChanged?.call();
    await _loadInactiveCreator();
  }

  Future<void> _pickAssignees(BuildContext anchorContext) async {
    if (!_canOpenAnchoredPicker) return;
    if (_assigneePickerLoading || !_assigneeSnapshot.value.hasData) {
      await _loadAssigneeStaff();
    }
    if (!mounted || !_assigneeSnapshot.value.hasData) {
      final err = _assigneePickerError?.trim();
      await showAsanaInfoDialog(
        context: context,
        title: 'Could not load teammates',
        content: err != null && err.isNotEmpty
            ? err
            : 'Please try again in a moment.',
        palette: widget.palette,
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
        if (_picSelfLockApplies(state, _subtask) &&
            !_effectiveAssigneeIdsForSave(
              visibleIds: s,
            ).any((id) => _matchesCurrentStaff(state, id))) {
          showAsanaInfoDialog(
            context: context,
            title: 'PIC cannot remove themselves',
            content: 'As PIC, you must remain both an assignee and the PIC.',
            palette: widget.palette,
          );
          return;
        }
        setState(() {
          _assigneeIds
            ..clear()
            ..addAll(_effectiveAssigneeIdsForSave(visibleIds: s));
          _syncPicAfterAssigneesChange();
        });
      },
    );
  }

  Future<void> _pickPic(BuildContext anchorContext, AppState state) async {
    if (!_canOpenAnchoredPicker) return;
    if (_assigneePickerLoading || !_picSnapshot.value.hasData) {
      await _loadAssigneeStaff();
    }
    if (!mounted || !_picSnapshot.value.hasData) {
      final err = _assigneePickerError?.trim();
      await showAsanaInfoDialog(
        context: context,
        title: 'Could not load teammates',
        content: err != null && err.isNotEmpty
            ? err
            : 'Please try again in a moment.',
        palette: widget.palette,
      );
      return;
    }
    await showAsanaAssigneePicker(
      anchorLink: _picAnchorLink,
      anchorContext: anchorContext,
      snapshot: _picSnapshot,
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
            _assigneeIds.remove(previousPic);
          }
          _picAssigneeId = choice;
          if (choice != null && choice.isNotEmpty) {
            _assigneeIds.add(choice);
          }
          _publishAssigneeSnapshot();
        });
      },
    );
  }

  List<String> _picMenuAssigneeIds(AppState state) {
    final projectPicKeys =
        _parentProject?.picStaffUuids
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
      if (_effectiveCreateMode && !_toBeCommenced) {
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

  DateTime? _dateOnly(DateTime? value) {
    if (value == null) return null;
    return DateUtils.dateOnly(value);
  }

  bool _timelineMatchesSaved(SingularSubtask s) {
    return _dateOnly(_startDate) == _dateOnly(s.startDate) &&
        _dateOnly(_dueDate) == _dateOnly(s.dueDate);
  }

  Future<bool> _validateParentTaskTimeline() {
    return _validateParentTaskTimelineFor(start: _startDate, due: _dueDate);
  }

  Future<bool> _validateParentTaskTimelineFor({
    DateTime? start,
    DateTime? due,
  }) async {
    final parent = _parentTask;
    if (parent == null) return true;
    final parentStart = _dateOnly(parent.startDate);
    final parentDue = _dateOnly(parent.endDate);
    final subStart = _dateOnly(start);
    final subDue = _dateOnly(due);
    final startViolated =
        parentStart != null &&
        subStart != null &&
        subStart.isBefore(parentStart);
    final dueViolated =
        parentDue != null && subDue != null && subDue.isAfter(parentDue);
    if (!startViolated && !dueViolated) return true;
    if (startViolated) {
      await showAsanaInfoDialog(
        context: context,
        title: 'Sub-task start date is invalid',
        content:
            'The sub-task start date cannot be earlier than the parent task start date.\n\n'
            'Parent task start date: ${_date(parentStart)}\n'
            'Selected sub-task start date: ${_date(subStart)}',
        palette: widget.palette,
      );
      return false;
    }
    await showAsanaInfoDialog(
      context: context,
      title: 'Sub-task due date is invalid',
      content:
          'The sub-task due date cannot be later than the parent task due date.\n\n'
          'Parent task due date: ${_date(parentDue)}\n'
          'Selected sub-task due date: ${_date(subDue)}',
      palette: widget.palette,
    );
    return false;
  }

  bool get _toBeCommenced =>
      _localCommencementStatus == commencementToBeCommenced;

  bool get _recurrenceActive =>
      _effectiveCreateMode && _recurrenceExpanded && !_toBeCommenced;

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

  Future<void> _pickCompletionDate(
    BuildContext anchorContext,
    SingularSubtask s,
  ) async {
    if (await _blockAdminReadOnlyWrite()) return;
    final state = context.read<AppState>();
    if (!_isCreator(state) ||
        !_subtaskIsCompleted(s) ||
        s.isDeleted ||
        _saving) {
      return;
    }
    final picked = await showAsanaAnchoredDateThenTimePicker(
      anchorContext: anchorContext,
      initialUtc: _completionDate ?? s.completionDate,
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

  bool _parentProjectPaused(AppState state) {
    final project = _parentProject;
    if (project != null) return project.isPaused;
    final projectId = _parentTask?.projectId?.trim();
    if (projectId == null || projectId.isEmpty) return false;
    for (final p in state.projects) {
      if (p.id == projectId) return p.isPaused;
    }
    return false;
  }

  bool _subtaskEffectivelyPaused(AppState state, SingularSubtask s) {
    return s.isPaused ||
        (_parentTask?.isPaused ?? false) ||
        _parentProjectPaused(state);
  }

  bool _parentBlocksSubtaskResume(AppState state) {
    if (_parentTask?.isPaused ?? false) return true;
    if (_parentProjectPaused(state)) return true;
    final sid = _parentTask?.subprojectId?.trim();
    if (sid == null || sid.isEmpty) return false;
    return state.subprojectById(sid)?.isPaused ?? false;
  }

  String _subtaskDisplayStatus(AppState state, SingularSubtask? s) {
    if (s != null && _subtaskEffectivelyPaused(state, s)) return 'Paused';
    return _draftStatus ?? s?.status ?? 'Todo';
  }

  bool _subtaskIsCompleted(SingularSubtask? s) {
    final raw = (_draftStatus ?? s?.status ?? '').trim().toLowerCase();
    return raw == 'completed' || raw == 'complete';
  }

  Future<void> _setSubtaskPause(
    AppState state,
    SingularSubtask s, {
    required bool paused,
  }) async {
    if (await _blockAdminReadOnlyWrite()) return;
    final canChangePause = paused
        ? _isCreator(state)
        : (_isCreator(state) || _isPic(state, s));
    if (!canChangePause ||
        s.isDeleted ||
        s.isPaused == paused ||
        (!paused && _parentBlocksSubtaskResume(state))) {
      return;
    }
    if (await _suggestComplexityBeforeSubtaskWorkflowIfEmpty(state)) return;
    setState(() => _saving = true);
    AsanaBlockingLoadingOverlay.show(context);
    try {
      final assigneeChangeRecipientStaffKeys =
          _subtaskAssigneeChangeRecipientStaffKeys(s);
      final composite = await _savePendingSubtaskEditsForWorkflowEmail(
        state,
        s,
      );
      if (composite == null) return;
      final err = await DatabaseService.updateSubtaskRow(
        subtaskId: s.id,
        updatePauseStatus: true,
        pauseStatus: paused ? 'Paused' : 'Not Paused',
        updaterStaffLookupKey: state.userStaffAppId,
      );
      if (err != null && mounted) {
        await showAsanaInfoDialog(
          context: context,
          title: paused
              ? 'Could not pause sub-task'
              : 'Could not resume sub-task',
          content: err,
          palette: widget.palette,
        );
        return;
      }
      if (mounted) {
        setState(() {
          _subtask = s.copyWith(pauseStatus: paused ? 'Paused' : 'Not Paused');
        });
      }
      widget.onChanged?.call();
      await _notifyEmail(
        paused ? 'Sub-task paused email' : 'Sub-task resumed email',
        (token) => paused
            ? BackendApi().notifySubtaskPaused(
                idToken: token,
                subtaskId: s.id,
                changes: [
                  ...composite.changes,
                  {
                    'field': 'status',
                    'oldValue': 'Incomplete',
                    'newValue': 'Paused',
                  },
                ],
                commentAddedText: composite.comment,
                extraRecipientStaffKeys: assigneeChangeRecipientStaffKeys,
              )
            : BackendApi().notifySubtaskResumed(
                idToken: token,
                subtaskId: s.id,
                changes: [
                  ...composite.changes,
                  {
                    'field': 'status',
                    'oldValue': 'Paused',
                    'newValue': 'Incomplete',
                  },
                ],
                commentAddedText: composite.comment,
                extraRecipientStaffKeys: assigneeChangeRecipientStaffKeys,
              ),
      );
    } finally {
      AsanaBlockingLoadingOverlay.hide();
      if (mounted) setState(() => _saving = false);
    }
  }

  String _buildParentContext(Task? p, AppState state) {
    if (p == null) return '';
    final projectDescription =
        _parentProject?.description.trim().isNotEmpty == true
        ? _parentProject!.description.trim()
        : (p.projectDescription?.trim() ?? '');
    return '''
Task: ${p.name.trim()}
Description: ${p.description.trim()}
Project: ${p.projectName?.trim() ?? '(none)'}
Project description: ${projectDescription.isEmpty ? '(empty)' : projectDescription}
Assignees: ${p.assigneeIds.map((id) => _nameFor(state, id)).join(', ')}
PIC: ${_nameFor(state, p.pic)}
Status: ${p.dbStatus ?? 'Incomplete'}
Priority: ${priorityToDisplayName(p.priority)}
Complexity: ${p.complexity?.trim().isNotEmpty == true ? p.complexity!.trim() : '(empty)'}
Start: ${_date(p.startDate)}
Due: ${_date(p.endDate)}
''';
  }

  List<({String url, String description})> _websiteAttachmentsForAi() {
    return _attachments
        .where(_draftShowsAsWebsiteLink)
        .map(
          (a) => (
            url: a.urlController.text.trim(),
            description: a.descController.text.trim(),
          ),
        )
        .where((a) => a.url.isNotEmpty)
        .toList();
  }

  void _ensureSubtaskAi(AppState state) {
    if (!_effectiveCreateMode && _subtask == null) return;
    final p = _parentTask;

    _subtaskAi ??= AsanaTaskAiController(
      mode: AsanaTaskAiAssistantMode.subtaskFields,
      readOnly: () => _saving,
      auditContext: () => AsanaAiAuditContext(
        entityType: 'subtask',
        entityId: _effectiveCreateMode ? null : _subtask?.id,
        staffId: state.userStaffId,
        staffDisplayName: _nameFor(state, state.userStaffAppId),
        actionType: _effectiveCreateMode ? 'create' : 'update',
      ),
      subtaskSnapshot: () => AsanaSubtaskAiFormSnapshot(
        subtaskName: _nameController.text.trim(),
        description: stripInlineImageMarkers(_descController.text),
        currentComment: _commentController.text.trim(),
        assigneesLabel: _assigneeRowsForDisplay(
          state,
        ).map((a) => a.name).where((n) => n.isNotEmpty).join(', '),
        picLabel: _picAssigneeId == null
            ? ''
            : _labelForAssigneeId(_picAssigneeId!, state),
        priority: _localPriority,
        complexity: _localComplexity?.trim() ?? '',
        commencementStatus: _localCommencementStatus,
        startDate: _startDate,
        dueDate: _dueDate,
        canEditName: _canEditSubtaskDetails(state, _subtask),
        canEditReason: _canEditSubtaskDetails(state, _subtask),
        reason: _reasonController.text.trim(),
        parentTaskContext: _buildParentContext(p, state),
        staff: _pickerStaff
            .map((s) => (id: s.assigneeId, name: s.name.trim()))
            .where((s) => s.name.isNotEmpty)
            .toList(),
        canSuggestAssignees: _canEditSubtaskDetails(state, _subtask),
        selectedAssigneeIds: _visibleAssigneeIdsForPicker(),
        picAssigneeId: _picAssigneeId,
        websiteAttachments: _websiteAttachmentsForAi(),
        canSuggestRecurrence: _effectiveCreateMode,
        recurrenceEnabled: _recurrenceExpanded,
        recurrence: _recurrence,
      ),
      onApplySubtaskName: (v) => setState(() => _nameController.text = v),
      onApplySubtaskDescription: (v) =>
          setState(() => _descController.text = v),
      onApplySubtaskAssignees: (ids) => setState(() {
        _assigneeIds
          ..clear()
          ..addAll(ids);
        _syncPicAfterAssigneesChange();
      }),
      onApplySubtaskPic: (id) => setState(() {
        final previousPic = _picAssigneeId?.trim();
        if (previousPic != null && previousPic.isNotEmpty) {
          _assigneeIds.remove(previousPic);
        }
        _picAssigneeId = id;
        _assigneeIds.add(id);
        _publishAssigneeSnapshot();
      }),
      onApplySubtaskPriority: (p) => setState(() => _localPriority = p),
      onApplySubtaskCommencementStatus: (v) => setState(() {
        _localCommencementStatus = normalizeCommencementStatus(v);
        if (_toBeCommenced) {
          _startDate = null;
          _dueDate = null;
        } else {
          _restoreDefaultDatesIfMissing();
        }
      }),
      onApplySubtaskComplexity: (v) => setState(() => _localComplexity = v),
      onApplySubtaskStartDate: (d) =>
          setState(() => _startDate = DateTime(d.year, d.month, d.day)),
      onApplySubtaskDueDate: (d) =>
          setState(() => _dueDate = DateTime(d.year, d.month, d.day)),
      onApplyReason: (v) => setState(() => _reasonController.text = v),
      onApplyComment: (v) => setState(() => _commentController.text = v),
      onApplyWebsiteLink: _applyWebsiteLinkFromAi,
      onApplySubtaskRecurrence: _applyRecurrenceFromAi,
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

  void _applyWebsiteLinkFromAi(String url, String desc) {
    setState(() {
      _attachments.add(
        _SubtaskAttachmentDraft(url: url, desc: desc, isWebsiteLink: true),
      );
    });
  }

  bool _draftShowsAsWebsiteLink(_SubtaskAttachmentDraft draft) {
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

  bool _attachmentDraftIsImage(_SubtaskAttachmentDraft draft) {
    final mime = draft.mimeType?.toLowerCase().trim() ?? '';
    if (mime.startsWith('image/')) return true;
    final name = draft.pendingFilename?.trim().isNotEmpty == true
        ? draft.pendingFilename!.trim()
        : draft.descController.text.trim();
    if (_attachmentMimeTypeFromName(name) != null) return true;
    final rawUrl = draft.urlController.text.trim();
    final uri = Uri.tryParse(rawUrl);
    final urlPath = uri?.path;
    if (_attachmentMimeTypeFromName(urlPath) != null) return true;
    final storagePath =
        AttachmentUploadService.objectPathFromStorageDownloadUrl(rawUrl);
    return _attachmentMimeTypeFromName(storagePath) != null;
  }

  bool _shouldAttemptAttachmentImagePreview(_SubtaskAttachmentDraft draft) {
    if (_attachmentDraftIsImage(draft)) return true;
    return !draft.isPendingFile &&
        isUploadedFileAttachmentUrl(draft.urlController.text.trim());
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

  Future<String?> _replaceSubtaskFileAndUrlAttachments(String subtaskId) async {
    final fileErr = await DatabaseService.replaceFileAttachments(
      entityType: 'subtask',
      entityId: subtaskId,
      rows: _fileAttachmentPayload(),
    );
    if (fileErr != null) return fileErr;
    return DatabaseService.replaceUrlAttachments(
      entityType: 'subtask',
      entityId: subtaskId,
      rows: _urlAttachmentPayload(),
    );
  }

  Future<void> _save() async {
    if (await _blockAdminReadOnlyWrite()) return;
    final s = _subtask;
    if (!_effectiveCreateMode && s == null) return;
    final state = context.read<AppState>();
    if (_effectiveCreateMode && !_canCreateUnderParent(state)) {
      await showAsanaInfoDialog(
        context: context,
        title: 'Not allowed',
        content:
            'Only members of the project, sub-project, or task (creator, assignee, or PIC) can create a sub-task.',
        palette: widget.palette,
      );
      return;
    }

    final newName = _nameController.text.trim();
    if (newName.isEmpty) {
      await showAsanaInfoDialog(
        context: context,
        title: 'Sub-task name required',
        content: 'Please fill in the sub-task name before continuing.',
        palette: widget.palette,
      );
      return;
    }
    final canEditDetails = _canEditSubtaskDetails(state, s);
    final effectiveAssigneeIds = _effectiveAssigneeIdsForSave();
    if (canEditDetails && effectiveAssigneeIds.isEmpty) {
      await showAsanaInfoDialog(
        context: context,
        title: 'Assignee required',
        content: 'Select at least one assignee before continuing.',
        palette: widget.palette,
      );
      return;
    }
    if (canEditDetails &&
        effectiveAssigneeIds.length > DatabaseService.taskAssigneeSlotCount) {
      await showAsanaInfoDialog(
        context: context,
        title: 'Too many assignees',
        content:
            'Select no more than ${DatabaseService.taskAssigneeSlotCount} assignees.',
        palette: widget.palette,
      );
      return;
    }
    if (canEditDetails &&
        effectiveAssigneeIds.length == 1 &&
        _picAssigneeId == null) {
      _picAssigneeId = effectiveAssigneeIds.first;
      _assigneeIds.add(effectiveAssigneeIds.first);
    }
    if (canEditDetails &&
        effectiveAssigneeIds.length > 1 &&
        _picAssigneeId == null) {
      await showAsanaInfoDialog(
        context: context,
        title: 'PIC required',
        content: 'Choose a PIC before continuing.',
        palette: widget.palette,
      );
      return;
    }
    if (!await _validatePicSelfLock(state, s)) return;
    final complexity = _localComplexity?.trim();
    if (_effectiveCreateMode && (complexity == null || complexity.isEmpty)) {
      await showAsanaInfoDialog(
        context: context,
        title: 'Complexity required',
        content: 'Please choose Low, Medium, or High before continuing.',
        palette: widget.palette,
      );
      return;
    }
    if (_needsChangeDueReason() && _reasonController.text.trim().isEmpty) {
      await showAsanaConfirmDialog(
        context: context,
        title: 'Reason required',
        content:
            'Please explain why this sub-task needs more time than expected before continuing.',
        confirmText: 'OK',
        palette: widget.palette,
      );
      return;
    }
    final createPlans = _effectiveCreateMode
        ? _createOccurrencePlans(newName)
        : const <({DateTime? start, DateTime? due, String name})>[];
    if (_effectiveCreateMode && _recurrenceActive && createPlans.isEmpty) {
      await showAsanaInfoDialog(
        context: context,
        title: 'No recurring dates',
        content:
            'No start dates match this pattern for the selected Start at / End settings. Adjust the pattern or range.',
        palette: widget.palette,
      );
      return;
    }
    if (canEditDetails) {
      if (_effectiveCreateMode) {
        for (final plan in createPlans) {
          if (!await _validateParentTaskTimelineFor(
            start: plan.start,
            due: plan.due,
          )) {
            return;
          }
        }
      } else if (!await _validateParentTaskTimeline()) {
        return;
      }
    }
    final creatorRow = _creatorRows(state);
    if (_effectiveCreateMode &&
        state.directorOrAbove &&
        creatorRow.isEmpty) {
      await showAsanaInfoDialog(
        context: context,
        title: 'Creator required',
        content: 'Choose one creator.',
        palette: widget.palette,
      );
      return;
    }
    setState(() => _saving = true);
    await AsanaBlockingLoadingOverlay.showAfterFrame(context);
    try {
      if (_effectiveCreateMode) {
        final commentText = stripInlineImageMarkers(_commentController.text);
        String? firstId;
        var createdCount = 0;
        final createdIds = <String>[];
        try {
        for (var i = 0; i < createPlans.length; i++) {
          final plan = createPlans[i];
          final ins = await DatabaseService.insertSubtaskRow(
            taskId: widget.parentTaskId!,
            subtaskName: plan.name,
            description: stripInlineImageMarkers(_descController.text),
            priorityDisplay: priorityToDisplayName(_localPriority),
            complexity: complexity!,
            status: _draftStatus,
            commencementStatus: _localCommencementStatus,
            startDate: plan.start,
            dueDate: plan.due,
            assigneeStaffUuids: effectiveAssigneeIds,
            picStaffUuid: _picAssigneeId ?? '',
            creatorStaffLookupKey: state.directorOrAbove
                ? creatorRow.single.id
                : state.userStaffAppId,
            enteredByStaffLookupKey: state.userStaffAppId,
            initialComment: null,
            changeDueReason: _needsChangeDueReason()
                ? _reasonController.text.trim()
                : null,
            commencementNote: _commencementNoteForSave(),
          );
          if (ins.error != null && mounted) {
            await showAsanaInfoDialog(
              context: context,
              title: createdCount == 0
                  ? 'Could not create sub-task'
                  : 'Recurring create stopped',
              content: createdCount == 0
                  ? ins.error!
                  : 'Created $createdCount of ${createPlans.length}. ${ins.error!}',
              palette: widget.palette,
            );
            if (firstId != null) {
              _notifyParentTaskOfSubtaskChange();
              widget.onCreated?.call(firstId);
            }
            return;
          }
          final newSubtaskId = ins.subtaskId;
          if (newSubtaskId == null || newSubtaskId.isEmpty) return;
          createdCount++;
          firstId ??= newSubtaskId;
          createdIds.add(newSubtaskId);
          if (i == 0) {
            _subtaskAi?.attachCreatedEntityId(newSubtaskId);
            final uploadErr = await _uploadPendingCreateAttachments(
              newSubtaskId,
              state,
            );
            if (uploadErr != null && mounted) {
              await showAsanaInfoDialog(
                context: context,
                title: 'Attachment upload failed',
                content: uploadErr,
                palette: widget.palette,
              );
              return;
            }
            final created = await DatabaseService.fetchSubtaskById(newSubtaskId);
            String? draftCommentId;
            if (commentText.isNotEmpty ||
                _hasPendingInlineImages('subtask_comment', 'draft')) {
              final comment = await DatabaseService.insertSubtaskCommentRow(
                subtaskId: newSubtaskId,
                description: commentText.isNotEmpty
                    ? commentText
                    : inlineImageOnlyCommentPlaceholder,
                creatorStaffLookupKey: state.userStaffAppId,
              );
              if (comment.error != null && mounted) {
                await showAsanaInfoDialog(
                  context: context,
                  title: 'Could not add comment',
                  content: comment.error!,
                  palette: widget.palette,
                );
                return;
              }
              draftCommentId = comment.commentId;
            }
            if (created != null) {
              final inlineErr = await _commitPendingInlineImages(
                subtask: created,
                state: state,
                entityIdOverrides: {
                  'draft_description': newSubtaskId,
                  newSubtaskId: newSubtaskId,
                  if (draftCommentId != null) 'draft': draftCommentId,
                },
              );
              if (inlineErr != null && mounted) {
                await showAsanaInfoDialog(
                  context: context,
                  title: 'Could not save inline image',
                  content: inlineErr,
                  palette: widget.palette,
                );
                return;
              }
            }
            if (_attachments.isNotEmpty) {
              final attErr = await _replaceSubtaskFileAndUrlAttachments(
                newSubtaskId,
              );
              if (attErr != null && mounted) {
                await showAsanaInfoDialog(
                  context: context,
                  title: 'Could not save attachments',
                  content: attErr,
                  palette: widget.palette,
                );
                return;
              }
            }
          }
        }
        } finally {
          await _notifyCreateAssignmentEmails(
            createdIds: createdIds,
            seriesName: newName,
          );
        }
        final newSubtaskId = firstId;
        if (mounted) {
          if (newSubtaskId != null && newSubtaskId.isNotEmpty) {
            _notifyParentTaskOfSubtaskChange();
            widget.onCreated?.call(newSubtaskId);
            final row = await DatabaseService.fetchSubtaskById(newSubtaskId);
            if (!mounted) return;
            if (row != null) {
              _subtaskAi?.clearAllSuggestions();
              setState(() {
                _createdInPlace = true;
                _subtask = row;
                _loading = false;
                _nameController.text = row.subtaskName;
                _descController.text = stripInlineImageMarkers(row.description);
                _reasonController.text = row.changeDueReason ?? '';
                _commencementNoteController.text = row.commencementNote ?? '';
                _startDate = row.startDate;
                _dueDate = row.dueDate;
                _completionDate = row.completionDate;
                _draftStatus = row.status;
              });
              await _loadAttachments(row);
            }
          } else if (widget.onClose != null) {
            widget.onClose!();
          }
        }
        return;
      }

      final isCreator = _isCreator(state);
      final canEditDetails = _canEditSubtaskDetails(state, s);
      final changesForEmail = canEditDetails
          ? _subtaskChangesForEmail(state, s!)
          : <Map<String, String>>[];
      if (canEditDetails) {
        final err = await DatabaseService.updateSubtaskRow(
          subtaskId: s!.id,
          subtaskName: newName,
          description: stripInlineImageMarkers(_descController.text),
          priorityDisplay: priorityToDisplayName(_localPriority),
          complexity: _localComplexity,
          status: _draftStatus,
          commencementStatus: _localCommencementStatus,
          clearStartDate: _startDate == null,
          startDate: _startDate,
          clearDueDate: _dueDate == null,
          dueDate: _dueDate,
          assigneeSlots: _effectiveAssigneeIdsForSave(),
          picStaffLookupKey: _picAssigneeId ?? '',
          updateChangeDueReason: true,
          changeDueReason: _needsChangeDueReason()
              ? _reasonController.text.trim()
              : null,
          updateCommencementNote: true,
          commencementNote: _commencementNoteForSave(),
          updaterStaffLookupKey: state.userStaffAppId,
          completionDateAt: _subtaskIsCompleted(s)
              ? _completionDateOverrideToSave(s.completionDate)
              : null,
        );
        if (err != null && mounted) {
          await showAsanaInfoDialog(
            context: context,
            title: 'Could not update sub-task',
            content: err,
            palette: widget.palette,
          );
          return;
        }
      }

      final commentText = stripInlineImageMarkers(_commentController.text);
      String? commentId;
      if (!await _saveDirtyPostedComments(state)) return;
      if (commentText.isNotEmpty ||
          _hasPendingInlineImages('subtask_comment', 'draft')) {
        final ins = await DatabaseService.insertSubtaskCommentRow(
          subtaskId: s!.id,
          description: commentText.isNotEmpty
              ? commentText
              : inlineImageOnlyCommentPlaceholder,
          creatorStaffLookupKey: state.userStaffAppId,
        );
        if (ins.error != null && mounted) {
          await showAsanaInfoDialog(
            context: context,
            title: 'Could not add comment',
            content: ins.error!,
            palette: widget.palette,
          );
        } else {
          commentId = ins.commentId;
          if (commentId == null || commentId.isEmpty) {
            await showAsanaInfoDialog(
              context: context,
              title: 'Could not add comment',
              content:
                  'The comment was not saved because the database did not return a comment id.',
              palette: widget.palette,
            );
            return;
          }
          _commentController.clear();
          await _loadComments(s);
        }
      }
      final inlineErr = await _commitPendingInlineImages(
        subtask: s!,
        state: state,
        entityIdOverrides: commentId == null ? const {} : {'draft': commentId},
      );
      if (inlineErr != null && mounted) {
        await showAsanaInfoDialog(
          context: context,
          title: 'Could not save inline image',
          content: inlineErr,
          palette: widget.palette,
        );
        return;
      }
      if (isCreator) {
        final attErr = await _replaceSubtaskFileAndUrlAttachments(s!.id);
        if (attErr != null && mounted) {
          await showAsanaInfoDialog(
            context: context,
            title: 'Could not save attachments',
            content: attErr,
            palette: widget.palette,
          );
          return;
        }
      }

      _subtaskAi?.clearAllSuggestions();
      await _load();
      _notifyParentTaskOfSubtaskChange();
      if (canEditDetails) {
        await _notifyEmail(
          'Sub-task update email',
          (token) => BackendApi().notifySubtaskUpdated(
            idToken: token,
            subtaskId: s!.id,
            changes: changesForEmail,
            commentAddedText: commentText,
            extraRecipientStaffKeys: s.assigneeIds,
            subtaskCommentId: commentId,
          ),
        );
      } else if (commentId != null) {
        await _notifyEmail(
          'Sub-task update email',
          (token) => BackendApi().notifySubtaskUpdated(
            idToken: token,
            subtaskId: s!.id,
            commentAddedText: commentText,
            subtaskCommentId: commentId!,
          ),
        );
      }
    } finally {
      AsanaBlockingLoadingOverlay.hide();
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<
    ({List<Map<String, String>> changes, String comment, String? commentId})?
  >
  _savePendingSubtaskEditsForWorkflowEmail(
    AppState state,
    SingularSubtask s, {
    bool allowStoredTimeline = false,
  }) async {
    final newName = _nameController.text.trim();
    if (newName.isEmpty) {
      AsanaBlockingLoadingOverlay.hide();
      if (mounted) setState(() => _saving = false);
      await showAsanaInfoDialog(
        context: context,
        title: 'Sub-task name required',
        content: 'Please fill in the sub-task name before continuing.',
        palette: widget.palette,
      );
      return null;
    }
    final canEditDetails = _canEditSubtaskDetails(state, s);
    final effectiveAssigneeIds = _effectiveAssigneeIdsForSave();
    if (canEditDetails && effectiveAssigneeIds.isEmpty) {
      AsanaBlockingLoadingOverlay.hide();
      if (mounted) setState(() => _saving = false);
      await showAsanaInfoDialog(
        context: context,
        title: 'Assignee required',
        content: 'Select at least one assignee before continuing.',
        palette: widget.palette,
      );
      return null;
    }
    if (canEditDetails &&
        effectiveAssigneeIds.length > DatabaseService.taskAssigneeSlotCount) {
      AsanaBlockingLoadingOverlay.hide();
      if (mounted) setState(() => _saving = false);
      await showAsanaInfoDialog(
        context: context,
        title: 'Too many assignees',
        content:
            'Select no more than ${DatabaseService.taskAssigneeSlotCount} assignees.',
        palette: widget.palette,
      );
      return null;
    }
    if (canEditDetails &&
        effectiveAssigneeIds.length == 1 &&
        _picAssigneeId == null) {
      _picAssigneeId = effectiveAssigneeIds.first;
      _assigneeIds.add(effectiveAssigneeIds.first);
    }
    if (canEditDetails &&
        effectiveAssigneeIds.length > 1 &&
        _picAssigneeId == null) {
      AsanaBlockingLoadingOverlay.hide();
      if (mounted) setState(() => _saving = false);
      await showAsanaInfoDialog(
        context: context,
        title: 'PIC required',
        content: 'Choose a PIC before continuing.',
        palette: widget.palette,
      );
      return null;
    }
    if (!await _validatePicSelfLock(state, s)) return null;
    if (_needsChangeDueReason() && _reasonController.text.trim().isEmpty) {
      AsanaBlockingLoadingOverlay.hide();
      if (mounted) setState(() => _saving = false);
      await showAsanaConfirmDialog(
        context: context,
        title: 'Reason required',
        content:
            'Please explain why this sub-task needs more time than expected before continuing.',
        confirmText: 'OK',
        palette: widget.palette,
      );
      return null;
    }
    final skipStoredTimeline =
        allowStoredTimeline && _timelineMatchesSaved(s);
    if (canEditDetails &&
        !skipStoredTimeline &&
        !await _validateParentTaskTimeline()) {
      AsanaBlockingLoadingOverlay.hide();
      if (mounted) setState(() => _saving = false);
      return null;
    }

    final changesForEmail = canEditDetails
        ? _subtaskChangesForEmail(state, s)
        : <Map<String, String>>[];
    if (canEditDetails) {
      final err = await DatabaseService.updateSubtaskRow(
        subtaskId: s.id,
        subtaskName: newName,
        description: stripInlineImageMarkers(_descController.text),
        priorityDisplay: priorityToDisplayName(_localPriority),
        complexity: _localComplexity,
        status: s.status,
        commencementStatus: _localCommencementStatus,
        clearStartDate: _startDate == null,
        startDate: _startDate,
        clearDueDate: _dueDate == null,
        dueDate: _dueDate,
        assigneeSlots: effectiveAssigneeIds,
        picStaffLookupKey: _picAssigneeId ?? '',
        updateChangeDueReason: true,
        changeDueReason: _needsChangeDueReason()
            ? _reasonController.text.trim()
            : null,
        updateCommencementNote: true,
        commencementNote: _commencementNoteForSave(),
        updaterStaffLookupKey: state.userStaffAppId,
      );
      if (err != null && mounted) {
        await showAsanaInfoDialog(
          context: context,
          title: 'Could not update sub-task',
          content: err,
          palette: widget.palette,
        );
        return null;
      }
    }

    final attErr = await _replaceSubtaskFileAndUrlAttachments(s.id);
    if (attErr != null && mounted) {
      await showAsanaInfoDialog(
        context: context,
        title: 'Could not save attachments',
        content: attErr,
        palette: widget.palette,
      );
      return null;
    }

    final commentText = stripInlineImageMarkers(_commentController.text);
    if (!await _saveDirtyPostedComments(state)) return null;
    String? commentId;
    if (commentText.isNotEmpty ||
        _hasPendingInlineImages('subtask_comment', 'draft')) {
      final ins = await DatabaseService.insertSubtaskCommentRow(
        subtaskId: s.id,
        description: commentText.isNotEmpty
            ? commentText
            : inlineImageOnlyCommentPlaceholder,
        creatorStaffLookupKey: state.userStaffAppId,
      );
      if (ins.error != null && mounted) {
        await showAsanaInfoDialog(
          context: context,
          title: 'Could not add comment',
          content: ins.error!,
          palette: widget.palette,
        );
        return null;
      }
      commentId = ins.commentId;
      if (commentId == null || commentId.isEmpty) {
        await showAsanaInfoDialog(
          context: context,
          title: 'Could not add comment',
          content:
              'The comment was not saved because the database did not return a comment id.',
          palette: widget.palette,
        );
        return null;
      }
      _commentController.clear();
      await _loadComments(s);
    }
    final inlineErr = await _commitPendingInlineImages(
      subtask: s,
      state: state,
      entityIdOverrides: commentId == null ? const {} : {'draft': commentId},
    );
    if (inlineErr != null && mounted) {
      await showAsanaInfoDialog(
        context: context,
        title: 'Could not save inline image',
        content: inlineErr,
        palette: widget.palette,
      );
      return null;
    }
    await _loadAttachments(s);
    return (
      changes: changesForEmail,
      comment: commentText,
      commentId: commentId,
    );
  }

  Future<void> _deleteSubtask() async {
    if (await _blockAdminReadOnlyWrite()) return;
    final s = _subtask;
    if (s == null || !_isCreator(context.read<AppState>())) return;
    final state = context.read<AppState>();
    if (await _suggestComplexityBeforeSubtaskWorkflowIfEmpty(state)) return;
    final ok = await showAsanaConfirmDialog(
      context: context,
      title: 'Delete sub-task?',
      content: 'This marks the sub-task as deleted.',
      confirmText: 'Delete',
      isDestructive: true,
      palette: widget.palette,
    );
    if (ok != true || !mounted) return;
    setState(() => _saving = true);
    AsanaBlockingLoadingOverlay.show(context);
    try {
      final assigneeChangeRecipientStaffKeys =
          _subtaskAssigneeChangeRecipientStaffKeys(s);
      final composite = await _savePendingSubtaskEditsForWorkflowEmail(
        state,
        s,
      );
      if (composite == null) return;
      final err = await DatabaseService.markSubtaskDeleted(
        subtaskId: s.id,
        updaterStaffLookupKey: state.userStaffAppId,
      );
      if (err != null && mounted) {
        await showAsanaInfoDialog(
          context: context,
          title: 'Could not delete sub-task',
          content: err,
          palette: widget.palette,
        );
        return;
      }
      _notifyParentTaskOfSubtaskChange();
      await _notifyEmail(
        'Sub-task deleted email',
        (token) => BackendApi().notifySubtaskDeleted(
          idToken: token,
          subtaskId: s.id,
          changes: [
            ...composite.changes,
            {
              'field': 'status',
              'oldValue': s.status.trim().isNotEmpty
                  ? s.status.trim()
                  : 'Incomplete',
              'newValue': 'Deleted',
            },
          ],
          commentAddedText: composite.comment,
          extraRecipientStaffKeys: assigneeChangeRecipientStaffKeys,
        ),
      );
      if (mounted) widget.onClose?.call();
    } finally {
      AsanaBlockingLoadingOverlay.hide();
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _markCompleted(AppState state, SingularSubtask s) async {
    if (await _blockAdminReadOnlyWrite()) return;
    if (await _suggestComplexityBeforeSubtaskWorkflowIfEmpty(state)) return;
    final newName = _nameController.text.trim();
    if (newName.isEmpty) {
      await showAsanaInfoDialog(
        context: context,
        title: 'Sub-task name required',
        content: 'Please fill in the sub-task name before continuing.',
        palette: widget.palette,
      );
      return;
    }
    final canEditDetails = _canEditSubtaskDetails(state, s);
    final effectiveAssigneeIds = _effectiveAssigneeIdsForSave();
    if (canEditDetails && effectiveAssigneeIds.isEmpty) {
      await showAsanaInfoDialog(
        context: context,
        title: 'Assignee required',
        content: 'Select at least one assignee before continuing.',
        palette: widget.palette,
      );
      return;
    }
    if (canEditDetails &&
        effectiveAssigneeIds.length > DatabaseService.taskAssigneeSlotCount) {
      await showAsanaInfoDialog(
        context: context,
        title: 'Too many assignees',
        content:
            'Select no more than ${DatabaseService.taskAssigneeSlotCount} assignees.',
        palette: widget.palette,
      );
      return;
    }
    if (canEditDetails &&
        effectiveAssigneeIds.length == 1 &&
        _picAssigneeId == null) {
      _picAssigneeId = effectiveAssigneeIds.first;
      _assigneeIds.add(effectiveAssigneeIds.first);
    }
    if (canEditDetails &&
        effectiveAssigneeIds.length > 1 &&
        _picAssigneeId == null) {
      await showAsanaInfoDialog(
        context: context,
        title: 'PIC required',
        content: 'Choose a PIC before continuing.',
        palette: widget.palette,
      );
      return;
    }
    if (!await _validatePicSelfLock(state, s)) return;
    if (_needsChangeDueReason() && _reasonController.text.trim().isEmpty) {
      await showAsanaConfirmDialog(
        context: context,
        title: 'Reason required',
        content:
            'Please explain why this sub-task needs more time than expected before continuing.',
        confirmText: 'OK',
        palette: widget.palette,
      );
      return;
    }
    if (canEditDetails && !await _validateParentTaskTimeline()) return;
    final changesForEmail = canEditDetails
        ? _subtaskChangesForEmail(state, s)
        : <Map<String, String>>[];
    final commentText = stripInlineImageMarkers(_commentController.text);
    if (canEditDetails) {
      final err = await DatabaseService.updateSubtaskRow(
        subtaskId: s.id,
        subtaskName: newName,
        description: stripInlineImageMarkers(_descController.text),
        priorityDisplay: priorityToDisplayName(_localPriority),
        complexity: _localComplexity,
        status: s.status,
        commencementStatus: _localCommencementStatus,
        clearStartDate: _startDate == null,
        startDate: _startDate,
        clearDueDate: _dueDate == null,
        dueDate: _dueDate,
        assigneeSlots: effectiveAssigneeIds,
        picStaffLookupKey: _picAssigneeId ?? '',
        updateChangeDueReason: true,
        changeDueReason: _needsChangeDueReason()
            ? _reasonController.text.trim()
            : null,
        updateCommencementNote: true,
        commencementNote: _commencementNoteForSave(),
        updaterStaffLookupKey: state.userStaffAppId,
      );
      if (err != null && mounted) {
        await showAsanaInfoDialog(
          context: context,
          title: 'Could not update sub-task',
          content: err,
          palette: widget.palette,
        );
        return;
      }
    }
    if (!await _saveDirtyPostedComments(state)) return;
    String? commentId;
    if (commentText.isNotEmpty ||
        _hasPendingInlineImages('subtask_comment', 'draft')) {
      final ins = await DatabaseService.insertSubtaskCommentRow(
        subtaskId: s.id,
        description: commentText.isNotEmpty
            ? commentText
            : inlineImageOnlyCommentPlaceholder,
        creatorStaffLookupKey: state.userStaffAppId,
      );
      if (ins.error != null && mounted) {
        await showAsanaInfoDialog(
          context: context,
          title: 'Could not add comment',
          content: ins.error!,
          palette: widget.palette,
        );
        return;
      }
      commentId = ins.commentId;
      if (commentId == null || commentId.isEmpty) {
        await showAsanaInfoDialog(
          context: context,
          title: 'Could not add comment',
          content:
              'The comment was not saved because the database did not return a comment id.',
          palette: widget.palette,
        );
        return;
      }
      _commentController.clear();
      await _loadComments(s);
    }
    final inlineErr = await _commitPendingInlineImages(
      subtask: s,
      state: state,
      entityIdOverrides: commentId == null ? const {} : {'draft': commentId},
    );
    if (inlineErr != null && mounted) {
      await showAsanaInfoDialog(
        context: context,
        title: 'Could not save inline image',
        content: inlineErr,
        palette: widget.palette,
      );
      return;
    }
    if (_isCreator(state)) {
      final attErr = await _replaceSubtaskFileAndUrlAttachments(s.id);
      if (attErr != null && mounted) {
        await showAsanaInfoDialog(
          context: context,
          title: 'Could not save attachments',
          content: attErr,
          palette: widget.palette,
        );
        return;
      }
    }
    final ok = await _setWorkflowState(
      state: state,
      subtask: s,
      status: 'Completed',
      submission: 'Accepted',
      completionDateAt: s.submitDate ?? DateTime.now().toUtc(),
      errorTitle: 'Could not mark sub-task completed',
    );
    if (!ok) return;
    final assigneeChangeRecipientStaffKeys =
        _subtaskAssigneeChangeRecipientStaffKeys(s);
    _notifyEmailInBackground(
      'Sub-task accepted email',
      (token) => BackendApi().notifySubtaskAccepted(
        idToken: token,
        subtaskId: s.id,
        changes: [
          ...changesForEmail,
          {
            'field': 'status',
            'oldValue': s.status.trim().isNotEmpty
                ? s.status.trim()
                : 'Incomplete',
            'newValue': 'Completed',
          },
          {
            'field': 'submission',
            'oldValue': s.submission?.trim().isNotEmpty == true
                ? s.submission!.trim()
                : 'Pending',
            'newValue': 'Accepted',
          },
        ],
        commentAddedText: commentText,
        extraRecipientStaffKeys: assigneeChangeRecipientStaffKeys,
      ),
    );
  }

  Future<void> _submitSubtask(AppState state, SingularSubtask s) async {
    if (await _blockAdminReadOnlyWrite()) return;
    if (await _suggestComplexityBeforeSubtaskWorkflowIfEmpty(state)) return;
    final commentText = stripInlineImageMarkers(_commentController.text);
    if (_attachments.isEmpty &&
        commentText.isEmpty &&
        !_hasPendingInlineImages('subtask_comment', 'draft') &&
        _pendingInlineImageDeletes.isEmpty) {
      await showAsanaInfoDialog(
        context: context,
        title: 'Submission content required',
        content: 'Add an attachment and/or comment before submitting.',
        palette: widget.palette,
      );
      return;
    }
    setState(() => _saving = true);
    AsanaBlockingLoadingOverlay.show(context);
    try {
      final assigneeChangeRecipientStaffKeys =
          _subtaskAssigneeChangeRecipientStaffKeys(s);
      final composite = await _savePendingSubtaskEditsForWorkflowEmail(
        state,
        s,
      );
      if (composite == null) return;
      final isCreator = _isCreator(state);
      final err = await DatabaseService.updateSubtaskRow(
        subtaskId: s.id,
        submission: 'Submitted',
        updaterStaffLookupKey: isCreator ? state.userStaffAppId : null,
        stampSubmitDateNow: true,
        bumpSubtaskRowAuditFields: isCreator,
      );
      if (err != null && mounted) {
        await showAsanaInfoDialog(
          context: context,
          title: 'Could not submit sub-task',
          content: err,
          palette: widget.palette,
        );
        return;
      }
      _subtaskAi?.clearAllSuggestions();
      await _load();
      _notifyParentTaskOfSubtaskChange();
      _notifyEmailInBackground(
        'Sub-task submission email',
        (token) => BackendApi().notifySubtaskSubmission(
          idToken: token,
          subtaskId: s.id,
          changes: [
            ...composite.changes,
            {
              'field': 'submission',
              'oldValue': s.submission?.trim().isNotEmpty == true
                  ? s.submission!.trim()
                  : 'Pending',
              'newValue': 'Submitted',
            },
          ],
          commentAddedText: composite.comment,
          subtaskCommentId: composite.commentId,
          extraRecipientStaffKeys: assigneeChangeRecipientStaffKeys,
        ),
      );
    } finally {
      AsanaBlockingLoadingOverlay.hide();
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _returnSubtask(AppState state, SingularSubtask s) async {
    if (await _blockAdminReadOnlyWrite()) return;
    if (await _suggestComplexityBeforeSubtaskWorkflowIfEmpty(state)) return;
    setState(() => _saving = true);
    AsanaBlockingLoadingOverlay.show(context);
    try {
      final assigneeChangeRecipientStaffKeys =
          _subtaskAssigneeChangeRecipientStaffKeys(s);
      final composite = await _savePendingSubtaskEditsForWorkflowEmail(
        state,
        s,
      );
      if (composite == null) return;
      final isCreator = _isCreator(state);
      final err = await DatabaseService.updateSubtaskRow(
        subtaskId: s.id,
        submission: 'Returned',
        updaterStaffLookupKey: isCreator ? state.userStaffAppId : null,
        bumpSubtaskRowAuditFields: isCreator,
      );
      if (err != null && mounted) {
        await showAsanaInfoDialog(
          context: context,
          title: 'Could not return sub-task',
          content: err,
          palette: widget.palette,
        );
        return;
      }
      _subtaskAi?.clearAllSuggestions();
      await _load();
      _notifyParentTaskOfSubtaskChange();
      await _notifyEmail(
        'Sub-task returned email',
        (token) => BackendApi().notifySubtaskReturned(
          idToken: token,
          subtaskId: s.id,
          changes: [
            ...composite.changes,
            {
              'field': 'submission',
              'oldValue': s.submission?.trim().isNotEmpty == true
                  ? s.submission!.trim()
                  : 'Submitted',
              'newValue': 'Returned',
            },
          ],
          commentAddedText: composite.comment,
          extraRecipientStaffKeys: assigneeChangeRecipientStaffKeys,
        ),
      );
    } finally {
      AsanaBlockingLoadingOverlay.hide();
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _undoAcceptOrReturn(AppState state, SingularSubtask s) async {
    if (await _blockAdminReadOnlyWrite()) return;
    if (await _suggestComplexityBeforeSubtaskWorkflowIfEmpty(state)) return;
    final oldStatus = s.status.trim().isNotEmpty
        ? s.status.trim()
        : 'Completed';
    final oldSubmission = (s.submission ?? '').trim().isNotEmpty
        ? s.submission!.trim()
        : 'Pending';
    setState(() => _saving = true);
    AsanaBlockingLoadingOverlay.show(context);
    try {
      final assigneeChangeRecipientStaffKeys =
          _subtaskAssigneeChangeRecipientStaffKeys(s);
      final composite = await _savePendingSubtaskEditsForWorkflowEmail(
        state,
        s,
        allowStoredTimeline: true,
      );
      if (composite == null) return;
      final isCreator = _isCreator(state);
      final err = await DatabaseService.updateSubtaskRow(
        subtaskId: s.id,
        status: 'Incomplete',
        submission: 'Pending',
        updaterStaffLookupKey: isCreator ? state.userStaffAppId : null,
        clearCompletionDate: true,
        bumpSubtaskRowAuditFields: isCreator,
      );
      if (err != null && mounted) {
        await showAsanaInfoDialog(
          context: context,
          title: 'Could not undo sub-task status',
          content: err,
          palette: widget.palette,
        );
        return;
      }
      _subtaskAi?.clearAllSuggestions();
      await _load();
      _notifyParentTaskOfSubtaskChange();
      await _notifyEmail(
        'Sub-task undo email',
        (token) => BackendApi().notifySubtaskUndoSubmissionDecision(
          idToken: token,
          subtaskId: s.id,
          oldStatus: oldStatus,
          oldSubmission: oldSubmission,
          changes: composite.changes,
          commentAddedText: composite.comment,
          extraRecipientStaffKeys: assigneeChangeRecipientStaffKeys,
        ),
      );
    } finally {
      AsanaBlockingLoadingOverlay.hide();
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _undoDeleted(AppState state, SingularSubtask s) async {
    if (await _blockAdminReadOnlyWrite()) return;
    if (await _suggestComplexityBeforeSubtaskWorkflowIfEmpty(state)) return;
    final ok = await _setWorkflowState(
      state: state,
      subtask: s,
      status: 'Incomplete',
      errorTitle: 'Could not restore sub-task',
    );
    if (!ok) return;
    final assigneeChangeRecipientStaffKeys =
        _subtaskAssigneeChangeRecipientStaffKeys(s);
    await _notifyEmail(
      'Sub-task restored email',
      (token) => BackendApi().notifySubtaskRestored(
        idToken: token,
        subtaskId: s.id,
        changes: [
          {
            'field': 'status',
            'oldValue': s.status.trim().isNotEmpty
                ? s.status.trim()
                : 'Deleted',
            'newValue': 'Incomplete',
          },
        ],
        extraRecipientStaffKeys: assigneeChangeRecipientStaffKeys,
      ),
    );
  }

  Future<bool> _setWorkflowState({
    required AppState state,
    required SingularSubtask subtask,
    String? status,
    String? submission,
    DateTime? completionDateAt,
    bool clearCompletionDate = false,
    required String errorTitle,
  }) async {
    if (await _blockAdminReadOnlyWrite()) return false;
    setState(() => _saving = true);
    AsanaBlockingLoadingOverlay.show(context);
    try {
      final isCreator = _isCreator(state);
      final err = await DatabaseService.updateSubtaskRow(
        subtaskId: subtask.id,
        status: status,
        submission: submission,
        updaterStaffLookupKey: isCreator ? state.userStaffAppId : null,
        completionDateAt: completionDateAt,
        clearCompletionDate: clearCompletionDate,
        bumpSubtaskRowAuditFields: isCreator,
      );
      if (err != null && mounted) {
        await showAsanaInfoDialog(
          context: context,
          title: errorTitle,
          content: err,
          palette: widget.palette,
        );
        return false;
      }
      _subtaskAi?.clearAllSuggestions();
      _paintOpenSubtaskWorkflow(
        status: status,
        submission: submission,
        completionDateAt: completionDateAt,
        clearCompletionDate: clearCompletionDate,
      );
      AsanaBlockingLoadingOverlay.hide();
      if (mounted) setState(() => _saving = false);
      await _load(quiet: true);
      _paintOpenSubtaskWorkflow(
        status: status,
        submission: submission,
        completionDateAt: completionDateAt,
        clearCompletionDate: clearCompletionDate,
        onlyIfMissing: true,
      );
      _notifyParentTaskOfSubtaskChange();
      return true;
    } finally {
      AsanaBlockingLoadingOverlay.hide();
      if (mounted) setState(() => _saving = false);
    }
  }

  void _paintOpenSubtaskWorkflow({
    String? status,
    String? submission,
    DateTime? completionDateAt,
    bool clearCompletionDate = false,
    bool onlyIfMissing = false,
  }) {
    final current = _subtask;
    if (!mounted || current == null) return;
    final wantedStatus = status?.trim().toLowerCase() ?? '';
    final haveStatus = (_draftStatus ?? current.status).trim().toLowerCase();
    final wantedSubmission = submission?.trim().toLowerCase() ?? '';
    final haveSubmission = (current.submission ?? '').trim().toLowerCase();
    if (onlyIfMissing &&
        (wantedStatus.isEmpty || haveStatus == wantedStatus) &&
        (wantedSubmission.isEmpty || haveSubmission == wantedSubmission)) {
      return;
    }
    setState(() {
      if (status != null && status.trim().isNotEmpty) _draftStatus = status;
      if (clearCompletionDate) {
        _completionDate = null;
      } else if (completionDateAt != null) {
        _completionDate = completionDateAt;
      }
      _subtask = current.copyWith(
        status: status,
        submission: submission,
        completionDate: completionDateAt,
        clearCompletionDate: clearCompletionDate,
      );
    });
  }

  Widget _aiSuggestions(AsanaTaskAiFieldKey key) {
    final c = _subtaskAi;
    if (c == null) return const SizedBox.shrink();
    return AsanaTaskAiInlineSuggestions(
      controller: c,
      fieldKey: key,
      palette: widget.palette,
    );
  }

  Future<void> _addFileAttachment({List<PickedFileBytes>? dropped}) async {
    if (await _blockAdminReadOnlyWrite()) return;
    if (widget.createMode) {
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
            await showAsanaInfoDialog(
              context: context,
              title: 'Attachment upload failed',
              content: sizeError,
              palette: widget.palette,
            );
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
          await showAsanaInfoDialog(
            context: context,
            title: 'Attachment upload failed',
            content: picked!.error!,
            palette: widget.palette,
          );
          return;
        }
        staged = picked?.files ?? const <({Uint8List bytes, String label})>[];
      }
      if (!mounted || staged.isEmpty) return;
      setState(() {
        for (final file in staged) {
          _attachments.add(
            _SubtaskAttachmentDraft(
              pendingBytes: file.bytes,
              pendingFilename: file.label,
              desc: file.label,
              mimeType: _attachmentMimeTypeFromName(file.label),
            ),
          );
        }
      });
    } else {
      final s = _subtask;
      if (s == null) return;
      final state = context.read<AppState>();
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
            await showAsanaInfoDialog(
              context: context,
              title: 'Attachment upload failed',
              content: sizeError,
              palette: widget.palette,
            );
            return;
          }
          final upload = await _withBlockingLoading(
            () => AttachmentUploadService.uploadBytesForSubtask(
              s.id,
              bytes: file.bytes,
              originalFilename: label,
              aclStaffKeys: _subtaskAttachmentAclKeys(state),
            ),
          );
          if (upload == null || !mounted) return;
          if (upload.error != null) {
            await showAsanaInfoDialog(
              context: context,
              title: 'Attachment upload failed',
              content: upload.error!,
              palette: widget.palette,
            );
            return;
          }
          final url = upload.url?.trim();
          if (url == null || url.isEmpty) {
            await showAsanaInfoDialog(
              context: context,
              title: 'Attachment upload failed',
              content: 'File upload did not return a download link.',
              palette: widget.palette,
            );
            return;
          }
          uploaded.add((url: url, label: upload.label ?? label));
        }
        if (!mounted || uploaded.isEmpty) return;
        setState(() {
          for (final file in uploaded) {
            _attachments.add(
              _SubtaskAttachmentDraft(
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
        () => AttachmentUploadService.pickUploadFilesForSubtask(
          s.id,
          aclStaffKeys: _subtaskAttachmentAclKeys(state),
          allowMultiple: true,
        ),
      );
      if (!mounted) return;
      if (r?.error != null) {
        await showAsanaInfoDialog(
          context: context,
          title: 'Attachment upload failed',
          content: r!.error!,
          palette: widget.palette,
        );
        return;
      }
      final files = r?.files ?? const <({String url, String label})>[];
      if (files.isEmpty) return;
      setState(() {
        for (final file in files) {
          _attachments.add(
            _SubtaskAttachmentDraft(
              url: file.url,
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
    if (!_canOpenAnchoredPicker || _saving) return;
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
        _SubtaskAttachmentDraft(
          url: result.url,
          desc: result.description,
          isWebsiteLink: true,
        ),
      );
    });
  }

  Future<void> _addSubtaskDescriptionInlineImage(
    SingularSubtask subtask,
  ) async {
    await _stageInlineImage(
      entityType: 'subtask_description',
      entityId: subtask.id,
    );
  }

  Future<void> _addDraftSubtaskDescriptionInlineImage() async {
    await _stageInlineImage(
      entityType: 'subtask_description',
      entityId: 'draft_description',
    );
  }

  Future<void> _addExistingCommentInlineImage(
    SingularSubtask subtask,
    SubtaskCommentRowDisplay comment,
  ) async {
    await _stageInlineImage(
      entityType: 'subtask_comment',
      entityId: comment.id,
    );
  }

  Future<void> _addDraftCommentInlineImage() async {
    await _stageInlineImage(entityType: 'subtask_comment', entityId: 'draft');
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
      await showAsanaInfoDialog(
        context: context,
        title: 'Inline image upload failed',
        content: resolved.error!,
        palette: widget.palette,
      );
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
          _SubtaskInlineImageDraft(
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
      await showAsanaInfoDialog(
        context: context,
        title: 'Inline image',
        content: resolved.warning!,
        palette: widget.palette,
      );
    }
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

  bool _hasPendingInlineImages(String entityType, String entityId) {
    return _pendingInlineImageAdds.any(
      (draft) => draft.entityType == entityType && draft.entityId == entityId,
    );
  }

  Future<String?> _commitPendingInlineImages({
    required SingularSubtask subtask,
    required AppState state,
    Map<String, String> entityIdOverrides = const {},
  }) async {
    for (final draft in List<_SubtaskInlineImageDraft>.from(
      _pendingInlineImageAdds,
    )) {
      final resolvedEntityId =
          entityIdOverrides[draft.entityId] ?? draft.entityId;
      if (resolvedEntityId.trim().isEmpty || resolvedEntityId == 'draft') {
        continue;
      }
      final upload = await AttachmentUploadService.uploadBytesForSubtask(
        subtask.id,
        bytes: draft.bytes,
        originalFilename: draft.label,
        aclStaffKeys: _subtaskAttachmentAclKeys(state),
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
      if (row.entityType == 'subtask_comment') {
        final touchErr = await DatabaseService.touchSubtaskCommentRow(
          commentId: row.entityId,
          updaterStaffLookupKey: state.userStaffAppId,
        );
        if (touchErr != null) return touchErr;
      }
    }
    _clearInlineImageDrafts();
    return null;
  }

  List<String?> _subtaskAttachmentAclKeys(AppState state) {
    return [
      state.userStaffAppId,
      _parentTask?.createByAssigneeKey,
      _picAssigneeId,
      ..._assigneeIds,
      ...?_parentTask?.assigneeIds,
    ];
  }

  Future<String?> _uploadPendingCreateAttachments(
    String subtaskId,
    AppState state,
  ) async {
    for (final draft in _attachments) {
      if (!draft.isPendingFile) continue;
      final r = await AttachmentUploadService.uploadBytesForSubtask(
        subtaskId,
        bytes: draft.pendingBytes!,
        originalFilename: draft.pendingFilename ?? 'attachment',
        aclStaffKeys: _subtaskAttachmentAclKeys(state),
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

  Future<void> _editAttachmentLink(
    BuildContext anchorContext,
    _SubtaskAttachmentDraft draft,
  ) async {
    if (await _blockAdminReadOnlyWrite()) return;
    if (!_canOpenAnchoredPicker || _saving) return;
    final widthAlignContext =
        _detailPopupWidthAlignKey.currentContext ?? anchorContext;
    final result = await showAsanaAnchoredLinkEditor(
      anchorLink: _attachmentAddAnchorLink,
      anchorContext: anchorContext,
      widthAlignContext: widthAlignContext,
      initialUrl: draft.urlController.text,
      initialDescription: draft.descController.text,
      onClosed: _blockAnchoredPickerReopen,
    );
    if (!mounted || result == null) return;
    setState(() {
      draft.urlController.text = result.url;
      draft.descController.text = result.description;
    });
  }

  Future<void> _removeAttachment(_SubtaskAttachmentDraft draft) async {
    if (await _blockAdminReadOnlyWrite()) return;
    final persistedId = draft.id?.trim();
    if (persistedId != null &&
        persistedId.isNotEmpty &&
        !_effectiveCreateMode &&
        PostgrestConfig.isConfigured) {
      final isWebsiteLink = _draftShowsAsWebsiteLink(draft);
      if (!isWebsiteLink) {
        final storageErr =
            await AttachmentUploadService.deleteUploadedObjectByUrl(
              draft.urlController.text.trim(),
            );
        if (!mounted) return;
        if (storageErr != null) {
          await showAsanaInfoDialog(
            context: context,
            title: 'Could not remove uploaded file',
            content: storageErr,
            palette: widget.palette,
          );
          return;
        }
      }
      final err = isWebsiteLink
          ? await DatabaseService.deleteUrlAttachmentById(persistedId)
          : await DatabaseService.deleteFileAttachmentById(persistedId);
      if (!mounted) return;
      if (err != null) {
        await showAsanaInfoDialog(
          context: context,
          title: 'Could not remove attachment',
          content: err,
          palette: widget.palette,
        );
        return;
      }
    }
    setState(() {
      _attachments.remove(draft);
      draft.dispose();
    });
  }

  List<_SubtaskAttachmentDraft> get _fileAttachments => _attachments
      .where((a) => a.isPendingFile || !_draftShowsAsWebsiteLink(a))
      .toList();

  List<_SubtaskAttachmentDraft> get _urlAttachments => _attachments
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
    List<_SubtaskAttachmentDraft> attachments,
    bool allowRemove, {
    required bool createMode,
    BuildContext? editAnchorContext,
  }) {
    if (attachments.isEmpty) return const SizedBox.shrink();
    final imageAttachments = attachments
        .where(
          (draft) =>
              !_draftShowsAsWebsiteLink(draft) &&
              _attachmentDraftIsImage(draft),
        )
        .toList();
    final otherAttachments = attachments
        .where(
          (draft) =>
              _draftShowsAsWebsiteLink(draft) ||
              !_attachmentDraftIsImage(draft),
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
                    (a) => _attachmentTile(
                      context,
                      a,
                      createMode: createMode,
                      allowRemove: allowRemove,
                      editAnchorContext: editAnchorContext,
                    ),
                  )
                  .toList(),
            ),
          ),
        ...otherAttachments.map(
          (a) => _attachmentTile(
            context,
            a,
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
    required List<_SubtaskAttachmentDraft> attachments,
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
                allowRemove,
                createMode: createMode,
                editAnchorContext: editAnchorContext,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _attachmentTile(
    BuildContext context,
    _SubtaskAttachmentDraft draft, {
    required bool createMode,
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
        subtitle: createMode
            ? 'Uploads when you create the sub-task'
            : 'Uploads when you save',
        enabled: !_saving,
        onRemove: allowRemove ? () => _removeAttachment(draft) : null,
        imageBytes: draft.pendingBytes,
        mimeType: draft.mimeType,
        showImagePreview: _shouldAttemptAttachmentImagePreview(draft),
      );
    }
    final url = draft.urlController.text.trim();
    if (url.isEmpty) return const SizedBox.shrink();
    final desc = draft.descController.text.trim();
    final isLink = _draftShowsAsWebsiteLink(draft);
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
      onRemove: canRemove ? () => _removeAttachment(draft) : null,
      onEditLink: isLink && editAnchorContext != null
          ? () => _editAttachmentLink(editAnchorContext, draft)
          : null,
      onDownload: !isLink
          ? () => openAttachmentUrl(context, url, displayFileName: title)
          : null,
      imageBytes: draft.pendingBytes,
      mimeType: draft.mimeType,
      showImagePreview: !isLink && _attachmentDraftIsImage(draft),
    );
  }

  List<Widget> _buildFooterButtons({
    required AppState state,
    required SingularSubtask? subtask,
    required bool isCreator,
    required bool isPic,
    required bool isAssigneeOnly,
  }) {
    if (state.adminViewMode) return const [];
    if (_effectiveCreateMode) {
      if (!_canCreateUnderParent(state)) return const [];
      return [
        FilledButton(
          onPressed: _saving ? null : _save,
          style: AsanaTaskDetailActionStyles.createFilled(
            widget.palette,
            context: context,
          ),
          child: Text(_saving ? 'Creating' : 'Create'),
        ),
      ];
    }
    final s = subtask;
    if (s == null) return const [];
    final deleted = s.isDeleted;
    final effectivelyPaused = _subtaskEffectivelyPaused(state, s);
    final mobileButtons = AsanaTaskDetailActionStyles.isMobile(context);
    final buttons = <Widget>[];
    final showUpdate = !deleted && (isCreator || isPic || isAssigneeOnly);
    if (showUpdate) {
      buttons.add(
        FilledButton(
          onPressed: _saving ? null : _save,
          style: AsanaTaskDetailActionStyles.updateFilled(
            widget.palette,
            context: context,
          ),
          child: Text(_saving ? 'Saving' : 'Update'),
        ),
      );
    }
    if (!effectivelyPaused && !deleted && isCreator && _canMarkComplete(s)) {
      buttons.add(
        FilledButton(
          onPressed: _saving ? null : () => _markCompleted(state, s),
          style: AsanaTaskDetailActionStyles.successFilled(context: context),
          child: Text(mobileButtons ? 'Complete' : 'Mark as Completed'),
        ),
      );
    }
    if (!effectivelyPaused &&
        !deleted &&
        isCreator &&
        _canUndoAcceptOrReturn(s)) {
      buttons.add(
        OutlinedButton(
          onPressed: _saving ? null : () => _undoAcceptOrReturn(state, s),
          style: AsanaTaskDetailActionStyles.undoOutlined(
            widget.palette,
            context: context,
          ),
          child: const Text('Undo'),
        ),
      );
    }
    if (!effectivelyPaused && !deleted && isPic && _canPicSubmit(s)) {
      buttons.add(
        FilledButton(
          onPressed: _saving ? null : () => _submitSubtask(state, s),
          style: AsanaTaskDetailActionStyles.submitFilled(
            widget.palette,
            context: context,
          ),
          child: const Text('Submit'),
        ),
      );
    }
    if (!effectivelyPaused &&
        !deleted &&
        isCreator &&
        s.submission?.trim() == 'Submitted') {
      buttons.add(
        FilledButton(
          onPressed: _saving ? null : () => _markCompleted(state, s),
          style: AsanaTaskDetailActionStyles.successFilled(context: context),
          child: const Text('Accept'),
        ),
      );
      buttons.add(
        FilledButton(
          onPressed: _saving ? null : () => _returnSubtask(state, s),
          style: AsanaTaskDetailActionStyles.returnFilled(context: context),
          child: const Text('Return'),
        ),
      );
    }
    if ((isCreator || isPic) &&
        !deleted &&
        s.isPaused &&
        !_parentBlocksSubtaskResume(state)) {
      buttons.add(
        OutlinedButton(
          onPressed: _saving
              ? null
              : () => _setSubtaskPause(state, s, paused: false),
          style: AsanaTaskDetailActionStyles.resumeOutlined(context: context),
          child: const Text('Resume'),
        ),
      );
    }
    if (isCreator) {
      if (!deleted && !effectivelyPaused && !s.isPaused) {
        buttons.add(
          OutlinedButton(
            onPressed: _saving
                ? null
                : () => _setSubtaskPause(state, s, paused: true),
            style: AsanaTaskDetailActionStyles.pauseOutlined(context: context),
            child: const Text('Pause'),
          ),
        );
      }
      if (deleted) {
        buttons.add(
          OutlinedButton(
            onPressed: _saving ? null : () => _undoDeleted(state, s),
            style: AsanaTaskDetailActionStyles.undoOutlined(
              widget.palette,
              context: context,
            ),
            child: Text(mobileButtons ? 'Restore' : 'Restore to Incomplete'),
          ),
        );
      } else {
        buttons.add(
          FilledButton(
            onPressed: _saving ? null : _deleteSubtask,
            style: AsanaTaskDetailActionStyles.deleteFilled(context: context),
            child: const Text('Delete'),
          ),
        );
      }
    }
    return buttons;
  }

  @override
  Widget build(BuildContext context) {
    final chrome = AsanaSlideChrome(widget.palette);
    if (_loading && !_saving) {
      return AsanaDetailSlideScaffold(
        backgroundColor: chrome.body,
        body: const SizedBox.shrink(),
      );
    }
    final s = _subtask;
    if (!_effectiveCreateMode && s == null) {
      return ColoredBox(
        color: chrome.body,
        child: const Center(child: Text('Sub-task not found')),
      );
    }
    final state = context.watch<AppState>();
    final adminReadOnly = state.adminViewMode;
    final isCreator =
        !adminReadOnly && (_effectiveCreateMode || _isCreator(state));
    final isPic = !adminReadOnly && s != null && _isPic(state, s);
    final canEditDetails = !adminReadOnly && _canEditSubtaskDetails(state, s);
    final picSelfLocked = !adminReadOnly && _picSelfLockApplies(state, s);
    final isAssigneeOnly =
        !adminReadOnly &&
        s != null &&
        _isAssignee(state, s) &&
        !isCreator &&
        !isPic;
    _parentTask =
        state.taskById(widget.parentTaskId ?? s?.taskId ?? '') ?? _parentTask;
    final parent = _parentTask;
    final canEditAttachments =
        !adminReadOnly &&
        (_effectiveCreateMode ||
            (s != null &&
                !s.isDeleted &&
                (isCreator || isPic || isAssigneeOnly)));
    final footerButtons = _buildFooterButtons(
      state: state,
      subtask: s,
      isCreator: isCreator,
      isPic: isPic,
      isAssigneeOnly: isAssigneeOnly,
    );

    if (!adminReadOnly) _ensureSubtaskAi(state);

    return AsanaDetailSlideScaffold(
      backgroundColor: chrome.body,
      footer: adminReadOnly || (footerButtons.isEmpty && _subtaskAi == null)
          ? null
          : Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_subtaskAi != null)
                  AsanaTaskAiDock(
                    controller: _subtaskAi!,
                    palette: widget.palette,
                    footerBorder: chrome.footerBorder,
                  ),
                if (footerButtons.isNotEmpty)
                  AsanaDetailSlideFooter(
                    backgroundColor: chrome.footer,
                    borderColor: chrome.footerBorder,
                    child: Align(
                      alignment: Alignment.centerRight,
                      child: Wrap(
                        alignment: WrapAlignment.end,
                        spacing: 8,
                        runSpacing: 8,
                        children: footerButtons,
                      ),
                    ),
                  ),
              ],
            ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (canEditDetails) ...[
            AsanaHoverTextField(
              controller: _nameController,
              canEdit: true,
              readOnly: _saving,
              showOutline: false,
              maxLines: 6,
              minLines: 1,
              style: asanaDetailTitleStyle(context),
              hintText: 'Please fill in sub-task name',
            ),
            _aiSuggestions(AsanaTaskAiFieldKey.taskName),
          ] else
            Text(
              s?.subtaskName.trim().isEmpty ?? true
                  ? '(Unnamed sub-task)'
                  : s!.subtaskName.trim(),
              style: asanaDetailTitleStyle(context),
            ),
          const SizedBox(height: 12),
          AsanaDetailLabelValue(
            label: 'Description',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                AsanaFileDropRegion(
                  enabled: canEditDetails && !_saving,
                  imagesOnly: true,
                  onFiles: (files, rejected) => _stageInlineImage(
                    entityType: 'subtask_description',
                    entityId: _effectiveCreateMode
                        ? 'draft_description'
                        : (s?.id ?? ''),
                    files: files,
                    rejectedNonImages: rejected,
                  ),
                  child: AsanaHoverTextField(
                    controller: _descController,
                    canEdit: canEditDetails,
                    readOnly: _saving,
                    showOutline: false,
                    maxLines: 8,
                    minLines: 2,
                    style: asanaDetailMultilineValueStyle(context),
                    hintText: 'Please fill in sub-task description',
                  ),
                ),
                if (_effectiveCreateMode)
                  InlineImageToolbar(
                    enabled: !_saving,
                    onAdd: _addDraftSubtaskDescriptionInlineImage,
                  )
                else if (canEditDetails && s != null)
                  InlineImageToolbar(
                    enabled: !_saving,
                    onAdd: () => _addSubtaskDescriptionInlineImage(s),
                  ),
                InlineImagePreviewList(
                  images: _inlinePreviewItems(
                    entityType: 'subtask_description',
                    entityId: _effectiveCreateMode
                        ? 'draft_description'
                        : (s?.id ?? ''),
                    saved: _descriptionInlineImages,
                  ),
                  onRemove: _removeInlineImagePreview,
                ),
              ],
            ),
          ),
          if (canEditDetails) _aiSuggestions(AsanaTaskAiFieldKey.description),
          if (parent != null)
            AsanaDetailTwoColumnRow(
              label: 'Parent Task',
              child: AsanaDetailPlainValue(text: parent.name.trim()),
            ),
          AsanaDetailTwoColumnRow(
            label: 'Creator',
            child: !state.adminViewMode &&
                    state.directorOrAbove &&
                    (_effectiveCreateMode
                        ? canEditDetails
                        : _creatorInactive)
                ? AsanaAssigneeFieldValue(
                    anchorLink: _creatorAnchorLink,
                    assignees: _creatorRows(state),
                    canEdit: !_saving,
                    emptyPlaceholder: 'Select creator',
                    showAddButtonWhenNotEmpty: false,
                    onOpenPicker: _pickCreator,
                  )
                : AsanaDetailPlainValue(
                    text: _effectiveCreateMode
                        ? _creatorRows(state)
                              .map((row) => row.name)
                              .where((name) => name.trim().isNotEmpty)
                              .join(', ')
                        : (s?.createByStaffName?.trim() ?? ''),
                  ),
          ),
          AsanaDetailTwoColumnRow(
            label: 'Assignees',
            child: KeyedSubtree(
              key: _detailPopupWidthAlignKey,
              child: Builder(
                builder: (anchorContext) => CompositedTransformTarget(
                  link: _assigneeAnchorLink,
                  child: canEditDetails
                      ? AsanaAssigneeFieldValue(
                          assignees: _assigneeRowsForDisplay(state),
                          canEdit: true,
                          onOpenPicker: _saving
                              ? null
                              : (_) => _pickAssignees(anchorContext),
                          onRemove: _saving ? null : _removeAssignee,
                        )
                      : AsanaDetailPlainValue(
                          text: s == null
                              ? ''
                              : s.assigneeIds
                                    .where(
                                      (id) => (s.pic ?? '').trim() != id.trim(),
                                    )
                                    .map((id) => _nameFor(state, id))
                                    .where((n) => n.isNotEmpty)
                                    .join(', '),
                        ),
                ),
              ),
            ),
          ),
          if (canEditDetails) _aiSuggestions(AsanaTaskAiFieldKey.assignees),
          AsanaDetailTwoColumnRow(
            label: 'PIC',
            child: Builder(
              builder: (anchorContext) => CompositedTransformTarget(
                link: _picAnchorLink,
                child: canEditDetails && !picSelfLocked
                    ? AsanaAssigneeFieldValue(
                        assignees: _picAssigneeId != null
                            ? [
                                (
                                  id: _picAssigneeId!,
                                  name: _labelForAssigneeId(
                                    _picAssigneeId!,
                                    state,
                                  ),
                                ),
                              ]
                            : [],
                        canEdit: _pickerStaff.isNotEmpty,
                        emptyPlaceholder: 'Select PIC',
                        showAddButtonWhenNotEmpty: false,
                        onOpenPicker: _saving || _pickerStaff.isEmpty
                            ? null
                            : (_) => _pickPic(anchorContext, state),
                        onRemove: _saving ? null : _removePic,
                      )
                    : AsanaDetailPlainValue(
                        text:
                            s?.picDisplayName((k) => _nameFor(state, k)) ?? '',
                      ),
              ),
            ),
          ),
          if (canEditDetails) _aiSuggestions(AsanaTaskAiFieldKey.pic),
          AsanaDetailTwoColumnRow(
            label: 'Priority',
            labelTrailing: AsanaPriorityInfoButton(palette: widget.palette),
            child: Builder(
              builder: (anchorContext) => CompositedTransformTarget(
                link: _priorityAnchorLink,
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: canEditDetails
                      ? MouseRegion(
                          cursor: SystemMouseCursors.click,
                          child: GestureDetector(
                            onTap: _saving
                                ? null
                                : () => _pickPriority(anchorContext),
                            child: AsanaPriorityChip(priority: _localPriority),
                          ),
                        )
                      : AsanaPriorityChip(
                          priority: s?.priority ?? priorityStandard,
                        ),
                ),
              ),
            ),
          ),
          if (canEditDetails) _aiSuggestions(AsanaTaskAiFieldKey.priority),
          AsanaDetailTwoColumnRow(
            label: 'Status',
            labelTrailing: AsanaStatusInfoButton(
              palette: widget.palette,
              entityLabel: 'sub-task',
            ),
            child: AsanaDetailStatusPill(
              status: _subtaskDisplayStatus(state, s),
            ),
          ),
          AsanaDetailTwoColumnRow(
            label: 'Commence',
            labelTrailing: AsanaCommencementInfoButton(
              palette: widget.palette,
              entityLabel: 'sub-task',
            ),
            child: (_effectiveCreateMode || canEditDetails)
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
                    status: normalizeCommencementStatus(s?.commencementStatus),
                  ),
          ),
          if (_effectiveCreateMode || canEditDetails)
            _aiSuggestions(AsanaTaskAiFieldKey.commencementStatus),
          _commencementNoteSection(
            canEdit: _effectiveCreateMode || canEditDetails,
          ),
          AsanaDetailTwoColumnRow(
            label: 'Complexity',
            labelTrailing: AsanaComplexityInfoButton(palette: widget.palette),
            child: AsanaComplexityFieldValue(
              value: (_effectiveCreateMode || canEditDetails)
                  ? _localComplexity
                  : s?.complexity,
              canEdit: (_effectiveCreateMode || canEditDetails) && !_saving,
              anchorLink: _complexityAnchorLink,
              onTap: _pickComplexity,
            ),
          ),
          if (_effectiveCreateMode || canEditDetails)
            _aiSuggestions(AsanaTaskAiFieldKey.complexity),
          if (!_recurrenceActive) ...[
            AsanaDetailTwoColumnRow(
              label: 'Start date',
              child: Builder(
                builder: (anchorContext) => AsanaHoverTapValue(
                  value: _date(_startDate),
                  canEdit: canEditDetails,
                  onTap: _saving
                      ? null
                      : (_) => _pickStartDueRange(anchorContext),
                ),
              ),
            ),
            if (canEditDetails) _aiSuggestions(AsanaTaskAiFieldKey.startDate),
            AsanaDetailTwoColumnRow(
              label: 'Due date',
              child: Builder(
                builder: (anchorContext) => AsanaHoverTapValue(
                  value: _date(_dueDate),
                  canEdit: canEditDetails,
                  onTap: _saving
                      ? null
                      : (_) => _pickStartDueRange(anchorContext),
                ),
              ),
            ),
            if (canEditDetails) _aiSuggestions(AsanaTaskAiFieldKey.dueDate),
          ],
          if (_effectiveCreateMode && !_toBeCommenced)
            AsanaRecurrenceCreateSection(
              expanded: _recurrenceExpanded,
              draft: _recurrence,
              canEdit: canEditDetails && !_saving,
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
          if (_effectiveCreateMode && canEditDetails)
            _aiSuggestions(AsanaTaskAiFieldKey.recurrence),
          if (!_recurrenceActive &&
              canEditDetails &&
              (_needsChangeDueReason() ||
                  _reasonController.text.trim().isNotEmpty))
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                AsanaDetailTwoColumnRow(
                  label: 'Reason',
                  crossAxisAlignment: CrossAxisAlignment.start,
                  child: AsanaHoverTextField(
                    controller: _reasonController,
                    canEdit: true,
                    readOnly: _saving,
                    maxLines: 4,
                    minLines: 2,
                    style: asanaDetailMultilineValueStyle(context),
                  ),
                ),
                _aiSuggestions(AsanaTaskAiFieldKey.reason),
              ],
            )
          else if (!canEditDetails &&
              (s?.changeDueReason ?? '').trim().isNotEmpty)
            AsanaDetailTwoColumnRow(
              label: 'Reason',
              crossAxisAlignment: CrossAxisAlignment.start,
              child: AsanaDetailPlainValue(text: s!.changeDueReason!.trim()),
            ),
          AsanaDetailTwoColumnRow(
            label: 'Submission',
            child: AsanaDetailSubmissionPill(
              submission: _effectiveCreateMode ? 'Pending' : s?.submission,
            ),
          ),
          _attachmentTwoColumnRow(
            label: 'Files',
            attachments: _fileAttachments,
            createMode: _effectiveCreateMode,
            showAdd: true,
            addEnabled: canEditAttachments && !_saving,
            addTooltip: 'Add file',
            onAdd: (_) => _addFileAttachment(),
            onDropFiles: (files) => _addFileAttachment(dropped: files),
            allowRemove: canEditAttachments,
          ),
          Builder(
            builder: (attachmentCtx) => _attachmentTwoColumnRow(
              label: 'Links',
              attachments: _urlAttachments,
              createMode: _effectiveCreateMode,
              showAdd: true,
              addEnabled: canEditAttachments && !_saving,
              addTooltip: 'Add link',
              addAnchorLink: _attachmentAddAnchorLink,
              onAdd: _addUrlAttachment,
              allowRemove: canEditAttachments,
              editAnchorContext: attachmentCtx,
            ),
          ),
          _aiSuggestions(AsanaTaskAiFieldKey.websiteLink),
          if (!_effectiveCreateMode) ...[
            if ((s?.updateByStaffName ?? '').trim().isNotEmpty)
              AsanaDetailTwoColumnRow(
                label: 'Last updated by',
                child: AsanaDetailPlainValue(
                  text: s!.updateByStaffName!.trim(),
                ),
              ),
            if (s?.lastUpdated != null)
              AsanaDetailTwoColumnRow(
                label: 'Last updated',
                child: AsanaDetailPlainValue(
                  text: HkTime.formatInstantAsHk(
                    s!.lastUpdated,
                    'MMM d, yyyy HH:mm',
                  ),
                ),
              ),
            if (_subtaskIsCompleted(s))
              AsanaDetailTwoColumnRow(
                label: 'Completion date',
                child: isCreator
                    ? AsanaHoverTapValue(
                        value: _completionDate == null
                            ? '—'
                            : HkTime.formatInstantAsHk(
                                _completionDate,
                                'MMM d, yyyy HH:mm:ss',
                              ),
                        canEdit: !_saving,
                        emptyPlaceholder: '—',
                        maxLines: 2,
                        softWrap: true,
                        overflow: TextOverflow.visible,
                        shrinkToContent: false,
                        onTap: _saving || s == null
                            ? null
                            : (ctx) => _pickCompletionDate(ctx, s),
                      )
                    : AsanaDetailPlainValue(
                        text: _completionDate == null
                            ? '—'
                            : HkTime.formatInstantAsHk(
                                _completionDate,
                                'MMM d, yyyy HH:mm:ss',
                              ),
                      ),
              ),
          ],
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 16),
            child: Divider(height: 1),
          ),
          AsanaDetailSectionHeader(title: 'Comments', showAddButton: false),
          if (!_effectiveCreateMode && _comments.isNotEmpty) ...[
            for (final c in _comments) _buildCommentDisplayTile(state, c, s),
            const SizedBox(height: 8),
          ],
          AsanaDetailLabelValue(
            label: 'New comment',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                AsanaFileDropRegion(
                  enabled: !_saving,
                  imagesOnly: true,
                  onFiles: (files, rejected) => _stageInlineImage(
                    entityType: 'subtask_comment',
                    entityId: 'draft',
                    files: files,
                    rejectedNonImages: rejected,
                  ),
                  child: AsanaHoverTextField(
                    controller: _commentController,
                    canEdit: true,
                    readOnly: _saving,
                    maxLines: 8,
                    minLines: 2,
                    hintText: 'Ask a question or post an update...',
                  ),
                ),
                InlineImageToolbar(
                  enabled: !_saving,
                  onAdd: _addDraftCommentInlineImage,
                ),
                InlineImagePreviewList(
                  images: _inlinePreviewItems(
                    entityType: 'subtask_comment',
                    entityId: 'draft',
                    saved: const [],
                  ),
                  onRemove: _removeInlineImagePreview,
                ),
              ],
            ),
          ),
          _aiSuggestions(AsanaTaskAiFieldKey.comment),
        ],
      ),
    );
  }
}
