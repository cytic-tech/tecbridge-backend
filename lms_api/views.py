import json
import logging
from functools import wraps
from json import JSONDecodeError
from uuid import UUID, uuid4

from django.http import HttpRequest, JsonResponse
from django.shortcuts import render
from django.utils import timezone
from django.views.decorators.csrf import csrf_exempt
from postgrest.exceptions import APIError
from storage3.exceptions import StorageApiError
from supabase_auth.errors import AuthApiError

from .supabase_client import SupabaseConfigurationError, get_supabase_client

logger = logging.getLogger(__name__)

COURSE_FIELDS = (
    'id,title,slug,summary,description,level,instructor_id,status,'
    'category_id,price,currency,outcomes,requirements,thumbnail_url,certificate,created_at,updated_at'
)
PROFILE_FIELDS = (
    'id,first_name,second_name,email,phone,country,socials,role,avatar,bio'
)
COURSE_STATUSES = {'Draft', 'Published', 'Cancelled'}
COURSE_LEVELS = {'Fundamental', 'Intermediate', 'Advanced'}
TUTOR_COURSE_FIELDS = {
    'title', 'slug', 'summary', 'description', 'level', 'category_id',
    'price', 'currency', 'status', 'outcomes', 'requirements', 'thumbnail_url', 'certificate',
}
ADMIN_COURSE_FIELDS = TUTOR_COURSE_FIELDS | {'instructor_id'}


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
        except APIError as error:
            logger.exception('Supabase request failed.')
            if error.code == '23505':
                return JsonResponse({'error': 'A record with the same unique value already exists.'}, status=409)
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
        'endpoints': [
            {'method': 'GET', 'path': '/api/docs/'},
            {'method': 'GET', 'path': '/api/health/'},
            {'method': 'GET, POST', 'path': '/api/categories/'},
            {'method': 'PATCH, DELETE', 'path': '/api/categories/{category_id}/'},
            {'method': 'POST', 'path': '/api/uploads/profile-image/'},
            {'method': 'GET, POST', 'path': '/api/courses/'},
            {'method': 'GET, PATCH', 'path': '/api/courses/{course_id}/'},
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
            {'method': 'GET, POST', 'path': '/api/quizzes/{quiz_id}/attempts/'},
            {'method': 'GET, POST', 'path': '/api/modules/{module_id}/assignments/'},
            {'method': 'GET, PATCH, DELETE', 'path': '/api/assignments/{assignment_id}/'},
            {'method': 'GET, POST', 'path': '/api/assignments/{assignment_id}/submissions/'},
            {'method': 'PATCH', 'path': '/api/assignment-submissions/{submission_id}/'},
            {'method': 'GET, POST', 'path': '/api/courses/{course_id}/forum/'},
            {'method': 'GET, POST', 'path': '/api/forums/{forum_id}/discussions/'},
            {'method': 'GET, PATCH, DELETE', 'path': '/api/discussions/{discussion_id}/'},
            {'method': 'GET, POST', 'path': '/api/discussions/{discussion_id}/posts/'},
            {'method': 'PATCH, DELETE', 'path': '/api/posts/{post_id}/'},
            {'method': 'GET, POST', 'path': '/api/lessons/{lesson_id}/comments/'},
            {'method': 'PATCH, DELETE', 'path': '/api/comments/{comment_id}/'},
            {'method': 'GET, POST', 'path': '/api/certificates/'},
            {'method': 'GET', 'path': '/api/xp/'},
            {'method': 'GET', 'path': '/api/analytics/student/'},
            {'method': 'GET', 'path': '/api/analytics/tutor/'},
            {'method': 'GET', 'path': '/api/tutor/students/'},
            {'method': 'GET', 'path': '/api/me/'},
            {'method': 'GET, POST', 'path': '/api/enrollments/'},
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
    token = _token(request)
    client = get_supabase_client(token)
    auth_user = client.auth.get_user(token).user
    if auth_user is None:
        raise ApiProblem(401, 'Invalid or expired access token.')

    response = (
        client.table('users')
        .select(PROFILE_FIELDS)
        .eq('id', str(auth_user.id))
        .maybe_single()
        .execute()
    )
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
        raise ApiProblem(400, 'level must be Fundamental, Intermediate, or Advanced.')
    if 'status' in payload and payload['status'] not in COURSE_STATUSES:
        raise ApiProblem(400, 'status must be Draft, Published, or Cancelled.')
    if 'certificate' in payload and not isinstance(payload['certificate'], bool):
        raise ApiProblem(400, 'certificate must be a boolean.')
    if 'instructor_id' in payload:
        payload['instructor_id'] = _uuid(payload['instructor_id'], 'instructor_id')
    if 'price' in payload and (
        not isinstance(payload['price'], int)
        or isinstance(payload['price'], bool)
        or payload['price'] < 0
    ):
        raise ApiProblem(400, 'price must be a non-negative integer.')
    for field in ('outcomes', 'requirements'):
        if field in payload and (
            not isinstance(payload[field], list)
            or any(not isinstance(item, str) for item in payload[field])
        ):
            raise ApiProblem(400, f'{field} must be a list of strings.')
    return payload


@api_errors
def health(request):
    if request.method != 'GET':
        return JsonResponse(
            {'error': 'Method not allowed.'},
            status=405,
            headers={'Allow': 'GET'},
        )
    return JsonResponse({'status': 'ok'})


@api_errors
@api_methods('GET', 'POST')
def courses(request):
    if request.method == 'GET':
        client = get_supabase_client()
        response = (
            client.table('course')
            .select(COURSE_FIELDS)
            .eq('status', 'Published')
            .order('created_at', desc=True)
            .limit(50)
            .execute()
        )
        return JsonResponse({'results': response.data}, status=200)

    client, profile = _authenticated_user(request)
    _require_role(profile, 'tutor', 'admin')
    role = str(profile.get('role', '')).strip().lower()
    allowed_fields = ADMIN_COURSE_FIELDS if role == 'admin' else TUTOR_COURSE_FIELDS
    payload = _validate_course_fields(_json_body(request), allowed_fields)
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
    response = client.table('course').insert(record).execute()
    return JsonResponse({'course': response.data[0]}, status=201)


@api_errors
@api_methods('GET', 'PATCH')
def course_detail(request, course_id: str):
    course_id = _uuid(course_id, 'course_id')
    if request.method == 'GET':
        authorization = request.headers.get('Authorization')
        token = _token(request) if authorization else None
        client = get_supabase_client(token)
        query = client.table('course').select(COURSE_FIELDS).eq('id', course_id)
        if not token:
            query = query.eq('status', 'Published')
        response = query.maybe_single().execute()
        if response is None or not response.data:
            raise ApiProblem(404, 'Course not found.')
        return JsonResponse({'course': response.data})

    client, profile = _authenticated_user(request)
    _require_role(profile, 'tutor', 'admin')
    role = str(profile.get('role', '')).strip().lower()
    allowed_fields = ADMIN_COURSE_FIELDS if role == 'admin' else TUTOR_COURSE_FIELDS
    payload = _validate_course_fields(_json_body(request), allowed_fields)
    if not payload:
        raise ApiProblem(400, 'Provide at least one course field to update.')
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
    return JsonResponse({'course': response.data[0]})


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
    ).execute().data
    if not rows:
        raise ApiProblem(404, 'Course or instructor not found.')
    return JsonResponse({'instructor': rows[0]})


