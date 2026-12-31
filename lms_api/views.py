import json
import logging
import re
from urllib.parse import urlsplit
from datetime import datetime, timedelta
from functools import wraps
from json import JSONDecodeError
from uuid import UUID, uuid4

from django.http import HttpRequest, JsonResponse
from django.shortcuts import render
from django.utils import timezone
from django.views.decorators.csrf import csrf_exempt
from httpx import TransportError
from postgrest.exceptions import APIError
from storage3.exceptions import StorageApiError
from supabase_auth.errors import AuthApiError

from .supabase_client import SupabaseConfigurationError, get_supabase_client

logger = logging.getLogger(__name__)

COURSE_FIELDS = (
    'id,title,slug,summary,description,level,instructor_id,status,'
    'category_id,categories(name),price,currency,language,outcomes,requirements,thumbnail_url,certificate,'
    'certificate_template,certificate_price,'
    'timeframe_days,weekly_plan,created_at,updated_at'
)
ADMIN_DIRECTORY_FIELDS = 'id,first_name,second_name,email,role,avatar,bio,created_at'
ADMIN_SIGNUP_REQUEST_FIELDS = 'id,first_name,second_name,email,created_at'
COURSE_STATUSES = {'Draft', 'Pending Approval', 'Published', 'Cancelled'}
COURSE_REVIEW_RUBRIC = {
    'learning_outcomes',
    'curriculum_quality',
    'assessment_alignment',
    'accessibility',
    'pricing_and_metadata',
}
COURSE_LEVELS = {'General', 'Fundamental', 'Intermediate', 'Advanced'}
COURSE_LANGUAGES = (
    'English',
    'French',
    'Kiswahili',
    'Luganda',
    'Arabic',
    'Spanish',
    'Portuguese',
)
TUTOR_COURSE_FIELDS = {
    'title', 'slug', 'summary', 'description', 'level', 'category_id',
    'price', 'currency', 'language', 'status', 'outcomes', 'requirements', 'thumbnail_url', 'certificate',
    'certificate_template', 'certificate_price', 'timeframe_days', 'weekly_plan',
}
ADMIN_COURSE_FIELDS = TUTOR_COURSE_FIELDS | {'instructor_id'}
COURSE_CERTIFICATE_TEMPLATES = {
    'techbridge-achievement',
}


class ApiProblem(Exception):
    def __init__(self, status: int, message: str):
        self.status = status
        self.message = message


def api_errors(view):
    @wraps(view)
    def wrapped(request, *args, **kwargs):
        try:
            return view(request, *args, **kwargs)
        except ApiProblem as error:
            return JsonResponse({'error': error.message}, status=error.status)
        except AuthApiError:
            return JsonResponse({'error': 'Invalid or expired access token.'}, status=401)
        except TransportError:
            logger.exception('Supabase transport request failed.')
            return JsonResponse(
                {'error': 'The database connection could not be completed.'},
                status=502,
            )
        except APIError as error:
            logger.exception('Supabase request failed.')
            if error.code == 'PGRST204' and 'comments_enabled' in error.message:
                return JsonResponse(
                    {
                        'error': (
                            'Lesson comments are not enabled in the database. Apply '
                            '20261230150000_lesson_comments_enabled.sql and reload the '
                            'Supabase schema cache.'
                        )
                    },
                    status=503,
                )
            if error.code in {'401', 'PGRST301'}:
                return JsonResponse({'error': 'Invalid or expired access token.'}, status=401)
            if error.code == '23505':
                return JsonResponse({'error': 'A record with the same unique value already exists.'}, status=409)
            if error.code == 'P0001':
                return JsonResponse({'error': error.message}, status=409)
            if error.code == '42501':
                return JsonResponse({'error': 'You do not have permission to perform this action.'}, status=403)
            if error.code == 'P0002':
                return JsonResponse({'error': 'The requested record was not found.'}, status=404)
            if error.code == '22023':
                return JsonResponse({'error': 'The database rejected the supplied values.'}, status=400)
            return JsonResponse({'error': 'The database request could not be completed.'}, status=502)
        except StorageApiError as error:
            logger.exception('Supabase Storage request failed.')
            if str(error.status) == '401':
                return JsonResponse({'error': 'Supabase Storage rejected the access token.'}, status=401)
            if str(error.status) == '403':
                return JsonResponse({'error': 'You do not have permission to access this file.'}, status=403)
            if str(error.status) == '413':
                return JsonResponse({'error': 'The file exceeds the Supabase Storage size limit.'}, status=413)
            if str(error.status) == '415':
                return JsonResponse({'error': 'Supabase Storage does not allow this file type.'}, status=415)
            return JsonResponse({'error': 'The Supabase Storage request could not be completed.'}, status=502)
        except SupabaseConfigurationError as error:
            logger.error('Supabase is not configured: %s', error)
            return JsonResponse({'error': 'The API database is not configured.'}, status=503)

    return csrf_exempt(wrapped)


def api_methods(*methods: str):
    allowed_methods = ', '.join(methods)

    def decorate(view):
        @wraps(view)
        def wrapped(request, *args, **kwargs):
            if request.method not in methods:
                return JsonResponse(
                    {'error': 'Method not allowed.'},
                    status=405,
                    headers={'Allow': allowed_methods},
                )
            return view(request, *args, **kwargs)

        return wrapped

    return decorate


