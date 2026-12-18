import 'package:flutter/material.dart';

import 'package:artable_app/app/theme/app_colors.dart';

/// Scaffold matching .app-screen + .screen-scroll from style.css
class AppScreen extends StatelessWidget {
  const AppScreen({
    super.key,
    required this.child,
    this.centerContent = false,
    this.scrollable = true,
    this.padding = const EdgeInsets.fromLTRB(26, 28, 26, 28),
    this.bottomOverlay,
    this.bgAsset = 'assets/bg-frame-1.png',
  });

  final Widget child;
  final bool centerContent;
  final bool scrollable;
  final EdgeInsets padding;
  final Widget? bottomOverlay;
  final String bgAsset;

  @override
  Widget build(BuildContext context) {
    final screenSize = MediaQuery.sizeOf(context);
    final keyboardInset = MediaQuery.viewInsetsOf(context).bottom;
    final scrollPadding = padding.copyWith(
      bottom: padding.bottom + keyboardInset,
    );

    Widget content;
    if (centerContent) {
      content = Padding(
        padding: scrollPadding,
        child: Center(child: child),
      );
    } else if (scrollable) {
      content = SingleChildScrollView(
        padding: scrollPadding,
        child: child,
      );
    } else {
      content = Padding(padding: scrollPadding, child: child);
    }

    return Scaffold(
      backgroundColor: AppColors.bg,
      // Keep watercolor background fixed when the keyboard opens.
      resizeToAvoidBottomInset: false,
      body: Stack(
        fit: StackFit.expand,
        children: [
          Positioned(
            top: 0,
            left: 0,
            width: screenSize.width,
            height: screenSize.height,
            child: Image.asset(
              bgAsset,
              fit: BoxFit.cover,
              alignment: Alignment.topCenter,
            ),
          ),
          SafeArea(child: content),
          if (bottomOverlay != null) bottomOverlay!,
        ],
      ),
    );
  }
}
