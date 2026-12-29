import logging
import os
import re
from urllib.parse import urlsplit
from uuid import UUID

import httpx
from django.http import HttpRequest, JsonResponse
from postgrest.exceptions import APIError
from supabase_auth.errors import AuthApiError

from .views import (
    ApiProblem,
    _authenticated_user,
    _json_body,
    _require_role,
    _uuid,
    api_errors,
    api_methods,
)

logger = logging.getLogger(__name__)

MAKYPAY_BASE_URL = 'https://wire-api.makylegacy.com/api/v1'
PAYMENT_HISTORY_FIELDS = (
    'reference,status,provider,method,amount,currency,course_title,course_slug,purpose,created_at'
)


class MakyPayError(Exception):
    def __init__(self, message: str, *, confirmed_failure: bool):
        self.message = message
        self.confirmed_failure = confirmed_failure


class MakyPayNotFound(MakyPayError):
    pass


def _makypay_auth() -> tuple[str, str]:
    api_key = os.environ.get('MAKYPAY_API_KEY')
    api_secret = os.environ.get('MAKYPAY_API_SECRET')
    if not api_key or not api_secret:
        raise ApiProblem(503, 'MakyPay API credentials are not configured.')
    return api_key, api_secret


def _makypay_url(path: str) -> str:
    configured_base = os.environ.get('MAKYPAY_API_BASE_URL', MAKYPAY_BASE_URL).rstrip('/')
    parsed = urlsplit(configured_base)
    if parsed.scheme != 'https' or parsed.hostname != 'wire-api.makylegacy.com':
        raise ApiProblem(503, 'The configured MakyPay API URL is not supported.')
    return f'{configured_base}/{path.lstrip("/")}'


def _makypay_request(
    method: str,
    path: str,
    *,
    json_body: dict | None = None,
    form_data: dict | None = None,
    allow_not_found: bool = False,
) -> dict:
    try:
        response = httpx.request(
            method,
            _makypay_url(path),
            auth=_makypay_auth(),
            json=json_body,
            data=form_data,
            timeout=20,
        )
    except httpx.TransportError as error:
        logger.exception('MakyPay transport request failed for %s.', path)
        raise MakyPayError(
            'MakyPay could not be reached.',
            confirmed_failure=False,
        ) from error
    if response.status_code == 404 and allow_not_found:
        raise MakyPayNotFound(
            'MakyPay transaction was not found.',
            confirmed_failure=True,
        )
    try:
        payload = response.json()
    except ValueError:
        payload = None

    if response.status_code < 200 or response.status_code >= 300:
        logger.error('MakyPay returned HTTP %s for %s.', response.status_code, path)
        raise MakyPayError(
            'MakyPay could not complete the request.',
            confirmed_failure=response.status_code < 500,
        )
    if not isinstance(payload, dict) or payload.get('status') != 'success':
        logger.error('MakyPay returned an invalid success response for %s.', path)
        raise MakyPayError(
            'MakyPay returned an invalid response.',
            confirmed_failure=True,
        )
    return payload


def _makypay_delete(path: str) -> None:
    try:
        response = httpx.request(
            'DELETE',
            _makypay_url(path),
            auth=_makypay_auth(),
            timeout=20,
        )
    except httpx.TransportError as error:
        logger.exception('MakyPay cleanup transport request failed for %s.', path)
        raise MakyPayError(
            'MakyPay could not remove the previous payout destination.',
            confirmed_failure=False,
        ) from error
    if response.status_code < 200 or response.status_code >= 300:
        logger.warning('MakyPay cleanup request failed with HTTP %s.', response.status_code)
        raise MakyPayError(
            'MakyPay could not remove the previous payout destination.',
            confirmed_failure=response.status_code < 500,
        )


def _rpc_object(response_data, error_message: str) -> dict:
    if isinstance(response_data, list):
        response_data = response_data[0] if response_data else None
    if not isinstance(response_data, dict):
        raise ApiProblem(502, error_message)
    return response_data


