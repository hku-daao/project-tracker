import 'dart:math' show min;

import 'package:flutter/foundation.dart';
import 'postgrest_client.dart';
import 'package:uuid/uuid.dart';

import '../config/postgrest_config.dart';
import '../models/assignee.dart';
import '../models/forum.dart';
import '../models/singular_comment.dart';
import '../models/singular_subtask.dart';
import '../models/staff_for_assignment.dart';
import '../models/calendar_holiday.dart';
import '../models/project_milestone.dart';
import '../models/project_record.dart';
import '../models/proposal.dart';
import '../models/subproject_record.dart';
import '../models/task.dart';
import '../models/team.dart';
import '../priority.dart';
import '../utils/hierarchy_cascade.dart';
import '../utils/hk_time.dart';
import 'task_fetch_visibility.dart';

class FileAttachmentRow {
  const FileAttachmentRow({
    required this.id,
    required this.entityType,
    required this.entityId,
    required this.url,
    this.storagePath,
    this.filename,
    this.description,
    this.mimeType,
    this.fileSizeBytes,
    this.createdBy,
    this.createdAt,
    this.sortOrder = 0,
    this.status = 'Active',
  });

  final String id;
  final String entityType;
  final String entityId;
  final String url;
  final String? storagePath;
  final String? filename;
  final String? description;
  final String? mimeType;
  final int? fileSizeBytes;
  final String? createdBy;
  final DateTime? createdAt;
  final int sortOrder;
  final String status;
}

class UrlAttachmentRow {
  const UrlAttachmentRow({
    required this.id,
    required this.entityType,
    required this.entityId,
    required this.url,
    required this.label,
    this.createdBy,
    this.createdAt,
    this.sortOrder = 0,
    this.status = 'Active',
  });

  final String id;
  final String entityType;
  final String entityId;
  final String url;
  final String label;
  final String? createdBy;
  final DateTime? createdAt;
  final int sortOrder;
  final String status;
}

class InlineAttachmentRow {
  const InlineAttachmentRow({
    required this.id,
    required this.entityType,
    required this.entityId,
    required this.url,
    this.description,
    this.mimeType,
    this.createdBy,
    this.createdAt,
    this.sortOrder = 0,
    this.status = 'Active',
  });

  final String id;
  final String entityType;
  final String entityId;
  final String url;
  final String? description;
  final String? mimeType;
  final String? createdBy;
  final DateTime? createdAt;
  final int sortOrder;
  final String status;
}

class TasksLoadResult {
  final List<Task> tasks;

  /// Parent `task.id`s included because the user (or a subordinate) is an
  /// assignee or PIC on a child `subtask`, even if they are not on the parent.
  final Set<String> taskIdsVisibleViaSubtask;

  const TasksLoadResult({
    required this.tasks,
    this.taskIdsVisibleViaSubtask = const {},
  });

  static const empty = TasksLoadResult(tasks: []);
}

/// Role and offices a staff member would see after signing in.
class StaffAdminGrantView {
  const StaffAdminGrantView({required this.role, required this.officeIds});

  final String role;
  final List<String> officeIds;
}

class DatabaseService {
  /// `project` / `subproject` columns `assignee_01` … `assignee_60`.
  static const int projectAssigneeSlotCount = 60;

  /// `project` / `subproject` columns `pic_01` … `pic_60`.
  /// Kept equal to [projectAssigneeSlotCount]; slot loops use that count.
  static const int projectPicSlotCount = projectAssigneeSlotCount;

  /// `task` / `subtask` columns `assignee_01` … `assignee_25`.
  /// PIC remains the single `pic` column.
  static const int taskAssigneeSlotCount = 25;

  static bool get _enabled => PostgrestConfig.isConfigured;

  /// Coalesces concurrent [fetchSubtasksForTask] calls for the same parent task id so landing
  /// prefetch, many [TaskListCard]s, and [SingularTaskDetailView] do not stampede PostgREST.
  static final Map<String, Future<List<SingularSubtask>>>
  _fetchSubtasksInflight = {};

  /// Short-lived list cache filled by landing batch prefetch and single-task loads; avoids duplicate
  /// HTTP when many [TaskListCard]s mount after prefetch. Cleared when the singular task set changes.
  static final Map<String, List<SingularSubtask>> _subtaskListMemoryCache = {};

  static Future<String?> insertAiAssistantAuditLog({
    required String entityType,
    String? entityId,
    String? staffId,
    String? staffDisplayName,
    required String actionType,
    required String userPrompt,
    required Map<String, dynamic> aiResponse,
    required Map<String, dynamic> fieldSuggestions,
  }) async {
    if (!_enabled) return null;
    try {
      final row = await PostgrestClient.instance
          .from('ai_assistant_audit_logs')
          .insert({
            'staff_id': staffId,
            'staff_display_name': staffDisplayName,
            'entity_type': entityType,
            'entity_id': entityId,
            'action_type': actionType,
            'user_prompt': userPrompt,
            'ai_response': aiResponse,
            'field_suggestions': fieldSuggestions,
          })
          .select('id')
          .maybeSingle();
      return row?['id']?.toString();
    } catch (e) {
      debugPrint('AI audit insert failed: $e');
      return null;
    }
  }

  static Future<void> updateAiAssistantAuditSuggestions({
    required String auditLogId,
    required Map<String, dynamic> fieldSuggestions,
  }) async {
    if (!_enabled || auditLogId.trim().isEmpty) return;
    try {
      await PostgrestClient.instance
          .from('ai_assistant_audit_logs')
          .update({'field_suggestions': fieldSuggestions})
          .eq('id', auditLogId.trim());
    } catch (e) {
      debugPrint('AI audit update failed: $e');
    }
  }

  static Future<void> updateAiAssistantAuditEntityId({
    required String auditLogId,
    required String entityId,
  }) async {
    if (!_enabled || auditLogId.trim().isEmpty || entityId.trim().isEmpty) {
      return;
    }
    try {
      await PostgrestClient.instance
          .from('ai_assistant_audit_logs')
          .update({'entity_id': entityId.trim()})
          .eq('id', auditLogId.trim());
    } catch (e) {
      debugPrint('AI audit entity update failed: $e');
    }
  }

  /// Clears [_subtaskListMemoryCache] (e.g. when [AppState] singular task ids change).
  static void clearSubtaskListMemoryCache() => _subtaskListMemoryCache.clear();

  /// Optional listeners when [invalidateSubtasksCacheForTask] runs so list cards can reload without a full screen refresh.
  static final List<void Function(String taskId)>
  _subtaskCacheInvalidateListeners = [];

  static void addSubtaskCacheInvalidateListener(
    void Function(String taskId) listener,
  ) {
    if (!_subtaskCacheInvalidateListeners.contains(listener)) {
      _subtaskCacheInvalidateListeners.add(listener);
    }
  }

  static void removeSubtaskCacheInvalidateListener(
    void Function(String taskId) listener,
  ) {
    _subtaskCacheInvalidateListeners.remove(listener);
  }

  /// Whether [fetchSubtasksForTask] would read from [_subtaskListMemoryCache] without a network round-trip.
  static bool hasSubtaskListCached(String taskId) {
    final tid = taskId.trim();
    if (tid.isEmpty) return false;
    return _subtaskListMemoryCache.containsKey(tid);
  }

  /// Drops the cached sub-task list for [taskId] so the next [fetchSubtasksForTask] loads from the server.
  static void invalidateSubtasksCacheForTask(String taskId) {
    final tid = taskId.trim();
    if (tid.isEmpty) return;
    _subtaskListMemoryCache.remove(tid);
    for (final f in List<void Function(String)>.from(
      _subtaskCacheInvalidateListeners,
    )) {
      f(tid);
    }
  }

  static Future<void> _invalidateSubtasksCacheForSubtaskId(
    String subtaskId,
  ) async {
    final sid = subtaskId.trim();
    if (!_enabled || sid.isEmpty) return;
    try {
      final row = await PostgrestClient.instance
          .from('subtask')
          .select('task_id')
          .eq('id', sid)
          .maybeSingle();
      final taskId = row?['task_id']?.toString().trim();
      if (taskId != null && taskId.isNotEmpty) {
        invalidateSubtasksCacheForTask(taskId);
      }
    } catch (_) {}
  }

  static void _storeSubtaskListMemoryCache(
    String tid,
    List<SingularSubtask> list,
  ) {
    _subtaskListMemoryCache[tid] = List<SingularSubtask>.from(list);
  }

  static void _sortSingularSubtasksNewestFirst(List<SingularSubtask> out) {
    sortSingularSubtasksNewestFirstInPlace(out);
  }

  /// Same ordering as landing cards / task detail sub-task lists.
  static void sortSingularSubtasksNewestFirstInPlace(
    List<SingularSubtask> out,
  ) {
    out.sort((a, b) {
      final ca = a.createDate;
      final cb = b.createDate;
      if (ca == null && cb == null) {
        return b.subtaskName.toLowerCase().compareTo(
          a.subtaskName.toLowerCase(),
        );
      }
      if (ca == null) return 1;
      if (cb == null) return -1;
      final c = cb.compareTo(ca);
      if (c != 0) return c;
      return b.subtaskName.toLowerCase().compareTo(a.subtaskName.toLowerCase());
    });
  }

  static DateTime? _parseDate(dynamic v) {
    if (v == null) return null;
    if (v is DateTime) return v;
    if (v is String) return DateTime.tryParse(v);
    return null;
  }

  static DateTime _parseDateTime(dynamic v) {
    if (v is DateTime) return v;
    if (v is String) return DateTime.tryParse(v) ?? DateTime.now();
    return DateTime.now();
  }

  static DateTime? _parseDateTimeNullable(dynamic v) {
    if (v == null) return null;
    if (v is DateTime) return v;
    if (v is String) {
      final p = DateTime.tryParse(v);
      return p;
    }
    return null;
  }

  /// Status strings on singular [`task`] (e.g. Incomplete, Completed).
  static TaskStatus _taskStatusFromSingularTaskDb(String? s) {
    final t = s?.trim().toLowerCase() ?? '';
    if (t == 'done' || t == 'completed' || t == 'complete') {
      return TaskStatus.done;
    }
    if (t == 'in_progress' || t == 'in progress') return TaskStatus.inProgress;
    if (t == 'delete' || t == 'deleted') return TaskStatus.todo;
    return TaskStatus.todo;
  }

  static String? _updateByDisplayName(
    Map<String, dynamic> row,
    Map<String, String> staffUuidToName,
  ) {
    final raw = row['update_by']?.toString().trim();
    if (raw == null || raw.isEmpty) return null;
    return staffUuidToName[raw] ?? raw;
  }

  /// Same key space as [Task.assigneeIds] (`staff.app_id` when known).
  static String? _createByAssigneeKey(
    Map<String, dynamic> row,
    Map<String, String> staffUuidToAppId,
  ) {
    final raw = row['create_by']?.toString().trim();
    if (raw == null || raw.isEmpty) return null;
    return staffUuidToAppId[raw] ?? raw;
  }

  /// Singular `task.pic` → assignee key (`staff.app_id` when known).
  static String? _picAssigneeKey(
    Map<String, dynamic> row,
    Map<String, String> staffUuidToAppId,
  ) {
    final raw = row['pic']?.toString().trim();
    if (raw == null || raw.isEmpty) return null;
    return staffUuidToAppId[raw] ?? raw;
  }

  /// `task.create_by` is usually `staff.id` (uuid); may be `staff.app_id` text.
  static String? _createByDisplayName(
    Map<String, dynamic> row,
    Map<String, String> staffUuidToName,
    Map<String, String> staffUuidToAppId,
  ) {
    final raw = row['create_by']?.toString().trim();
    if (raw == null || raw.isEmpty) return null;
    final byUuid = staffUuidToName[raw];
    if (byUuid != null) return byUuid;
    for (final e in staffUuidToAppId.entries) {
      if (e.value == raw) return staffUuidToName[e.key];
    }
    return raw;
  }

  static final Map<String, String> _staffNameCache = {};

  static String? _staffNameFromMaps(
    String key,
    Map<String, String> staffUuidToName,
    Map<String, String> staffUuidToAppId,
  ) {
    final k = key.trim();
    if (k.isEmpty) return null;
    final byUuid = staffUuidToName[k];
    if (byUuid != null && byUuid.isNotEmpty && byUuid != k) return byUuid;
    for (final e in staffUuidToAppId.entries) {
      if (e.value == k) {
        final n = staffUuidToName[e.key];
        if (n != null && n.isNotEmpty && n != k) return n;
      }
    }
    return null;
  }

  /// Batch resolve `staff.id` / `staff.app_id` keys to `staff.name` (cached).
  static Future<Map<String, String>> _resolveStaffDisplayNames(
    Iterable<String> keys, {
    Map<String, String>? staffUuidToName,
    Map<String, String>? staffUuidToAppId,
  }) async {
    final wanted = keys.map((k) => k.trim()).where((k) => k.isNotEmpty).toSet();
    if (wanted.isEmpty) return {};

    final out = <String, String>{};
    for (final k in wanted) {
      final cached = _staffNameCache[k];
      if (cached != null && cached.isNotEmpty && cached != k) {
        out[k] = cached;
      }
    }

    Map<String, String> uuidToName = staffUuidToName ?? const {};
    Map<String, String> uuidToAppId = staffUuidToAppId ?? const {};
    if (uuidToName.isEmpty && uuidToAppId.isEmpty) {
      final maps = await _loadMaps();
      if (maps != null) {
        uuidToName = maps.staffUuidToName;
        uuidToAppId = maps.staffUuidToAppId;
      }
    }

    for (final k in wanted) {
      if (out.containsKey(k)) continue;
      final n = _staffNameFromMaps(k, uuidToName, uuidToAppId);
      if (n != null) {
        out[k] = n;
        _staffNameCache[k] = n;
      }
    }

    if (!_enabled) return out;

    final remaining = wanted.difference(out.keys.toSet());
    if (remaining.isEmpty) return out;

    try {
      final db = PostgrestClient.instance;
      final uuids = remaining.where(_looksLikeUuid).toList();
      final appIds = remaining.where((k) => !_looksLikeUuid(k)).toList();

      if (uuids.isNotEmpty) {
        final res = await db
            .from('staff')
            .select('id, name')
            .inFilter('id', uuids);
        for (final raw in (res as List)) {
          final row = Map<String, dynamic>.from(raw as Map);
          final id = row['id']?.toString().trim();
          final name = row['name']?.toString().trim();
          if (id == null || id.isEmpty || name == null || name.isEmpty) {
            continue;
          }
          out[id] = name;
          _staffNameCache[id] = name;
        }
      }

      if (appIds.isNotEmpty) {
        final res = await db
            .from('staff')
            .select('app_id, name')
            .inFilter('app_id', appIds);
        for (final raw in (res as List)) {
          final row = Map<String, dynamic>.from(raw as Map);
          final appId = row['app_id']?.toString().trim();
          final name = row['name']?.toString().trim();
          if (appId == null || appId.isEmpty || name == null || name.isEmpty) {
            continue;
          }
          out[appId] = name;
          _staffNameCache[appId] = name;
        }
      }
    } catch (_) {}

    return out;
  }

  static String _commentAuthorDisplayName(
    String? createBy,
    Map<String, String> staffUuidToName,
    Map<String, String> staffUuidToAppId,
    Map<String, String> resolvedNames,
  ) {
    final cb = createBy?.trim();
    if (cb == null || cb.isEmpty) return '—';

    final fromMaps = _staffNameFromMaps(cb, staffUuidToName, staffUuidToAppId);
    if (fromMaps != null) return fromMaps;

    final resolved = resolvedNames[cb]?.trim();
    if (resolved != null && resolved.isNotEmpty && resolved != cb) {
      return resolved;
    }

    return cb;
  }

  /// Resolves [staff.id] or [staff.app_id] to display name (cached).
  static Future<String> staffDisplayNameForKey(String key) async {
    final k = key.trim();
    if (k.isEmpty) return '';
    final cached = _staffNameCache[k];
    if (cached != null) return cached;
    if (!_enabled) return k;

    final resolved = await _resolveStaffDisplayNames([k]);
    final name = resolved[k]?.trim();
    if (name != null && name.isNotEmpty && name != k) {
      return name;
    }

    return k;
  }

  /// Batch resolve assignee keys to names for list subtitles.
  static Future<Map<String, String>> staffDisplayNamesForKeys(
    List<String> keys,
  ) async {
    return _resolveStaffDisplayNames(keys);
  }

  /// Resolves [assigneeKey] (`staff.app_id` or `staff.id`) to the business team key
  /// (`team.team_id`, same as [StaffForAssignment.teamId]) for the PIC row.
  static Future<String?> fetchStaffTeamBusinessIdForAssigneeKey(
    String? assigneeKey,
  ) async {
    if (!_enabled) return null;
    final k = assigneeKey?.trim() ?? '';
    if (k.isEmpty) return null;
    try {
      final db = PostgrestClient.instance;
      Map<String, dynamic>? row = await db
          .from('staff')
          .select('team_id')
          .eq('app_id', k)
          .maybeSingle();
      row ??= await db
          .from('staff')
          .select('team_id')
          .eq('id', k)
          .maybeSingle();
      var tid = row?['team_id']?.toString().trim();
      if (tid == null || tid.isEmpty) return null;
      if (_looksLikeUuid(tid)) {
        final trow = await db
            .from('team')
            .select('team_id')
            .eq('id', tid)
            .maybeSingle();
        final biz = trow?['team_id']?.toString().trim();
        if (biz != null && biz.isNotEmpty) return biz;
      }
      return tid;
    } catch (e, st) {
      debugPrint('fetchStaffTeamBusinessIdForAssigneeKey: $e\n$st');
      return null;
    }
  }

  static Future<Map<String, dynamic>?> fetchSingularTaskById(
    String taskId,
  ) async {
    if (!_enabled) return null;
    try {
      final r = await PostgrestClient.instance
          .from('task')
          .select()
          .eq('id', taskId)
          .maybeSingle();
      if (r == null) return null;
      return Map<String, dynamic>.from(r);
    } catch (_) {
      return null;
    }
  }

  /// Singular [`task`] row as [Task] with assignee keys resolved (fresh from DB).
  static Future<Task?> fetchSingularTaskModelById(String taskId) async {
    if (!_enabled) return null;
    try {
      final row = await fetchSingularTaskById(taskId);
      if (row == null) return null;
      var teamUuidToAppId = <String, String>{};
      var staffUuidToAppId = <String, String>{};
      var staffUuidToName = <String, String>{};
      final maps = await _loadMaps();
      if (maps != null) {
        teamUuidToAppId = maps.teamUuidToAppId;
        staffUuidToAppId = maps.staffUuidToAppId;
        staffUuidToName = maps.staffUuidToName;
      }
      final pid = row['project_id']?.toString().trim();
      Map<String, ({String name, String description})>? summaries;
      if (pid != null && pid.isNotEmpty) {
        summaries = await fetchProjectSummariesByIds({pid});
      }
      final sid = row['subproject_id']?.toString().trim();
      Map<String, String>? subNames;
      if (sid != null && sid.isNotEmpty) {
        subNames = await fetchSubprojectNamesByIds({sid});
      }
      return _taskFromSingularTaskRow(
        row,
        staffUuidToAppId,
        teamUuidToAppId,
        staffUuidToName,
        projectSummaries: summaries,
        subprojectNames: subNames,
      );
    } catch (_) {
      return null;
    }
  }

  /// Updates one row in singular [`task`]. Pass only fields to change.
  static Future<String?> updateSingularTaskRow({
    required String taskId,
    String? taskName,
    String? description,
    String? priority,
    String? complexity,
    List<String?>? assigneeSlots,
    DateTime? startDate,
    DateTime? dueDate,
    bool clearStartDate = false,
    bool clearDueDate = false,
    String? status,
    String? commencementStatus,
    String? submission,
    String? updateByStaffLookupKey,

    /// Sets `task.pic` (staff id); omit to leave column unchanged.
    String? picStaffLookupKey,

    /// When true, sets `change_due_reason` (null clears).
    bool updateChangeDueReason = false,
    String? changeDueReason,
    bool updateCommencementNote = false,
    String? commencementNote,
    bool updatePauseStatus = false,
    String? pauseStatus,

    /// Sets `task.submit_date` to current HK instant (PIC **Submit**).
    bool stampSubmitDateNow = false,

    /// Sets `task.completion_date` (use [task.submitDate] at **Accept**).
    DateTime? completionDateAt,

    /// Clears `task.completion_date` (e.g. **Return**).
    bool clearCompletionDate = false,

    /// Sets or clears `task.project_id`.
    String? projectId,
    bool clearProjectId = false,

    /// Sets or clears `task.subproject_id`. Cleared automatically with the project.
    String? subprojectId,
    bool clearSubprojectId = false,

    /// Sets or clears manual archive marker for completed tasks.
    bool archiveNow = false,
    bool clearArchive = false,
  }) async {
    if (!_enabled) return 'Database not configured';
    try {
      final map = <String, dynamic>{};
      if (taskName != null) map['task_name'] = taskName;
      if (description != null) map['description'] = description;
      if (priority != null) map['priority'] = priority;
      if (complexity != null) map['complexity'] = complexity.trim();
      if (assigneeSlots != null) {
        for (var i = 0; i < taskAssigneeSlotCount; i++) {
          final key = 'assignee_${(i + 1).toString().padLeft(2, '0')}';
          final v = i < assigneeSlots.length ? assigneeSlots[i]?.trim() : null;
          map[key] = (v == null || v.isEmpty) ? null : v;
        }
      }
      if (clearStartDate) {
        map['start_date'] = null;
      } else if (startDate != null) {
        map['start_date'] = HkTime.dateOnlyHkMidnightForDb(startDate);
      }
      if (clearDueDate) {
        map['due_date'] = null;
      } else if (dueDate != null) {
        map['due_date'] = HkTime.dateOnlyHkMidnightForDb(dueDate);
      }
      if (status != null) map['status'] = status;
      if (commencementStatus != null) {
        map['commencement_status'] = _normalizedCommencementStatus(
          commencementStatus,
        );
      }
      if (submission != null) map['submission'] = submission;
      final lookup = updateByStaffLookupKey?.trim();
      if (lookup != null && lookup.isNotEmpty) {
        final staffId = await _staffRowIdForAssigneeKey(lookup);
        if (staffId == null || staffId.isEmpty) {
          return 'Could not resolve staff id for update_by';
        }
        map['update_by'] = staffId;
        map['update_date'] = HkTime.timestampForDb();
      }
      final picLookup = picStaffLookupKey?.trim();
      if (picLookup != null && picLookup.isNotEmpty) {
        final picStaffId = await _staffRowIdForAssigneeKey(picLookup);
        if (picStaffId != null && picStaffId.isNotEmpty) {
          map['pic'] = picStaffId;
        }
      }
      if (updateChangeDueReason) {
        final t = changeDueReason?.trim();
        map['change_due_reason'] = (t == null || t.isEmpty) ? null : t;
      }
      if (updateCommencementNote) {
        final t = commencementNote?.trim();
        map['commencement_note'] = (t == null || t.isEmpty) ? null : t;
      }
      if (updatePauseStatus) {
        final t = pauseStatus?.trim();
        map['pause_status'] = t == 'Paused' ? 'Paused' : 'Not Paused';
      }
      if (clearCompletionDate) {
        map['completion_date'] = null;
      } else if (completionDateAt != null) {
        map['completion_date'] = HkTime.timestampForDbFromStoredUtc(
          completionDateAt.toUtc(),
        );
      }
      if (stampSubmitDateNow) {
        map['submit_date'] = HkTime.timestampForDb();
      }
      if (clearProjectId) {
        map['project_id'] = null;
        map['subproject_id'] = null;
      } else {
        final p = projectId?.trim();
        if (p != null && p.isNotEmpty) {
          map['project_id'] = p;
        }
        if (clearSubprojectId) {
          map['subproject_id'] = null;
        } else {
          final sp = subprojectId?.trim();
          if (sp != null && sp.isNotEmpty) {
            map['subproject_id'] = sp;
          }
        }
      }
      if (clearArchive) {
        map['archived_at'] = null;
        map['archived_by'] = null;
      } else if (archiveNow) {
        map['archived_at'] = HkTime.timestampForDb();
        final lookup = updateByStaffLookupKey?.trim();
        if (lookup != null && lookup.isNotEmpty) {
          final staffId = await _staffRowIdForAssigneeKey(lookup);
          if (staffId == null || staffId.isEmpty) {
            return 'Could not resolve staff id for archived_by';
          }
          map['archived_by'] = staffId;
        }
      }
      if (map.isEmpty) return null;
      await PostgrestClient.instance.from('task').update(map).eq('id', taskId);
      if (map.containsKey('update_date')) {
        final projectTouchError = await _touchTaskProjectFromTaskRow(taskId);
        if (projectTouchError != null) return projectTouchError;
      }
      if (_isCompletedStatusValue(status)) {
        final cascadeErr = await markSubtasksCompletedForParentTask(
          taskId: taskId,
          updateByStaffLookupKey: updateByStaffLookupKey,
          completionDateAt: completionDateAt,
        );
        if (cascadeErr != null) return cascadeErr;
      }
      if (_isDeletedStatusValue(status)) {
        final cascadeErr = await markSubtasksDeletedForParentTask(
          taskId: taskId,
          updateByStaffLookupKey: updateByStaffLookupKey,
        );
        if (cascadeErr != null) return cascadeErr;
      }
      if (updatePauseStatus) {
        final cascadeErr = await setSubtasksPauseForParentTask(
          taskId: taskId,
          paused: pauseStatus?.trim() == 'Paused',
          updateByStaffLookupKey: updateByStaffLookupKey,
        );
        if (cascadeErr != null) return cascadeErr;
      }
      return null;
    } catch (e) {
      return e.toString();
    }
  }

  static Future<String?> _touchTaskProjectFromTaskRow(String taskId) async {
    final id = taskId.trim();
    if (!_enabled || id.isEmpty) return null;
    try {
      final row = await PostgrestClient.instance
          .from('task')
          .select('project_id,update_by,update_date,last_updated')
          .eq('id', id)
          .maybeSingle();
      if (row == null) return null;
      final m = Map<String, dynamic>.from(row as Map);
      final projectId = m['project_id']?.toString().trim();
      final updateAt = m['last_updated'] ?? m['update_date'];
      if (projectId == null || projectId.isEmpty || updateAt == null) {
        return null;
      }
      final projectMap = <String, dynamic>{'update_date': updateAt};
      final updateBy = m['update_by']?.toString().trim();
      if (updateBy != null && updateBy.isNotEmpty) {
        projectMap['update_by'] = updateBy;
      }
      await PostgrestClient.instance
          .from('project')
          .update(projectMap)
          .eq('id', projectId);
      return null;
    } catch (e) {
      return 'Task saved, but project audit sync failed: $e';
    }
  }

  static Future<String?> _touchProjectFromSubtaskRow(String subtaskId) async {
    final id = subtaskId.trim();
    if (!_enabled || id.isEmpty) return null;
    try {
      final row = await PostgrestClient.instance
          .from('subtask')
          .select('task_id,update_by,update_date,last_updated')
          .eq('id', id)
          .maybeSingle();
      if (row == null) return null;
      final m = Map<String, dynamic>.from(row as Map);
      final taskId = m['task_id']?.toString().trim();
      final updateAt = m['last_updated'] ?? m['update_date'];
      if (taskId == null || taskId.isEmpty || updateAt == null) {
        return null;
      }

      final taskRow = await PostgrestClient.instance
          .from('task')
          .select('project_id')
          .eq('id', taskId)
          .maybeSingle();
      if (taskRow == null) return null;
      final taskMap = Map<String, dynamic>.from(taskRow as Map);
      final projectId = taskMap['project_id']?.toString().trim();
      if (projectId == null || projectId.isEmpty) return null;

      final projectMap = <String, dynamic>{'update_date': updateAt};
      final updateBy = m['update_by']?.toString().trim();
      if (updateBy != null && updateBy.isNotEmpty) {
        projectMap['update_by'] = updateBy;
      }
      await PostgrestClient.instance
          .from('project')
          .update(projectMap)
          .eq('id', projectId);
      return null;
    } catch (e) {
      return 'Sub-task saved, but project audit sync failed: $e';
    }
  }

  /// When the parent [task] is marked Deleted, set every non-deleted [subtask] under it to Deleted.
  static Future<String?> markSubtasksDeletedForParentTask({
    required String taskId,
    String? updateByStaffLookupKey,
  }) async {
    if (!_enabled) return 'Database not configured';
    final tid = taskId.trim();
    if (tid.isEmpty) return 'task id required';
    try {
      final rows = await _fetchSubtaskRawRowsForTask(tid);
      final map = <String, dynamic>{
        'status': 'Deleted',
        'update_date': HkTime.timestampForDb(),
      };
      final lookup = updateByStaffLookupKey?.trim();
      if (lookup != null && lookup.isNotEmpty) {
        final staffId = await _staffRowIdForAssigneeKey(lookup);
        if (staffId != null && staffId.isNotEmpty) {
          map['update_by'] = staffId;
        }
      }
      for (final row in rows) {
        if (!_subtaskRowStatusNotDeleted(row)) continue;
        final sid = row['id']?.toString().trim();
        if (sid == null || sid.isEmpty) continue;
        await PostgrestClient.instance
            .from('subtask')
            .update(map)
            .eq('id', sid);
      }
      invalidateSubtasksCacheForTask(tid);
      return null;
    } catch (e) {
      return e.toString();
    }
  }

  /// Pause or resume every non-deleted [subtask] under [taskId].
  static Future<String?> setSubtasksPauseForParentTask({
    required String taskId,
    required bool paused,
    String? updateByStaffLookupKey,
  }) async {
    if (!_enabled) return 'Database not configured';
    final tid = taskId.trim();
    if (tid.isEmpty) return 'task id required';
    try {
      final rows = await _fetchSubtaskRawRowsForTask(tid);
      final map = await _pauseStatusPatch(
        paused: paused,
        updateByStaffLookupKey: updateByStaffLookupKey,
      );
      for (final row in rows) {
        if (!_subtaskRowStatusNotDeleted(row)) continue;
        final sid = row['id']?.toString().trim();
        if (sid == null || sid.isEmpty) continue;
        await PostgrestClient.instance
            .from('subtask')
            .update(map)
            .eq('id', sid);
      }
      invalidateSubtasksCacheForTask(tid);
      return null;
    } catch (e) {
      return e.toString();
    }
  }

  /// Restore every deleted [subtask] under [taskId] to Incomplete.
  static Future<String?> markSubtasksRestoredForParentTask({
    required String taskId,
    String? updateByStaffLookupKey,
  }) async {
    if (!_enabled) return 'Database not configured';
    final tid = taskId.trim();
    if (tid.isEmpty) return 'task id required';
    try {
      final rows = await _fetchSubtaskRawRowsForTask(tid);
      final map = await _restoredWorkStatusPatch(
        updateByStaffLookupKey: updateByStaffLookupKey,
      );
      for (final row in rows) {
        if (!_subtaskRowIsDeleted(row)) continue;
        final sid = row['id']?.toString().trim();
        if (sid == null || sid.isEmpty) continue;
        await PostgrestClient.instance
            .from('subtask')
            .update(map)
            .eq('id', sid);
      }
      invalidateSubtasksCacheForTask(tid);
      return null;
    } catch (e) {
      return e.toString();
    }
  }

  static bool _isDeletedStatusValue(String? value) {
    final s = value?.trim().toLowerCase() ?? '';
    return s == 'deleted' || s == 'delete';
  }

  static Future<Map<String, dynamic>> _pauseStatusPatch({
    required bool paused,
    String? updateByStaffLookupKey,
  }) async {
    final map = <String, dynamic>{
      'pause_status': paused ? 'Paused' : 'Not Paused',
      'update_date': HkTime.timestampForDb(),
    };
    final lookup = updateByStaffLookupKey?.trim();
    if (lookup != null && lookup.isNotEmpty) {
      final staffId = await _staffRowIdForAssigneeKey(lookup);
      if (staffId != null && staffId.isNotEmpty) {
        map['update_by'] = staffId;
      }
    }
    return map;
  }

  static Future<Map<String, dynamic>> _restoredWorkStatusPatch({
    String? updateByStaffLookupKey,
  }) async {
    final map = <String, dynamic>{
      'status': 'Incomplete',
      'update_date': HkTime.timestampForDb(),
    };
    final lookup = updateByStaffLookupKey?.trim();
    if (lookup != null && lookup.isNotEmpty) {
      final staffId = await _staffRowIdForAssigneeKey(lookup);
      if (staffId != null && staffId.isNotEmpty) {
        map['update_by'] = staffId;
      }
    }
    return map;
  }

  static bool _isCompletedStatusValue(String? value) {
    final s = value?.trim().toLowerCase() ?? '';
    return s == 'completed' || s == 'complete';
  }

  static Map<String, dynamic> _completedStatusPatch({
    required DateTime completionDateAt,
    String? updateByStaffId,
  }) {
    final map = <String, dynamic>{
      'status': 'Completed',
      'submission': 'Accepted',
      'completion_date': HkTime.timestampForDbFromStoredUtc(
        completionDateAt.toUtc(),
      ),
      'pause_status': 'Not Paused',
      'update_date': HkTime.timestampForDb(),
    };
    final staffId = updateByStaffId?.trim();
    if (staffId != null && staffId.isNotEmpty) {
      map['update_by'] = staffId;
    }
    return map;
  }

  /// When a parent [task] is marked Completed, set every non-deleted
  /// incomplete sub-task under it to Completed.
  static Future<String?> markSubtasksCompletedForParentTask({
    required String taskId,
    String? updateByStaffLookupKey,
    DateTime? completionDateAt,
  }) async {
    if (!_enabled) return 'Database not configured';
    final tid = taskId.trim();
    if (tid.isEmpty) return 'task id required';
    try {
      final rows = await _fetchSubtaskRawRowsForTask(tid);
      final ids = <String>[];
      for (final row in rows) {
        if (!_subtaskRowStatusNotDeleted(row)) continue;
        if (_isCompletedStatusValue(_dbStatusRawFromRow(row['status']))) {
          continue;
        }
        final sid = row['id']?.toString().trim();
        if (sid != null && sid.isNotEmpty) ids.add(sid);
      }
      if (ids.isEmpty) {
        invalidateSubtasksCacheForTask(tid);
        return null;
      }
      final lookup = updateByStaffLookupKey?.trim();
      String? staffId;
      if (lookup != null && lookup.isNotEmpty) {
        staffId = await _staffRowIdForAssigneeKey(lookup);
      }
      final map = _completedStatusPatch(
        completionDateAt: completionDateAt ?? DateTime.now().toUtc(),
        updateByStaffId: staffId,
      );
      Future<void> apply(Map<String, dynamic> patch) async {
        const chunkSize = 80;
        for (var i = 0; i < ids.length; i += chunkSize) {
          final end = i + chunkSize > ids.length ? ids.length : i + chunkSize;
          await PostgrestClient.instance
              .from('subtask')
              .update(patch)
              .inFilter('id', ids.sublist(i, end));
        }
      }

      try {
        await apply(map);
      } catch (_) {
        final fallback = Map<String, dynamic>.from(map)
          ..remove('pause_status');
        await apply(fallback);
      }
      invalidateSubtasksCacheForTask(tid);
      return null;
    } catch (e) {
      return e.toString();
    }
  }

