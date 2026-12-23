import 'dart:io';

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

/// Ensures Camera & Microphone permissions are granted before opening StudioCameraScreen.
class StudioPermissionHelper {
  StudioPermissionHelper._();

  static const _settingsChannel = MethodChannel('com.artable/app_settings');

  static const _deniedCodes = <String>{
    'CameraAccessDenied',
    'CameraAccessDeniedWithoutPrompt',
    'CameraAccessRestricted',
    'AudioAccessDenied',
    'AudioAccessDeniedWithoutPrompt',
    'AudioAccessRestricted',
  };

  static Future<void> _openAppSettings() async {
    try {
      if (Platform.isAndroid) {
        await _settingsChannel.invokeMethod('openAppSettings');
      } else if (Platform.isIOS) {
        final uri = Uri.parse('app-settings:');
        if (await canLaunchUrl(uri)) {
          await launchUrl(uri);
        }
      }
    } catch (_) {}
  }

  static Future<bool> ensureCameraAndMicPermission(BuildContext context) async {
    CameraController? probe;
    final sw = Stopwatch()..start();

    try {
      final cameras = await availableCameras().timeout(
        const Duration(seconds: 5),
      );
      if (cameras.isEmpty) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('No camera found on this device.')),
          );
        }
        return false;
      }

      probe = CameraController(
        cameras.first,
        ResolutionPreset.low,
        enableAudio: true,
      );
      await probe.initialize().timeout(const Duration(seconds: 6));
      return true;
    } on CameraException catch (e) {
      if (!context.mounted) return false;

      final isDenied = _deniedCodes.contains(e.code) ||
          (e.description ?? '').toLowerCase().contains('permission');

      if (!isDenied) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(e.description ?? 'Camera is not available.'),
            backgroundColor: Colors.redAccent,
          ),
        );
        return false;
      }

      final isPermanentlyDenied = e.code.contains('WithoutPrompt') ||
          e.code.contains('Restricted') ||
          sw.elapsedMilliseconds < 350;

      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(
              isPermanentlyDenied
                  ? 'Camera & Microphone permission is blocked. Please allow it in Settings.'
                  : 'Please allow Camera and Microphone permission to record video.',
            ),
            backgroundColor: Colors.redAccent,
            action: isPermanentlyDenied
                ? SnackBarAction(
                    label: 'Settings',
                    textColor: Colors.white,
                    onPressed: _openAppSettings,
                  )
                : null,
          ),
        );
      return false;
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            const SnackBar(
              content: Text(
                'Please allow Camera and Microphone permission to record video.',
              ),
              backgroundColor: Colors.redAccent,
            ),
          );
      }
      return false;
    } finally {
      try {
        await probe?.dispose();
      } catch (_) {}
    }
  }
}