@api_errors
def api_root(request):
    if request.method != 'GET':
        return JsonResponse(
            {'error': 'Method not allowed.'},
            status=405,
            headers={'Allow': 'GET'},
        )
    return JsonResponse({
        'service': 'Techbridge LMS API',
        'status': 'ok',
        'documentation': request.build_absolute_uri('/api/docs/'),
        'course_languages': list(COURSE_LANGUAGES),
        'endpoints': [
            {'method': 'GET', 'path': '/api/docs/'},
            {'method': 'GET', 'path': '/api/health/'},
            {'method': 'GET', 'path': '/api/admin/users/'},
            {'method': 'POST', 'path': '/api/errors/'},
            {'method': 'GET', 'path': '/api/admin/error-reports/'},
            {'method': 'PATCH', 'path': '/api/admin/error-reports/{report_id}/'},
            {'method': 'PATCH', 'path': '/api/admin/users/{user_id}/role/'},
            {'method': 'GET', 'path': '/api/admin/signup-requests/'},
            {'method': 'POST', 'path': '/api/admin/signup-requests/{user_id}/approve/'},
            {'method': 'GET', 'path': '/api/admin/audit-logs/'},
            {'method': 'GET, PUT', 'path': '/api/admin/payments/settings/'},
            {'method': 'GET', 'path': '/api/payments/history/'},
            {'method': 'POST', 'path': '/api/payments/makypay/'},
            {'method': 'GET', 'path': '/api/payments/{reference}/status/'},
            {'method': 'GET, PUT', 'path': '/api/tutor/payment-destination/'},
            {'method': 'GET, POST', 'path': '/api/categories/'},
            {'method': 'PATCH, DELETE', 'path': '/api/categories/{category_id}/'},
            {'method': 'GET', 'path': '/api/features/learning-paths/'},
            {'method': 'GET', 'path': '/api/features/learning-paths/{slug}/'},
            {'method': 'POST', 'path': '/api/uploads/profile-image/'},
            {'method': 'GET, POST', 'path': '/api/courses/'},
            {'method': 'GET, PATCH, DELETE', 'path': '/api/courses/{course_id}/'},
            {'method': 'GET, POST', 'path': '/api/courses/{course_id}/rating/'},
            {'method': 'GET', 'path': '/api/courses/{course_id}/instructor/'},
            {'method': 'POST', 'path': '/api/courses/{course_id}/thumbnail/'},
            {'method': 'GET, POST', 'path': '/api/courses/{course_id}/modules/'},
            {'method': 'GET, PATCH, DELETE', 'path': '/api/modules/{module_id}/'},
            {'method': 'POST', 'path': '/api/modules/{module_id}/resources/'},
            {'method': 'POST', 'path': '/api/modules/{module_id}/resources/signed-url/'},
            {'method': 'GET, POST', 'path': '/api/modules/{module_id}/lessons/'},
            {'method': 'GET, PATCH, DELETE', 'path': '/api/lessons/{lesson_id}/'},
            {'method': 'POST', 'path': '/api/lessons/{lesson_id}/complete/'},
            {'method': 'GET', 'path': '/api/lesson-progress/'},
            {'method': 'GET, POST', 'path': '/api/lessons/{lesson_id}/quizzes/'},
            {'method': 'GET, PATCH, DELETE', 'path': '/api/quizzes/{quiz_id}/'},
            {'method': 'GET, POST', 'path': '/api/quizzes/{quiz_id}/questions/'},
            {'method': 'PATCH, DELETE', 'path': '/api/questions/{question_id}/'},
            {'method': 'PUT', 'path': '/api/questions/{question_id}/options/'},
            {'method': 'POST', 'path': '/api/quizzes/{quiz_id}/attempts/start/'},
            {'method': 'GET, POST', 'path': '/api/quizzes/{quiz_id}/attempts/'},
            {'method': 'GET, POST', 'path': '/api/modules/{module_id}/assignments/'},
            {'method': 'GET, PATCH, DELETE', 'path': '/api/assignments/{assignment_id}/'},
            {'method': 'GET, POST', 'path': '/api/assignments/{assignment_id}/submissions/'},
            {'method': 'GET', 'path': '/api/assignment-submissions/{submission_id}/download/'},
            {'method': 'PATCH', 'path': '/api/assignment-submissions/{submission_id}/'},
            {'method': 'GET, POST', 'path': '/api/courses/{course_id}/forum/'},
            {'method': 'GET, POST', 'path': '/api/forums/{forum_id}/discussions/'},
            {'method': 'GET, PATCH, DELETE', 'path': '/api/discussions/{discussion_id}/'},
            {'method': 'GET, POST', 'path': '/api/discussions/{discussion_id}/posts/'},
            {'method': 'PATCH, DELETE', 'path': '/api/posts/{post_id}/'},
            {'method': 'GET, POST', 'path': '/api/lessons/{lesson_id}/comments/'},
            {'method': 'PATCH, DELETE', 'path': '/api/comments/{comment_id}/'},
            {'method': 'GET, POST', 'path': '/api/certificates/'},
            {'method': 'GET', 'path': '/api/certificates/{certificate_id}/verify/'},
            {'method': 'GET', 'path': '/api/certificates/{certificate_id}/qr/'},
            {'method': 'GET', 'path': '/api/xp/'},
            {'method': 'GET, PUT', 'path': '/api/xp/settings/'},
            {'method': 'GET', 'path': '/api/analytics/student/'},
            {'method': 'GET', 'path': '/api/analytics/student/classmates/'},
            {'method': 'GET', 'path': '/api/analytics/tutor/'},
            {'method': 'GET', 'path': '/api/analytics/admin/'},
            {'method': 'GET', 'path': '/api/analytics/admin/tutors/'},
            {'method': 'GET', 'path': '/api/analytics/admin/students/'},
            {'method': 'GET', 'path': '/api/analytics/admin/at-risk-learners/'},
            {'method': 'GET', 'path': '/api/analytics/admin/courses/'},
            {'method': 'GET', 'path': '/api/analytics/admin/pending-work/'},
            {'method': 'GET', 'path': '/api/admin/certificates/'},
            {'method': 'GET', 'path': '/api/tutor/students/'},
            {'method': 'GET', 'path': '/api/me/'},
            {'method': 'PATCH', 'path': '/api/me/tutor-profile/'},
            {'method': 'GET, POST', 'path': '/api/enrollments/'},
            {'method': 'PATCH', 'path': '/api/enrollments/{enrollment_id}/tasks/{task_id}/'},
        ],
    })


@api_errors
def api_docs(request):
    if request.method != 'GET':
        return JsonResponse(
            {'error': 'Method not allowed.'},
            status=405,
            headers={'Allow': 'GET'},
        )
    return render(request, 'lms_api/api_docs.html')


@api_errors
@api_methods('GET')
def admin_users(request: HttpRequest):
    client, profile = _authenticated_user(request)
    _require_role(profile, 'admin')

    role_filter = request.GET.get('role', '').strip().lower()
    role_values = {
        'admin': 'Admin',
        'instructor': 'Tutor',
        'student': 'Student',
        'tutor': 'Tutor',
    }
    if role_filter and role_filter not in role_values:
        raise ApiProblem(400, 'role must be admin, tutor, instructor, or student.')

    search = request.GET.get('search', '').strip()
    if search and (
        len(search) > 100
        or not re.fullmatch(r'[\w@.+\- ]+', search, flags=re.UNICODE)
    ):
        raise ApiProblem(400, 'search may contain letters, numbers, spaces, and @ . + - _ only.')

    raw_limit = request.GET.get('limit', '50')
    if not raw_limit.isascii() or not raw_limit.isdigit() or not 1 <= int(raw_limit) <= 100:
        raise ApiProblem(400, 'limit must be an integer between 1 and 100.')
    limit = int(raw_limit)

    raw_offset = request.GET.get('offset', '0')
    if not raw_offset.isascii() or not raw_offset.isdigit() or int(raw_offset) > 100000:
        raise ApiProblem(400, 'offset must be an integer between 0 and 100000.')
    offset = int(raw_offset)

    query = client.table('users').select(ADMIN_DIRECTORY_FIELDS, count='exact')
    if role_filter:
        query = query.eq('role', role_values[role_filter])
    if search:
        pattern = f'*{search}*'
        query = query.or_(
            f'first_name.ilike.{pattern},second_name.ilike.{pattern},email.ilike.{pattern}'
        )
    response = (
        query.order('created_at', desc=True)
        .range(offset, offset + limit - 1)
        .execute()
    )
    return JsonResponse({
        'total': response.count or 0,
        'limit': limit,
        'offset': offset,
        'results': response.data,
    })


@api_errors
@api_methods('PATCH')
def admin_user_role(request: HttpRequest, user_id: str):
    client, profile = _authenticated_user(request)
    _require_role(profile, 'admin')
    payload = _json_body(request)
    if set(payload) != {'role'}:
        raise ApiProblem(400, 'Request body must contain only role.')
    if not isinstance(payload['role'], str):
        raise ApiProblem(400, 'role must be admin, tutor, or student.')

    roles = {
        'admin': 'Admin',
        'tutor': 'Tutor',
        'student': 'Student',
    }
    role = roles.get(payload['role'].strip().lower())
    if role is None:
        raise ApiProblem(400, 'role must be admin, tutor, or student.')

    response = client.rpc(
        'update_admin_user_role',
        {'p_user_id': _uuid(user_id, 'user_id'), 'p_role': role},
    ).execute()
    if (
        response is None
        or not isinstance(response.data, dict)
        or not isinstance(response.data.get('user'), dict)
    ):
        raise ApiProblem(502, 'The user role could not be updated.')
    return JsonResponse(response.data)


@api_errors
@api_methods('GET')
def admin_signup_requests(request: HttpRequest):
    client, profile = _authenticated_user(request)
    _require_role(profile, 'admin')

    raw_limit = request.GET.get('limit', '50')
    if not raw_limit.isascii() or not raw_limit.isdigit() or not 1 <= int(raw_limit) <= 100:
        raise ApiProblem(400, 'limit must be an integer between 1 and 100.')
    limit = int(raw_limit)

    raw_offset = request.GET.get('offset', '0')
    if not raw_offset.isascii() or not raw_offset.isdigit() or int(raw_offset) > 100000:
        raise ApiProblem(400, 'offset must be an integer between 0 and 100000.')
    offset = int(raw_offset)

    response = (
        client.table('users')
        .select(ADMIN_SIGNUP_REQUEST_FIELDS, count='exact')
        .eq('admin_signup_status', 'pending')
        .order('created_at', desc=True)
        .range(offset, offset + limit - 1)
        .execute()
    )
    return JsonResponse({
        'total': response.count or 0,
        'limit': limit,
        'offset': offset,
        'results': response.data,
    })