def _makypay_data(payload: dict) -> dict:
    data = payload.get('data')
    return data if isinstance(data, dict) else {}


def _payment_order(client, course_id: str, method: str, purpose: str) -> dict:
    response = client.rpc(
        'create_lms_payment_order',
        {'p_course_id': course_id, 'p_method': method, 'p_purpose': purpose},
    ).execute()
    return _rpc_object(response.data, 'The payment order could not be created.')


def _split_rule_for_order(order: dict, checkout_config: dict) -> str:
    commission = order['commission_percent']
    if commission and not os.environ.get('MAKYPAY_MERCHANT_ACCOUNT_NO'):
        raise ApiProblem(503, 'The TechBridge MakyPay merchant account is not configured.')

    splits = []
    if commission:
        splits.append({
            'merchant_account_no': os.environ['MAKYPAY_MERCHANT_ACCOUNT_NO'],
            'type': 'percentage',
            'value': commission,
        })
    if commission < 100:
        destination_type = checkout_config.get('destination_type')
        destination_id = checkout_config.get('destination_id')
        if not destination_type or not destination_id:
            raise ApiProblem(409, 'The course tutor has not configured a MakyPay payout destination.')
        if destination_type == 'merchant':
            splits.append({
                'merchant_account_no': destination_id,
                'type': 'percentage',
                'value': 100 - commission,
            })
        elif destination_type == 'subaccount':
            splits.append({
                'sub_account_id': destination_id,
                'type': 'percentage',
                'value': 100 - commission,
            })
        else:
            raise ApiProblem(502, 'The course tutor payout destination is invalid.')

    split_rule = {
        'name': f"TechBridge course {str(order['reference'])[:8]}",
        'description': 'Course sale commission and tutor share',
        'splits': splits,
    }
    business_id = os.environ.get('MAKYPAY_BUSINESS_ID')
    if business_id:
        split_rule['business_id'] = business_id
    payload = _makypay_request('POST', '/split-rules', json_body=split_rule)
    data = _makypay_data(payload)
    rule = data.get('split_rule') or data.get('rule') or data
    rule_id = rule.get('uuid') or rule.get('id') if isinstance(rule, dict) else None
    if not isinstance(rule_id, str) or not rule_id.strip():
        raise MakyPayError(
            'MakyPay did not return the payment split rule.',
            confirmed_failure=True,
        )
    return rule_id


def _extract_transaction(payload: dict) -> dict:
    data = _makypay_data(payload)
    transaction = data.get('transaction')
    return transaction if isinstance(transaction, dict) else {}


def _callback_url() -> str:
    value = os.environ.get('MAKYPAY_WEBHOOK_URL', '').strip()
    parsed = urlsplit(value)
    if parsed.scheme != 'https' or not parsed.hostname:
        raise ApiProblem(503, 'The MakyPay webhook URL is not configured as HTTPS.')
    return value


def _callback_secret() -> str:
    value = os.environ.get('MAKYPAY_SERVER_CALLBACK_SECRET', '')
    if len(value) < 32:
        raise ApiProblem(503, 'The MakyPay server callback secret is not configured.')
    return value


def _cancel_unstarted_payment(reference: str) -> None:
    try:
        response = httpx.post(
            _callback_url(),
            json={'action': 'cancel_order', 'reference': reference},
            headers={'X-TechBridge-Internal-Key': _callback_secret()},
            timeout=10,
        )
    except httpx.TransportError:
        logger.exception('Could not cancel an unstarted payment order %s.', reference)
        return
    if response.status_code < 200 or response.status_code >= 300:
        logger.error(
            'Payment verifier refused cancellation for unstarted order %s (HTTP %s).',
            reference,
            response.status_code,
        )


