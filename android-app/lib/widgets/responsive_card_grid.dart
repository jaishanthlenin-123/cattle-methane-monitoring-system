import 'package:material_ui/material_ui.dart';

/// Responsive 2-column (mobile) or 4-column (tablet/wide) card grid whose row
/// height adapts cleanly to each device's screen width and system text scale,
/// preventing bottom-overflow errors on narrower phones or larger font sizes.
class ResponsiveCardGrid extends StatelessWidget {
  const ResponsiveCardGrid({
    super.key,
    required this.children,
    this.spacing = 10,
    this.wideBreakpoint = 600,
    this.mobileColumns = 2,
    this.wideColumns = 4,
  });

  final List<Widget> children;
  final double spacing;
  final double wideBreakpoint;
  final int mobileColumns;
  final int wideColumns;

  @override
  Widget build(BuildContext context) {
    if (children.isEmpty) {
      return const SizedBox.shrink();
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final cols =
            constraints.maxWidth >= wideBreakpoint ? wideColumns : mobileColumns;
        final rows = <Widget>[];

        for (var start = 0; start < children.length; start += cols) {
          if (rows.isNotEmpty) {
            rows.add(SizedBox(height: spacing));
          }
          rows.add(
            IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var col = 0; col < cols; col++) ...[
                    if (col > 0) SizedBox(width: spacing),
                    Expanded(
                      child: (start + col < children.length)
                          ? children[start + col]
                          : const SizedBox.shrink(),
                    ),
                  ],
                ],
              ),
            ),
          );
        }

        return Column(
          mainAxisSize: MainAxisSize.min,
          children: rows,
        );
      },
    );
  }
}
