import 'package:material_ui/material_ui.dart';

/// Compact FORGE + Microcosm partner brand badges rendered at the top-right
/// corner of the AppBar.
class PartnerLogosBadge extends StatelessWidget {
  const PartnerLogosBadge({super.key, this.height = 28});

  final double height;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _LogoBox(
          height: height,
          width: height,
          assetPath: 'assets/images/forge_logo.jpg',
          semanticLabel: 'FORGE logo',
        ),
        const SizedBox(width: 5),
        _LogoBox(
          height: height,
          width: height * 1.9,
          assetPath: 'assets/images/microcosm_logo.png',
          semanticLabel: 'Microcosm logo',
          horizontalPadding: 4,
        ),
      ],
    );
  }
}

class _LogoBox extends StatelessWidget {
  const _LogoBox({
    required this.height,
    required this.width,
    required this.assetPath,
    required this.semanticLabel,
    this.horizontalPadding = 2,
  });

  final double height;
  final double width;
  final String assetPath;
  final String semanticLabel;
  final double horizontalPadding;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: width,
      height: height,
      padding: EdgeInsets.symmetric(
        horizontal: horizontalPadding,
        vertical: 2,
      ),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(7),
        border: Border.all(color: Colors.white.withAlpha(180), width: 1),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(5),
        child: Image.asset(
          assetPath,
          fit: BoxFit.contain,
          semanticLabel: semanticLabel,
        ),
      ),
    );
  }
}
