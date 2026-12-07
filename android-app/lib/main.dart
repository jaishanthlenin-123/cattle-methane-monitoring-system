import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'screens/main_shell.dart';
import 'services/telemetry_provider.dart';
import 'theme/app_theme.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const CattleMonitorApp(autoConnect: true));
}

class CattleMonitorApp extends StatelessWidget {
  const CattleMonitorApp({super.key, this.autoConnect = false});

  final bool autoConnect;

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider<TelemetryProvider>(
          create: (_) => TelemetryProvider(autoConnect: autoConnect),
        ),
      ],
      child: MaterialApp(
        title: 'Cattle Monitor',
        debugShowCheckedModeBanner: false,
        theme: AppTheme.lightTheme(),
        home: const MainShell(),
      ),
    );
  }
}
