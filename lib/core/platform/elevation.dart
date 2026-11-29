import 'elevation_stub.dart' if (dart.library.io) 'elevation_io.dart' as impl;

/// Windows: starts this app again with administrator rights (the UAC
/// prompt). True when the elevated copy started; false when the user said
/// no, or anywhere else.
Future<bool> relaunchAsAdmin() => impl.relaunchAsAdmin();
