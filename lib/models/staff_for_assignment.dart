/// Row from `office` for assignee filtering.
class OfficeOptionRow {
  const OfficeOptionRow({
    required this.officeId,
    required this.officeName,
    this.bossOfficeId,
  });

  final String officeId;
  final String officeName;

  /// Vice-president office for every team in this office.
  final String? bossOfficeId;
}

/// Row from `team` for assignee filtering (join key: [teamId] == [StaffForAssignment.teamId]).
class TeamOptionRow {
  const TeamOptionRow({
    required this.teamId,
    required this.teamName,
    this.officeId,
  });

  final String teamId;
  final String teamName;
  final String? officeId;
}

/// Minimal row for picking staff by primary key (`staff.id`).
class StaffListRow {
  const StaffListRow({required this.id, required this.name});

  final String id;
  final String name;
}

/// Result of loading `team` + `staff` for the assignee picker (join: `staff.team_id` = `team.team_id`).
class StaffAssigneePickerData {
  const StaffAssigneePickerData({
    required this.offices,
    required this.teams,
    required this.staff,
  });

  final List<OfficeOptionRow> offices;
  final List<TeamOptionRow> teams;
  final List<StaffForAssignment> staff;
}

/// Staff row for multi-select assignee UI (`staff` joined to `team` via `team_id`).
class StaffForAssignment {
  const StaffForAssignment({
    required this.assigneeId,
    required this.name,
    this.staffUuid,
    this.teamId,
    this.officeId,
    this.bossOfficeId,
    this.directorOrAbove = false,
  });

  /// Prefer `staff.app_id`; falls back to `staff.id` string when app_id is null.
  final String assigneeId;
  final String? staffUuid;
  final String name;
  final String? teamId;
  final String? officeId;

  /// Vice-president office copied from this staff member's office.
  final String? bossOfficeId;

  /// `staff.director_or_above`. These people stay in every assignee list.
  final bool directorOrAbove;
}