@api_errors
@api_methods('POST')
def admin_approve_signup_request(request: HttpRequest, user_id: str):
    client, profile = _authenticated_user(request)
    _require_role(profile, 'admin')
    response = client.rpc(
        'approve_admin_signup_request',
        {'p_user_id': _uuid(user_id, 'user_id')},
    ).execute()
    if (
        response is None
        or not isinstance(response.data, dict)
        or not isinstance(response.data.get('user'), dict)
    ):
        raise ApiProblem(502, 'The Admin signup request could not be approved.')
    return JsonResponse(response.data)


def _sanitize_error_report_text(value: str) -> str:
    value = re.sub(
        r'(?i)\bbearer\s+[a-z0-9._~+/-]+=*',
        'Bearer [redacted]',
        value,
    )
    return re.sub(
        r'\beyJ[a-zA-Z0-9_-]{10,}\.[a-zA-Z0-9_-]{10,}\.[a-zA-Z0-9_-]*',
        '[redacted token]',
        value,
    )


@api_errors
@api_methods('POST')
def client_error_reports(request: HttpRequest):
    client, profile = _authenticated_user(request)
    payload = _json_body(request)
    if set(payload) - {'application', 'message', 'stack', 'pathname'}:
        raise ApiProblem(400, 'The error report contains unsupported fields.')

    application = payload.get('application')
    if not isinstance(application, str) or application not in {'student', 'tutor', 'admin'}:
        raise ApiProblem(400, 'application must be student, tutor, or admin.')

    message = payload.get('message')
    if not isinstance(message, str) or not message.strip() or len(message) > 2000:
        raise ApiProblem(400, 'message must be a non-empty string of at most 2000 characters.')

    stack = payload.get('stack', '')
    if not isinstance(stack, str) or len(stack) > 6000:
        raise ApiProblem(400, 'stack must be a string of at most 6000 characters.')

    pathname = payload.get('pathname', '')
    if not isinstance(pathname, str) or len(pathname) > 300 or not pathname.startswith('/'):
        raise ApiProblem(400, 'pathname must be a local path of at most 300 characters.')
    if '?' in pathname or '#' in pathname:
        raise ApiProblem(400, 'pathname must not contain a query string or fragment.')

    record = {
        'user_id': profile['id'],
        'application': application,
        'message': _sanitize_error_report_text(message.strip()),
        'stack': _sanitize_error_report_text(stack.strip()) or None,
        'pathname': pathname,
    }
    response = client.table('client_error_reports').insert(record).execute()
    if response is None or not response.data:
        raise ApiProblem(502, 'The error report could not be saved.')
    return JsonResponse({'report': response.data[0]}, status=201)


@api_errors
@api_methods('GET')
def admin_client_error_reports(request: HttpRequest):
    client, profile = _authenticated_user(request)
    _require_role(profile, 'admin')
    response = (
        client.table('client_error_reports')
        .select('id,user_id,application,message,stack,pathname,status,created_at')
        .order('created_at', desc=True)
        .limit(100)
        .execute()
    )
    return JsonResponse({'results': response.data or []})


@api_errors
@api_methods('PATCH')
def admin_client_error_report_status(request: HttpRequest, report_id: str):
    client, profile = _authenticated_user(request)
    _require_role(profile, 'admin')
    payload = _json_body(request)
    if set(payload) != {'status'}:
        raise ApiProblem(400, 'Provide only the report status.')
    status = payload.get('status')
    if not isinstance(status, str) or status not in {'new', 'triaged', 'resolved'}:
        raise ApiProblem(400, 'status must be new, triaged, or resolved.')

    response = client.rpc(
        'update_admin_client_error_report_status',
        {
            'p_report_id': _uuid(report_id, 'report_id'),
            'p_status': status,
        },
    ).execute()
    if (
        response is None
        or not isinstance(response.data, dict)
        or not isinstance(response.data.get('report'), dict)
    ):
        raise ApiProblem(404, 'Error report not found.')
    return JsonResponse(response.data)


def _json_body(request: HttpRequest) -> dict:
    try:
        body = json.loads(request.body)
    except (JSONDecodeError, UnicodeDecodeError):
        raise ApiProblem(400, 'Request body must be valid JSON.') from None
    if not isinstance(body, dict):
        raise ApiProblem(400, 'Request body must be a JSON object.')
    return body


def _uuid(value, field: str) -> str:
    try:
        return str(UUID(str(value)))
    except (ValueError, TypeError, AttributeError):
        raise ApiProblem(400, f'{field} must be a valid UUID.') from None


def _token(request: HttpRequest) -> str:
    authorization = request.headers.get('Authorization', '')
    scheme, separator, token = authorization.partition(' ')
    if not separator or scheme.lower() != 'bearer' or not token.strip():
        raise ApiProblem(401, 'A Supabase access token is required.')
    return token.strip()


def _authenticated_user(request: HttpRequest):
    client = get_supabase_client(_token(request))
    response = client.rpc('get_current_lms_profile', get=True).execute()
    profile = response.data if response is not None else None
    if not profile:
        raise ApiProblem(403, 'A Techbridge profile is required for this account.')
    return client, profile


def _require_role(profile: dict, *roles: str):
    role = str(profile.get('role', '')).strip().lower()
    if role not in roles:
        raise ApiProblem(403, 'You do not have permission to perform this action.')


def _validate_course_fields(payload: dict, allowed_fields: set[str]) -> dict:
    unexpected = set(payload) - allowed_fields
    if unexpected:
        raise ApiProblem(400, f'Unsupported course fields: {", ".join(sorted(unexpected))}.')
    nullable_string_fields = {'category_id', 'currency', 'thumbnail_url'}
    for field in (
        'title', 'slug', 'summary', 'description', 'level',
        'category_id', 'currency', 'status', 'thumbnail_url',
    ):
        if field in payload and payload[field] is None and field in nullable_string_fields:
            continue
        if field in payload and not isinstance(payload[field], str):
            raise ApiProblem(400, f'{field} must be a string.')
    if 'thumbnail_url' in payload and payload['thumbnail_url'] is not None:
        if not payload['thumbnail_url'].strip() or len(payload['thumbnail_url']) > 2048:
            raise ApiProblem(400, 'thumbnail_url must be a non-empty string of at most 2048 characters or null.')
    for field in ('title', 'slug', 'summary', 'description'):
        if field in payload and not payload[field].strip():
            raise ApiProblem(400, f'{field} must be a non-empty string.')
    if payload.get('category_id') is not None and 'category_id' in payload:
        payload['category_id'] = _uuid(payload['category_id'], 'category_id')
    if 'level' in payload and payload['level'] not in COURSE_LEVELS:
        raise ApiProblem(400, 'level must be General, Fundamental, Intermediate, or Advanced.')
    if 'status' in payload and payload['status'] not in COURSE_STATUSES:
        raise ApiProblem(
            400,
            'status must be Draft, Pending Approval, Published, or Cancelled.',
        )
    if 'certificate' in payload and not isinstance(payload['certificate'], bool):
        raise ApiProblem(400, 'certificate must be a boolean.')
    if 'certificate_template' in payload and (
        not isinstance(payload['certificate_template'], str)
        or payload['certificate_template'] not in COURSE_CERTIFICATE_TEMPLATES
    ):
        raise ApiProblem(
            400,
            'certificate_template must be techbridge-achievement.',
        )
    if 'timeframe_days' in payload and (
        not isinstance(payload['timeframe_days'], int)
        or isinstance(payload['timeframe_days'], bool)
        or not 1 <= payload['timeframe_days'] <= 3650
    ):
        raise ApiProblem(400, 'timeframe_days must be an integer between 1 and 3650.')
    if 'weekly_plan' in payload:
        _validate_weekly_plan(payload['weekly_plan'])
    if 'instructor_id' in payload:
        payload['instructor_id'] = _uuid(payload['instructor_id'], 'instructor_id')
    if 'price' in payload and (
        not isinstance(payload['price'], int)
        or isinstance(payload['price'], bool)
        or payload['price'] < 0
    ):
        raise ApiProblem(400, 'price must be a non-negative integer.')
    if 'certificate_price' in payload and (
        not isinstance(payload['certificate_price'], int)
        or isinstance(payload['certificate_price'], bool)
        or payload['certificate_price'] < 0
        or (payload['certificate_price'] != 0 and payload['certificate_price'] < 500)
        or payload['certificate_price'] > 10000000
    ):
        raise ApiProblem(
            400,
            'certificate_price must be 0 or an integer between 500 and 10000000.',
        )
    if 'language' in payload:
        if (
            not isinstance(payload['language'], str)
            or not payload['language'].strip()
            or len(payload['language'].strip()) > 100
        ):
            raise ApiProblem(
                400,
                'language must be one of: ' + ', '.join(COURSE_LANGUAGES) + '.',
            )
        supplied_language = payload['language'].strip()
        language_by_lower = {language.lower(): language for language in COURSE_LANGUAGES}
        canonical_language = language_by_lower.get(supplied_language.lower())
        if canonical_language is None:
            raise ApiProblem(
                400,
                'language must be one of: ' + ', '.join(COURSE_LANGUAGES) + '.',
            )
        payload['language'] = canonical_language
    for field in ('outcomes', 'requirements'):
        if field in payload and (
            not isinstance(payload[field], list)
            or any(not isinstance(item, str) for item in payload[field])
        ):
            raise ApiProblem(400, f'{field} must be a list of strings.')
    return payload


