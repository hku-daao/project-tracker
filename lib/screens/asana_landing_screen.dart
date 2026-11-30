import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../app_state.dart';
import '../config/dev_auth_context.dart';
import '../config/postgrest_config.dart';
import '../models/staff_for_assignment.dart';
import '../services/asana_filter_cookie_storage.dart';
import '../services/english_spell_checker.dart';
import '../services/backend_api.dart';
import '../services/database_service.dart';
import '../services/sso_auth_service.dart';
import '../services/task_fetch_visibility.dart';
import '../web_deep_link.dart';
import '../widgets/project_tracker_logo.dart';
import 'asana/asana_assignee_picker.dart';
import 'asana/asana_blocking_loading_overlay.dart';
import 'asana/asana_filter_widgets.dart';
import 'asana/asana_archived_panel.dart';
import 'asana/asana_detail_selection.dart';
import 'asana/asana_detail_slide_panel.dart';
import 'asana/asana_detail_widgets.dart';
import 'asana/asana_discussion_panel.dart';
import 'asana/asana_guidance_panel.dart';
import 'asana/asana_poc_panel.dart';
import 'asana/asana_home_panel.dart';
import 'asana/asana_map_panel.dart';
import 'asana/asana_performance_panel.dart';
import 'asana/asana_projects_panel.dart';
import 'asana/asana_proposal_panel.dart';
import 'asana/asana_staff_admin_panel.dart';
import 'asana/asana_tasks_panel.dart';
import 'asana/asana_theme.dart';

/// Header / body / footer colors for the right-hand detail slide.
class AsanaSlideChrome {
  const AsanaSlideChrome(this.palette);

  final AsanaLandingPalette palette;

  /// Top strip darker than the bottom action area.
  Color get header => palette.darkChrome ? palette.banner : palette.banner;
  Color get onHeader => palette.onBanner;
  Color get body => palette.content;
  Color get footer => palette.darkChrome
      ? Color.alphaBlend(palette.banner.withValues(alpha: 0.10), Colors.white)
      : palette.sidebar;
  Color get footerBorder => palette.darkChrome
      ? palette.banner.withValues(alpha: 0.16)
      : palette.accent.withValues(alpha: 0.25);
}

/// Visual palette for [AsanaLandingScreen] prototype themes.
class AsanaLandingPalette {
  const AsanaLandingPalette({
    required this.id,
    required this.banner,
    required this.sidebar,
    required this.content,
    required this.searchField,
    required this.selectedNav,
    required this.onBanner,
    required this.onSidebar,
    required this.onSidebarMuted,
    required this.darkChrome,
    required this.accent,
    required this.tableColors,
    required this.panelBackground,
    required this.listSurface,
    this.levelFills,
    this.levelBadges,
    this.menuSwatch,
  });

  final String id;
  final Color banner;
  final Color sidebar;
  final Color content;

  /// Pale background behind toolbars and around the list card.
  final Color panelBackground;

  /// White (or near-white) box containing the data table.
  final Color listSurface;
  final Color searchField;
  final Color selectedNav;
  final Color onBanner;
  final Color onSidebar;
  final Color onSidebarMuted;

  /// Dark header + sidebar (Asana-style); light text on nav.
  final bool darkChrome;
  final Color accent;

  /// Map and project-tree fills for themes that use four level colors.
  final AsanaHierarchyRowColors? levelFills;

  /// Saturated badge color for each level. Falls back to [levelFills].
  final AsanaHierarchyRowColors? levelBadges;

  /// Bright theme-menu circle. Falls back to [banner].
  final Color? menuSwatch;

  /// Task / sub-task / project table row backgrounds for this theme.
  final AsanaTableColors tableColors;

  /// Seed for project-view P → SP → T → ST row tints.
  Color get hierarchyRowSeed => darkChrome
      ? Color.alphaBlend(accent.withValues(alpha: 0.28), banner)
      : accent;

  AsanaHierarchyRowColors get hierarchyRowColors =>
      levelFills ?? AsanaHierarchyRowColors.fromSeed(hierarchyRowSeed);

  /// Project-view table headers follow the landing header; Charcoal uses black.
  Color get tableHeaderSeed => darkChrome ? const Color(0xFF000000) : banner;

  AsanaHierarchyHeaderColors get hierarchyHeaderColors =>
      AsanaHierarchyHeaderColors.fromSeed(tableHeaderSeed);

  /// Home "People" metric chip (background, foreground).
  (Color bg, Color fg) homeMetricStyle(String metric, {bool subtask = false}) {
    if (subtask) {
      switch (metric) {
        case 'overdue':
          return (const Color(0xFFFFF3E0), const Color(0xFFE65100));
        case 'completed':
          return (const Color(0xFFE0F2F1), const Color(0xFF00695C));
        case 'upcoming':
          return (const Color(0xFFEDE7F6), const Color(0xFF5E35B1));
        case 'ongoing':
        case 'incomplete':
        default:
          return (const Color(0xFFE3F2FD), const Color(0xFF1565C0));
      }
    }
    switch (metric) {
      case 'overdue':
        return (const Color(0xFFFCE4E4), const Color(0xFFF06A6A));
      case 'completed':
        return (const Color(0xFFE8F5E9), const Color(0xFF2E7D32));
      case 'upcoming':
        return (const Color(0xFFFDEAEA), const Color(0xFF8E2424));
      case 'ongoing':
      case 'incomplete':
      default:
        return (const Color(0xFFECEFF1), const Color(0xFF455A64));
    }
  }

  /// Default: dark chrome + white content (matches Asana Inbox reference).
  static const asana = AsanaLandingPalette(
    id: 'Charcoal',
    banner: Color(0xFF000000),
    sidebar: Color(0xFF2A2B2C),
    content: Color(0xFFFFFFFF),
    searchField: Color(0xFF353636),
    selectedNav: Color(0xFF3F4041),
    onBanner: Color(0xFFFFFFFF),
    onSidebar: Color(0xFFF5F6F7),
    onSidebarMuted: Color(0xFF9CA6AF),
    darkChrome: true,
    accent: Color(0xFFF06A6A),
    tableColors: AsanaTableColors(
      taskRow: Color(0xFFFFFFFF),
      subtaskRow: Color(0xFFF5F6F7),
      subtaskSection: Color(0xFFEBECEE),
      projectRow: Color(0xFFFFFFFF),
    ),
    panelBackground: Color(0xFFF0F1F2),
    listSurface: Color(0xFFFFFFFF),
  );

  static const classic = AsanaLandingPalette(
    id: 'Classic',
    banner: Color(0xFFB2DFDB),
    sidebar: Color(0xFFE8F5F3),
    content: Color(0xFFFAFCFC),
    searchField: Colors.white,
    selectedNav: Color(0xFF80CBC4),
    onBanner: Color(0xFF004D40),
    onSidebar: Color(0xFF2D2E2F),
    onSidebarMuted: Color(0xFF6D6E6F),
    darkChrome: false,
    accent: Color(0xFF00897B),
    tableColors: AsanaTableColors(
      taskRow: Color(0xFFFAFCFC),
      subtaskRow: Color(0xFFE8F5F3),
      subtaskSection: Color(0xFFD5EFEB),
      projectRow: Color(0xFFF2FAF9),
    ),
    panelBackground: Color(0xFFF4FBFA),
    listSurface: Color(0xFFFFFFFF),
  );

  /// Deep blue header, cool grey sidebar (professional / corporate).
  static const ocean = AsanaLandingPalette(
    id: 'Ocean',
    banner: Color(0xFF1565C0),
    sidebar: Color(0xFFE3F2FD),
    content: Color(0xFFF5F9FF),
    searchField: Color(0xFFFAFCFF),
    selectedNav: Color(0xFF90CAF9),
    onBanner: Colors.white,
    onSidebar: Color(0xFF2D2E2F),
    onSidebarMuted: Color(0xFF6D6E6F),
    darkChrome: false,
    accent: Color(0xFF1976D2),
    tableColors: AsanaTableColors(
      taskRow: Color(0xFFF5F9FF),
      subtaskRow: Color(0xFFE3F2FD),
      subtaskSection: Color(0xFFBBDEFB),
      projectRow: Color(0xFFEEF5FD),
    ),
    panelBackground: Color(0xFFF1F6FD),
    listSurface: Color(0xFFFFFFFF),
  );