  /// When a parent [project] is marked Completed, set every non-deleted
  /// incomplete task under it to Completed, then cascade each task to its
  /// sub-tasks.
  static Future<String?> markTasksAndSubtasksCompletedForProject({
    required String projectId,
    String? updateByStaffLookupKey,
    DateTime? completionDateAt,
  }) async {
    if (!_enabled) return 'Database not configured';
    final pid = projectId.trim();
    if (pid.isEmpty) return 'project id required';
    try {
      final res = await PostgrestClient.instance
          .from('task')
          .select()
          .eq('project_id', pid);
      final lookup = updateByStaffLookupKey?.trim();
      String? staffId;
      if (lookup != null && lookup.isNotEmpty) {
        staffId = await _staffRowIdForAssigneeKey(lookup);
      }
      final completedAt = completionDateAt ?? DateTime.now().toUtc();
      final map = _completedStatusPatch(
        completionDateAt: completedAt,
        updateByStaffId: staffId,
      );
      for (final raw in (res as List)) {
        final row = Map<String, dynamic>.from(raw as Map);
        final status = _dbStatusRawFromRow(row['status']).toLowerCase();
        if (status == 'deleted' || status == 'delete') continue;
        final taskId = row['id']?.toString().trim();
        if (taskId == null || taskId.isEmpty) continue;
        if (!_isCompletedStatusValue(status)) {
          await PostgrestClient.instance
              .from('task')
              .update(map)
              .eq('id', taskId);
        }
        await markSubtasksCompletedForParentTask(
          taskId: taskId,
          updateByStaffLookupKey: updateByStaffLookupKey,
          completionDateAt: completedAt,
        );
      }
      clearSubtaskListMemoryCache();
      return null;
    } catch (e) {
      return e.toString();
    }
  }

  static Future<List<FileAttachmentRow>> fetchFileAttachments({
    required String entityType,
    required String entityId,
  }) async {
    if (!_enabled) return [];
    final type = entityType.trim();
    final id = entityId.trim();
    if (type.isEmpty || id.isEmpty) return [];
    final res = await PostgrestClient.instance
        .from('file_attachment')
        .select(
          'id,entity_type,entity_id,url,storage_path,filename,description,mime_type,file_size_bytes,created_by,created_at,sort_order,status',
        )
        .eq('entity_type', type)
        .eq('entity_id', id)
        .eq('status', 'Active')
        .order('sort_order', ascending: true)
        .order('created_at', ascending: true);
    final out = <FileAttachmentRow>[];
    for (final raw in (res as List)) {
      final m = Map<String, dynamic>.from(raw as Map);
      final rowId = m['id']?.toString().trim() ?? '';
      final url = m['url']?.toString().trim() ?? '';
      if (rowId.isEmpty || url.isEmpty) continue;
      out.add(
        FileAttachmentRow(
          id: rowId,
          entityType: m['entity_type']?.toString().trim() ?? type,
          entityId: m['entity_id']?.toString().trim() ?? id,
          url: url,
          storagePath: m['storage_path']?.toString(),
          filename: m['filename']?.toString(),
          description: m['description']?.toString(),
          mimeType: m['mime_type']?.toString(),
          fileSizeBytes: _flexIntFromRow(m['file_size_bytes']),
          createdBy: m['created_by']?.toString(),
          createdAt: _parseDateTimeNullable(m['created_at']),
          sortOrder: _flexIntFromRow(m['sort_order']),
          status: m['status']?.toString().trim().isNotEmpty == true
              ? m['status'].toString().trim()
              : 'Active',
        ),
      );
    }
    return out;
  }

  static Future<List<UrlAttachmentRow>> fetchUrlAttachments({
    required String entityType,
    required String entityId,
  }) async {
    if (!_enabled) return [];
    final type = entityType.trim();
    final id = entityId.trim();
    if (type.isEmpty || id.isEmpty) return [];
    final res = await PostgrestClient.instance
        .from('url_attachment')
        .select(
          'id,entity_type,entity_id,url,label,created_by,created_at,sort_order,status',
        )
        .eq('entity_type', type)
        .eq('entity_id', id)
        .eq('status', 'Active')
        .order('sort_order', ascending: true)
        .order('created_at', ascending: true);
    final out = <UrlAttachmentRow>[];
    for (final raw in (res as List)) {
      final m = Map<String, dynamic>.from(raw as Map);
      final rowId = m['id']?.toString().trim() ?? '';
      final url = m['url']?.toString().trim() ?? '';
      final label = m['label']?.toString().trim() ?? '';
      if (rowId.isEmpty || url.isEmpty) continue;
      out.add(
        UrlAttachmentRow(
          id: rowId,
          entityType: m['entity_type']?.toString().trim() ?? type,
          entityId: m['entity_id']?.toString().trim() ?? id,
          url: url,
          label: label.isEmpty ? url : label,
          createdBy: m['created_by']?.toString(),
          createdAt: _parseDateTimeNullable(m['created_at']),
          sortOrder: _flexIntFromRow(m['sort_order']),
          status: m['status']?.toString().trim().isNotEmpty == true
              ? m['status'].toString().trim()
              : 'Active',
        ),
      );
    }
    return out;
  }

  static Future<String?> replaceFileAttachments({
    required String entityType,
    required String entityId,
    required List<
      ({String? id, String? url, String? filename, String? description})
    >
    rows,
  }) async {
    if (!_enabled) return 'Database not configured';
    final type = entityType.trim();
    final id = entityId.trim();
    if (type.isEmpty || id.isEmpty) return 'Missing attachment owner';
    try {
      final db = PostgrestClient.instance;
      final existing = await db
          .from('file_attachment')
          .select('id')
          .eq('entity_type', type)
          .eq('entity_id', id)
          .eq('status', 'Active');
      final existingIds = (existing as List)
          .map((row) => (row as Map)['id']?.toString().trim() ?? '')
          .where((rowId) => rowId.isNotEmpty)
          .toSet();
      final keptIds = <String>{};
      for (var i = 0; i < rows.length; i++) {
        final r = rows[i];
        final url = r.url?.trim() ?? '';
        if (url.isEmpty) continue;
        final rowId = r.id?.trim() ?? '';
        final filename = r.filename?.trim();
        final description = r.description?.trim();
        final payload = {
          'entity_type': type,
          'entity_id': id,
          'url': url,
          if (filename != null && filename.isNotEmpty) 'filename': filename,
          if (description != null && description.isNotEmpty)
            'description': description,
          'sort_order': i,
          'status': 'Active',
        };
        if (rowId.isNotEmpty) {
          keptIds.add(rowId);
          await db.from('file_attachment').update(payload).eq('id', rowId);
        } else {
          await db.from('file_attachment').insert(payload);
        }
      }
      final deleteIds = existingIds.difference(keptIds).toList();
      if (deleteIds.isNotEmpty) {
        await db
            .from('file_attachment')
            .update({'status': 'Deleted'})
            .inFilter('id', deleteIds);
      }
      return null;
    } catch (e) {
      return e.toString();
    }
  }

  static Future<String?> deleteFileAttachmentById(String attachmentId) async {
    if (!_enabled) return 'Database not configured';
    final id = attachmentId.trim();
    if (id.isEmpty) return 'Missing attachment id';
    try {
      await PostgrestClient.instance
          .from('file_attachment')
          .update({'status': 'Deleted'})
          .eq('id', id);
      return null;
    } catch (e) {
      return e.toString();
    }
  }

  static Future<String?> replaceUrlAttachments({
    required String entityType,
    required String entityId,
    required List<({String? id, String? url, String? label})> rows,
  }) async {
    if (!_enabled) return 'Database not configured';
    final type = entityType.trim();
    final id = entityId.trim();
    if (type.isEmpty || id.isEmpty) return 'Missing attachment owner';
    try {
      final db = PostgrestClient.instance;
      final existing = await db
          .from('url_attachment')
          .select('id')
          .eq('entity_type', type)
          .eq('entity_id', id)
          .eq('status', 'Active');
      final existingIds = (existing as List)
          .map((row) => (row as Map)['id']?.toString().trim() ?? '')
          .where((rowId) => rowId.isNotEmpty)
          .toSet();
      final keptIds = <String>{};
      for (var i = 0; i < rows.length; i++) {
        final r = rows[i];
        final url = r.url?.trim() ?? '';
        if (url.isEmpty) continue;
        final rowId = r.id?.trim() ?? '';
        final label = r.label?.trim();
        final payload = {
          'entity_type': type,
          'entity_id': id,
          'url': url,
          'label': label == null || label.isEmpty ? url : label,
          'sort_order': i,
          'status': 'Active',
        };
        if (rowId.isNotEmpty) {
          keptIds.add(rowId);
          await db.from('url_attachment').update(payload).eq('id', rowId);
        } else {
          await db.from('url_attachment').insert(payload);
        }
      }
      final deleteIds = existingIds.difference(keptIds).toList();
      if (deleteIds.isNotEmpty) {
        await db
            .from('url_attachment')
            .update({'status': 'Deleted'})
            .inFilter('id', deleteIds);
      }
      return null;
    } catch (e) {
      return e.toString();
    }
  }

  static Future<String?> deleteUrlAttachmentById(String attachmentId) async {
    if (!_enabled) return 'Database not configured';
    final id = attachmentId.trim();
    if (id.isEmpty) return 'Missing attachment id';
    try {
      await PostgrestClient.instance
          .from('url_attachment')
          .update({'status': 'Deleted'})
          .eq('id', id);
      return null;
    } catch (e) {
      return e.toString();
    }
  }

  static Future<List<InlineAttachmentRow>> fetchInlineAttachments({
    required String entityType,
    required String entityId,
  }) async {
    if (!_enabled) return [];
    final type = entityType.trim();
    final id = entityId.trim();
    if (type.isEmpty || id.isEmpty) return [];
    try {
      final res = await PostgrestClient.instance
          .from('inline_attachment')
          .select(
            'id,entity_type,entity_id,url,description,mime_type,created_by,created_at,sort_order,status',
          )
          .eq('entity_type', type)
          .eq('entity_id', id)
          .eq('status', 'Active')
          .order('sort_order', ascending: true)
          .order('created_at', ascending: true);
      final out = <InlineAttachmentRow>[];
      for (final raw in (res as List)) {
        final m = Map<String, dynamic>.from(raw as Map);
        final rowId = m['id']?.toString().trim() ?? '';
        final url = m['url']?.toString().trim() ?? '';
        if (rowId.isEmpty || url.isEmpty) continue;
        out.add(
          InlineAttachmentRow(
            id: rowId,
            entityType: m['entity_type']?.toString().trim() ?? type,
            entityId: m['entity_id']?.toString().trim() ?? id,
            url: url,
            description: m['description']?.toString(),
            mimeType: m['mime_type']?.toString(),
            createdBy: m['created_by']?.toString(),
            createdAt: _parseDateTimeNullable(m['created_at']),
            sortOrder: _flexIntFromRow(m['sort_order']),
            status: m['status']?.toString().trim().isNotEmpty == true
                ? m['status'].toString().trim()
                : 'Active',
          ),
        );
      }
      return out;
    } catch (e) {
      debugPrint('fetchInlineAttachments: $e');
      return [];
    }
  }

  static Future<String?> markInlineAttachmentDeleted(
    String inlineAttachmentId,
  ) async {
    if (!_enabled) return 'Database not configured';
    final id = inlineAttachmentId.trim();
    if (id.isEmpty) return 'inline attachment id is required';
    try {
      await PostgrestClient.instance
          .from('inline_attachment')
          .update({'status': 'Deleted'})
          .eq('id', id);
      return null;
    } catch (e) {
      return e.toString();
    }
  }

  static Future<({String? error, String? inlineAttachmentId})>
  insertInlineAttachment({
    required String entityType,
    required String entityId,
    required String url,
    String? description,
    String? mimeType,
    String? creatorStaffLookupKey,
    int sortOrder = 0,
  }) async {
    if (!_enabled) {
      return (error: 'Database not configured', inlineAttachmentId: null);
    }
    final type = entityType.trim();
    final id = entityId.trim();
    final link = url.trim();
    if (type.isEmpty) {
      return (error: 'entity_type is required', inlineAttachmentId: null);
    }
    if (id.isEmpty) {
      return (error: 'entity_id is required', inlineAttachmentId: null);
    }
    if (link.isEmpty) {
      return (error: 'url is required', inlineAttachmentId: null);
    }
    try {
      final map = <String, dynamic>{
        'entity_type': type,
        'entity_id': id,
        'url': link,
        'sort_order': sortOrder,
      };
      final desc = description?.trim();
      if (desc != null && desc.isNotEmpty) map['description'] = desc;
      final mt = mimeType?.trim();
      if (mt != null && mt.isNotEmpty) map['mime_type'] = mt;
      final lookup = creatorStaffLookupKey?.trim();
      if (lookup != null && lookup.isNotEmpty) {
        final staffId = await _staffRowIdForAssigneeKey(lookup);
        if (staffId != null && staffId.isNotEmpty) {
          map['created_by'] = staffId;
        }
      }
      final res = await PostgrestClient.instance
          .from('inline_attachment')
          .insert(map)
          .select('id')
          .maybeSingle();
      return (error: null, inlineAttachmentId: res?['id']?.toString());
    } catch (e) {
      return (error: e.toString(), inlineAttachmentId: null);
    }
  }

  static int _priorityFromFlexible(dynamic p) {
    if (p is num) return p.toInt().clamp(1, 2);
    final s = p?.toString().trim().toLowerCase() ?? '';
    if (s.contains('urgent') || s == '2') return 2;
    return 1;
  }

  /// Avoid `as num?` on PostgREST values (often [String] or [int]) — casts throw and
  /// empty the whole [fetchTasks] result.
  static int _flexIntFromRow(dynamic v, {int fallback = 0}) {
    if (v == null) return fallback;
    if (v is num) return v.toInt();
    if (v is String) return int.tryParse(v.trim()) ?? fallback;
    return int.tryParse(v.toString().trim()) ?? fallback;
  }

  /// Maps a row from singular [`task`] (task_name, assignee_01…) into [Task].
  /// Includes rows with status `Deleted` for the Deleted tab.
  static Task? _taskFromSingularTaskRow(
    Map<String, dynamic> row,
    Map<String, String> staffUuidToAppId,
    Map<String, String> teamUuidToAppId,
    Map<String, String> staffUuidToName, {
    Map<String, ({String name, String description})>? projectSummaries,
    Map<String, String>? subprojectNames,
  }) {
    final id = row['id']?.toString() ?? row['task_id']?.toString();
    if (id == null || id.isEmpty) return null;
    final statusRaw = _dbStatusRawFromRow(row['status']);

    final assigneeIds = <String>[];
    for (var i = 1; i <= taskAssigneeSlotCount; i++) {
      final key = 'assignee_${i.toString().padLeft(2, '0')}';
      final v = row[key];
      if (v == null) continue;
      final sid = v.toString().trim();
      if (sid.isEmpty) continue;
      assigneeIds.add(staffUuidToAppId[sid] ?? sid);
    }

    final teamUuid = row['team_id']?.toString();
    String? teamAppId;
    if (teamUuid != null && teamUuid.isNotEmpty) {
      teamAppId = teamUuidToAppId[teamUuid];
    }

    final pidRaw = row['project_id']?.toString().trim();
    final String? projectId = (pidRaw != null && pidRaw.isNotEmpty)
        ? pidRaw
        : null;
    String? projectName;
    String? projectDescription;
    if (projectId != null && projectSummaries != null) {
      final m = projectSummaries[projectId];
      if (m != null) {
        projectName = m.name;
        projectDescription = m.description;
      }
    }

    final sidRaw = row['subproject_id']?.toString().trim();
    final String? subprojectId = (sidRaw != null && sidRaw.isNotEmpty)
        ? sidRaw
        : null;
    String? subprojectName;
    if (subprojectId != null && subprojectNames != null) {
      final n = subprojectNames[subprojectId]?.trim();
      if (n != null && n.isNotEmpty) subprojectName = n;
    }

    return Task(
      id: id,
      teamId: teamAppId,
      name: row['task_name'] as String? ?? row['name'] as String? ?? '',
      description: row['description'] as String? ?? '',
      assigneeIds: assigneeIds,
      priority: _priorityFromFlexible(row['priority']),
      complexity: row['complexity'] as String?,
      startDate: _parseDate(row['start_date']),
      endDate: _parseDate(row['due_date']) ?? _parseDate(row['end_date']),
      createdAt: _parseDateTime(row['created_at'] ?? row['create_date']),
      status: _taskStatusFromSingularTaskDb(
        statusRaw.isEmpty ? null : statusRaw,
      ),
      progressPercent: _flexIntFromRow(row['progress_percent']),
      isSingularTableRow: true,
      dbStatus: statusRaw.isEmpty ? null : statusRaw,
      commencementStatus: _normalizedCommencementStatus(
        row['commencement_status'],
      ),
      updateByStaffName: _updateByDisplayName(row, staffUuidToName),
      createByStaffName: _createByDisplayName(
        row,
        staffUuidToName,
        staffUuidToAppId,
      ),
      createByAssigneeKey: _createByAssigneeKey(row, staffUuidToAppId),
      pic: _picAssigneeKey(row, staffUuidToAppId),
      updateDate: _parseDateTimeNullable(row['update_date']),
      lastUpdated: _parseDateTimeNullable(row['last_updated']),
      submission: _submissionFromRow(row['submission']),
      submitDate: _parseDateTimeNullable(row['submit_date']),
      completionDate: _parseDateTimeNullable(row['completion_date']),
      archivedAt: _parseDateTimeNullable(row['archived_at']),
      archivedByStaffId: _nullableTrimmedString(row['archived_by']),
      changeDueReason: _nullableTrimmedString(row['change_due_reason']),
      commencementNote: _nullableTrimmedString(row['commencement_note']),
      pauseStatus: _nullableTrimmedString(row['pause_status']) ?? 'Not Paused',
      overdueDay: _flexIntFromRow(row['overdue_day']),
      overdue: _overdueYnFromRow(row['overdue']),
      projectId: projectId,
      projectName: projectName,
      projectDescription: projectDescription,
      subprojectId: subprojectId,
      subprojectName: subprojectName,
    );
  }

  /// Loads `project.name` / `project.description` for singular-task rows.
  static Future<Map<String, ({String name, String description})>>
  fetchProjectSummariesByIds(Set<String> ids) async {
    final out = <String, ({String name, String description})>{};
    if (!_enabled || ids.isEmpty) return out;
    final clean = ids.map((e) => e.trim()).where((e) => e.isNotEmpty).toSet();
    if (clean.isEmpty) return out;
    try {
      final res = await PostgrestClient.instance
          .from('project')
          .select('id,name,description')
          .inFilter('id', clean.toList());
      for (final raw in (res as List)) {
        final row = Map<String, dynamic>.from(raw as Map);
        final id = row['id']?.toString();
        if (id == null || id.isEmpty) continue;
        final name = row['name']?.toString() ?? '';
        final desc = row['description']?.toString() ?? '';
        out[id] = (name: name, description: desc);
      }
    } catch (_) {}
    return out;
  }

  static ProjectRecord? _projectRecordFromMaps(
    Map<String, dynamic> row,
    Map<String, String> staffUuidToAppId,
    Map<String, String> staffUuidToName,
  ) {
    final id = row['id']?.toString();
    if (id == null || id.isEmpty) return null;
    final assignees = <String>[];
    final assigneeNames = <String>[];
    for (var i = 1; i <= projectAssigneeSlotCount; i++) {
      final key = 'assignee_${i.toString().padLeft(2, '0')}';
      final v = row[key]?.toString().trim();
      if (v != null && v.isNotEmpty) {
        assignees.add(v);
        final name = staffUuidToName[v]?.trim();
        if (name != null && name.isNotEmpty) {
          assigneeNames.add(name);
        } else {
          final appId = staffUuidToAppId[v]?.trim();
          assigneeNames.add(appId != null && appId.isNotEmpty ? appId : v);
        }
      }
    }
    final picUuids = <String>[];
    final picNames = <String>[];
    for (var i = 1; i <= projectAssigneeSlotCount; i++) {
      final key = 'pic_${i.toString().padLeft(2, '0')}';
      final v = row[key]?.toString().trim();
      if (v != null && v.isNotEmpty) {
        picUuids.add(v);
        final name = staffUuidToName[v]?.trim();
        if (name != null && name.isNotEmpty) {
          picNames.add(name);
        } else {
          final appId = staffUuidToAppId[v]?.trim();
          picNames.add(appId != null && appId.isNotEmpty ? appId : v);
        }
      }
    }
    final cb = row['create_by']?.toString().trim();
    final ub = row['update_by']?.toString().trim();
    return ProjectRecord(
      id: id,
      name: row['name'] as String? ?? '',
      assigneeStaffUuids: assignees,
      assigneeStaffDisplayNames: assigneeNames,
      picStaffUuids: picUuids,
      picStaffDisplayNames: picNames,
      description: row['description'] as String? ?? '',
      startDate: _parseDate(row['start_date']),
      endDate: _parseDate(row['end_date']),
      status: row['status'] as String? ?? 'Not started',
      createByStaffUuid: cb?.isNotEmpty == true ? cb : null,
      createByDisplayName: cb != null && cb.isNotEmpty
          ? (staffUuidToName[cb] ?? cb)
          : null,
      createDate: _parseDateTimeNullable(row['create_date']),
      updateByStaffUuid: ub?.isNotEmpty == true ? ub : null,
      updateByDisplayName: ub != null && ub.isNotEmpty
          ? (staffUuidToName[ub] ?? ub)
          : null,
      updateDate: _parseDateTimeNullable(row['update_date']),
      pauseStatus: _nullableTrimmedString(row['pause_status']) ?? 'Not Paused',
      hasMilestone: _boolFromRow(row['has_milestone']),
    );
  }

  /// All [`project`] rows visible under RLS, newest first.
  static Future<List<ProjectRecord>> fetchAllProjects() async {
    if (!_enabled) return [];
    try {
      Map<String, String> staffUuidToAppId = {};
      Map<String, String> staffUuidToName = {};
      try {
        final maps = await _loadMaps();
        staffUuidToAppId = maps?.staffUuidToAppId ?? {};
        staffUuidToName = maps?.staffUuidToName ?? {};
      } catch (_) {}
      final res = await PostgrestClient.instance
          .from('project')
          .select()
          .order('create_date', ascending: false);
      final out = <ProjectRecord>[];
      for (final raw in (res as List)) {
        final r = _projectRecordFromMaps(
          Map<String, dynamic>.from(raw as Map),
          staffUuidToAppId,
          staffUuidToName,
        );
        if (r != null) out.add(r);
      }
      return out;
    } catch (e) {
      debugPrint('fetchAllProjects: $e');
      return [];
    }
  }

  /// HKU / HK rows in [calendar_holiday] for date pickers (inclusive date bounds).
  static Future<List<CalendarHoliday>> fetchCalendarHolidaysBetween(
    DateTime fromInclusive,
    DateTime toInclusive,
  ) async {
    if (!_enabled) return const [];
    String ymd(DateTime d) =>
        '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
    try {
      final res = await PostgrestClient.instance
          .from('calendar_holiday')
          .select('holiday_type,name,holiday_date,full_or_pm')
          .gte('holiday_date', ymd(fromInclusive))
          .lte('holiday_date', ymd(toInclusive))
          .order('holiday_date', ascending: true);
      final list = res as List;
      return list
          .map(
            (raw) =>
                CalendarHoliday.fromMap(Map<String, dynamic>.from(raw as Map)),
          )
          .toList();
    } catch (e) {
      debugPrint('fetchCalendarHolidaysBetween: $e');
      return const [];
    }
  }

  static Future<ProjectRecord?> fetchProjectById(String projectId) async {
    if (!_enabled) return null;
    final id = projectId.trim();
    if (id.isEmpty) return null;
    try {
      Map<String, String> staffUuidToAppId = {};
      Map<String, String> staffUuidToName = {};
      try {
        final maps = await _loadMaps();
        staffUuidToAppId = maps?.staffUuidToAppId ?? {};
        staffUuidToName = maps?.staffUuidToName ?? {};
      } catch (_) {}
      final res = await PostgrestClient.instance
          .from('project')
          .select()
          .eq('id', id)
          .maybeSingle();
      if (res == null) return null;
      return _projectRecordFromMaps(
        Map<String, dynamic>.from(res as Map),
        staffUuidToAppId,
        staffUuidToName,
      );
    } catch (_) {
      return null;
    }
  }

  static Future<({String? error, String? commentId})> insertProjectCommentRow({
    required String projectId,
    required String description,
    String status = 'Active',
    String? creatorStaffLookupKey,
  }) async {
    if (!_enabled) return (error: 'Database not configured', commentId: null);
    final pid = projectId.trim();
    final d = description.trim();
    if (pid.isEmpty) return (error: 'Project id is required', commentId: null);
    if (d.isEmpty) return (error: null, commentId: null);
    try {
      final id = const Uuid().v4();
      final map = <String, dynamic>{
        'id': id,
        'project_id': pid,
        'description': d,
        'status': status.trim().isEmpty ? 'Active' : status.trim(),
        'create_date': HkTime.timestampForDb(),
      };
      final lookup = creatorStaffLookupKey?.trim();
      if (lookup != null && lookup.isNotEmpty) {
        final staffId = await _staffRowIdForAssigneeKey(lookup);
        if (staffId != null && staffId.isNotEmpty) {
          map['create_by'] = staffId;
        }
      }
      await PostgrestClient.instance.from('project_comment').insert(map);
      return (error: null, commentId: id);
    } catch (e) {
      return (error: e.toString(), commentId: null);
    }
  }

  static Future<String?> updateProjectCommentRow({
    required String commentId,
    required String description,
    String? updaterStaffLookupKey,
  }) async {
    if (!_enabled) return 'Database not configured';
    final d = description.trim();
    if (d.isEmpty) return 'Comment is empty';
    try {
      final lookup = updaterStaffLookupKey?.trim();
      if (lookup == null || lookup.isEmpty) {
        return 'Sign in again to update this comment.';
      }
      final staffId = await _staffRowIdForAssigneeKey(lookup);
      if (staffId == null || staffId.isEmpty) {
        return 'Could not verify comment owner.';
      }
      final map = <String, dynamic>{
        'description': d,
        'update_date': HkTime.timestampForDb(),
        'update_by': staffId,
      };
      final res = await PostgrestClient.instance
          .from('project_comment')
          .update(map)
          .eq('id', commentId)
          .eq('create_by', staffId)
          .select('id')
          .maybeSingle();
      if (res == null) {
        return 'You can only update comments made by you.';
      }
      return null;
    } catch (e) {
      return e.toString();
    }
  }

  static Future<String?> touchProjectCommentRow({
    required String commentId,
    String? updaterStaffLookupKey,
  }) async {
    if (!_enabled) return 'Database not configured';
    final id = commentId.trim();
    if (id.isEmpty) return 'Comment id is empty';
    try {
      final map = <String, dynamic>{'update_date': HkTime.timestampForDb()};
      final lookup = updaterStaffLookupKey?.trim();
      if (lookup != null && lookup.isNotEmpty) {
        final staffId = await _staffRowIdForAssigneeKey(lookup);
        if (staffId != null && staffId.isNotEmpty) {
          map['update_by'] = staffId;
        }
      }
      await PostgrestClient.instance
          .from('project_comment')
          .update(map)
          .eq('id', id);
      return null;
    } catch (e) {
      return e.toString();
    }
  }

  static Future<String?> softDeleteProjectCommentRow({
    required String commentId,
    String? updaterStaffLookupKey,
  }) async {
    if (!_enabled) return 'Database not configured';
    try {
      final lookup = updaterStaffLookupKey?.trim();
      if (lookup == null || lookup.isEmpty) {
        return 'Sign in again to remove this comment.';
      }
      final staffId = await _staffRowIdForAssigneeKey(lookup);
      if (staffId == null || staffId.isEmpty) {
        return 'Could not verify comment owner.';
      }
      final map = <String, dynamic>{
        'status': 'Deleted',
        'update_date': HkTime.timestampForDb(),
        'update_by': staffId,
      };
      final res = await PostgrestClient.instance
          .from('project_comment')
          .update(map)
          .eq('id', commentId)
          .eq('create_by', staffId)
          .select('id')
          .maybeSingle();
      if (res == null) {
        return 'You can only remove comments made by you.';
      }
      return null;
    } catch (e) {
      return e.toString();
    }
  }

  /// Project comments for the detail slide. Excludes soft-deleted rows.
  static Future<List<ProjectCommentRowDisplay>> fetchProjectComments(
    String projectId,
  ) async {
    if (!_enabled) return [];
    final pid = projectId.trim();
    if (pid.isEmpty) return [];
    try {
      final res = await PostgrestClient.instance
          .from('project_comment')
          .select()
          .eq('project_id', pid);
      final rows = <Map<String, dynamic>>[];
      for (final raw in (res as List)) {
        rows.add(Map<String, dynamic>.from(raw as Map));
      }
      final idSet = <String>{};
      for (final r in rows) {
        final cb = r['create_by']?.toString().trim();
        if (cb != null && cb.isNotEmpty) idSet.add(cb);
      }
      final maps = await _loadMaps();
      final staffUuidToName = maps?.staffUuidToName ?? const {};
      final staffUuidToAppId = maps?.staffUuidToAppId ?? const {};
      final resolvedNames = await _resolveStaffDisplayNames(
        idSet,
        staffUuidToName: staffUuidToName,
        staffUuidToAppId: staffUuidToAppId,
      );
      final out = <ProjectCommentRowDisplay>[];
      for (final r in rows) {
        final id = r['id']?.toString() ?? '';
        if (id.isEmpty) continue;
        final cb = r['create_by']?.toString().trim();
        final name = _commentAuthorDisplayName(
          cb,
          staffUuidToName,
          staffUuidToAppId,
          resolvedNames,
        );
        final statusStr = r['status']?.toString() ?? '';
        if (statusStr.trim().toLowerCase() == 'deleted') continue;
        out.add(
          ProjectCommentRowDisplay(
            id: id,
            description: r['description']?.toString() ?? '',
            status: statusStr,
            createByStaffId: cb,
            displayStaffName: name,
            createTimestampUtc: _parseDateTimeNullable(r['create_date']),
            updateTimestampUtc: _parseDateTimeNullable(r['update_date']),
          ),
        );
      }
      out.sort((a, b) {
        final ac =
            a.createTimestampUtc ?? DateTime.fromMillisecondsSinceEpoch(0);
        final bc =
            b.createTimestampUtc ?? DateTime.fromMillisecondsSinceEpoch(0);
        return bc.compareTo(ac);
      });
      return out;
    } catch (_) {
      return [];
    }
  }

  static Future<List<Task>> fetchSingularTasksForProject(
    String projectId,
  ) async {
    if (!_enabled) return [];
    final pid = projectId.trim();
    if (pid.isEmpty) return [];
    try {
      var teamUuidToAppId = <String, String>{};
      var staffUuidToAppId = <String, String>{};
      var staffUuidToName = <String, String>{};
      try {
        final maps = await _loadMaps();
        if (maps != null) {
          teamUuidToAppId = maps.teamUuidToAppId;
          staffUuidToAppId = maps.staffUuidToAppId;
          staffUuidToName = maps.staffUuidToName;
        }
      } catch (_) {}
      final res = await PostgrestClient.instance
          .from('task')
          .select()
          .eq('project_id', pid);
      final summaries = await fetchProjectSummariesByIds({pid});
      final subIds = <String>{};
      for (final raw in (res as List)) {
        final row = Map<String, dynamic>.from(raw as Map);
        final sid = row['subproject_id']?.toString().trim();
        if (sid != null && sid.isNotEmpty) subIds.add(sid);
      }
      final subNames = await fetchSubprojectNamesByIds(subIds);
      final out = <Task>[];
      for (final raw in (res as List)) {
        final row = Map<String, dynamic>.from(raw as Map);
        final t = _taskFromSingularTaskRow(
          row,
          staffUuidToAppId,
          teamUuidToAppId,
          staffUuidToName,
          projectSummaries: summaries,
          subprojectNames: subNames.isEmpty ? null : subNames,
        );
        if (t != null) out.add(t);
      }
      out.sort((a, b) => b.createdAt.compareTo(a.createdAt));
      return out;
    } catch (_) {
      return [];
    }
  }

  /// When a parent [project] is marked Deleted, set every non-deleted task
  /// under it to Deleted, then cascade each task deletion to its subtasks.
  static Future<String?> markTasksAndSubtasksDeletedForProject({
    required String projectId,
    String? updateByStaffLookupKey,
  }) async {
    if (!_enabled) return 'Database not configured';
    final pid = projectId.trim();
    if (pid.isEmpty) return 'project id required';
    try {
      final spErr = await markSubprojectsDeletedForProject(
        projectId: pid,
        updateByStaffLookupKey: updateByStaffLookupKey,
      );
      if (spErr != null) return spErr;
      final res = await PostgrestClient.instance
          .from('task')
          .select()
          .eq('project_id', pid);
      final lookup = updateByStaffLookupKey?.trim();
      final map = <String, dynamic>{
        'status': 'Deleted',
        'update_date': HkTime.timestampForDb(),
      };
      if (lookup != null && lookup.isNotEmpty) {
        final staffId = await _staffRowIdForAssigneeKey(lookup);
        if (staffId != null && staffId.isNotEmpty) {
          map['update_by'] = staffId;
        }
      }
      for (final raw in (res as List)) {
        final row = Map<String, dynamic>.from(raw as Map);
        final status = _dbStatusRawFromRow(row['status']).toLowerCase();
        if (status == 'deleted' || status == 'delete') continue;
        final taskId = row['id']?.toString().trim();
        if (taskId == null || taskId.isEmpty) continue;
        await PostgrestClient.instance
            .from('task')
            .update(map)
            .eq('id', taskId);
        await markSubtasksDeletedForParentTask(
          taskId: taskId,
          updateByStaffLookupKey: updateByStaffLookupKey,
        );
      }
      clearSubtaskListMemoryCache();
      return null;
    } catch (e) {
      return e.toString();
    }
  }

  /// Pause or resume every non-deleted task under [projectId], then each
  /// task's non-deleted sub-tasks.
  static Future<String?> setTasksAndSubtasksPauseForProject({
    required String projectId,
    required bool paused,
    String? updateByStaffLookupKey,
  }) async {
    return _setTasksAndSubtasksPause(
      projectId: projectId,
      paused: paused,
      updateByStaffLookupKey: updateByStaffLookupKey,
    );
  }

  /// Restore every deleted task under [projectId] to Incomplete, then restore
  /// deleted sub-tasks under those tasks (and under remaining live tasks).
  static Future<String?> markTasksAndSubtasksRestoredForProject({
    required String projectId,
    String? updateByStaffLookupKey,
  }) async {
    return _restoreTasksAndSubtasks(
      projectId: projectId,
      updateByStaffLookupKey: updateByStaffLookupKey,
    );
  }

  /// Restore deleted sub-projects under [projectId] to Not started, then
  /// restore their tasks and sub-tasks.
  static Future<String?> markHierarchyRestoredForProject({
    required String projectId,
    String? updateByStaffLookupKey,
  }) async {
    if (!_enabled) return 'Database not configured';
    final pid = projectId.trim();
    if (pid.isEmpty) return 'project id required';
    try {
      final rows = await fetchSubprojectsForProject(pid);
      for (final row in rows) {
        if (!row.isDeleted) continue;
        final err = await updateSubprojectRow(
          subprojectId: row.id,
          status: 'Not started',
          updaterStaffLookupKey: updateByStaffLookupKey,
        );
        if (err != null) return err;
      }
      return markTasksAndSubtasksRestoredForProject(
        projectId: pid,
        updateByStaffLookupKey: updateByStaffLookupKey,
      );
    } catch (e) {
      return e.toString();
    }
  }

