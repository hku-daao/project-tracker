/// A proposal and the rows that belong on its one screen.
class ProposalRecord {
  const ProposalRecord({
    required this.id,
    required this.title,
    required this.request,
    this.createdBy,
    this.raisedOnRepresentative,
    this.dateWanted,
    this.answerDateWanted = '',
    this.dateDeveloped,
    this.answerDateDeveloped = '',
    this.agreedDate,
    this.raisedByRecord = 'Requested',
    this.raisedOnRecord = 'Received',
    this.createdAt,
    this.updatedAt,
    this.raisedByRepName = '',
    this.raisedOnRepName = '',
    this.raisedByOffice = '',
    this.raisedByTeam = '',
    this.raisedOnOffice = '',
    this.raisedOnTeam = '',
    this.meetings = const [],
    this.workCompleted = 0,
    this.workCount = 0,
  });

  final String id;
  final String title;
  final String request;
  final String? createdBy;
  final String? raisedOnRepresentative;
  final DateTime? dateWanted;
  final String answerDateWanted;
  final DateTime? dateDeveloped;
  final String answerDateDeveloped;
  final DateTime? agreedDate;
  final String raisedByRecord;
  final String raisedOnRecord;
  final DateTime? createdAt;
  final DateTime? updatedAt;
  final String raisedByRepName;
  final String raisedOnRepName;
  final String raisedByOffice;
  final String raisedByTeam;
  final String raisedOnOffice;
  final String raisedOnTeam;
  final List<ProposalMeeting> meetings;

  /// Linked tasks and sub-tasks that are Completed. List display only.
  final int workCompleted;

  /// Linked tasks and sub-tasks that are still on the proposal. List display only.
  final int workCount;

  ProposalRecord copyWithListFields({
    String raisedByRepName = '',
    String raisedOnRepName = '',
    String raisedByOffice = '',
    String raisedByTeam = '',
    String raisedOnOffice = '',
    String raisedOnTeam = '',
    List<ProposalMeeting> meetings = const [],
    int workCompleted = 0,
    int workCount = 0,
  }) {
    return ProposalRecord(
      id: id,
      title: title,
      request: request,
      createdBy: createdBy,
      raisedOnRepresentative: raisedOnRepresentative,
      dateWanted: dateWanted,
      answerDateWanted: answerDateWanted,
      dateDeveloped: dateDeveloped,
      answerDateDeveloped: answerDateDeveloped,
      agreedDate: agreedDate,
      raisedByRecord: raisedByRecord,
      raisedOnRecord: raisedOnRecord,
      createdAt: createdAt,
      updatedAt: updatedAt,
      raisedByRepName: raisedByRepName,
      raisedOnRepName: raisedOnRepName,
      raisedByOffice: raisedByOffice,
      raisedByTeam: raisedByTeam,
      raisedOnOffice: raisedOnOffice,
      raisedOnTeam: raisedOnTeam,
      meetings: meetings,
      workCompleted: workCompleted,
      workCount: workCount,
    );
  }

  static const raisedByRecords = [
    'Requested',
    'Resting',
    'Withdrawn',
    'Closed',
  ];

  static const raisedOnRecords = [
    'Received',
    'Studying',
    'Can take up',
    'Working on it',
    'Cannot take up',
    'Completed',
  ];

  static const solutionRecords = [
    'Drafted',
    'Reviewing',
    'Chosen',
    'Set aside',
  ];
}

class ProposalMember {
  const ProposalMember({
    required this.staffId,
    required this.side,
    this.name = '',
  });

  final String staffId;
  final String side;
  final String name;
}

class ProposalComment {
  const ProposalComment({
    required this.id,
    required this.body,
    this.createdBy,
    this.authorName = '',
    this.createdAt,
  });

  final String id;
  final String body;
  final String? createdBy;
  final String authorName;
  final DateTime? createdAt;
}

class ProposalMeeting {
  const ProposalMeeting({
    required this.id,
    required this.meetingDate,
    required this.actions,
    this.summary = '',
    this.raisedByAgreement = '',
    this.raisedOnAgreement = '',
    this.combinedAgreement = '',
    this.createdBy,
  });

  final String id;
  final DateTime? meetingDate;
  final List<String> actions;
  final String summary;
  final String raisedByAgreement;
  final String raisedOnAgreement;
  final String combinedAgreement;
  final String? createdBy;
}

class ProposalSolutionLink {
  const ProposalSolutionLink({
    required this.label,
    this.taskId,
    this.subtaskId,
    this.dueDate,
    this.workStatus = '',
  });

  final String label;
  final String? taskId;
  final String? subtaskId;
  final DateTime? dueDate;

  /// Incomplete, Completed, Paused, or Deleted. Empty when the link has not been read.
  final String workStatus;
}

