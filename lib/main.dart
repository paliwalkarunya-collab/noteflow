import 'package:material_ui/material_ui.dart';

import 'app.dart';
import 'state/noteflow_controller.dart';
import 'storage/notebook_repository.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final repository = LocalNotebookRepository();
  final controller = NoteflowController(repository: repository);
  await controller.initialize();
  runApp(NoteFlowApp(controller: controller));
}