def _apply_course_approval_status(payload: dict, role: str) -> dict:
    if role == 'tutor' and payload.get('status') == 'Pending Approval':
        raise ApiProblem(400, 'Submit the course through the review workflow.')
    if role == 'tutor' and payload.get('status') == 'Published':
        payload['status'] = 'Pending Approval'
    elif role == 'admin' and payload.get('status') == 'Pending Approval':
        payload['status'] = 'Published'
    return payload


def _validate_certificate_pricing(payload: dict, current: dict | None = None):
    current = current or {}
    certificate_enabled = payload.get('certificate', current.get('certificate', False))
    course_price = payload.get('price', current.get('price', 0))
    certificate_price = payload.get(
        'certificate_price',
        current.get('certificate_price', 0),
    )
    if certificate_enabled and course_price == 0 and certificate_price < 500:
        raise ApiProblem(
            400,
            'Free courses offering certificates must set a certificate_price of at least 500.',
        )


def _validate_tutor_profile_fields(payload: dict) -> dict:
    limits = {
        'first_name': 100,
        'second_name': 100,
        'bio': 5000,
        'area_of_expertise': 2000,
        'academic_credentials': 4000,
        'cv_url': 2048,
    }
    unsupported = set(payload) - set(limits)
    if unsupported:
        raise ApiProblem(
            400,
            f'Unsupported tutor profile fields: {", ".join(sorted(unsupported))}.',
        )
    if not payload:
        raise ApiProblem(400, 'Provide at least one tutor profile field to update.')

    validated = {}
    for field, value in payload.items():
        if not isinstance(value, str):
            raise ApiProblem(400, f'{field} must be a string.')
        value = value.strip()
        if len(value) > limits[field]:
            raise ApiProblem(
                400,
                f'{field} must be at most {limits[field]} characters.',
            )
        if field == 'cv_url' and value:
            try:
                parsed = urlsplit(value)
            except ValueError:
                raise ApiProblem(400, 'cv_url must be a secure HTTPS URL.') from None
            if parsed.scheme != 'https' or not parsed.netloc:
                raise ApiProblem(400, 'cv_url must be a secure HTTPS URL.')
        validated[field] = value
    return validated


def _validate_lms_profile_fields(payload: dict) -> dict:
    limits = {
        'first_name': 100,
        'second_name': 100,
        'bio': 5000,
        'phone': 50,
        'headline': 2000,
        'website': 2048,
        'linkedin': 2048,
        'twitter': 2048,
    }
    unsupported = set(payload) - set(limits)
    if unsupported:
        raise ApiProblem(
            400,
            f'Unsupported profile fields: {", ".join(sorted(unsupported))}.',
        )
    if not payload:
        raise ApiProblem(400, 'Provide at least one profile field to update.')

    validated = {}
    for field, value in payload.items():
        if not isinstance(value, str):
            raise ApiProblem(400, f'{field} must be a string.')
        value = value.strip()
        if len(value) > limits[field]:
            raise ApiProblem(
                400,
                f'{field} must be at most {limits[field]} characters.',
            )
        if field in {'website', 'linkedin', 'twitter'} and value:
            parsed = urlsplit(value)
            if (
                parsed.scheme not in {'http', 'https'}
                or not parsed.hostname
                or parsed.username
                or parsed.password
            ):
                raise ApiProblem(400, f'{field} must be a valid HTTP or HTTPS URL.')
        validated[field] = value
    return validated


def _validate_course_rating(value) -> int:
    if not isinstance(value, int) or isinstance(value, bool) or not 1 <= value <= 5:
        raise ApiProblem(400, 'rating must be an integer from 1 to 5.')
    return value


def _validate_course_rating_note(value) -> str | None:
    if value is None:
        return None
    if not isinstance(value, str):
        raise ApiProblem(400, 'note must be a string or null.')
    if len(value) > 1000:
        raise ApiProblem(400, 'note must be at most 1000 characters.')
    return value.strip() or None


def _completion_timing(starts_at: datetime, completed_at: datetime | None, timeframe_days: int):
    if starts_at is None or completed_at is None or not isinstance(timeframe_days, int):
        return None, None
    if timezone.is_naive(starts_at):
        starts_at = timezone.make_aware(starts_at, timezone.get_current_timezone())
    if timezone.is_naive(completed_at):
        completed_at = timezone.make_aware(completed_at, timezone.get_current_timezone())
    deadline = starts_at + timedelta(days=timeframe_days)
    timing = 'on_time' if completed_at <= deadline else 'late'
    duration_days = round((completed_at - starts_at).total_seconds() / 86400, 2)
    return timing, duration_days


def _validate_weekly_plan(value):
    if not isinstance(value, list) or len(value) > 520:
        raise ApiProblem(400, 'weekly_plan must be a list of at most 520 weeks.')
    seen_task_ids = set()
    for week_index, week in enumerate(value, start=1):
        if not isinstance(week, dict) or set(week) != {
            'week_number', 'title', 'focus', 'tasks',
        }:
            raise ApiProblem(
                400,
                'Each weekly_plan item must contain week_number, title, focus, and tasks.',
            )
        if (
            not isinstance(week['week_number'], int)
            or isinstance(week['week_number'], bool)
            or week['week_number'] != week_index
        ):
            raise ApiProblem(400, 'weekly_plan week_number values must be sequential from 1.')
        for field in ('title', 'focus'):
            if not isinstance(week[field], str) or not week[field].strip():
                raise ApiProblem(400, f'weekly_plan {field} must be a non-empty string.')
        if not isinstance(week['tasks'], list) or len(week['tasks']) > 50:
            raise ApiProblem(400, 'Each weekly_plan week must have a list of at most 50 tasks.')
        for task in week['tasks']:
            task_fields = {'id', 'title', 'module_id', 'lesson_id'}
            if (
                not isinstance(task, dict)
                or not {'id', 'title'} <= set(task)
                or set(task) - task_fields
            ):
                raise ApiProblem(
                    400,
                    'Each weekly_plan task must contain id and title, with optional module_id and lesson_id.',
                )
            task['id'] = _uuid(task['id'], 'weekly_plan task id')
            if task['id'] in seen_task_ids:
                raise ApiProblem(400, 'weekly_plan task IDs must be unique.')
            seen_task_ids.add(task['id'])
            if not isinstance(task['title'], str) or not task['title'].strip():
                raise ApiProblem(400, 'weekly_plan task title must be a non-empty string.')
            if 'module_id' in task:
                task['module_id'] = _uuid(task['module_id'], 'weekly_plan module id')
            if 'lesson_id' in task:
                if 'module_id' not in task:
                    raise ApiProblem(400, 'weekly_plan lesson_id requires module_id.')
                task['lesson_id'] = _uuid(task['lesson_id'], 'weekly_plan lesson id')