  static Future<String?> _setTasksAndSubtasksPause({
    String? projectId,
    String? subprojectId,
    required bool paused,
    String? updateByStaffLookupKey,
  }) async {
    if (!_enabled) return 'Database not configured';
    try {
      final rows = await _fetchTaskRawRows(
        projectId: projectId,
        subprojectId: subprojectId,
      );
      final map = await _pauseStatusPatch(
        paused: paused,
        updateByStaffLookupKey: updateByStaffLookupKey,
      );
      for (final row in rows) {
        final status = _dbStatusRawFromRow(row['status']).toLowerCase();
        if (status == 'deleted' || status == 'delete') continue;
        final taskId = row['id']?.toString().trim();
        if (taskId == null || taskId.isEmpty) continue;
        await PostgrestClient.instance.from('task').update(map).eq('id', taskId);
        final subErr = await setSubtasksPauseForParentTask(
          taskId: taskId,
          paused: paused,
          updateByStaffLookupKey: updateByStaffLookupKey,
        );
        if (subErr != null) return subErr;
      }
      clearSubtaskListMemoryCache();
      return null;
    } catch (e) {
      return e.toString();
    }
  }

  static Future<String?> _restoreTasksAndSubtasks({
    String? projectId,
    String? subprojectId,
    String? updateByStaffLookupKey,
  }) async {
    if (!_enabled) return 'Database not configured';
    try {
      final rows = await _fetchTaskRawRows(
        projectId: projectId,
        subprojectId: subprojectId,
      );
      final map = await _restoredWorkStatusPatch(
        updateByStaffLookupKey: updateByStaffLookupKey,
      );
      for (final row in rows) {
        final taskId = row['id']?.toString().trim();
        if (taskId == null || taskId.isEmpty) continue;
        final status = _dbStatusRawFromRow(row['status']).toLowerCase();
        if (status == 'deleted' || status == 'delete') {
          await PostgrestClient.instance
              .from('task')
              .update(map)
              .eq('id', taskId);
        }
        final subErr = await markSubtasksRestoredForParentTask(
          taskId: taskId,
          updateByStaffLookupKey: updateByStaffLookupKey,
        );
        if (subErr != null) return subErr;
      }
      clearSubtaskListMemoryCache();
      return null;
    } catch (e) {
      return e.toString();
    }
  }

  static Future<List<Map<String, dynamic>>> _fetchTaskRawRows({
    String? projectId,
    String? subprojectId,
  }) async {
    final pid = projectId?.trim() ?? '';
    final sid = subprojectId?.trim() ?? '';
    if (pid.isEmpty && sid.isEmpty) return [];
    final res = sid.isNotEmpty
        ? await PostgrestClient.instance
              .from('task')
              .select()
              .eq('subproject_id', sid)
        : await PostgrestClient.instance
              .from('task')
              .select()
              .eq('project_id', pid);
    return [
      for (final raw in (res as List))
        Map<String, dynamic>.from(raw as Map),
    ];
  }

  /// Inserts [`project`] row; [assignees] are `staff.id` uuid strings (up to [projectAssigneeSlotCount]).
  static Future<({String? error, String? projectId})> insertProjectRow({
    required String name,
    List<String?> assignees = const [],

    /// [`staff.id`] uuids; persisted in `project.pic_01` ... `pic_60`.
    List<String> picStaffUuids = const [],
    String? description,
    DateTime? startDate,
    DateTime? endDate,
    String status = 'Not started',
    String? creatorStaffLookupKey,
    String? enteredByStaffLookupKey,
    bool hasMilestone = false,
  }) async {
    if (!_enabled) return (error: 'Database not configured', projectId: null);
    final n = name.trim();
    if (n.isEmpty) return (error: 'Project name is required', projectId: null);
    try {
      var padded = List<String?>.from(assignees);
      while (padded.length < projectAssigneeSlotCount) {
        padded.add(null);
      }
      if (padded.length > projectAssigneeSlotCount) padded = padded.sublist(0, projectAssigneeSlotCount);
      final picPadded = List<String?>.from(picStaffUuids);
      while (picPadded.length < projectPicSlotCount) {
        picPadded.add(null);
      }
      if (picPadded.length > projectPicSlotCount) picPadded.removeRange(projectPicSlotCount, picPadded.length);
      final now = HkTime.timestampForDb();
      final map = <String, dynamic>{
        'name': n,
        'description': description?.trim() ?? '',
        'status': status.trim().isEmpty ? 'Not started' : status.trim(),
        'has_milestone': hasMilestone,
        'create_date': now,
        'update_date': now,
      };
      await _writeCreateActors(
        map,
        creatorStaffLookupKey: creatorStaffLookupKey,
        enteredByStaffLookupKey: enteredByStaffLookupKey,
      );
      if (startDate != null) {
        map['start_date'] = HkTime.dateOnlyHkMidnightForDb(startDate);
      }
      if (endDate != null) {
        map['end_date'] = HkTime.dateOnlyHkMidnightForDb(endDate);
      }
      for (var i = 0; i < projectAssigneeSlotCount; i++) {
        final raw = padded[i]?.trim();
        if (raw != null && raw.isNotEmpty) {
          map['assignee_${(i + 1).toString().padLeft(2, '0')}'] = raw;
        }
      }
      for (var i = 0; i < projectAssigneeSlotCount; i++) {
        final raw = picPadded[i]?.trim();
        if (raw != null && raw.isNotEmpty) {
          map['pic_${(i + 1).toString().padLeft(2, '0')}'] = raw;
        }
      }
      final ins = await PostgrestClient.instance
          .from('project')
          .insert(map)
          .select('id')
          .maybeSingle();
      final newId = ins?['id']?.toString();
      return (error: null, projectId: newId);
    } catch (e) {
      return (error: e.toString(), projectId: null);
    }
  }

  static Future<String?> updateProjectRow({
    required String projectId,
    String? name,
    String? description,
    List<String?>? assigneeSlots,

    /// When non-null, replaces `project.pic_01` ... `pic_60` (`staff.id` uuids).
    List<String>? picStaffUuids,
    DateTime? startDate,
    DateTime? endDate,
    bool clearStartDate = false,
    bool clearEndDate = false,
    String? status,
    bool updatePauseStatus = false,
    String? pauseStatus,
    bool updateHasMilestone = false,
    bool? hasMilestone,
    String? updateByStaffLookupKey,
  }) async {
    if (!_enabled) return 'Database not configured';
    final map = <String, dynamic>{};
    try {
      if (name != null) map['name'] = name;
      if (description != null) map['description'] = description;
      if (assigneeSlots != null) {
        for (var i = 0; i < projectAssigneeSlotCount; i++) {
          final key = 'assignee_${(i + 1).toString().padLeft(2, '0')}';
          final v = i < assigneeSlots.length ? assigneeSlots[i]?.trim() : null;
          map[key] = (v == null || v.isEmpty) ? null : v;
        }
      }
      if (picStaffUuids != null) {
        for (var i = 0; i < projectAssigneeSlotCount; i++) {
          final key = 'pic_${(i + 1).toString().padLeft(2, '0')}';
          final v = i < picStaffUuids.length ? picStaffUuids[i].trim() : null;
          map[key] = (v == null || v.isEmpty) ? null : v;
        }
      }
      if (clearStartDate) {
        map['start_date'] = null;
      } else if (startDate != null) {
        map['start_date'] = HkTime.dateOnlyHkMidnightForDb(startDate);
      }
      if (clearEndDate) {
        map['end_date'] = null;
      } else if (endDate != null) {
        map['end_date'] = HkTime.dateOnlyHkMidnightForDb(endDate);
      }
      if (status != null) map['status'] = status;
      if (updatePauseStatus) {
        final t = pauseStatus?.trim();
        map['pause_status'] = t == 'Paused' ? 'Paused' : 'Not Paused';
      }
      if (updateHasMilestone) {
        map['has_milestone'] = hasMilestone == true;
      }
      final lookup = updateByStaffLookupKey?.trim();
      if (lookup != null && lookup.isNotEmpty) {
        final staffId = await _staffRowIdForAssigneeKey(lookup);
        if (staffId != null && staffId.isNotEmpty) {
          map['update_by'] = staffId;
          map['update_date'] = HkTime.timestampForDb();
        }
      }
      if (map.isEmpty) return null;
      await PostgrestClient.instance
          .from('project')
          .update(map)
          .eq('id', projectId);
      if (updatePauseStatus) {
        final paused = pauseStatus?.trim() == 'Paused';
        final pauseErr = await setSubprojectsPauseForProject(
          projectId: projectId,
          paused: paused,
          updateByStaffLookupKey: updateByStaffLookupKey,
        );
        if (pauseErr != null) return pauseErr;
        final taskPauseErr = await setTasksAndSubtasksPauseForProject(
          projectId: projectId,
          paused: paused,
          updateByStaffLookupKey: updateByStaffLookupKey,
        );
        if (taskPauseErr != null) return taskPauseErr;
      }
      if (_isDeletedStatusValue(status)) {
        final cascadeErr = await markTasksAndSubtasksDeletedForProject(
          projectId: projectId,
          updateByStaffLookupKey: updateByStaffLookupKey,
        );
        if (cascadeErr != null) return cascadeErr;
      }
      if (_isCompletedStatusValue(status)) {
        final spErr = await markSubprojectsCompletedForProject(
          projectId: projectId,
          updateByStaffLookupKey: updateByStaffLookupKey,
        );
        if (spErr != null) return spErr;
        final cascadeErr = await markTasksAndSubtasksCompletedForProject(
          projectId: projectId,
          updateByStaffLookupKey: updateByStaffLookupKey,
        );
        if (cascadeErr != null) return cascadeErr;
      }
      return null;
    } catch (e, st) {
      debugPrint('PROJECT_UPDATE_ERROR projectId=$projectId payload=$map');
      debugPrint('PROJECT_UPDATE_ERROR exception=$e');
      debugPrint('PROJECT_UPDATE_ERROR stack=$st');
      return e.toString();
    }
  }

  static ProjectMilestone? _projectMilestoneFromRow(Map<String, dynamic> row) {
    final id = row['id']?.toString().trim() ?? '';
    final projectId = row['project_id']?.toString().trim() ?? '';
    if (id.isEmpty || projectId.isEmpty) return null;
    return ProjectMilestone(
      id: id,
      projectId: projectId,
      description: row['description']?.toString() ?? '',
      achieved: _boolFromRow(row['achieved']),
      progressPercent: _percentFromRow(row['progress_percent']),
      sortOrder: int.tryParse(row['sort_order']?.toString() ?? '') ?? 0,
      status: row['status']?.toString().trim().isNotEmpty == true
          ? row['status'].toString().trim()
          : 'Active',
    );
  }

  /// Sum of Active achieved milestone weights, keyed by project id.
  static Future<Map<String, int>> fetchAchievedMilestonePercentByProject(
    Iterable<String> projectIds,
  ) async {
    final ids = <String>{
      for (final id in projectIds)
        if (id.trim().isNotEmpty) id.trim(),
    }.toList();
    if (!_enabled || ids.isEmpty) return {};
    final out = <String, int>{};
    try {
      const chunkSize = 200;
      for (var i = 0; i < ids.length; i += chunkSize) {
        final end = min(i + chunkSize, ids.length);
        final res = await PostgrestClient.instance
            .from('project_milestone')
            .select('project_id, progress_percent')
            .eq('status', 'Active')
            .eq('achieved', true)
            .inFilter('project_id', ids.sublist(i, end));
        for (final raw in res as List) {
          final row = Map<String, dynamic>.from(raw as Map);
          final pid = row['project_id']?.toString().trim() ?? '';
          if (pid.isEmpty) continue;
          out[pid] = (out[pid] ?? 0) + _percentFromRow(row['progress_percent']);
        }
      }
    } catch (e) {
      debugPrint('fetchAchievedMilestonePercentByProject: $e');
    }
    for (final key in out.keys.toList()) {
      out[key] = out[key]!.clamp(0, 100);
    }
    return out;
  }

  /// Active milestone steps for a project, display order.
  static Future<List<ProjectMilestone>> fetchProjectMilestones(
    String projectId,
  ) async {
    if (!_enabled) return [];
    final pid = projectId.trim();
    if (pid.isEmpty) return [];
    try {
      final res = await PostgrestClient.instance
          .from('project_milestone')
          .select()
          .eq('project_id', pid)
          .eq('status', 'Active')
          .order('sort_order', ascending: true)
          .order('create_date', ascending: true);
      final out = <ProjectMilestone>[];
      for (final raw in res as List) {
        final row = _projectMilestoneFromRow(Map<String, dynamic>.from(raw as Map));
        if (row != null) out.add(row);
      }
      return out;
    } catch (e) {
      debugPrint('fetchProjectMilestones: $e');
      return [];
    }
  }

  static Future<({String? error, String? milestoneId})> insertProjectMilestone({
    required String projectId,
    required String description,
    bool achieved = false,
    int progressPercent = 0,
    String? creatorStaffLookupKey,
  }) async {
    if (!_enabled) return (error: 'Database not configured', milestoneId: null);
    final pid = projectId.trim();
    final desc = description.trim();
    if (pid.isEmpty) return (error: 'Invalid project', milestoneId: null);
    if (desc.isEmpty) return (error: 'Milestone description is required', milestoneId: null);
    try {
      final existing = await fetchProjectMilestones(pid);
      if (existing.length >= 20) {
        return (error: 'No more than 20 milestones', milestoneId: null);
      }
      final now = HkTime.timestampForDb();
      final map = <String, dynamic>{
        'project_id': pid,
        'description': desc,
        'achieved': achieved,
        'progress_percent': progressPercent.clamp(0, 100),
        'sort_order': existing.length,
        'status': 'Active',
        'create_date': now,
        'update_date': now,
      };
      final lookup = creatorStaffLookupKey?.trim();
      if (lookup != null && lookup.isNotEmpty) {
        final staffId = await _staffRowIdForAssigneeKey(lookup);
        if (staffId != null && staffId.isNotEmpty) {
          map['create_by'] = staffId;
          map['update_by'] = staffId;
        }
      }
      final ins = await PostgrestClient.instance
          .from('project_milestone')
          .insert(map)
          .select('id')
          .maybeSingle();
      return (error: null, milestoneId: ins?['id']?.toString());
    } catch (e) {
      return (error: e.toString(), milestoneId: null);
    }
  }

  static Future<String?> updateProjectMilestone({
    required String milestoneId,
    String? description,
    bool? achieved,
    int? progressPercent,
    String? updaterStaffLookupKey,
  }) async {
    if (!_enabled) return 'Database not configured';
    final id = milestoneId.trim();
    if (id.isEmpty) return 'Invalid milestone';
    final map = <String, dynamic>{};
    if (description != null) map['description'] = description.trim();
    if (achieved != null) map['achieved'] = achieved;
    if (progressPercent != null) {
      map['progress_percent'] = progressPercent.clamp(0, 100);
    }
    final lookup = updaterStaffLookupKey?.trim();
    if (lookup != null && lookup.isNotEmpty) {
      final staffId = await _staffRowIdForAssigneeKey(lookup);
      if (staffId != null && staffId.isNotEmpty) {
        map['update_by'] = staffId;
        map['update_date'] = HkTime.timestampForDb();
      }
    }
    if (map.isEmpty) return null;
    try {
      await PostgrestClient.instance
          .from('project_milestone')
          .update(map)
          .eq('id', id);
      return null;
    } catch (e) {
      return e.toString();
    }
  }

  /// Soft-delete one milestone, then compact Active `sort_order` to 0..n-1.
  static Future<String?> deleteProjectMilestone({
    required String milestoneId,
    required String projectId,
    String? updaterStaffLookupKey,
  }) async {
    if (!_enabled) return 'Database not configured';
    final id = milestoneId.trim();
    final pid = projectId.trim();
    if (id.isEmpty || pid.isEmpty) return 'Invalid milestone';
    try {
      final map = <String, dynamic>{
        'status': 'Deleted',
        'update_date': HkTime.timestampForDb(),
      };
      final lookup = updaterStaffLookupKey?.trim();
      if (lookup != null && lookup.isNotEmpty) {
        final staffId = await _staffRowIdForAssigneeKey(lookup);
        if (staffId != null && staffId.isNotEmpty) {
          map['update_by'] = staffId;
        }
      }
      await PostgrestClient.instance
          .from('project_milestone')
          .update(map)
          .eq('id', id);
      await _compactProjectMilestoneSortOrder(
        pid,
        updaterStaffLookupKey: updaterStaffLookupKey,
      );
      return null;
    } catch (e) {
      return e.toString();
    }
  }

  static Future<void> _compactProjectMilestoneSortOrder(
    String projectId, {
    String? updaterStaffLookupKey,
  }) async {
    final remaining = await fetchProjectMilestones(projectId);
    String? staffId;
    final lookup = updaterStaffLookupKey?.trim();
    if (lookup != null && lookup.isNotEmpty) {
      staffId = await _staffRowIdForAssigneeKey(lookup);
    }
    final now = HkTime.timestampForDb();
    for (var i = 0; i < remaining.length; i++) {
      if (remaining[i].sortOrder == i) continue;
      final map = <String, dynamic>{'sort_order': i, 'update_date': now};
      if (staffId != null && staffId.isNotEmpty) {
        map['update_by'] = staffId;
      }
      await PostgrestClient.instance
          .from('project_milestone')
          .update(map)
          .eq('id', remaining[i].id);
    }
  }

  static Future<Map<String, String>> fetchSubprojectNamesByIds(
    Set<String> ids,
  ) async {
    final out = <String, String>{};
    if (!_enabled || ids.isEmpty) return out;
    final clean = ids.map((e) => e.trim()).where((e) => e.isNotEmpty).toSet();
    if (clean.isEmpty) return out;
    try {
      final res = await PostgrestClient.instance
          .from('subproject')
          .select('id,name')
          .inFilter('id', clean.toList());
      for (final raw in (res as List)) {
        final row = Map<String, dynamic>.from(raw as Map);
        final id = row['id']?.toString().trim() ?? '';
        if (id.isEmpty) continue;
        out[id] = row['name']?.toString() ?? '';
      }
    } catch (_) {}
    return out;
  }

  static SubprojectRecord? _subprojectRecordFromRow(
    Map<String, dynamic> row,
    Map<String, String> staffUuidToName, {
    Map<String, String> staffUuidToAppId = const {},
  }) {
    final id = row['id']?.toString().trim() ?? '';
    final projectId = row['project_id']?.toString().trim() ?? '';
    if (id.isEmpty || projectId.isEmpty) return null;
    final createBy = _nullableTrimmedString(row['create_by']);
    final assignees = <String>[];
    final assigneeNames = <String>[];
    for (var i = 1; i <= projectAssigneeSlotCount; i++) {
      final key = 'assignee_${i.toString().padLeft(2, '0')}';
      final v = row[key]?.toString().trim();
      if (v == null || v.isEmpty) continue;
      assignees.add(v);
      final name = staffUuidToName[v]?.trim();
      if (name != null && name.isNotEmpty) {
        assigneeNames.add(name);
      } else {
        final appId = staffUuidToAppId[v]?.trim();
        assigneeNames.add(appId != null && appId.isNotEmpty ? appId : v);
      }
    }
    final picUuids = <String>[];
    final picNames = <String>[];
    for (var i = 1; i <= projectAssigneeSlotCount; i++) {
      final key = 'pic_${i.toString().padLeft(2, '0')}';
      final v = row[key]?.toString().trim();
      if (v == null || v.isEmpty) continue;
      picUuids.add(v);
      final name = staffUuidToName[v]?.trim();
      if (name != null && name.isNotEmpty) {
        picNames.add(name);
      } else {
        final appId = staffUuidToAppId[v]?.trim();
        picNames.add(appId != null && appId.isNotEmpty ? appId : v);
      }
    }
    return SubprojectRecord(
      id: id,
      projectId: projectId,
      name: row['name']?.toString() ?? '',
      description: row['description']?.toString() ?? '',
      status: row['status']?.toString().trim().isNotEmpty == true
          ? row['status'].toString().trim()
          : 'Not started',
      pauseStatus: _nullableTrimmedString(row['pause_status']) ?? 'Not Paused',
      startDate: _parseDate(row['start_date']),
      endDate: _parseDate(row['end_date']),
      sortOrder: int.tryParse(row['sort_order']?.toString() ?? '') ?? 0,
      assigneeStaffUuids: assignees,
      assigneeStaffDisplayNames: assigneeNames,
      picStaffUuids: picUuids,
      picStaffDisplayNames: picNames,
      createByStaffUuid: createBy,
      createByDisplayName: createBy == null || createBy.isEmpty
          ? null
          : staffUuidToName[createBy],
      createDate: _parseDateTimeNullable(row['create_date']),
      updateByStaffUuid: _nullableTrimmedString(row['update_by']),
      updateDate: _parseDateTimeNullable(row['update_date']),
    );
  }

  static Future<List<SubprojectRecord>> fetchAllSubprojects() async {
    if (!_enabled) return [];
    try {
      Map<String, String> staffUuidToName = {};
      Map<String, String> staffUuidToAppId = {};
      try {
        final maps = await _loadMaps();
        staffUuidToName = maps?.staffUuidToName ?? {};
        staffUuidToAppId = maps?.staffUuidToAppId ?? {};
      } catch (_) {}
      final res = await PostgrestClient.instance
          .from('subproject')
          .select()
          .order('sort_order', ascending: true)
          .order('create_date', ascending: true);
      final out = <SubprojectRecord>[];
      for (final raw in (res as List)) {
        final r = _subprojectRecordFromRow(
          Map<String, dynamic>.from(raw as Map),
          staffUuidToName,
          staffUuidToAppId: staffUuidToAppId,
        );
        if (r != null) out.add(r);
      }
      return out;
    } catch (e) {
      debugPrint('fetchAllSubprojects: $e');
      return [];
    }
  }

  static Future<List<SubprojectRecord>> fetchSubprojectsForProject(
    String projectId,
  ) async {
    final pid = projectId.trim();
    if (pid.isEmpty) return [];
    final all = await fetchAllSubprojects();
    return [
      for (final row in all)
        if (row.projectId == pid) row,
    ];
  }

  static Future<({String? error, String? subprojectId})> insertSubprojectRow({
    required String projectId,
    required String name,
    String? description,
    String status = 'Not started',
    DateTime? startDate,
    DateTime? endDate,
    int? sortOrder,
    List<String?> assignees = const [],
    List<String> picStaffUuids = const [],
    String? creatorStaffLookupKey,
    String? enteredByStaffLookupKey,
  }) async {
    if (!_enabled) return (error: 'Database not configured', subprojectId: null);
    final pid = projectId.trim();
    final title = name.trim();
    if (pid.isEmpty) return (error: 'Invalid project', subprojectId: null);
    if (title.isEmpty) return (error: 'Sub-project name is required', subprojectId: null);
    try {
      final existing = await fetchSubprojectsForProject(pid);
      final activeCount = existing.where((e) => e.isActive).length;
      final now = HkTime.timestampForDb();
      final map = <String, dynamic>{
        'project_id': pid,
        'name': title,
        'description': description?.trim(),
        'status': status.trim().isEmpty ? 'Not started' : status.trim(),
        'pause_status': 'Not Paused',
        'sort_order': sortOrder ?? activeCount,
        'create_date': now,
        'update_date': now,
      };
      if (startDate != null) {
        map['start_date'] = HkTime.dateOnlyHkMidnightForDb(startDate);
      }
      if (endDate != null) {
        map['end_date'] = HkTime.dateOnlyHkMidnightForDb(endDate);
      }
      var padded = List<String?>.from(assignees);
      while (padded.length < projectAssigneeSlotCount) {
        padded.add(null);
      }
      if (padded.length > projectAssigneeSlotCount) padded = padded.sublist(0, projectAssigneeSlotCount);
      for (var i = 0; i < projectAssigneeSlotCount; i++) {
        final raw = padded[i]?.trim();
        if (raw != null && raw.isNotEmpty) {
          map['assignee_${(i + 1).toString().padLeft(2, '0')}'] = raw;
        }
      }
      final picPadded = List<String?>.from(picStaffUuids);
      while (picPadded.length < projectPicSlotCount) {
        picPadded.add(null);
      }
      if (picPadded.length > projectPicSlotCount) picPadded.removeRange(projectPicSlotCount, picPadded.length);
      for (var i = 0; i < projectAssigneeSlotCount; i++) {
        final raw = picPadded[i]?.trim();
        if (raw != null && raw.isNotEmpty) {
          map['pic_${(i + 1).toString().padLeft(2, '0')}'] = raw;
        }
      }
      await _writeCreateActors(
        map,
        creatorStaffLookupKey: creatorStaffLookupKey,
        enteredByStaffLookupKey: enteredByStaffLookupKey,
      );
      final ins = await PostgrestClient.instance
          .from('subproject')
          .insert(map)
          .select('id')
          .maybeSingle();
      return (error: null, subprojectId: ins?['id']?.toString());
    } catch (e) {
      return (error: e.toString(), subprojectId: null);
    }
  }

  static Future<String?> updateSubprojectRow({
    required String subprojectId,
    String? name,
    String? description,
    String? status,
    bool updatePauseStatus = false,
    String? pauseStatus,
    DateTime? startDate,
    DateTime? endDate,
    bool clearStartDate = false,
    bool clearEndDate = false,
    int? sortOrder,
    List<String?>? assigneeSlots,
    List<String>? picStaffUuids,
    String? updaterStaffLookupKey,
  }) async {
    if (!_enabled) return 'Database not configured';
    final id = subprojectId.trim();
    if (id.isEmpty) return 'Invalid sub-project';
    final map = <String, dynamic>{};
    if (name != null) map['name'] = name.trim();
    if (description != null) map['description'] = description.trim();
    if (status != null) map['status'] = status.trim();
    if (updatePauseStatus) {
      final t = pauseStatus?.trim();
      map['pause_status'] = t == 'Paused' ? 'Paused' : 'Not Paused';
    }
    if (clearStartDate) {
      map['start_date'] = null;
    } else if (startDate != null) {
      map['start_date'] = HkTime.dateOnlyHkMidnightForDb(startDate);
    }
    if (clearEndDate) {
      map['end_date'] = null;
    } else if (endDate != null) {
      map['end_date'] = HkTime.dateOnlyHkMidnightForDb(endDate);
    }
    if (sortOrder != null) map['sort_order'] = sortOrder;
    if (assigneeSlots != null) {
      for (var i = 0; i < projectAssigneeSlotCount; i++) {
        final key = 'assignee_${(i + 1).toString().padLeft(2, '0')}';
        final v = i < assigneeSlots.length ? assigneeSlots[i]?.trim() : null;
        map[key] = (v == null || v.isEmpty) ? null : v;
      }
    }
    if (picStaffUuids != null) {
      for (var i = 0; i < projectAssigneeSlotCount; i++) {
        final key = 'pic_${(i + 1).toString().padLeft(2, '0')}';
        final v = i < picStaffUuids.length ? picStaffUuids[i].trim() : null;
        map[key] = (v == null || v.isEmpty) ? null : v;
      }
    }
    final lookup = updaterStaffLookupKey?.trim();
    if (lookup != null && lookup.isNotEmpty) {
      final staffId = await _staffRowIdForAssigneeKey(lookup);
      if (staffId != null && staffId.isNotEmpty) {
        map['update_by'] = staffId;
        map['update_date'] = HkTime.timestampForDb();
      }
    }
    if (map.isEmpty) return null;
    try {
      await PostgrestClient.instance.from('subproject').update(map).eq('id', id);
      if (updatePauseStatus) {
        final pauseErr = await setTasksAndSubtasksPauseForSubproject(
          subprojectId: id,
          paused: pauseStatus?.trim() == 'Paused',
          updateByStaffLookupKey: updaterStaffLookupKey,
        );
        if (pauseErr != null) return pauseErr;
      }
      if (_isDeletedStatusValue(status)) {
        final cascadeErr = await markTasksAndSubtasksDeletedForSubproject(
          subprojectId: id,
          updateByStaffLookupKey: updaterStaffLookupKey,
        );
        if (cascadeErr != null) return cascadeErr;
      }
      if (_isCompletedStatusValue(status)) {
        return markTasksAndSubtasksCompletedForSubproject(
          subprojectId: id,
          updateByStaffLookupKey: updaterStaffLookupKey,
        );
      }
      return null;
    } catch (e) {
      return e.toString();
    }
  }

  static Future<String?> deleteSubprojectRow({
    required String subprojectId,
    String? updaterStaffLookupKey,
  }) async {
    if (!_enabled) return 'Database not configured';
    final id = subprojectId.trim();
    if (id.isEmpty) return 'Invalid sub-project';
    try {
      return updateSubprojectRow(
        subprojectId: id,
        status: 'Deleted',
        updaterStaffLookupKey: updaterStaffLookupKey,
      );
    } catch (e) {
      return e.toString();
    }
  }

  static Future<String?> setTasksAndSubtasksPauseForSubproject({
    required String subprojectId,
    required bool paused,
    String? updateByStaffLookupKey,
  }) async {
    return _setTasksAndSubtasksPause(
      subprojectId: subprojectId,
      paused: paused,
      updateByStaffLookupKey: updateByStaffLookupKey,
    );
  }

  static Future<String?> markTasksAndSubtasksDeletedForSubproject({
    required String subprojectId,
    String? updateByStaffLookupKey,
  }) async {
    if (!_enabled) return 'Database not configured';
    final sid = subprojectId.trim();
    if (sid.isEmpty) return 'sub-project id required';
    try {
      final rows = await _fetchTaskRawRows(subprojectId: sid);
      final lookup = updateByStaffLookupKey?.trim();
      final map = <String, dynamic>{
        'status': 'Deleted',
        'update_date': HkTime.timestampForDb(),
      };
      if (lookup != null && lookup.isNotEmpty) {
        final staffId = await _staffRowIdForAssigneeKey(lookup);
        if (staffId != null && staffId.isNotEmpty) {
          map['update_by'] = staffId;
        }
      }
      for (final row in rows) {
        final status = _dbStatusRawFromRow(row['status']).toLowerCase();
        if (status == 'deleted' || status == 'delete') continue;
        final taskId = row['id']?.toString().trim();
        if (taskId == null || taskId.isEmpty) continue;
        await PostgrestClient.instance
            .from('task')
            .update(map)
            .eq('id', taskId);
        await markSubtasksDeletedForParentTask(
          taskId: taskId,
          updateByStaffLookupKey: updateByStaffLookupKey,
        );
      }
      clearSubtaskListMemoryCache();
      return null;
    } catch (e) {
      return e.toString();
    }
  }

  static Future<String?> markTasksAndSubtasksRestoredForSubproject({
    required String subprojectId,
    String? updateByStaffLookupKey,
  }) async {
    return _restoreTasksAndSubtasks(
      subprojectId: subprojectId,
      updateByStaffLookupKey: updateByStaffLookupKey,
    );
  }

  static bool _hierarchyRecordWouldChange({
    required bool deleted,
    required bool completed,
    required bool paused,
    required HierarchyCascadeAction action,
  }) {
    switch (action) {
      case HierarchyCascadeAction.complete:
        return !deleted && !completed;
      case HierarchyCascadeAction.delete:
        return !deleted;
      case HierarchyCascadeAction.pause:
        return !deleted && !paused;
      case HierarchyCascadeAction.resume:
        return !deleted && paused;
      case HierarchyCascadeAction.restore:
        return deleted;
    }
  }

  static bool _hierarchyMapWouldChange(
    Map<String, dynamic> row,
    HierarchyCascadeAction action,
  ) {
    final status = _dbStatusRawFromRow(row['status']);
    return _hierarchyRecordWouldChange(
      deleted: _isDeletedStatusValue(status),
      completed: _isCompletedStatusValue(status),
      paused:
          (row['pause_status']?.toString().trim().toLowerCase() ?? '') ==
          'paused',
      action: action,
    );
  }

  static String _cascadeItemName(
    Map<String, dynamic> row,
    String key,
    String fallback,
  ) {
    final name = row[key]?.toString().trim() ?? '';
    return name.isEmpty ? fallback : name;
  }

  static Future<List<String>> _subtaskNamesThatWouldChange(
    String taskId,
    HierarchyCascadeAction action,
  ) async {
    final rows = await _fetchSubtaskRawRowsForTask(taskId);
    final names = <String>[];
    for (final row in rows) {
      if (!_hierarchyMapWouldChange(row, action)) continue;
      names.add(
        _cascadeItemName(row, 'subtask_name', '(Unnamed sub-task)'),
      );
    }
    return names;
  }

  static Future<HierarchyCascadeCounts> countCascadeForTask({
    required String taskId,
    required HierarchyCascadeAction action,
  }) async {
    if (!_enabled) return const HierarchyCascadeCounts();
    final tid = taskId.trim();
    if (tid.isEmpty) return const HierarchyCascadeCounts();
    try {
      final names = await _subtaskNamesThatWouldChange(tid, action);
      return HierarchyCascadeCounts(subtasks: names.length, itemNames: names);
    } catch (_) {
      return const HierarchyCascadeCounts();
    }
  }

  static Future<HierarchyCascadeCounts> countCascadeForSubproject({
    required String subprojectId,
    required HierarchyCascadeAction action,
  }) async {
    if (!_enabled) return const HierarchyCascadeCounts();
    final sid = subprojectId.trim();
    if (sid.isEmpty) return const HierarchyCascadeCounts();
    try {
      final taskNames = <String>[];
      final subtaskNames = <String>[];
      for (final row in await _fetchTaskRawRows(subprojectId: sid)) {
        if (_hierarchyMapWouldChange(row, action)) {
          taskNames.add(_cascadeItemName(row, 'task_name', '(Unnamed task)'));
        }
        final taskId = row['id']?.toString().trim();
        if (taskId == null || taskId.isEmpty) continue;
        subtaskNames.addAll(
          await _subtaskNamesThatWouldChange(taskId, action),
        );
      }
      return HierarchyCascadeCounts(
        tasks: taskNames.length,
        subtasks: subtaskNames.length,
        itemNames: [...taskNames, ...subtaskNames],
      );
    } catch (_) {
      return const HierarchyCascadeCounts();
    }
  }

  static Future<HierarchyCascadeCounts> countCascadeForProject({
    required String projectId,
    required HierarchyCascadeAction action,
  }) async {
    if (!_enabled) return const HierarchyCascadeCounts();
    final pid = projectId.trim();
    if (pid.isEmpty) return const HierarchyCascadeCounts();
    try {
      final subprojectNames = <String>[];
      for (final row in await fetchSubprojectsForProject(pid)) {
        if (_hierarchyRecordWouldChange(
          deleted: row.isDeleted,
          completed: row.isCompleted,
          paused: row.isPaused,
          action: action,
        )) {
          final name = row.name.trim();
          subprojectNames.add(
            name.isEmpty ? '(Unnamed sub-project)' : name,
          );
        }
      }
      final taskNames = <String>[];
      final subtaskNames = <String>[];
      for (final row in await _fetchTaskRawRows(projectId: pid)) {
        if (_hierarchyMapWouldChange(row, action)) {
          taskNames.add(_cascadeItemName(row, 'task_name', '(Unnamed task)'));
        }
        final taskId = row['id']?.toString().trim();
        if (taskId == null || taskId.isEmpty) continue;
        subtaskNames.addAll(
          await _subtaskNamesThatWouldChange(taskId, action),
        );
      }
      return HierarchyCascadeCounts(
        subprojects: subprojectNames.length,
        tasks: taskNames.length,
        subtasks: subtaskNames.length,
        itemNames: [...subprojectNames, ...taskNames, ...subtaskNames],
      );
    } catch (_) {
      return const HierarchyCascadeCounts();
    }
  }

  static Future<String?> markSubprojectsCompletedForProject({
    required String projectId,
    String? updateByStaffLookupKey,
  }) async {
    if (!_enabled) return 'Database not configured';
    final pid = projectId.trim();
    if (pid.isEmpty) return 'project id required';
    try {
      final rows = await fetchSubprojectsForProject(pid);
      for (final row in rows) {
        if (row.isDeleted || row.isCompleted) continue;
        final err = await updateSubprojectRow(
          subprojectId: row.id,
          status: 'Completed',
          updatePauseStatus: true,
          pauseStatus: 'Not Paused',
          updaterStaffLookupKey: updateByStaffLookupKey,
        );
        if (err != null) return err;
      }
      return null;
    } catch (e) {
      return e.toString();
    }
  }

