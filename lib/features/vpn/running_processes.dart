import 'running_processes_stub.dart' if (dart.library.io) 'running_processes_io.dart' as impl;

/// Executable names of the programs running right now (Windows only;
/// empty elsewhere). System processes are left out.
Future<List<String>> runningProgramNames() => impl.runningProgramNames();