def _validate_weekly_plan_curriculum_references(client, course_id: str, plan: list[dict]):
    tasks = [task for week in plan for task in week['tasks']]
    module_ids = {task['module_id'] for task in tasks if 'module_id' in task}
    if not module_ids:
        return

    module_rows = (
        client.table('module')
        .select('id')
        .eq('course_id', course_id)
        .in_('id', list(module_ids))
        .execute()
        .data
    )
    saved_module_ids = {str(module['id']) for module in module_rows}
    if module_ids - saved_module_ids:
        raise ApiProblem(
            400,
            'Weekly plan module selections must belong to this course. Remove tasks linked to removed modules.',
        )

    lesson_tasks = [task for task in tasks if 'lesson_id' in task]
    lesson_ids = {task['lesson_id'] for task in lesson_tasks}
    if not lesson_ids:
        return
    lesson_rows = (
        client.table('lesson')
        .select('id,module_id')
        .in_('id', list(lesson_ids))
        .execute()
        .data
    )
    saved_lesson_modules = {
        str(lesson['id']): str(lesson['module_id'])
        for lesson in lesson_rows
    }
    if any(
        saved_lesson_modules.get(task['lesson_id']) != task['module_id']
        for task in lesson_tasks
    ):
        raise ApiProblem(
            400,
            'Weekly plan lesson selections must belong to their selected modules. Remove tasks linked to removed lessons.',
        )


@api_errors
def health(request):
    if request.method != 'GET':
        return JsonResponse(
            {'error': 'Method not allowed.'},
            status=405,
            headers={'Allow': 'GET'},
        )
    return JsonResponse({
        'status': 'ok',
        'component': 'django',
        'supabase': 'not_checked',
    })


@api_errors
def readiness(request):
    if request.method != 'GET':
        return JsonResponse(
            {'error': 'Method not allowed.'},
            status=405,
            headers={'Allow': 'GET'},
        )
    try:
        client = get_supabase_client()
        client.table('course').select('id').limit(1).execute()
    except (APIError, SupabaseConfigurationError, AuthApiError):
        return JsonResponse(
            {'status': 'not_ready', 'component': 'supabase'},
            status=503,
        )
    return JsonResponse({'status': 'ready', 'component': 'django-supabase'})


@api_errors
@api_methods('GET', 'POST')
def courses(request):
    if request.method == 'GET':
        authorization = request.headers.get('Authorization')
        client = get_supabase_client(_token(request) if authorization else None)
        query = client.table('course').select(COURSE_FIELDS)
        requested_statuses = request.GET.get('status')
        if requested_statuses is not None:
            statuses = requested_statuses.split('|')
            if not statuses or any(status not in COURSE_STATUSES for status in statuses):
                raise ApiProblem(400, 'status must contain valid course statuses.')
            query = query.in_('status', list(dict.fromkeys(statuses)))
        response = query.order('created_at', desc=True).limit(50).execute()
        results = _attach_public_course_instructors(client, response.data)
        results = _attach_course_rating_summaries(client, results)
        response = JsonResponse({'results': results}, status=200)
        if not authorization and request.GET.get('status') is None:
            response['Cache-Control'] = 'public, max-age=5, must-revalidate'
            response['Vary'] = 'Authorization, Accept-Encoding'
        else:
            response['Cache-Control'] = 'private, no-store'
        return response

    client, profile = _authenticated_user(request)
    _require_role(profile, 'tutor', 'admin')
    role = str(profile.get('role', '')).strip().lower()
    allowed_fields = ADMIN_COURSE_FIELDS if role == 'admin' else TUTOR_COURSE_FIELDS
    payload = _validate_course_fields(_json_body(request), allowed_fields)
    _validate_certificate_pricing(payload)
    submit_for_review = role == 'tutor' and payload.get('status') == 'Published'
    if submit_for_review:
        payload['status'] = 'Draft'
    else:
        payload = _apply_course_approval_status(payload, role)
    for required in ('title', 'slug', 'summary', 'description', 'level'):
        if not isinstance(payload.get(required), str) or not payload[required].strip():
            raise ApiProblem(400, f'{required} is required and must be a non-empty string.')

    now = timezone.now().isoformat()
    record = {
        **payload,
        'id': str(uuid4()),
        'instructor_id': payload.get('instructor_id', profile['id']),
        'status': payload.get('status', 'Draft'),
        'created_at': now,
        'updated_at': now,
    }
    if 'weekly_plan' in payload:
        _validate_weekly_plan_curriculum_references(
            client,
            record['id'],
            payload['weekly_plan'],
        )
    response = client.table('course').insert(record).execute()
    course = response.data[0]
    if submit_for_review:
        review_result = client.rpc(
            'record_course_review',
            {
                'p_course_id': record['id'],
                'p_action': 'submit',
                'p_rubric': {},
                'p_feedback': None,
            },
        ).execute().data
        if not review_result or not review_result.get('course'):
            raise ApiProblem(502, 'The course was created but could not be submitted for review.')
        course = review_result['course']
    response = JsonResponse({'course': course}, status=201)
    response['Cache-Control'] = 'private, no-store'
    return response


@api_errors
@api_methods('GET', 'PATCH', 'DELETE')
def course_detail(request, course_id: str):
    if request.method == 'GET':
        authorization = request.headers.get('Authorization')
        token = _token(request) if authorization else None
        client = get_supabase_client(token)
        try:
            normalized_course_id = str(UUID(course_id))
        except ValueError:
            query = client.table('course').select(COURSE_FIELDS).eq('slug', course_id)
        else:
            course_id = normalized_course_id
            query = client.table('course').select(COURSE_FIELDS).eq('id', course_id)
        if not token:
            query = query.eq('status', 'Published')
        response = query.maybe_single().execute()
        if response is None or not response.data:
            raise ApiProblem(404, 'Course not found.')
        course_id = response.data['id']
        course = _attach_course_rating_summaries(client, [response.data])[0]
        course['rating_notes'] = _public_course_rating_notes(client, course_id)
        return JsonResponse({'course': course})

    course_id = _uuid(course_id, 'course_id')
    client, profile = _authenticated_user(request)
    _require_role(profile, 'tutor', 'admin')
    if request.method == 'DELETE':
        result = client.rpc(
            'delete_lms_course',
            {'p_course_id': course_id},
        ).execute().data
        if not isinstance(result, dict) or result.get('deleted') is not True:
            raise ApiProblem(502, 'The course could not be deleted.')
        response = JsonResponse(result)
        response['Cache-Control'] = 'private, no-store'
        return response

    role = str(profile.get('role', '')).strip().lower()
    allowed_fields = ADMIN_COURSE_FIELDS if role == 'admin' else TUTOR_COURSE_FIELDS
    payload = _validate_course_fields(_json_body(request), allowed_fields)
    submit_for_review = role == 'tutor' and payload.get('status') == 'Published'
    if submit_for_review:
        payload.pop('status')
    else:
        payload = _apply_course_approval_status(payload, role)
    if not payload and not submit_for_review:
        raise ApiProblem(400, 'Provide at least one course field to update.')
    if {'price', 'certificate', 'certificate_price'}.intersection(payload):
        current = (
            client.table('course')
            .select('price,certificate,certificate_price')
            .eq('id', course_id)
            .maybe_single()
            .execute()
        )
        if current is None or not current.data:
            raise ApiProblem(404, 'Course not found.')
        _validate_certificate_pricing(payload, current.data)
    if 'weekly_plan' in payload:
        _validate_weekly_plan_curriculum_references(client, course_id, payload['weekly_plan'])
    course = None
    if payload:
        payload['updated_at'] = timezone.now().isoformat()
        response = (
            client.table('course')
            .update(payload)
            .eq('id', course_id)
            .select(COURSE_FIELDS)
            .execute()
        )
        if not response.data:
            raise ApiProblem(404, 'Course not found or you do not have permission to update it.')
        course = response.data[0]
    if submit_for_review:
        review_result = client.rpc(
            'record_course_review',
            {
                'p_course_id': course_id,
                'p_action': 'submit',
                'p_rubric': {},
                'p_feedback': None,
            },
        ).execute().data
        if not review_result or not review_result.get('course'):
            raise ApiProblem(502, 'The course changes were saved but submission for review failed.')
        course = review_result['course']
    response_json = JsonResponse({'course': course})
    response_json['Cache-Control'] = 'private, no-store'
    return response_json