def _notify_payment_verifier(reference: str, transaction_id: str, status: str) -> None:
    response = httpx.post(
        _callback_url(),
        json={
            'event_type': f'collection.{status}',
            'transaction': {
                'uuid': transaction_id,
                'reference': reference,
            },
        },
        timeout=25,
    )
    if response.status_code < 200 or response.status_code >= 300:
        logger.error(
            'MakyPay verification function returned HTTP %s for payment %s.',
            response.status_code,
            reference,
        )
        raise ApiProblem(502, 'Payment verification is temporarily unavailable.')


@api_errors
@api_methods('POST')
def makypay_payment(request: HttpRequest):
    client, profile = _authenticated_user(request)
    _require_role(profile, 'student', 'tutor', 'admin')
    payload = _json_body(request)
    if set(payload) - {'course_id', 'method', 'phone_number', 'email', 'purpose'}:
        raise ApiProblem(
            400,
            'Only course_id, method, phone_number, email, and purpose are accepted.',
        )

    course_id = _uuid(payload.get('course_id'), 'course_id')
    purpose = payload.get('purpose', 'course')
    if purpose not in {'course', 'certificate'}:
        raise ApiProblem(400, 'purpose must be course or certificate.')
    method = payload.get('method')
    if method not in {'mobile_money', 'card'}:
        raise ApiProblem(400, 'method must be mobile_money or card.')
    expected_fields = (
        {'course_id', 'method', 'phone_number'}
        if method == 'mobile_money'
        else {'course_id', 'method', 'email'}
    )
    if 'purpose' in payload:
        expected_fields.add('purpose')
    if set(payload) != expected_fields:
        raise ApiProblem(400, 'Provide only the fields required for the selected payment method.')

    _makypay_auth()
    callback_url = _callback_url()
    _callback_secret()
    form_data = {
        'method': method,
        'country': 'UG',
        'description': 'TechBridge course purchase',
        'charge_payer': 'customer',
        'callback_url': callback_url,
    }
    if method == 'mobile_money':
        phone_number = payload.get('phone_number')
        if not isinstance(phone_number, str):
            raise ApiProblem(400, 'phone_number is required for mobile money.')
        normalized_phone = _uganda_phone(phone_number)
        form_data['phone_number'] = normalized_phone
    else:
        email = payload.get('email')
        if not isinstance(email, str) or len(email.strip()) > 254:
            raise ApiProblem(400, 'A valid email is required for card payments.')
        email = email.strip()
        if not re.fullmatch(r'[^@\s]+@[^@\s]+\.[^@\s]+', email):
            raise ApiProblem(400, 'A valid email is required for card payments.')
        form_data['email'] = email

    config_response = client.rpc(
        'get_lms_payment_checkout_config',
        {'p_course_id': course_id},
        get=True,
    ).execute()
    checkout_config = _rpc_object(
        config_response.data,
        'Payment checkout configuration could not be loaded.',
    )

    commission_percent = checkout_config.get('commission_percent')
    if not isinstance(commission_percent, int) or isinstance(commission_percent, bool):
        raise ApiProblem(502, 'The payment commission setting is invalid.')
    if (
        commission_percent
        and not os.environ.get('MAKYPAY_MERCHANT_ACCOUNT_NO')
    ):
        raise ApiProblem(503, 'The TechBridge MakyPay merchant account is not configured.')
    if commission_percent < 100 and not checkout_config.get('destination_id'):
        raise ApiProblem(409, 'The course tutor has not configured a MakyPay payout destination.')
    order = _payment_order(client, course_id, method, purpose)
    reference = str(order['reference'])
    amount = order.get('amount')
    if not isinstance(amount, int) or isinstance(amount, bool):
        raise ApiProblem(502, 'The payment order contains an invalid amount.')
    form_data.update({
        'reference': reference,
        'amount': amount,
    })

    split_rule_id = None
    try:
        split_rule_id = _split_rule_for_order(order, checkout_config)
        form_data['split_rule_id'] = split_rule_id
        payment_response = _makypay_request(
            'POST',
            '/collections/collect-money',
            form_data=form_data,
        )
    except MakyPayError as error:
        if error.confirmed_failure:
            try:
                _cancel_unstarted_payment(reference)
            except ApiProblem:
                logger.exception('Could not cancel unstarted MakyPay payment %s.', reference)
        raise ApiProblem(502, error.message) from None

    transaction = _extract_transaction(payment_response)
    status = str(transaction.get('status', 'processing')).lower()
    transaction_id = transaction.get('uuid')
    if status in {'completed', 'failed', 'cancelled', 'sandbox'} and isinstance(transaction_id, str):
        try:
            _notify_payment_verifier(
                reference,
                transaction_id,
                'completed' if status == 'sandbox' else status,
            )
        except ApiProblem:
            logger.exception('Could not dispatch the initial MakyPay transaction status.')

    data = _makypay_data(payment_response)
    redirect_url = data.get('redirect_url')
    if not redirect_url and isinstance(data.get('collection'), dict):
        redirect_url = data['collection'].get('redirect_url')
    if redirect_url is not None:
        parsed_redirect = urlsplit(redirect_url) if isinstance(redirect_url, str) else None
        if (
            parsed_redirect is None
            or parsed_redirect.scheme != 'https'
            or parsed_redirect.hostname is None
            or not parsed_redirect.hostname.endswith('.makylegacy.com')
        ):
            raise ApiProblem(502, 'MakyPay returned an invalid card checkout URL.')
    if method == 'card' and not redirect_url:
        raise ApiProblem(502, 'MakyPay did not return the secure card checkout URL.')

    return JsonResponse({
        'payment': {
            'reference': reference,
            'status': status,
            'amount': amount,
            'currency': 'UGX',
            'method': method,
        },
        'redirect_url': redirect_url,
    }, status=201)


