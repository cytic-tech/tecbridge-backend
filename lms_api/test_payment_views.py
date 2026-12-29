import json
from types import SimpleNamespace
from unittest.mock import MagicMock, patch
from uuid import uuid4

import httpx
from django.test import RequestFactory, TestCase

from .payment_views import (
    MakyPayError,
    _makypay_request,
    _split_rule_for_order,
    _uganda_phone,
    makypay_payment,
)
from .views import ApiProblem


class PaymentViewTests(TestCase):
    @patch.dict('os.environ', {
        'MAKYPAY_API_KEY': 'test-api-key',
        'MAKYPAY_API_SECRET': 'test-api-secret',
    })
    @patch('lms_api.payment_views.httpx.request')
    def test_makypay_transport_failure_is_converted_to_payment_error(self, request):
        request.side_effect = httpx.ConnectError('unreachable')

        with self.assertRaises(MakyPayError) as error:
            _makypay_request('POST', '/collections/collect-money')

        self.assertFalse(error.exception.confirmed_failure)

    @patch.dict('os.environ', {
        'MAKYPAY_API_KEY': 'test-api-key',
        'MAKYPAY_API_SECRET': 'test-api-secret',
        'MAKYPAY_WEBHOOK_URL': 'https://payments.example.com/makypay-webhook',
        'MAKYPAY_SERVER_CALLBACK_SECRET': 'x' * 32,
        'MAKYPAY_MERCHANT_ACCOUNT_NO': '100123456789',
    })
    @patch('lms_api.payment_views._makypay_request')
    @patch('lms_api.payment_views._split_rule_for_order')
    @patch('lms_api.payment_views._payment_order')
    @patch('lms_api.payment_views._authenticated_user')
    def test_checkout_sends_the_configured_callback_url(
        self,
        authenticated_user,
        payment_order,
        split_rule,
        makypay_request,
    ):
        client = MagicMock()
        client.rpc.return_value.execute.return_value = SimpleNamespace(data={
            'commission_percent': 20,
            'destination_type': 'merchant',
            'destination_id': '100987654321',
        })
        authenticated_user.return_value = (
            client,
            {'id': str(uuid4()), 'role': 'student'},
        )
        payment_order.return_value = {
            'reference': str(uuid4()),
            'amount': 10000,
            'commission_percent': 20,
        }
        split_rule.return_value = 'makypay-rule-id'
        makypay_request.return_value = {
            'status': 'success',
            'data': {'transaction': {'status': 'processing'}},
        }

        course_id = str(uuid4())
        request = RequestFactory().post(
            '/api/payments/makypay/',
            data=json.dumps({
                'course_id': course_id,
                'purpose': 'certificate',
                'method': 'mobile_money',
                'phone_number': '0772123456',
            }),
            content_type='application/json',
        )

        response = makypay_payment(request)

        self.assertEqual(response.status_code, 201)
        self.assertEqual(
            makypay_request.call_args.kwargs['form_data']['callback_url'],
            'https://payments.example.com/makypay-webhook',
        )
        payment_order.assert_called_once_with(
            client,
            course_id,
            'mobile_money',
            'certificate',
        )

    def test_uganda_phone_accepts_documented_formats(self):
        for value in ('0772123456', '772123456', '256772123456', '+256772123456'):
            with self.subTest(value=value):
                self.assertEqual(_uganda_phone(value), '+256772123456')

    def test_uganda_phone_rejects_non_uganda_and_malformed_numbers(self):
        for value in ('+44772123456', '123', '+256772123456789', ''):
            with self.subTest(value=value):
                with self.assertRaises(ApiProblem) as error:
                    _uganda_phone(value)
                self.assertEqual(error.exception.status, 400)

    @patch.dict('os.environ', {'MAKYPAY_MERCHANT_ACCOUNT_NO': '100123456789'})
    @patch('lms_api.payment_views._makypay_request')
    def test_split_rule_uses_configured_platform_and_tutor_percentages(
        self,
        makypay_request,
    ):
        makypay_request.return_value = {
            'status': 'success',
            'data': {'uuid': 'makypay-rule-id'},
        }
        order = {'commission_percent': 20, 'reference': str(uuid4())}
        config = {
            'destination_type': 'merchant',
            'destination_id': '100987654321',
        }

        rule_id = _split_rule_for_order(order, config)

        self.assertEqual(rule_id, 'makypay-rule-id')
        rule = makypay_request.call_args.kwargs['json_body']
        self.assertEqual(
            rule['splits'],
            [
                {
                    'merchant_account_no': '100123456789',
                    'type': 'percentage',
                    'value': 20,
                },
                {
                    'merchant_account_no': '100987654321',
                    'type': 'percentage',
                    'value': 80,
                },
            ],
        )

    @patch('lms_api.views._authenticated_user')
    def test_paid_course_cannot_be_enrolled_directly(self, authenticated_user):
        client = MagicMock()
        client.table.return_value.select.return_value.eq.return_value.maybe_single.return_value.execute.return_value = (
            SimpleNamespace(data={'price': 10000})
        )
        authenticated_user.return_value = (
            client,
            {'id': str(uuid4()), 'role': 'Admin'},
        )

        response = self.client.post(
            '/api/enrollments/',
            data=json.dumps({'course_id': str(uuid4())}),
            content_type='application/json',
        )

        self.assertEqual(response.status_code, 402)
        client.rpc.assert_not_called()