@api_errors
@api_methods('GET', 'POST')
def course_review_history(request, course_id: str):
    course_id = _uuid(course_id, 'course_id')
    client, profile = _authenticated_user(request)
    _require_role(profile, 'tutor', 'admin')
    role = str(profile.get('role', '')).strip().lower()

    course_response = (
        client.table('course')
        .select('id,instructor_id,status')
        .eq('id', course_id)
        .maybe_single()
        .execute()
    )
    course = course_response.data if course_response is not None else None
    if not course:
        raise ApiProblem(404, 'Course not found.')
    if role == 'tutor' and course.get('instructor_id') != profile.get('id'):
        raise ApiProblem(403, 'You can only view review history for your own courses.')

    if request.method == 'GET':
        response = (
            client.table('course_reviews')
            .select('id,course_id,reviewer_id,action,rubric,feedback,created_at')
            .eq('course_id', course_id)
            .order('created_at', desc=True)
            .order('id', desc=True)
            .execute()
        )
        result = JsonResponse({'results': response.data or []})
        result['Cache-Control'] = 'private, no-store'
        return result

    payload = _json_body(request)
    if set(payload) - {'action', 'rubric', 'feedback'}:
        raise ApiProblem(400, 'Only action, rubric, and feedback are accepted.')
    action = payload.get('action')
    if role == 'tutor' and action != 'submit':
        raise ApiProblem(403, 'Tutors can only submit their courses for review.')
    if role == 'admin' and action not in {'approve', 'request_changes'}:
        raise ApiProblem(400, 'Admins must approve the course or request changes.')

    rubric = payload.get('rubric', {})
    if not isinstance(rubric, dict) or any(
        key not in COURSE_REVIEW_RUBRIC or not isinstance(value, bool)
        for key, value in rubric.items()
    ):
        raise ApiProblem(400, 'rubric must contain boolean values for supported review criteria.')
    feedback = payload.get('feedback')
    if feedback is not None and not isinstance(feedback, str):
        raise ApiProblem(400, 'feedback must be a string.')
    feedback = feedback.strip() if isinstance(feedback, str) else None
    if action == 'request_changes' and not feedback:
        raise ApiProblem(400, 'Feedback is required when requesting changes.')
    if feedback is not None and len(feedback) > 3000:
        raise ApiProblem(400, 'feedback must be 3000 characters or fewer.')

    result = client.rpc(
        'record_course_review',
        {
            'p_course_id': course_id,
            'p_action': action,
            'p_rubric': rubric,
            'p_feedback': feedback,
        },
    ).execute().data
    if not result:
        raise ApiProblem(502, 'The course review decision was not saved.')
    response = JsonResponse(result)
    response['Cache-Control'] = 'private, no-store'
    return response


def _attach_course_rating_summaries(client, courses: list[dict]) -> list[dict]:
    course_ids = [str(course['id']) for course in courses if course.get('id')]
    summaries = _course_rating_summaries(client, course_ids)

    return [
        {
            **course,
            'avg_rating': summaries.get(str(course['id']), {}).get('avg_rating', 0),
            'total_reviews': summaries.get(str(course['id']), {}).get('total_reviews', 0),
        }
        for course in courses
    ]


def _attach_public_course_instructors(client, courses: list[dict]) -> list[dict]:
    course_ids = list(dict.fromkeys(
        str(course['id']) for course in courses if course.get('id')
    ))
    if not course_ids:
        return courses
    response = client.rpc(
        'get_public_course_instructor_profiles',
        {'p_course_ids': course_ids},
        get=True,
    ).execute()
    instructors_by_course = {
        str(instructor['course_id']): instructor
        for instructor in (response.data or [])
    }
    results = []
    for course in courses:
        instructor = instructors_by_course.get(str(course.get('id')))
        if instructor:
            course = {
                **course,
                'instructor_name': instructor.get('full_name'),
                'instructor_first_name': instructor.get('first_name'),
                'instructor_second_name': instructor.get('second_name'),
            }
        results.append(course)
    return results


def _course_rating_summaries(client, course_ids: list[str]) -> dict[str, dict]:
    if not course_ids:
        return {}
    rows = client.rpc(
        'get_course_rating_summaries',
        {'p_course_ids': course_ids},
        get=True,
    ).execute().data
    return {
        str(row['course_id']): {
            'avg_rating': float(row['avg_rating']),
            'total_reviews': row['total_reviews'],
        }
        for row in rows
    }


def _public_course_rating_notes(client, course_id: str) -> list[dict]:
    return client.rpc(
        'get_course_rating_notes',
        {'p_course_id': course_id},
        get=True,
    ).execute().data


@api_errors
@api_methods('GET', 'POST')
def course_rating(request, course_id: str):
    course_id = _uuid(course_id, 'course_id')
    if request.method == 'GET':
        client, profile = _authenticated_user(request)
        _require_role(profile, 'student')
        return JsonResponse(_course_rating_payload(client, course_id, profile['id']))

    client, profile = _authenticated_user(request)
    _require_role(profile, 'student')
    payload = _json_body(request)
    if 'rating' not in payload or set(payload) - {'rating', 'note'}:
        raise ApiProblem(400, 'Provide a rating from 1 to 5 and an optional note.')
    rating = _validate_course_rating(payload['rating'])
    note = _validate_course_rating_note(payload['note']) if 'note' in payload else None

    course = (
        client.table('course')
        .select('id')
        .eq('id', course_id)
        .maybe_single()
        .execute()
    )
    if not course or not course.data:
        raise ApiProblem(404, 'Course not found.')
    enrollment = (
        client.table('enrollment')
        .select('id,completed_at,expires_at')
        .eq('user_id', profile['id'])
        .eq('course_id', course_id)
        .execute()
        .data
    )
    if not _is_course_rating_eligible(enrollment):
        raise ApiProblem(403, 'Only students currently enrolled in this course may rate it.')

    rating_record = {
        'course_id': course_id,
        'user_id': profile['id'],
        'rating': rating,
    }
    if 'note' in payload:
        rating_record['note'] = note
    client.table('course_rating').upsert(
        rating_record,
        on_conflict='course_id,user_id',
    ).execute()
    return JsonResponse(_course_rating_payload(client, course_id, profile['id']))


def _course_rating_payload(client, course_id: str, user_id: str) -> dict:
    course = (
        client.table('course')
        .select('id')
        .eq('id', course_id)
        .maybe_single()
        .execute()
    )
    if not course or not course.data:
        raise ApiProblem(404, 'Course not found.')
    summary = _course_rating_summaries(client, [course_id]).get(
        course_id,
        {'avg_rating': 0, 'total_reviews': 0},
    )
    notes = _public_course_rating_notes(client, course_id)
    own_rating = (
        client.table('course_rating')
        .select('rating,note')
        .eq('course_id', course_id)
        .eq('user_id', user_id)
        .maybe_single()
        .execute()
    )
    enrollment = (
        client.table('enrollment')
        .select('id,completed_at,expires_at')
        .eq('user_id', user_id)
        .eq('course_id', course_id)
        .execute()
        .data
    )
    return {
        **summary,
        'my_rating': own_rating.data['rating'] if own_rating and own_rating.data else None,
        'my_note': own_rating.data['note'] if own_rating and own_rating.data else None,
        'can_rate': _is_course_rating_eligible(enrollment),
        'notes': notes,
    }


def _is_course_rating_eligible(enrollments: list[dict]) -> bool:
    now = timezone.now()
    return any(
        bool(enrollment.get('completed_at'))
        or _parse_datetime(enrollment['expires_at'], 'enrollment expires_at') > now
        for enrollment in enrollments
    )


@api_errors
@api_methods('GET')
def course_instructor(request, course_id: str):
    course_id = _uuid(course_id, 'course_id')
    authorization = request.headers.get('Authorization')
    token = _token(request) if authorization else None
    client = get_supabase_client(token)
    rows = client.rpc(
        'get_public_course_instructor',
        {'p_course_id': course_id},
        get=True,
    ).execute().data
    if not rows:
        raise ApiProblem(404, 'Course or instructor not found.')
    return JsonResponse({'instructor': rows[0]})