  static Future<String?> markSubprojectsDeletedForProject({
    required String projectId,
    String? updateByStaffLookupKey,
  }) async {
    if (!_enabled) return 'Database not configured';
    final pid = projectId.trim();
    if (pid.isEmpty) return 'project id required';
    try {
      final rows = await fetchSubprojectsForProject(pid);
      for (final row in rows) {
        if (row.isDeleted) continue;
        final err = await updateSubprojectRow(
          subprojectId: row.id,
          status: 'Deleted',
          updaterStaffLookupKey: updateByStaffLookupKey,
        );
        if (err != null) return err;
      }
      return null;
    } catch (e) {
      return e.toString();
    }
  }

  static Future<String?> setSubprojectsPauseForProject({
    required String projectId,
    required bool paused,
    String? updateByStaffLookupKey,
  }) async {
    if (!_enabled) return 'Database not configured';
    final pid = projectId.trim();
    if (pid.isEmpty) return 'project id required';
    try {
      final rows = await fetchSubprojectsForProject(pid);
      for (final row in rows) {
        if (row.isDeleted) continue;
        final err = await updateSubprojectRow(
          subprojectId: row.id,
          updatePauseStatus: true,
          pauseStatus: paused ? 'Paused' : 'Not Paused',
          updaterStaffLookupKey: updateByStaffLookupKey,
        );
        if (err != null) return err;
      }
      return null;
    } catch (e) {
      return e.toString();
    }
  }

  static Future<String?> markTasksAndSubtasksCompletedForSubproject({
    required String subprojectId,
    String? updateByStaffLookupKey,
    DateTime? completionDateAt,
  }) async {
    if (!_enabled) return 'Database not configured';
    final sid = subprojectId.trim();
    if (sid.isEmpty) return 'sub-project id required';
    try {
      final res = await PostgrestClient.instance
          .from('task')
          .select()
          .eq('subproject_id', sid);
      final lookup = updateByStaffLookupKey?.trim();
      String? staffId;
      if (lookup != null && lookup.isNotEmpty) {
        staffId = await _staffRowIdForAssigneeKey(lookup);
      }
      final completedAt = completionDateAt ?? DateTime.now().toUtc();
      final map = _completedStatusPatch(
        completionDateAt: completedAt,
        updateByStaffId: staffId,
      );
      for (final raw in (res as List)) {
        final row = Map<String, dynamic>.from(raw as Map);
        final status = _dbStatusRawFromRow(row['status']).toLowerCase();
        if (status == 'deleted' || status == 'delete') continue;
        final taskId = row['id']?.toString().trim();
        if (taskId == null || taskId.isEmpty) continue;
        if (!_isCompletedStatusValue(status)) {
          await PostgrestClient.instance
              .from('task')
              .update(map)
              .eq('id', taskId);
        }
        await markSubtasksCompletedForParentTask(
          taskId: taskId,
          updateByStaffLookupKey: updateByStaffLookupKey,
          completionDateAt: completedAt,
        );
      }
      clearSubtaskListMemoryCache();
      return null;
    } catch (e) {
      return e.toString();
    }
  }

  static Future<({String? error, String? commentId})> insertSubprojectCommentRow({
    required String subprojectId,
    required String description,
    String status = 'Active',
    String? creatorStaffLookupKey,
  }) async {
    if (!_enabled) return (error: 'Database not configured', commentId: null);
    final sid = subprojectId.trim();
    final d = description.trim();
    if (sid.isEmpty) {
      return (error: 'Sub-project id is required', commentId: null);
    }
    if (d.isEmpty) return (error: null, commentId: null);
    try {
      final id = const Uuid().v4();
      final map = <String, dynamic>{
        'id': id,
        'subproject_id': sid,
        'description': d,
        'status': status.trim().isEmpty ? 'Active' : status.trim(),
        'create_date': HkTime.timestampForDb(),
      };
      final lookup = creatorStaffLookupKey?.trim();
      if (lookup != null && lookup.isNotEmpty) {
        final staffId = await _staffRowIdForAssigneeKey(lookup);
        if (staffId != null && staffId.isNotEmpty) {
          map['create_by'] = staffId;
        }
      }
      await PostgrestClient.instance.from('subproject_comment').insert(map);
      return (error: null, commentId: id);
    } catch (e) {
      return (error: e.toString(), commentId: null);
    }
  }

  static Future<String?> updateSubprojectCommentRow({
    required String commentId,
    required String description,
    String? updaterStaffLookupKey,
  }) async {
    if (!_enabled) return 'Database not configured';
    final d = description.trim();
    if (d.isEmpty) return 'Comment is empty';
    try {
      final lookup = updaterStaffLookupKey?.trim();
      if (lookup == null || lookup.isEmpty) {
        return 'Sign in again to update this comment.';
      }
      final staffId = await _staffRowIdForAssigneeKey(lookup);
      if (staffId == null || staffId.isEmpty) {
        return 'Could not verify comment owner.';
      }
      final map = <String, dynamic>{
        'description': d,
        'update_date': HkTime.timestampForDb(),
        'update_by': staffId,
      };
      final res = await PostgrestClient.instance
          .from('subproject_comment')
          .update(map)
          .eq('id', commentId)
          .eq('create_by', staffId)
          .select('id')
          .maybeSingle();
      if (res == null) {
        return 'You can only update comments made by you.';
      }
      return null;
    } catch (e) {
      return e.toString();
    }
  }

  static Future<String?> softDeleteSubprojectCommentRow({
    required String commentId,
    String? updaterStaffLookupKey,
  }) async {
    if (!_enabled) return 'Database not configured';
    try {
      final lookup = updaterStaffLookupKey?.trim();
      if (lookup == null || lookup.isEmpty) {
        return 'Sign in again to remove this comment.';
      }
      final staffId = await _staffRowIdForAssigneeKey(lookup);
      if (staffId == null || staffId.isEmpty) {
        return 'Could not verify comment owner.';
      }
      final map = <String, dynamic>{
        'status': 'Deleted',
        'update_date': HkTime.timestampForDb(),
        'update_by': staffId,
      };
      final res = await PostgrestClient.instance
          .from('subproject_comment')
          .update(map)
          .eq('id', commentId)
          .eq('create_by', staffId)
          .select('id')
          .maybeSingle();
      if (res == null) {
        return 'You can only remove comments made by you.';
      }
      return null;
    } catch (e) {
      return e.toString();
    }
  }

  static Future<List<ProjectCommentRowDisplay>> fetchSubprojectComments(
    String subprojectId,
  ) async {
    if (!_enabled) return [];
    final sid = subprojectId.trim();
    if (sid.isEmpty) return [];
    try {
      final res = await PostgrestClient.instance
          .from('subproject_comment')
          .select()
          .eq('subproject_id', sid);
      final rows = <Map<String, dynamic>>[];
      for (final raw in (res as List)) {
        rows.add(Map<String, dynamic>.from(raw as Map));
      }
      final idSet = <String>{};
      for (final r in rows) {
        final cb = r['create_by']?.toString().trim();
        if (cb != null && cb.isNotEmpty) idSet.add(cb);
      }
      final maps = await _loadMaps();
      final staffUuidToName = maps?.staffUuidToName ?? const {};
      final staffUuidToAppId = maps?.staffUuidToAppId ?? const {};
      final resolvedNames = await _resolveStaffDisplayNames(
        idSet,
        staffUuidToName: staffUuidToName,
        staffUuidToAppId: staffUuidToAppId,
      );
      final out = <ProjectCommentRowDisplay>[];
      for (final r in rows) {
        final id = r['id']?.toString() ?? '';
        if (id.isEmpty) continue;
        final cb = r['create_by']?.toString().trim();
        final name = _commentAuthorDisplayName(
          cb,
          staffUuidToName,
          staffUuidToAppId,
          resolvedNames,
        );
        final statusStr = r['status']?.toString() ?? '';
        if (statusStr.trim().toLowerCase() == 'deleted') continue;
        out.add(
          ProjectCommentRowDisplay(
            id: id,
            description: r['description']?.toString() ?? '',
            status: statusStr,
            createByStaffId: cb,
            displayStaffName: name,
            createTimestampUtc: _parseDateTimeNullable(r['create_date']),
            updateTimestampUtc: _parseDateTimeNullable(r['update_date']),
          ),
        );
      }
      out.sort((a, b) {
        final ac =
            a.createTimestampUtc ?? DateTime.fromMillisecondsSinceEpoch(0);
        final bc =
            b.createTimestampUtc ?? DateTime.fromMillisecondsSinceEpoch(0);
        return bc.compareTo(ac);
      });
      return out;
    } catch (_) {
      return [];
    }
  }

  /// Marks a [`project`] row as Deleted.
  static Future<String?> deleteProjectRow(String projectId) async {
    if (!_enabled) return 'Database not configured';
    final id = projectId.trim();
    if (id.isEmpty) return 'Invalid project';
    try {
      await PostgrestClient.instance
          .from('project')
          .update({'status': 'Deleted'})
          .eq('id', id);
      return null;
    } catch (e) {
      return e.toString();
    }
  }

  /// Turns projects that have no sub-projects into sub-projects of [parentProjectId].
  /// Tasks move with them. The original project row is marked Deleted.
  static Future<String?> moveProjectsUnderProject({
    required List<ProjectRecord> projects,
    required String parentProjectId,
    String? updaterStaffLookupKey,
  }) async {
    if (!_enabled) return 'Database not configured';
    final parentId = parentProjectId.trim();
    if (parentId.isEmpty) return 'Choose a parent project.';
    if (projects.isEmpty) return 'Choose a project.';
    for (final project in projects) {
      if (project.id.trim() == parentId) {
        return 'A project cannot move under itself.';
      }
      if (project.hasMilestone) {
        return '${project.name} has milestones. Remove them before moving it under another project.';
      }
      final created = await insertSubprojectRow(
        projectId: parentId,
        name: project.name,
        description: project.description,
        status: project.status,
        startDate: project.startDate,
        endDate: project.endDate,
        assignees: project.assigneeStaffUuids,
        picStaffUuids: project.picStaffUuids,
        creatorStaffLookupKey:
            project.createByStaffUuid ?? updaterStaffLookupKey,
      );
      if (created.error != null || created.subprojectId == null) {
        return created.error ?? 'Could not create the sub-project.';
      }
      final subprojectId = created.subprojectId!;
      if (project.isPaused) {
        final pauseErr = await updateSubprojectRow(
          subprojectId: subprojectId,
          updatePauseStatus: true,
          pauseStatus: 'Paused',
          updaterStaffLookupKey: updaterStaffLookupKey,
        );
        if (pauseErr != null) return pauseErr;
      }
      try {
        await PostgrestClient.instance
            .from('task')
            .update({
              'project_id': parentId,
              'subproject_id': subprojectId,
            })
            .eq('project_id', project.id);
      } catch (e) {
        await PostgrestClient.instance
            .from('subproject')
            .delete()
            .eq('id', subprojectId);
        return e.toString();
      }
      await _retargetStoredAttachments(
        fromType: 'project',
        fromId: project.id,
        toType: 'subproject',
        toId: subprojectId,
      );
      final removed = await deleteProjectRow(project.id);
      if (removed != null) return removed;
    }
    return null;
  }

  /// Turns sub-projects into their own projects. Tasks move with them.
  /// The original sub-project row is marked Deleted.
  static Future<String?> promoteSubprojectsToProjects({
    required List<SubprojectRecord> subprojects,
    String? updaterStaffLookupKey,
  }) async {
    if (!_enabled) return 'Database not configured';
    if (subprojects.isEmpty) return 'Choose a sub-project.';
    for (final subproject in subprojects) {
      final created = await insertProjectRow(
        name: subproject.name,
        description: subproject.description,
        status: subproject.status,
        startDate: subproject.startDate,
        endDate: subproject.endDate,
        assignees: subproject.assigneeStaffUuids,
        picStaffUuids: subproject.picStaffUuids,
        creatorStaffLookupKey:
            subproject.createByStaffUuid ?? updaterStaffLookupKey,
      );
      if (created.error != null || created.projectId == null) {
        return created.error ?? 'Could not create the project.';
      }
      final projectId = created.projectId!;
      if (subproject.isPaused) {
        final pauseErr = await updateProjectRow(
          projectId: projectId,
          updatePauseStatus: true,
          pauseStatus: 'Paused',
          updateByStaffLookupKey: updaterStaffLookupKey,
        );
        if (pauseErr != null) return pauseErr;
      }
      try {
        await PostgrestClient.instance
            .from('task')
            .update({'project_id': projectId, 'subproject_id': null})
            .eq('subproject_id', subproject.id);
      } catch (e) {
        await deleteProjectRow(projectId);
        return e.toString();
      }
      await _retargetStoredAttachments(
        fromType: 'subproject',
        fromId: subproject.id,
        toType: 'project',
        toId: projectId,
      );
      try {
        await PostgrestClient.instance
            .from('subproject')
            .update({
              'status': 'Deleted',
              'update_date': HkTime.timestampForDb(),
            })
            .eq('id', subproject.id);
      } catch (e) {
        return e.toString();
      }
    }
    return null;
  }

  /// Copies a task under the same project or sub-project. The copy is Incomplete
  /// and not paused, even when the original is completed, paused, or deleted.
  static Future<String?> cloneTasks({
    required List<Task> tasks,
    String? creatorStaffLookupKey,
  }) async {
    if (!_enabled) return 'Database not configured';
    if (tasks.isEmpty) return 'Choose a task.';
    for (final task in tasks) {
      final slots = await assigneeSlotsForTask(task.assigneeIds);
      final created = await insertTaskTableRow(
        taskName: _clonedTitle(task.name),
        assignees: slots,
        priority: priorityToDisplayName(task.priority),
        complexity: task.complexity,
        startDate: task.startDate,
        dueDate: task.endDate,
        description: task.description,
        status: 'Incomplete',
        commencementStatus: task.commencementStatus,
        creatorStaffLookupKey: creatorStaffLookupKey ?? task.createByAssigneeKey,
        picStaffLookupKey: task.pic,
        changeDueReason: task.changeDueReason,
        commencementNote: task.commencementNote,
        projectId: task.projectId,
        subprojectId: task.subprojectId,
      );
      if (created.error != null || created.taskId == null) {
        return created.error ?? 'Could not clone ${task.name}.';
      }
    }
    return null;
  }

  /// Copies a sub-task under the same parent task. The copy is Incomplete
  /// and not paused.
  static Future<String?> cloneSubtasks({
    required List<SingularSubtask> subtasks,
    String? creatorStaffLookupKey,
  }) async {
    if (!_enabled) return 'Database not configured';
    if (subtasks.isEmpty) return 'Choose a sub-task.';
    for (final subtask in subtasks) {
      final created = await insertSubtaskRow(
        taskId: subtask.taskId,
        subtaskName: _clonedTitle(subtask.subtaskName),
        description: subtask.description,
        priorityDisplay: priorityToDisplayName(subtask.priority),
        complexity: subtask.complexity ?? '',
        startDate: subtask.startDate,
        dueDate: subtask.dueDate,
        assigneeStaffUuids: subtask.assigneeIds,
        picStaffUuid: subtask.pic ?? '',
        creatorStaffLookupKey:
            creatorStaffLookupKey ?? subtask.createByStaffId,
        changeDueReason: subtask.changeDueReason,
        commencementNote: subtask.commencementNote,
        status: 'Incomplete',
        commencementStatus: subtask.commencementStatus,
        pauseStatus: 'Not Paused',
      );
      if (created.error != null || created.subtaskId == null) {
        return created.error ?? 'Could not clone ${subtask.subtaskName}.';
      }
    }
    return null;
  }

  /// Turns tasks that have no sub-tasks into sub-tasks of [parentTaskId].
  /// The original task row is marked Deleted. Comments stay on the old row.
  static Future<String?> convertTasksToSubtasks({
    required List<Task> tasks,
    required String parentTaskId,
    String? updaterStaffLookupKey,
  }) async {
    if (!_enabled) return 'Database not configured';
    final parentId = parentTaskId.trim();
    if (parentId.isEmpty) return 'Choose a parent task.';
    if (tasks.isEmpty) return 'Choose a task.';
    for (final task in tasks) {
      if (task.id.trim() == parentId) {
        return 'A task cannot become a sub-task of itself.';
      }
      if (await _taskHasActiveSubtasks(task.id)) {
        return '${_workItemName(task.name)} has sub-tasks. Move or detach those sub-tasks before turning it into a sub-task.';
      }
      final created = await insertSubtaskRow(
        taskId: parentId,
        subtaskName: task.name,
        description: task.description,
        priorityDisplay: priorityToDisplayName(task.priority),
        complexity: task.complexity ?? '',
        startDate: task.startDate,
        dueDate: task.endDate,
        assigneeStaffUuids: task.assigneeIds,
        picStaffUuid: task.pic ?? '',
        creatorStaffLookupKey: task.createByAssigneeKey ?? updaterStaffLookupKey,
        changeDueReason: task.changeDueReason,
        commencementNote: task.commencementNote,
        status: _keptWorkStatus(task.dbStatus),
        commencementStatus: task.commencementStatus,
        pauseStatus: task.isPaused ? 'Paused' : 'Not Paused',
      );
      if (created.error != null || created.subtaskId == null) {
        return created.error ?? 'Could not create the sub-task.';
      }
      final subtaskId = created.subtaskId!;
      final workflowError = await _copySubtaskWorkflow(
        subtaskId: subtaskId,
        submission: task.submission,
        completionDate: task.completionDate,
        updaterStaffLookupKey: updaterStaffLookupKey,
      );
      if (workflowError != null) {
        await markSubtaskDeleted(subtaskId: subtaskId);
        return workflowError;
      }
      await _retargetStoredAttachments(
        fromType: 'task',
        fromId: task.id,
        toType: 'subtask',
        toId: subtaskId,
      );
      await _retargetInlineEntity(
        fromType: 'task_description',
        fromId: task.id,
        toType: 'subtask_description',
        toId: subtaskId,
      );
      final removed = await _markTaskRowDeleted(task.id);
      if (removed != null) return removed;
    }
    return null;
  }

  /// Turns sub-tasks into tasks under the same project or sub-project as
  /// their parent task. The original sub-task row is marked Deleted.
  static Future<String?> promoteSubtasksToTasks({
    required List<SingularSubtask> subtasks,
    String? updaterStaffLookupKey,
  }) async {
    if (!_enabled) return 'Database not configured';
    if (subtasks.isEmpty) return 'Choose a sub-task.';
    for (final subtask in subtasks) {
      final parent = await PostgrestClient.instance
          .from('task')
          .select('project_id,subproject_id')
          .eq('id', subtask.taskId)
          .maybeSingle();
      final projectId = parent?['project_id']?.toString();
      final subprojectId = parent?['subproject_id']?.toString();
      final slots = await assigneeSlotsForTask(subtask.assigneeIds);
      final created = await insertTaskTableRow(
        taskName: subtask.subtaskName,
        assignees: slots,
        priority: priorityToDisplayName(subtask.priority),
        complexity: subtask.complexity,
        startDate: subtask.startDate,
        dueDate: subtask.dueDate,
        description: subtask.description,
        status: _keptWorkStatus(subtask.status),
        commencementStatus: subtask.commencementStatus,
        creatorStaffLookupKey:
            subtask.createByStaffId ?? updaterStaffLookupKey,
        picStaffLookupKey: subtask.pic,
        changeDueReason: subtask.changeDueReason,
        commencementNote: subtask.commencementNote,
        projectId: projectId,
        subprojectId: subprojectId,
      );
      if (created.error != null || created.taskId == null) {
        return created.error ?? 'Could not create the task.';
      }
      final taskId = created.taskId!;
      if (subtask.isPaused) {
        final pauseErr = await updateSingularTaskRow(
          taskId: taskId,
          updatePauseStatus: true,
          pauseStatus: 'Paused',
          updateByStaffLookupKey: updaterStaffLookupKey,
        );
        if (pauseErr != null) {
          await _markTaskRowDeleted(taskId);
          return pauseErr;
        }
      }
      final workflowError = await _copyTaskWorkflow(
        taskId: taskId,
        submission: subtask.submission,
        completionDate: subtask.completionDate,
        updaterStaffLookupKey: updaterStaffLookupKey,
      );
      if (workflowError != null) {
        await _markTaskRowDeleted(taskId);
        return workflowError;
      }
      await _retargetStoredAttachments(
        fromType: 'subtask',
        fromId: subtask.id,
        toType: 'task',
        toId: taskId,
      );
      await _retargetInlineEntity(
        fromType: 'subtask_description',
        fromId: subtask.id,
        toType: 'task_description',
        toId: taskId,
      );
      final removed = await markSubtaskDeleted(
        subtaskId: subtask.id,
        updaterStaffLookupKey: updaterStaffLookupKey,
      );
      if (removed != null) return removed;
      invalidateSubtasksCacheForTask(subtask.taskId);
    }
    return null;
  }

  /// Moves tasks onto a project, or onto a sub-project. Sub-tasks stay on the task.
  static Future<String?> moveTasksUnder({
    required List<Task> tasks,
    String? projectId,
    String? subprojectId,
    String? updaterStaffLookupKey,
  }) async {
    if (!_enabled) return 'Database not configured';
    if (tasks.isEmpty) return 'Choose a task.';
    final subId = subprojectId?.trim() ?? '';
    var parentProjectId = projectId?.trim() ?? '';
    if (subId.isNotEmpty) {
      final row = await PostgrestClient.instance
          .from('subproject')
          .select('project_id')
          .eq('id', subId)
          .maybeSingle();
      parentProjectId = row?['project_id']?.toString().trim() ?? '';
      if (parentProjectId.isEmpty) return 'That sub-project has no project.';
    }
    if (parentProjectId.isEmpty) return 'Choose a project or sub-project.';
    var moved = 0;
    for (final task in tasks) {
      final sameProject = (task.projectId ?? '') == parentProjectId;
      final sameSub = (task.subprojectId ?? '') == subId;
      if (sameProject && sameSub) continue;
      final error = await updateSingularTaskRow(
        taskId: task.id,
        projectId: parentProjectId,
        subprojectId: subId.isEmpty ? null : subId,
        clearSubprojectId: subId.isEmpty,
        updateByStaffLookupKey: updaterStaffLookupKey,
      );
      if (error != null) return error;
      moved++;
    }
    if (moved == 0) {
      return 'Those tasks are already under that place.';
    }
    return null;
  }

  /// Moves sub-projects onto another project. Their tasks move with them.
  static Future<String?> moveSubprojectsUnderProject({
    required List<SubprojectRecord> subprojects,
    required String parentProjectId,
    String? updaterStaffLookupKey,
  }) async {
    if (!_enabled) return 'Database not configured';
    final parentId = parentProjectId.trim();
    if (parentId.isEmpty) return 'Choose a project.';
    if (subprojects.isEmpty) return 'Choose a sub-project.';
    for (final subproject in subprojects) {
      if (subproject.projectId == parentId) {
        return '${_workItemName(subproject.name)} is already under that project.';
      }
      try {
        final map = <String, dynamic>{
          'project_id': parentId,
          'update_date': HkTime.timestampForDb(),
        };
        final lookup = updaterStaffLookupKey?.trim();
        if (lookup != null && lookup.isNotEmpty) {
          final staffId = await _staffRowIdForAssigneeKey(lookup);
          if (staffId != null && staffId.isNotEmpty) {
            map['update_by'] = staffId;
          }
        }
        await PostgrestClient.instance
            .from('subproject')
            .update(map)
            .eq('id', subproject.id);
        await PostgrestClient.instance
            .from('task')
            .update({'project_id': parentId})
            .eq('subproject_id', subproject.id);
      } catch (e) {
        try {
          await PostgrestClient.instance
              .from('subproject')
              .update({'project_id': subproject.projectId})
              .eq('id', subproject.id);
        } catch (_) {}
        return e.toString();
      }
    }
    return null;
  }

  /// Moves sub-tasks onto another task.
  static Future<String?> moveSubtasksUnderTask({
    required List<SingularSubtask> subtasks,
    required String parentTaskId,
    String? updaterStaffLookupKey,
  }) async {
    if (!_enabled) return 'Database not configured';
    final parentId = parentTaskId.trim();
    if (parentId.isEmpty) return 'Choose a task.';
    if (subtasks.isEmpty) return 'Choose a sub-task.';
    final lookup = updaterStaffLookupKey?.trim();
    String? staffId;
    if (lookup != null && lookup.isNotEmpty) {
      staffId = await _staffRowIdForAssigneeKey(lookup);
    }
    var moved = 0;
    for (final subtask in subtasks) {
      if (subtask.taskId == parentId) continue;
      final map = <String, dynamic>{
        'task_id': parentId,
        'update_date': HkTime.timestampForDb(),
      };
      if (staffId != null && staffId.isNotEmpty) {
        map['update_by'] = staffId;
      }
      try {
        await PostgrestClient.instance
            .from('subtask')
            .update(map)
            .eq('id', subtask.id);
      } catch (e) {
        return e.toString();
      }
      invalidateSubtasksCacheForTask(subtask.taskId);
      moved++;
    }
    if (moved == 0) {
      return 'Those sub-tasks are already under that task.';
    }
    invalidateSubtasksCacheForTask(parentId);
    return null;
  }

  static String _clonedTitle(String raw) {
    final name = raw.trim();
    final base = name.isEmpty ? '(Unnamed)' : name;
    if (base.endsWith(' (clone)') || base.endsWith(' (cloned)')) return base;
    return '$base (cloned)';
  }

  static String _workItemName(String raw) {
    final name = raw.trim();
    return name.isEmpty ? '(Unnamed)' : name;
  }

  static String _keptWorkStatus(String? raw) {
    final status = raw?.trim() ?? '';
    if (status.isEmpty || _isDeletedStatusValue(status)) return 'Incomplete';
    return status;
  }

  static Future<bool> _taskHasActiveSubtasks(String taskId) async {
    final id = taskId.trim();
    if (id.isEmpty) return false;
    final res = await PostgrestClient.instance
        .from('subtask')
        .select('id,status')
        .eq('task_id', id);
    for (final raw in (res as List)) {
      final status = (raw as Map)['status']?.toString();
      if (!_isDeletedStatusValue(status)) return true;
    }
    return false;
  }

  static Future<String?> _markTaskRowDeleted(String taskId) async {
    try {
      await PostgrestClient.instance.from('task').update({
        'status': 'Deleted',
        'update_date': HkTime.timestampForDb(),
      }).eq('id', taskId);
      return null;
    } catch (e) {
      return e.toString();
    }
  }

  static Future<String?> _copySubtaskWorkflow({
    required String subtaskId,
    String? submission,
    DateTime? completionDate,
    String? updaterStaffLookupKey,
  }) async {
    final submissionText = submission?.trim() ?? '';
    if (submissionText.isEmpty && completionDate == null) return null;
    return updateSubtaskRow(
      subtaskId: subtaskId,
      submission: submissionText.isEmpty ? null : submissionText,
      completionDateAt: completionDate,
      updaterStaffLookupKey: updaterStaffLookupKey,
    );
  }

  static Future<String?> _copyTaskWorkflow({
    required String taskId,
    String? submission,
    DateTime? completionDate,
    String? updaterStaffLookupKey,
  }) async {
    final submissionText = submission?.trim() ?? '';
    if (submissionText.isEmpty && completionDate == null) return null;
    return updateSingularTaskRow(
      taskId: taskId,
      submission: submissionText.isEmpty ? null : submissionText,
      completionDateAt: completionDate,
      updateByStaffLookupKey: updaterStaffLookupKey,
    );
  }

  static Future<void> _retargetInlineEntity({
    required String fromType,
    required String fromId,
    required String toType,
    required String toId,
  }) async {
    try {
      await PostgrestClient.instance
          .from('inline_attachment')
          .update({'entity_type': toType, 'entity_id': toId})
          .eq('entity_type', fromType)
          .eq('entity_id', fromId);
    } catch (e) {
      debugPrint('_retargetInlineEntity $fromType: $e');
    }
  }

  static Future<void> _retargetStoredAttachments({
    required String fromType,
    required String fromId,
    required String toType,
    required String toId,
  }) async {
    final db = PostgrestClient.instance;
    for (final table in ['file_attachment', 'url_attachment']) {
      try {
        await db
            .from(table)
            .update({'entity_type': toType, 'entity_id': toId})
            .eq('entity_type', fromType)
            .eq('entity_id', fromId);
      } catch (e) {
        debugPrint('_retargetStoredAttachments $table: $e');
      }
    }
  }

  /// DB stores `Yes` / `No` for singular task/subtask overdue flags.
  static String _overdueYnFromRow(dynamic v) {
    final s = v?.toString().trim() ?? '';
    if (s == 'Yes' || s == 'No') return s;
    return 'No';
  }

  static int _percentFromRow(dynamic v) {
    if (v is int) return v.clamp(0, 100);
    if (v is num) return v.round().clamp(0, 100);
    return (int.tryParse(v?.toString().trim() ?? '') ?? 0).clamp(0, 100);
  }

  static bool _boolFromRow(dynamic v) {
    if (v is bool) return v;
    if (v == 1) return true;
    final s = v?.toString().trim().toLowerCase();
    return s == 'true' || s == 't' || s == 'yes' || s == '1';
  }

  static String? _nullableTrimmedString(dynamic v) {
    final s = v?.toString().trim() ?? '';
    if (s.isEmpty) return null;
    return s;
  }

  /// Pic/creator workflow values are typically `Pending` / `Submitted` / `Accepted` / `Returned`
  /// (any casing). Accepts String, enum-style JSON maps, and other dynamic SQL/PostgREST shapes
  /// so sub-task rows are not dropped by a failed `as String?` in [_singularSubtaskFromRow].
  static String? _submissionFromRow(dynamic v) {
    if (v == null) return null;
    if (v is String) {
      final s = v.trim();
      return s.isEmpty ? null : s;
    }
    if (v is Map) {
      final dynamic inner = v['value'] ?? v['Value'] ?? v['name'] ?? v['label'];
      if (inner != null) {
        final s = inner.toString().trim();
        if (s.isNotEmpty) return s;
      }
    }
    final s = v.toString().trim();
    if (s.isEmpty) return null;
    return s;
  }

  static bool _looksLikeUuid(String s) {
    final t = s.trim();
    return RegExp(
      r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
    ).hasMatch(t);
  }

  /// Staff `id` (uuid) → `staff.app_id` for assignee/creator matching on project rows.
  static Future<Map<String, String>> fetchStaffUuidToAppIdMap() async {
    final m = await _loadMaps();
    return m?.staffUuidToAppId ?? {};
  }

  static Future<
    ({
      Map<String, String> teamUuidToAppId,
      Map<String, String> staffUuidToAppId,
      Map<String, String> staffUuidToName,
    })?
  >
  _loadMaps() async {
    if (!_enabled) return null;
    final db = PostgrestClient.instance;
    final teamsRes = await db.from('team').select('id, team_id');
    final teamUuidToAppId = <String, String>{};
    for (final row in (teamsRes as List)) {
      final id = row['id'] as String?;
      final teamId = row['team_id'] as String?;
      if (id != null && teamId != null && teamId.isNotEmpty) {
        teamUuidToAppId[id] = teamId;
      }
    }
    final staffRes = await db.from('staff').select('id, app_id, name');
    final staffUuidToAppId = <String, String>{};
    final staffUuidToName = <String, String>{};
    for (final row in (staffRes as List)) {
      final id = row['id'] as String;
      staffUuidToName[id] = row['name'] as String? ?? id;
      final appId = row['app_id'] as String?;
      if (appId != null && appId.isNotEmpty) {
        staffUuidToAppId[id] = appId;
      }
    }
    return (
      teamUuidToAppId: teamUuidToAppId,
      staffUuidToAppId: staffUuidToAppId,
      staffUuidToName: staffUuidToName,
    );
  }