def _uganda_phone(value: str) -> str:
    phone = value.strip().replace(' ', '').replace('-', '')
    if phone.startswith('+'):
        digits = phone[1:]
    else:
        digits = phone
    if digits.startswith('0') and len(digits) == 10:
        digits = f'256{digits[1:]}'
    elif len(digits) == 9:
        digits = f'256{digits}'
    if not re.fullmatch(r'256[0-9]{9}', digits):
        raise ApiProblem(400, 'phone_number must be a valid Uganda mobile number.')
    return f'+{digits}'


@api_errors
@api_methods('GET')
def payment_history(request: HttpRequest):
    client, profile = _authenticated_user(request)
    _require_role(profile, 'student', 'tutor', 'admin')
    response = (
        client.table('lms_course_payments')
        .select(PAYMENT_HISTORY_FIELDS)
        .eq('user_id', profile['id'])
        .order('created_at', desc=True)
        .limit(100)
        .execute()
    )
    return JsonResponse({'results': response.data})


@api_errors
@api_methods('GET')
def payment_status(request: HttpRequest, reference: str):
    payment_reference = _uuid(reference, 'reference')
    client, profile = _authenticated_user(request)
    _require_role(profile, 'student', 'tutor', 'admin')
    response = (
        client.table('lms_course_payments')
        .select(
            'reference,status,provider,method,amount,currency,course_title,course_slug,purpose,'
            'created_at,completed_at'
        )
        .eq('reference', payment_reference)
        .eq('user_id', profile['id'])
        .maybe_single()
        .execute()
    )
    if response is None or not response.data:
        raise ApiProblem(404, 'Payment not found.')
    payment = response.data

    if payment['status'] in {'pending', 'processing'}:
        try:
            provider_payload = _makypay_request(
                'GET',
                f"/transactions/{payment_reference}",
                allow_not_found=True,
            )
        except MakyPayNotFound:
            provider_payload = None
        except MakyPayError as error:
            raise ApiProblem(502, error.message) from None
        if provider_payload:
            transaction = _extract_transaction(provider_payload)
            transaction_id = transaction.get('uuid')
            provider_status = str(transaction.get('status', '')).lower()
            if (
                isinstance(transaction_id, str)
                and provider_status in {'completed', 'failed', 'cancelled', 'sandbox'}
            ):
                try:
                    UUID(transaction_id)
                except ValueError:
                    raise ApiProblem(502, 'MakyPay returned an invalid transaction ID.') from None
                _notify_payment_verifier(
                    payment_reference,
                    transaction_id,
                    'completed' if provider_status == 'sandbox' else provider_status,
                )
                refreshed = (
                    client.table('lms_course_payments')
                    .select(
                        'reference,status,provider,method,amount,currency,course_title,'
                        'course_slug,purpose,created_at,completed_at'
                    )
                    .eq('reference', payment_reference)
                    .eq('user_id', profile['id'])
                    .maybe_single()
                    .execute()
                )
                if refreshed and refreshed.data:
                    payment = refreshed.data

    return JsonResponse({'payment': payment})


