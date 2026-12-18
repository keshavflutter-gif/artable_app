import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';

import 'package:artable_app/core/constants/admob_ids.dart';

/// Home bottom video-style slot — AdMob **Native Advanced**.
///
/// Uses the medium native template so fills can show image/video media + CTA,
/// similar to the previous custom DOWNLOAD & WIN card.
class HomeNativeAd extends StatefulWidget {
  const HomeNativeAd({super.key, this.fallback});

  /// Shown while loading / when AdMob returns no fill.
  final Widget? fallback;

  static String get adUnitId => AdMobIds.homeNative;

  @override
  State<HomeNativeAd> createState() => _HomeNativeAdState();
}

class _HomeNativeAdState extends State<HomeNativeAd> {
  NativeAd? _ad;
  bool _loaded = false;
  bool _requested = false;

  /// Dark card styling aligned with the previous Home promo / WhatsApp sample.
  NativeTemplateStyle get _template => NativeTemplateStyle(
        templateType: TemplateType.medium,
        mainBackgroundColor: const Color(0xFF1A0F3A),
        cornerRadius: 16,
        callToActionTextStyle: NativeTemplateTextStyle(
          size: 13,
          style: NativeTemplateFontStyle.bold,
          textColor: Colors.white,
          backgroundColor: const Color(0xFFFF3D77),
        ),
        primaryTextStyle: NativeTemplateTextStyle(
          size: 15,
          style: NativeTemplateFontStyle.bold,
          textColor: Colors.white,
        ),
        secondaryTextStyle: NativeTemplateTextStyle(
          size: 12,
          textColor: const Color(0xFFD4CDE3),
        ),
        tertiaryTextStyle: NativeTemplateTextStyle(
          size: 11,
          textColor: const Color(0xFFA99FBA),
        ),
      );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    unawaited(_load());
  }

  Future<void> _load() async {
    if (kIsWeb || _requested) return;
    _requested = true;

    try {
      await MobileAds.instance.initialize();
      if (!mounted) return;

      final loaded = await _request(HomeNativeAd.adUnitId);
      if (loaded || !mounted) return;

      debugPrint('HomeNativeAd: production no-fill');
      if (kDebugMode) {
        await _request(AdMobIds.nativeTest);
      }
    } catch (e) {
      debugPrint('HomeNativeAd load error: $e');
    }
  }

  Future<bool> _request(String adUnitId) async {
    final done = Completer<bool>();
    final ad = NativeAd(
      adUnitId: adUnitId,
      request: const AdRequest(),
      // Prefer landscape media so video creatives have room to render.
      nativeAdOptions: NativeAdOptions(
        mediaAspectRatio: MediaAspectRatio.landscape,
        videoOptions: VideoOptions(
          startMuted: true,
          customControlsRequested: true,
          clickToExpandRequested: true,
        ),
      ),
      nativeTemplateStyle: _template,
      listener: NativeAdListener(
        onAdLoaded: (ad) {
          debugPrint('HomeNativeAd loaded ($adUnitId)');
          if (!mounted) {
            ad.dispose();
            if (!done.isCompleted) done.complete(false);
            return;
          }
          setState(() {
            _ad = ad as NativeAd;
            _loaded = true;
          });
          if (!done.isCompleted) done.complete(true);
        },
        onAdFailedToLoad: (ad, error) {
          debugPrint('HomeNativeAd failed ($adUnitId): $error');
          ad.dispose();
          if (!done.isCompleted) done.complete(false);
        },
      ),
    );
    await ad.load();
    return done.future;
  }

  @override
  void dispose() {
    _ad?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ad = _ad;
    if (!_loaded || ad == null) {
      return widget.fallback ?? const SizedBox.shrink();
    }

    return Container(
      margin: const EdgeInsets.fromLTRB(22, 10, 22, 20),
      padding: const EdgeInsets.fromLTRB(10, 10, 10, 10),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xFF150A30), Color(0xFF1F1049)],
        ),
        borderRadius: BorderRadius.circular(24),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Align(
            alignment: Alignment.centerRight,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
              decoration: BoxDecoration(
                color: const Color(0xFFFFC24D),
                borderRadius: BorderRadius.circular(7),
              ),
              child: const Text(
                'Ad',
                style: TextStyle(
                  fontFamily: 'Poppins',
                  fontSize: 9,
                  fontWeight: FontWeight.w800,
                  color: Color(0xFF2A1608),
                ),
              ),
            ),
          ),
          const SizedBox(height: 6),
          // Google recommends ~320+ height for medium native (video MediaView).
          // Smaller sizes often show a still image and never play video.
          ClipRRect(
            borderRadius: BorderRadius.circular(16),
            child: ConstrainedBox(
              constraints: const BoxConstraints(
                minWidth: 320,
                minHeight: 320,
                maxHeight: 355,
              ),
              child: SizedBox(
                height: 320,
                width: double.infinity,
                child: AdWidget(ad: ad),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