  /// Loads teams + staff for the assignee picker.
  ///
  /// Works with migration schema (`teams` + `team_members`) and legacy cloud
  /// schema (`team` + `staff.team_id`). Staff is loaded first so a missing
  /// legacy `team` table cannot empty the whole picker.
  static Future<StaffAssigneePickerData> fetchStaffAssigneePickerData() async {
    if (!_enabled) {
      throw StateError('Database not configured');
    }
    final db = PostgrestClient.instance;

    List<Map<String, dynamic>> staffRaw;
    var staffHasTeamIdColumn = true;
    try {
      final res = await db
          .from('staff')
          .select('id, app_id, name, team_id, director_or_above')
          .order('name');
      staffRaw = [
        for (final raw in (res as List)) Map<String, dynamic>.from(raw as Map),
      ];
    } catch (e) {
      staffHasTeamIdColumn = false;
      debugPrint(
        'fetchStaffAssigneePickerData: staff.team_id unavailable, retrying: $e',
      );
      final res = await db
          .from('staff')
          .select('id, app_id, name, director_or_above')
          .order('name');
      staffRaw = [
        for (final raw in (res as List)) Map<String, dynamic>.from(raw as Map),
      ];
    }

    final offices = <OfficeOptionRow>[];
    final officeIds = <String>{};
    final bossByOfficeId = <String, String>{};
    final teamOfficeByTeamId = <String, String>{};
    final teams = <TeamOptionRow>[];
    final teamUuidToBusinessId = <String, String>{};
    final legacyTeamUuidToBusinessId = <String, String>{};

    void addOffice(Map<String, dynamic> m) {
      final officeId = m['office_id']?.toString().trim() ?? '';
      if (officeId.isEmpty || officeIds.contains(officeId)) return;
      final name = m['office_name']?.toString().trim();
      final boss = m['boss_office_id']?.toString().trim();
      if (boss != null && boss.isNotEmpty) {
        bossByOfficeId[officeId.toLowerCase()] = boss;
      }
      offices.add(
        OfficeOptionRow(
          officeId: officeId,
          officeName: name != null && name.isNotEmpty ? name : officeId,
          bossOfficeId: boss != null && boss.isNotEmpty ? boss : null,
        ),
      );
      officeIds.add(officeId);
    }

    try {
      final res = await db
          .from('office')
          .select('office_id, office_name, boss_office_id')
          .order('office_name');
      for (final raw in (res as List)) {
        addOffice(Map<String, dynamic>.from(raw as Map));
      }
    } catch (e) {
      debugPrint(
        'fetchStaffAssigneePickerData: office.boss_office_id unavailable, retrying: $e',
      );
      try {
        final res = await db
            .from('office')
            .select('office_id, office_name')
            .order('office_name');
        for (final raw in (res as List)) {
          addOffice(Map<String, dynamic>.from(raw as Map));
        }
      } catch (retryError) {
        debugPrint('fetchStaffAssigneePickerData: office table: $retryError');
      }
    }

    try {
      final res = await db
          .from('teams')
          .select('id, app_id, name')
          .order('name');
      for (final raw in (res as List)) {
        final m = Map<String, dynamic>.from(raw as Map);
        final uuid = m['id']?.toString().trim() ?? '';
        final appId = m['app_id']?.toString().trim() ?? '';
        if (appId.isEmpty) continue;
        final name = m['name']?.toString().trim();
        teams.add(
          TeamOptionRow(
            teamId: appId,
            teamName: name != null && name.isNotEmpty ? name : appId,
          ),
        );
        if (uuid.isNotEmpty) teamUuidToBusinessId[uuid] = appId;
      }
    } catch (e) {
      debugPrint('fetchStaffAssigneePickerData: teams table: $e');
    }

    try {
      final res = await db
          .from('team')
          .select('team_id, team_name, office_id')
          .order('team_name');
      for (final raw in (res as List)) {
        final m = Map<String, dynamic>.from(raw as Map);
        final tid = m['team_id']?.toString().trim() ?? '';
        if (tid.isEmpty) continue;
        final officeId = m['office_id']?.toString().trim();
        if (officeId != null && officeId.isNotEmpty) {
          teamOfficeByTeamId[tid] = officeId;
          if (!officeIds.contains(officeId)) {
            offices.add(
              OfficeOptionRow(officeId: officeId, officeName: officeId),
            );
            officeIds.add(officeId);
          }
        }
        if (teams.any((t) => t.teamId == tid)) continue;
        final name = m['team_name']?.toString().trim();
        teams.add(
          TeamOptionRow(
            teamId: tid,
            teamName: name != null && name.isNotEmpty ? name : tid,
            officeId: officeId != null && officeId.isNotEmpty ? officeId : null,
          ),
        );
      }
    } catch (e) {
      debugPrint(
        'fetchStaffAssigneePickerData: team.office_id unavailable, retrying: $e',
      );
      try {
        final res = await db
            .from('team')
            .select('team_id, team_name')
            .order('team_name');
        for (final raw in (res as List)) {
          final m = Map<String, dynamic>.from(raw as Map);
          final tid = m['team_id']?.toString().trim() ?? '';
          if (tid.isEmpty) continue;
          if (teams.any((t) => t.teamId == tid)) continue;
          final name = m['team_name']?.toString().trim();
          teams.add(
            TeamOptionRow(
              teamId: tid,
              teamName: name != null && name.isNotEmpty ? name : tid,
            ),
          );
        }
      } catch (retryError) {
        debugPrint(
          'fetchStaffAssigneePickerData: legacy team table: $retryError',
        );
      }
    }

    try {
      final res = await db.from('team').select('id, team_id');
      for (final raw in (res as List)) {
        final m = Map<String, dynamic>.from(raw as Map);
        final uuid = m['id']?.toString().trim() ?? '';
        final biz = m['team_id']?.toString().trim() ?? '';
        if (uuid.isNotEmpty && biz.isNotEmpty) {
          legacyTeamUuidToBusinessId[uuid] = biz;
        }
      }
    } catch (_) {
      // Optional legacy uuid map.
    }

    final staffUuidToTeamBusinessId = <String, String>{};
    try {
      final res = await db.from('team_members').select('team_id, staff_id');
      for (final raw in (res as List)) {
        final m = Map<String, dynamic>.from(raw as Map);
        final staffUuid = m['staff_id']?.toString().trim() ?? '';
        final teamUuid = m['team_id']?.toString().trim() ?? '';
        if (staffUuid.isEmpty || teamUuid.isEmpty) continue;
        final biz =
            teamUuidToBusinessId[teamUuid] ??
            legacyTeamUuidToBusinessId[teamUuid] ??
            teamUuid;
        staffUuidToTeamBusinessId[staffUuid] = biz;
      }
    } catch (e) {
      debugPrint('fetchStaffAssigneePickerData: team_members: $e');
    }

    final staff = <StaffForAssignment>[];
    for (final m in staffRaw) {
      final appId = m['app_id'] as String?;
      final id = m['id']?.toString() ?? '';
      final assigneeId = (appId != null && appId.isNotEmpty) ? appId : id;
      if (assigneeId.isEmpty) continue;
      final name = m['name'] as String? ?? assigneeId;

      String? teamId;
      if (staffHasTeamIdColumn) {
        final rawTeam = m['team_id']?.toString().trim();
        if (rawTeam != null && rawTeam.isNotEmpty) {
          teamId = _looksLikeUuid(rawTeam)
              ? (legacyTeamUuidToBusinessId[rawTeam] ??
                    teamUuidToBusinessId[rawTeam] ??
                    rawTeam)
              : rawTeam;
        }
      }
      teamId ??= staffUuidToTeamBusinessId[id];
      final officeId = teamId == null ? null : teamOfficeByTeamId[teamId];
      final bossOfficeId = officeId == null
          ? null
          : bossByOfficeId[officeId.toLowerCase()];

      staff.add(
        StaffForAssignment(
          assigneeId: assigneeId,
          name: name,
          staffUuid: id.isNotEmpty ? id : null,
          teamId: teamId,
          officeId: officeId,
          bossOfficeId: bossOfficeId,
          directorOrAbove: m['director_or_above'] == true,
        ),
      );
    }

    if (staff.isEmpty) {
      throw StateError('No staff rows available for assignee picker');
    }

    if (teams.isEmpty) {
      final inferred =
          staff
              .map((s) => s.teamId)
              .whereType<String>()
              .where((t) => t.trim().isNotEmpty)
              .toSet()
            ..removeWhere((t) => _looksLikeUuid(t));
      for (final tid in inferred) {
        teams.add(TeamOptionRow(teamId: tid, teamName: tid));
      }
    }

    if (offices.isEmpty) {
      final inferred = teams
          .map((t) => t.officeId)
          .whereType<String>()
          .where((o) => o.trim().isNotEmpty)
          .toSet();
      for (final oid in inferred) {
        offices.add(OfficeOptionRow(officeId: oid, officeName: oid));
      }
    }

    offices.sort((a, b) => a.officeName.compareTo(b.officeName));
    teams.sort((a, b) => a.teamName.compareTo(b.teamName));
    return StaffAssigneePickerData(
      offices: offices,
      teams: teams,
      staff: staff,
    );
  }

  /// Keeps assignee choices inside the signed-in person's vice-president group.
  ///
  /// The group is [StaffForAssignment.bossOfficeId], copied from that person's
  /// office. A blank value only matches other blank values. Staff with
  /// `director_or_above` stay in the list for every viewer, and their office
  /// and team stay with them. Offices and teams that have no remaining staff
  /// are dropped with them.
  static StaffAssigneePickerData scopeAssigneePickerToSameBossOffice(
    StaffAssigneePickerData data, {
    required String? viewerAppId,
    required String? viewerStaffUuid,
  }) {
    bool sameKey(String? left, String? right) {
      final a = left?.trim().toLowerCase() ?? '';
      final b = right?.trim().toLowerCase() ?? '';
      return a.isNotEmpty && a == b;
    }

    StaffForAssignment? viewer;
    for (final person in data.staff) {
      if (sameKey(person.assigneeId, viewerAppId) ||
          sameKey(person.staffUuid, viewerAppId) ||
          sameKey(person.assigneeId, viewerStaffUuid) ||
          sameKey(person.staffUuid, viewerStaffUuid)) {
        viewer = person;
        break;
      }
    }
    if (viewer == null) {
      return const StaffAssigneePickerData(
        offices: [],
        teams: [],
        staff: [],
      );
    }
    final boss = viewer.bossOfficeId?.trim().toLowerCase() ?? '';
    final staff = [
      for (final person in data.staff)
        if (person.directorOrAbove ||
            (person.bossOfficeId?.trim().toLowerCase() ?? '') == boss)
          person,
    ];
    final teamIds = <String>{
      for (final person in staff)
        if ((person.teamId ?? '').trim().isNotEmpty) person.teamId!.trim(),
    };
    final teams = [
      for (final team in data.teams)
        if (teamIds.contains(team.teamId)) team,
    ];
    final officeIds = <String>{
      for (final team in teams)
        if ((team.officeId ?? '').trim().isNotEmpty) team.officeId!.trim(),
      for (final person in staff)
        if ((person.officeId ?? '').trim().isNotEmpty) person.officeId!.trim(),
    };
    final offices = [
      for (final office in data.offices)
        if (officeIds.contains(office.officeId)) office,
    ];
    return StaffAssigneePickerData(
      offices: offices,
      teams: teams,
      staff: staff,
    );
  }

  /// Teams for the Tasks tab "Filter by team". [Team.id] is business team key (`teams.app_id`).
  static Future<List<Team>> fetchTeamsForFilter() async {
    if (!_enabled) return [];
    try {
      final picker = await fetchStaffAssigneePickerData();
      return [
        for (final row in picker.teams)
          Team(
            id: row.teamId,
            name: row.teamName,
          ),
      ];
    } catch (e, st) {
      debugPrint('fetchTeamsForFilter: $e\n$st');
      return [];
    }
  }

  /// Lookup keys ( `staff.app_id` or `staff.id` UUID ) → `staff.team_id` for team filtering.
  static Future<Map<String, String>> fetchStaffAppIdToTeamIdMap() async {
    if (!_enabled) return {};
    try {
      final res = await PostgrestClient.instance
          .from('staff')
          .select('id, app_id, team_id');
      final map = <String, String>{};
      for (final raw in (res as List)) {
        final m = Map<String, dynamic>.from(raw as Map);
        final pk = m['id']?.toString().trim() ?? '';
        final aid = m['app_id']?.toString().trim() ?? '';
        final tid = m['team_id']?.toString().trim() ?? '';
        if (tid.isEmpty) continue;
        if (aid.isNotEmpty) map[aid] = tid;
        if (pk.isNotEmpty) map[pk] = tid;
      }
      return map;
    } catch (e, st) {
      debugPrint('fetchStaffAppIdToTeamIdMap: $e\n$st');
      return {};
    }
  }

  /// Staff rows for assignee name resolution (e.g. "Filter by team member").
  static Future<List<Assignee>> fetchStaffAssignees() async {
    if (!_enabled) return [];
    try {
      final res = await PostgrestClient.instance
          .from('staff')
          .select('app_id, name')
          .order('name');
      final out = <Assignee>[];
      for (final raw in (res as List)) {
        final m = Map<String, dynamic>.from(raw as Map);
        final id = m['app_id']?.toString().trim() ?? '';
        if (id.isEmpty) continue;
        out.add(Assignee(id: id, name: m['name'] as String? ?? id));
      }
      return out;
    } catch (e, st) {
      debugPrint('fetchStaffAssignees: $e\n$st');
      return [];
    }
  }

  /// `staff.id` (uuid) for each `staff.app_id` in [appIds].
  static Future<List<String>> fetchStaffRowIdsForAppIds(
    List<String> appIds,
  ) async {
    if (!_enabled) return [];
    final ids = appIds.map((e) => e.trim()).where((e) => e.isNotEmpty).toList();
    if (ids.isEmpty) return [];
    try {
      final res = await PostgrestClient.instance
          .from('staff')
          .select('id')
          .inFilter('app_id', ids);
      final out = <String>[];
      for (final row in (res as List)) {
        final id = (row as Map)['id']?.toString().trim();
        if (id != null && id.isNotEmpty) out.add(id);
      }
      return out;
    } catch (e, st) {
      debugPrint('fetchStaffRowIdsForAppIds: $e\n$st');
      return [];
    }
  }

  /// Fills missing `staff.id` uuids (supervisor + subordinates) for scoped fetch.
  static Future<TaskFetchVisibility?> enrichTaskFetchVisibility(
    TaskFetchVisibility? visibility,
  ) async {
    if (visibility == null || !visibility.isConfigured) return visibility;

    var supUuid = visibility.supervisorStaffUuid?.trim();
    if (supUuid == null || supUuid.isEmpty) {
      final app = visibility.supervisorStaffAppId?.trim();
      if (app != null && app.isNotEmpty) {
        supUuid = await _staffRowIdForAssigneeKey(app);
      }
    }

    var subUuids = List<String>.from(visibility.subordinateStaffUuids);
    if (visibility.subordinateStaffAppIds.isNotEmpty) {
      final resolved = await fetchStaffRowIdsForAppIds(
        visibility.subordinateStaffAppIds,
      );
      final merged = <String>{
        ...subUuids.map((e) => e.trim()).where((e) => e.isNotEmpty),
        ...resolved,
      };
      subUuids = merged.toList();
    }

    return TaskFetchVisibility(
      supervisorStaffAppId: visibility.supervisorStaffAppId,
      supervisorStaffUuid: supUuid,
      subordinateStaffAppIds: visibility.subordinateStaffAppIds,
      subordinateStaffUuids: subUuids,
    );
  }

  /// Parent `task_id`s where [visibility] matches `subtask` PIC or assignee slots.
  static Future<Set<String>> _taskIdsAssignedOnSubtasks(
    PostgrestClient db,
    TaskFetchVisibility visibility,
  ) async {
    final keys = visibility.lookupKeys.toList();
    if (keys.isEmpty) return {};

    final ids = <String>{};
    void absorb(dynamic res) {
      for (final raw in (res as List)) {
        final id = (raw as Map)['task_id']?.toString().trim();
        if (id != null && id.isNotEmpty) ids.add(id);
      }
    }

    Future<void> runQuery(
      String label,
      Future<dynamic> Function() query,
    ) async {
      try {
        absorb(await query());
      } catch (e, st) {
        debugPrint('_taskIdsAssignedOnSubtasks ($label): $e\n$st');
      }
    }

    final futures = <Future<void>>[
      runQuery(
        'pic',
        () => db.from('subtask').select('task_id').inFilter('pic', keys),
      ),
    ];
    for (var i = 1; i <= taskAssigneeSlotCount; i++) {
      final col = 'assignee_${i.toString().padLeft(2, '0')}';
      futures.add(
        runQuery(
          col,
          () => db.from('subtask').select('task_id').inFilter(col, keys),
        ),
      );
    }
    await Future.wait(futures);
    return ids;
  }

  /// Merges singular `task` rows visible to [visibility] (creator, assignee,
  /// or parent of a sub-task they are assigned to / PIC of).
  static Future<({List<Map<String, dynamic>> rows, Set<String> viaSubtask})>
  _fetchSingularTaskRowsForVisibility(
    PostgrestClient db,
    TaskFetchVisibility visibility,
  ) async {
    final assigneeUuids = visibility.staffUuidsForAssigneeFilter.toList();
    final createByKeys = visibility.staffKeysForCreateByFilter.toList();
    if (assigneeUuids.isEmpty && createByKeys.isEmpty) {
      return (rows: <Map<String, dynamic>>[], viaSubtask: <String>{});
    }

    final byId = <String, Map<String, dynamic>>{};

    void absorb(dynamic res) {
      for (final raw in (res as List)) {
        final row = Map<String, dynamic>.from(raw as Map);
        final id = row['id']?.toString() ?? row['task_id']?.toString();
        if (id != null && id.isNotEmpty) byId[id] = row;
      }
    }

    Future<void> runQuery(
      String label,
      Future<dynamic> Function() query,
    ) async {
      try {
        absorb(await query());
      } catch (e, st) {
        debugPrint('_fetchSingularTaskRowsForVisibility ($label): $e\n$st');
      }
    }

    final futures = <Future<void>>[];

    if (createByKeys.isNotEmpty) {
      futures.add(
        runQuery(
          'create_by',
          () => db.from('task').select().inFilter('create_by', createByKeys),
        ),
      );
    }

    if (assigneeUuids.isNotEmpty) {
      for (var i = 1; i <= taskAssigneeSlotCount; i++) {
        final col = 'assignee_${i.toString().padLeft(2, '0')}';
        futures.add(
          runQuery(
            col,
            () => db.from('task').select().inFilter(col, assigneeUuids),
          ),
        );
      }
    }

    await Future.wait(futures);

    final viaSubtask = await _taskIdsAssignedOnSubtasks(db, visibility);
    final missing = viaSubtask.where((id) => !byId.containsKey(id)).toList();
    const chunkSize = 80;
    for (var i = 0; i < missing.length; i += chunkSize) {
      final chunk = missing.sublist(i, min(i + chunkSize, missing.length));
      await runQuery(
        'subtask_parent_tasks',
        () => db.from('task').select().inFilter('id', chunk),
      );
    }

    final rows = byId.values.toList();
    rows.sort((a, b) {
      final ad = _parseDateTime(a['created_at'] ?? a['create_date']);
      final bd = _parseDateTime(b['created_at'] ?? b['create_date']);
      return bd.compareTo(ad);
    });
    debugPrint(
      '_fetchSingularTaskRowsForVisibility: ${rows.length} tasks '
      '(create_by keys=${createByKeys.length}, assignee uuids=${assigneeUuids.length}, '
      'via subtask=${viaSubtask.length})',
    );
    return (rows: rows, viaSubtask: viaSubtask);
  }

  /// `staff.id` (lower case) → the role that person would have after sign-in.
  /// A super admin grant wins, then office admin, then performance admin.
  static Future<Map<String, StaffAdminGrantView>>
  fetchStaffAdminRoleByStaffId() async {
    if (!_enabled) return {};
    final db = PostgrestClient.instance;
    final res = await db.from('staff_admin').select('staff_id, role, office_id');
    final rows = <String, List<({String role, String officeId})>>{};
    for (final raw in (res as List)) {
      if (raw is! Map) continue;
      final id = raw['staff_id']?.toString().trim().toLowerCase();
      final role = raw['role']?.toString().trim();
      if (id == null || id.isEmpty || role == null || role.isEmpty) continue;
      rows.putIfAbsent(id, () => []).add((
        role: role,
        officeId: raw['office_id']?.toString().trim() ?? '',
      ));
    }
    final map = <String, StaffAdminGrantView>{};
    for (final entry in rows.entries) {
      final grants = entry.value;
      if (grants.any((g) => g.role == 'super_admin')) {
        map[entry.key] = const StaffAdminGrantView(
          role: 'super_admin',
          officeIds: [],
        );
        continue;
      }
      final officeIds = [
        for (final g in grants)
          if (g.role == 'office_admin' && g.officeId.isNotEmpty) g.officeId,
      ];
      if (officeIds.isNotEmpty) {
        map[entry.key] = StaffAdminGrantView(
          role: 'office_admin',
          officeIds: officeIds,
        );
        continue;
      }
      final performanceIds = [
        for (final g in grants)
          if (g.role == 'performance_admin' && g.officeId.isNotEmpty)
            g.officeId,
      ];
      if (performanceIds.isNotEmpty) {
        map[entry.key] = StaffAdminGrantView(
          role: 'performance_admin',
          officeIds: performanceIds,
        );
      }
    }
    return map;
  }

  /// Subordinates of [supervisorAppId]: stored `subordinate` rows, plus every
  /// other staff member in an office where this person is `office_admin` or
  /// `performance_admin`.
  static Future<List<String>> fetchSubordinateAppIdsForSupervisor(
    String supervisorAppId,
  ) async {
    if (!_enabled) return [];
    final s = supervisorAppId.trim();
    if (s.isEmpty) return [];
    try {
      final res = await PostgrestClient.instance
          .from('subordinate_effective')
          .select('subordinate_id')
          .eq('supervisor_id', s);
      final seen = <String>{};
      final out = <String>[];
      for (final row in (res as List)) {
        final id = (row as Map)['subordinate_id']?.toString().trim();
        if (id == null || id.isEmpty) continue;
        if (seen.add(id.toLowerCase())) out.add(id);
      }
      return out;
    } catch (_) {
      return [];
    }
  }

  /// Loads tasks from the database.
  ///
  /// When [visibility] is set, only singular `task` rows are fetched where
  /// `create_by` or any `assignee_01`…`assignee_25` matches the supervisor or
  /// a subordinate (`staff.app_id` or `staff.id`), or the person is PIC /
  /// assignee on a child `subtask`. Legacy plural `tasks` is skipped.
  static Future<TasksLoadResult?> fetchTasks({
    TaskFetchVisibility? visibility,
  }) async {
    if (!_enabled) return null;
    try {
      visibility = await enrichTaskFetchVisibility(visibility);
      final scoped = visibility != null && visibility.isConfigured;

      var teamUuidToAppId = <String, String>{};
      var staffUuidToAppId = <String, String>{};
      var staffUuidToName = <String, String>{};
      try {
        final maps = await _loadMaps();
        if (maps != null) {
          teamUuidToAppId = maps.teamUuidToAppId;
          staffUuidToAppId = maps.staffUuidToAppId;
          staffUuidToName = maps.staffUuidToName;
        }
      } catch (_) {}
      final db = PostgrestClient.instance;
      final singularTasks = <Task>[];
      var viaSubtask = <String>{};
      try {
        dynamic singularRes;
        if (scoped) {
          final scopedRows = await _fetchSingularTaskRowsForVisibility(
            db,
            visibility,
          );
          singularRes = scopedRows.rows;
          viaSubtask = scopedRows.viaSubtask;
        } else {
          try {
            singularRes = await db
                .from('task')
                .select()
                .order('created_at', ascending: false);
          } catch (_) {
            try {
              singularRes = await db
                  .from('task')
                  .select()
                  .order('create_date', ascending: false);
            } catch (_) {
              singularRes = await db.from('task').select();
            }
          }
        }
        final singularRawRows = <Map<String, dynamic>>[];
        for (final raw in (singularRes as List)) {
          singularRawRows.add(Map<String, dynamic>.from(raw as Map));
        }
        final projectIds = <String>{};
        for (final row in singularRawRows) {
          final p = row['project_id']?.toString().trim();
          if (p != null && p.isNotEmpty) projectIds.add(p);
        }
        final projectSummaries = await fetchProjectSummariesByIds(projectIds);
        final subIds = <String>{};
        for (final row in singularRawRows) {
          final sid = row['subproject_id']?.toString().trim();
          if (sid != null && sid.isNotEmpty) subIds.add(sid);
        }
        final subNames = await fetchSubprojectNamesByIds(subIds);
        var parseFailures = 0;
        for (final row in singularRawRows) {
          try {
            final t = _taskFromSingularTaskRow(
              row,
              staffUuidToAppId,
              teamUuidToAppId,
              staffUuidToName,
              projectSummaries: projectSummaries.isEmpty
                  ? null
                  : projectSummaries,
              subprojectNames: subNames.isEmpty ? null : subNames,
            );
            if (t != null) {
              singularTasks.add(t);
            } else {
              parseFailures++;
              debugPrint(
                'fetchTasks: skipped singular row (no id): '
                'keys=${row.keys.take(8).join(",")}',
              );
            }
          } catch (e, st) {
            parseFailures++;
            debugPrint('fetchTasks: singular row parse error: $e\n$st');
          }
        }
        debugPrint(
          'fetchTasks: ${singularTasks.length}/${singularRawRows.length} '
          'singular rows parsed ($parseFailures skipped/failed)',
        );
      } catch (e, st) {
        debugPrint('fetchTasks singular `task` load: $e\n$st');
      }

      final merged = singularTasks.toList()
        ..sort((a, b) => b.createdAt.compareTo(a.createdAt));

      debugPrint('fetchTasks: returning ${merged.length} tasks to AppState');
      return TasksLoadResult(
        tasks: merged,
        taskIdsVisibleViaSubtask: viaSubtask,
      );
    } catch (e, st) {
      debugPrint('fetchTasks failed: $e\n$st');
      return TasksLoadResult.empty;
    }
  }

  /// Maps assignee keys (`staff.app_id` or `staff.id` uuid) to `staff.id` for `task.assignee_xx`.
  static Future<List<String?>> assigneeSlotsForTask(
    List<String> staffKeys,
  ) async {
    if (!_enabled) return List<String?>.filled(taskAssigneeSlotCount, null);
    final out = <String?>[];
    for (final key in staffKeys.take(taskAssigneeSlotCount)) {
      final id = await _staffRowIdForAssigneeKey(key);
      out.add(id);
    }
    while (out.length < taskAssigneeSlotCount) {
      out.add(null);
    }
    return out.take(taskAssigneeSlotCount).toList();
  }

  /// Maps assignee keys (`staff.app_id` or `staff.id` uuid) to `staff.id`
  /// for `project.assignee_01` ... `project.assignee_60`.
  static Future<List<String?>> assigneeSlotsForProject(
    List<String> staffKeys,
  ) async {
    if (!_enabled) return List<String?>.filled(projectAssigneeSlotCount, null);
    final out = <String?>[];
    for (final key in staffKeys.take(projectAssigneeSlotCount)) {
      final id = await _staffRowIdForAssigneeKey(key);
      out.add(id);
    }
    while (out.length < projectAssigneeSlotCount) {
      out.add(null);
    }
    return out.take(projectAssigneeSlotCount).toList();
  }

  /// Returns [staff.app_id] when set, else [staffUuid] — matches how [Task.assigneeIds] is stored after fetch.
  static Future<String> assigneeListKeyFromStaffUuid(String staffUuid) async {
    final u = staffUuid.trim();
    if (u.isEmpty) return u;
    if (!_enabled) return u;
    try {
      final r = await PostgrestClient.instance
          .from('staff')
          .select('app_id')
          .eq('id', u)
          .maybeSingle();
      final app = r?['app_id'] as String?;
      if (app != null && app.trim().isNotEmpty) return app.trim();
    } catch (_) {}
    return u;
  }

  /// Public alias for permission checks (e.g. project creator).
  static Future<String?> resolveStaffRowIdForAssigneeKey(String key) =>
      _staffRowIdForAssigneeKey(key);

  /// True when the staff row is missing or `staff.active` is not true.
  ///
  /// A lookup failure returns false so the creator field stays locked.
  static Future<bool> staffRecordIsInactive(String? lookupKey) async {
    if (!_enabled) return false;
    final key = lookupKey?.trim() ?? '';
    if (key.isEmpty) return true;
    try {
      final staffId = await _staffRowIdForAssigneeKey(key);
      if (staffId == null || staffId.isEmpty) return true;
      final row = await PostgrestClient.instance
          .from('staff')
          .select('active')
          .eq('id', staffId)
          .maybeSingle();
      if (row == null) return true;
      return row['active'] != true;
    } catch (_) {
      return false;
    }
  }

  /// Replaces `create_by` when the current creator is inactive, and stores the
  /// person who made that change in `creator_reassigned_by`.
  ///
  /// The same person is a no-op. An active creator is left unchanged.
  static Future<String?> reassignInactiveCreator({
    required String table,
    required String rowId,
    required String creatorStaffLookupKey,
    required String reassignedByStaffLookupKey,
  }) async {
    if (!_enabled) return 'Database not configured';
    final id = rowId.trim();
    if (id.isEmpty) return 'Invalid item';
    try {
      final newId = await _staffRowIdForAssigneeKey(creatorStaffLookupKey);
      if (newId == null || newId.isEmpty) {
        return 'Could not resolve staff id for creator';
      }
      final byId = await _staffRowIdForAssigneeKey(reassignedByStaffLookupKey);
      if (byId == null || byId.isEmpty) {
        return 'Could not record who changed the creator';
      }
      final current = await PostgrestClient.instance
          .from(table)
          .select('create_by')
          .eq('id', id)
          .maybeSingle();
      if (current == null) return 'Could not find this item';
      final existing = current['create_by']?.toString().trim() ?? '';
      if (existing.toLowerCase() == newId.toLowerCase()) return null;
      if (!await staffRecordIsInactive(existing)) {
        return 'The creator is active';
      }
      final now = HkTime.timestampForDb();
      await PostgrestClient.instance.from(table).update({
        'create_by': newId,
        'creator_reassigned_by': byId,
        'update_by': byId,
        'update_date': now,
      }).eq('id', id);
      return null;
    } catch (e) {
      return e.toString();
    }
  }

  /// `staff.director_or_above` for the signed-in account.
  static Future<bool> staffIsDirectorOrAbove(String lookupKey) async {
    if (!_enabled) return false;
    try {
      final staffId = await _staffRowIdForAssigneeKey(lookupKey);
      if (staffId == null || staffId.isEmpty) return false;
      final row = await PostgrestClient.instance
          .from('staff')
          .select('director_or_above')
          .eq('id', staffId)
          .maybeSingle();
      return row?['director_or_above'] == true;
    } catch (_) {
      return false;
    }
  }

  static Future<String?> _staffRowIdForAssigneeKey(String key) async {
    final k = key.trim();
    if (k.isEmpty) return null;
    final db = PostgrestClient.instance;
    if (_looksLikeUuid(k)) {
      final byId = await db
          .from('staff')
          .select('id')
          .eq('id', k)
          .maybeSingle();
      if (byId != null) return byId['id'] as String?;
    }
    final byApp = await db
        .from('staff')
        .select('id')
        .eq('app_id', k)
        .maybeSingle();
    if (byApp != null) return byApp['id'] as String?;
    return null;
  }

  /// Resolves `staff.app_id` or `staff.id` (uuid) to `staff.id` (uuid).
  static Future<String?> staffRowIdForAssigneeKey(String key) =>
      _staffRowIdForAssigneeKey(key);

  /// `create_by` is the registered creator. `entered_by` and `update_by` are
  /// the person who pressed Create. When [enteredByStaffLookupKey] is omitted,
  /// that person is the creator.
  static Future<void> _writeCreateActors(
    Map<String, dynamic> map, {
    String? creatorStaffLookupKey,
    String? enteredByStaffLookupKey,
  }) async {
    final creatorLookup = creatorStaffLookupKey?.trim();
    String? creatorId;
    if (creatorLookup != null && creatorLookup.isNotEmpty) {
      creatorId = await _staffRowIdForAssigneeKey(creatorLookup);
      if (creatorId != null && creatorId.isNotEmpty) {
        map['create_by'] = creatorId;
      }
    }
    final enteredLookup = enteredByStaffLookupKey?.trim();
    final enteredSource = (enteredLookup != null && enteredLookup.isNotEmpty)
        ? enteredLookup
        : creatorLookup;
    String? enteredId;
    if (enteredSource != null && enteredSource.isNotEmpty) {
      enteredId = enteredSource == creatorLookup
          ? creatorId
          : await _staffRowIdForAssigneeKey(enteredSource);
    }
    if (enteredId != null && enteredId.isNotEmpty) {
      map['entered_by'] = enteredId;
      map['update_by'] = enteredId;
    } else if (creatorId != null && creatorId.isNotEmpty) {
      map['update_by'] = creatorId;
    }
  }

  /// Loads all staff for multi-select; values stored in `task.assignee_xx` are [`StaffListRow.id`].
  static Future<List<StaffListRow>> fetchStaffListForTaskPicker() async {
    if (!_enabled) return [];
    try {
      final res = await PostgrestClient.instance
          .from('staff')
          .select('id, name')
          .order('name');
      final list = <StaffListRow>[];
      for (final r in (res as List)) {
        final m = Map<String, dynamic>.from(r as Map);
        final id = m['id']?.toString() ?? '';
        if (id.isEmpty) continue;
        list.add(
          StaffListRow(
            id: id,
            name: (m['name'] as String?)?.trim().isNotEmpty == true
                ? m['name'] as String
                : id,
          ),
        );
      }
      return list;
    } catch (_) {
      return [];
    }
  }

  /// Inserts one row into the singular [`task`] table (not legacy [`tasks`]).
  /// [assignees] — up to [taskAssigneeSlotCount] values, each the string form of **`staff.id`** (uuid).
  /// [status] — must match your DB `task.status` constraint (default `Incomplete`).
  /// [creatorStaffLookupKey] — `staff.app_id` or `staff.id` (uuid); sets `create_by` to
  /// resolved **`staff.id`** and `create_date` to now. `update_by` / `update_date` left unset (NULL).
  ///
  /// Returns `(error, taskId)` — [error] if insert failed, else [taskId] from the new row.
  static Future<({String? error, String? taskId})> insertTaskTableRow({
    required String taskName,
    List<String?> assignees = const [],
    String? priority,
    String? complexity,
    DateTime? startDate,
    DateTime? dueDate,
    String? description,
    String status = 'Incomplete',
    String commencementStatus = 'Commenced',
    String? creatorStaffLookupKey,
    String? enteredByStaffLookupKey,

    /// `staff.app_id` or uuid; stored as `task.pic` (staff id).
    String? picStaffLookupKey,

    /// When due span exceeds policy for priority.
    String? changeDueReason,

    /// Optional note when commencement is To be commenced.
    String? commencementNote,

    /// Optional [`project.id`] (uuid).
    String? projectId,

    /// Optional [`subproject.id`] (uuid). Requires [projectId].
    String? subprojectId,
  }) async {
    if (!_enabled) return (error: 'Database not configured', taskId: null);
    final name = taskName.trim();
    if (name.isEmpty) return (error: 'task_name is required', taskId: null);
    try {
      var padded = List<String?>.from(assignees);
      while (padded.length < taskAssigneeSlotCount) {
        padded.add(null);
      }
      if (padded.length > taskAssigneeSlotCount) {
        padded = padded.sublist(0, taskAssigneeSlotCount);
      }
      final s = status.trim();
      if (s.isEmpty) return (error: 'status is required', taskId: null);
      final now = HkTime.timestampForDb();
      final map = <String, dynamic>{
        'task_name': name,
        'priority': priority,
        'complexity': complexity?.trim(),
        'description': description,
        'status': s,
        'commencement_status': _normalizedCommencementStatus(
          commencementStatus,
        ),
        'create_date': now,
        'update_date': now,
        'last_updated': now,
      };
      final p = projectId?.trim();
      if (p != null && p.isNotEmpty) {
        map['project_id'] = p;
      }
      final sp = subprojectId?.trim();
      if (sp != null && sp.isNotEmpty) {
        map['subproject_id'] = sp;
      }
      await _writeCreateActors(
        map,
        creatorStaffLookupKey: creatorStaffLookupKey,
        enteredByStaffLookupKey: enteredByStaffLookupKey,
      );
      if (startDate != null) {
        map['start_date'] = HkTime.dateOnlyHkMidnightForDb(startDate);
      }
      if (dueDate != null) {
        map['due_date'] = HkTime.dateOnlyHkMidnightForDb(dueDate);
      }
      for (var i = 0; i < taskAssigneeSlotCount; i++) {
        final raw = padded[i]?.trim();
        if (raw != null && raw.isNotEmpty) {
          map['assignee_${(i + 1).toString().padLeft(2, '0')}'] = raw;
        }
      }
      final picLookup = picStaffLookupKey?.trim();
      if (picLookup != null && picLookup.isNotEmpty) {
        final picStaffId = await _staffRowIdForAssigneeKey(picLookup);
        if (picStaffId != null && picStaffId.isNotEmpty) {
          map['pic'] = picStaffId;
        }
      }
      final cdr = changeDueReason?.trim();
      if (cdr != null && cdr.isNotEmpty) {
        map['change_due_reason'] = cdr;
      }
      final cnote = commencementNote?.trim();
      if (cnote != null && cnote.isNotEmpty) {
        map['commencement_note'] = cnote;
      }
      final res = await PostgrestClient.instance
          .from('task')
          .insert(map)
          .select('id')
          .maybeSingle();
      final id = res?['id']?.toString();
      if (id != null && id.trim().isNotEmpty) {
        final projectTouchError = await _touchTaskProjectFromTaskRow(id);
        if (projectTouchError != null) {
          return (error: projectTouchError, taskId: id);
        }
      }
      return (error: null, taskId: id);
    } catch (e) {
      return (error: e.toString(), taskId: null);
    }
  }

  /// Inserts into `public."comment"` (singular table name in Postgres).
  static Future<({String? error, String? commentId})> insertSingularCommentRow({
    required String taskId,
    required String description,
    String status = 'Active',
    String? creatorStaffLookupKey,
  }) async {
    if (!_enabled) return (error: 'Database not configured', commentId: null);
    final d = description.trim();
    if (d.isEmpty) return (error: null, commentId: null);
    try {
      final st = status.trim();
      final id = const Uuid().v4();
      final map = <String, dynamic>{
        'id': id,
        'task_id': taskId,
        'description': d,
        'status': st.isEmpty ? 'Active' : st,
        'create_date': HkTime.timestampForDb(),
      };
      final lookup = creatorStaffLookupKey?.trim();
      if (lookup != null && lookup.isNotEmpty) {
        final staffId = await _staffRowIdForAssigneeKey(lookup);
        if (staffId != null && staffId.isNotEmpty) {
          map['create_by'] = staffId;
        }
      }
      await PostgrestClient.instance.from('comment').insert(map);
      return (error: null, commentId: id);
    } catch (e) {
      return (error: e.toString(), commentId: null);
    }
  }