@api_errors
@api_methods('GET', 'POST')
def enrollments(request):
    client, profile = _authenticated_user(request)
    if request.method == 'GET':
        raw_limit = request.GET.get('limit', '50')
        raw_offset = request.GET.get('offset', '0')
        if not raw_limit.isascii() or not raw_limit.isdigit() or not 1 <= int(raw_limit) <= 200:
            raise ApiProblem(400, 'limit must be an integer between 1 and 200.')
        if not raw_offset.isascii() or not raw_offset.isdigit() or int(raw_offset) > 100000:
            raise ApiProblem(400, 'offset must be an integer between 0 and 100000.')
        limit = int(raw_limit)
        offset = int(raw_offset)
        course_id = request.GET.get('course_id')
        if course_id:
            course_id = _uuid(course_id, 'course_id')
        role = str(profile.get('role', '')).strip().lower()
        course_ids = None
        if role == 'tutor':
            courses_response = (
                client.table('course')
                .select('id')
                .eq('instructor_id', profile['id'])
                .execute()
            )
            course_ids = [course['id'] for course in courses_response.data]
        elif role not in {'student', 'admin'}:
            raise ApiProblem(403, 'You do not have permission to perform this action.')

        enrollment_fields = (
            'id,user_id,course_id,created_at,updated_at,completed_at,attempt_number,'
            'starts_at,timeframe_days,weekly_plan_snapshot,expires_at,withdrawn_at'
        )
        rows = []
        if role != 'tutor' or course_ids:
            query = (
                client.table('enrollment')
                .select(enrollment_fields, count='exact')
            )
            if role == 'student':
                query = query.eq('user_id', profile['id'])
            elif role == 'tutor':
                query = query.in_('course_id', course_ids)
            if course_id:
                query = query.eq('course_id', course_id)
            response = query.order(
                'attempt_number' if role == 'student' else 'created_at',
                desc=True,
            )
            response = response.order('id', desc=True).range(
                offset,
                offset + limit - 1,
            ).execute()
            rows = response.data
            count = getattr(response, 'count', None)
            total = count if isinstance(count, int) else 0
        else:
            total = 0

        learner_rows = []
        if role == 'tutor':
            learner_response = (
                client.table('enrollment')
                .select(enrollment_fields, count='exact')
                .eq('user_id', profile['id'])
            )
            if course_id:
                learner_response = learner_response.eq('course_id', course_id)
            learner_response = learner_response.order(
                'attempt_number', desc=True,
            ).order('id', desc=True).range(
                offset,
                offset + limit - 1,
            ).execute()
            if total == 0:
                count = getattr(learner_response, 'count', None)
                total = count if isinstance(count, int) else 0
            latest_by_course = {}
            for row in learner_response.data:
                latest_by_course.setdefault(row['course_id'], row)
            learner_rows = list(latest_by_course.values())
            existing_ids = {row['id'] for row in rows}
            rows.extend(row for row in learner_rows if row['id'] not in existing_ids)
        elif role == 'student':
            latest_by_course = {}
            for row in rows:
                latest_by_course.setdefault(row['course_id'], row)
            rows = list(latest_by_course.values())

        learner_enrollment_ids = {
            row['id'] for row in rows
            if row.get('user_id') == profile['id']
        }
        task_progress_by_enrollment = {}
        if learner_enrollment_ids:
            progress_response = (
                client.table('enrollment_weekly_task_progress')
                .select('enrollment_id,task_id')
                .in_('enrollment_id', list(learner_enrollment_ids))
                .eq('user_id', profile['id'])
                .execute()
            )
            for progress in progress_response.data:
                task_progress_by_enrollment.setdefault(
                    progress['enrollment_id'], [],
                ).append(progress['task_id'])

        now = timezone.now()
        released_plans_by_enrollment = {}
        curriculum_task_ids_by_enrollment = {}
        auto_completed_task_ids_by_enrollment = {}
        if learner_enrollment_ids:
            for row in rows:
                if row['id'] not in learner_enrollment_ids:
                    continue
                starts_at = _parse_datetime(row['starts_at'], 'enrollment starts_at')
                snapshot = _sanitize_weekly_plan_references(
                    client,
                    row['weekly_plan_snapshot'] or [],
                    row['course_id'],
                )
                released_plans_by_enrollment[row['id']] = _released_weekly_plan(
                    snapshot,
                    starts_at,
                    now,
                )
            (
                curriculum_task_ids_by_enrollment,
                auto_completed_task_ids_by_enrollment,
            ) = _curriculum_task_completion(
                client,
                profile['id'],
                released_plans_by_enrollment,
            )

        results = []
        for row in rows:
            starts_at = _parse_datetime(row['starts_at'], 'enrollment starts_at')
            timeframe_days = row['timeframe_days']
            original_deadline = starts_at + timedelta(days=timeframe_days)
            expires_at = _parse_datetime(row['expires_at'], 'enrollment expires_at')
            completed_at = (
                _parse_datetime(row['completed_at'], 'enrollment completed_at')
                if row.get('completed_at')
                else None
            )
            completion_timing, completion_duration_days = _completion_timing(
                starts_at,
                completed_at,
                timeframe_days,
            )
            if row['id'] in released_plans_by_enrollment:
                weekly_plan = released_plans_by_enrollment[row['id']]
            else:
                weekly_plan = _sanitize_weekly_plan_references(
                    client,
                    row['weekly_plan_snapshot'] or [],
                    row['course_id'],
                )
            if row.get('withdrawn_at'):
                status = 'Withdrawn'
            elif row.get('completed_at'):
                status = 'Completed'
            elif now >= expires_at:
                status = 'Expired'
            elif now >= original_deadline:
                status = 'Extension'
            else:
                status = 'Active'
            completed_task_ids = task_progress_by_enrollment.get(row['id'], [])
            if row['id'] in learner_enrollment_ids:
                linked_task_ids = curriculum_task_ids_by_enrollment.get(
                    row['id'],
                    set(),
                )
                manual_task_ids = [
                    task_id for task_id in completed_task_ids
                    if task_id not in linked_task_ids
                ]
                completed_task_ids = list(dict.fromkeys([
                    *manual_task_ids,
                    *auto_completed_task_ids_by_enrollment.get(row['id'], set()),
                ]))
            enrollment_data = {**row}
            enrollment_data.pop('weekly_plan_snapshot', None)
            results.append({
                **enrollment_data,
                'status': status,
                'original_deadline_at': original_deadline.isoformat(),
                'completion_duration_days': completion_duration_days,
                'completion_timing': completion_timing,
                'weekly_plan': weekly_plan,
                'weekly_plan_total_weeks': len(row['weekly_plan_snapshot']),
                'completed_task_ids': completed_task_ids,
            })
        return JsonResponse({
            'total': total,
            'limit': limit,
            'offset': offset,
            'results': results,
        })

    _require_role(profile, 'student', 'tutor', 'admin')
    payload = _json_body(request)
    if set(payload) != {'course_id'}:
        raise ApiProblem(400, 'Provide only course_id.')
    course_id = _uuid(payload['course_id'], 'course_id')
    course_response = (
        client.table('course')
        .select('price')
        .eq('id', course_id)
        .maybe_single()
        .execute()
    )
    course_data = course_response.data if course_response else None
    course_price = course_data.get('price') if isinstance(course_data, dict) else None
    if isinstance(course_price, int) and not isinstance(course_price, bool) and course_price > 0:
        raise ApiProblem(402, 'Payment is required before enrolling in this course.')
    response = client.rpc(
        'create_lms_enrollment',
        {'p_course_id': course_id},
    ).execute()
    if not response.data:
        raise ApiProblem(502, 'The enrollment service did not return the new enrollment.')
    enrollment = response.data[0] if isinstance(response.data, list) else response.data
    return JsonResponse({'enrollment': enrollment}, status=201)


