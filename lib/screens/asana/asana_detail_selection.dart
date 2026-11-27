/// Which record the Asana right-hand detail slide panel is showing.
sealed class AsanaDetailSelection {
  const AsanaDetailSelection();

  const factory AsanaDetailSelection.task(String taskId) =
      AsanaTaskDetailSelection;
  const factory AsanaDetailSelection.subtask(String subtaskId) =
      AsanaSubtaskDetailSelection;
  const factory AsanaDetailSelection.project(String projectId) =
      AsanaProjectDetailSelection;
  const factory AsanaDetailSelection.createSubtask(String parentTaskId) =
      AsanaCreateSubtaskDetailSelection;
  const factory AsanaDetailSelection.createTask({
    String? initialProjectId,
    String? initialSubprojectId,
  }) = AsanaCreateTaskDetailSelection;
  const factory AsanaDetailSelection.createProject() =
      AsanaCreateProjectDetailSelection;
  const factory AsanaDetailSelection.createDiscussion() =
      AsanaCreateDiscussionDetailSelection;
  const factory AsanaDetailSelection.proposal(String proposalId) =
      AsanaProposalDetailSelection;
  const factory AsanaDetailSelection.createProposal() =
      AsanaCreateProposalDetailSelection;
  const factory AsanaDetailSelection.subproject({
    required String subprojectId,
    required String projectId,
  }) = AsanaSubprojectDetailSelection;
  const factory AsanaDetailSelection.createSubproject(String projectId) =
      AsanaCreateSubprojectDetailSelection;
}

final class AsanaTaskDetailSelection extends AsanaDetailSelection {
  const AsanaTaskDetailSelection(this.taskId);
  final String taskId;
}

final class AsanaSubtaskDetailSelection extends AsanaDetailSelection {
  const AsanaSubtaskDetailSelection(this.subtaskId);
  final String subtaskId;
}

final class AsanaProjectDetailSelection extends AsanaDetailSelection {
  const AsanaProjectDetailSelection(this.projectId);
  final String projectId;
}

final class AsanaCreateSubtaskDetailSelection extends AsanaDetailSelection {
  const AsanaCreateSubtaskDetailSelection(this.parentTaskId);
  final String parentTaskId;
}

final class AsanaCreateTaskDetailSelection extends AsanaDetailSelection {
  const AsanaCreateTaskDetailSelection({
    this.initialProjectId,
    this.initialSubprojectId,
  });
  final String? initialProjectId;
  final String? initialSubprojectId;
}

final class AsanaCreateProjectDetailSelection extends AsanaDetailSelection {
  const AsanaCreateProjectDetailSelection();
}

final class AsanaCreateDiscussionDetailSelection extends AsanaDetailSelection {
  const AsanaCreateDiscussionDetailSelection();
}

final class AsanaProposalDetailSelection extends AsanaDetailSelection {
  const AsanaProposalDetailSelection(this.proposalId);
  final String proposalId;
}

final class AsanaCreateProposalDetailSelection extends AsanaDetailSelection {
  const AsanaCreateProposalDetailSelection();
}

final class AsanaSubprojectDetailSelection extends AsanaDetailSelection {
  const AsanaSubprojectDetailSelection({
    required this.subprojectId,
    required this.projectId,
  });
  final String subprojectId;
  final String projectId;
}

final class AsanaCreateSubprojectDetailSelection extends AsanaDetailSelection {
  const AsanaCreateSubprojectDetailSelection(this.projectId);
  final String projectId;
}