  static Future<String?> updateSingularCommentRow({
    required String commentId,
    required String description,
    String? updaterStaffLookupKey,
  }) async {
    if (!_enabled) return 'Database not configured';
    final d = description.trim();
    if (d.isEmpty) return 'Comment is empty';
    try {
      final lookup = updaterStaffLookupKey?.trim();
      if (lookup == null || lookup.isEmpty) {
        return 'Sign in again to update this comment.';
      }
      final staffId = await _staffRowIdForAssigneeKey(lookup);
      if (staffId == null || staffId.isEmpty) {
        return 'Could not verify comment owner.';
      }
      final map = <String, dynamic>{
        'description': d,
        'update_date': HkTime.timestampForDb(),
        'update_by': staffId,
      };
      final res = await PostgrestClient.instance
          .from('comment')
          .update(map)
          .eq('id', commentId)
          .eq('create_by', staffId)
          .select('id')
          .maybeSingle();
      if (res == null) {
        return 'You can only update comments made by you.';
      }
      return null;
    } catch (e) {
      return e.toString();
    }
  }

  static Future<String?> touchSingularCommentRow({
    required String commentId,
    String? updaterStaffLookupKey,
  }) async {
    if (!_enabled) return 'Database not configured';
    final id = commentId.trim();
    if (id.isEmpty) return 'Comment id is empty';
    try {
      final map = <String, dynamic>{'update_date': HkTime.timestampForDb()};
      final lookup = updaterStaffLookupKey?.trim();
      if (lookup != null && lookup.isNotEmpty) {
        final staffId = await _staffRowIdForAssigneeKey(lookup);
        if (staffId != null && staffId.isNotEmpty) {
          map['update_by'] = staffId;
        }
      }
      await PostgrestClient.instance.from('comment').update(map).eq('id', id);
      return null;
    } catch (e) {
      return e.toString();
    }
  }

  /// Sets `status` to `Deleted` and stamps `update_date` / `update_by`.
  static Future<String?> softDeleteSingularCommentRow({
    required String commentId,
    String? updaterStaffLookupKey,
  }) async {
    if (!_enabled) return 'Database not configured';
    try {
      final lookup = updaterStaffLookupKey?.trim();
      if (lookup == null || lookup.isEmpty) {
        return 'Sign in again to remove this comment.';
      }
      final staffId = await _staffRowIdForAssigneeKey(lookup);
      if (staffId == null || staffId.isEmpty) {
        return 'Could not verify comment owner.';
      }
      final map = <String, dynamic>{
        'status': 'Deleted',
        'update_date': HkTime.timestampForDb(),
        'update_by': staffId,
      };
      final res = await PostgrestClient.instance
          .from('comment')
          .update(map)
          .eq('id', commentId)
          .eq('create_by', staffId)
          .select('id')
          .maybeSingle();
      if (res == null) {
        return 'You can only remove comments made by you.';
      }
      return null;
    } catch (e) {
      return e.toString();
    }
  }

  /// Loads `public."comment"` for [taskId]. Excludes soft-deleted rows.
  /// Newest first by `create_date`.
  static Future<List<SingularCommentRowDisplay>> fetchSingularCommentsForTask(
    String taskId,
  ) async {
    if (!_enabled) return [];
    try {
      final res = await PostgrestClient.instance
          .from('comment')
          .select()
          .eq('task_id', taskId);
      final rows = <Map<String, dynamic>>[];
      for (final raw in (res as List)) {
        rows.add(Map<String, dynamic>.from(raw as Map));
      }
      final idSet = <String>{};
      for (final r in rows) {
        final cb = r['create_by']?.toString().trim();
        if (cb != null && cb.isNotEmpty) idSet.add(cb);
      }
      final maps = await _loadMaps();
      final staffUuidToName = maps?.staffUuidToName ?? const {};
      final staffUuidToAppId = maps?.staffUuidToAppId ?? const {};
      final resolvedNames = await _resolveStaffDisplayNames(
        idSet,
        staffUuidToName: staffUuidToName,
        staffUuidToAppId: staffUuidToAppId,
      );
      final out = <SingularCommentRowDisplay>[];
      for (final r in rows) {
        final id = r['id']?.toString() ?? '';
        if (id.isEmpty) continue;
        final cb = r['create_by']?.toString().trim();
        final name = _commentAuthorDisplayName(
          cb,
          staffUuidToName,
          staffUuidToAppId,
          resolvedNames,
        );
        final statusStr = r['status']?.toString() ?? '';
        if (statusStr.trim().toLowerCase() == 'deleted') continue;
        out.add(
          SingularCommentRowDisplay(
            id: id,
            description: r['description']?.toString() ?? '',
            status: statusStr,
            createByStaffId: cb,
            displayStaffName: name,
            createTimestampUtc: _parseDateTimeNullable(r['create_date']),
            updateTimestampUtc: _parseDateTimeNullable(r['update_date']),
          ),
        );
      }
      out.sort((a, b) {
        final ac =
            a.createTimestampUtc ?? DateTime.fromMillisecondsSinceEpoch(0);
        final bc =
            b.createTimestampUtc ?? DateTime.fromMillisecondsSinceEpoch(0);
        return bc.compareTo(ac);
      });
      return out;
    } catch (_) {
      return [];
    }
  }

  static Future<Map<String, String>> _staffUuidToAppIdMapAll() async {
    final m = <String, String>{};
    if (!_enabled) return m;
    try {
      final res = await PostgrestClient.instance
          .from('staff')
          .select('id, app_id');
      for (final raw in (res as List)) {
        final r = Map<String, dynamic>.from(raw as Map);
        final id = r['id']?.toString().trim() ?? '';
        if (id.isEmpty) continue;
        final app = r['app_id']?.toString().trim() ?? '';
        m[id] = app.isNotEmpty ? app : id;
      }
    } catch (_) {}
    return m;
  }

  /// Normalizes `task.status` / `subtask.status` from the database (string, Postgres enum, or `{value: …}` JSON).
  static String _dbStatusRawFromRow(dynamic raw) {
    if (raw == null) return '';
    if (raw is String) return raw.trim();
    if (raw is Map) {
      final dynamic v =
          raw['value'] ?? raw['Value'] ?? raw['name'] ?? raw['label'];
      if (v != null) return v.toString().trim();
    }
    return raw.toString().trim();
  }

  static String _normalizedCommencementStatus(dynamic raw) {
    final value = raw?.toString().trim().toLowerCase() ?? '';
    if (value == 'to be commenced') return 'To be commenced';
    return 'Commenced';
  }

  static SingularSubtask? _singularSubtaskFromRow(
    Map<String, dynamic> row,
    Map<String, String> staffUuidToAppId,
    Map<String, String> staffUuidToName,
  ) {
    final id = row['id']?.toString() ?? '';
    final taskId = row['task_id']?.toString() ?? '';
    if (id.isEmpty || taskId.isEmpty) return null;
    final assigneeIds = <String>[];
    for (var i = 1; i <= taskAssigneeSlotCount; i++) {
      final key = 'assignee_${i.toString().padLeft(2, '0')}';
      final v = row[key];
      if (v == null) continue;
      final sid = v.toString().trim();
      if (sid.isEmpty) continue;
      assigneeIds.add(staffUuidToAppId[sid] ?? sid);
    }
    final picRaw = row['pic']?.toString().trim();
    String? picKey;
    if (picRaw != null && picRaw.isNotEmpty) {
      picKey = staffUuidToAppId[picRaw] ?? picRaw;
    }
    final cb = row['create_by']?.toString().trim();
    return SingularSubtask(
      id: id,
      taskId: taskId,
      createByStaffId: cb?.isNotEmpty == true
          ? (staffUuidToAppId[cb] ?? cb)
          : null,
      createByStaffName: _createByDisplayName(
        row,
        staffUuidToName,
        staffUuidToAppId,
      ),
      subtaskName: row['subtask_name'] as String? ?? '',
      description: row['description'] as String? ?? '',
      priority: _priorityFromFlexible(row['priority']),
      complexity: row['complexity'] as String?,
      startDate: _parseDate(row['start_date']),
      dueDate: _parseDate(row['due_date']),
      status: () {
        final raw = _dbStatusRawFromRow(row['status']);
        return raw.isEmpty ? 'Incomplete' : raw;
      }(),
      commencementStatus: _normalizedCommencementStatus(
        row['commencement_status'],
      ),
      submission: _submissionFromRow(row['submission']),
      submitDate: _parseDateTimeNullable(row['submit_date']),
      completionDate: _parseDateTimeNullable(row['completion_date']),
      assigneeIds: assigneeIds,
      pic: picKey,
      createDate: _parseDateTimeNullable(
        row['create_date'] ?? row['created_at'],
      ),
      updateDate: _parseDateTimeNullable(row['update_date']),
      lastUpdated: _parseDateTimeNullable(row['last_updated']),
      updateByStaffName: _updateByDisplayName(row, staffUuidToName),
      changeDueReason: _nullableTrimmedString(row['change_due_reason']),
      commencementNote: _nullableTrimmedString(row['commencement_note']),
      pauseStatus: _nullableTrimmedString(row['pause_status']) ?? 'Not Paused',
      overdueDay: _flexIntFromRow(row['overdue_day']),
      overdue: _overdueYnFromRow(row['overdue']),
    );
  }

  /// Loads raw `subtask` rows for [taskId] with best-effort ordering (schema varies by deployment).
  static Future<List<Map<String, dynamic>>> _fetchSubtaskRawRowsForTask(
    String taskId,
  ) async {
    if (!_enabled) return [];
    final tid = taskId.trim();
    if (tid.isEmpty) return [];
    final client = PostgrestClient.instance;
    List<Map<String, dynamic>> asMapList(dynamic res) =>
        (res as List).map((e) => Map<String, dynamic>.from(e as Map)).toList();
    try {
      final res = await client
          .from('subtask')
          .select()
          .eq('task_id', tid)
          .order('create_date', ascending: false);
      return asMapList(res);
    } catch (_) {
      try {
        final res = await client
            .from('subtask')
            .select()
            .eq('task_id', tid)
            .order('created_at', ascending: false);
        return asMapList(res);
      } catch (_) {
        try {
          final res = await client.from('subtask').select().eq('task_id', tid);
          return asMapList(res);
        } catch (_) {
          return [];
        }
      }
    }
  }

  static bool _subtaskRowStatusNotDeleted(Map<String, dynamic> row) {
    final s = _dbStatusRawFromRow(row['status']).toLowerCase();
    return s != 'deleted' && s != 'delete';
  }

  static bool _subtaskRowIsDeleted(Map<String, dynamic> row) {
    final s = _dbStatusRawFromRow(row['status']).toLowerCase();
    return s == 'deleted' || s == 'delete';
  }

  /// All sub-task rows for [taskId] (including **Deleted**) — for task detail / filters.
  /// Does not use [_subtaskListMemoryCache].
  static Future<List<SingularSubtask>> fetchAllSubtasksForTaskForDetail(
    String taskId,
  ) async {
    if (!_enabled) return [];
    final tid = taskId.trim();
    if (tid.isEmpty) return [];
    Map<String, String> staffMap = {};
    Map<String, String> staffNames = {};
    try {
      final maps = await _loadMaps();
      staffMap = maps?.staffUuidToAppId ?? await _staffUuidToAppIdMapAll();
      staffNames = maps?.staffUuidToName ?? <String, String>{};
    } catch (_) {
      try {
        staffMap = await _staffUuidToAppIdMapAll();
      } catch (_) {}
    }
    final rawRows = await _fetchSubtaskRawRowsForTask(tid);
    final out = <SingularSubtask>[];
    for (final row in rawRows) {
      try {
        final st = _singularSubtaskFromRow(row, staffMap, staffNames);
        if (st != null) out.add(st);
      } catch (_) {}
    }
    _sortSingularSubtasksNewestFirst(out);
    return out;
  }

  static Future<List<String?>> _staffRowIdSlotsForAssigneeKeys(
    List<String?> staffKeys,
  ) async {
    final out = <String?>[];
    for (final key in staffKeys.take(taskAssigneeSlotCount)) {
      final lookup = key?.trim();
      if (lookup == null || lookup.isEmpty) {
        out.add(null);
        continue;
      }
      out.add(await _staffRowIdForAssigneeKey(lookup));
    }
    while (out.length < taskAssigneeSlotCount) {
      out.add(null);
    }
    return out;
  }

  /// Deleted sub-tasks only, grouped by parent `task_id` (landing Overview/Default filters).
  static Future<Map<String, List<SingularSubtask>>>
  fetchDeletedSubtasksGroupedForLandingPrefetch(List<String> taskIds) async {
    final out = <String, List<SingularSubtask>>{};
    final ids =
        taskIds.map((e) => e.trim()).where((e) => e.isNotEmpty).toSet().toList()
          ..sort();
    if (ids.isEmpty) return out;
    if (!_enabled) return out;

    Map<String, String> staffMap = {};
    Map<String, String> staffNames = {};
    try {
      final maps = await _loadMaps();
      staffMap = maps?.staffUuidToAppId ?? await _staffUuidToAppIdMapAll();
      staffNames = maps?.staffUuidToName ?? <String, String>{};
    } catch (_) {
      try {
        staffMap = await _staffUuidToAppIdMapAll();
      } catch (_) {}
    }

    final client = PostgrestClient.instance;
    const chunkSize = 80;
    final pendingRows = <Map<String, dynamic>>[];
    for (var i = 0; i < ids.length; i += chunkSize) {
      final end = min(i + chunkSize, ids.length);
      final chunk = ids.sublist(i, end);
      try {
        final res = await client
            .from('subtask')
            .select()
            .inFilter('task_id', chunk);
        for (final raw in (res as List)) {
          final row = Map<String, dynamic>.from(raw as Map);
          if (!_subtaskRowIsDeleted(row)) continue;
          pendingRows.add(row);
        }
      } catch (_) {}
    }

    for (final row in pendingRows) {
      if (!_subtaskRowIsDeleted(row)) continue;
      try {
        final st = _singularSubtaskFromRow(row, staffMap, staffNames);
        if (st == null) continue;
        final tid = st.taskId;
        out.putIfAbsent(tid, () => []).add(st);
      } catch (_) {}
    }

    for (final e in out.entries) {
      sortSingularSubtasksNewestFirstInPlace(e.value);
    }
    return out;
  }

  /// Parent [`task.id`] values where **every** trimmed token matches (AND). RPC
  /// [`search_parent_task_ids_for_tokens`] scans the indexed materialized view
  /// `task_subtask_search_mv` (pre-joined task + sub-task text). After bulk task/sub-task
  /// changes, refresh that MV in SQL (e.g. `select refresh_task_subtask_search_mv()`) or schedule it.
  static Future<Set<String>> searchParentTaskIdsForTokens(
    List<String> tokensLower,
  ) async {
    if (!_enabled || tokensLower.isEmpty) return {};
    final cleaned = tokensLower
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    if (cleaned.isEmpty) return {};
    try {
      final res = await PostgrestClient.instance.rpc(
        'search_parent_task_ids_for_tokens',
        params: {'p_tokens': cleaned},
      );
      if (res == null) return {};
      final list = res as List;
      final out = <String>{};
      for (final e in list) {
        final s = e?.toString().trim();
        if (s != null && s.isNotEmpty) out.add(s);
      }
      return out;
    } catch (_) {
      return {};
    }
  }

  /// Deprecated path: use [searchParentTaskIdsForTokens] for one round-trip.
  /// Single-token query uses the same RPC and materialized view.
  static Future<Set<String>> fetchTaskIdsHavingSubtaskToken(
    String tokenLower,
  ) async {
    final t = tokenLower.trim();
    if (t.isEmpty) return {};
    return searchParentTaskIdsForTokens([t]);
  }

  /// Non-deleted subtasks for a parent [taskId], newest first.
  static Future<List<SingularSubtask>> fetchSubtasksForTask(String taskId) {
    final tid = taskId.trim();
    if (!_enabled || tid.isEmpty) return Future.value([]);
    return _fetchSubtasksInflight.putIfAbsent(tid, () {
      final f = _fetchSubtasksForTaskImpl(tid);
      f.whenComplete(() => _fetchSubtasksInflight.remove(tid));
      return f;
    });
  }

  static Future<List<SingularSubtask>> _fetchSubtasksForTaskImpl(
    String tid,
  ) async {
    final cached = _subtaskListMemoryCache[tid];
    if (cached != null) return List<SingularSubtask>.from(cached);

    Map<String, String> staffMap = {};
    Map<String, String> staffNames = {};
    try {
      final maps = await _loadMaps();
      staffMap = maps?.staffUuidToAppId ?? await _staffUuidToAppIdMapAll();
      staffNames = maps?.staffUuidToName ?? <String, String>{};
    } catch (_) {
      try {
        staffMap = await _staffUuidToAppIdMapAll();
      } catch (_) {}
    }
    final rawRows = await _fetchSubtaskRawRowsForTask(tid);
    final out = <SingularSubtask>[];
    for (final row in rawRows) {
      try {
        final st = _singularSubtaskFromRow(row, staffMap, staffNames);
        if (st != null && !st.isDeleted) out.add(st);
      } catch (_) {
        continue;
      }
    }
    _sortSingularSubtasksNewestFirst(out);
    _storeSubtaskListMemoryCache(tid, out);
    return List<SingularSubtask>.from(out);
  }

  static Future<List<SingularSubtask>> fetchSubtasksForTaskIncludingDeleted(
    String taskId,
  ) async {
    final tid = taskId.trim();
    if (!_enabled || tid.isEmpty) return [];
    try {
      final maps = await _loadMaps();
      final staffMap =
          maps?.staffUuidToAppId ?? await _staffUuidToAppIdMapAll();
      final staffNames = maps?.staffUuidToName ?? <String, String>{};
      final rawRows = await _fetchSubtaskRawRowsForTask(tid);
      final out = <SingularSubtask>[];
      for (final row in rawRows) {
        final st = _singularSubtaskFromRow(row, staffMap, staffNames);
        if (st != null) out.add(st);
      }
      _sortSingularSubtasksNewestFirst(out);
      return out;
    } catch (_) {
      return [];
    }
  }

  static Future<Map<String, List<SingularSubtask>>>
  fetchSubtasksGroupedIncludingDeleted(List<String> taskIds) async {
    final out = <String, List<SingularSubtask>>{};
    final ids =
        taskIds.map((e) => e.trim()).where((e) => e.isNotEmpty).toSet().toList()
          ..sort();
    if (!_enabled || ids.isEmpty) return out;
    try {
      final maps = await _loadMaps();
      final staffMap =
          maps?.staffUuidToAppId ?? await _staffUuidToAppIdMapAll();
      final staffNames = maps?.staffUuidToName ?? <String, String>{};
      final client = PostgrestClient.instance;
      const chunkSize = 80;
      for (var i = 0; i < ids.length; i += chunkSize) {
        final end = min(i + chunkSize, ids.length);
        final chunk = ids.sublist(i, end);
        final res = await client
            .from('subtask')
            .select()
            .inFilter('task_id', chunk);
        for (final raw in (res as List)) {
          final st = _singularSubtaskFromRow(
            Map<String, dynamic>.from(raw as Map),
            staffMap,
            staffNames,
          );
          if (st == null) continue;
          out.putIfAbsent(st.taskId, () => []).add(st);
        }
      }
      for (final list in out.values) {
        _sortSingularSubtasksNewestFirst(list);
      }
      return out;
    } catch (_) {
      return out;
    }
  }

  /// Few HTTP calls instead of one per task — used by landing prefetch only.
  /// Seeds [_subtaskListMemoryCache] per id so [fetchSubtasksForTask] hits memory on cards.
  static Future<Map<String, List<SingularSubtask>>>
  fetchSubtasksGroupedForLandingPrefetch(List<String> taskIds) async {
    final out = <String, List<SingularSubtask>>{};
    final ids =
        taskIds.map((e) => e.trim()).where((e) => e.isNotEmpty).toSet().toList()
          ..sort();
    if (ids.isEmpty) return out;
    if (!_enabled) {
      for (final id in ids) {
        out[id] = [];
        _storeSubtaskListMemoryCache(id, []);
      }
      return out;
    }

    Map<String, String> staffMap = {};
    Map<String, String> staffNames = {};
    try {
      final maps = await _loadMaps();
      staffMap = maps?.staffUuidToAppId ?? await _staffUuidToAppIdMapAll();
      staffNames = maps?.staffUuidToName ?? <String, String>{};
    } catch (_) {
      try {
        staffMap = await _staffUuidToAppIdMapAll();
      } catch (_) {}
    }

    final client = PostgrestClient.instance;
    const chunkSize = 80;
    final pendingRows = <Map<String, dynamic>>[];
    for (var i = 0; i < ids.length; i += chunkSize) {
      final end = min(i + chunkSize, ids.length);
      final chunk = ids.sublist(i, end);
      try {
        final res = await client
            .from('subtask')
            .select()
            .inFilter('task_id', chunk);
        for (final raw in (res as List)) {
          pendingRows.add(Map<String, dynamic>.from(raw as Map));
        }
      } catch (_) {}
    }

    final byTask = <String, List<SingularSubtask>>{};
    for (final row in pendingRows) {
      try {
        final st = _singularSubtaskFromRow(row, staffMap, staffNames);
        if (st == null || st.isDeleted) continue;
        final tid = st.taskId;
        byTask.putIfAbsent(tid, () => []).add(st);
      } catch (_) {}
    }

    for (final id in ids) {
      final list = byTask[id] ?? [];
      _sortSingularSubtasksNewestFirst(list);
      out[id] = list;
      _storeSubtaskListMemoryCache(id, list);
    }
    return out;
  }

  static Future<SingularSubtask?> fetchSubtaskById(String subtaskId) async {
    if (!_enabled) return null;
    try {
      final maps = await _loadMaps();
      final staffMap =
          maps?.staffUuidToAppId ?? await _staffUuidToAppIdMapAll();
      final staffNames = maps?.staffUuidToName ?? <String, String>{};
      final res = await PostgrestClient.instance
          .from('subtask')
          .select()
          .eq('id', subtaskId)
          .maybeSingle();
      if (res == null) return null;
      return _singularSubtaskFromRow(
        Map<String, dynamic>.from(res as Map),
        staffMap,
        staffNames,
      );
    } catch (_) {
      return null;
    }
  }

  static Future<({String? error, String? subtaskId})> insertSubtaskRow({
    required String taskId,
    required String subtaskName,
    required String description,
    required String priorityDisplay,
    required String complexity,
    DateTime? startDate,
    DateTime? dueDate,
    required List<String?> assigneeStaffUuids,
    required String picStaffUuid,
    String? creatorStaffLookupKey,
    String? enteredByStaffLookupKey,
    String? initialComment,
    String? changeDueReason,
    String? commencementNote,
    String? status,
    String commencementStatus = 'Commenced',
    String? pauseStatus,
  }) async {
    if (!_enabled) return (error: 'Database not configured', subtaskId: null);
    final name = subtaskName.trim();
    if (name.isEmpty) {
      return (error: 'subtask_name is required', subtaskId: null);
    }
    try {
      final assigneeStaffIds = await _staffRowIdSlotsForAssigneeKeys(
        assigneeStaffUuids,
      );
      final now = HkTime.timestampForDb();
      final map = <String, dynamic>{
        'task_id': taskId,
        'subtask_name': name,
        'description': description.trim(),
        'priority': priorityDisplay,
        'complexity': complexity.trim(),
        'status': status?.trim().isNotEmpty == true
            ? status!.trim()
            : 'Incomplete',
        'commencement_status': _normalizedCommencementStatus(
          commencementStatus,
        ),
        'submission': 'Pending',
        'create_date': now,
        'update_date': now,
        'last_updated': now,
      };
      await _writeCreateActors(
        map,
        creatorStaffLookupKey: creatorStaffLookupKey,
        enteredByStaffLookupKey: enteredByStaffLookupKey,
      );
      if (startDate != null) {
        map['start_date'] = HkTime.dateOnlyHkMidnightForDb(startDate);
      }
      if (dueDate != null) {
        map['due_date'] = HkTime.dateOnlyHkMidnightForDb(dueDate);
      }
      for (var i = 0; i < taskAssigneeSlotCount; i++) {
        final staffId = assigneeStaffIds[i]?.trim();
        if (staffId != null && staffId.isNotEmpty) {
          map['assignee_${(i + 1).toString().padLeft(2, '0')}'] = staffId;
        }
      }
      final picLookup = picStaffUuid.trim();
      if (picLookup.isNotEmpty) {
        final picStaffId = await _staffRowIdForAssigneeKey(picLookup);
        if (picStaffId == null || picStaffId.isEmpty) {
          return (
            error: 'Could not resolve staff id for sub-task PIC',
            subtaskId: null,
          );
        }
        map['pic'] = picStaffId;
      }
      final cdr = changeDueReason?.trim();
      if (cdr != null && cdr.isNotEmpty) {
        map['change_due_reason'] = cdr;
      }
      final cnote = commencementNote?.trim();
      if (cnote != null && cnote.isNotEmpty) {
        map['commencement_note'] = cnote;
      }
      final pr = pauseStatus?.trim();
      if (pr != null && pr.isNotEmpty) {
        map['pause_status'] = pr == 'Paused' ? 'Paused' : 'Not Paused';
      }
      final ins = await PostgrestClient.instance
          .from('subtask')
          .insert(map)
          .select('id')
          .maybeSingle();
      final sid = ins?['id']?.toString();
      if (sid == null || sid.isEmpty) {
        return (error: 'Insert returned no id', subtaskId: null);
      }
      final projectTouchError = await _touchProjectFromSubtaskRow(sid);
      if (projectTouchError != null) {
        return (error: projectTouchError, subtaskId: sid);
      }
      if (initialComment != null && initialComment.trim().isNotEmpty) {
        await insertSubtaskCommentRow(
          subtaskId: sid,
          description: initialComment.trim(),
          creatorStaffLookupKey: creatorStaffLookupKey,
        );
      }
      invalidateSubtasksCacheForTask(taskId);
      return (error: null, subtaskId: sid);
    } catch (e) {
      return (error: e.toString(), subtaskId: null);
    }
  }

  static Future<String?> updateSubtaskRow({
    required String subtaskId,
    String? subtaskName,
    String? description,
    String? priorityDisplay,
    String? complexity,
    DateTime? startDate,
    bool clearStartDate = false,
    DateTime? dueDate,
    bool clearDueDate = false,
    String? status,
    String? commencementStatus,
    String? submission,
    List<String?>? assigneeSlots,

    /// Sets `subtask.pic` (staff id); omit to leave column unchanged.
    String? picStaffLookupKey,
    String? updaterStaffLookupKey,

    /// When true, sets `change_due_reason` (null clears).
    bool updateChangeDueReason = false,
    String? changeDueReason,
    bool updateCommencementNote = false,
    String? commencementNote,
    bool updatePauseStatus = false,
    String? pauseStatus,

    bool stampSubmitDateNow = false,
    DateTime? completionDateAt,
    bool clearCompletionDate = false,

    /// When false, does not set `update_date` (and omit [updaterStaffLookupKey] to leave `update_by` unchanged).
    /// Use for edits that should not appear as “Last updated” on the sub-task row (e.g. non-creator PIC only).
    bool bumpSubtaskRowAuditFields = true,
  }) async {
    if (!_enabled) return 'Database not configured';
    try {
      final map = <String, dynamic>{};
      if (bumpSubtaskRowAuditFields) {
        map['update_date'] = HkTime.timestampForDb();
      }
      if (subtaskName != null) map['subtask_name'] = subtaskName.trim();
      if (description != null) map['description'] = description.trim();
      if (priorityDisplay != null) map['priority'] = priorityDisplay;
      if (complexity != null) map['complexity'] = complexity.trim();
      if (clearStartDate) {
        map['start_date'] = null;
      } else if (startDate != null) {
        map['start_date'] = HkTime.dateOnlyHkMidnightForDb(startDate);
      }
      if (clearDueDate) {
        map['due_date'] = null;
      } else if (dueDate != null) {
        map['due_date'] = HkTime.dateOnlyHkMidnightForDb(dueDate);
      }
      if (status != null) map['status'] = status;
      if (commencementStatus != null) {
        map['commencement_status'] = _normalizedCommencementStatus(
          commencementStatus,
        );
      }
      if (submission != null) map['submission'] = submission;
      if (assigneeSlots != null) {
        final assigneeStaffIds = await _staffRowIdSlotsForAssigneeKeys(
          assigneeSlots,
        );
        for (var i = 0; i < taskAssigneeSlotCount; i++) {
          map['assignee_${(i + 1).toString().padLeft(2, '0')}'] =
              assigneeStaffIds[i];
        }
      }
      final picLookup = picStaffLookupKey?.trim();
      if (picLookup != null && picLookup.isNotEmpty) {
        final picStaffId = await _staffRowIdForAssigneeKey(picLookup);
        if (picStaffId != null && picStaffId.isNotEmpty) {
          map['pic'] = picStaffId;
        }
      }
      final lookup = updaterStaffLookupKey?.trim();
      if (lookup != null && lookup.isNotEmpty) {
        final staffId = await _staffRowIdForAssigneeKey(lookup);
        if (staffId == null || staffId.isEmpty) {
          return 'Could not resolve staff id for update_by';
        }
        map['update_by'] = staffId;
      }
      if (updateChangeDueReason) {
        final t = changeDueReason?.trim();
        map['change_due_reason'] = (t == null || t.isEmpty) ? null : t;
      }
      if (updateCommencementNote) {
        final t = commencementNote?.trim();
        map['commencement_note'] = (t == null || t.isEmpty) ? null : t;
      }
      if (updatePauseStatus) {
        final t = pauseStatus?.trim();
        map['pause_status'] = t == 'Paused' ? 'Paused' : 'Not Paused';
      }
      if (clearCompletionDate) {
        map['completion_date'] = null;
      } else if (completionDateAt != null) {
        map['completion_date'] = HkTime.timestampForDbFromStoredUtc(
          completionDateAt.toUtc(),
        );
      }
      if (stampSubmitDateNow) {
        map['submit_date'] = HkTime.timestampForDb();
      }
      await PostgrestClient.instance
          .from('subtask')
          .update(map)
          .eq('id', subtaskId);
      await _invalidateSubtasksCacheForSubtaskId(subtaskId);
      if (map.containsKey('update_date')) {
        final projectTouchError = await _touchProjectFromSubtaskRow(subtaskId);
        if (projectTouchError != null) return projectTouchError;
      }
      return null;
    } catch (e) {
      return e.toString();
    }
  }

  static Future<String?> markSubtaskDeleted({
    required String subtaskId,
    String? updaterStaffLookupKey,
    bool bumpSubtaskRowAuditFields = true,
  }) async {
    return updateSubtaskRow(
      subtaskId: subtaskId,
      status: 'Deleted',
      updaterStaffLookupKey: updaterStaffLookupKey,
      bumpSubtaskRowAuditFields: bumpSubtaskRowAuditFields,
    );
  }

  static Future<({String? error, String? commentId})> insertSubtaskCommentRow({
    required String subtaskId,
    required String description,
    String status = 'Active',
    String? creatorStaffLookupKey,
  }) async {
    if (!_enabled) return (error: 'Database not configured', commentId: null);
    final d = description.trim();
    if (d.isEmpty) return (error: null, commentId: null);
    try {
      final id = const Uuid().v4();
      final map = <String, dynamic>{
        'id': id,
        'subtask_id': subtaskId,
        'description': d,
        'status': status.trim().isEmpty ? 'Active' : status.trim(),
        'create_date': HkTime.timestampForDb(),
      };
      final lookup = creatorStaffLookupKey?.trim();
      if (lookup != null && lookup.isNotEmpty) {
        final staffId = await _staffRowIdForAssigneeKey(lookup);
        if (staffId != null && staffId.isNotEmpty) {
          map['create_by'] = staffId;
        }
      }
      await PostgrestClient.instance.from('subtask_comment').insert(map);
      return (error: null, commentId: id);
    } catch (e) {
      return (error: e.toString(), commentId: null);
    }
  }

  static Future<String?> updateSubtaskCommentRow({
    required String commentId,
    required String description,
    String? updaterStaffLookupKey,
  }) async {
    if (!_enabled) return 'Database not configured';
    final d = description.trim();
    if (d.isEmpty) return 'Comment is empty';
    try {
      final lookup = updaterStaffLookupKey?.trim();
      if (lookup == null || lookup.isEmpty) {
        return 'Sign in again to update this comment.';
      }
      final staffId = await _staffRowIdForAssigneeKey(lookup);
      if (staffId == null || staffId.isEmpty) {
        return 'Could not verify comment owner.';
      }
      final map = <String, dynamic>{
        'description': d,
        'update_date': HkTime.timestampForDb(),
        'update_by': staffId,
      };
      final res = await PostgrestClient.instance
          .from('subtask_comment')
          .update(map)
          .eq('id', commentId)
          .eq('create_by', staffId)
          .select('id')
          .maybeSingle();
      if (res == null) {
        return 'You can only update comments made by you.';
      }
      return null;
    } catch (e) {
      return e.toString();
    }
  }

  static Future<String?> touchSubtaskCommentRow({
    required String commentId,
    String? updaterStaffLookupKey,
  }) async {
    if (!_enabled) return 'Database not configured';
    final id = commentId.trim();
    if (id.isEmpty) return 'Comment id is empty';
    try {
      final map = <String, dynamic>{'update_date': HkTime.timestampForDb()};
      final lookup = updaterStaffLookupKey?.trim();
      if (lookup != null && lookup.isNotEmpty) {
        final staffId = await _staffRowIdForAssigneeKey(lookup);
        if (staffId != null && staffId.isNotEmpty) {
          map['update_by'] = staffId;
        }
      }
      await PostgrestClient.instance
          .from('subtask_comment')
          .update(map)
          .eq('id', id);
      return null;
    } catch (e) {
      return e.toString();
    }
  }

  static Future<String?> softDeleteSubtaskCommentRow({
    required String commentId,
    String? updaterStaffLookupKey,
  }) async {
    if (!_enabled) return 'Database not configured';
    try {
      final lookup = updaterStaffLookupKey?.trim();
      if (lookup == null || lookup.isEmpty) {
        return 'Sign in again to remove this comment.';
      }
      final staffId = await _staffRowIdForAssigneeKey(lookup);
      if (staffId == null || staffId.isEmpty) {
        return 'Could not verify comment owner.';
      }
      final map = <String, dynamic>{
        'status': 'Deleted',
        'update_date': HkTime.timestampForDb(),
        'update_by': staffId,
      };
      final res = await PostgrestClient.instance
          .from('subtask_comment')
          .update(map)
          .eq('id', commentId)
          .eq('create_by', staffId)
          .select('id')
          .maybeSingle();
      if (res == null) {
        return 'You can only remove comments made by you.';
      }
      return null;
    } catch (e) {
      return e.toString();
    }
  }