class ProposalSolution {
  const ProposalSolution({
    required this.id,
    required this.plan,
    required this.record,
    required this.links,
    this.date,
    this.sortOrder = 0,
  });

  final String id;
  final String plan;
  final String record;
  final DateTime? date;
  final List<ProposalSolutionLink> links;
  final int sortOrder;
}

class ProposalDetail {
  const ProposalDetail({
    required this.proposal,
    required this.members,
    required this.comments,
    required this.meetings,
    required this.solutions,
  });

  final ProposalRecord proposal;
  final List<ProposalMember> members;
  final List<ProposalComment> comments;
  final List<ProposalMeeting> meetings;
  final List<ProposalSolution> solutions;
}

class ProposalWorkItem {
  const ProposalWorkItem({
    required this.id,
    required this.name,
    this.dueDate,
    this.workStatus = 'Incomplete',
  });

  final String id;
  final String name;
  final DateTime? dueDate;
  final String workStatus;
}

class ProposalWorkTaskNode {
  const ProposalWorkTaskNode({
    required this.id,
    required this.name,
    this.dueDate,
    this.workStatus = 'Incomplete',
    this.subtasks = const [],
  });

  final String id;
  final String name;
  final DateTime? dueDate;
  final String workStatus;
  final List<ProposalWorkItem> subtasks;
}

class ProposalWorkGroup {
  const ProposalWorkGroup({
    required this.id,
    required this.name,
    this.tasks = const [],
  });

  final String id;
  final String name;
  final List<ProposalWorkTaskNode> tasks;
}

class ProposalWorkProject {
  const ProposalWorkProject({
    required this.id,
    required this.name,
    this.groups = const [],
  });

  final String id;
  final String name;
  final List<ProposalWorkGroup> groups;
}

bool proposalSameDay(DateTime a, DateTime b) =>
    a.year == b.year && a.month == b.month && a.day == b.day;

/// Agreed delivery date is the day both solve-by dates name.
/// It stays empty while either date is missing or the two days differ.
DateTime? proposalAgreedDate({
  required DateTime? dateWanted,
  required DateTime? dateDeveloped,
}) {
  if (dateWanted == null || dateDeveloped == null) return null;
  if (!proposalSameDay(dateWanted, dateDeveloped)) return null;
  return DateTime(dateWanted.year, dateWanted.month, dateWanted.day);
}

/// Latest due date among linked tasks and sub-tasks. Not stored.
DateTime? proposalExpectedCompletion(Iterable<ProposalSolutionLink> links) {
  DateTime? latest;
  for (final link in links) {
    final due = link.dueDate;
    if (due == null) continue;
    final day = DateTime(due.year, due.month, due.day);
    if (latest == null || day.isAfter(latest)) latest = day;
  }
  return latest;
}

/// Status a person sees on a task or sub-task.
String proposalWorkStatus({String? status, String? pauseStatus}) {
  final s = (status ?? '').trim().toLowerCase();
  final p = (pauseStatus ?? '').trim().toLowerCase();
  if (s == 'deleted' || s == 'delete') return 'Deleted';
  if (p == 'paused') return 'Paused';
  if (s == 'completed' || s == 'complete') return 'Completed';
  return 'Incomplete';
}

/// A paused or deleted task or sub-task cannot be linked to a solution.
bool proposalWorkCanLink(String workStatus) {
  final status = workStatus.trim().toLowerCase();
  return status != 'paused' && status != 'deleted';
}

/// Solution status from its links. Empty when nothing is linked.
/// One incomplete link makes the solution incomplete.
String? proposalSolutionStatus(Iterable<ProposalSolutionLink> links) {
  final statuses = [
    for (final link in links)
      if (proposalWorkCanLink(link.workStatus)) link.workStatus.trim(),
  ];
  if (statuses.isEmpty) return null;
  if (statuses.any((status) => status != 'Completed')) return 'Incomplete';
  return 'Completed';
}

String proposalCombinedAgreement(String raisedBy, String raisedOn) {
  if (raisedBy == 'Not agreed' || raisedOn == 'Not agreed') return 'Not agreed';
  if (raisedBy == 'Agreed' && raisedOn == 'Agreed') return 'Agreed';
  return '';
}

int proposalActionCount(Iterable<ProposalMeeting> meetings) {
  var count = 0;
  for (final meeting in meetings) {
    for (final action in meeting.actions) {
      if (action.trim().isNotEmpty) count++;
    }
  }
  return count;
}

/// Action items on meetings both sides marked Agreed.
int proposalAgreedActionCount(Iterable<ProposalMeeting> meetings) {
  var count = 0;
  for (final meeting in meetings) {
    if (proposalCombinedAgreement(
          meeting.raisedByAgreement,
          meeting.raisedOnAgreement,
        ) !=
        'Agreed') {
      continue;
    }
    for (final action in meeting.actions) {
      if (action.trim().isNotEmpty) count++;
    }
  }
  return count;
}