@api_errors
@api_methods('GET', 'PUT')
def tutor_payment_destination(request: HttpRequest):
    client, profile = _authenticated_user(request)
    _require_role(profile, 'tutor')

    current_response = (
        client.table('lms_tutor_payment_destinations')
        .select('destination_type,settlement_method,destination_id,masked_last_four')
        .eq('user_id', profile['id'])
        .maybe_single()
        .execute()
    )
    current = current_response.data if current_response and current_response.data else None
    if request.method == 'GET':
        return JsonResponse({
            'destination': {
                'configured': current is not None,
                'settlement_method': current.get('settlement_method') if current else None,
                'masked_last_four': current.get('masked_last_four') if current else None,
            }
        })

    payload = _json_body(request)
    settlement_method = payload.get('settlement_method')
    provider_fields: dict
    masked_last_four = None
    if settlement_method == 'merchant':
        if set(payload) != {'settlement_method', 'merchant_account_no'}:
            raise ApiProblem(400, 'Provide settlement_method and merchant_account_no.')
        merchant_account_no = payload.get('merchant_account_no')
        if (
            not isinstance(merchant_account_no, str)
            or not re.fullmatch(r'[0-9]{6,32}', merchant_account_no.strip())
        ):
            raise ApiProblem(400, 'merchant_account_no must contain 6 to 32 digits.')
        destination_type = 'merchant'
        destination_id = merchant_account_no.strip()
        masked_last_four = destination_id[-4:]
    elif settlement_method == 'mobile_money':
        if set(payload) != {'settlement_method', 'phone_number'}:
            raise ApiProblem(400, 'Provide settlement_method and phone_number.')
        phone_number = payload.get('phone_number')
        if not isinstance(phone_number, str):
            raise ApiProblem(400, 'phone_number must be a string.')
        normalized_phone = _uganda_phone(phone_number)
        destination_type = 'subaccount'
        masked_last_four = normalized_phone[-4:]
        provider_fields = {
            'business_id': _makypay_business_id(),
            'name': f"TechBridge tutor {str(profile['id'])[:8]}",
            'settlement_type': 'mobile_money',
            'settlement_phone': normalized_phone,
        }
        destination_id = _create_makypay_subaccount(provider_fields)
    elif settlement_method == 'bank':
        if set(payload) != {
            'settlement_method',
            'bank_code',
            'account_number',
            'account_name',
        }:
            raise ApiProblem(
                400,
                'Provide settlement_method, bank_code, account_number, and account_name.',
            )
        bank_code = payload.get('bank_code')
        account_number = payload.get('account_number')
        account_name = payload.get('account_name')
        if not isinstance(bank_code, str) or not re.fullmatch(r'[A-Za-z0-9_-]{1,32}', bank_code):
            raise ApiProblem(400, 'bank_code must be a valid MakyPay bank code.')
        if (
            not isinstance(account_number, str)
            or not re.fullmatch(r'[A-Za-z0-9]{4,34}', account_number.strip())
        ):
            raise ApiProblem(400, 'account_number must contain 4 to 34 letters or digits.')
        if not isinstance(account_name, str) or not account_name.strip() or len(account_name) > 100:
            raise ApiProblem(400, 'account_name must contain 1 to 100 characters.')
        destination_type = 'subaccount'
        masked_last_four = account_number.strip()[-4:]
        provider_fields = {
            'business_id': _makypay_business_id(),
            'name': f"TechBridge tutor {str(profile['id'])[:8]}",
            'settlement_type': 'bank',
            'settlement_bank_code': bank_code,
            'settlement_account_no': account_number.strip(),
            'settlement_account_name': account_name.strip(),
        }
        destination_id = _create_makypay_subaccount(provider_fields)
    else:
        raise ApiProblem(400, 'settlement_method must be merchant, mobile_money, or bank.')

    try:
        saved = client.rpc(
            'set_lms_tutor_payment_destination',
            {
                'p_destination_type': destination_type,
                'p_settlement_method': settlement_method,
                'p_destination_id': destination_id,
                'p_masked_last_four': masked_last_four,
            },
        ).execute()
    except (APIError, httpx.TransportError, AuthApiError):
        if destination_type == 'subaccount':
            _cleanup_makypay_subaccount(destination_id)
        raise

    result = _rpc_object(saved.data, 'The payout destination could not be saved.')
    cleanup_pending = False
    if (
        current
        and current.get('destination_type') == 'subaccount'
        and current.get('destination_id') != destination_id
    ):
        cleanup_pending = not _cleanup_makypay_subaccount(current['destination_id'])
    return JsonResponse({
        'destination': {
            'configured': True,
            **result,
        },
        'cleanup_pending': cleanup_pending,
    })