  /// Sub-task comments for the detail slide. Excludes soft-deleted rows.
  static Future<List<SubtaskCommentRowDisplay>> fetchSubtaskComments(
    String subtaskId,
  ) async {
    if (!_enabled) return [];
    try {
      final res = await PostgrestClient.instance
          .from('subtask_comment')
          .select()
          .eq('subtask_id', subtaskId);
      final rows = <Map<String, dynamic>>[];
      for (final raw in (res as List)) {
        rows.add(Map<String, dynamic>.from(raw as Map));
      }
      final idSet = <String>{};
      for (final r in rows) {
        final cb = r['create_by']?.toString().trim();
        if (cb != null && cb.isNotEmpty) idSet.add(cb);
      }
      final maps = await _loadMaps();
      final staffUuidToName = maps?.staffUuidToName ?? const {};
      final staffUuidToAppId = maps?.staffUuidToAppId ?? const {};
      final resolvedNames = await _resolveStaffDisplayNames(
        idSet,
        staffUuidToName: staffUuidToName,
        staffUuidToAppId: staffUuidToAppId,
      );
      final out = <SubtaskCommentRowDisplay>[];
      for (final r in rows) {
        final id = r['id']?.toString() ?? '';
        if (id.isEmpty) continue;
        final cb = r['create_by']?.toString().trim();
        final name = _commentAuthorDisplayName(
          cb,
          staffUuidToName,
          staffUuidToAppId,
          resolvedNames,
        );
        final statusStr = r['status']?.toString() ?? '';
        if (statusStr.trim().toLowerCase() == 'deleted') continue;
        out.add(
          SubtaskCommentRowDisplay(
            id: id,
            description: r['description']?.toString() ?? '',
            status: statusStr,
            createByStaffId: cb,
            displayStaffName: name,
            createTimestampUtc: _parseDateTimeNullable(r['create_date']),
            updateTimestampUtc: _parseDateTimeNullable(r['update_date']),
          ),
        );
      }
      out.sort((a, b) {
        final ac =
            a.createTimestampUtc ?? DateTime.fromMillisecondsSinceEpoch(0);
        final bc =
            b.createTimestampUtc ?? DateTime.fromMillisecondsSinceEpoch(0);
        return bc.compareTo(ac);
      });
      return out;
    } catch (_) {
      return [];
    }
  }

  /// Max of `(update_date ?? create_date)` per `task_id` from [`comment`] (landing Overview).
  static Future<Map<String, DateTime?>> fetchMaxTaskCommentActivityByTaskIds(
    List<String> taskIds,
  ) async {
    final out = <String, DateTime?>{};
    if (!_enabled || taskIds.isEmpty) return out;
    final ids =
        taskIds.map((e) => e.trim()).where((e) => e.isNotEmpty).toSet().toList()
          ..sort();
    const chunkSize = 80;
    final client = PostgrestClient.instance;
    for (var i = 0; i < ids.length; i += chunkSize) {
      final end = min(i + chunkSize, ids.length);
      final chunk = ids.sublist(i, end);
      try {
        final res = await client
            .from('comment')
            .select('task_id,create_date,update_date')
            .inFilter('task_id', chunk);
        for (final raw in (res as List)) {
          final m = Map<String, dynamic>.from(raw as Map);
          final tid = m['task_id']?.toString().trim();
          if (tid == null || tid.isEmpty) continue;
          final u = _parseDateTimeNullable(m['update_date']);
          final c = _parseDateTimeNullable(m['create_date']);
          final eff = u ?? c;
          if (eff == null) continue;
          final prev = out[tid];
          if (prev == null || eff.isAfter(prev)) out[tid] = eff;
        }
      } catch (_) {}
    }
    return out;
  }

  /// Max of `(update_date ?? create_date)` per `subtask_id` from [`subtask_comment`].
  static Future<Map<String, DateTime?>>
  fetchMaxSubtaskCommentActivityBySubtaskIds(List<String> subtaskIds) async {
    final out = <String, DateTime?>{};
    if (!_enabled || subtaskIds.isEmpty) return out;
    final ids =
        subtaskIds
            .map((e) => e.trim())
            .where((e) => e.isNotEmpty)
            .toSet()
            .toList()
          ..sort();
    const chunkSize = 80;
    final client = PostgrestClient.instance;
    for (var i = 0; i < ids.length; i += chunkSize) {
      final end = min(i + chunkSize, ids.length);
      final chunk = ids.sublist(i, end);
      try {
        final res = await client
            .from('subtask_comment')
            .select('subtask_id,create_date,update_date')
            .inFilter('subtask_id', chunk);
        for (final raw in (res as List)) {
          final m = Map<String, dynamic>.from(raw as Map);
          final sid = m['subtask_id']?.toString().trim();
          if (sid == null || sid.isEmpty) continue;
          final u = _parseDateTimeNullable(m['update_date']);
          final c = _parseDateTimeNullable(m['create_date']);
          final eff = u ?? c;
          if (eff == null) continue;
          final prev = out[sid];
          if (prev == null || eff.isAfter(prev)) out[sid] = eff;
        }
      } catch (_) {}
    }
    return out;
  }

  static ForumThread _forumThreadFromRow(
    Map<String, dynamic> row,
    Map<String, String> staffNames,
    Map<String, String> rootPostIds,
    Map<String, int> threadReplyCounts,
    Map<String, int> likeCounts,
    Set<String> likedPostIds,
  ) {
    final createdBy = row['created_by']?.toString().trim();
    final id = row['id']?.toString() ?? '';
    final rootPostId = rootPostIds[id];
    return ForumThread(
      id: id,
      title: row['title']?.toString() ?? '',
      category: row['category']?.toString() ?? 'General',
      status: row['status']?.toString() ?? 'Open',
      pinned: row['pinned'] == true,
      locked: row['locked'] == true,
      createdBy: createdBy,
      createdByName: createdBy == null || createdBy.isEmpty
          ? null
          : staffNames[createdBy] ?? createdBy,
      createdAt: _parseDateTimeNullable(row['created_at']),
      updatedBy: row['updated_by']?.toString(),
      updatedAt: _parseDateTimeNullable(row['updated_at']),
      rootPostId: rootPostId,
      likeCount: rootPostId == null ? 0 : (likeCounts[rootPostId] ?? 0),
      likedByCurrentUser:
          rootPostId != null && likedPostIds.contains(rootPostId),
      replyCount: threadReplyCounts[id] ?? 0,
    );
  }

  static ForumPost _forumPostFromRow(
    Map<String, dynamic> row,
    Map<String, String> staffNames,
    Map<String, int> likeCounts,
    Set<String> likedPostIds,
  ) {
    final createdBy = row['created_by']?.toString().trim();
    final id = row['id']?.toString() ?? '';
    return ForumPost(
      id: id,
      threadId: row['thread_id']?.toString() ?? '',
      parentPostId: row['parent_post_id']?.toString(),
      depth: _flexIntFromRow(row['depth']),
      content: row['content']?.toString() ?? '',
      status: row['status']?.toString() ?? 'Active',
      createdBy: createdBy,
      createdByName: createdBy == null || createdBy.isEmpty
          ? null
          : staffNames[createdBy] ?? createdBy,
      createdAt: _parseDateTimeNullable(row['created_at']),
      updatedBy: row['updated_by']?.toString(),
      updatedAt: _parseDateTimeNullable(row['updated_at']),
      likeCount: likeCounts[id] ?? 0,
      likedByCurrentUser: likedPostIds.contains(id),
    );
  }

  static Future<List<ForumThread>> fetchForumThreads({
    String? viewerStaffLookupKey,
  }) async {
    if (!_enabled) return [];
    try {
      final res = await PostgrestClient.instance
          .from('forum_thread')
          .select()
          .order('pinned', ascending: false)
          .order('updated_at', ascending: false);
      final rows = (res as List)
          .map((raw) => Map<String, dynamic>.from(raw as Map))
          .where((r) => r['status']?.toString().trim() != 'Deleted')
          .toList();
      final staffKeys = rows
          .map((r) => r['created_by']?.toString().trim() ?? '')
          .where((k) => k.isNotEmpty);
      final names = await _resolveStaffDisplayNames(staffKeys);
      final threadIds = rows
          .map((r) => r['id']?.toString().trim() ?? '')
          .where((id) => id.isNotEmpty)
          .toList();
      final rootPostIds = <String, String>{};
      final threadReplyCounts = <String, int>{};
      final rootLikeCounts = <String, int>{};
      final likedRootPostIds = <String>{};
      if (threadIds.isNotEmpty) {
        try {
          final postRows = await PostgrestClient.instance
              .from('forum_post')
              .select('id,thread_id,depth,status,created_at')
              .inFilter('thread_id', threadIds)
              .order('created_at', ascending: true);
          for (final raw in (postRows as List)) {
            final m = Map<String, dynamic>.from(raw as Map);
            if (m['status']?.toString().trim() == 'Deleted') continue;
            final threadId = m['thread_id']?.toString().trim();
            final postId = m['id']?.toString().trim();
            if (threadId == null ||
                threadId.isEmpty ||
                postId == null ||
                postId.isEmpty) {
              continue;
            }
            final depth = _flexIntFromRow(m['depth']);
            if (depth == 0) {
              rootPostIds.putIfAbsent(threadId, () => postId);
            } else {
              threadReplyCounts[threadId] =
                  (threadReplyCounts[threadId] ?? 0) + 1;
            }
          }
          final roots = rootPostIds.values.toList();
          if (roots.isNotEmpty) {
            try {
              final likes = await PostgrestClient.instance
                  .from('forum_post_like')
                  .select('post_id,staff_id')
                  .inFilter('post_id', roots);
              final viewerStaffId = await _staffRowIdForAssigneeKey(
                viewerStaffLookupKey ?? '',
              );
              for (final raw in (likes as List)) {
                final m = Map<String, dynamic>.from(raw as Map);
                final postId = m['post_id']?.toString().trim();
                if (postId == null || postId.isEmpty) continue;
                rootLikeCounts[postId] = (rootLikeCounts[postId] ?? 0) + 1;
                final staffId = m['staff_id']?.toString().trim();
                if (viewerStaffId != null &&
                    viewerStaffId.isNotEmpty &&
                    staffId == viewerStaffId) {
                  likedRootPostIds.add(postId);
                }
              }
            } catch (e) {
              debugPrint('fetchForumThreadLikes: $e');
            }
          }
        } catch (e) {
          debugPrint('fetchForumThreadMetrics: $e');
        }
      }
      return rows
          .map(
            (r) => _forumThreadFromRow(
              r,
              names,
              rootPostIds,
              threadReplyCounts,
              rootLikeCounts,
              likedRootPostIds,
            ),
          )
          .where((t) => t.id.isNotEmpty)
          .toList();
    } catch (e) {
      debugPrint('fetchForumThreads: $e');
      return [];
    }
  }

  static Future<List<ForumPost>> fetchForumPosts(
    String threadId, {
    String? viewerStaffLookupKey,
  }) async {
    if (!_enabled) return [];
    final tid = threadId.trim();
    if (tid.isEmpty) return [];
    try {
      final res = await PostgrestClient.instance
          .from('forum_post')
          .select()
          .eq('thread_id', tid)
          .order('depth', ascending: true)
          .order('created_at', ascending: true);
      final rows = (res as List)
          .map((raw) => Map<String, dynamic>.from(raw as Map))
          .where((r) => r['status']?.toString().trim() != 'Deleted')
          .toList();
      final staffKeys = rows
          .map((r) => r['created_by']?.toString().trim() ?? '')
          .where((k) => k.isNotEmpty);
      final names = await _resolveStaffDisplayNames(staffKeys);
      final postIds = rows
          .map((r) => r['id']?.toString().trim() ?? '')
          .where((id) => id.isNotEmpty)
          .toList();
      final likeCounts = <String, int>{};
      final likedPostIds = <String>{};
      if (postIds.isNotEmpty) {
        try {
          final likes = await PostgrestClient.instance
              .from('forum_post_like')
              .select('post_id,staff_id')
              .inFilter('post_id', postIds);
          final viewerStaffId = await _staffRowIdForAssigneeKey(
            viewerStaffLookupKey ?? '',
          );
          for (final raw in (likes as List)) {
            final m = Map<String, dynamic>.from(raw as Map);
            final postId = m['post_id']?.toString().trim();
            if (postId == null || postId.isEmpty) continue;
            likeCounts[postId] = (likeCounts[postId] ?? 0) + 1;
            final staffId = m['staff_id']?.toString().trim();
            if (viewerStaffId != null &&
                viewerStaffId.isNotEmpty &&
                staffId == viewerStaffId) {
              likedPostIds.add(postId);
            }
          }
        } catch (e) {
          debugPrint('fetchForumPostLikes: $e');
        }
      }
      return rows
          .map((r) => _forumPostFromRow(r, names, likeCounts, likedPostIds))
          .where((p) => p.id.isNotEmpty)
          .toList();
    } catch (e) {
      debugPrint('fetchForumPosts: $e');
      return [];
    }
  }

  static Future<List<ForumPostLikeUser>> fetchForumPostLikedBy(
    String postId,
  ) async {
    if (!_enabled) return [];
    final pid = postId.trim();
    if (pid.isEmpty) return [];
    try {
      final res = await PostgrestClient.instance
          .from('forum_post_like')
          .select('staff_id,created_at')
          .eq('post_id', pid)
          .order('created_at', ascending: true);
      final rows = (res as List)
          .map((raw) => Map<String, dynamic>.from(raw as Map))
          .toList();
      final staffIds = rows
          .map((r) => r['staff_id']?.toString().trim() ?? '')
          .where((id) => id.isNotEmpty)
          .toList();
      final names = await _resolveStaffDisplayNames(staffIds);
      return [
        for (final row in rows)
          if ((row['staff_id']?.toString().trim() ?? '').isNotEmpty)
            ForumPostLikeUser(
              staffId: row['staff_id'].toString().trim(),
              displayName:
                  names[row['staff_id'].toString().trim()] ??
                  row['staff_id'].toString().trim(),
              likedAt: _parseDateTimeNullable(row['created_at']),
            ),
      ];
    } catch (e) {
      debugPrint('fetchForumPostLikedBy: $e');
      return [];
    }
  }

  static Future<String?> setForumPostLike({
    required String postId,
    required bool liked,
    String? staffLookupKey,
  }) async {
    if (!_enabled) return 'Database not configured';
    final pid = postId.trim();
    if (pid.isEmpty) return 'Post id is required.';
    try {
      final staffId = await _staffRowIdForAssigneeKey(staffLookupKey ?? '');
      if (staffId == null || staffId.isEmpty) {
        return 'Sign in again to like this post.';
      }
      if (liked) {
        try {
          await PostgrestClient.instance.from('forum_post_like').insert({
            'id': const Uuid().v4(),
            'post_id': pid,
            'staff_id': staffId,
            'created_at': HkTime.timestampForDb(),
          });
        } catch (e) {
          final msg = e.toString().toLowerCase();
          if (!msg.contains('duplicate') && !msg.contains('23505')) {
            rethrow;
          }
        }
      } else {
        await PostgrestClient.instance
            .from('forum_post_like')
            .delete()
            .eq('post_id', pid)
            .eq('staff_id', staffId);
      }
      return null;
    } catch (e) {
      return e.toString();
    }
  }

  static Future<({String? staffUuid, String? appId, String? name})>
  fetchStaffIdentityByEmail(String email) async {
    if (!_enabled) return (staffUuid: null, appId: null, name: null);
    final target = email.trim().toLowerCase();
    if (target.isEmpty) return (staffUuid: null, appId: null, name: null);
    try {
      final res = await PostgrestClient.instance
          .from('staff')
          .select('id,app_id,name,email')
          .eq('email', target)
          .maybeSingle();
      if (res == null) return (staffUuid: null, appId: null, name: null);
      final row = Map<String, dynamic>.from(res as Map);
      return (
        staffUuid: row['id']?.toString().trim(),
        appId: row['app_id']?.toString().trim(),
        name: row['name']?.toString().trim(),
      );
    } catch (e) {
      debugPrint('fetchStaffIdentityByEmail: $e');
      return (staffUuid: null, appId: null, name: null);
    }
  }

  static Future<String?> createForumThread({
    required String title,
    required String content,
    required String category,
    String status = 'Open',
    String? threadIdOverride,
    String? rootPostIdOverride,
    String? creatorStaffLookupKey,
  }) async {
    if (!_enabled) return 'Database not configured';
    final t = title.trim();
    final c = content.trim();
    if (t.isEmpty) return 'Title is required.';
    if (c.isEmpty) return 'Content is required.';
    try {
      final staffId = await _staffRowIdForAssigneeKey(
        creatorStaffLookupKey ?? '',
      );
      final threadId = threadIdOverride?.trim().isNotEmpty == true
          ? threadIdOverride!.trim()
          : const Uuid().v4();
      final rootPostId = rootPostIdOverride?.trim().isNotEmpty == true
          ? rootPostIdOverride!.trim()
          : const Uuid().v4();
      final now = HkTime.timestampForDb();
      await PostgrestClient.instance.from('forum_thread').insert({
        'id': threadId,
        'title': t,
        'category': category.trim().isEmpty ? 'General' : category.trim(),
        'status': status.trim().isEmpty ? 'Open' : status.trim(),
        'created_by': staffId,
        'created_at': now,
        'updated_by': staffId,
        'updated_at': now,
      });
      await PostgrestClient.instance.from('forum_post').insert({
        'id': rootPostId,
        'thread_id': threadId,
        'parent_post_id': null,
        'depth': 0,
        'content': c,
        'created_by': staffId,
        'created_at': now,
      });
      return null;
    } catch (e) {
      return e.toString();
    }
  }

  static Future<({String? error, ForumPost? post})> createForumReply({
    required String threadId,
    required String parentPostId,
    required int parentDepth,
    required String content,
    String? creatorStaffLookupKey,
  }) async {
    if (!_enabled) return (error: 'Database not configured', post: null);
    final tid = threadId.trim();
    final pid = parentPostId.trim();
    final c = content.trim();
    if (tid.isEmpty || pid.isEmpty) {
      return (error: 'Thread and parent post are required.', post: null);
    }
    if (c.isEmpty) return (error: 'Reply content is required.', post: null);
    final depth = parentDepth + 1;
    if (depth > 2) {
      return (error: 'Replies can only go up to level 2.', post: null);
    }
    try {
      final staffId = await _staffRowIdForAssigneeKey(
        creatorStaffLookupKey ?? '',
      );
      final now = HkTime.timestampForDb();
      final replyId = const Uuid().v4();
      await PostgrestClient.instance.from('forum_post').insert({
        'id': replyId,
        'thread_id': tid,
        'parent_post_id': pid,
        'depth': depth,
        'content': c,
        'created_by': staffId,
        'created_at': now,
      });
      await PostgrestClient.instance
          .from('forum_thread')
          .update({'updated_by': staffId, 'updated_at': now})
          .eq('id', tid);
      return (
        error: null,
        post: ForumPost(
          id: replyId,
          threadId: tid,
          parentPostId: pid,
          depth: depth,
          content: c,
          status: 'Active',
          createdBy: staffId,
          createdAt: DateTime.tryParse(now),
        ),
      );
    } catch (e) {
      return (error: e.toString(), post: null);
    }
  }

  static Future<String?> updateForumThreadStatus({
    required String threadId,
    required String status,
    String? updaterStaffLookupKey,
  }) async {
    if (!_enabled) return 'Database not configured';
    final id = threadId.trim();
    final next = status.trim();
    const allowed = {'Open', 'Resolved', 'Closed'};
    if (id.isEmpty) return 'Discussion is required.';
    if (!allowed.contains(next)) return 'Choose Open, Resolved, or Closed.';
    try {
      final staffId = await _staffRowIdForAssigneeKey(
        updaterStaffLookupKey ?? '',
      );
      await PostgrestClient.instance.from('forum_thread').update({
        'status': next,
        'updated_by': staffId,
        'updated_at': HkTime.timestampForDb(),
      }).eq('id', id);
      return null;
    } catch (e) {
      return e.toString();
    }
  }

  static Future<String?> updateForumPost({
    required String postId,
    required String threadId,
    required String content,
    required String status,
    String? threadTitle,
    String? threadCategory,
    String? threadStatus,
    String? updaterStaffLookupKey,
  }) async {
    if (!_enabled) return 'Database not configured';
    final pid = postId.trim();
    final tid = threadId.trim();
    final c = content.trim();
    if (pid.isEmpty || tid.isEmpty) return 'Post and thread are required.';
    if (c.isEmpty) return 'Content is required.';
    try {
      final staffId = await _staffRowIdForAssigneeKey(
        updaterStaffLookupKey ?? '',
      );
      final now = HkTime.timestampForDb();
      await PostgrestClient.instance
          .from('forum_post')
          .update({
            'content': c,
            'status': status.trim().isEmpty ? 'Active' : status.trim(),
            'updated_by': staffId,
            'updated_at': now,
          })
          .eq('id', pid);
      final threadUpdate = <String, dynamic>{
        'updated_by': staffId,
        'updated_at': now,
      };
      if (threadTitle != null) {
        final title = threadTitle.trim();
        if (title.isEmpty) return 'Title is required.';
        threadUpdate['title'] = title;
      }
      if (threadCategory != null) {
        threadUpdate['category'] = threadCategory.trim().isEmpty
            ? 'General'
            : threadCategory.trim();
      }
      if (threadStatus != null) {
        threadUpdate['status'] = threadStatus.trim().isEmpty
            ? 'Open'
            : threadStatus.trim();
      }
      await PostgrestClient.instance
          .from('forum_thread')
          .update(threadUpdate)
          .eq('id', tid);
      return null;
    } catch (e) {
      return e.toString();
    }
  }

  static Future<String?> softDeleteForumPostCascade({
    required String postId,
    String? updaterStaffLookupKey,
  }) async {
    if (!_enabled) return 'Database not configured';
    final pid = postId.trim();
    if (pid.isEmpty) return 'Post is required.';
    try {
      final staffId = await _staffRowIdForAssigneeKey(
        updaterStaffLookupKey ?? '',
      );
      if (staffId == null || staffId.isEmpty) {
        return 'Sign in again to remove this discussion item.';
      }

      final rawPost = await PostgrestClient.instance
          .from('forum_post')
          .select('id,thread_id,parent_post_id,depth,status,created_by')
          .eq('id', pid)
          .maybeSingle();
      if (rawPost == null) return 'Discussion item was not found.';
      final post = Map<String, dynamic>.from(rawPost as Map);
      final creator = post['created_by']?.toString().trim();
      if (creator == null || creator.isEmpty || creator != staffId) {
        return 'Only the creator can remove this discussion item.';
      }
      final threadId = post['thread_id']?.toString().trim();
      if (threadId == null || threadId.isEmpty) {
        return 'Discussion thread is required.';
      }

      final depth = _flexIntFromRow(post['depth']);
      final ids = <String>{pid};
      if (depth <= 0) {
        final descendants = await PostgrestClient.instance
            .from('forum_post')
            .select('id')
            .eq('thread_id', threadId);
        for (final raw in (descendants as List)) {
          final id = (raw as Map)['id']?.toString().trim();
          if (id != null && id.isNotEmpty) ids.add(id);
        }
      } else if (depth == 1) {
        final children = await PostgrestClient.instance
            .from('forum_post')
            .select('id')
            .eq('parent_post_id', pid);
        for (final raw in (children as List)) {
          final id = (raw as Map)['id']?.toString().trim();
          if (id != null && id.isNotEmpty) ids.add(id);
        }
      }

      final now = HkTime.timestampForDb();
      await PostgrestClient.instance
          .from('forum_post')
          .update({
            'status': 'Deleted',
            'updated_by': staffId,
            'updated_at': now,
          })
          .inFilter('id', ids.toList());

      final threadUpdate = <String, dynamic>{
        'updated_by': staffId,
        'updated_at': now,
      };
      if (depth <= 0) threadUpdate['status'] = 'Deleted';
      await PostgrestClient.instance
          .from('forum_thread')
          .update(threadUpdate)
          .eq('id', threadId);
      return null;
    } catch (e) {
      return e.toString();
    }
  }

  static String _proposalRaisedByStage(String? raw) {
    switch ((raw ?? '').trim()) {
      case '':
      case 'Noted':
      case 'In discussion':
      case 'Taken up':
        return 'Requested';
      default:
        return raw!.trim();
    }
  }

  static String _proposalRaisedOnStage(String? raw) {
    switch ((raw ?? '').trim()) {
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
        return raw!.trim();
    }
  }

  static String _proposalSolutionRecord(String? raw) {
    switch ((raw ?? '').trim()) {
      case '':
      case 'Noted':
      case 'Suggested':
        return 'Drafted';
      case 'Not able to take up':
      case 'In discussion':
        return 'Reviewing';
      case 'Agreed':
        return 'Chosen';
      case 'Closed':
        return 'Set aside';
      default:
        return raw!.trim();
    }
  }

  static DateTime? _proposalDate(Object? raw) {
    final text = raw?.toString().trim() ?? '';
    if (text.isEmpty) return null;
    final parsed = DateTime.tryParse(text);
    if (parsed == null) return null;
    return DateTime(parsed.year, parsed.month, parsed.day);
  }

  static String? _proposalDateText(DateTime? date) {
    if (date == null) return null;
    final m = date.month.toString().padLeft(2, '0');
    final d = date.day.toString().padLeft(2, '0');
    return '${date.year}-$m-$d';
  }

  static Future<Map<String, String>> _proposalStaffNames(
    Iterable<String?> ids,
  ) async {
    final wanted = ids
        .map((id) => id?.trim() ?? '')
        .where((id) => id.isNotEmpty)
        .toSet();
    if (wanted.isEmpty) return const {};
    final rows = await PostgrestClient.instance
        .from('staff')
        .select('id, name')
        .inFilter('id', wanted.toList());
    final names = <String, String>{};
    for (final raw in (rows as List)) {
      final row = Map<String, dynamic>.from(raw as Map);
      final id = row['id']?.toString() ?? '';
      if (id.isEmpty) continue;
      names[id] = row['name']?.toString().trim() ?? '';
    }
    return names;
  }

  static const _proposalSelect =
      'id, title, request, created_by, raised_on_representative, date_wanted, answer_date_wanted, date_developed_deployed, answer_date_developed, agreed_date, raised_by_record, raised_on_record, created_at, updated_at';

  static bool _proposalStaffHit(String? value, Set<String> keys) {
    final v = value?.trim();
    if (v == null || v.isEmpty) return false;
    if (keys.contains(v)) return true;
    final lower = v.toLowerCase();
    for (final key in keys) {
      if (key.toLowerCase() == lower) return true;
    }
    return false;
  }

  static String _proposalKey(String? value) => value?.trim().toLowerCase() ?? '';

  /// Staff who make a proposal visible: the viewer, their subordinates, and
  /// everyone in an office whose boss office is the viewer's office.
  static Future<Set<String>> _proposalVisibilityStaffUuids(
    TaskFetchVisibility visibility,
  ) async {
    final ids = <String>{...visibility.staffUuidsForAssigneeFilter};
    try {
      final db = PostgrestClient.instance;
      final staffRows = await db.from('staff').select('id, app_id, team_id');
      final teamRows = await db.from('team').select('team_id, office_id');
      final officeRows = await db
          .from('office')
          .select('office_id, boss_office_id');
      final officeByTeam = <String, String>{};
      final staffList = staffRows as List;
      for (final raw in (teamRows as List)) {
        final row = Map<String, dynamic>.from(raw as Map);
        final team = _proposalKey(row['team_id']?.toString());
        final office = row['office_id']?.toString().trim() ?? '';
        if (team.isNotEmpty && office.isNotEmpty) officeByTeam[team] = office;
      }
      final viewerUuid = _proposalKey(visibility.supervisorStaffUuid);
      final viewerApp = _proposalKey(visibility.supervisorStaffAppId);
      String? viewerOffice;
      for (final raw in staffList) {
        final row = Map<String, dynamic>.from(raw as Map);
        final id = _proposalKey(row['id']?.toString());
        final app = _proposalKey(row['app_id']?.toString());
        if (id != viewerUuid && app != viewerApp) continue;
        viewerOffice = officeByTeam[_proposalKey(row['team_id']?.toString())];
        break;
      }
      final boss = _proposalKey(viewerOffice);
      if (boss.isEmpty) return ids;
      final covered = <String>{};
      for (final raw in (officeRows as List)) {
        final row = Map<String, dynamic>.from(raw as Map);
        if (_proposalKey(row['boss_office_id']?.toString()) != boss) continue;
        final office = _proposalKey(row['office_id']?.toString());
        if (office.isNotEmpty) covered.add(office);
      }
      if (covered.isEmpty) return ids;
      for (final raw in staffList) {
        final row = Map<String, dynamic>.from(raw as Map);
        final office = _proposalKey(
          officeByTeam[_proposalKey(row['team_id']?.toString())],
        );
        if (!covered.contains(office)) continue;
        final id = row['id']?.toString().trim() ?? '';
        if (id.isNotEmpty) ids.add(id);
      }
    } catch (e, st) {
      debugPrint('proposal boss office visibility: $e\n$st');
    }
    return ids;
  }

  /// Proposal ids where the viewer, a subordinate, or someone in an office
  /// under the viewer's boss office is the creator, the raised-on
  /// representative, or on either list.
  static Future<Set<String>> _visibleProposalIds(
    TaskFetchVisibility visibility,
  ) async {
    final uuids = (await _proposalVisibilityStaffUuids(visibility)).toList();
    if (uuids.isEmpty) return {};
    final ids = <String>{};
    void absorb(dynamic res, String field) {
      for (final raw in (res as List)) {
        final id = (raw as Map)[field]?.toString().trim();
        if (id != null && id.isNotEmpty) ids.add(id);
      }
    }

    const chunkSize = 40;
    for (var i = 0; i < uuids.length; i += chunkSize) {
      final chunk = uuids.sublist(i, min(i + chunkSize, uuids.length));
      try {
        absorb(
          await PostgrestClient.instance
              .from('proposal_member')
              .select('proposal_id')
              .inFilter('staff_id', chunk),
          'proposal_id',
        );
      } catch (e, st) {
        debugPrint('fetchProposals members: $e\n$st');
      }
      try {
        absorb(
          await PostgrestClient.instance
              .from('proposal')
              .select('id')
              .inFilter('created_by', chunk),
          'id',
        );
      } catch (e, st) {
        debugPrint('fetchProposals created_by: $e\n$st');
      }
      try {
        absorb(
          await PostgrestClient.instance
              .from('proposal')
              .select('id')
              .inFilter('raised_on_representative', chunk),
          'id',
        );
      } catch (e, st) {
        debugPrint('fetchProposals raised_on_representative: $e\n$st');
      }
    }
    return ids;
  }

  /// When [visibility] is null, every proposal is returned. That is the super
  /// admin view. Otherwise the viewer sees a proposal they or a subordinate
  /// are on, and every proposal created or assigned to an office that names
  /// the viewer's office as its boss office.
  static Future<List<ProposalRecord>> fetchProposals({
    TaskFetchVisibility? visibility,
  }) async {
    if (!_enabled) return const [];
    visibility = await enrichTaskFetchVisibility(visibility);
    if (visibility != null && !visibility.isConfigured) return const [];
    final db = PostgrestClient.instance;
    if (visibility == null) {
      final rows = await db
          .from('proposal')
          .select(_proposalSelect)
          .order('updated_at', ascending: false);
      return _withProposalListFields([
        for (final raw in (rows as List))
          _proposalFromRow(Map<String, dynamic>.from(raw as Map)),
      ]);
    }
    final ids = (await _visibleProposalIds(visibility)).toList();
    if (ids.isEmpty) return const [];
    final byId = <String, ProposalRecord>{};
    const chunkSize = 80;
    for (var i = 0; i < ids.length; i += chunkSize) {
      final chunk = ids.sublist(i, min(i + chunkSize, ids.length));
      final rows = await db
          .from('proposal')
          .select(_proposalSelect)
          .inFilter('id', chunk);
      for (final raw in (rows as List)) {
        final proposal = _proposalFromRow(
          Map<String, dynamic>.from(raw as Map),
        );
        if (proposal.id.isNotEmpty) byId[proposal.id] = proposal;
      }
    }
    final list = byId.values.toList()
      ..sort((a, b) {
        final au = a.updatedAt ?? a.createdAt;
        final bu = b.updatedAt ?? b.createdAt;
        if (au == null && bu == null) return 0;
        if (au == null) return 1;
        if (bu == null) return -1;
        return bu.compareTo(au);
      });
    return _withProposalListFields(list);
  }

  static Future<List<ProposalRecord>> _withProposalListFields(
    List<ProposalRecord> list,
  ) async {
    if (list.isEmpty) return list;
    final staffIds = [
      for (final proposal in list) ...[
        proposal.createdBy,
        proposal.raisedOnRepresentative,
      ],
    ];
    final names = await _proposalStaffNames(staffIds);
    final places = await _proposalStaffPlaces(staffIds);
    final proposalIds = [for (final proposal in list) proposal.id];
    final meetings = await _proposalListMeetings(proposalIds);
    final work = await _proposalListWorkCounts(proposalIds);
    ({String office, String team}) placeOf(String? id) =>
        places[id?.trim() ?? ''] ?? (office: '', team: '');
    return [
      for (final proposal in list)
        proposal.copyWithListFields(
          raisedByRepName: names[proposal.createdBy ?? ''] ?? '',
          raisedOnRepName: names[proposal.raisedOnRepresentative ?? ''] ?? '',
          raisedByOffice: placeOf(proposal.createdBy).office,
          raisedByTeam: placeOf(proposal.createdBy).team,
          raisedOnOffice: placeOf(proposal.raisedOnRepresentative).office,
          raisedOnTeam: placeOf(proposal.raisedOnRepresentative).team,
          meetings: meetings[proposal.id] ?? const [],
          workCompleted: work[proposal.id]?.completed ?? 0,
          workCount: work[proposal.id]?.count ?? 0,
        ),
    ];
  }

  /// Office and team of a staff row. `staff.team_id` may be `team.id` or `team.team_id`.
  static Future<Map<String, ({String office, String team})>> _proposalStaffPlaces(
    Iterable<String?> ids,
  ) async {
    final wanted = ids
        .map((id) => id?.trim() ?? '')
        .where((id) => id.isNotEmpty)
        .toSet();
    if (wanted.isEmpty) return const {};
    try {
      final db = PostgrestClient.instance;
      final staffRows = await db
          .from('staff')
          .select('id, team_id')
          .inFilter('id', wanted.toList());
      List<Map<String, dynamic>> teamRows;
      try {
        final res = await db
            .from('team')
            .select('id, team_id, team_name, office_id');
        teamRows = [
          for (final raw in (res as List)) Map<String, dynamic>.from(raw as Map),
        ];
      } catch (_) {
        final res = await db.from('team').select('team_id, team_name, office_id');
        teamRows = [
          for (final raw in (res as List)) Map<String, dynamic>.from(raw as Map),
        ];
      }
      final officeRows = await db.from('office').select('office_id, office_name');
      final teamByKey = <String, ({String name, String officeId})>{};
      for (final row in teamRows) {
        final name = row['team_name']?.toString().trim() ?? '';
        final officeId = row['office_id']?.toString().trim() ?? '';
        final place = (name: name, officeId: officeId);
        for (final key in [row['id'], row['team_id']]) {
          final text = key?.toString().trim().toLowerCase() ?? '';
          if (text.isNotEmpty) teamByKey[text] = place;
        }
      }
      final officeByKey = <String, String>{};
      for (final raw in (officeRows as List)) {
        final row = Map<String, dynamic>.from(raw as Map);
        final id = row['office_id']?.toString().trim().toLowerCase() ?? '';
        final name = row['office_name']?.toString().trim() ?? '';
        if (id.isNotEmpty) officeByKey[id] = name;
      }
      final out = <String, ({String office, String team})>{};
      for (final raw in (staffRows as List)) {
        final row = Map<String, dynamic>.from(raw as Map);
        final id = row['id']?.toString().trim() ?? '';
        if (id.isEmpty) continue;
        final teamKey = row['team_id']?.toString().trim().toLowerCase() ?? '';
        final team = teamByKey[teamKey];
        final officeId = team?.officeId.toLowerCase() ?? '';
        out[id] = (
          office: officeByKey[officeId] ?? '',
          team: team?.name ?? '',
        );
      }
      return out;
    } catch (e, st) {
      debugPrint('_proposalStaffPlaces: $e\n$st');
      return const {};
    }
  }

