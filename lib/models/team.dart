/// A team used by the task filters. Members come from `staff.team_id`.
class Team {
  final String id;
  final String name;

  const Team({
    required this.id,
    required this.name,
  });
}
