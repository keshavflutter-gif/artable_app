import 'otp_channel.dart';
import 'register_request.dart';

class ResendOtpRequest {
  const ResendOtpRequest({
    required this.userId,
    this.email = '',
    this.phoneNumber,
    this.channel = 'SMS',
  });

  final String userId;
  final String email;
  final String? phoneNumber;
  final String channel;

  Map<String, dynamic> toJson() {
    final apiChannel = OtpChannel.toApi(channel);
    final normalizedPhone = RegisterRequest.normalizePhoneNumber(phoneNumber);
    final trimmedEmail = email.trim();

    return {
      'userId': userId,
      // Backend: EMAIL needs email; PHONE needs phoneNumber.
      // Empty email breaks PHONE validation ("invalid email format").
      if (trimmedEmail.isNotEmpty) 'email': trimmedEmail,
      if (normalizedPhone != null && normalizedPhone.isNotEmpty)
        'phoneNumber': normalizedPhone,
      'channel': apiChannel,
    };
  }
}
