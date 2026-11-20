import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_application_1/features/projects/domain/models/site_project.dart';
import 'package:flutter_application_1/features/projects/domain/repositories/project_repository.dart';
import 'package:flutter_application_1/features/projects/data/repositories/firebase_project_repository.dart';

void main() {
  test('ProjectDivisions default values are preserved', () {
    expect(ProjectDivisions.values, containsAll([
      'South 1',
      'South 2',
      'North',
      'CDC',
      'Central',
      'West',
    ]));
  });

  test('FirebaseProjectRepository implements ProjectRepository', () {
    final repo = FirebaseProjectRepository();
    expect(repo, isA<ProjectRepository>());
  });
}
