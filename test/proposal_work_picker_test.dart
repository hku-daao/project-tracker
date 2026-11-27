import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:project_tracker/models/proposal.dart';
import 'package:project_tracker/screens/asana/asana_proposal_link_picker.dart';

ProposalWorkTaskNode _task(String id, String name) {
  return ProposalWorkTaskNode(id: id, name: name);
}

void main() {
  testWidgets('work picker stays on screen and keeps empty choices last', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final projects = [
      ProposalWorkProject(
        id: 'p-z',
        name: 'Zebra',
        groups: [
          ProposalWorkGroup(
            id: 's-b',
            name: 'Beta',
            tasks: [_task('t-b', 'Beta task')],
          ),
          ProposalWorkGroup(
            id: '',
            name: 'This project',
            tasks: [_task('t-direct', 'Direct task')],
          ),
        ],
      ),
      ProposalWorkProject(
        id: '',
        name: 'No project',
        groups: [
          ProposalWorkGroup(
            id: '',
            name: 'This project',
            tasks: [_task('t-none', 'Loose task')],
          ),
        ],
      ),
      ProposalWorkProject(
        id: 'p-a',
        name: 'Alpha',
        groups: [
          ProposalWorkGroup(
            id: 's-a',
            name: 'Alpha sub',
            tasks: [_task('t-a', 'Alpha task')],
          ),
        ],
      ),
    ];

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.bottomRight,
            child: Builder(
              builder: (context) {
                return TextButton(
                  onPressed: () {
                    showProposalWorkPicker(
                      anchorLink: LayerLink(),
                      anchorContext: context,
                      projects: projects,
                    );
                  },
                  child: const Text('Add a task or sub-task'),
                );
              },
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Add a task or sub-task'));
    await tester.pumpAndSettle();

    Rect popupRect() {
      final materials = find.ancestor(
        of: find.text('Done'),
        matching: find.byType(Material),
      );
      Rect? best;
      for (var i = 0; i < materials.evaluate().length; i++) {
        final rect = tester.getRect(materials.at(i));
        if (rect.width > 420) continue;
        if (best == null || rect.height > best.height) best = rect;
      }
      if (best == null) fail('Work picker popup was not found');
      return best!;
    }

    void expectOnScreen() {
      final rect = popupRect();
      expect(rect.left, greaterThanOrEqualTo(0));
      expect(rect.top, greaterThanOrEqualTo(0));
      expect(rect.right, lessThanOrEqualTo(800));
      expect(rect.bottom, lessThanOrEqualTo(600));
      expect(rect.height, greaterThan(40));
    }

    expectOnScreen();

    await tester.tap(find.text('Select project'));
    await tester.pumpAndSettle();
    expectOnScreen();

    final projectNames = ['Alpha', 'Zebra', 'No project'];
    var previous = -1.0;
    for (final name in projectNames) {
      final top = tester.getRect(find.text(name)).top;
      expect(top, greaterThan(previous));
      previous = top;
    }

    await tester.tap(find.text('Zebra'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Select sub-project'));
    await tester.pumpAndSettle();
    expectOnScreen();

    final beta = tester.getRect(find.text('Beta')).top;
    final none = tester.getRect(find.text('No sub-project')).top;
    expect(none, greaterThan(beta));

    await tester.tap(find.text('No sub-project'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Select task'));
    await tester.pumpAndSettle();
    expect(find.text('Direct task'), findsOneWidget);
    expectOnScreen();
  });

  testWidgets('a later dropdown choice replaces a search choice', (tester) async {
    tester.view.physicalSize = const Size(800, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final projects = [
      ProposalWorkProject(
        id: 'p-z',
        name: 'Zebra',
        groups: [
          ProposalWorkGroup(
            id: '',
            name: 'No sub-project',
            tasks: [_task('t-direct', 'Direct task')],
          ),
        ],
      ),
      ProposalWorkProject(
        id: 'p-a',
        name: 'Alpha',
        groups: [
          ProposalWorkGroup(
            id: 's-a',
            name: 'Alpha sub',
            tasks: [_task('t-a', 'Alpha task')],
          ),
        ],
      ),
    ];
    Future<ProposalSolutionLink?>? picked;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) {
              return TextButton(
                onPressed: () {
                  picked = showProposalWorkPicker(
                    anchorLink: LayerLink(),
                    anchorContext: context,
                    projects: projects,
                  );
                },
                child: const Text('Open'),
              );
            },
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Direct');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Task: Direct task'));
    await tester.pumpAndSettle();
    expect(find.text('Task: Direct task'), findsOneWidget);

    await tester.tap(find.text('Zebra'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Alpha'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Select sub-project'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Alpha sub'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Select task'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Alpha task'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();

    final link = await picked;
    expect(link?.taskId, 't-a');
    expect(link?.label, 'Alpha task');
  });

  testWidgets('task can be chosen without a sub-task or a sub-project', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final projects = [
      ProposalWorkProject(
        id: '',
        name: 'No project',
        groups: [
          ProposalWorkGroup(
            id: '',
            name: 'No sub-project',
            tasks: [
              _task('t-loose', 'Loose task'),
              _task('t-free', 'Free task'),
            ],
          ),
        ],
      ),
      ProposalWorkProject(
        id: 'p-a',
        name: 'Alpha',
        groups: [
          ProposalWorkGroup(
            id: 's-a',
            name: 'Alpha sub',
            tasks: [
              ProposalWorkTaskNode(
                id: 't-a',
                name: 'Alpha task',
                subtasks: const [
                  ProposalWorkItem(id: 'st-a', name: 'Alpha step'),
                ],
              ),
            ],
          ),
        ],
      ),
    ];
    Future<ProposalSolutionLink?>? picked;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) {
              return TextButton(
                onPressed: () {
                  picked = showProposalWorkPicker(
                    anchorLink: LayerLink(),
                    anchorContext: context,
                    projects: projects,
                    takenTaskIds: const {'t-loose'},
                    takenSubtaskIds: const {'st-a'},
                  );
                },
                child: const Text('Open'),
              );
            },
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Select task'));
    await tester.pumpAndSettle();
    expect(find.text('Free task'), findsOneWidget);
    expect(find.text('Loose task'), findsNothing);
    expect(find.text('Alpha task'), findsNothing);
    await tester.tap(find.text('Free task'));
    await tester.pumpAndSettle();
    expect(find.text('Task: Free task'), findsOneWidget);

    await tester.tap(find.text('Select project'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Alpha'));
    await tester.pumpAndSettle();
    expect(find.text('Select task'), findsOneWidget);

    await tester.tap(find.text('Select task'));
    await tester.pumpAndSettle();
    expect(find.text('Alpha task'), findsOneWidget);
    await tester.tap(find.text('Alpha task'));
    await tester.pumpAndSettle();
    expect(find.text('Alpha step'), findsNothing);
    expect(find.text('This task'), findsNothing);
    expect(find.text('Task: Alpha task'), findsOneWidget);

    await tester.tap(find.text('—'));
    await tester.pumpAndSettle();
    expect(find.text('—'), findsWidgets);
    expect(find.text('Alpha step'), findsNothing);
    expect(find.text('This task'), findsNothing);

    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    final link = await picked;
    expect(link?.taskId, 't-a');
    expect(link?.subtaskId, isNull);
  });
}
