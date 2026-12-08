import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../services/telemetry_provider.dart';
import '../theme/app_theme.dart';
import '../widgets/auth_sheet.dart';
import '../widgets/forge_brand_badge.dart';
import 'analytics_screen.dart';
import 'calibration_screen.dart';
import 'device_list_screen.dart';
import 'export_screen.dart';
import 'home_dashboard_screen.dart';

/// Main bottom-navigation shell connecting the core Android app screens.
class MainShell extends StatefulWidget {
  const MainShell({super.key});

  @override
  State<MainShell> createState() => _MainShellState();
}

class _MainShellState extends State<MainShell> {
  int _selectedIndex = 0;

  static const List<Widget> _pages = [
    HomeDashboardScreen(),
    DeviceListScreen(),
    AnalyticsScreen(),
    ExportScreen(),
    CalibrationScreen(),
  ];

  static const List<String> _titles = [
    'Cattle Monitor',
    'Cattle Devices',
    'Analytics',
    'Data Export',
    'IMU Calibration',
  ];

  @override
  Widget build(BuildContext context) {
    final selectedDeviceId =
        context.select<TelemetryProvider, String>((p) => p.selectedDeviceId);
    final isSignedIn =
        context.select<TelemetryProvider, bool>((p) => p.isSignedIn);

    return Scaffold(
      appBar: AppBar(
        titleSpacing: 12,
        title: Text(_titles[_selectedIndex]),
        actions: [
          Center(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
              decoration: BoxDecoration(
                color: Colors.white.withAlpha(34),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: Colors.white.withAlpha(65)),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.sensors, size: 12, color: Colors.white),
                  const SizedBox(width: 4),
                  Text(
                    selectedDeviceId,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          ),
          IconButton(
            visualDensity: VisualDensity.compact,
            padding: const EdgeInsets.symmetric(horizontal: 4),
            constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
            tooltip: isSignedIn ? 'Account & Role' : 'Researcher Sign In',
            onPressed: () => showAuthBottomSheet(context),
            icon: Icon(
              isSignedIn
                  ? Icons.verified_user_rounded
                  : Icons.account_circle_outlined,
              size: 21,
            ),
          ),
          const Padding(
            padding: EdgeInsets.only(right: 10),
            child: Center(child: PartnerLogosBadge()),
          ),
        ],
      ),
      body: IndexedStack(
        index: _selectedIndex,
        children: _pages,
      ),
      bottomNavigationBar: Container(
        decoration: const BoxDecoration(
          border: Border(
            top: BorderSide(color: AppTheme.borderSubtle, width: 1),
          ),
        ),
        child: NavigationBar(
          selectedIndex: _selectedIndex,
          onDestinationSelected: (idx) => setState(() => _selectedIndex = idx),
          destinations: const [
            NavigationDestination(
              icon: Icon(Icons.dashboard_outlined),
              selectedIcon: Icon(Icons.dashboard_rounded),
              label: 'Home',
            ),
            NavigationDestination(
              icon: Icon(Icons.pets_outlined),
              selectedIcon: Icon(Icons.pets_rounded),
              label: 'Devices',
            ),
            NavigationDestination(
              icon: Icon(Icons.analytics_outlined),
              selectedIcon: Icon(Icons.analytics_rounded),
              label: 'Analytics',
            ),
            NavigationDestination(
              icon: Icon(Icons.file_download_outlined),
              selectedIcon: Icon(Icons.file_download_rounded),
              label: 'Export',
            ),
            NavigationDestination(
              icon: Icon(Icons.tune_outlined),
              selectedIcon: Icon(Icons.tune_rounded),
              label: 'Calibrate',
            ),
          ],
        ),
      ),
    );
  }
}