def _course_submission_storage_paths(client, user_id: str, enrollment_id: str) -> list[str]:
    enrollment = (
        client.table('enrollment')
        .select('course_id,attempt_number,withdrawn_at')
        .eq('id', enrollment_id)
        .eq('user_id', user_id)
        .maybe_single()
        .execute()
    )
    if not enrollment or not enrollment.data:
        return []
    if enrollment.data.get('withdrawn_at') is not None:
        return []

    newer_attempts = (
        client.table('enrollment')
        .select('id')
        .eq('user_id', user_id)
        .eq('course_id', enrollment.data['course_id'])
        .gt('attempt_number', enrollment.data['attempt_number'])
        .limit(1)
        .execute()
        .data
        or []
    )
    if newer_attempts:
        return []

    modules = (
        client.table('module')
        .select('id')
        .eq('course_id', enrollment.data['course_id'])
        .execute()
        .data
        or []
    )
    module_ids = [module['id'] for module in modules]
    if not module_ids:
        return []

    submissions = (
        client.table('assignment_upload')
        .select('upload_url')
        .eq('user_id', user_id)
        .in_('module_id', module_ids)
        .execute()
        .data
        or []
    )
    user_prefix = f'{user_id}/'
    return list(dict.fromkeys(
        submission['upload_url']
        for submission in submissions
        if isinstance(submission.get('upload_url'), str)
        and submission['upload_url'].startswith(user_prefix)
        and '..' not in submission['upload_url'].split('/')
    ))


def _remove_course_submission_files(client, paths: list[str]):
    if paths:
        client.storage.from_('Assignment_Submissions').remove(paths)


@api_errors
@api_methods('POST')
def withdraw_enrollment(request: HttpRequest, enrollment_id: str):
    client, profile = _authenticated_user(request)
    enrollment_id = _uuid(enrollment_id, 'enrollment_id')
    storage_paths = _course_submission_storage_paths(
        client,
        profile['id'],
        enrollment_id,
    )
    _remove_course_submission_files(client, storage_paths)
    response = client.rpc(
        'withdraw_lms_enrollment',
        {'p_enrollment_id': enrollment_id},
    ).execute()
    if not isinstance(response.data, dict):
        raise ApiProblem(502, 'The enrollment service did not return the withdrawn enrollment.')
    return JsonResponse({'enrollment': response.data})


def _released_weekly_plan(plan: list[dict], starts_at: datetime, now: datetime) -> list[dict]:
    elapsed_days = max(0, (now - starts_at).days)
    available_week_number = elapsed_days // 7 + 1
    return [
        week for week in plan
        if week.get('week_number', available_week_number + 1) <= available_week_number
    ]


def _curriculum_task_completion(
    client,
    user_id: str,
    plans_by_enrollment: dict[str, list[dict]],
) -> tuple[dict[str, set[str]], dict[str, set[str]]]:
    linked_task_ids = {enrollment_id: set() for enrollment_id in plans_by_enrollment}
    auto_completed_task_ids = {
        enrollment_id: set() for enrollment_id in plans_by_enrollment
    }
    direct_lesson_ids = set()
    module_ids = set()

    for enrollment_id, plan in plans_by_enrollment.items():
        for week in plan:
            for task in week['tasks']:
                module_id = task.get('module_id')
                lesson_id = task.get('lesson_id')
                if not module_id and not lesson_id:
                    continue
                linked_task_ids[enrollment_id].add(task['id'])
                if lesson_id:
                    direct_lesson_ids.add(lesson_id)
                elif module_id:
                    module_ids.add(module_id)

    if not direct_lesson_ids and not module_ids:
        return linked_task_ids, auto_completed_task_ids


    lessons_by_module = {}
    if module_ids:
        lesson_rows = (
            client.table('lesson')
            .select('id,module_id')
            .in_('module_id', list(module_ids))
            .execute()
            .data
        )
        for lesson in lesson_rows:
            lessons_by_module.setdefault(str(lesson['module_id']), set()).add(
                str(lesson['id'])
            )

    progress_lesson_ids = set(direct_lesson_ids)
    for lessons in lessons_by_module.values():
        progress_lesson_ids.update(lessons)
    if not progress_lesson_ids:
        return linked_task_ids, auto_completed_task_ids

    progress_rows = (
        client.table('lesson_progress')
        .select('lesson_id,completed_at')
        .eq('user_id', user_id)
        .in_('lesson_id', list(progress_lesson_ids))
        .execute()
        .data
    )
    completed_lesson_ids = {
        str(progress['lesson_id'])
        for progress in progress_rows
        if progress.get('completed_at') is not None
    }

    for enrollment_id, plan in plans_by_enrollment.items():
        for week in plan:
            for task in week['tasks']:
                lesson_id = task.get('lesson_id')
                module_id = task.get('module_id')
                if lesson_id and lesson_id in completed_lesson_ids:
                    auto_completed_task_ids[enrollment_id].add(task['id'])
                elif module_id and not lesson_id:
                    module_lessons = lessons_by_module.get(module_id, set())
                    if module_lessons and module_lessons <= completed_lesson_ids:
                        auto_completed_task_ids[enrollment_id].add(task['id'])

    return linked_task_ids, auto_completed_task_ids


def _sanitize_weekly_plan_references(
    client,
    plan: list[dict],
    course_id: str,
) -> list[dict]:
    if not plan:
        return []
    tasks = [
        task
        for week in plan
        for task in week.get('tasks', [])
        if isinstance(task, dict)
    ]
    module_ids = {
        str(task['module_id'])
        for task in tasks
        if task.get('module_id')
    }
    lesson_ids = {
        str(task['lesson_id'])
        for task in tasks
        if task.get('lesson_id')
    }
    if not module_ids and not lesson_ids:
        return plan

    saved_lesson_modules = {}
    if lesson_ids:
        saved_lesson_modules = {
            str(row['id']): str(row['module_id'])
            for row in client.table('lesson')
            .select('id,module_id')
            .in_('id', list(lesson_ids))
            .execute()
            .data
        }
    referenced_module_ids = module_ids | set(saved_lesson_modules.values())
    saved_modules = set()
    if referenced_module_ids:
        saved_modules = {
            str(row['id'])
            for row in client.table('module')
            .select('id')
            .eq('course_id', course_id)
            .in_('id', list(referenced_module_ids))
            .execute()
            .data
        }

    sanitized = []
    for week in plan:
        kept_tasks = []
        for task in week.get('tasks', []):
            if not isinstance(task, dict):
                continue
            module_id = str(task['module_id']) if task.get('module_id') else None
            lesson_id = task.get('lesson_id')
            if module_id and module_id not in saved_modules:
                continue
            if lesson_id:
                saved_module_id = saved_lesson_modules.get(str(lesson_id))
                if saved_module_id is None or saved_module_id not in saved_modules:
                    continue
                if module_id and saved_module_id != module_id:
                    continue
                if module_id is None:
                    task = {**task, 'module_id': saved_module_id}
            kept_tasks.append(task)
        sanitized.append({**week, 'tasks': kept_tasks})
    return sanitized


def _parse_datetime(value, field: str):
    if not isinstance(value, str):
        raise ApiProblem(502, f'The database returned an invalid {field}.')
    try:
        parsed = datetime.fromisoformat(value.replace('Z', '+00:00'))
    except ValueError:
        raise ApiProblem(502, f'The database returned an invalid {field}.') from None
    return timezone.make_aware(parsed) if timezone.is_naive(parsed) else parsed


@api_errors
@api_methods('GET', 'PATCH')
def me(request):
    client, profile = _authenticated_user(request)
    if request.method == 'GET':
        return JsonResponse({'profile': profile})

    payload = _json_body(request)
    if 'last_name' in payload:
        if 'second_name' in payload:
            raise ApiProblem(400, 'Provide last_name or second_name, not both.')
        payload['second_name'] = payload.pop('last_name')
    validated = _validate_lms_profile_fields(payload)
    response = client.rpc(
        'update_own_lms_profile',
        {'p_profile': validated},
    ).execute()
    if response is None or not isinstance(response.data, dict):
        raise ApiProblem(502, 'The profile could not be updated.')
    return JsonResponse({'profile': response.data})


@api_errors
@api_methods('PATCH')
def tutor_profile(request):
    client, profile = _authenticated_user(request)
    _require_role(profile, 'tutor')
    payload = _validate_tutor_profile_fields(_json_body(request))
    response = client.rpc(
        'update_own_tutor_profile',
        {'p_profile': payload},
    ).execute()
    if response is None or not isinstance(response.data, dict):
        raise ApiProblem(502, 'The tutor profile could not be updated.')
    return JsonResponse({'profile': response.data})
