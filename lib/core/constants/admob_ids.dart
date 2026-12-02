import 'dart:io';

import 'package:flutter/foundation.dart';

/// AdMob App IDs + ad unit IDs (Android / iOS).
///
/// App IDs go in native config (`AndroidManifest` / `Info.plist`).
/// Unit IDs are selected at runtime via [forPlatform].
class AdMobIds {
  AdMobIds._();

  // --- App IDs (tilde ~) ---
  static const String androidAppId = 'ca-app-pub-8377462640468284~3296460099';
  static const String iosAppId = 'ca-app-pub-8377462640468284~1764915213';

  // --- Android units ---
  static const String androidHomeBanner = 'ca-app-pub-8377462640468284/1511148864';
  static const String androidHomeNative = 'ca-app-pub-8377462640468284/6757458882';
  static const String androidFeedBanner = 'ca-app-pub-8377462640468284/7637802428';
  static const String androidFeedNative = 'ca-app-pub-8377462640468284/6757458882';
  static const String androidInterstitial = 'ca-app-pub-8377462640468284/2385475747';
  static const String androidRewarded = 'ca-app-pub-8377462640468284/9824982069';
  static const String androidAppOpen = 'ca-app-pub-8377462640468284/8655582654';

  // --- iOS units ---
  static const String iosHomeBanner = 'ca-app-pub-8377462640468284/8180160654';
  static const String iosHomeNative = 'ca-app-pub-8377462640468284/7410004460';
  static const String iosFeedBanner = 'ca-app-pub-8377462640468284/6442526821';
  /// Same Native unit as Home (matches Android reuse of one native unit).
  static const String iosFeedNative = iosHomeNative;
  static const String iosInterstitial = 'ca-app-pub-8377462640468284/3624791797';
  static const String iosRewarded = 'ca-app-pub-8377462640468284/3481321565';
  static const String iosAppOpen = 'ca-app-pub-8377462640468284/2744448256';

  // --- Google test units ---
  static const String testBanner = 'ca-app-pub-3940256099942544/6300978111';
  static const String testNative = 'ca-app-pub-3940256099942544/2247696110';
  static const String testNativeIos = 'ca-app-pub-3940256099942544/3986624511';

  static bool get _isIos => !kIsWeb && Platform.isIOS;

  static String get homeBanner => _isIos ? iosHomeBanner : androidHomeBanner;
  static String get homeNative => _isIos ? iosHomeNative : androidHomeNative;
  static String get feedBanner => _isIos ? iosFeedBanner : androidFeedBanner;
  static String get feedNative => _isIos ? iosFeedNative : androidFeedNative;
  static String get interstitial =>
      _isIos ? iosInterstitial : androidInterstitial;
  static String get rewarded => _isIos ? iosRewarded : androidRewarded;
  static String get appOpen => _isIos ? iosAppOpen : androidAppOpen;

  static String get nativeTest => _isIos ? testNativeIos : testNative;
  static String get bannerTest => testBanner;
}