def _makypay_business_id() -> str:
    business_id = os.environ.get('MAKYPAY_BUSINESS_ID', '').strip()
    if not business_id:
        raise ApiProblem(503, 'MakyPay business ID is not configured for tutor payouts.')
    return business_id


def _create_makypay_subaccount(fields: dict) -> str:
    try:
        payload = _makypay_request('POST', '/subaccounts', json_body=fields)
    except MakyPayError as error:
        raise ApiProblem(502, error.message) from None
    data = _makypay_data(payload)
    subaccount = data.get('subaccount') or data.get('sub_account') or data
    subaccount_id = (
        subaccount.get('uuid') or subaccount.get('id')
        if isinstance(subaccount, dict)
        else None
    )
    if not isinstance(subaccount_id, str):
        raise ApiProblem(502, 'MakyPay did not return a tutor sub-account ID.')
    try:
        return str(UUID(subaccount_id))
    except ValueError:
        raise ApiProblem(502, 'MakyPay returned an invalid tutor sub-account ID.') from None


def _cleanup_makypay_subaccount(subaccount_id: str) -> bool:
    try:
        _makypay_delete(f'/subaccounts/{subaccount_id}')
    except (MakyPayError, httpx.TransportError):
        logger.exception('MakyPay sub-account cleanup failed.')
        return False
    return True


@api_errors
@api_methods('GET', 'PUT')
def admin_payment_settings(request: HttpRequest):
    client, profile = _authenticated_user(request)
    _require_role(profile, 'admin')
    if request.method == 'GET':
        response = client.rpc('get_admin_lms_payment_settings', get=True).execute()
        return JsonResponse({
            'settings': _rpc_object(response.data, 'Payment settings could not be loaded.')
        })

    payload = _json_body(request)
    if set(payload) != {'commission_percent'}:
        raise ApiProblem(400, 'Provide only commission_percent.')
    commission_percent = payload['commission_percent']
    if (
        not isinstance(commission_percent, int)
        or isinstance(commission_percent, bool)
        or not 0 <= commission_percent <= 100
    ):
        raise ApiProblem(400, 'commission_percent must be an integer from 0 to 100.')
    response = client.rpc(
        'update_admin_lms_payment_settings',
        {'p_commission_percent': commission_percent},
    ).execute()
    return JsonResponse({
        'settings': _rpc_object(response.data, 'Payment settings could not be saved.')
    })