  /// Completed and total linked tasks and sub-tasks for each proposal.
  /// Paused, deleted, and missing work is left out, the same as the slide.
  static Future<Map<String, ({int completed, int count})>>
  _proposalListWorkCounts(List<String> proposalIds) async {
    final ids = proposalIds.where((id) => id.trim().isNotEmpty).toList();
    if (ids.isEmpty) return const {};
    try {
      final db = PostgrestClient.instance;
      const chunkSize = 80;
      final solutionProposal = <String, String>{};
      for (var i = 0; i < ids.length; i += chunkSize) {
        final chunk = ids.sublist(i, min(i + chunkSize, ids.length));
        final rows = await db
            .from('proposal_solution')
            .select('id, proposal_id')
            .inFilter('proposal_id', chunk);
        for (final raw in (rows as List)) {
          final row = Map<String, dynamic>.from(raw as Map);
          final solutionId = row['id']?.toString().trim() ?? '';
          final proposalId = row['proposal_id']?.toString().trim() ?? '';
          if (solutionId.isEmpty || proposalId.isEmpty) continue;
          solutionProposal[solutionId] = proposalId;
        }
      }
      if (solutionProposal.isEmpty) return const {};
      final solutionIds = solutionProposal.keys.toList();
      final links = <({String proposalId, String taskId, String subtaskId})>[];
      for (var i = 0; i < solutionIds.length; i += chunkSize) {
        final chunk = solutionIds.sublist(i, min(i + chunkSize, solutionIds.length));
        final rows = await db
            .from('proposal_solution_link')
            .select('solution_id, task_id, subtask_id')
            .inFilter('solution_id', chunk);
        for (final raw in (rows as List)) {
          final row = Map<String, dynamic>.from(raw as Map);
          final solutionId = row['solution_id']?.toString().trim() ?? '';
          final proposalId = solutionProposal[solutionId] ?? '';
          if (proposalId.isEmpty) continue;
          links.add((
            proposalId: proposalId,
            taskId: row['task_id']?.toString().trim() ?? '',
            subtaskId: row['subtask_id']?.toString().trim() ?? '',
          ));
        }
      }
      final taskFacts = await _proposalWorkFacts('task', {
        for (final link in links)
          if (link.subtaskId.isEmpty && link.taskId.isNotEmpty) link.taskId,
      });
      final subtaskFacts = await _proposalWorkFacts('subtask', {
        for (final link in links)
          if (link.subtaskId.isNotEmpty) link.subtaskId,
      });
      final out = <String, ({int completed, int count})>{};
      for (final link in links) {
        final fact = link.subtaskId.isNotEmpty
            ? subtaskFacts[link.subtaskId]
            : taskFacts[link.taskId];
        if (fact == null || !proposalWorkCanLink(fact.workStatus)) continue;
        final current = out[link.proposalId] ?? (completed: 0, count: 0);
        out[link.proposalId] = (
          completed: current.completed + (fact.workStatus == 'Completed' ? 1 : 0),
          count: current.count + 1,
        );
      }
      return out;
    } catch (e, st) {
      debugPrint('_proposalListWorkCounts: $e\n$st');
      return const {};
    }
  }

  static Future<Map<String, List<ProposalMeeting>>> _proposalListMeetings(
    List<String> proposalIds,
  ) async {
    final ids = proposalIds.where((id) => id.trim().isNotEmpty).toList();
    if (ids.isEmpty) return const {};
    final rows = <Map<String, dynamic>>[];
    const chunkSize = 80;
    final db = PostgrestClient.instance;
    for (var i = 0; i < ids.length; i += chunkSize) {
      final chunk = ids.sublist(i, min(i + chunkSize, ids.length));
      final res = await db
          .from('proposal_meeting')
          .select(
            'id, proposal_id, meeting_date, summary, raised_by_agreement, raised_on_agreement, created_at',
          )
          .inFilter('proposal_id', chunk);
      for (final raw in (res as List)) {
        rows.add(Map<String, dynamic>.from(raw as Map));
      }
    }
    final actions = <String, List<Map<String, dynamic>>>{};
    final meetingIds = [
      for (final row in rows)
        if ((row['id']?.toString() ?? '').isNotEmpty) row['id'].toString(),
    ];
    for (var i = 0; i < meetingIds.length; i += chunkSize) {
      final chunk = meetingIds.sublist(i, min(i + chunkSize, meetingIds.length));
      final res = await db
          .from('proposal_meeting_action')
          .select('meeting_id, body, sort_order')
          .inFilter('meeting_id', chunk);
      for (final raw in (res as List)) {
        final row = Map<String, dynamic>.from(raw as Map);
        final id = row['meeting_id']?.toString() ?? '';
        actions.putIfAbsent(id, () => []).add(row);
      }
    }
    int byTime(Map<String, dynamic> a, Map<String, dynamic> b) {
      final ad = _proposalDate(a['meeting_date']);
      final bd = _proposalDate(b['meeting_date']);
      if (ad != null && bd != null) {
        final cmp = ad.compareTo(bd);
        if (cmp != 0) return cmp;
      } else if (ad == null && bd != null) {
        return 1;
      } else if (ad != null && bd == null) {
        return -1;
      }
      final ac = DateTime.tryParse(a['created_at']?.toString() ?? '') ??
          DateTime.fromMillisecondsSinceEpoch(0);
      final bc = DateTime.tryParse(b['created_at']?.toString() ?? '') ??
          DateTime.fromMillisecondsSinceEpoch(0);
      return ac.compareTo(bc);
    }

    final grouped = <String, List<Map<String, dynamic>>>{};
    for (final row in rows) {
      final id = row['proposal_id']?.toString() ?? '';
      grouped.putIfAbsent(id, () => []).add(row);
    }
    final result = <String, List<ProposalMeeting>>{};
    for (final entry in grouped.entries) {
      final ordered = entry.value..sort(byTime);
      result[entry.key] = [
        for (final row in ordered)
          ProposalMeeting(
            id: row['id']?.toString() ?? '',
            meetingDate: _proposalDate(row['meeting_date']),
            summary: row['summary']?.toString() ?? '',
            actions: _proposalActionBodies(actions[row['id']?.toString() ?? '']),
            raisedByAgreement: row['raised_by_agreement']?.toString() ?? '',
            raisedOnAgreement: row['raised_on_agreement']?.toString() ?? '',
          ),
      ];
    }
    return result;
  }

  static List<String> _proposalActionBodies(List<Map<String, dynamic>>? rows) {
    if (rows == null || rows.isEmpty) return const [];
    final ordered = [...rows]..sort((a, b) {
      final as = (a['sort_order'] as num?)?.toInt() ?? 0;
      final bs = (b['sort_order'] as num?)?.toInt() ?? 0;
      return as.compareTo(bs);
    });
    return [for (final row in ordered) row['body']?.toString() ?? ''];
  }

  static ProposalRecord _proposalFromRow(Map<String, dynamic> row) {
    return ProposalRecord(
      id: row['id']?.toString() ?? '',
      title: row['title']?.toString() ?? '',
      request: row['request']?.toString() ?? '',
      createdBy: row['created_by']?.toString(),
      raisedOnRepresentative: row['raised_on_representative']?.toString(),
      dateWanted: _proposalDate(row['date_wanted']),
      answerDateWanted: row['answer_date_wanted']?.toString() ?? '',
      dateDeveloped: _proposalDate(row['date_developed_deployed']),
      answerDateDeveloped: row['answer_date_developed']?.toString() ?? '',
      agreedDate: proposalAgreedDate(
        dateWanted: _proposalDate(row['date_wanted']),
        dateDeveloped: _proposalDate(row['date_developed_deployed']),
      ),
      raisedByRecord: _proposalRaisedByStage(row['raised_by_record']?.toString()),
      raisedOnRecord: _proposalRaisedOnStage(row['raised_on_record']?.toString()),
      createdAt: DateTime.tryParse(row['created_at']?.toString() ?? ''),
      updatedAt: DateTime.tryParse(row['updated_at']?.toString() ?? ''),
    );
  }

  static Future<ProposalDetail?> fetchProposalDetail(
    String proposalId, {
    TaskFetchVisibility? visibility,
  }) async {
    if (!_enabled) return null;
    final id = proposalId.trim();
    if (id.isEmpty) return null;
    final row = await PostgrestClient.instance
        .from('proposal')
        .select(_proposalSelect)
        .eq('id', id)
        .maybeSingle();
    if (row == null) return null;
    final proposal = _proposalFromRow(row);
    final memberRows = await PostgrestClient.instance
        .from('proposal_member')
        .select('staff_id, side')
        .eq('proposal_id', id);
    final commentRows = await PostgrestClient.instance
        .from('proposal_comment')
        .select('id, body, created_by, created_at')
        .eq('proposal_id', id)
        .order('created_at');
    final meetingRows = await PostgrestClient.instance
        .from('proposal_meeting')
        .select(
          'id, meeting_date, summary, raised_by_agreement, raised_on_agreement, combined_agreement, created_by, created_at',
        )
        .eq('proposal_id', id)
        .order('meeting_date', ascending: true)
        .order('created_at', ascending: true);
    final meetings = <ProposalMeeting>[];
    for (final raw in (meetingRows as List)) {
      final meeting = Map<String, dynamic>.from(raw as Map);
      final meetingId = meeting['id']?.toString() ?? '';
      final actionRows = await PostgrestClient.instance
          .from('proposal_meeting_action')
          .select('body, sort_order')
          .eq('meeting_id', meetingId)
          .order('sort_order');
      meetings.add(
        ProposalMeeting(
          id: meetingId,
          meetingDate: _proposalDate(meeting['meeting_date']),
          summary: meeting['summary']?.toString() ?? '',
          actions: [
            for (final action in (actionRows as List))
              Map<String, dynamic>.from(action as Map)['body']?.toString() ??
                  '',
          ],
          raisedByAgreement: meeting['raised_by_agreement']?.toString() ?? '',
          raisedOnAgreement: meeting['raised_on_agreement']?.toString() ?? '',
          combinedAgreement: meeting['combined_agreement']?.toString() ?? '',
          createdBy: meeting['created_by']?.toString(),
        ),
      );
    }
    final solutionRows = await PostgrestClient.instance
        .from('proposal_solution')
        .select('id, plan, solution_record, solution_date, sort_order')
        .eq('proposal_id', id)
        .order('sort_order');
    final solutions = <ProposalSolution>[];
    for (final raw in (solutionRows as List)) {
      final solution = Map<String, dynamic>.from(raw as Map);
      final solutionId = solution['id']?.toString() ?? '';
      final linkRows = await PostgrestClient.instance
          .from('proposal_solution_link')
          .select('task_id, subtask_id, label')
          .eq('solution_id', solutionId);
      solutions.add(
        ProposalSolution(
          id: solutionId,
          plan: solution['plan']?.toString() ?? '',
          record: _proposalSolutionRecord(
            solution['solution_record']?.toString(),
          ),
          date: _proposalDate(solution['solution_date']),
          sortOrder: (solution['sort_order'] as num?)?.toInt() ?? 0,
          links: [
            for (final link in (linkRows as List))
              ProposalSolutionLink(
                taskId: Map<String, dynamic>.from(link as Map)['task_id']
                    ?.toString(),
                subtaskId: Map<String, dynamic>.from(link)['subtask_id']
                    ?.toString(),
                label:
                    Map<String, dynamic>.from(link)['label']?.toString() ?? '',
              ),
          ],
        ),
      );
    }
    final memberList = memberRows as List;
    visibility = await enrichTaskFetchVisibility(visibility);
    if (visibility != null) {
      final keys = visibility.isConfigured
          ? await _proposalVisibilityStaffUuids(visibility)
          : const <String>{};
      final visible = keys.isNotEmpty &&
          (_proposalStaffHit(proposal.createdBy, keys) ||
              _proposalStaffHit(proposal.raisedOnRepresentative, keys) ||
              memberList.any(
                (raw) => _proposalStaffHit(
                  Map<String, dynamic>.from(raw as Map)['staff_id']?.toString(),
                  keys,
                ),
              ));
      if (!visible) return null;
    }
    final commentList = commentRows as List;
    final nameIds = <String?>[
      proposal.createdBy,
      proposal.raisedOnRepresentative,
      for (final raw in memberList)
        Map<String, dynamic>.from(raw as Map)['staff_id']?.toString(),
      for (final raw in commentList)
        Map<String, dynamic>.from(raw as Map)['created_by']?.toString(),
    ];
    final names = await _proposalStaffNames(nameIds);
    Map<String, dynamic> rowOf(Object? raw) =>
        Map<String, dynamic>.from(raw as Map);
    return ProposalDetail(
      proposal: proposal,
      members: [
        for (final raw in memberList)
          ProposalMember(
            staffId: rowOf(raw)['staff_id']?.toString() ?? '',
            side: rowOf(raw)['side']?.toString() ?? '',
            name: names[rowOf(raw)['staff_id']?.toString() ?? ''] ?? '',
          ),
      ],
      comments: [
        for (final raw in commentList)
          ProposalComment(
            id: rowOf(raw)['id']?.toString() ?? '',
            body: rowOf(raw)['body']?.toString() ?? '',
            createdBy: rowOf(raw)['created_by']?.toString(),
            authorName: names[rowOf(raw)['created_by']?.toString() ?? ''] ?? '',
            createdAt: DateTime.tryParse(
              rowOf(raw)['created_at']?.toString() ?? '',
            ),
          ),
      ],
      meetings: meetings,
      solutions: await _withProposalLinkDueDates(solutions),
    );
  }

  static Future<List<ProposalSolution>> _withProposalLinkDueDates(
    List<ProposalSolution> solutions,
  ) async {
    final taskIds = <String>{};
    final subtaskIds = <String>{};
    for (final solution in solutions) {
      for (final link in solution.links) {
        final subtaskId = link.subtaskId?.trim() ?? '';
        final taskId = link.taskId?.trim() ?? '';
        if (subtaskId.isNotEmpty) {
          subtaskIds.add(subtaskId);
        } else if (taskId.isNotEmpty) {
          taskIds.add(taskId);
        }
      }
    }
    final taskDue = await _proposalWorkFacts('task', taskIds);
    final subtaskDue = await _proposalWorkFacts('subtask', subtaskIds);
    return [
      for (final solution in solutions)
        ProposalSolution(
          id: solution.id,
          plan: solution.plan,
          record: solution.record,
          date: null,
          sortOrder: solution.sortOrder,
          links: [
            for (final link in solution.links)
              if (_proposalLinkFact(link, taskDue, subtaskDue)
                  case final fact?)
                if (proposalWorkCanLink(fact.workStatus))
                  ProposalSolutionLink(
                    label: link.label,
                    taskId: link.taskId,
                    subtaskId: link.subtaskId,
                    dueDate: fact.due,
                    workStatus: fact.workStatus,
                  ),
          ],
        ),
    ];
  }

  static ({DateTime? due, String workStatus})? _proposalLinkFact(
    ProposalSolutionLink link,
    Map<String, ({DateTime? due, String workStatus})> taskDue,
    Map<String, ({DateTime? due, String workStatus})> subtaskDue,
  ) {
    final subtaskId = link.subtaskId?.trim() ?? '';
    if (subtaskId.isNotEmpty) return subtaskDue[subtaskId];
    return taskDue[link.taskId?.trim() ?? ''];
  }

  static Future<Map<String, ({DateTime? due, String workStatus})>>
  _proposalWorkFacts(String table, Set<String> ids) async {
    final clean = ids.where((id) => id.trim().isNotEmpty).toList();
    if (clean.isEmpty) return const {};
    final out = <String, ({DateTime? due, String workStatus})>{};
    const chunkSize = 80;
    for (var i = 0; i < clean.length; i += chunkSize) {
      final chunk = clean.sublist(i, min(i + chunkSize, clean.length));
      final rows = await PostgrestClient.instance
          .from(table)
          .select('id, due_date, status, pause_status')
          .inFilter('id', chunk);
      for (final raw in (rows as List)) {
        final row = Map<String, dynamic>.from(raw as Map);
        final id = row['id']?.toString().trim() ?? '';
        if (id.isEmpty) continue;
        out[id] = (
          due: _proposalDate(row['due_date']),
          workStatus: proposalWorkStatus(
            status: row['status']?.toString(),
            pauseStatus: row['pause_status']?.toString(),
          ),
        );
      }
    }
    return out;
  }

  /// Projects, sub-projects, tasks, and sub-tasks the raised-on representative
  /// can see, using the same task visibility as that person.
  static Future<List<ProposalWorkProject>> fetchProposalWorkTree(
    String raisedOnStaffId,
  ) async {
    if (!_enabled) return const [];
    final staffId = raisedOnStaffId.trim();
    if (staffId.isEmpty) return const [];
    final staff = await PostgrestClient.instance
        .from('staff')
        .select('id, app_id')
        .eq('id', staffId)
        .maybeSingle();
    if (staff == null) return const [];
    final appId = staff['app_id']?.toString().trim() ?? '';
    final subordinates = appId.isEmpty
        ? const <String>[]
        : await fetchSubordinateAppIdsForSupervisor(appId);
    final visibility = await enrichTaskFetchVisibility(
      TaskFetchVisibility(
        supervisorStaffAppId: appId.isEmpty ? null : appId,
        supervisorStaffUuid: staffId,
        subordinateStaffAppIds: subordinates,
      ),
    );
    if (visibility == null || !visibility.isConfigured) return const [];
    final loaded = await fetchTasks(visibility: visibility);
    if (loaded == null || loaded.tasks.isEmpty) return const [];
    final tasks = loaded.tasks
        .where((task) => task.dbStatus?.trim().toLowerCase() != 'deleted')
        .toList();
    if (tasks.isEmpty) return const [];
    final viaSubtask = loaded.taskIdsVisibleViaSubtask;
    final keys = visibility.lookupKeys;
    final subtasksByTask = await _proposalVisibleSubtasks(
      taskIds: [for (final task in tasks) task.id],
      viaSubtaskOnly: viaSubtask,
      keys: keys,
    );
    final projects = <String, List<Task>>{};
    for (final task in tasks) {
      projects.putIfAbsent(task.projectId?.trim() ?? '', () => []).add(task);
    }
    final projectIds = projects.keys.where((id) => id.isNotEmpty).toSet();
    final names = await fetchProjectSummariesByIds(projectIds);
    int byName(String a, String b) =>
        a.toLowerCase().compareTo(b.toLowerCase());
    final result = <ProposalWorkProject>[];
    for (final entry in projects.entries) {
      final projectId = entry.key;
      final projectName = projectId.isEmpty
          ? 'No project'
          : (names[projectId]?.name.trim().isNotEmpty == true
                ? names[projectId]!.name.trim()
                : '(Unnamed project)');
      final groups = <String, List<Task>>{};
      for (final task in entry.value) {
        groups.putIfAbsent(task.subprojectId?.trim() ?? '', () => []).add(task);
      }
      final subIds = groups.keys.where((id) => id.isNotEmpty).toSet();
      final subNames = await fetchSubprojectNamesByIds(subIds);
      final builtGroups = <ProposalWorkGroup>[];
      final named = groups.keys.where((id) => id.isNotEmpty).toList()
        ..sort(
          (a, b) => byName(
            subNames[a]?.trim().isNotEmpty == true
                ? subNames[a]!.trim()
                : '(Unnamed sub-project)',
            subNames[b]?.trim().isNotEmpty == true
                ? subNames[b]!.trim()
                : '(Unnamed sub-project)',
          ),
        );
      for (final subId in named) {
        final label = subNames[subId]?.trim() ?? '';
        builtGroups.add(
          _proposalWorkGroup(
            id: subId,
            name: label.isEmpty ? '(Unnamed sub-project)' : label,
            tasks: groups[subId]!,
            subtasksByTask: subtasksByTask,
          ),
        );
      }
      if (groups.containsKey('')) {
        builtGroups.add(
          _proposalWorkGroup(
            id: '',
            name: 'No sub-project',
            tasks: groups['']!,
            subtasksByTask: subtasksByTask,
          ),
        );
      }
      final visibleGroups = [
        for (final group in builtGroups)
          if (group.tasks.isNotEmpty) group,
      ];
      if (visibleGroups.isEmpty) continue;
      result.add(
        ProposalWorkProject(
          id: projectId,
          name: projectName,
          groups: visibleGroups,
        ),
      );
    }
    result.sort((a, b) => byName(a.name, b.name));
    final namedProjects = [
      for (final project in result)
        if (project.id.isNotEmpty) project,
    ];
    final noProject = [
      for (final project in result)
        if (project.id.isEmpty) project,
    ];
    return [...namedProjects, ...noProject];
  }

  static ProposalWorkGroup _proposalWorkGroup({
    required String id,
    required String name,
    required List<Task> tasks,
    required Map<String, List<ProposalWorkItem>> subtasksByTask,
  }) {
    final nodes = [
      for (final task in tasks)
        if (proposalWorkCanLink(
          proposalWorkStatus(
            status: task.dbStatus,
            pauseStatus: task.pauseStatus,
          ),
        ))
          ProposalWorkTaskNode(
            id: task.id,
            name: task.name.trim().isEmpty
                ? '(Unnamed task)'
                : task.name.trim(),
            dueDate: task.endDate,
            workStatus: proposalWorkStatus(
              status: task.dbStatus,
              pauseStatus: task.pauseStatus,
            ),
            subtasks: [
              for (final sub in subtasksByTask[task.id] ?? const <ProposalWorkItem>[])
                if (proposalWorkCanLink(sub.workStatus)) sub,
            ],
          ),
    ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return ProposalWorkGroup(id: id, name: name, tasks: nodes);
  }

  static Future<Map<String, List<ProposalWorkItem>>> _proposalVisibleSubtasks({
    required List<String> taskIds,
    required Set<String> viaSubtaskOnly,
    required Set<String> keys,
  }) async {
    final out = <String, List<ProposalWorkItem>>{};
    if (taskIds.isEmpty) return out;
    final assigneeSelect = [
      for (var i = 1; i <= taskAssigneeSlotCount; i++)
        'assignee_${i.toString().padLeft(2, '0')}',
    ].join(', ');
    const chunkSize = 40;
    for (var i = 0; i < taskIds.length; i += chunkSize) {
      final chunk = taskIds.sublist(i, min(i + chunkSize, taskIds.length));
      final rows = await PostgrestClient.instance
          .from('subtask')
          .select(
            'id, task_id, subtask_name, due_date, status, pause_status, create_by, pic, $assigneeSelect',
          )
          .inFilter('task_id', chunk);
      for (final raw in (rows as List)) {
        final row = Map<String, dynamic>.from(raw as Map);
        if ((row['status']?.toString() ?? '').trim().toLowerCase() ==
            'deleted') {
          continue;
        }
        final taskId = row['task_id']?.toString().trim() ?? '';
        final id = row['id']?.toString().trim() ?? '';
        if (taskId.isEmpty || id.isEmpty) continue;
        if (viaSubtaskOnly.contains(taskId) &&
            !_proposalRowVisibleTo(row, keys)) {
          continue;
        }
        final name = row['subtask_name']?.toString().trim() ?? '';
        out.putIfAbsent(taskId, () => []).add(
          ProposalWorkItem(
            id: id,
            name: name.isEmpty ? '(Unnamed sub-task)' : name,
            dueDate: _proposalDate(row['due_date']),
            workStatus: proposalWorkStatus(
              status: row['status']?.toString(),
              pauseStatus: row['pause_status']?.toString(),
            ),
          ),
        );
      }
    }
    for (final list in out.values) {
      list.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    }
    return out;
  }

  static bool _proposalRowVisibleTo(Map<String, dynamic> row, Set<String> keys) {
    if (_proposalStaffHit(row['create_by']?.toString(), keys)) return true;
    if (_proposalStaffHit(row['pic']?.toString(), keys)) return true;
    for (var i = 1; i <= taskAssigneeSlotCount; i++) {
      final key = 'assignee_${i.toString().padLeft(2, '0')}';
      if (_proposalStaffHit(row[key]?.toString(), keys)) return true;
    }
    return false;
  }

  static Future<({String? error, String? id})> createProposal({
    required String title,
    required String request,
    required String creatorStaffId,
    required List<String> raisedByStaffIds,
    required List<String> raisedOnStaffIds,
    DateTime? dateWanted,
    String raisedByRecord = 'Requested',
  }) async {
    if (!_enabled) return (error: 'Database not configured', id: null);
    final name = title.trim();
    if (name.isEmpty) return (error: 'Title is required.', id: null);
    final creator = creatorStaffId.trim();
    if (creator.isEmpty) return (error: 'Creator is required.', id: null);
    try {
      final id = const Uuid().v4();
      final now = HkTime.timestampForDb();
      final raisedBy = {...raisedByStaffIds.map((id) => id.trim()), creator}
        ..removeWhere((id) => id.isEmpty);
      final raisedOn = raisedOnStaffIds
          .map((id) => id.trim())
          .where((id) => id.isNotEmpty && !raisedBy.contains(id))
          .toSet();
      if (raisedOn.isEmpty) {
        return (
          error: 'Raised on must include at least one person.',
          id: null,
        );
      }
      await PostgrestClient.instance.from('proposal').insert({
        'id': id,
        'title': name,
        'request': request.trim(),
        'created_by': creator,
        'date_wanted': _proposalDateText(dateWanted),
        'raised_by_record': _proposalRaisedByStage(raisedByRecord),
        'raised_on_record': 'Received',
        'agreed_date': null,
        'created_at': now,
        'updated_at': now,
      });
      for (final staffId in raisedBy) {
        await PostgrestClient.instance.from('proposal_member').insert({
          'id': const Uuid().v4(),
          'proposal_id': id,
          'side': 'raised_by',
          'staff_id': staffId,
        });
      }
      for (final staffId in raisedOn) {
        await PostgrestClient.instance.from('proposal_member').insert({
          'id': const Uuid().v4(),
          'proposal_id': id,
          'side': 'raised_on',
          'staff_id': staffId,
        });
      }
      await PostgrestClient.instance.from('proposal_solution').insert({
        'id': const Uuid().v4(),
        'proposal_id': id,
        'plan': '',
        'solution_record': 'Drafted',
        'sort_order': 0,
      });
      return (error: null, id: id);
    } catch (e) {
      return (error: e.toString(), id: null);
    }
  }

  static Future<String?> saveProposalDetail({
    required ProposalRecord proposal,
    required List<String> raisedByStaffIds,
    required List<String> raisedOnStaffIds,
    required List<ProposalMeeting> meetings,
    required List<ProposalSolution> solutions,
  }) async {
    if (!_enabled) return 'Database not configured';
    final title = proposal.title.trim();
    if (title.isEmpty) return 'Title is required.';
    try {
      final creator = proposal.createdBy?.trim() ?? '';
      final raisedBy = {...raisedByStaffIds.map((id) => id.trim()), creator}
        ..removeWhere((id) => id.isEmpty);
      final raisedOn = raisedOnStaffIds
          .map((id) => id.trim())
          .where((id) => id.isNotEmpty && !raisedBy.contains(id))
          .toSet();
      if (raisedOn.isEmpty) {
        return 'Raised on must include at least one person.';
      }
      final representative = proposal.raisedOnRepresentative?.trim() ?? '';
      final keptRepresentative =
          representative.isNotEmpty && raisedOn.contains(representative)
          ? representative
          : null;
      final agreed = proposalAgreedDate(
        dateWanted: proposal.dateWanted,
        dateDeveloped: proposal.dateDeveloped,
      );
      await PostgrestClient.instance.from('proposal').update({
        'title': title,
        'request': proposal.request.trim(),
        'raised_on_representative': keptRepresentative,
        'date_wanted': _proposalDateText(proposal.dateWanted),
        'answer_date_wanted': '',
        'date_developed_deployed': _proposalDateText(proposal.dateDeveloped),
        'answer_date_developed': '',
        'agreed_date': _proposalDateText(agreed),
        'raised_by_record': _proposalRaisedByStage(proposal.raisedByRecord),
        'raised_on_record': _proposalRaisedOnStage(proposal.raisedOnRecord),
        'updated_at': HkTime.timestampForDb(),
      }).eq('id', proposal.id);
      await PostgrestClient.instance
          .from('proposal_member')
          .delete()
          .eq('proposal_id', proposal.id);
      for (final staffId in raisedBy) {
        await PostgrestClient.instance.from('proposal_member').insert({
          'id': const Uuid().v4(),
          'proposal_id': proposal.id,
          'side': 'raised_by',
          'staff_id': staffId,
        });
      }
      for (final staffId in raisedOn) {
        await PostgrestClient.instance.from('proposal_member').insert({
          'id': const Uuid().v4(),
          'proposal_id': proposal.id,
          'side': 'raised_on',
          'staff_id': staffId,
        });
      }
      final keptMeetingIds = <String>{};
      for (final meeting in meetings) {
        final combined = proposalCombinedAgreement(
          meeting.raisedByAgreement,
          meeting.raisedOnAgreement,
        );
        final meetingId = meeting.id.startsWith('local-')
            ? const Uuid().v4()
            : meeting.id;
        keptMeetingIds.add(meetingId);
        if (meeting.id.startsWith('local-')) {
          await PostgrestClient.instance.from('proposal_meeting').insert({
            'id': meetingId,
            'proposal_id': proposal.id,
            'meeting_date': _proposalDateText(meeting.meetingDate),
            'summary': meeting.summary.trim(),
            'raised_by_agreement': meeting.raisedByAgreement,
            'raised_on_agreement': meeting.raisedOnAgreement,
            'combined_agreement': combined,
            'created_by': meeting.createdBy,
            'created_at': HkTime.timestampForDb(),
          });
        } else {
          await PostgrestClient.instance.from('proposal_meeting').update({
            'meeting_date': _proposalDateText(meeting.meetingDate),
            'summary': meeting.summary.trim(),
            'raised_by_agreement': meeting.raisedByAgreement,
            'raised_on_agreement': meeting.raisedOnAgreement,
            'combined_agreement': combined,
          }).eq('id', meetingId);
          await PostgrestClient.instance
              .from('proposal_meeting_action')
              .delete()
              .eq('meeting_id', meetingId);
        }
        for (var i = 0; i < meeting.actions.length; i++) {
          final body = meeting.actions[i].trim();
          if (body.isEmpty) continue;
          await PostgrestClient.instance.from('proposal_meeting_action').insert({
            'id': const Uuid().v4(),
            'meeting_id': meetingId,
            'body': body,
            'sort_order': i,
          });
        }
      }
      await _deleteProposalChildrenNotKept(
        table: 'proposal_meeting',
        parentColumn: 'proposal_id',
        parentId: proposal.id,
        keepIds: keptMeetingIds,
      );
      final keptSolutionIds = <String>{};
      for (var i = 0; i < solutions.length; i++) {
        final solution = solutions[i];
        final solutionId = solution.id.startsWith('local-')
            ? const Uuid().v4()
            : solution.id;
        keptSolutionIds.add(solutionId);
        if (solution.id.startsWith('local-')) {
          await PostgrestClient.instance.from('proposal_solution').insert({
            'id': solutionId,
            'proposal_id': proposal.id,
            'plan': solution.plan.trim(),
            'solution_record': _proposalSolutionRecord(solution.record),
            'solution_date': null,
            'sort_order': i,
          });
        } else {
          await PostgrestClient.instance.from('proposal_solution').update({
            'plan': solution.plan.trim(),
            'solution_record': _proposalSolutionRecord(solution.record),
            'solution_date': null,
            'sort_order': i,
          }).eq('id', solutionId);
          await PostgrestClient.instance
              .from('proposal_solution_link')
              .delete()
              .eq('solution_id', solutionId);
        }
        for (final link in solution.links) {
          await PostgrestClient.instance.from('proposal_solution_link').insert({
            'id': const Uuid().v4(),
            'solution_id': solutionId,
            'task_id': link.subtaskId == null ? link.taskId : null,
            'subtask_id': link.subtaskId,
            'label': link.label,
          });
        }
      }
      await _deleteProposalChildrenNotKept(
        table: 'proposal_solution',
        parentColumn: 'proposal_id',
        parentId: proposal.id,
        keepIds: keptSolutionIds,
      );
      return null;
    } catch (e) {
      return e.toString();
    }
  }

  static Future<void> _deleteProposalChildrenNotKept({
    required String table,
    required String parentColumn,
    required String parentId,
    required Set<String> keepIds,
  }) async {
    final rows = await PostgrestClient.instance
        .from(table)
        .select('id')
        .eq(parentColumn, parentId);
    for (final raw in (rows as List)) {
      final id = Map<String, dynamic>.from(raw as Map)['id']?.toString() ?? '';
      if (id.isEmpty || keepIds.contains(id)) continue;
      await PostgrestClient.instance.from(table).delete().eq('id', id);
    }
  }

  static Future<String?> deleteProposal({required String proposalId}) async {
    if (!_enabled) return 'Database not configured';
    final id = proposalId.trim();
    if (id.isEmpty) return 'Missing proposal';
    try {
      final db = PostgrestClient.instance;
      await db
          .from('file_attachment')
          .update({'status': 'Deleted'})
          .eq('entity_type', 'proposal')
          .eq('entity_id', id);
      await db
          .from('url_attachment')
          .update({'status': 'Deleted'})
          .eq('entity_type', 'proposal')
          .eq('entity_id', id);
      await db.from('proposal').delete().eq('id', id);
      return null;
    } catch (e) {
      return e.toString();
    }
  }

  static Future<String?> claimProposalRaisedOnRepresentative({
    required String proposalId,
    required String staffId,
  }) async {
    if (!_enabled) return 'Database not configured';
    try {
      await PostgrestClient.instance.from('proposal').update({
        'raised_on_representative': staffId,
        'updated_at': HkTime.timestampForDb(),
      }).eq('id', proposalId);
      return null;
    } catch (e) {
      return e.toString();
    }
  }

  static Future<String?> addProposalComment({
    required String proposalId,
    required String body,
    required String staffId,
  }) async {
    if (!_enabled) return 'Database not configured';
    final text = body.trim();
    if (text.isEmpty) return 'Comment is required.';
    try {
      await PostgrestClient.instance.from('proposal_comment').insert({
        'id': const Uuid().v4(),
        'proposal_id': proposalId,
        'body': text,
        'created_by': staffId,
        'created_at': HkTime.timestampForDb(),
      });
      await PostgrestClient.instance.from('proposal').update({
        'updated_at': HkTime.timestampForDb(),
      }).eq('id', proposalId);
      return null;
    } catch (e) {
      return e.toString();
    }
  }

  static Future<String?> addProposalMeeting({
    required String proposalId,
    required DateTime meetingDate,
    required List<String> actions,
    required String staffId,
  }) async {
    if (!_enabled) return 'Database not configured';
    final lines = actions.map((line) => line.trim()).where((line) => line.isNotEmpty);
    if (lines.isEmpty) return 'Add at least one action item.';
    try {
      final meetingId = const Uuid().v4();
      await PostgrestClient.instance.from('proposal_meeting').insert({
        'id': meetingId,
        'proposal_id': proposalId,
        'meeting_date': _proposalDateText(meetingDate),
        'created_by': staffId,
        'created_at': HkTime.timestampForDb(),
      });
      var order = 0;
      for (final line in lines) {
        await PostgrestClient.instance.from('proposal_meeting_action').insert({
          'id': const Uuid().v4(),
          'meeting_id': meetingId,
          'body': line,
          'sort_order': order,
        });
        order++;
      }
      await PostgrestClient.instance.from('proposal').update({
        'updated_at': HkTime.timestampForDb(),
      }).eq('id', proposalId);
      return null;
    } catch (e) {
      return e.toString();
    }
  }

  static Future<String?> addProposalSolution({
    required String proposalId,
    required int sortOrder,
  }) async {
    if (!_enabled) return 'Database not configured';
    try {
      await PostgrestClient.instance.from('proposal_solution').insert({
        'id': const Uuid().v4(),
        'proposal_id': proposalId,
        'plan': '',
        'solution_record': 'Drafted',
        'sort_order': sortOrder,
      });
      await PostgrestClient.instance.from('proposal').update({
        'updated_at': HkTime.timestampForDb(),
      }).eq('id', proposalId);
      return null;
    } catch (e) {
      return e.toString();
    }
  }
}