@api_errors
@api_methods('GET', 'POST')
def enrollments(request):
    client, profile = _authenticated_user(request)
    if request.method == 'GET':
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
            if not course_ids:
                return JsonResponse({'results': []})
        elif role not in {'student', 'admin'}:
            raise ApiProblem(403, 'You do not have permission to perform this action.')

        query = (
            client.table('enrollment')
            .select('id,user_id,course_id,created_at,updated_at,completed_at')
        )
        if role == 'student':
            query = query.eq('user_id', profile['id'])
        elif role == 'tutor':
            query = query.in_('course_id', course_ids)
        response = query.order('created_at', desc=True).execute()
        return JsonResponse({'results': response.data})

    _require_role(profile, 'student')
    payload = _json_body(request)
    if set(payload) != {'course_id'}:
        raise ApiProblem(400, 'Provide only course_id.')
    course_id = _uuid(payload['course_id'], 'course_id')
    course_response = (
        client.table('course')
        .select('id')
        .eq('id', course_id)
        .eq('status', 'Published')
        .maybe_single()
        .execute()
    )
    if course_response is None or not course_response.data:
        raise ApiProblem(404, 'Published course not found.')

    enrollment_response = (
        client.table('enrollment')
        .select('id')
        .eq('user_id', profile['id'])
        .eq('course_id', course_id)
        .maybe_single()
        .execute()
    )
    if enrollment_response is not None and enrollment_response.data:
        raise ApiProblem(409, 'You are already enrolled in this course.')

    now = timezone.now().isoformat()
    record = {
        'id': str(uuid4()),
        'user_id': profile['id'],
        'course_id': course_id,
        'created_at': now,
        'updated_at': now,
    }
    response = client.table('enrollment').insert(record).execute()
    return JsonResponse({'enrollment': response.data[0]}, status=201)


@api_errors
@api_methods('GET')
def me(request):
    _, profile = _authenticated_user(request)
    return JsonResponse({'profile': profile})