  /// Sage greens (calm / operations).
  static const forest = AsanaLandingPalette(
    id: 'Forest',
    banner: Color(0xFF2E7D32),
    sidebar: Color(0xFFE8F5E9),
    content: Color(0xFFF6FBF6),
    searchField: Color(0xFFFAFFFA),
    selectedNav: Color(0xFFA5D6A7),
    onBanner: Colors.white,
    onSidebar: Color(0xFF2D2E2F),
    onSidebarMuted: Color(0xFF6D6E6F),
    darkChrome: false,
    accent: Color(0xFF388E3C),
    tableColors: AsanaTableColors(
      taskRow: Color(0xFFF6FBF6),
      subtaskRow: Color(0xFFE8F5E9),
      subtaskSection: Color(0xFFC8E6C9),
      projectRow: Color(0xFFF0F8F0),
    ),
    panelBackground: Color(0xFFF2FAF3),
    listSurface: Color(0xFFFFFFFF),
  );

  /// Warm coral header (energetic / creative).
  static const sunset = AsanaLandingPalette(
    id: 'Sunset',
    banner: Color(0xFFE64A19),
    sidebar: Color(0xFFFFF3E0),
    content: Color(0xFFFFFBF7),
    searchField: Color(0xFFFFFFFF),
    selectedNav: Color(0xFFFFCC80),
    onBanner: Colors.white,
    onSidebar: Color(0xFF2D2E2F),
    onSidebarMuted: Color(0xFF6D6E6F),
    darkChrome: false,
    accent: Color(0xFFF4511E),
    tableColors: AsanaTableColors(
      taskRow: Color(0xFFFFFBF7),
      subtaskRow: Color(0xFFFFF3E0),
      subtaskSection: Color(0xFFFFE0B2),
      projectRow: Color(0xFFFFF8F2),
    ),
    panelBackground: Color(0xFFFFF8F0),
    listSurface: Color(0xFFFFFFFF),
  );

  static const coralCobalt = AsanaLandingPalette(
    id: 'Coral Cobalt',
    banner: Color(0xFF0C3CAB),
    sidebar: Color(0xFFECEEFF),
    content: Color(0xFFF7F8FC),
    searchField: Color(0xFFFFFFFF),
    selectedNav: Color(0xFFF96C4E),
    onBanner: Color(0xFFFFFFFF),
    onSidebar: Color(0xFF1C2434),
    onSidebarMuted: Color(0xFF5C6570),
    darkChrome: false,
    accent: Color(0xFFF96C4E),
    tableColors: AsanaTableColors(
      taskRow: Color(0xFFFFF9F7),
      subtaskRow: Color(0xFFF8F5FD),
      subtaskSection: Color(0xFFF1EAFC),
      projectRow: Color(0xFFF5F8FF),
    ),
    panelBackground: Color(0xFFF4F6FC),
    listSurface: Color(0xFFFFFFFF),
    menuSwatch: Color(0xFFFF1744),
    levelFills: AsanaHierarchyRowColors(
      project: Color(0xFFDAEFFD),
      subproject: Color(0xFFDDF9FB),
      task: Color(0xFFFEF2EF),
      subtask: Color(0xFFF0E8FC),
    ),
    levelBadges: AsanaHierarchyRowColors(
      project: Color(0xFF0C3CAB),
      subproject: Color(0xFF00A3BE),
      task: Color(0xFFF25C45),
      subtask: Color(0xFF7C4DDB),
    ),
  );

  static const plumJade = AsanaLandingPalette(
    id: 'Plum Jade',
    banner: Color(0xFF3A144F),
    sidebar: Color(0xFF6A4A71),
    content: Color(0xFFFBF8F6),
    searchField: Color(0xFFFFFFFF),
    selectedNav: Color(0xFF068656),
    onBanner: Color(0xFFFFFFFF),
    onSidebar: Color(0xFFFFFFFF),
    onSidebarMuted: Color(0xFFE4D7EA),
    darkChrome: true,
    accent: Color(0xFF068656),
    tableColors: AsanaTableColors(
      taskRow: Color(0xFFFFF8F9),
      subtaskRow: Color(0xFFF4F8FC),
      subtaskSection: Color(0xFFE9F3FB),
      projectRow: Color(0xFFF8F1FA),
    ),
    panelBackground: Color(0xFFF7F3F5),
    listSurface: Color(0xFFFFFFFF),
    menuSwatch: Color(0xFFFFD600),
    levelFills: AsanaHierarchyRowColors(
      project: Color(0xFFE8D3F3),
      subproject: Color(0xFFDDF5E4),
      task: Color(0xFFFCEDF1),
      subtask: Color(0xFFE7F2FB),
    ),
    levelBadges: AsanaHierarchyRowColors(
      project: Color(0xFF5C1A78),
      subproject: Color(0xFF1E8F55),
      task: Color(0xFFC2185B),
      subtask: Color(0xFF6FA8DC),
    ),
  );

  static const lilacGrove = AsanaLandingPalette(
    id: 'Lilac Grove',
    banner: Color(0xFF0F121B),
    sidebar: Color(0xFF4A2878),
    content: Color(0xFFFFFFFF),
    searchField: Color(0xFF5C3892),
    selectedNav: Color(0xFF8B5CF6),
    onBanner: Color(0xFFFFFFFF),
    onSidebar: Color(0xFFF5F6F7),
    onSidebarMuted: Color(0xFF9CA6AF),
    darkChrome: true,
    accent: Color(0xFF3D6CB5),
    tableColors: AsanaTableColors(
      taskRow: Color(0xFFFFFDF7),
      subtaskRow: Color(0xFFFFF6F8),
      subtaskSection: Color(0xFFF8E6EC),
      projectRow: Color(0xFFF7F2FC),
    ),
    panelBackground: Color(0xFFF4F5F7),
    listSurface: Color(0xFFFFFFFF),
    menuSwatch: Color(0xFF7C4DFF),
    levelFills: AsanaHierarchyRowColors(
      project: Color(0xFFDFD3F3),
      subproject: Color(0xFFD9F3E4),
      task: Color(0xFFFEFCEF),
      subtask: Color(0xFFFBE7ED),
    ),
    levelBadges: AsanaHierarchyRowColors(
      project: Color(0xFF7A6BB5),
      subproject: Color(0xFF3E9A78),
      task: Color(0xFFE0A020),
      subtask: Color(0xFFD45B7A),
    ),
  );

  static const harbor = AsanaLandingPalette(
    id: 'Harbor',
    banner: Color(0xFF0B1933),
    sidebar: Color(0xFF1B2946),
    content: Color(0xFFFFFFFF),
    searchField: Color(0xFF243556),
    selectedNav: Color(0xFF4C6DD6),
    onBanner: Color(0xFFFFFFFF),
    onSidebar: Color(0xFFF5F6F7),
    onSidebarMuted: Color(0xFF9CA6AF),
    darkChrome: true,
    accent: Color(0xFF4C6DD6),
    tableColors: AsanaTableColors(
      taskRow: Color(0xFFFFFDF7),
      subtaskRow: Color(0xFFF8F3FC),
      subtaskSection: Color(0xFFF0E6F8),
      projectRow: Color(0xFFFFFFFF),
    ),
    panelBackground: Color(0xFFF4F5F7),
    listSurface: Color(0xFFFFFFFF),
    menuSwatch: Color(0xFF00B8D4),
    levelFills: AsanaHierarchyRowColors(
      project: Color(0xFFD5DEEE),
      subproject: Color(0xFFE5F6F4),
      task: Color(0xFFFEFCEF),
      subtask: Color(0xFFF3E8FB),
    ),
    levelBadges: AsanaHierarchyRowColors(
      project: Color(0xFF1B2A4A),
      subproject: Color(0xFF3AA89A),
      task: Color(0xFFE0A020),
      subtask: Color(0xFF8E6BB8),
    ),
  );

