import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:artable_app/core/constants/api_constants.dart';
import 'package:artable_app/core/network/api_client.dart';
import 'package:artable_app/core/network/api_config.dart';
import 'package:artable_app/features/membership/data/repositories/membership_repository.dart';
import 'package:artable_app/features/payment/data/models/payment_options_model.dart';

void main() {
  test('POST /app/membership/subscribe sends planId and reads order data', () async {
    final mockClient = MockClient((request) async {
      expect(request.url.toString(),
          '${ApiConfig.baseUrl}${ApiConstants.membershipSubscribe}');
      expect(request.method, 'POST');
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      expect(body, {'planId': 'prime_plan_id'});

      return http.Response(
        jsonEncode({
          'success': true,
          'data': {
            'orderId': 'order_ABC123',
            'razorpayOrderId': 'order_ABC123',
            'amount': 249.5,
            'amountInPaise': 24950,
            'currency': 'INR',
            'keyId': 'rzp_test_example',
            'razorpayKeyId': 'rzp_test_example',
            'planId': 'prime_plan_id',
          },
        }),
        200,
        headers: {'content-type': 'application/json'},
      );
    });

    final repo = MembershipRepository(apiClient: ApiClient(client: mockClient));
    final response = await repo.subscribe(planId: 'prime_plan_id');
    final data = response['data'] as Map<String, dynamic>;

    expect(response['success'], true);
    expect(data['razorpayOrderId'], 'order_ABC123');
    expect(data['amountInPaise'], 24950);
    expect(data['keyId'], 'rzp_test_example');
  });

  test('POST /app/membership/verify-payment uses Razorpay snake_case fields',
      () async {
    final mockClient = MockClient((request) async {
      expect(request.url.toString(),
          '${ApiConfig.baseUrl}${ApiConstants.membershipVerifyPayment}');
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      expect(body, {
        'planId': 'prime_plan_id',
        'razorpay_order_id': 'order_ABC123',
        'razorpay_payment_id': 'pay_XYZ456',
        'razorpay_signature': 'a' * 64,
      });

      return http.Response(
        jsonEncode({
          'success': true,
          'data': {
            'plan': 'PRIME',
            'planId': 'prime_plan_id',
            'active': true,
            'isPrime': true,
            'adFree': true,
            'diamondBadge': true,
            'expiresAt': '2027-01-01T10:00:00.000Z',
          },
        }),
        200,
        headers: {'content-type': 'application/json'},
      );
    });

    final repo = MembershipRepository(apiClient: ApiClient(client: mockClient));
    final response = await repo.verifyPayment(
      planId: 'prime_plan_id',
      razorpayOrderId: 'order_ABC123',
      razorpayPaymentId: 'pay_XYZ456',
      razorpaySignature: 'a' * 64,
    );
    final data = response['data'] as Map<String, dynamic>;

    expect(response['success'], true);
    expect(data['plan'], 'PRIME');
    expect(data['isPrime'], true);
    expect(data['expiresAt'], '2027-01-01T10:00:00.000Z');
  });

  test('checkout uses server paise so the Razorpay order amount matches', () {
    final options = PaymentOptionsModel(
      amount: 249.5,
      amountInPaise: 24950,
      orderId: 'order_ABC123',
      keyId: 'rzp_test_example',
      currency: 'INR',
      description: 'Artable Prime Membership',
    );

    final map = options.toMap();
    expect(map['amount'], 24950);
    expect(map['order_id'], 'order_ABC123');
    expect(map['key'], 'rzp_test_example');
    expect(map['currency'], 'INR');
  });
}