  static const lagoon = AsanaLandingPalette(
    id: 'Lagoon',
    banner: Color(0xFF06244A),
    sidebar: Color(0xFF0E5C56),
    content: Color(0xFFFFFFFF),
    searchField: Color(0xFF16756C),
    selectedNav: Color(0xFF1497A6),
    onBanner: Color(0xFFFFFFFF),
    onSidebar: Color(0xFFF5F6F7),
    onSidebarMuted: Color(0xFF9CA6AF),
    darkChrome: true,
    accent: Color(0xFF1497A6),
    tableColors: AsanaTableColors(
      taskRow: Color(0xFFF6F4FB),
      subtaskRow: Color(0xFFF3F7FB),
      subtaskSection: Color(0xFFE4EEF6),
      projectRow: Color(0xFFEEF2F8),
    ),
    panelBackground: Color(0xFFF3F5F8),
    listSurface: Color(0xFFFFFFFF),
    menuSwatch: Color(0xFFC6FF00),
    levelFills: AsanaHierarchyRowColors(
      project: Color(0xFFD4E1F5),
      subproject: Color(0xFFD5F3F0),
      task: Color(0xFFE6E4F2),
      subtask: Color(0xFFE4EEF8),
    ),
    levelBadges: AsanaHierarchyRowColors(
      project: Color(0xFF1E3A6E),
      subproject: Color(0xFF1A8A96),
      task: Color(0xFF6E62A8),
      subtask: Color(0xFF7AA0C4),
    ),
  );

  static const List<AsanaLandingPalette> all = [
    asana,
    classic,
    ocean,
    forest,
    sunset,
    coralCobalt,
    plumJade,
    lilacGrove,
    harbor,
    lagoon,
  ];

  static AsanaLandingPalette byId(String id) {
    final resolved = switch (id) {
      'Theme 4' => 'Lilac Grove',
      'Theme 5' => 'Harbor',
      'Theme 6' => 'Lagoon',
      _ => id,
    };
    return all.firstWhere((p) => p.id == resolved, orElse: () => asana);
  }
}

const _kSidebarAnimDuration = Duration(milliseconds: 280);

/// Below this width, an open detail slide uses the full viewport width.
const _kDetailFullWidthBreakpoint = 840.0;

/// Below this viewport width the nav sidebar auto-hides (menu can reopen when wider).
const _kSidebarAutoHideWidth = 1280.0;

/// Prototype landing layout (Asana-inspired). Temporary UI design sandbox.
class AsanaLandingScreen extends StatefulWidget {
  const AsanaLandingScreen({super.key});

  @override
  State<AsanaLandingScreen> createState() => _AsanaLandingScreenState();
}

class _AsanaLandingScreenState extends State<AsanaLandingScreen> {
  static const Duration _kDetailSlideDuration = Duration(milliseconds: 300);
  static const double _kSidebarWidth = 240;
  static const String _themeCookieKey = 'asana_landing_theme';
  static const String _adminViewAsAdminKey = '__admin_view__';

  final _searchController = TextEditingController();
  final LayerLink _adminViewAsAnchorLink = LayerLink();
  final ValueNotifier<AsanaAssigneePickerSnapshot> _adminViewAsSnapshot =
      ValueNotifier(const AsanaAssigneePickerSnapshot(loading: true));
  List<StaffForAssignment> _adminViewAsStaff = const [];
  Map<String, StaffAdminGrantView> _adminViewAsRoleByStaffId = const {};
  bool _adminViewAsLoading = false;

  String _selectedNav = 'Home';
  String? _linkedDiscussionThreadId;
  String _themeId = AsanaLandingPalette.asana.id;
  bool? _sidebarOpenOverride;
  double? _lastScreenWidth;
  bool _themeMenuExpanded = false;
  final List<AsanaDetailSelection> _detailStack = [];
  int _detailRefreshToken = 0;
  int _listRefreshGeneration = 0;

  static const String _navAllWork = 'All Works';

  static const List<String> _navItemsBeforeWork = ['Home'];

  static const List<String> _workNavItems = ['Tasks', _navAllWork];

  /// Space outside Tasks / All Works so those rows sit as far from Work and
  /// List as List sits from Map.
  static const double _kPrimaryToSecondaryGap = 8;

  static const List<String> _navItemsAfterWork = [
    'Projects',
    'Map',
    'Proposal',
    'Discussion',
    'Guidance',
  ];

  AsanaLandingPalette get _palette => AsanaLandingPalette.byId(_themeId);

  void _publishAdminViewAsSnapshot() {
    final adminOption = const StaffForAssignment(
      assigneeId: _adminViewAsAdminKey,
      name: 'Super Admin',
    );
    _adminViewAsSnapshot.value = AsanaAssigneePickerSnapshot(
      loading: _adminViewAsLoading,
      staff: [adminOption, ..._adminViewAsStaff],
    );
  }

  Future<void> _loadAdminViewAsStaff() async {
    if (_adminViewAsLoading) return;
    setState(() => _adminViewAsLoading = true);
    _publishAdminViewAsSnapshot();
    try {
      final data = await DatabaseService.fetchStaffAssigneePickerData();
      final roles = await DatabaseService.fetchStaffAdminRoleByStaffId();
      if (!mounted) return;
      final staff = List<StaffForAssignment>.from(data.staff)
        ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
      setState(() {
        _adminViewAsStaff = staff;
        _adminViewAsRoleByStaffId = roles;
      });
    } catch (e) {
      debugPrint('Admin view-as staff load failed: $e');
    } finally {
      if (mounted) {
        setState(() => _adminViewAsLoading = false);
        _publishAdminViewAsSnapshot();
      }
    }
  }

  Future<void> _openAdminViewAsPicker(BuildContext anchorContext) async {
    if (_adminViewAsStaff.isEmpty && !_adminViewAsLoading) {
      await _loadAdminViewAsStaff();
    }
    if (!mounted) return;
    final state = context.read<AppState>();
    final selected = <String>{
      state.adminViewAsStaffAppId ?? _adminViewAsAdminKey,
    };
    await showAsanaAssigneePicker(
      anchorLink: _adminViewAsAnchorLink,
      anchorContext: anchorContext,
      snapshot: _adminViewAsSnapshot,
      selectedIds: selected,
      singleSelect: true,
      directListOnly: true,
      onSelectionChanged: (ids) {
        final next = ids.isEmpty ? null : ids.first;
        _applyAdminViewAsSelection(next);
      },
    );
  }

  Future<void> _applyAdminViewAsSelection(String? selected) async {
    final state = context.read<AppState>();
    if (selected == null ||
        selected.isEmpty ||
        selected == _adminViewAsAdminKey) {
      state.clearAdminDebugViewAs();
      await _reloadForAdminViewAsChange(visibility: null, adminAll: true);
      _dismissAllDetails();
      return;
    }
    StaffForAssignment? staff;
    for (final row in _adminViewAsStaff) {
      if (row.assigneeId == selected) {
        staff = row;
        break;
      }
    }
    if (staff == null) return;
    final subIds = await DatabaseService.fetchSubordinateAppIdsForSupervisor(
      staff.assigneeId,
    );
    final visibility =
        await DatabaseService.enrichTaskFetchVisibility(
          TaskFetchVisibility(
            supervisorStaffAppId: staff.assigneeId,
            supervisorStaffUuid: staff.staffUuid,
            subordinateStaffAppIds: subIds,
          ),
        ) ??
        TaskFetchVisibility(
          supervisorStaffAppId: staff.assigneeId,
          supervisorStaffUuid: staff.staffUuid,
          subordinateStaffAppIds: subIds,
        );
    if (!mounted) return;
    final staffUuid = (visibility.supervisorStaffUuid ?? staff.staffUuid)
        ?.trim()
        .toLowerCase();
    final grant = staffUuid == null
        ? null
        : _adminViewAsRoleByStaffId[staffUuid];
    state.setAdminDebugViewAs(
      staffAppId: staff.assigneeId,
      staffUuid: visibility.supervisorStaffUuid ?? staff.staffUuid,
      staffName: staff.name,
      staffAdminRole: grant?.role,
      staffAdminOfficeIds: grant?.officeIds ?? const [],
      subordinateAppIds: visibility.subordinateStaffAppIds,
      subordinateStaffUuids: visibility.subordinateStaffUuids,
    );
    if (!state.showPerformanceNav &&
        (_selectedNav == 'Group Performance' ||
            _selectedNav == 'Individual Performance')) {
      setState(() => _selectedNav = 'Home');
    } else if (!state.showPeopleNav && _selectedNav == 'People') {
      setState(() => _selectedNav = 'Home');
    } else if (_selectedNav == 'POC') {
      setState(() => _selectedNav = 'Home');
    }
    await _reloadForAdminViewAsChange(
      visibility: visibility,
      adminAll: grant?.role == 'super_admin',
    );
    _dismissAllDetails();
  }

  Future<void> _reloadForAdminViewAsChange({
    required TaskFetchVisibility? visibility,
    required bool adminAll,
  }) async {
    if (!PostgrestConfig.isConfigured) {
      setState(() => _detailRefreshToken++);
      return;
    }
    AsanaBlockingLoadingOverlay.show(context);
    try {
      final state = context.read<AppState>();
      final taskData = await DatabaseService.fetchTasks(
        visibility: adminAll ? null : visibility,
      );
      if (!mounted) return;
      state.applyTasks(
        taskData ?? TasksLoadResult.empty,
        visibilityScoped:
            !adminAll && visibility != null && visibility.isConfigured,
      );
      final projects = await DatabaseService.fetchAllProjects();
      final subprojects = await DatabaseService.fetchAllSubprojects();
      if (!mounted) return;
      state.applyProjects(projects);
      state.applySubprojects(subprojects);
      setState(() => _detailRefreshToken++);
    } catch (e) {
      debugPrint('Admin view-as reload failed: $e');
    } finally {
      AsanaBlockingLoadingOverlay.hide();
    }
  }

  Widget _buildAdminViewAsButton(AsanaLandingPalette palette) {
    final state = context.watch<AppState>();
    final label = state.adminViewAsStaffName?.trim().isNotEmpty == true
        ? state.adminViewAsStaffName!.trim()
        : 'Super Admin';
    return CompositedTransformTarget(
      link: _adminViewAsAnchorLink,
      child: Builder(
        builder: (anchorContext) {
          final ink = palette.searchField.computeLuminance() > 0.45
              ? const Color(0xFF1A1A1A)
              : Colors.white;
          return Material(
            color: palette.searchField,
            borderRadius: BorderRadius.circular(8),
            child: InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: () => _openAdminViewAsPicker(anchorContext),
              child: SizedBox(
                width: 220,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 8,
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.person_search_outlined,
                        size: 16,
                        color: ink,
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: asanaTextStyle(
                            Theme.of(anchorContext).textTheme.bodySmall,
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: ink,
                          ),
                        ),
                      ),
                      const SizedBox(width: 4),
                      Icon(
                        Icons.keyboard_arrow_down,
                        size: 16,
                        color: ink,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  void _showNavigationLoadingUntilNextFrame() {
    AsanaBlockingLoadingOverlay.show(context);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      Future<void>.delayed(const Duration(milliseconds: 450), () {
        AsanaBlockingLoadingOverlay.hide();
      });
    });
  }

  Widget _buildMainContent({
    required AsanaLandingPalette palette,
    required String searchQuery,
  }) {
    final state = context.watch<AppState>();
    final adminViewMode = state.adminViewMode;
    final showPerformanceNav = state.showPerformanceNav;
    if (_selectedNav == 'Tasks' || _selectedNav == _navAllWork) {
      return AsanaTasksPanel(
        key: ValueKey(_selectedNav),
        palette: palette,
        searchQuery: searchQuery,
        flatTasksAndSubtasks: _selectedNav == _navAllWork,
        refreshToken: _detailRefreshToken,
        onOpenTask: (id) => _openRootDetail(AsanaDetailSelection.task(id)),
        onOpenSubtask: (id) =>
            _openRootDetail(AsanaDetailSelection.subtask(id)),
        onCreateTask: adminViewMode
            ? null
            : () => _openRootDetail(const AsanaDetailSelection.createTask()),
      );
    }
    if (_selectedNav == 'Projects') {
      return AsanaProjectsPanel(
        palette: palette,
        searchQuery: searchQuery,
        refreshToken: _detailRefreshToken,
        onOpenProject: (id) =>
            _openRootDetail(AsanaDetailSelection.project(id)),
        onOpenTask: (id) => _openRootDetail(AsanaDetailSelection.task(id)),
        onOpenSubtask: (id) =>
            _openRootDetail(AsanaDetailSelection.subtask(id)),
        onOpenSubproject: (subprojectId, projectId) =>
            _openRootDetail(
              AsanaDetailSelection.subproject(
                subprojectId: subprojectId,
                projectId: projectId,
              ),
            ),
        onCreateProject: adminViewMode
            ? null
            : () => _openRootDetail(const AsanaDetailSelection.createProject()),
        onStructureChanged: _handleProjectChanged,
      );
    }
    if (_selectedNav == 'Map') {
      return AsanaMapPanel(
        palette: palette,
        searchQuery: searchQuery,
        refreshToken: _detailRefreshToken,
        onOpenProject: (id) =>
            _openRootDetail(AsanaDetailSelection.project(id)),
        onOpenTask: (id) => _openRootDetail(AsanaDetailSelection.task(id)),
        onOpenSubtask: (id) =>
            _openRootDetail(AsanaDetailSelection.subtask(id)),
        onOpenSubproject: (subprojectId, projectId) => _openRootDetail(
          AsanaDetailSelection.subproject(
            subprojectId: subprojectId,
            projectId: projectId,
          ),
        ),
        onStructureChanged: _handleProjectChanged,
      );
    }
    if (_selectedNav == 'Archived') {
      return AsanaArchivedPanel(
        palette: palette,
        searchQuery: searchQuery,
        refreshToken: _detailRefreshToken,
        onOpenProject: (id) =>
            _openRootDetail(AsanaDetailSelection.project(id)),
        onOpenTask: (id) => _openRootDetail(AsanaDetailSelection.task(id)),
        onOpenSubtask: (id) =>
            _openRootDetail(AsanaDetailSelection.subtask(id)),
      );
    }
    if (showPerformanceNav && _selectedNav == 'Group Performance') {
      return AsanaPerformancePanel(
        palette: palette,
        viewMode: AsanaPerformanceViewMode.group,
      );
    }
    if (showPerformanceNav && _selectedNav == 'Individual Performance') {
      return AsanaPerformancePanel(
        palette: palette,
        viewMode: AsanaPerformanceViewMode.individual,
      );
    }
    if (_selectedNav == 'Proposal') {
      return AsanaProposalPanel(
        palette: palette,
        refreshToken: _detailRefreshToken,
        onOpen: (id) => _openRootDetail(AsanaDetailSelection.proposal(id)),
        onCreate: adminViewMode
            ? null
            : () => _openRootDetail(
                const AsanaDetailSelection.createProposal(),
              ),
      );
    }
    if (_selectedNav == 'Discussion') {
      return AsanaDiscussionPanel(
        palette: palette,
        searchQuery: searchQuery,
        refreshToken: _detailRefreshToken,
        initialThreadId: _linkedDiscussionThreadId,
        onSelectedThreadChanged: _onDiscussionThreadChanged,
        onCreatePost: adminViewMode
            ? null
            : () => _openRootDetail(
                const AsanaDetailSelection.createDiscussion(),
              ),
      );
    }
    if (_selectedNav == 'Guidance') {
      return AsanaGuidancePanel(palette: palette);
    }
    if (_selectedNav == 'POC' && _pocNavAllowed(state)) {
      return AsanaPocPanel(palette: palette);
    }
    if (_selectedNav == 'People' && state.showPeopleNav) {
      return AsanaStaffAdminPanel(
        key: ValueKey(state.adminViewAsStaffUuid ?? 'self'),
        palette: palette,
        viewAsStaffId: state.adminViewAsStaffUuid,
      );
    }
    if (_selectedNav == 'Home') {
      return AsanaHomePanel(
        palette: palette,
        searchQuery: searchQuery,
        onOpenTask: (id) => _openRootDetail(AsanaDetailSelection.task(id)),
        onOpenSubtask: (id) =>
            _openRootDetail(AsanaDetailSelection.subtask(id)),
        onOpenProject: (id) =>
            _openRootDetail(AsanaDetailSelection.project(id)),
        onOpenSubproject: (subprojectId, projectId) =>
            _openRootDetail(
              AsanaDetailSelection.subproject(
                subprojectId: subprojectId,
                projectId: projectId,
              ),
            ),
      );
    }
    return ColoredBox(color: palette.content);
  }

  bool get _searchAppliesToSelectedNav {
    return _selectedNav == _navAllWork ||
        _selectedNav == 'Tasks' ||
        _selectedNav == 'Projects' ||
        _selectedNav == 'Map';
  }

  /// One slide host for the whole open/close cycle (inner task panel keeps its own key).
  String _detailPanelKey() {
    if (_detailStack.isEmpty) return 'detail-closed';
    return 'detail-slide-open';
  }

  void _dismissAllDetails() {
    if (_detailStack.isEmpty) return;
    AsanaBlockingLoadingOverlay.hideAll();
    setState(_detailStack.clear);
    _syncWebLocationToDetailStack();
  }

  void _popDetail() {
    if (_detailStack.isEmpty) return;
    AsanaBlockingLoadingOverlay.hideAll();
    setState(() {
      if (_detailStack.length > 1) {
        _detailStack.removeLast();
        _detailRefreshToken++;
      } else {
        _detailStack.clear();
      }
    });
    _syncWebLocationToDetailStack();
  }

  void _syncWebLocationToDetailStack() {
    if (!kIsWeb) return;
    final top = _detailStack.isEmpty ? null : _detailStack.last;
    final topIsWorkItem = top is AsanaSubtaskDetailSelection ||
        top is AsanaTaskDetailSelection ||
        top is AsanaProjectDetailSelection;
    if (!topIsWorkItem && _selectedNav == 'Discussion') {
      final threadId = _linkedDiscussionThreadId?.trim() ?? '';
      if (threadId.isNotEmpty) {
        syncWebLocationForDiscussion(threadId);
        return;
      }
    }
    if (top == null) {
      syncWebLocationForAsanaDesign();
      return;
    }
    switch (top) {
      case AsanaSubtaskDetailSelection(:final subtaskId):
        syncWebLocationForSubtaskDetail(subtaskId);
      case AsanaTaskDetailSelection(:final taskId):
        syncWebLocationForTaskDetail(taskId);
      case AsanaProjectDetailSelection(:final projectId):
        syncWebLocationForProjectDetail(projectId);
      default:
        syncWebLocationForAsanaDesign();
    }
  }

  void _onDiscussionThreadChanged(String? threadId) {
    final next = threadId?.trim();
    final normalized = (next == null || next.isEmpty) ? null : next;
    if (_linkedDiscussionThreadId == normalized) {
      if (kIsWeb && _selectedNav == 'Discussion') {
        _syncWebLocationToDetailStack();
      }
      return;
    }
    setState(() => _linkedDiscussionThreadId = normalized);
    if (kIsWeb && _selectedNav == 'Discussion') {
      _syncWebLocationToDetailStack();
    }
  }

  void _openRootDetail(AsanaDetailSelection selection) {
    setState(() {
      _detailStack
        ..clear()
        ..add(selection);
    });
    _syncWebLocationToDetailStack();
  }

  void _pushDetail(AsanaDetailSelection selection) {
    setState(() => _detailStack.add(selection));
    _syncWebLocationToDetailStack();
  }

  void _handleSubtaskCreated(String parentTaskId, String subtaskId) {
    DatabaseService.invalidateSubtasksCacheForTask(parentTaskId);
    unawaited(_refreshListsAfterDetailChange());
  }

  void _handleSubtaskChanged() {
    dismissAsanaCheckboxFilterPanels();
    unawaited(_refreshListsAfterDetailChange());
  }

  void _handleTaskChanged() {
    dismissAsanaCheckboxFilterPanels();
    unawaited(_refreshListsAfterDetailChange());
  }

  void _handleTaskCreated(String taskId) {
    setState(() {
      if (_detailStack.length > 1 &&
          _detailStack.last is AsanaCreateTaskDetailSelection) {
        _detailStack
          ..removeLast()
          ..add(AsanaDetailSelection.task(taskId));
      } else {
        _detailStack
          ..clear()
          ..add(AsanaDetailSelection.task(taskId));
      }
    });
    _syncWebLocationToDetailStack();
    unawaited(_refreshListsAfterDetailChange());
  }

  void _handleProposalCreated(String proposalId) {
    setState(() {
      _detailStack
        ..clear()
        ..add(AsanaDetailSelection.proposal(proposalId));
    });
    _syncWebLocationToDetailStack();
    unawaited(_refreshListsAfterDetailChange());
  }

  void _handleProposalChanged() {
    unawaited(_refreshListsAfterDetailChange());
  }

  void _handleProposalDeleted() {
    setState(_detailStack.clear);
    _syncWebLocationToDetailStack();
    unawaited(_refreshListsAfterDetailChange());
  }

  void _handleDiscussionCreated() {
    setState(() {
      _detailStack.clear();
      _detailRefreshToken++;
      _selectedNav = 'Discussion';
    });
    _syncWebLocationToDetailStack();
  }

  Future<void> _reloadProjectsSubprojectsAndTasks(int gen) async {
    if (!PostgrestConfig.isConfigured) return;
    final state = context.read<AppState>();
    final adminAll = state.showAllDataAsAdmin;
    final visibility = adminAll ? null : state.buildTaskFetchVisibility();
    try {
      final taskFuture = DatabaseService.fetchTasks(visibility: visibility);
      final projectFuture = DatabaseService.fetchAllProjects();
      final subprojectFuture = DatabaseService.fetchAllSubprojects();
      final taskData = await taskFuture;
      final projects = await projectFuture;
      final subprojects = await subprojectFuture;
      if (!mounted || gen != _listRefreshGeneration) return;
      if (taskData != null) {
        state.applyTasks(
          taskData,
          visibilityScoped:
              !adminAll && visibility != null && visibility.isConfigured,
        );
      }
      state.applyProjects(projects);
      state.applySubprojects(subprojects);
    } catch (e) {
      debugPrint('Landing list reload after detail change failed: $e');
    }
  }

  Future<void> _refreshListsAfterDetailChange() async {
    final gen = ++_listRefreshGeneration;
    await _reloadProjectsSubprojectsAndTasks(gen);
    if (!mounted || gen != _listRefreshGeneration) return;
    setState(() => _detailRefreshToken++);
  }

  Future<void> _handleProjectChanged() {
    return _refreshListsAfterDetailChange();
  }

  void _handleSubprojectCreated(String projectId, String subprojectId) {
    setState(() {
      if (_detailStack.isNotEmpty &&
          _detailStack.last is AsanaCreateSubprojectDetailSelection) {
        _detailStack
          ..removeLast()
          ..add(
            AsanaDetailSelection.subproject(
              subprojectId: subprojectId,
              projectId: projectId,
            ),
          );
      }
    });
    _syncWebLocationToDetailStack();
    unawaited(_refreshListsAfterDetailChange());
  }

  void _handleProjectCreated(String projectId) {
    setState(() {
      _detailStack
        ..clear()
        ..add(AsanaDetailSelection.project(projectId));
    });
    _syncWebLocationToDetailStack();
    unawaited(_refreshListsAfterDetailChange());
  }

  @override
  void initState() {
    super.initState();
    final themeId = AsanaFilterCookieStorage.load(
      _themeCookieKey,
    )?['themeId']?.toString().trim();
    if (themeId != null &&
        themeId.isNotEmpty &&
        AsanaLandingPalette.all.any((p) => p.id == themeId)) {
      _themeId = themeId;
    }
    _applyInitialNavFromView();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _openInitialDeepLink();
      if (kIsWeb) {
        _syncWebLocationToDetailStack();
      }
      _loadStaffNav();
      EnglishSpellChecker.ensureLoaded();
    });
  }

  Future<void> _loadStaffNav() async {
    final token = await activeUserIdToken();
    if (!mounted || token == null) return;
    final result = await BackendApi().staffAdminRequest(
      idToken: token,
      method: 'GET',
      path: '/api/staff-admin/context',
    );
    if (!mounted) return;
    final data = result.error == null ? result.data : null;
    final role = data?['role']?.toString();
    final officeIds = <String>[
      if (data?['officeIds'] is List)
        for (final item in data!['officeIds'] as List)
          if (item != null && item.toString().trim().isNotEmpty)
            item.toString().trim(),
    ];
    final state = context.read<AppState>();
    state.setStaffAdminRole(role, officeIds: officeIds);
    if (role == 'super_admin') {
      var toolsOpen = false;
      try {
        final prefs = await SharedPreferences.getInstance();
        toolsOpen = prefs.getBool(AppState.superAdminToolsStorageKey) ?? false;
      } catch (e) {
        debugPrint('Super admin tools restore failed: $e');
      }
      if (!mounted) return;
      state.setSuperAdminToolsOpen(toolsOpen);
      if (toolsOpen) _loadAdminViewAsStaff();
      if (!state.adminDebugViewAsActive) {
        await _reloadForAdminViewAsChange(visibility: null, adminAll: true);
      }
    }
  }

  Future<void> _onSuperAdminToolsChanged(
    bool open, {
    required bool reloadOwnTasks,
  }) async {
    if (!open) {
      setState(() {
        if (_selectedNav == 'Group Performance' ||
            _selectedNav == 'Individual Performance' ||
            _selectedNav == 'POC') {
          _selectedNav = 'Home';
        }
      });
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(AppState.superAdminToolsStorageKey, open);
    } catch (e) {
      debugPrint('Super admin tools persist failed: $e');
    }
    if (!mounted) return;
    if (open) {
      _loadAdminViewAsStaff();
      return;
    }
    if (reloadOwnTasks) {
      await _reloadForAdminViewAsChange(visibility: null, adminAll: true);
    }
  }

  void _applyInitialNavFromView() {
    final view = readDashboardViewFromUrlOrSession()?.trim().toLowerCase();
    if (view == null || view.isEmpty) return;
    switch (view) {
      case 'project':
        _selectedNav = 'Projects';
      case 'tasks':
      case 'overview':
      case 'default':
        _selectedNav = 'Tasks';
      case 'all':
        _selectedNav = _navAllWork;
      default:
        break;
    }
  }

  void _openInitialDeepLink() {
    final subtaskId = readSubtaskIdFromUrlOrSession();
    if (subtaskId != null && subtaskId.isNotEmpty) {
      setState(() {
        _selectedNav = _navAllWork;
        _detailStack
          ..clear()
          ..add(AsanaDetailSelection.subtask(subtaskId));
      });
      return;
    }
    final taskId = readTaskIdFromUrlOrSession();
    if (taskId != null && taskId.isNotEmpty) {
      setState(() {
        _selectedNav = 'Tasks';
        _detailStack
          ..clear()
          ..add(AsanaDetailSelection.task(taskId));
      });
      return;
    }
    final projectId = readProjectIdFromUrlOrSession();
    if (projectId != null && projectId.isNotEmpty) {
      setState(() {
        _selectedNav = 'Projects';
        _detailStack
          ..clear()
          ..add(AsanaDetailSelection.project(projectId));
      });
      return;
    }
    final discussionId = readDiscussionIdFromUrlOrSession();
    if (discussionId != null && discussionId.isNotEmpty) {
      setState(() {
        _selectedNav = 'Discussion';
        _linkedDiscussionThreadId = discussionId;
        _detailStack.clear();
      });
    }
  }

  @override
  void dispose() {
    AsanaBlockingLoadingOverlay.hideAll();
    _searchController.dispose();
    _adminViewAsSnapshot.dispose();
    super.dispose();
  }

  void _selectSidebarNav(String label) {
    if (_selectedNav != label) {
      _showNavigationLoadingUntilNextFrame();
    }
    setState(() {
      _selectedNav = label;
      if (label != 'Discussion') {
        _linkedDiscussionThreadId = null;
      }
      _detailStack.clear();
      if (MediaQuery.sizeOf(context).width < _kSidebarAutoHideWidth) {
        _sidebarOpenOverride = false;
      }
    });
    // Drop ?task= / session deep-link so refresh does not reopen the slide.
    _syncWebLocationToDetailStack();
  }

  bool _pocNavAllowed(AppState state) =>
      state.superAdminToolsOpen && !state.adminDebugViewAsActive;

  String _navButtonLabel(String id) {
    if (id == 'Projects') return 'List';
    if (id == 'POC') return 'Profile';
    return id;
  }

  Widget _sidebarNavTile(
    AsanaLandingPalette palette,
    String id, {
    bool compact = false,
  }) {
    return _SidebarNavTile(
      label: _navButtonLabel(id),
      palette: palette,
      selected: _selectedNav == id,
      compact: compact,
      onTap: () => _selectSidebarNav(id),
    );
  }

  Widget _buildSidebarBody(AsanaLandingPalette palette) {
    final state = context.watch<AppState>();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
            children: [
              for (final label in _navItemsBeforeWork)
                _sidebarNavTile(palette, label),
              _SidebarSectionLabel(label: 'Work', palette: palette),
              Padding(
                padding: const EdgeInsets.only(
                  left: 12,
                  top: _kPrimaryToSecondaryGap,
                  bottom: _kPrimaryToSecondaryGap,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final label in _workNavItems)
                      _sidebarNavTile(palette, label, compact: true),
                  ],
                ),
              ),
              for (final label in [
                ..._navItemsAfterWork,
                if (state.showPeopleNav) 'People',
              ])
                _sidebarNavTile(palette, label),
              if (_pocNavAllowed(state)) _sidebarNavTile(palette, 'POC'),
              if (state.showPerformanceNav)
                for (final label in const [
                  'Group Performance',
                  'Individual Performance',
                ])
                  _sidebarNavTile(palette, label),
              _ThemeSidebarExpandable(
                palette: palette,
                expanded: _themeMenuExpanded,
                selectedThemeId: _themeId,
                onToggle: () =>
                    setState(() => _themeMenuExpanded = !_themeMenuExpanded),
                onSelectTheme: (id) => setState(() {
                  _themeId = id;
                  _themeMenuExpanded = false;
                  AsanaFilterCookieStorage.save(_themeCookieKey, {
                    'themeId': id,
                  });
                }),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
          child: Text(
            kAppCreditLine,
            style: asanaTextStyle(
              Theme.of(context).textTheme.bodySmall,
              fontSize: 11,
              height: 1.3,
              color: palette.onSidebarMuted,
            ),
          ),
        ),
        _SidebarUserAvatar(
          palette: palette,
          onToolsChanged: _onSuperAdminToolsChanged,
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = _palette;
    final state = context.watch<AppState>();
    final adminViewMode = state.adminViewMode;
    final showStaffViewAsMenu = state.showStaffViewAsMenu;
    final screenWidth = MediaQuery.sizeOf(context).width;
    final sidebarOverlay = screenWidth < _kSidebarAutoHideWidth;
    final sidebarOpen = _sidebarOpenOverride ?? !sidebarOverlay;
    if (_lastScreenWidth != null &&
        _lastScreenWidth! >= _kSidebarAutoHideWidth &&
        sidebarOverlay &&
        sidebarOpen) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() => _sidebarOpenOverride = false);
      });
    }
    _lastScreenWidth = screenWidth;

    final inlineSidebar = !sidebarOverlay && sidebarOpen;
    final overlaySidebar = sidebarOverlay && sidebarOpen;
    final sidebarVisible = inlineSidebar || overlaySidebar;
    final compactBanner = screenWidth < 600;
    final showSearchField = _searchAppliesToSelectedNav;
    final searchWidth = compactBanner ? screenWidth * 0.42 : screenWidth / 3;
    final asanaTheme = buildAsanaTheme(
      Theme.of(context),
      seedColor: palette.accent,
    );
    final titleStyle = asanaTextStyle(
      asanaTheme.textTheme.titleMedium,
      fontWeight: FontWeight.w600,
      fontSize: 15,
      color: palette.onBanner,
    );
    final titleFontSize = titleStyle?.fontSize ?? 15;
    final searchBarHeight = titleFontSize * 2.5;
    final searchTextStyle = asanaTextStyle(
      asanaTheme.textTheme.bodyMedium,
      fontSize: 14,
      height: 1.25,
      color: palette.darkChrome ? palette.onSidebar : kAsanaTextPrimary,
    );

    return Theme(
      data: asanaTheme,
      child: Scaffold(
        body: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Material(
              color: palette.banner,
              elevation: 1,
              child: SafeArea(
                bottom: false,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 8,
                  ),
                  child: Row(
                    children: [
                      IconButton(
                        icon: Icon(
                          sidebarVisible ? Icons.menu_open : Icons.menu,
                          color: palette.onBanner,
                        ),
                        tooltip: sidebarVisible ? 'Hide panel' : 'Show panel',
                        onPressed: () =>
                            setState(() => _sidebarOpenOverride = !sidebarOpen),
                      ),
                      Expanded(
                        child: Center(
                          child: showSearchField
                              ? SizedBox(
                                  width: searchWidth,
                                  height: searchBarHeight,
                                  child: TextField(
                                    controller: _searchController,
                                    style: searchTextStyle,
                                    decoration: InputDecoration(
                                      hintText: 'Search',
                                      hintStyle: asanaTextStyle(
                                        asanaTheme.textTheme.bodyMedium,
                                        fontSize: 14,
                                        color: palette.darkChrome
                                            ? palette.onSidebarMuted
                                            : kAsanaTextSecondary,
                                      ),
                                      filled: true,
                                      fillColor: palette.searchField,
                                      isDense: true,
                                      contentPadding: EdgeInsets.symmetric(
                                        horizontal: 12,
                                        vertical:
                                            (searchBarHeight -
                                                titleFontSize * 1.2) /
                                            2,
                                      ),
                                      prefixIcon: Icon(
                                        Icons.search,
                                        size: titleFontSize * 1.35,
                                        color: palette.darkChrome
                                            ? palette.onSidebarMuted
                                            : Colors.black54,
                                      ),
                                      prefixIconConstraints: BoxConstraints(
                                        minWidth: searchBarHeight,
                                        minHeight: searchBarHeight,
                                      ),
                                      border: OutlineInputBorder(
                                        borderRadius: BorderRadius.circular(8),
                                        borderSide: BorderSide.none,
                                      ),
                                      enabledBorder: OutlineInputBorder(
                                        borderRadius: BorderRadius.circular(8),
                                        borderSide: BorderSide.none,
                                      ),
                                      focusedBorder: OutlineInputBorder(
                                        borderRadius: BorderRadius.circular(8),
                                        borderSide: BorderSide(
                                          color: palette.accent,
                                          width: 1.5,
                                        ),
                                      ),
                                    ),
                                  ),
                                )
                              : const SizedBox.shrink(),
                        ),
                      ),
                      if (showStaffViewAsMenu) ...[
                        Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: _buildAdminViewAsButton(palette),
                        ),
                      ],
                      Padding(
                        padding: const EdgeInsets.only(left: 8, right: 12),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 6,
                          ),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 4,
                              vertical: 8,
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                _AsanaBannerLogo(height: titleFontSize * 1.6),
                                SizedBox(width: compactBanner ? 6 : 8),
                                Text(
                                  compactBanner
                                      ? 'Project\nTracker'
                                      : 'Project Tracker',
                                  style: titleStyle?.copyWith(
                                    fontSize: compactBanner
                                        ? 12
                                        : titleFontSize,
                                    height: compactBanner ? 1.05 : 1.2,
                                  ),
                                  maxLines: compactBanner ? 2 : 1,
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            Expanded(
              child: Stack(
                clipBehavior: Clip.hardEdge,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (!sidebarOverlay)
                        ClipRect(
                          child: AnimatedContainer(
                            duration: _kSidebarAnimDuration,
                            curve: Curves.easeInOut,
                            width: sidebarOpen ? _kSidebarWidth : 0,
                            child: Material(
                              color: palette.sidebar,
                              child: SizedBox(
                                width: _kSidebarWidth,
                                child: _buildSidebarBody(palette),
                              ),
                            ),
                          ),
                        ),
                      Expanded(
                        child: ListenableBuilder(
                          listenable: _searchController,
                          builder: (context, _) {
                            final q = _searchController.text;
                            final screenW = MediaQuery.sizeOf(context).width;
                            final basePanelWidth = (screenW * 0.504).clamp(
                              480.0,
                              672.0,
                            );
                            final panelWidth =
                                _detailStack.isNotEmpty &&
                                    screenW < _kDetailFullWidthBreakpoint
                                ? screenW
                                : basePanelWidth;
                            return Stack(
                              fit: StackFit.expand,
                              children: [
                                _buildMainContent(
                                  palette: palette,
                                  searchQuery: _searchAppliesToSelectedNav
                                      ? q
                                      : '',
                                ),
                                Positioned.fill(
                                  child: IgnorePointer(
                                    ignoring: _detailStack.isEmpty,
                                    child: AnimatedOpacity(
                                      duration: _kDetailSlideDuration,
                                      opacity: _detailStack.isEmpty ? 0 : 1,
                                      child: GestureDetector(
                                        behavior: HitTestBehavior.opaque,
                                        onTap: _dismissAllDetails,
                                        child: const ColoredBox(
                                          color: Color(0x33000000),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                                Positioned(
                                  right: 0,
                                  top: 0,
                                  bottom: 0,
                                  child: AnimatedSwitcher(
                                    duration: _kDetailSlideDuration,
                                    switchInCurve: Curves.easeOutCubic,
                                    switchOutCurve: Curves.easeInCubic,
                                    transitionBuilder: (child, animation) {
                                      final offset = Tween<Offset>(
                                        begin: const Offset(1, 0),
                                        end: Offset.zero,
                                      ).animate(animation);
                                      return SlideTransition(
                                        position: offset,
                                        child: child,
                                      );
                                    },
                                    child: _detailStack.isEmpty
                                        ? const SizedBox.shrink(
                                            key: ValueKey<String>(
                                              'detail-closed',
                                            ),
                                          )
                                        : AsanaDetailSlidePanel(
                                            key: ValueKey<String>(
                                              _detailPanelKey(),
                                            ),
                                            width: panelWidth,
                                            palette: palette,
                                            stack:
                                                List<AsanaDetailSelection>.from(
                                                  _detailStack,
                                                ),
                                            detailRefreshToken:
                                                _detailRefreshToken,
                                            onDismissAll: _dismissAllDetails,
                                            onPop: _popDetail,
                                            onPushCreateSubtask: adminViewMode
                                                ? null
                                                : (taskId) => _pushDetail(
                                                    AsanaDetailSelection.createSubtask(
                                                      taskId,
                                                    ),
                                                  ),
                                            onPushSubtask: (id) {
                                              AsanaBlockingLoadingOverlay.show(
                                                context,
                                              );
                                              _pushDetail(
                                                AsanaDetailSelection.subtask(
                                                  id,
                                                ),
                                              );
                                              WidgetsBinding.instance
                                                  .addPostFrameCallback((_) {
                                                    Future<void>.delayed(
                                                      const Duration(
                                                        milliseconds: 450,
                                                      ),
                                                      () {
                                                        AsanaBlockingLoadingOverlay.hide();
                                                      },
                                                    );
                                                  });
                                            },
                                            onPushCreateTaskForProject:
                                                adminViewMode
                                                ? null
                                                : (projectId, {subprojectId}) =>
                                                    _pushDetail(
                                                    AsanaDetailSelection.createTask(
                                                      initialProjectId:
                                                          projectId,
                                                      initialSubprojectId:
                                                          subprojectId,
                                                    ),
                                                  ),
                                            onPushTaskFromProject: (taskId) =>
                                                _pushDetail(
                                                  AsanaDetailSelection.task(
                                                    taskId,
                                                  ),
                                                ),
                                            onPushCreateSubproject:
                                                adminViewMode
                                                ? null
                                                : (projectId) => _pushDetail(
                                                    AsanaDetailSelection
                                                        .createSubproject(
                                                      projectId,
                                                    ),
                                                  ),
                                            onPushSubproject:
                                                (subprojectId, projectId) =>
                                                    _pushDetail(
                                                      AsanaDetailSelection
                                                          .subproject(
                                                        subprojectId:
                                                            subprojectId,
                                                        projectId: projectId,
                                                      ),
                                                    ),
                                            onSubprojectCreated:
                                                _handleSubprojectCreated,
                                            onTaskChanged: _handleTaskChanged,
                                            onProposalCreated:
                                                _handleProposalCreated,
                                            onProposalChanged:
                                                _handleProposalChanged,
                                            onProposalDeleted:
                                                _handleProposalDeleted,
                                            onTaskCreated: _handleTaskCreated,
                                            onDiscussionCreated:
                                                _handleDiscussionCreated,
                                            onProjectCreated:
                                                _handleProjectCreated,
                                            onProjectChanged:
                                                _handleProjectChanged,
                                            onSubtaskCreated:
                                                _handleSubtaskCreated,
                                            onSubtaskChanged:
                                                _handleSubtaskChanged,
                                          ),
                                  ),
                                ),
                              ],
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                  if (sidebarOverlay) ...[
                    Positioned.fill(
                      child: IgnorePointer(
                        ignoring: !overlaySidebar,
                        child: AnimatedOpacity(
                          duration: _kSidebarAnimDuration,
                          opacity: overlaySidebar ? 1 : 0,
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: () =>
                                setState(() => _sidebarOpenOverride = false),
                            child: const ColoredBox(color: Color(0x33000000)),
                          ),
                        ),
                      ),
                    ),
                    Positioned(
                      left: 0,
                      top: 0,
                      bottom: 0,
                      child: ClipRect(
                        child: AnimatedSlide(
                          duration: _kSidebarAnimDuration,
                          curve: Curves.easeInOut,
                          offset: overlaySidebar
                              ? Offset.zero
                              : const Offset(-1, 0),
                          child: Material(
                            elevation: 8,
                            color: palette.sidebar,
                            child: SizedBox(
                              width: _kSidebarWidth,
                              child: _buildSidebarBody(palette),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// "Theme" nav row — same look as [ _SidebarNavTile ]; expands theme list below.
class _ThemeSidebarExpandable extends StatelessWidget {
  const _ThemeSidebarExpandable({
    required this.palette,
    required this.expanded,
    required this.selectedThemeId,
    required this.onToggle,
    required this.onSelectTheme,
  });

  final AsanaLandingPalette palette;
  final bool expanded;
  final String selectedThemeId;
  final VoidCallback onToggle;
  final ValueChanged<String> onSelectTheme;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _SidebarNavTile(
          label: 'Theme',
          palette: palette,
          selected: expanded,
          onTap: onToggle,
          trailing: Icon(
            expanded ? Icons.keyboard_arrow_up : Icons.keyboard_arrow_down,
            size: 22,
            color: expanded
                ? (palette.darkChrome
                      ? Colors.white
                      : palette.accent.withValues(alpha: 0.95))
                : palette.onSidebarMuted,
          ),
        ),
        AnimatedSize(
          duration: _kSidebarAnimDuration,
          curve: Curves.easeInOut,
          alignment: Alignment.topCenter,
          child: expanded
              ? Padding(
                  padding: const EdgeInsets.only(left: 8, top: 2, bottom: 4),
                  child: Column(
                    children: [
                      for (final p in AsanaLandingPalette.all)
                        _SidebarNavTile(
                          label: p.id,
                          palette: palette,
                          selected: selectedThemeId == p.id,
                          onTap: () => onSelectTheme(p.id),
                          leading: Container(
                            width: 12,
                            height: 12,
                            decoration: BoxDecoration(
                              color: p.menuSwatch ?? p.banner,
                              shape: BoxShape.circle,
                              border: Border.all(color: Colors.black26),
                            ),
                          ),
                          densePadding: true,
                        ),
                    ],
                  ),
                )
              : const SizedBox(width: double.infinity),
        ),
      ],
    );
  }
}

class _SidebarSectionLabel extends StatelessWidget {
  const _SidebarSectionLabel({required this.label, required this.palette});

  final String label;
  final AsanaLandingPalette palette;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: SizedBox(
        height: _SidebarNavTile.primaryHeight,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Align(
            alignment: Alignment.centerLeft,
            child: Text(
              label,
              style: asanaTextStyle(
                Theme.of(context).textTheme.bodyMedium,
                fontWeight: FontWeight.w600,
                fontSize: 14,
                color: palette.onSidebar,
                height: 1.25,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SidebarNavTile extends StatelessWidget {
  const _SidebarNavTile({
    required this.label,
    required this.palette,
    required this.selected,
    required this.onTap,
    this.trailing,
    this.leading,
    this.densePadding = false,
    this.compact = false,
  });

  final String label;
  final AsanaLandingPalette palette;
  final bool selected;
  final VoidCallback onTap;
  final Widget? trailing;
  final Widget? leading;
  final bool densePadding;
  final bool compact;

  static const double primaryHeight = 48;
  static const double _kTileHeight = primaryHeight;
  static const double _kTileHeightDense = 44;
  static const double _kTileHeightCompact = 36;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tileHeight = compact
        ? _kTileHeightCompact
        : (densePadding ? _kTileHeightDense : _kTileHeight);
    final textColor = selected
        ? (palette.levelBadges != null
              ? (palette.selectedNav.computeLuminance() > 0.55
                    ? const Color(0xFF1A1A1A)
                    : Colors.white)
              : (palette.darkChrome ? Colors.white : palette.accent))
        : palette.onSidebar;
    final textStyle = asanaTextStyle(
      theme.textTheme.bodyMedium,
      fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
      fontSize: 14,
      color: textColor,
      height: 1.25,
    );

    return Padding(
      padding: EdgeInsets.symmetric(vertical: compact ? 0 : 2),
      child: Material(
        color: selected ? palette.selectedNav : Colors.transparent,
        borderRadius: BorderRadius.circular(8),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(8),
          child: Container(
            height: tileHeight,
            decoration: selected && palette.darkChrome
                ? const BoxDecoration(
                    border: Border(
                      left: BorderSide(color: Colors.white, width: 3),
                    ),
                  )
                : null,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                children: [
                  if (leading != null) ...[leading!, const SizedBox(width: 10)],
                  Expanded(
                    child: Text(
                      label,
                      style: textStyle,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (trailing != null) ...[
                    const SizedBox(width: 4),
                    trailing!,
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Bottom-left sidebar avatar with staff initials (e.g. Ken Lee → KL) and log out button.
class _SidebarUserAvatar extends StatefulWidget {
  const _SidebarUserAvatar({
    required this.palette,
    required this.onToolsChanged,
  });

  final AsanaLandingPalette palette;
  final Future<void> Function(bool open, {required bool reloadOwnTasks})
  onToolsChanged;

  @override
  State<_SidebarUserAvatar> createState() => _SidebarUserAvatarState();
}

class _SidebarUserAvatarState extends State<_SidebarUserAvatar> {
  static const int _toolsTapCount = 5;
  static const Duration _toolsTapWindow = Duration(seconds: 2);

  final List<DateTime> _toolsTapTimes = [];

  Future<void> _confirmLogOut(BuildContext context) async {
    AsanaBlockingLoadingOverlay.hideAll();
    final ok = await showAsanaConfirmDialog(
      context: context,
      title: 'Log out',
      content: 'Are you sure you want to log out?',
      confirmText: 'Log out',
      isDestructive: true,
      palette: widget.palette,
    );
    if (ok == true) {
      AsanaBlockingLoadingOverlay.hideAll();
      try {
        await signOutActiveUser();
      } finally {
        AsanaBlockingLoadingOverlay.hideAll();
      }
    }
  }

  Future<void> _handleAvatarTap(BuildContext context) async {
    final state = context.read<AppState>();
    if (!state.isSuperAdmin) return;

    final now = DateTime.now();
    _toolsTapTimes.removeWhere((t) => now.difference(t) > _toolsTapWindow);
    _toolsTapTimes.add(now);
    if (_toolsTapTimes.length < _toolsTapCount) return;
    _toolsTapTimes.clear();

    final next = !state.superAdminToolsOpen;
    final reloadOwnTasks = !next && state.adminDebugViewAsActive;
    state.setSuperAdminToolsOpen(next);
    await widget.onToolsChanged(next, reloadOwnTasks: reloadOwnTasks);
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < 104) {
          return const SizedBox(height: 64);
        }

        final state = context.watch<AppState>();
        var displayName = state.currentStaffDisplayName?.trim() ?? '';
        if (displayName.isEmpty) {
          displayName = SsoAuthService.currentName?.trim() ?? '';
        }
        final initials = asanaStaffInitials(
          displayName.isNotEmpty ? displayName : '?',
        );
        final toolsOpen = state.superAdminToolsOpen;
        final viewingAsStaff = state.adminDebugViewAsActive;
        final avatarText = toolsOpen && !viewingAsStaff ? 'Admin' : initials;
        return Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
          child: Row(
            children: [
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => _handleAvatarTap(context),
                child: Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: widget.palette.accent,
                    shape: BoxShape.circle,
                  ),
                  alignment: Alignment.center,
                  child: Text(
                    avatarText,
                    style: asanaTextStyle(
                      Theme.of(context).textTheme.labelLarge,
                      fontSize: toolsOpen && !viewingAsStaff ? 11 : 14,
                      fontWeight: FontWeight.w700,
                      color: Colors.white,
                      height: 1,
                    ),
                  ),
                ),
              ),
              if (toolsOpen && !viewingAsStaff) ...[
                const SizedBox(width: 8),
                Text(
                  'Super admin',
                  style: asanaTextStyle(
                    Theme.of(context).textTheme.labelSmall,
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: widget.palette.darkChrome
                        ? widget.palette.onSidebarMuted
                        : kAsanaTextSecondary,
                  ),
                ),
              ],
              const Spacer(),
              IconButton(
                onPressed: () => _confirmLogOut(context),
                icon: const Icon(Icons.logout),
                color: widget.palette.darkChrome
                    ? Colors.white
                    : kAsanaTextSecondary,
                tooltip: 'Log out',
                splashRadius: 20,
              ),
            ],
          ),
        );
      },
    );
  }
}

/// App logo in the top banner (same asset as login).
class _AsanaBannerLogo extends StatelessWidget {
  const _AsanaBannerLogo({required this.height});

  final double height;

  @override
  Widget build(BuildContext context) {
    return ProjectTrackerLogo(
      height: height,
      semanticLabel: 'Project Tracker logo',
    );
  }
}
